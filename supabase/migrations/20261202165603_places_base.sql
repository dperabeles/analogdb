-- Places with ids on rolls (Diego, 2-dic-2026).
--
-- Places used to be free text in rolls.locations. A comma split a name in two
-- («Marte, Coahuila» became «Marte»), and Santiago de Nuevo León could not be
-- told from Santiago de Chile. Now each account has its places: from the map
-- (coordinates, country, Apple's id, a name per language) or its own. A roll
-- points at its places by id, in order, in rolls.place_ids.
--
-- rolls.locations stays: old builds, the web, the CSV, stats and filters read
-- it. The base keeps both sides in step:
--   · the new app writes place_ids → locations becomes their labels;
--   · an old build or the web writes locations → each name is matched to one
--     of the owner's places (label, then any language's name, oldest first),
--     or becomes an own place.
-- Renaming a place renames it in every roll that has it.

create table public.places (
  id            bigint generated always as identity primary key,
  owner_user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  kind          text not null check (kind in ('map', 'own')),
  label         text not null check (btrim(label) <> '' and label = btrim(label)),
  -- {"es": {"name": "Colonia", "area": "Alemania"}, "en": {...}}
  names         jsonb not null default '{}'::jsonb check (jsonb_typeof(names) = 'object'),
  lat           double precision check (lat between -90 and 90),
  lng           double precision check (lng between -180 and 180),
  country_code  text check (country_code ~ '^[A-Z]{2}$'),
  apple_id      text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint places_map_has_coordinates check (kind = 'own' or (lat is not null and lng is not null))
);

create index places_owner_idx on public.places (owner_user_id);
create unique index places_owner_apple_id_key on public.places (owner_user_id, apple_id)
  where apple_id is not null;

create trigger places_touch before update on public.places
  for each row execute function public.touch_updated_at();

alter table public.places enable row level security;

create policy places_select_own on public.places for select to authenticated
  using (owner_user_id = (select auth.uid()));
create policy places_insert_own on public.places for insert to authenticated
  with check (owner_user_id = (select auth.uid()));
create policy places_update_own on public.places for update to authenticated
  using (owner_user_id = (select auth.uid()))
  with check (owner_user_id = (select auth.uid()));

-- Nobody deletes a place from the app: a roll could still point at it.
-- They go with the account (on delete cascade).
revoke all on public.places from anon, authenticated;
grant select, insert, update on public.places to authenticated;

alter table public.rolls add column place_ids bigint[] not null default '{}';
create index rolls_place_ids_idx on public.rolls using gin (place_ids);

-- ── Names → ids ─────────────────────────────────────────────────────────────
-- Each name goes to the owner's place with that label (any casing), else to
-- one whose name in any language matches, the oldest first; else it becomes
-- a new own place. Used by the trigger and by the backfill.
create or replace function app_private.places_resolve(p_owner uuid, p_names text[])
returns bigint[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name text;
  v_id bigint;
  v_out bigint[] := '{}';
begin
  foreach v_name in array coalesce(p_names, '{}') loop
    v_name := btrim(v_name);
    continue when v_name is null or v_name = '';
    v_id := null;
    select p.id into v_id from public.places p
     where p.owner_user_id = p_owner and lower(p.label) = lower(v_name)
     order by p.id limit 1;
    if v_id is null then
      select p.id into v_id from public.places p
       where p.owner_user_id = p_owner
         and exists (select 1 from jsonb_each(p.names) n
                      where jsonb_typeof(n.value) = 'object'
                        and lower(n.value ->> 'name') = lower(v_name))
       order by p.id limit 1;
    end if;
    if v_id is null then
      insert into public.places (owner_user_id, kind, label)
      values (p_owner, 'own', v_name) returning id into v_id;
    end if;
    if not v_id = any (v_out) then
      v_out := v_out || v_id;
    end if;
  end loop;
  return v_out;
end
$$;

-- ── Ids → names ─────────────────────────────────────────────────────────────
-- The labels of these places, in this order. Refuses an id that is repeated
-- or is not the owner's.
create or replace function app_private.places_labels(p_owner uuid, p_ids bigint[])
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_out text[];
begin
  if (select count(distinct x) from unnest(p_ids) x) <> cardinality(p_ids)
     or exists (select 1 from unnest(p_ids) x
                 where x is null
                    or not exists (select 1 from public.places p
                                    where p.id = x and p.owner_user_id = p_owner)) then
    raise exception 'place not yours' using errcode = 'P0001';
  end if;
  select coalesce(array_agg(p.label order by u.ord), '{}') into v_out
    from unnest(p_ids) with ordinality as u(id, ord)
    join public.places p on p.id = u.id;
  return v_out;
end
$$;

create or replace function app_private.rolls_places_sync()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.place_ids := coalesce(new.place_ids, '{}');
  new.locations := coalesce(new.locations, '{}');
  if tg_op = 'INSERT' then
    if cardinality(new.place_ids) > 0 then
      new.locations := app_private.places_labels(new.owner_user_id, new.place_ids);
    else
      new.place_ids := app_private.places_resolve(new.owner_user_id, new.locations);
    end if;
  elsif new.place_ids is distinct from old.place_ids
     or new.owner_user_id is distinct from old.owner_user_id then
    new.locations := app_private.places_labels(new.owner_user_id, new.place_ids);
  elsif new.locations is distinct from old.locations
     -- A rename rewrites locations from the same ids: nothing to resolve.
     and new.locations is distinct from
         app_private.places_labels(new.owner_user_id, new.place_ids) then
    new.place_ids := app_private.places_resolve(new.owner_user_id, new.locations);
  end if;
  return new;
end
$$;

create trigger rolls_places_sync before insert or update on public.rolls
  for each row execute function app_private.rolls_places_sync();

-- A renamed place is renamed in the owner's rolls.
create or replace function app_private.places_label_sync()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.rolls r
     set locations = app_private.places_labels(r.owner_user_id, r.place_ids)
   where r.owner_user_id = new.owner_user_id
     and r.place_ids @> array[new.id];
  return null;
end
$$;

create trigger places_label_sync after update of label on public.places
  for each row when (new.label is distinct from old.label)
  execute function app_private.places_label_sync();

revoke all on function app_private.places_resolve(uuid, text[]) from public, anon, authenticated;
revoke all on function app_private.places_labels(uuid, bigint[]) from public, anon, authenticated;
revoke all on function app_private.rolls_places_sync() from public, anon, authenticated;
revoke all on function app_private.places_label_sync() from public, anon, authenticated;

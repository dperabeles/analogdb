-- Catálogo de lentes (ANA-218): modelos compartidos y moderados, como los de
-- cámara, y los lentes de cada persona que siguen a uno.
--
-- Un lente con modelo toma del catálogo marca, nombre, montura, focales y
-- apertura. Lo suyo (número de serie, activo, compra y las monturas donde lo
-- usa con adaptador) no se toca. Sin modelo, todo sigue como estaba.
--
-- Una propuesta la ven solo su autor y el admin. Apuntar un lente a la de otra
-- persona da el mismo error que un modelo que no existe.

-- ── Reglas ────────────────────────────────────────────────────────────────

-- La clave de un nombre: no cuentan mayúsculas, espacios ni signos, y «f/2.0»
-- es «f/2». La estrella sí cuenta: «Pentax-A* 300mm f/4» no es «Pentax-A
-- 300mm f/4».
create function app_private.lens_model_key(p_name text) returns text
language sql immutable set search_path = '' as $$
  select app_private.camera_model_key(regexp_replace(
    replace(replace(coalesce(p_name, ''), '*', 'star'), '★', 'star'), '(\d)\.0(?!\d)', '\1', 'g'))
$$;

-- Lo que alguien escribió como modelo, sin la marca repetida al inicio.
create function app_private.lens_typed_key(p_maker text, p_model text) returns text
language sql immutable set search_path = '' as $$
  select app_private.lens_model_key(
    case when lower(left(btrim(p_model), length(btrim(p_maker)) + 1)) = lower(btrim(p_maker)) || ' '
         then substr(btrim(p_model), length(btrim(p_maker)) + 2)
         else p_model end)
$$;

-- Las dos focales van juntas; la apertura en tele, solo en un zoom.
create function app_private.lens_optics_ok(p_focal_min integer, p_focal_max integer,
                                           p_aperture numeric, p_aperture_tele numeric)
returns boolean language sql immutable set search_path = '' as $$
  select (p_focal_min is null) = (p_focal_max is null)
     and (p_focal_min is null or (p_focal_min between 1 and 5000 and p_focal_max between p_focal_min and 5000))
     and (p_aperture is null or p_aperture between 0.5 and 64)
     and (p_aperture_tele is null
          or (p_aperture is not null and p_aperture_tele between p_aperture and 64
              and p_focal_min is not null and p_focal_max > p_focal_min))
$$;

-- ── Modelos de lente ──────────────────────────────────────────────────────

create table public.lens_models (
  id bigint generated always as identity primary key,
  manufacturer_id bigint not null references public.manufacturers(id),
  name text not null check (btrim(name) <> '' and length(name) <= 120),
  mount_id bigint not null references public.lens_mounts(id),
  -- Es zoom cuando son distintas.
  focal_min integer,
  focal_max integer,
  max_aperture numeric,
  max_aperture_tele numeric,
  year_from integer check (year_from between 1839 and 2100),
  year_to integer check (year_to between 1839 and 2100),
  source text not null default 'usuario' check (btrim(source) <> ''),
  source_ref text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'merged')),
  merged_into bigint references public.lens_models(id),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  constraint lens_models_optics check (
    app_private.lens_optics_ok(focal_min, focal_max, max_aperture, max_aperture_tele)),
  constraint lens_models_years check (year_to is null or year_from is null or year_to >= year_from),
  constraint lens_models_merged_has_target check ((status = 'merged') = (merged_into is not null))
);
-- El mismo nombre para otra montura es otro lente.
create unique index lens_models_approved_key
  on public.lens_models (manufacturer_id, app_private.lens_model_key(name), mount_id)
  where status = 'approved';
create unique index lens_models_own_key
  on public.lens_models (created_by, manufacturer_id, app_private.lens_model_key(name), mount_id)
  where status in ('pending', 'rejected');
create index lens_models_manufacturer_idx on public.lens_models (manufacturer_id);
create index lens_models_mount_idx on public.lens_models (mount_id);
create index lens_models_merged_into_idx on public.lens_models (merged_into);

alter table public.lens_models enable row level security;
create policy lens_models_select on public.lens_models
for select to authenticated
using (
  status = 'approved'
  or (created_by = (select auth.uid()) and status in ('pending', 'rejected'))
  or public.app_is_admin((select auth.uid()))
);
revoke all on public.lens_models from anon, authenticated;
grant select on public.lens_models to authenticated;

alter table public.catalog_changes drop constraint catalog_changes_entity_check;
alter table public.catalog_changes add constraint catalog_changes_entity_check
  check (entity in ('film_stock', 'manufacturer', 'lab', 'camera_model', 'lens_mount', 'lens_model'));

create function app_private.lens_model_snapshot(m public.lens_models) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('manufacturer_id', m.manufacturer_id, 'name', m.name,
    'mount_id', m.mount_id, 'focal_min', m.focal_min, 'focal_max', m.focal_max,
    'max_aperture', m.max_aperture, 'max_aperture_tele', m.max_aperture_tele,
    'year_from', m.year_from, 'year_to', m.year_to, 'status', m.status,
    'merged_into', m.merged_into, 'reviewed_by', m.reviewed_by, 'reviewed_at', m.reviewed_at)
$$;

-- «Lente integrado» es de la cámara, no de un lente.
create function app_private.lens_model_fields_ok(
  p_name text, p_mount_id bigint, p_focal_min integer, p_focal_max integer,
  p_aperture numeric, p_aperture_tele numeric, p_year_from integer, p_year_to integer)
returns boolean language sql stable security definer set search_path = '' as $$
  select app_private.lens_model_key(p_name) <> '' and length(p_name) <= 120
     and exists (select 1 from public.lens_mounts
                  where id = p_mount_id and status = 'approved'
                    and app_private.manufacturer_key(name) <> 'lenteintegrado')
     and app_private.lens_optics_ok(p_focal_min, p_focal_max, p_aperture, p_aperture_tele)
     and (p_year_from is null or p_year_from between 1839 and 2100)
     and (p_year_to is null or p_year_to between 1839 and 2100)
     and (p_year_from is null or p_year_to is null or p_year_to >= p_year_from)
$$;

-- ── El lente de cada persona sigue a su modelo ────────────────────────────

alter table public.lenses
  add column lens_model_id bigint references public.lens_models(id) on delete set null;
create index lenses_lens_model_idx on public.lenses (lens_model_id);

create function app_private.lenses_follow_model() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_model public.lens_models;
  v_maker text;
begin
  if new.lens_model_id is null then
    return new;
  end if;
  -- An id kept from before a merge (an app's cache) means its target.
  select m.* into v_model from public.lens_models m where m.id = new.lens_model_id;
  for i in 1..10 loop
    exit when v_model.id is null or v_model.status <> 'merged';
    select m.* into v_model from public.lens_models m where m.id = v_model.merged_into;
  end loop;
  if v_model.id is null
     or not (v_model.status = 'approved'
             or (v_model.created_by = new.owner_user_id
                 and v_model.status in ('pending', 'rejected'))) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  -- Nor a maker that is someone else's proposal.
  select m.name into v_maker from public.manufacturers m
   where m.id = v_model.manufacturer_id
     and (m.status = 'approved'
          or (m.created_by = new.owner_user_id and m.status in ('pending', 'rejected')));
  if v_maker is null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  new.lens_model_id := v_model.id;
  new.maker := v_maker;
  new.model := v_model.name;
  select name into new.mount from public.lens_mounts where id = v_model.mount_id;
  -- What the catalogue does not know stays as the owner wrote it.
  if v_model.focal_min is not null then
    new.focal_min := v_model.focal_min;
    new.focal_max := v_model.focal_max;
    new.is_zoom := v_model.focal_max > v_model.focal_min;
  end if;
  if v_model.max_aperture is not null then
    new.max_aperture := v_model.max_aperture;
    new.max_aperture_tele := v_model.max_aperture_tele;
  end if;
  return new;
end;
$$;

-- Lo que se guarda de un lente antes de emparejarlo, para poder deshacer.
create function app_private.lens_written(l public.lenses) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('maker', l.maker, 'model', l.model, 'mount', l.mount,
    'is_zoom', l.is_zoom, 'focal_min', l.focal_min, 'focal_max', l.focal_max,
    'max_aperture', l.max_aperture, 'max_aperture_tele', l.max_aperture_tele,
    'adapted_mounts', to_jsonb(l.adapted_mounts))
$$;

create table app_private.lens_matches (
  id bigint generated always as identity primary key,
  batch uuid not null,
  -- Diferida: al ligarse solo, el registro se escribe antes que el lente.
  lens_id bigint not null references public.lenses(id) on delete cascade deferrable initially deferred,
  owner_user_id uuid not null,
  model_id bigint not null,
  before jsonb not null,
  -- La lista de adaptables que quedó: si su dueño la cambia después, deshacer
  -- la respeta.
  adapted_after text[],
  matched_by uuid,
  matched_at timestamptz not null default now(),
  undone_at timestamptz
);
create index lens_matches_batch_idx on app_private.lens_matches (batch);
create index lens_matches_lens_idx on app_private.lens_matches (lens_id);
revoke all on app_private.lens_matches from public, anon, authenticated;

-- Los que se quedaron como estaban al emparejar su grupo: ya no se ofrecen.
create table app_private.lens_match_hidden (
  lens_id bigint primary key references public.lenses(id) on delete cascade,
  batch uuid not null,
  hidden_by uuid,
  hidden_at timestamptz not null default now()
);
create index lens_match_hidden_batch_idx on app_private.lens_match_hidden (batch);
revoke all on app_private.lens_match_hidden from public, anon, authenticated;

-- El modelo aprobado con esa marca, ese nombre y esa montura, o ninguno.
create function app_private.lens_text_model(p_maker text, p_model text, p_mount text) returns bigint
language sql stable security definer set search_path = '' as $$
  select m.id
    from public.lens_models m
    join public.manufacturers mf on mf.id = m.manufacturer_id
    join public.lens_mounts mt on mt.id = m.mount_id
   where m.status = 'approved'
     and app_private.manufacturer_key(mf.name) = app_private.manufacturer_key(p_maker)
     and mt.name = app_private.lens_mount_named(p_mount)
     and app_private.lens_model_key(m.name) in (
           app_private.lens_model_key(p_model), app_private.lens_typed_key(p_maker, p_model))
   order by m.id
   limit 1
$$;

create function app_private.lenses_link_by_key() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_model bigint;
begin
  if new.lens_model_id is not null
     or coalesce(current_setting('app.lens_keep_text', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and new.maker is not distinct from old.maker
     and new.model is not distinct from old.model
     and new.mount is not distinct from old.mount then
    return new;
  end if;
  v_model := app_private.lens_text_model(new.maker, new.model, new.mount);
  if v_model is null then
    return new;
  end if;
  -- One per model per person, and never the very name of another of theirs.
  if exists (
    select 1 from public.lenses o
      join public.lens_models m on m.id = v_model
      join public.manufacturers mf on mf.id = m.manufacturer_id
      join public.lens_mounts mt on mt.id = m.mount_id
     where o.owner_user_id = new.owner_user_id
       and o.id is distinct from new.id
       and (o.lens_model_id = v_model
            or o.match_key = public.gear_match_key(mf.name, m.name, mt.name))
  ) then
    return new;
  end if;
  insert into app_private.lens_matches (batch, lens_id, owner_user_id, model_id, before, adapted_after, matched_by)
  values (gen_random_uuid(), new.id, new.owner_user_id, v_model, app_private.lens_written(new),
          new.adapted_mounts, null);
  new.lens_model_id := v_model;
  return new;
end;
$$;

create or replace function public.gear_normalize_lens() returns trigger
language plpgsql as $$
begin
  if new.lens_model_id is null then
    new.maker := public.normalize_gear_maker(new.maker);
  end if;
  new.match_key := public.gear_match_key(new.maker, new.model, new.mount);
  return new;
end;
$$;

-- En orden alfabético: ligar, seguir al modelo, y luego la lista de
-- adaptables, que necesita la montura ya puesta. Un disparador «of» mira las
-- columnas del UPDATE, no las que cambió otro disparador: por eso la lista
-- nombra también las que pueden traer un modelo.
create trigger lenses_a_link_by_key before insert or update on public.lenses
for each row execute function app_private.lenses_link_by_key();
create trigger lenses_aa_follow_model before insert or update on public.lenses
for each row execute function app_private.lenses_follow_model();
drop trigger lenses_adapted_mounts on public.lenses;
create trigger lenses_adapted_mounts
before insert or update of adapted_mounts, mount, maker, model, lens_model_id on public.lenses
for each row execute function app_private.lens_adapted_mounts();

create function app_private.lens_models_follow(p_models bigint[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.lenses set lens_model_id = lens_model_id
   where lens_model_id = any (p_models);
exception when unique_violation then
  raise exception 'gear_collision' using errcode = 'P1115';
end;
$$;

create function app_private.manufacturer_lenses_follow(p_maker bigint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform app_private.lens_models_follow(
    array(select id from public.lens_models where manufacturer_id = p_maker));
end;
$$;

-- Pasa lentes a un modelo. Si la montura cambia, p_keep dice si la que tenían
-- queda como adaptable. Nulo es «solo para quien tiene una cámara de esa
-- montura»: así una corrección del catálogo no le quita a nadie un lente de la
-- lista. Devuelve la lista de antes y la de después, para deshacer.
create function app_private.lenses_to_model(p_ids bigint[], p_model bigint, p_keep boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_out jsonb;
begin
  with held as materialized (
    select id, adapted_mounts as before from public.lenses where id = any (p_ids) for update
  ), moved as (
    update public.lenses l
       set lens_model_id = p_model,
           adapted_mounts = l.adapted_mounts || case
             when coalesce(p_keep, exists (
               select 1 from public.cameras c
                where c.owner_user_id = l.owner_user_id
                  and app_private.manufacturer_key(c.mount) = app_private.manufacturer_key(l.mount)))
             then array_remove(array[app_private.lens_mount_named(l.mount)], null)
             else '{}'::text[] end
      from held where l.id = held.id
    returning l.id, held.before, l.adapted_mounts as after
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', id, 'before', to_jsonb(before), 'after', to_jsonb(after)) order by id), '[]')
    into v_out from moved;
  return v_out;
exception when unique_violation then
  raise exception 'gear_collision' using errcode = 'P1115';
end;
$$;

-- Personas con un lente de p_from y otro que ya se llama como p_into.
create function app_private.lens_model_collisions(p_from bigint, p_into bigint) returns integer
language sql stable security definer set search_path = '' as $$
  select count(distinct l.owner_user_id)::integer
    from public.lenses l
    join public.lens_models t on t.id = p_into
    join public.manufacturers tm on tm.id = t.manufacturer_id
    join public.lens_mounts tt on tt.id = t.mount_id
   where l.lens_model_id = p_from
     and exists (select 1 from public.lenses d
                  where d.owner_user_id = l.owner_user_id and d.id <> l.id
                    and d.match_key = public.gear_match_key(tm.name, t.name, tt.name))
$$;

-- ── Proponer ──────────────────────────────────────────────────────────────

create function public.propose_lens_model(
  p_manufacturer_id bigint, p_name text, p_mount_id bigint,
  p_focal_min integer default null, p_focal_max integer default null,
  p_max_aperture numeric default null, p_max_aperture_tele numeric default null,
  p_year_from integer default null, p_year_to integer default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := app_private.require_approved();
  v_maker public.manufacturers;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_key text := app_private.lens_model_key(v_name);
  v_id bigint;
begin
  -- A mount merged after the app read it means the mount it went into.
  p_mount_id := app_private.lens_mount_live(p_mount_id);
  select * into v_maker from public.manufacturers m
   where m.id = p_manufacturer_id
     and (m.status = 'approved'
          or (m.created_by = v_user and m.status in ('pending', 'rejected')));
  if not found
     or not app_private.lens_model_fields_ok(v_name, p_mount_id, p_focal_min, p_focal_max,
              p_max_aperture, p_max_aperture_tele, p_year_from, p_year_to) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(
    'lens_model:' || v_maker.id || ':' || p_mount_id || ':' || v_key, 0));
  select id into v_id from public.lens_models
   where status = 'approved' and manufacturer_id = v_maker.id and mount_id = p_mount_id
     and app_private.lens_model_key(name) = v_key;
  if found then return v_id; end if;
  select id into v_id from public.lens_models
   where created_by = v_user and status in ('pending', 'rejected')
     and manufacturer_id = v_maker.id and mount_id = p_mount_id
     and app_private.lens_model_key(name) = v_key;
  if found then return v_id; end if;
  insert into public.lens_models
    (manufacturer_id, name, mount_id, focal_min, focal_max, max_aperture, max_aperture_tele,
     year_from, year_to, source, status, created_by)
  values (v_maker.id, v_name, p_mount_id, p_focal_min, p_focal_max, p_max_aperture,
          p_max_aperture_tele, p_year_from, p_year_to, 'usuario', 'pending', v_user)
  returning id into v_id;
  return v_id;
end;
$$;

-- ── Moderar ───────────────────────────────────────────────────────────────

create function public.admin_lens_model_update(
  p_id bigint, p_manufacturer_id bigint, p_name text, p_mount_id bigint,
  p_focal_min integer, p_focal_max integer, p_max_aperture numeric, p_max_aperture_tele numeric,
  p_year_from integer, p_year_to integer)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := app_private.require_admin();
  v_model public.lens_models;
  v_before jsonb;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_lenses jsonb;
  v_change bigint;
begin
  p_mount_id := app_private.lens_mount_live(p_mount_id);
  select * into v_model from public.lens_models where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  v_before := app_private.lens_model_snapshot(v_model);
  if v_model.status not in ('pending', 'approved', 'rejected') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  if not exists (select 1 from public.manufacturers m
                  where m.id = p_manufacturer_id
                    and (m.status = 'approved'
                         or (v_model.status in ('pending', 'rejected')
                             and m.status in ('pending', 'rejected')
                             and m.created_by = v_model.created_by)))
     or not app_private.lens_model_fields_ok(v_name, p_mount_id, p_focal_min, p_focal_max,
              p_max_aperture, p_max_aperture_tele, p_year_from, p_year_to) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  begin
    update public.lens_models
       set manufacturer_id = p_manufacturer_id, name = v_name, mount_id = p_mount_id,
           focal_min = p_focal_min, focal_max = p_focal_max, max_aperture = p_max_aperture,
           max_aperture_tele = p_max_aperture_tele, year_from = p_year_from, year_to = p_year_to
     where id = p_id
    returning * into v_model;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  v_lenses := app_private.lenses_to_model(
    array(select id from public.lenses where lens_model_id = p_id), p_id, null);
  insert into public.catalog_changes (entity, entity_id, action, before, after, moved, changed_by)
  values ('lens_model', p_id, 'edit', v_before, app_private.lens_model_snapshot(v_model),
          jsonb_build_object('lenses', v_lenses), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;

create function public.admin_lens_model_merge_preview(p_from bigint, p_into bigint) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform app_private.require_admin();
  return jsonb_build_object(
    'lenses', (select count(*) from public.lenses where lens_model_id = p_from),
    'people', (select count(distinct owner_user_id) from public.lenses where lens_model_id = p_from),
    'collisions', app_private.lens_model_collisions(p_from, p_into));
end;
$$;

create function public.admin_lens_model_merge(p_from bigint, p_into bigint) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.lens_models;
  v_into public.lens_models;
  v_lenses jsonb;
  v_change bigint;
begin
  if p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_from from public.lens_models where id = p_from for update;
  select * into v_into from public.lens_models where id = p_into for update;
  if v_from.id is null or v_into.id is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_from.status = 'merged' or v_into.status <> 'approved' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  if app_private.lens_model_collisions(p_from, p_into) > 0 then
    raise exception 'gear_collision' using errcode = 'P1115';
  end if;
  v_lenses := app_private.lenses_to_model(
    array(select id from public.lenses where lens_model_id = p_from), p_into, null);
  update public.lens_models
     set status = 'merged', merged_into = p_into, reviewed_by = v_admin, reviewed_at = now()
   where id = p_from;
  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('lens_model', p_from, 'merge', p_into, app_private.lens_model_snapshot(v_from),
          app_private.lens_model_snapshot((select m from public.lens_models m where m.id = p_from)),
          jsonb_build_object('lenses', v_lenses), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;

create function public.admin_lens_model_undo_merge(p_change_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
begin
  select * into v_change from public.catalog_changes
   where id = p_change_id and entity = 'lens_model' and action = 'merge'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_change.undone_at is not null then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  -- Primero el modelo: el disparador de lentes solo acepta uno visible.
  update public.lens_models
     set status = v_change.before ->> 'status',
         merged_into = (v_change.before ->> 'merged_into')::bigint,
         reviewed_by = (v_change.before ->> 'reviewed_by')::uuid,
         reviewed_at = (v_change.before ->> 'reviewed_at')::timestamptz
   where id = v_change.entity_id and status = 'merged' and merged_into = v_change.target_id;
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.lenses l
       set lens_model_id = v_change.entity_id,
           adapted_mounts = case when to_jsonb(l.adapted_mounts) = x -> 'after'
                                 then array(select jsonb_array_elements_text(x -> 'before'))
                                 else l.adapted_mounts end
      from jsonb_array_elements(v_change.moved -> 'lenses') x
     where l.id = (x ->> 'id')::bigint and l.lens_model_id = v_change.target_id;
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;

create function public.admin_lens_model_review(p_id bigint, p_decision text) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := app_private.require_admin();
  v_model public.lens_models;
  v_target bigint;
begin
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_model from public.lens_models where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_model.status not in ('pending', 'rejected') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(
    'lens_model:' || v_model.manufacturer_id || ':' || v_model.mount_id || ':'
      || app_private.lens_model_key(v_model.name), 0));
  if p_decision = 'rejected' then
    update public.lens_models
       set status = 'rejected', reviewed_by = v_admin, reviewed_at = now()
     where id = p_id;
    return null;
  end if;
  if not exists (select 1 from public.manufacturers
                  where id = v_model.manufacturer_id and status = 'approved') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  select id into v_target from public.lens_models
   where status = 'approved' and manufacturer_id = v_model.manufacturer_id
     and mount_id = v_model.mount_id
     and app_private.lens_model_key(name) = app_private.lens_model_key(v_model.name);
  if found then
    return public.admin_lens_model_merge(p_id, v_target);
  end if;
  update public.lens_models
     set status = 'approved', reviewed_by = v_admin, reviewed_at = now()
   where id = p_id;
  return null;
end;
$$;

-- ── Emparejar lo escrito a mano ───────────────────────────────────────────

create function app_private.lens_text_key(p_maker text, p_model text, p_mount text) returns text
language sql stable security definer set search_path = '' as $$
  select app_private.manufacturer_key(p_maker) || '|' || app_private.lens_typed_key(p_maker, p_model)
      || '|' || app_private.manufacturer_key(coalesce(app_private.lens_mount_named(p_mount), p_mount))
$$;

-- Qué modelo podría ser: el mismo nombre; si no, uno dentro del otro, sin
-- contar «mm» ni «f»; si no, misma marca, focales y apertura. En cada caso,
-- primero el de su montura. La apertura va al final porque varios la comparten
-- y se escribe mal más seguido que el nombre.
create function app_private.lens_text_suggestion(
  p_maker text, p_model text, p_mount text,
  p_focal_min integer, p_focal_max integer, p_aperture numeric) returns bigint
language sql stable security definer set search_path = '' as $$
  with typed as (select app_private.lens_typed_key(p_maker, p_model) k),
  c as (
    select m.id, app_private.lens_model_key(m.name) mk, t.k,
           mt.name is not distinct from app_private.lens_mount_named(p_mount) as same_mount,
           coalesce(m.focal_min = p_focal_min and m.focal_max = coalesce(p_focal_max, p_focal_min)
             and m.max_aperture = p_aperture, false) as same_optics
      from public.lens_models m
      join public.manufacturers mf on mf.id = m.manufacturer_id
      join public.lens_mounts mt on mt.id = m.mount_id
      cross join typed t
     where m.status = 'approved'
       and app_private.manufacturer_key(mf.name) = app_private.manufacturer_key(p_maker)
  ), l as (
    select c.*, regexp_replace(replace(mk, 'mm', ''), 'f(\d)', '\1', 'g') lm,
           regexp_replace(replace(k, 'mm', ''), 'f(\d)', '\1', 'g') lk
      from c
  ), n as (
    select l.*, least(length(lm), length(lk)) >= 3
                and (strpos(lk, lm) > 0 or strpos(lm, lk) > 0) as inside
      from l
  )
  select id from n
   where mk = k or inside or same_optics
   order by (mk = k) desc, inside desc, same_optics desc, same_mount desc,
            abs(length(mk) - length(k)), id
   limit 1
$$;

create function app_private.match_lenses(p_ids bigint[], p_model bigint, p_keep boolean, p_batch uuid, p_by uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  r public.lenses;
  v_moved jsonb;
  v_n integer := 0;
begin
  for r in
    select l.* from public.lenses l
     where l.id = any (p_ids) and l.lens_model_id is null
     order by l.id
     for update
  loop
    continue when exists (
      select 1 from public.lenses o
       where o.owner_user_id = r.owner_user_id and o.lens_model_id = p_model);
    begin
      v_moved := app_private.lenses_to_model(array[r.id], p_model, p_keep);
    exception when sqlstate 'P1115' then
      continue;
    end;
    insert into app_private.lens_matches (batch, lens_id, owner_user_id, model_id, before, adapted_after, matched_by)
    values (p_batch, r.id, r.owner_user_id, p_model, app_private.lens_written(r),
            array(select jsonb_array_elements_text(v_moved -> 0 -> 'after')), p_by);
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

-- Después de cada tanda del catálogo: los que son exactamente un modelo.
create function app_private.match_lenses_by_key() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_batch uuid := gen_random_uuid();
  v_n integer := 0;
  r record;
begin
  for r in
    select s.mid, array_agg(s.id order by s.id) ids
      from (select l.id, app_private.lens_text_model(l.maker, l.model, l.mount) mid
              from public.lenses l where l.lens_model_id is null) s
     where s.mid is not null
     group by s.mid
  loop
    v_n := v_n + app_private.match_lenses(r.ids, r.mid, false, v_batch, null);
  end loop;
  return v_n;
end;
$$;

-- Lo escrito y cuántas personas lo tienen; nunca quién.
create function public.admin_unmatched_lenses()
returns table (maker text, model text, mount text, focal_min integer, focal_max integer,
               max_aperture numeric, lenses bigint, people bigint, suggestion_id bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform app_private.require_admin();
  return query
    with g as (
      select app_private.lens_text_key(l.maker, l.model, l.mount) k,
             min(l.maker) maker, min(l.model) model, min(l.mount) mount,
             min(l.focal_min) focal_min, max(l.focal_max) focal_max, min(l.max_aperture) max_aperture,
             count(*) lenses, count(distinct l.owner_user_id) people
        from public.lenses l
       where l.lens_model_id is null
         and not exists (select 1 from app_private.lens_match_hidden h where h.lens_id = l.id)
       group by 1
    )
    select g.maker, g.model, g.mount, g.focal_min, g.focal_max, g.max_aperture, g.lenses, g.people,
           app_private.lens_text_suggestion(g.maker, g.model, g.mount, g.focal_min, g.focal_max, g.max_aperture)
      from g
     order by lower(coalesce(g.maker, '')), lower(coalesce(g.model, ''));
end;
$$;

create function public.admin_match_lenses(p_maker text, p_model text, p_mount text, p_model_id bigint,
                                          p_keep_mount boolean default true)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := app_private.require_admin();
  v_batch uuid := gen_random_uuid();
  v_key text := app_private.lens_text_key(p_maker, p_model, p_mount);
  v_ids bigint[];
  v_n integer;
begin
  if p_keep_mount is null
     or not exists (select 1 from public.lens_models where id = p_model_id and status = 'approved') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select array_agg(l.id order by l.id) into v_ids
    from public.lenses l
   where l.lens_model_id is null
     and app_private.lens_text_key(l.maker, l.model, l.mount) = v_key
     and not exists (select 1 from app_private.lens_match_hidden h where h.lens_id = l.id);
  if v_ids is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  v_n := app_private.match_lenses(v_ids, p_model_id, p_keep_mount, v_batch, v_admin);
  if v_n > 0 then
    insert into app_private.lens_match_hidden (lens_id, batch, hidden_by)
    select l.id, v_batch, v_admin
      from public.lenses l
     where l.id = any (v_ids) and l.lens_model_id is null
    on conflict (lens_id) do nothing;
  end if;
  return jsonb_build_object('batch', v_batch, 'matched', v_n,
                            'skipped', cardinality(v_ids) - v_n);
end;
$$;

create function public.admin_lens_match_undo(p_batch uuid) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_admin uuid := app_private.require_admin();
  r app_private.lens_matches;
  v_n integer := 0;
begin
  perform set_config('app.lens_keep_text', 'on', true);
  for r in
    select * from app_private.lens_matches
     where batch = p_batch and undone_at is null
     order by id
     for update
  loop
    begin
      update public.lenses l
         set lens_model_id = null,
             maker = r.before ->> 'maker',
             model = r.before ->> 'model',
             mount = r.before ->> 'mount',
             is_zoom = (r.before ->> 'is_zoom')::boolean,
             focal_min = (r.before ->> 'focal_min')::integer,
             focal_max = (r.before ->> 'focal_max')::integer,
             max_aperture = (r.before ->> 'max_aperture')::numeric,
             max_aperture_tele = (r.before ->> 'max_aperture_tele')::numeric,
             adapted_mounts = case when l.adapted_mounts = r.adapted_after
                                   then array(select jsonb_array_elements_text(r.before -> 'adapted_mounts'))
                                   else l.adapted_mounts end
       where l.id = r.lens_id and l.lens_model_id = r.model_id;
    exception when unique_violation then
      raise exception 'gear_collision' using errcode = 'P1115';
    end;
    if found then
      v_n := v_n + 1;
    end if;
    update app_private.lens_matches set undone_at = now() where id = r.id;
  end loop;
  delete from app_private.lens_match_hidden where batch = p_batch;
  perform set_config('app.lens_keep_text', '', true);
  return v_n;
end;
$$;

-- ── Fabricantes y monturas arrastran también los lentes ────────────────────

CREATE OR REPLACE FUNCTION public.admin_manufacturer_merge(p_from bigint, p_into bigint) RETURNS bigint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.manufacturers;
  v_into public.manufacturers;
  v_films jsonb;
  v_models jsonb;
  v_lens_models jsonb;
  v_change bigint;
begin
  if p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_from from public.manufacturers where id = p_from for update;
  select * into v_into from public.manufacturers where id = p_into for update;
  if v_from.id is null or v_into.id is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_from.status = 'merged' or v_into.status <> 'approved' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  v_films := coalesce((select jsonb_agg(id) from public.film_stocks where manufacturer_id = p_from), '[]');
  v_models := coalesce((select jsonb_agg(id) from public.camera_models where manufacturer_id = p_from), '[]');
  v_lens_models := coalesce((select jsonb_agg(id) from public.lens_models where manufacturer_id = p_from), '[]');
  begin
    update public.film_stocks set manufacturer_id = p_into where manufacturer_id = p_from;
    update public.camera_models set manufacturer_id = p_into where manufacturer_id = p_from;
    update public.lens_models set manufacturer_id = p_into where manufacturer_id = p_from;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.manufacturer_cameras_follow(p_into);
  perform app_private.manufacturer_lenses_follow(p_into);
  update public.manufacturers
     set status = 'merged', merged_into = p_into, reviewed_by = v_admin, reviewed_at = now()
   where id = p_from;
  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('manufacturer', p_from, 'merge', p_into, app_private.manufacturer_snapshot(v_from),
          app_private.manufacturer_snapshot((select m from public.manufacturers m where m.id = p_from)),
          jsonb_build_object('films', v_films, 'camera_models', v_models, 'lens_models', v_lens_models), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;

CREATE OR REPLACE FUNCTION public.admin_manufacturer_merge_preview(p_from bigint, p_into bigint) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_into text;
begin
  perform app_private.require_admin();
  select name into v_into from public.manufacturers where id = p_into;
  return jsonb_build_object(
    'films', (select count(*) from public.film_stocks where manufacturer_id = p_from),
    'camera_models', (select count(*) from public.camera_models where manufacturer_id = p_from),
    'cameras', (select count(*) from public.cameras c join public.camera_models m on m.id = c.camera_model_id
                 where m.manufacturer_id = p_from),
    'lens_models', (select count(*) from public.lens_models where manufacturer_id = p_from),
    'lenses', (select count(*) from public.lenses l join public.lens_models m on m.id = l.lens_model_id
                where m.manufacturer_id = p_from),
    'collisions', (select count(*) from (
                     select c.owner_user_id
                       from public.cameras c join public.camera_models m on m.id = c.camera_model_id
                      where m.manufacturer_id = p_from
                        and exists (select 1 from public.cameras d
                                     where d.owner_user_id = c.owner_user_id and d.id <> c.id
                                       and d.match_key = public.gear_match_key(v_into, m.name))
                     union
                     select l.owner_user_id
                       from public.lenses l
                       join public.lens_models m on m.id = l.lens_model_id
                       join public.lens_mounts mt on mt.id = m.mount_id
                      where m.manufacturer_id = p_from
                        and exists (select 1 from public.lenses d
                                     where d.owner_user_id = l.owner_user_id and d.id <> l.id
                                       and d.match_key = public.gear_match_key(v_into, m.name, mt.name))) p));
end;
$$;

CREATE OR REPLACE FUNCTION public.admin_manufacturer_undo_merge(p_change_id bigint) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
begin
  select * into v_change from public.catalog_changes
   where id = p_change_id and entity = 'manufacturer' and action = 'merge'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_change.undone_at is not null then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  -- Back to a proposal, while something it carried was approved since: the
  -- proposal's name would reach everyone who uses that film, camera or lens.
  if v_change.before ->> 'status' <> 'approved'
     and (exists (select 1 from public.film_stocks f
                   where f.status = 'approved'
                     and f.id in (select (x)::bigint from jsonb_array_elements_text(v_change.moved -> 'films') x))
          or exists (select 1 from public.camera_models c
                      where c.status = 'approved'
                        and c.id in (select (x)::bigint from jsonb_array_elements_text(
                                       coalesce(v_change.moved -> 'camera_models', '[]')) x))
          or exists (select 1 from public.lens_models c
                      where c.status = 'approved'
                        and c.id in (select (x)::bigint from jsonb_array_elements_text(
                                       coalesce(v_change.moved -> 'lens_models', '[]')) x))) then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  update public.manufacturers
     set status = v_change.before ->> 'status', merged_into = null,
         reviewed_by = (v_change.before ->> 'reviewed_by')::uuid,
         reviewed_at = (v_change.before ->> 'reviewed_at')::timestamptz
   where id = v_change.entity_id and status = 'merged' and merged_into = v_change.target_id;
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.film_stocks set manufacturer_id = v_change.entity_id
     where manufacturer_id = v_change.target_id
       and id in (select (x)::bigint from jsonb_array_elements_text(v_change.moved -> 'films') x);
    update public.camera_models set manufacturer_id = v_change.entity_id
     where manufacturer_id = v_change.target_id
       and id in (select (x)::bigint from jsonb_array_elements_text(
                    coalesce(v_change.moved -> 'camera_models', '[]')) x);
    update public.lens_models set manufacturer_id = v_change.entity_id
     where manufacturer_id = v_change.target_id
       and id in (select (x)::bigint from jsonb_array_elements_text(
                    coalesce(v_change.moved -> 'lens_models', '[]')) x);
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.manufacturer_cameras_follow(v_change.entity_id);
  perform app_private.manufacturer_lenses_follow(v_change.entity_id);
  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;

CREATE OR REPLACE FUNCTION public.admin_manufacturer_update(p_id bigint, p_name text) RETURNS bigint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_before public.manufacturers;
  v_after public.manufacturers;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_change bigint;
begin
  if v_name = '' or length(v_name) > 80 or app_private.manufacturer_key(v_name) = '' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_before from public.manufacturers where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_before.status = 'merged' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.manufacturers set name = v_name where id = p_id returning * into v_after;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.manufacturer_films_follow(p_id);
  perform app_private.manufacturer_cameras_follow(p_id);
  perform app_private.manufacturer_lenses_follow(p_id);
  insert into public.catalog_changes (entity, entity_id, action, before, after, changed_by)
  values ('manufacturer', p_id, 'edit', app_private.manufacturer_snapshot(v_before),
          app_private.manufacturer_snapshot(v_after), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;

CREATE OR REPLACE FUNCTION public.catalog_manufacturers(p_kind text) RETURNS SETOF public.manufacturers
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
begin
  if p_kind is null or p_kind not in ('film', 'camera', 'lens') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  return query
  select m.* from public.manufacturers m
   where (m.status in ('pending', 'rejected') and m.created_by = (select auth.uid()))
      or (m.status = 'approved' and p_kind = 'film'
          and exists (select 1 from public.film_stocks f
                       where f.manufacturer_id = m.id and f.status = 'approved'))
      or (m.status = 'approved' and p_kind = 'camera'
          and exists (select 1 from public.camera_models c
                       where c.manufacturer_id = m.id and c.status = 'approved'))
      or (m.status = 'approved' and p_kind = 'lens'
          and exists (select 1 from public.lens_models l
                       where l.manufacturer_id = m.id and l.status = 'approved'))
   order by m.name;
end;
$$;

CREATE OR REPLACE FUNCTION public.admin_lens_mount_update(p_id bigint, p_name text) RETURNS bigint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_before public.lens_mounts;
  v_after public.lens_mounts;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_change bigint;
begin
  if v_name = '' or length(v_name) > 60 or app_private.manufacturer_key(v_name) = '' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_before from public.lens_mounts where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_before.status = 'merged' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.lens_mounts set name = v_name where id = p_id returning * into v_after;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  update public.lenses
     set adapted_mounts = array_replace(adapted_mounts, v_before.name, v_name)
   where v_before.name = any (adapted_mounts);
  perform app_private.camera_models_follow(
    array(select id from public.camera_models where mount_id = p_id));
  perform app_private.lens_models_follow(
    array(select id from public.lens_models where mount_id = p_id));
  -- What was written by hand follows too: the app offers a lens by the name of
  -- its mount.
  update public.cameras set mount = v_name
   where camera_model_id is null and mount = v_before.name;
  begin
    update public.lenses set mount = v_name
     where lens_model_id is null and mount = v_before.name;
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  insert into public.catalog_changes (entity, entity_id, action, before, after, changed_by)
  values ('lens_mount', p_id, 'edit', app_private.lens_mount_snapshot(v_before),
          app_private.lens_mount_snapshot(v_after), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;

CREATE OR REPLACE FUNCTION public.admin_lens_mount_merge(p_from bigint, p_into bigint) RETURNS bigint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.lens_mounts;
  v_into public.lens_mounts;
  v_models bigint[];
  v_lens_models bigint[];
  v_text_cameras bigint[];
  v_text_lenses bigint[];
  v_lenses jsonb;
  v_change bigint;
begin
  if p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_from from public.lens_mounts where id = p_from for update;
  select * into v_into from public.lens_mounts where id = p_into for update;
  if v_from.id is null or v_into.id is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_from.status = 'merged' or v_into.status <> 'approved' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  v_models := array(select id from public.camera_models where mount_id = p_from);
  v_lens_models := array(select id from public.lens_models where mount_id = p_from);
  v_text_cameras := array(select id from public.cameras
                           where camera_model_id is null and mount = v_from.name);
  v_text_lenses := array(select id from public.lenses
                          where lens_model_id is null and mount = v_from.name);
  -- The lists this changes: with the merged mount, or of a lens of it that is
  -- also used on the target. Both versions are kept, so undoing leaves alone a
  -- list its owner changed after.
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'before', to_jsonb(adapted_mounts)) order by id), '[]')
    into v_lenses
    from (select id, adapted_mounts from public.lenses
           where v_from.name = any (adapted_mounts)
              or (mount = v_from.name and v_into.name = any (adapted_mounts))
           for update) l;
  begin
    update public.lens_models set mount_id = p_into where mount_id = p_from;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  update public.camera_models set mount_id = p_into where mount_id = p_from;
  update public.lens_mounts set status = 'merged', merged_into = p_into where id = p_from;
  perform app_private.camera_models_follow(v_models);
  perform app_private.lens_models_follow(v_lens_models);
  update public.cameras set mount = v_into.name where id = any (v_text_cameras);
  begin
    update public.lenses set mount = v_into.name where id = any (v_text_lenses);
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  -- The trigger reads the merged name as its target.
  update public.lenses set adapted_mounts = adapted_mounts
   where v_from.name = any (adapted_mounts);
  select coalesce(jsonb_agg(x || jsonb_build_object('after', to_jsonb(l.adapted_mounts)) order by l.id), '[]')
    into v_lenses
    from jsonb_array_elements(v_lenses) x join public.lenses l on l.id = (x ->> 'id')::bigint;
  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('lens_mount', p_from, 'merge', p_into, app_private.lens_mount_snapshot(v_from),
          app_private.lens_mount_snapshot((select m from public.lens_mounts m where m.id = p_from)),
          jsonb_build_object('models', to_jsonb(v_models), 'lens_models', to_jsonb(v_lens_models),
            'text_cameras', to_jsonb(v_text_cameras), 'text_lenses', to_jsonb(v_text_lenses),
            'lenses', v_lenses), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;

CREATE OR REPLACE FUNCTION public.admin_lens_mount_undo_merge(p_change_id bigint) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
  v_models bigint[];
  v_lens_models bigint[];
  v_name text;
  v_target text;
begin
  select * into v_change from public.catalog_changes
   where id = p_change_id and entity = 'lens_mount' and action = 'merge'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_change.undone_at is not null then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  update public.lens_mounts set status = 'approved', merged_into = null
   where id = v_change.entity_id and status = 'merged' and merged_into = v_change.target_id;
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  v_models := array(select (x)::bigint from jsonb_array_elements_text(v_change.moved -> 'models') x);
  update public.camera_models set mount_id = v_change.entity_id
   where mount_id = v_change.target_id and id = any (v_models);
  perform app_private.camera_models_follow(v_models);
  v_lens_models := array(select (x)::bigint from jsonb_array_elements_text(
                           coalesce(v_change.moved -> 'lens_models', '[]')) x);
  begin
    update public.lens_models set mount_id = v_change.entity_id
     where mount_id = v_change.target_id and id = any (v_lens_models);
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.lens_models_follow(v_lens_models);
  select name into v_name from public.lens_mounts where id = v_change.entity_id;
  select name into v_target from public.lens_mounts where id = v_change.target_id;
  update public.cameras set mount = v_name
   where camera_model_id is null and mount = v_target
     and id in (select (x)::bigint from jsonb_array_elements_text(
                  coalesce(v_change.moved -> 'text_cameras', '[]')) x);
  begin
    update public.lenses set mount = v_name
     where lens_model_id is null and mount = v_target
       and id in (select (x)::bigint from jsonb_array_elements_text(
                    coalesce(v_change.moved -> 'text_lenses', '[]')) x);
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  update public.lenses l
     set adapted_mounts = array(select jsonb_array_elements_text(x -> 'before'))
    from jsonb_array_elements(coalesce(v_change.moved -> 'lenses', '[]')) x
   where l.id = (x ->> 'id')::bigint and to_jsonb(l.adapted_mounts) = x -> 'after';
  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;

-- ── Permisos ──────────────────────────────────────────────────────────────

revoke all on function app_private.lens_model_key(text) from public, anon, authenticated;
revoke all on function app_private.lens_typed_key(text, text) from public, anon, authenticated;
revoke all on function app_private.lens_optics_ok(integer, integer, numeric, numeric) from public, anon, authenticated;
revoke all on function app_private.lens_model_snapshot(public.lens_models) from public, anon, authenticated;
revoke all on function app_private.lens_model_fields_ok(text, bigint, integer, integer, numeric, numeric, integer, integer) from public, anon, authenticated;
revoke all on function app_private.lenses_follow_model() from public, anon, authenticated;
revoke all on function app_private.lens_written(public.lenses) from public, anon, authenticated;
revoke all on function app_private.lens_text_model(text, text, text) from public, anon, authenticated;
revoke all on function app_private.lenses_link_by_key() from public, anon, authenticated;
revoke all on function app_private.lens_models_follow(bigint[]) from public, anon, authenticated;
revoke all on function app_private.manufacturer_lenses_follow(bigint) from public, anon, authenticated;
revoke all on function app_private.lenses_to_model(bigint[], bigint, boolean) from public, anon, authenticated;
revoke all on function app_private.lens_model_collisions(bigint, bigint) from public, anon, authenticated;
revoke all on function app_private.lens_text_key(text, text, text) from public, anon, authenticated;
revoke all on function app_private.lens_text_suggestion(text, text, text, integer, integer, numeric) from public, anon, authenticated;
revoke all on function app_private.match_lenses(bigint[], bigint, boolean, uuid, uuid) from public, anon, authenticated;
revoke all on function app_private.match_lenses_by_key() from public, anon, authenticated;
revoke all on function public.propose_lens_model(bigint, text, bigint, integer, integer, numeric, numeric, integer, integer) from public, anon;
grant execute on function public.propose_lens_model(bigint, text, bigint, integer, integer, numeric, numeric, integer, integer) to authenticated;
revoke all on function public.admin_lens_model_update(bigint, bigint, text, bigint, integer, integer, numeric, numeric, integer, integer) from public, anon;
grant execute on function public.admin_lens_model_update(bigint, bigint, text, bigint, integer, integer, numeric, numeric, integer, integer) to authenticated;
revoke all on function public.admin_lens_model_merge_preview(bigint, bigint) from public, anon;
grant execute on function public.admin_lens_model_merge_preview(bigint, bigint) to authenticated;
revoke all on function public.admin_lens_model_merge(bigint, bigint) from public, anon;
grant execute on function public.admin_lens_model_merge(bigint, bigint) to authenticated;
revoke all on function public.admin_lens_model_undo_merge(bigint) from public, anon;
grant execute on function public.admin_lens_model_undo_merge(bigint) to authenticated;
revoke all on function public.admin_lens_model_review(bigint, text) from public, anon;
grant execute on function public.admin_lens_model_review(bigint, text) to authenticated;
revoke all on function public.admin_unmatched_lenses() from public, anon;
grant execute on function public.admin_unmatched_lenses() to authenticated;
revoke all on function public.admin_match_lenses(text, text, text, bigint, boolean) from public, anon;
grant execute on function public.admin_match_lenses(text, text, text, bigint, boolean) to authenticated;
revoke all on function public.admin_lens_match_undo(uuid) from public, anon;
grant execute on function public.admin_lens_match_undo(uuid) to authenticated;

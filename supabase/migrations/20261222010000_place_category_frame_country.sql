-- The kind of place Apple Maps gives a film's place, and the country of each
-- frame's location: what the place achievements count by type, and the
-- countries frames add to World Mapper.
--
-- places.category: Apple's point-of-interest category without its
-- "MKPOICategory" prefix and with a lowercase first letter (beach, museum,
-- nationalPark…). Every category is kept, not only the ones an achievement
-- counts today. The app sends it when a place is picked from Apple Maps and
-- fills older places from the owner's phone (place_set_category).
--
-- roll_exposures.location_country_code: the ISO code of the country Apple
-- gave for the frame's point, in the same lookup that already gives its
-- address (location_area already holds the country's name). Removing the
-- location removes it, also for app builds that do not know the column.
-- Older frames are filled from the owner's phone (exposure_set_country).
--
-- Both are the owner's data under the existing RLS; the two fill functions
-- run as the caller, write only empty values and only while the row is
-- still what the phone looked up.

-- ── Columns ────────────────────────────────────────────────────────────────
alter table public.places
  add column category text
    constraint places_category_check check (category ~ '^[a-z][a-zA-Z]{1,40}$');

comment on column public.places.category is
  'Apple Maps point-of-interest category (beach, museum, nationalPark…), or null.';

alter table public.roll_exposures
  add column location_country_code text
    constraint roll_exposures_location_country_check check (location_country_code ~ '^[A-Z]{2}$');

-- A country needs a point.
create or replace function app_private.exposure_location_country_follows()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.location_lat is null then
    new.location_country_code := null;
  end if;
  return new;
end
$$;

create trigger roll_exposures_location_country
  before insert or update on public.roll_exposures
  for each row execute function app_private.exposure_location_country_follows();

alter table public.roll_exposures
  add constraint roll_exposures_location_country_point
    check (location_lat is not null or location_country_code is null);

comment on column public.roll_exposures.location_country_code is
  'ISO code of the country Apple gave for the point, if any. Cleared with the location.';

-- ── rolls_flat."PLACES" carries the category ───────────────────────────────
do $migration$
declare
  v_def text := pg_get_viewdef('public.rolls_flat'::regclass, true);
  v_pattern text := $p$'country_code'(::text)?, "?p"?\."?country_code"?\)$p$;
  v_count int;
begin
  select count(*) into v_count from regexp_matches(v_def, v_pattern, 'g');
  if v_count <> 1 then
    raise exception 'rolls_flat inesperada: el país del lugar aparece % veces', v_count;
  end if;
  v_def := regexp_replace(v_def, v_pattern, $r$'country_code', p.country_code, 'category', p.category)$r$);
  execute 'create or replace view public.rolls_flat with (security_invoker = true) as ' || v_def;
end
$migration$;

-- ── Picking a place sends its category ─────────────────────────────────────
-- The old signatures go, so calls without p_category (older builds) reach
-- the new ones through the default. An invalid category is dropped, never
-- an error: saving the place matters more.
drop function public.place_from_map(text, text, text, double precision, double precision, text, text);
drop function public.place_link_to_map(bigint, text, text, text, double precision, double precision, text, text);

create or replace function public.place_from_map(
  p_lang text, p_name text, p_area text,
  p_lat double precision, p_lng double precision,
  p_country_code text, p_apple_id text, p_category text default null)
returns bigint
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_lang text := p_lang;
  v_entry jsonb := jsonb_build_object('name', btrim(p_name), 'area', nullif(btrim(p_area), ''));
  v_uid uuid := auth.uid();
  v_id bigint;
  v_category text := case when p_category ~ '^[a-z][a-zA-Z]{1,40}$' then p_category end;
begin
  if p_lang is null or p_lang !~ '^[a-z]{2}$' then
    raise exception 'language must be a two-letter code' using errcode = '22023';
  end if;
  if nullif(btrim(p_name), '') is null then
    raise exception 'a place needs a name' using errcode = '22023';
  end if;
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if nullif(p_apple_id, '') is not null then
    select id into v_id from public.places
     where owner_user_id = v_uid and apple_id = p_apple_id;
  end if;
  if v_id is null then
    select id into v_id from public.places
     where owner_user_id = v_uid and kind = 'map'
       and lower(coalesce(names -> v_lang ->> 'name', label)) = lower(v_entry ->> 'name')
       and 111.32 * sqrt(power(lat - p_lat, 2)
                         + power((lng - p_lng) * cos(radians((lat + p_lat) / 2)), 2)) < 1
     order by id limit 1;
  end if;
  if v_id is not null then
    update public.places
       set names = names || jsonb_build_object(v_lang, v_entry)
     where id = v_id and (names -> v_lang) is null;
    update public.places
       set category = v_category
     where id = v_id and category is null and v_category is not null;
    return v_id;
  end if;
  insert into public.places (owner_user_id, kind, label, names, lat, lng, country_code, apple_id, category)
  values (v_uid, 'map', v_entry ->> 'name', jsonb_build_object(v_lang, v_entry),
          p_lat, p_lng, upper(nullif(p_country_code, '')), nullif(p_apple_id, ''), v_category)
  returning id into v_id;
  return v_id;
end
$$;

create or replace function public.place_link_to_map(
  p_id bigint, p_lang text, p_name text, p_area text,
  p_lat double precision, p_lng double precision,
  p_country_code text, p_apple_id text, p_category text default null)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_lang text := p_lang;
  v_entry jsonb := jsonb_build_object('name', btrim(p_name), 'area', nullif(btrim(p_area), ''));
  v_other bigint;
  v_category text := case when p_category ~ '^[a-z][a-zA-Z]{1,40}$' then p_category end;
begin
  if p_lang is null or p_lang !~ '^[a-z]{2}$' then
    raise exception 'language must be a two-letter code' using errcode = '22023';
  end if;
  if nullif(btrim(p_name), '') is null then
    raise exception 'a place needs a name' using errcode = '22023';
  end if;
  perform 1 from public.places
   where id = p_id and owner_user_id = v_uid and kind = 'own'
   for update;
  if not found then
    raise exception 'place not yours' using errcode = 'P0001';
  end if;
  if nullif(p_apple_id, '') is not null then
    select id into v_other from public.places
     where owner_user_id = v_uid and apple_id = p_apple_id and id <> p_id;
  end if;
  if v_other is not null then
    update public.rolls r
       set place_ids = array(
             select x from unnest(array_replace(r.place_ids, p_id, v_other))
                    with ordinality u(x, o)
              group by x order by min(o))
     where r.owner_user_id = v_uid and r.place_ids @> array[p_id];
    update public.places
       set names = names || jsonb_build_object(v_lang, v_entry)
     where id = v_other and (names -> v_lang) is null;
    update public.places
       set category = v_category
     where id = v_other and category is null and v_category is not null;
    delete from public.places where id = p_id;
    return v_other;
  end if;
  update public.places
     set kind = 'map',
         label = v_entry ->> 'name',
         names = names || jsonb_build_object(v_lang, v_entry),
         lat = p_lat, lng = p_lng,
         country_code = upper(nullif(p_country_code, '')),
         apple_id = nullif(p_apple_id, ''),
         category = v_category
   where id = p_id;
  return p_id;
end
$$;

revoke all on function public.place_from_map(text, text, text, double precision, double precision, text, text, text) from public, anon;
revoke all on function public.place_link_to_map(bigint, text, text, text, double precision, double precision, text, text, text) from public, anon;
grant execute on function public.place_from_map(text, text, text, double precision, double precision, text, text, text) to authenticated;
grant execute on function public.place_link_to_map(bigint, text, text, text, double precision, double precision, text, text, text) to authenticated;

-- ── Filling older rows from the owner's phone ──────────────────────────────
-- Only an empty category, only while the place is still that Apple place.
create or replace function public.place_set_category(p_id bigint, p_apple_id text, p_category text)
returns boolean
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if p_category is null or p_category !~ '^[a-z][a-zA-Z]{1,40}$' then
    return false;
  end if;
  update public.places
     set category = p_category
   where id = p_id
     and owner_user_id = (select auth.uid())
     and apple_id = p_apple_id
     and category is null;
  return found;
end
$$;

comment on function public.place_set_category(bigint, text, text) is
  'Fills the Apple category of one of the caller''s places, if empty and still that Apple place.';

-- Only an empty country, only while the frame is still at that point.
create or replace function public.exposure_set_country(
  p_id uuid, p_lat double precision, p_lng double precision, p_country text)
returns boolean
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if p_country is null or p_country !~ '^[A-Z]{2}$' then
    return false;
  end if;
  update public.roll_exposures
     set location_country_code = p_country
   where id = p_id
     and location_lat = p_lat
     and location_lng = p_lng
     and location_country_code is null;
  return found;
end
$$;

comment on function public.exposure_set_country(uuid, double precision, double precision, text) is
  'Fills the country of one of the caller''s frames, if empty and the point has not moved. RLS decides whose frames.';

revoke all on function public.place_set_category(bigint, text, text) from public, anon;
revoke all on function public.exposure_set_country(uuid, double precision, double precision, text) from public, anon;
grant execute on function public.place_set_category(bigint, text, text) to authenticated;
grant execute on function public.exposure_set_country(uuid, double precision, double precision, text) to authenticated;

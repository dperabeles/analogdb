-- Places in rolls_flat, and the four calls the app makes (Diego, 2-dic-2026).
--
-- rolls_flat gains "PLACES": the roll's places in order, with their names
-- per language, so the app shows each one in its own language. "LOCATIONS"
-- stays as it was for everything else.

-- ── rolls_flat."PLACES" ────────────────────────────────────────────────────
-- Appended after the last column, starting from each base's live definition
-- (staging and production differ elsewhere), as in 20261119150000.
do $migration$
declare
  v_def text := pg_get_viewdef('public.rolls_flat'::regclass, true);
  v_anchor text := $a$r.film_respooled AS "FILM RESPOOLED"$a$;
  v_count int;
begin
  v_count := (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor);
  if v_count <> 1 then
    raise exception 'rolls_flat inesperada: el ancla aparece % veces', v_count;
  end if;
  v_def := replace(v_def, v_anchor, v_anchor || $b$,
    COALESCE(( SELECT jsonb_agg(jsonb_build_object('id', p.id, 'kind', p.kind, 'label', p.label,
                 'names', p.names, 'lat', p.lat, 'lng', p.lng, 'country_code', p.country_code)
                 ORDER BY u.ord)
           FROM unnest(r.place_ids) WITH ORDINALITY u(id, ord)
             JOIN public.places p ON p.id = u.id), '[]'::jsonb) AS "PLACES"$b$);
  execute 'create or replace view public.rolls_flat with (security_invoker = true) as ' || v_def;
end
$migration$;

-- ── A place picked from the map ────────────────────────────────────────────
-- The same Apple place is one place. Without Apple's id, the same name less
-- than 1 km away is too. Reusing one fills the name in this language if it
-- was missing; the label never changes here.
create or replace function public.place_from_map(
  p_lang text, p_name text, p_area text,
  p_lat double precision, p_lng double precision,
  p_country_code text, p_apple_id text)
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
    return v_id;
  end if;
  insert into public.places (owner_user_id, kind, label, names, lat, lng, country_code, apple_id)
  values (v_uid, 'map', v_entry ->> 'name', jsonb_build_object(v_lang, v_entry),
          p_lat, p_lng, upper(nullif(p_country_code, '')), nullif(p_apple_id, ''))
  returning id into v_id;
  return v_id;
end
$$;

-- ── A place without a map ──────────────────────────────────────────────────
create or replace function public.place_own(p_label text)
returns bigint
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_label text := nullif(btrim(p_label), '');
  v_id bigint;
begin
  if v_label is null then
    raise exception 'a place needs a name' using errcode = '22023';
  end if;
  select id into v_id from public.places
   where owner_user_id = auth.uid() and kind = 'own' and lower(label) = lower(v_label)
   order by id limit 1;
  if v_id is null then
    insert into public.places (kind, label) values ('own', v_label) returning id into v_id;
  end if;
  return v_id;
end
$$;

-- ── A name in another language (filled lazily by the app) ─────────────────
create or replace function public.place_add_name(p_id bigint, p_lang text, p_name text, p_area text)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_lang text := p_lang;
begin
  if p_lang is null or p_lang !~ '^[a-z]{2}$' then
    raise exception 'language must be a two-letter code' using errcode = '22023';
  end if;
  if nullif(btrim(p_name), '') is null then
    raise exception 'a place needs a name' using errcode = '22023';
  end if;
  update public.places
     set names = names || jsonb_build_object(v_lang, jsonb_build_object('name', btrim(p_name), 'area', nullif(btrim(p_area), '')))
   where id = p_id and owner_user_id = auth.uid();
end
$$;

-- ── An own place, linked to the map by its owner ───────────────────────────
-- Keeps its id and takes the map's name, so its rolls are renamed. If the
-- account already has that Apple place, the two become one: its rolls point
-- at the existing place and the own place goes. Security definer because
-- nobody deletes places from the app; the owner check is explicit.
create or replace function public.place_link_to_map(
  p_id bigint, p_lang text, p_name text, p_area text,
  p_lat double precision, p_lng double precision,
  p_country_code text, p_apple_id text)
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
    delete from public.places where id = p_id;
    return v_other;
  end if;
  update public.places
     set kind = 'map',
         label = v_entry ->> 'name',
         names = names || jsonb_build_object(v_lang, v_entry),
         lat = p_lat, lng = p_lng,
         country_code = upper(nullif(p_country_code, '')),
         apple_id = nullif(p_apple_id, '')
   where id = p_id;
  return p_id;
end
$$;

revoke all on function public.place_from_map(text, text, text, double precision, double precision, text, text) from public, anon;
revoke all on function public.place_own(text) from public, anon;
revoke all on function public.place_add_name(bigint, text, text, text) from public, anon;
revoke all on function public.place_link_to_map(bigint, text, text, text, double precision, double precision, text, text) from public, anon;
grant execute on function public.place_from_map(text, text, text, double precision, double precision, text, text) to authenticated;
grant execute on function public.place_own(text) to authenticated;
grant execute on function public.place_add_name(bigint, text, text, text) to authenticated;
grant execute on function public.place_link_to_map(bigint, text, text, text, double precision, double precision, text, text) to authenticated;

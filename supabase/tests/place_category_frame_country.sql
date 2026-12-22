-- The Apple category of a place and the country of a frame's location:
-- picking a place sends its category (older calls without it still work),
-- removing a location removes its country (also from builds that do not
-- know the column), and the two fill functions write only the caller's
-- empty values while the row is still what the phone looked up. Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql, also right after
-- applying the migration. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; ra bigint; rb bigint; pa bigint; pa2 bigint; pb bigint;
  ea uuid; eb uuid; v text; ok boolean; j jsonb;
begin
  a := pg_temp.inv_user('pcatA');
  b := pg_temp.inv_user('pcatB');
  insert into public.rolls (owner_user_id, code, client_uuid, status)
  values (a, 'CAT-A', gen_random_uuid(), 'In Camera') returning id into ra;
  insert into public.rolls (owner_user_id, code, client_uuid, status)
  values (b, 'CAT-B', gen_random_uuid(), 'In Camera') returning id into rb;
  insert into public.roll_exposures (roll_id, frame_number, location_lat, location_lng,
    location_source, location_at, location_name, location_area)
  values (ra, 1, 20.21167, -87.46583, 'map', now(), 'Playa Paraíso', 'Tulum, Q.R., México')
  returning id into ea;
  insert into public.roll_exposures (roll_id, frame_number, location_lat, location_lng,
    location_source, location_at)
  values (rb, 1, 48.8584, 2.2945, 'map', now())
  returning id into eb;

  -- a) Picking a place sends its category; a call without it still works.
  perform pg_temp.como(a);
  pa := public.place_from_map(p_lang => 'es', p_name => 'Playa Paraíso', p_area => 'Tulum',
    p_lat => 20.2, p_lng => -87.4, p_country_code => 'MX', p_apple_id => 'apple-beach',
    p_category => 'beach');
  select category into v from public.places where id = pa;
  assert v = 'beach', 'a) categoría: ' || coalesce(v, 'null');
  pa2 := public.place_from_map(p_lang => 'es', p_name => 'Museo Soumaya', p_area => 'CDMX',
    p_lat => 19.44, p_lng => -99.2, p_country_code => 'MX', p_apple_id => 'apple-museum');
  select category into v from public.places where id = pa2;
  assert v is null, 'a) sin categoría debería quedar vacía';
  -- Reusing the same Apple place fills an empty category, never replaces one.
  perform public.place_from_map(p_lang => 'en', p_name => 'Soumaya Museum', p_area => 'Mexico City',
    p_lat => 19.44, p_lng => -99.2, p_country_code => 'MX', p_apple_id => 'apple-museum',
    p_category => 'museum');
  perform public.place_from_map(p_lang => 'en', p_name => 'Paradise Beach', p_area => 'Tulum',
    p_lat => 20.2, p_lng => -87.4, p_country_code => 'MX', p_apple_id => 'apple-beach',
    p_category => 'park');
  assert (select category from public.places where id = pa2) = 'museum', 'a) no completó la categoría';
  assert (select category from public.places where id = pa) = 'beach', 'a) pisó una categoría';
  -- A malformed category is dropped, the place is still saved.
  pb := public.place_from_map(p_lang => 'es', p_name => 'Raro', p_area => null,
    p_lat => 10, p_lng => 10, p_country_code => null, p_apple_id => 'apple-odd',
    p_category => 'MKPOICategoryBeach');
  assert (select category is null from public.places where id = pb), 'a) guardó una categoría mal formada';

  -- b) rolls_flat carries the category.
  pa := (select id from public.places where apple_id = 'apple-beach');
  update public.rolls set place_ids = array[pa] where id = ra;
  select "PLACES" into j from public.rolls_flat where "ID" = ra;
  assert j -> 0 ->> 'category' = 'beach', 'b) PLACES sin categoría: ' || j::text;

  -- c) Filling: only the caller's, only empty, only while still the same.
  assert not public.place_set_category(pa, 'apple-beach', 'park'), 'c) pisó una categoría';
  update public.places set category = null where id = pa;
  assert not public.place_set_category(pa, 'otro-apple', 'beach'), 'c) aceptó otro apple_id';
  assert not public.place_set_category(pa, 'apple-beach', 'Beach!'), 'c) aceptó una categoría mal formada';
  assert public.place_set_category(pa, 'apple-beach', 'beach'), 'c) no completó';
  assert public.exposure_set_country(ea, 20.21167, -87.46583, 'MX'), 'c) no completó el país';
  assert not public.exposure_set_country(ea, 20.21167, -87.46583, 'US'), 'c) pisó un país';
  update public.roll_exposures set location_country_code = null where id = ea;
  assert not public.exposure_set_country(ea, 20.2, -87.4, 'MX'), 'c) escribió con un punto viejo';
  assert not public.exposure_set_country(ea, 20.21167, -87.46583, 'mx'), 'c) aceptó un código mal formado';
  -- Never someone else's.
  assert not public.exposure_set_country(eb, 48.8584, 2.2945, 'FR'), 'c) A completó un fotograma de B';
  perform pg_temp.yo();
  assert (select location_country_code is null from public.roll_exposures where id = eb), 'c) el país de B cambió';
  perform pg_temp.como(b);
  assert not public.place_set_category(pa2, 'apple-museum', 'museum'), 'c) B tocó un lugar de A';
  select count(*)::text into v from public.places;
  assert v = '0', 'c) B ve ' || v || ' lugares de A';

  -- d) Removing the location removes the country, even without naming it.
  perform pg_temp.como(a);
  assert public.exposure_set_country(ea, 20.21167, -87.46583, 'MX'), 'd) no completó';
  update public.roll_exposures
     set location_lat = null, location_lng = null, location_accuracy_m = null,
         location_source = null, location_at = null, location_name = null, location_area = null
   where id = ea;
  assert (select location_country_code is null from public.roll_exposures where id = ea),
    'd) el país sobrevivió a la ubicación';
  perform pg_temp.yo();
  perform pg_temp.espera_error(format(
    'update public.roll_exposures set location_country_code = ''XX1'' where id = %L', eb), '23514');
end $$;

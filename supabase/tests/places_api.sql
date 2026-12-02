-- rolls_flat."PLACES" and the place RPCs (Task 2 of the places plan). Run
-- inside BEGIN / ROLLBACK after film_inventory_helpers.sql and with
-- places_base applied. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; p1 bigint; p2 bigint; s_mx bigint; s_near bigint; s_cl bigint;
  colonia bigint; marte bigint; marte_map bigint; got bigint; r1 bigint; r2 bigint;
  v jsonb;
begin
  a := pg_temp.inv_user('placesapia');
  b := pg_temp.inv_user('placesapib');
  perform pg_temp.como(a);

  -- The same Apple place twice is one place.
  p1 := public.place_from_map('es', 'Zúrich', 'Suiza', 47.37, 8.54, 'CH', 'apple-zurich');
  p2 := public.place_from_map('es', 'Zúrich', 'Suiza', 47.37, 8.54, 'CH', 'apple-zurich');
  assert p1 = p2, 'same apple id, same place';
  assert (select kind = 'map' and label = 'Zúrich' and names -> 'es' ->> 'area' = 'Suiza'
            from public.places where id = p1), 'a map place keeps its name and area';

  -- With no Apple id: the same name 300 m away is the same place; 50 km
  -- away it is another one (the two Santiagos are 9000 km apart anyway).
  s_mx := public.place_from_map('es', 'Santiago', 'N.L., México', 25.42365, -100.15009, 'MX', null);
  s_near := public.place_from_map('es', 'Santiago', 'N.L., México', 25.42600, -100.15200, 'MX', null);
  assert s_near = s_mx, '300 m: the same place';
  s_cl := public.place_from_map('es', 'Santiago', 'Chile', -33.45, -70.66, 'CL', null);
  assert s_cl <> s_mx, 'another Santiago is another place';
  got := public.place_from_map('es', 'Santiago', 'N.L., México', 25.87, -100.15, 'MX', null);
  assert got <> s_mx, '50 km: another place';

  -- Reusing fills a missing language without touching the label.
  colonia := public.place_from_map('es', 'Colonia', 'Alemania', 50.94, 6.96, 'DE', 'apple-koeln');
  got := public.place_from_map('en', 'Cologne', 'Germany', 50.94, 6.96, 'DE', 'apple-koeln');
  assert got = colonia, 'English pick of the same place';
  assert (select label = 'Colonia' and names -> 'en' ->> 'name' = 'Cologne' from public.places where id = colonia),
    'the English name is added, the label stays';

  -- place_add_name merges one language.
  perform public.place_add_name(p1, 'en', 'Zurich', 'Switzerland');
  assert (select names -> 'es' ->> 'name' = 'Zúrich' and names -> 'en' ->> 'area' = 'Switzerland'
            and label = 'Zúrich' from public.places where id = p1), 'add_name keeps es and the label';

  -- place_own reuses by name, trims, and refuses empty.
  marte := public.place_own('  Marte, Coahuila ');
  assert (select kind = 'own' and label = 'Marte, Coahuila' from public.places where id = marte), 'an own place';
  assert public.place_own('marte, coahuila') = marte, 'own place reused in any casing';
  perform pg_temp.espera_error('select public.place_own(''  '')', '22023');
  perform pg_temp.espera_error('select public.place_from_map(''español'', ''X'', null, 1, 1, null, null)', '22023');

  -- rolls_flat lists the places in the roll's order.
  insert into public.rolls (owner_user_id, code, client_uuid, status, place_ids)
  values (a, 'API-1', gen_random_uuid(), 'In Camera', array[colonia, marte]) returning id into r1;
  select "PLACES" into v from public.rolls_flat where id = r1;
  assert jsonb_array_length(v) = 2, 'two places';
  assert (v -> 0 ->> 'id')::bigint = colonia and (v -> 1 ->> 'id')::bigint = marte, 'in the roll''s order';
  assert v -> 0 -> 'names' -> 'en' ->> 'name' = 'Cologne', 'with their names';
  assert v -> 1 ->> 'kind' = 'own' and v -> 1 ->> 'label' = 'Marte, Coahuila', 'own place in PLACES';
  insert into public.rolls (owner_user_id, code, client_uuid, status)
  values (a, 'API-2', gen_random_uuid(), 'In Camera') returning id into r2;
  assert (select "PLACES" from public.rolls_flat where id = r2) = '[]'::jsonb, 'no places: empty list';

  -- Linking an own place to the map keeps its id and renames its rolls.
  update public.rolls set place_ids = array[marte] where id = r2;
  got := public.place_link_to_map(marte, 'es', 'Marte', 'Coah., México', 25.69508, -101.76581, 'MX', 'apple-marte');
  assert got = marte, 'same id';
  assert (select kind = 'map' and label = 'Marte' and lat = 25.69508 from public.places where id = marte), 'now on the map';
  assert (select locations from public.rolls where id = r1) = '{Colonia,Marte}', 'r1 renamed';
  assert (select locations from public.rolls where id = r2) = '{Marte}', 'r2 renamed';

  -- Linking to a place that already exists merges them: the own place goes.
  p2 := public.place_own('Zurich');
  update public.rolls set place_ids = array[p2, p1] where id = r2;
  got := public.place_link_to_map(p2, 'es', 'Zúrich', 'Suiza', 47.37, 8.54, 'CH', 'apple-zurich');
  assert got = p1, 'merged into the existing place';
  assert (select place_ids from public.rolls where id = r2) = array[p1], 'once, not twice';
  assert not exists (select 1 from public.places where id = p2), 'the own place is gone';

  -- B cannot reach any of it.
  perform pg_temp.como(b);
  perform public.place_add_name(colonia, 'fr', 'Cologne', 'Allemagne');
  perform pg_temp.espera_error(format(
    'select public.place_link_to_map(%s, ''es'', ''X'', null, 1, 1, null, null)', colonia), 'P0001');
  perform pg_temp.yo();
  assert (select not (names ? 'fr') from public.places where id = colonia), 'B added nothing';
  assert (select kind = 'map' and label = 'Colonia' from public.places where id = colonia), 'A''s place untouched';

  raise notice 'places_api: OK';
end $$;

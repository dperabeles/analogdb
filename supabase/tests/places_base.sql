-- Places with ids on rolls (Task 1 of the places plan). Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql. Synthetic accounts only.
--
-- rolls.locations stays the names every old build, the web and the CSV read;
-- rolls.place_ids is the ordered list the new app writes. The base keeps the
-- two in step, whichever side changes.
do $$
declare
  a uuid; r1 bigint; r2 bigint; r3 bigint; r4 bigint;
  mty bigint; marte bigint; s1 bigint; s2 bigint; colonia bigint;
  v_row jsonb; n int;
begin
  a := pg_temp.inv_user('placesa');
  perform pg_temp.como(a);

  -- An old build writes names: each becomes one of A's places, in order.
  insert into public.rolls (owner_user_id, code, client_uuid, status, locations)
  values (a, 'PL-1', gen_random_uuid(), 'In Camera', '{Monterrey,Marte}') returning id into r1;
  select place_ids[1], place_ids[2] into mty, marte from public.rolls where id = r1;
  assert mty is not null and marte is not null and mty <> marte, 'two names, two places';
  assert (select kind from public.places where id = mty) = 'own', 'a typed name is an own place';
  assert (select label from public.places where id = marte) = 'Marte', 'the label is the name as typed';
  assert (select locations from public.rolls where id = r1) = '{Monterrey,Marte}', 'names untouched';

  -- The same name in other casing reuses the place; the roll keeps its text.
  insert into public.rolls (owner_user_id, code, client_uuid, status, locations)
  values (a, 'PL-2', gen_random_uuid(), 'In Camera', '{monterrey}') returning id into r2;
  assert (select place_ids from public.rolls where id = r2) = array[mty], 'monterrey is Monterrey';
  assert (select locations from public.rolls where id = r2) = '{monterrey}', 'text as written';
  assert (select count(*) from public.places where owner_user_id = a) = 2, 'no duplicate place';

  -- Two places share a label (Santiago, N.L. and Santiago de Chile): a name
  -- goes to the oldest one, with no error.
  insert into public.places (owner_user_id, kind, label, lat, lng, country_code)
  values (a, 'map', 'Santiago', 25.42365, -100.15009, 'MX') returning id into s1;
  insert into public.places (owner_user_id, kind, label, lat, lng, country_code)
  values (a, 'map', 'Santiago', -33.45, -70.66, 'CL') returning id into s2;
  update public.rolls set locations = '{Santiago}' where id = r2;
  assert (select place_ids from public.rolls where id = r2) = array[s1], 'shared label: lowest id';

  -- The new app writes ids: the names follow, in that order.
  update public.rolls set place_ids = array[marte, mty] where id = r2;
  assert (select locations from public.rolls where id = r2) = '{Marte,Monterrey}', 'ids decide the names';

  -- A name that is only another language's name finds the place.
  insert into public.places (owner_user_id, kind, label, names, lat, lng, country_code)
  values (a, 'map', 'Colonia',
          '{"es":{"name":"Colonia","area":"Alemania"},"en":{"name":"Cologne","area":"Germany"}}',
          50.94, 6.96, 'DE') returning id into colonia;
  insert into public.rolls (owner_user_id, code, client_uuid, status, locations)
  values (a, 'PL-3', gen_random_uuid(), 'In Camera', '{Cologne}') returning id into r3;
  assert (select place_ids from public.rolls where id = r3) = array[colonia], 'Cologne is Colonia';

  -- Renaming a place renames it in every roll that has it; the comma stays
  -- inside one name.
  update public.places set label = 'Marte, Coahuila' where id = marte;
  assert (select locations from public.rolls where id = r1) = array['Monterrey', 'Marte, Coahuila'], 'r1 renamed';
  assert (select locations from public.rolls where id = r2) = array['Marte, Coahuila', 'Monterrey'], 'r2 renamed';
  assert (select place_ids from public.rolls where id = r1) = array[mty, marte], 'r1 keeps its ids';
  assert (select cardinality(locations) from public.rolls where id = r1) = 2, 'the comma does not split';

  -- A roll with no places.
  insert into public.rolls (owner_user_id, code, client_uuid, status)
  values (a, 'PL-4', gen_random_uuid(), 'In Camera') returning id into r4;
  assert (select place_ids = '{}' and locations = '{}' from public.rolls where id = r4), 'empty stays empty';

  -- The usual path still works: an edit that does not touch places.
  update public.rolls set notes = 'sin lugares' where id = r1;
  assert (select place_ids from public.rolls where id = r1) = array[mty, marte], 'an unrelated edit keeps the ids';

  -- A repeated id is refused.
  perform pg_temp.espera_error(format('update public.rolls set place_ids = array[%s, %s] where id = %s', mty, mty, r4), 'P0001');

  -- The trash: a deleted roll comes back with its places.
  delete from public.rolls where id = r1;
  perform pg_temp.yo();
  select fila into v_row from public.deleted_rows where tabla = 'rolls' and fila_id = r1::text;
  assert v_row is not null, 'the roll is in the trash';
  insert into public.rolls overriding system value select * from jsonb_populate_record(null::public.rolls, v_row);
  assert (select place_ids from public.rolls where id = r1) = array[mty, marte], 'restored with its places';
  assert (select locations from public.rolls where id = r1) = array['Monterrey', 'Marte, Coahuila'], 'restored names';

  -- Closing the account takes its places with it.
  perform pg_temp.como(a);
  perform public.delete_my_account();
  perform pg_temp.yo();
  select count(*) into n from public.places where owner_user_id = a;
  assert n = 0, 'no places left after closing the account';
  assert not exists (select 1 from public.rolls where owner_user_id = a), 'no rolls left';

  raise notice 'places_base: OK';
end $$;

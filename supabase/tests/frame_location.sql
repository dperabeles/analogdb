-- The optional location on each frame (roll_exposures.location_*). Run
-- inside BEGIN / ROLLBACK after film_inventory_helpers.sql, also right after
-- applying the migration. Synthetic accounts only (@inventario.invalid).
do $$
declare
  a uuid; b uuid; adm uuid; r bigint; e uuid; e2 uuid; n int; v jsonb;
begin
  a := pg_temp.inv_user('framelocA');
  b := pg_temp.inv_user('framelocB');
  adm := pg_temp.inv_user('framelocAdm');
  -- Every new account gets a user_roles row; this one becomes an admin.
  update public.user_roles set role = 'admin' where user_id = adm;

  insert into public.rolls (owner_user_id, code, client_uuid, status)
  values (a, 'LOC-1', gen_random_uuid(), 'In Camera') returning id into r;

  -- The owner writes a frame with its seven location fields and reads them back.
  perform pg_temp.como(a);
  insert into public.roll_exposures (roll_id, frame_number, apertura, location_lat, location_lng,
    location_accuracy_m, location_source, location_at, location_name, location_area)
  values (r, 5, 'f/8', 25.66614, -100.30942, 8, 'device', '2026-12-03 23:42:00+00',
          'Calle Padre Mier 1012', 'Barrio Antiguo · Monterrey, N.L., México')
  returning id into e;
  assert (select location_lat = 25.66614 and location_lng = -100.30942 and location_accuracy_m = 8
             and location_source = 'device' and location_at = '2026-12-03 23:42:00+00'
             and location_name = 'Calle Padre Mier 1012'
             and location_area = 'Barrio Antiguo · Monterrey, N.L., México'
            from public.roll_exposures where id = e), 'the seven fields read back as written';

  -- Picked on the map: no accuracy.
  update public.roll_exposures
     set location_source = 'map', location_accuracy_m = null where id = e;

  -- A point is all or nothing.
  perform pg_temp.espera_error(format(
    'update public.roll_exposures set location_lng = null where id = %L', e), '23514');
  perform pg_temp.espera_error(format(
    'update public.roll_exposures set location_at = null where id = %L', e), '23514');
  perform pg_temp.espera_error(format(
    'update public.roll_exposures set location_source = ''gps'' where id = %L', e), '23514');
  perform pg_temp.espera_error(format(
    'update public.roll_exposures set location_lat = 91 where id = %L', e), '23514');
  perform pg_temp.espera_error(format(
    'update public.roll_exposures set location_lng = -180.5 where id = %L', e), '23514');
  perform pg_temp.espera_error(format(
    'update public.roll_exposures set location_accuracy_m = -1 where id = %L', e), '23514');

  -- A name with no point is refused.
  perform pg_temp.espera_error(format(
    'insert into public.roll_exposures (roll_id, frame_number, location_name) values (%s, 6, ''X'')', r),
    '23514');

  -- A frame with no location goes in as before.
  insert into public.roll_exposures (roll_id, frame_number, apertura)
  values (r, 7, 'f/4') returning id into e2;
  assert (select location_lat is null and location_source is null
            from public.roll_exposures where id = e2), 'no location by default';

  -- Removing it (the seven to null) works.
  update public.roll_exposures
     set location_lat = null, location_lng = null, location_accuracy_m = null,
         location_source = null, location_at = null, location_name = null, location_area = null
   where id = e2;
  update public.roll_exposures
     set location_lat = 25.1, location_lng = -100.2, location_source = 'copied', location_at = now()
   where id = e2;
  assert (select location_source = 'copied' from public.roll_exposures where id = e2), 'copied is accepted';
  update public.roll_exposures
     set location_lat = null, location_lng = null, location_accuracy_m = null,
         location_source = null, location_at = null, location_name = null, location_area = null
   where id = e2;
  assert (select location_lat is null from public.roll_exposures where id = e2), 'removed';

  -- Isolation: another account sees none of A's points and cannot change them.
  perform pg_temp.como(b);
  assert (select count(*) from public.roll_exposures where location_lat is not null) = 0,
    'B sees no frame with a location';
  update public.roll_exposures set location_lat = 1, location_lng = 1,
         location_source = 'map', location_at = now() where id = e;
  get diagnostics n = row_count;
  assert n = 0, 'B cannot write A''s frame';
  perform pg_temp.yo();
  assert (select location_lat = 25.66614 from public.roll_exposures where id = e), 'A''s point untouched';

  -- No admin function returns coordinates.
  perform pg_temp.como(adm);
  assert position('location_' in public.admin_global_stats()::text) = 0, 'admin_global_stats: no location';
  assert position('location_' in public.admin_behavior_stats()::text) = 0, 'admin_behavior_stats: no location';
  assert position('25.66614' in public.admin_global_stats()::text) = 0, 'admin_global_stats: no coordinate';
  perform pg_temp.yo();

  -- The 30-day copy of a deleted frame keeps its location (Diego, path a).
  perform pg_temp.como(a);
  delete from public.roll_exposures where id = e;
  perform pg_temp.yo();
  select fila into v from public.deleted_rows
   where tabla = 'roll_exposures' and fila_id = e::text;
  assert v is not null, 'the deleted frame is in the trash';
  assert (v ->> 'location_lat')::float8 = 25.66614, 'with its location';

  raise notice 'frame_location: OK';
end $$;

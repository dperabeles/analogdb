-- A frame shows its lens as it is now (20261226010000). Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; la bigint; lb bigint; lc bigint; lx bigint; roll bigint; roll2 bigint; rollb bigint;
  t0 tid[]; n integer;
begin
  a := pg_temp.inv_user('frames_a'); b := pg_temp.inv_user('frames_b');
  insert into public.lenses (maker, model, mount, max_aperture, owner_user_id) values ('Prueba', 'Uno 50mm', 'M42', 2, a) returning id into la;
  insert into public.lenses (maker, model, mount, max_aperture, owner_user_id) values ('Prueba', 'Dos 28mm', 'M42', 2.8, a) returning id into lb;
  insert into public.lenses (maker, model, mount, max_aperture, owner_user_id) values ('Prueba', 'Tres 135mm', 'M42', 3.5, a) returning id into lc;
  insert into public.lenses (maker, model, mount, max_aperture, owner_user_id) values ('Prueba', 'Uno 50mm', 'M42', 2, b) returning id into lx;
  insert into public.rolls (owner_user_id, code, lens_id) values (a, 'FF-1', la) returning id into roll;
  insert into public.rolls (owner_user_id, code, lens_id) values (a, 'FF-2', la) returning id into roll2;
  insert into public.rolls (owner_user_id, code, lens_id) values (b, 'FF-3', lx) returning id into rollb;

  -- As the app writes them: 1 uses the roll's lens, 2 has one of its own,
  -- 3 says it is unknown, 4 is from before lenses were recorded.
  perform pg_temp.como(a);
  insert into public.roll_exposures (roll_id, frame_number, lens_id, lens_source, lens_snapshot) values
    (roll, 1, la, 'roll_default',   '{"version":1,"display_name":"Prueba Uno 50mm"}'),
    (roll, 2, lb, 'frame_selected', '{"version":1,"display_name":"Prueba Dos 28mm"}'),
    (roll, 3, null, 'unknown', null),
    (roll2, 1, la, 'roll_default',  '{"version":1,"display_name":"Prueba Uno 50mm"}');
  insert into public.roll_exposures (roll_id, frame_number, notes) values (roll, 4, 'antes');
  perform pg_temp.como(b);
  insert into public.roll_exposures (roll_id, frame_number, lens_id, lens_source, lens_snapshot) values
    (rollb, 1, lx, 'roll_default', '{"version":1,"display_name":"Prueba Uno 50mm"}');

  -- Renaming a lens renames it on its frames, and on nobody else's.
  perform pg_temp.como(a);
  update public.lenses set model = 'Uno 50mm f/2', max_aperture = 1.8 where id = la;
  update public.lenses set model = 'Dos 28mm f/2.8' where id = lb;
  perform pg_temp.yo();
  assert (select count(*) from public.roll_exposures where lens_id = la
           and lens_snapshot ->> 'display_name' = 'Prueba Uno 50mm f/2' and (lens_snapshot ->> 'max_aperture')::numeric = 1.8) = 2, 'rename: roll lens';
  assert (select lens_snapshot ->> 'display_name' from public.roll_exposures where roll_id = roll and frame_number = 2) = 'Prueba Dos 28mm f/2.8', 'rename: frame lens';
  assert (select lens_snapshot ->> 'display_name' from public.roll_exposures where roll_id = rollb) = 'Prueba Uno 50mm', 'rename reached another account';

  -- The roll changes lens: only the frames on the roll's lens go with it.
  perform pg_temp.como(a);
  update public.rolls set lens_id = lc where id = roll;
  perform pg_temp.yo();
  assert exists (select 1 from public.roll_exposures where roll_id = roll and frame_number = 1 and lens_id = lc
                  and lens_source = 'roll_default' and lens_snapshot ->> 'display_name' = 'Prueba Tres 135mm'), 'roll lens: the frame did not follow';
  assert exists (select 1 from public.roll_exposures where roll_id = roll and frame_number = 2 and lens_id = lb and lens_source = 'frame_selected'), 'roll lens: the chosen lens was lost';
  assert exists (select 1 from public.roll_exposures where roll_id = roll and frame_number = 3 and lens_id is null and lens_source = 'unknown'), 'roll lens: unknown changed';
  assert exists (select 1 from public.roll_exposures where roll_id = roll and frame_number = 4 and lens_id is null and lens_source is null and notes = 'antes'), 'roll lens: an old frame changed';
  assert (select lens_id from public.roll_exposures where roll_id = roll2) = la, 'roll lens: another roll changed';

  -- One frame takes another lens, and goes back to the roll's.
  perform pg_temp.como(a);
  update public.roll_exposures set lens_id = la, lens_source = 'frame_selected', lens_snapshot = '{"version":1,"display_name":"vieja"}' where roll_id = roll and frame_number = 1;
  perform pg_temp.yo();
  assert exists (select 1 from public.roll_exposures where roll_id = roll and frame_number = 1 and lens_id = la and lens_snapshot ->> 'display_name' = 'Prueba Uno 50mm f/2'), 'frame: own lens';
  assert (select lens_id from public.rolls where id = roll) = lc, 'frame: it changed the roll';
  perform pg_temp.como(a);
  update public.rolls set lens_id = lb where id = roll;
  update public.rolls set lens_id = lc where id = roll;
  perform pg_temp.yo();
  assert (select lens_id from public.roll_exposures where roll_id = roll and frame_number = 1) = la, 'frame: own lens lost with the roll';
  -- A phone that was offline sends the roll's old lens and an old name.
  perform pg_temp.como(a);
  update public.roll_exposures set lens_id = lb, lens_source = 'roll_default', lens_snapshot = '{"version":1,"display_name":"vieja"}' where roll_id = roll and frame_number = 1;
  perform pg_temp.yo();
  assert exists (select 1 from public.roll_exposures where roll_id = roll and frame_number = 1 and lens_id = lc and lens_snapshot ->> 'display_name' = 'Prueba Tres 135mm'), 'offline: stale roll lens';

  -- A roll left without a lens keeps what its frames had.
  perform pg_temp.como(a);
  update public.rolls set lens_id = null where id = roll2;
  perform pg_temp.yo();
  assert (select lens_id from public.roll_exposures where roll_id = roll2) = la, 'no lens: the frame lost it';

  -- Another account's lens is still refused.
  perform pg_temp.como(a);
  begin
    update public.roll_exposures set lens_id = lx, lens_source = 'frame_selected' where roll_id = roll and frame_number = 2;
    perform pg_temp.yo();
    raise exception 'another account''s lens was accepted';
  exception when check_violation then perform pg_temp.yo();
  end;

  -- A change that is not the description does not touch the frames.
  select array_agg(ctid order by id) into t0 from public.roll_exposures where lens_id = lb;
  update public.lenses set show_in_quick_mode = false where id = lb;
  assert (select array_agg(ctid order by id) from public.roll_exposures where lens_id = lb) = t0, 'inactive touched the frames';

  -- Deleting a lens leaves its last name on frames of both kinds.
  perform pg_temp.como(a);
  delete from public.lenses where id = lc;
  delete from public.lenses where id = lb;
  perform pg_temp.yo();
  select count(*) into n from public.roll_exposures where roll_id = roll and lens_id is null
     and lens_snapshot ->> 'display_name' in ('Prueba Tres 135mm', 'Prueba Dos 28mm f/2.8');
  assert n = 2, format('delete: %s frames kept the name', n);
  -- The roll takes another one: the frame on the roll's lens goes with it.
  perform pg_temp.como(a);
  update public.rolls set lens_id = la where id = roll;
  perform pg_temp.yo();
  assert (select lens_id from public.roll_exposures where roll_id = roll and frame_number = 1) = la, 'after delete: did not follow';
  assert (select lens_snapshot ->> 'display_name' from public.roll_exposures where roll_id = roll and frame_number = 2) = 'Prueba Dos 28mm f/2.8', 'after delete: the chosen one changed';
end $$;

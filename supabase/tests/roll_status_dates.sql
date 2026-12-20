-- The day a film reaches the lab, developed and archived (roll status dates).
-- Run inside BEGIN / ROLLBACK after film_inventory_helpers.sql, also
-- immediately after applying the migration. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; z uuid;
  r bigint; r2 bigint; r3 bigint;
  hoy date := (now() at time zone 'America/Monterrey')::date;
  hoy_utc date := (now() at time zone 'UTC')::date;
  f record;
  n int;
begin
  a := pg_temp.inv_user('sda');
  b := pg_temp.inv_user('sdb');
  z := pg_temp.inv_user('sdz');
  update public.profiles set timezone = 'America/Monterrey' where user_id = a;
  update public.profiles set timezone = null where user_id = z;

  -- a) A film born already archived keeps no invented date.
  insert into public.rolls (owner_user_id, code, client_uuid, status, started, finished)
  values (a, 'R951', gen_random_uuid(), 'Archived', '2020-01-02', '2020-02-03')
  returning id into r2;
  select * into f from public.rolls where id = r2;
  assert f.in_lab_on is null and f.developed_on is null and f.archived_on is null,
    'a) insert en Archived inventó una fecha';

  insert into public.rolls (owner_user_id, code, client_uuid, status, started, finished)
  values (a, 'R952', gen_random_uuid(), 'In Camera', '2026-12-01', null)
  returning id into r;

  perform pg_temp.como(a);

  -- b) To the lab without a date: today in the owner's time zone.
  update public.rolls set status = 'To Develop', finished = '2026-12-12' where id = r;
  update public.rolls set status = 'In Development' where id = r;
  select * into f from public.rolls where id = r;
  assert f.in_lab_on = hoy, 'b) in_lab_on no es hoy en Monterrey: ' || coalesce(f.in_lab_on::text, 'null');

  -- c) The day the client sends is kept.
  update public.rolls set status = 'Developed', developed_on = '2026-12-10' where id = r;
  select * into f from public.rolls where id = r;
  assert f.developed_on = '2026-12-10', 'c) developed_on no respetó la fecha del cliente';

  -- d) Archived without a date: today; earlier dates untouched.
  update public.rolls set status = 'Archived' where id = r;
  select * into f from public.rolls where id = r;
  assert f.archived_on = hoy, 'd) archived_on no es hoy';
  assert f.in_lab_on = hoy and f.developed_on = '2026-12-10', 'd) cambió una fecha anterior';

  -- e) Back to the lab (a mis-tap undone): later dates cleared, the day it
  -- really reached the lab is kept.
  update public.rolls set in_lab_on = '2026-12-05' where id = r;
  update public.rolls set status = 'In Development' where id = r;
  select * into f from public.rolls where id = r;
  assert f.developed_on is null and f.archived_on is null, 'e) no borró las fechas posteriores';
  assert f.in_lab_on = '2026-12-05', 'e) regresar cambió el día en que llegó al lab';

  -- g) Editing another field with the same status leaves the dates alone.
  update public.rolls set developed_on = '2026-12-15', status = 'Developed' where id = r;
  update public.rolls set notes = 'x', status = 'Developed' where id = r;
  select * into f from public.rolls where id = r;
  assert f.developed_on = '2026-12-15' and f.in_lab_on = '2026-12-05', 'g) una edición sin cambio de estado movió fechas';

  -- h) A date alone can be corrected without changing the status.
  update public.rolls set developed_on = '2026-11-01' where id = r;
  select * into f from public.rolls where id = r;
  assert f.developed_on = '2026-11-01', 'h) no se pudo corregir la fecha';

  -- f) Back to the camera: every stage date cleared; started and finished kept.
  update public.rolls set status = 'In Camera' where id = r;
  select * into f from public.rolls where id = r;
  assert f.in_lab_on is null and f.developed_on is null and f.archived_on is null,
    'f) volver a En cámara no borró las fechas';
  assert f.started = '2026-12-01' and f.finished = '2026-12-12', 'f) tocó started o finished';

  -- i) A jump straight to Archived dates only that stage.
  update public.rolls set status = 'Archived' where id = r;
  select * into f from public.rolls where id = r;
  assert f.archived_on = hoy and f.in_lab_on is null and f.developed_on is null,
    'i) el salto a Archivado llenó estados intermedios';

  -- l) rolls_flat shows the three dates as YYYY-MM-DD.
  update public.rolls set status = 'In Development' where id = r;
  update public.rolls set in_lab_on = '2026-12-14' where id = r;
  assert (select "IN LAB" from public.rolls_flat where id = r) = '2026-12-14',
    'l) rolls_flat no trae "IN LAB"';
  assert (select "DEVELOPED" from public.rolls_flat where id = r) is null
     and (select "ARCHIVED" from public.rolls_flat where id = r) is null,
    'l) rolls_flat trae fechas que no existen';

  perform pg_temp.yo();

  -- j) An account with no time zone uses UTC.
  insert into public.rolls (owner_user_id, code, client_uuid, status)
  values (z, 'R953', gen_random_uuid(), 'To Develop') returning id into r3;
  perform pg_temp.como(z);
  update public.rolls set status = 'In Development' where id = r3;
  select in_lab_on into f from public.rolls where id = r3;
  assert f.in_lab_on = hoy_utc, 'j) sin zona no usó UTC';

  -- k) Another account sees none of it.
  perform pg_temp.como(b);
  select count(*) into n from public.rolls_flat where id in (r, r2, r3);
  assert n = 0, 'k) otra cuenta ve ' || n || ' films ajenos en rolls_flat';
  update public.rolls set developed_on = '2000-01-01' where id = r;
  perform pg_temp.yo();
  assert (select developed_on from public.rolls where id = r) is null,
    'k) otra cuenta cambió una fecha ajena';
end $$;

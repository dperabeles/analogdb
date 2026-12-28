-- The permanent id of a film (20261227020000). Run inside BEGIN / ROLLBACK
-- after film_inventory_helpers.sql. Synthetic accounts only.
do $$
declare
  a uuid; b uuid;
  r1 bigint; r2 bigint; own uuid := gen_random_uuid(); u1 uuid;
begin
  assert (select count(*) = 0 from public.rolls where client_uuid is null), 'every film has its id';
  assert (select count(*) = count(distinct client_uuid) from public.rolls), 'and no two share it';
  assert (select 'security_invoker=true' = any (reloptions) from pg_class where oid = 'public.rolls_flat'::regclass),
    'rolls_flat still reads as the person who asks';
  assert not exists (select 1 from pg_trigger where tgrelid = 'public.rolls'::regclass
                       and not tgisinternal and tgenabled <> 'O'), 'the triggers are back on';

  a := pg_temp.inv_user('qra');
  b := pg_temp.inv_user('qrb');

  perform pg_temp.como(a);
  insert into public.rolls (owner_user_id, code, status) values (a, 'QR-1', 'In Camera') returning id, client_uuid into r1, u1;
  assert u1 is not null, 'a film made without an id gets one';
  insert into public.rolls (owner_user_id, code, status, client_uuid) values (a, 'QR-2', 'In Camera', own) returning id into r2;
  assert (select client_uuid from public.rolls where id = r2) = own, 'the one the app sends is kept';
  perform pg_temp.espera_error(format(
    'insert into public.rolls (owner_user_id, code, status, client_uuid) values (%L, %L, %L, null)', a, 'QR-3', 'In Camera'), '23502');
  assert (select "CLIENT UUID" from public.rolls_flat where id = r1) = u1
     and (select "CLIENT UUID" from public.rolls_flat where id = r2) = own, 'the app reads it with the film';
  assert (select id from public.rolls where client_uuid = own and owner_user_id = a) = r2, 'its owner opens it';
  perform pg_temp.yo();

  -- Someone else who scans the label finds nothing, as if it did not exist.
  perform pg_temp.como(b);
  assert not exists (select 1 from public.rolls where client_uuid in (own, u1)), 'B does not find it';
  assert not exists (select 1 from public.rolls_flat where "CLIENT UUID" in (own, u1)), 'nor in the view';
  assert not exists (select 1 from public.rolls where client_uuid = gen_random_uuid()), 'same answer as a film that never was';
  perform pg_temp.yo();
  perform pg_temp.como(null);
  perform pg_temp.espera_error('select 1 from public.rolls_flat limit 1', '42501');
  perform pg_temp.yo();
end
$$;

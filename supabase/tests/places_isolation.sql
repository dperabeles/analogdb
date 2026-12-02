-- Nobody reaches another account's places (Task 1 of the places plan). Run
-- inside BEGIN / ROLLBACK after film_inventory_helpers.sql. Synthetic
-- accounts only. Checked by acting as each account, never by reading policies.
do $$
declare
  a uuid; b uuid; pa bigint; ra bigint; rb bigint; n int;
begin
  a := pg_temp.inv_user('placesisoa');
  b := pg_temp.inv_user('placesisob');

  perform pg_temp.como(a);
  insert into public.places (kind, label) values ('own', 'Finse') returning id into pa;
  assert (select owner_user_id from public.places where id = pa) = a, 'the owner defaults to the session';
  insert into public.rolls (owner_user_id, code, client_uuid, status, place_ids)
  values (a, 'ISO-A', gen_random_uuid(), 'In Camera', array[pa]) returning id into ra;
  assert (select locations from public.rolls where id = ra) = '{Finse}', 'A sees its own';

  -- B sees none of it.
  perform pg_temp.como(b);
  select count(*) into n from public.places where id = pa;
  assert n = 0, 'B does not see A''s place';
  select count(*) into n from public.rolls_flat where id = ra;
  assert n = 0, 'B does not see A''s roll';

  -- B cannot change it.
  with u as (update public.places set label = 'Robado' where id = pa returning 1)
  select count(*) into n from u;
  assert n = 0, 'B cannot rename A''s place';

  -- B cannot create one in A's name.
  perform pg_temp.espera_error(format(
    'insert into public.places (owner_user_id, kind, label) values (%L, ''own'', ''X'')', a), '42501');

  -- B cannot point a roll at A's place.
  insert into public.rolls (owner_user_id, code, client_uuid, status)
  values (b, 'ISO-B', gen_random_uuid(), 'In Camera') returning id into rb;
  perform pg_temp.espera_error(format(
    'update public.rolls set place_ids = array[%s] where id = %s', pa, rb), 'P0001');
  perform pg_temp.espera_error(format(
    'insert into public.rolls (owner_user_id, code, client_uuid, status, place_ids) values (%L, ''ISO-B2'', gen_random_uuid(), ''In Camera'', array[%s])',
    b, pa), 'P0001');

  -- A name B writes never lands on A's place.
  update public.rolls set locations = '{Finse}' where id = rb;
  assert (select place_ids[1] from public.rolls where id = rb) <> pa, 'same name, B''s own place';
  assert (select owner_user_id from public.places where id = (select place_ids[1] from public.rolls where id = rb)) = b,
    'the new place is B''s';

  -- Nobody deletes places from the app, not even their own.
  perform pg_temp.como(a);
  perform pg_temp.espera_error(format('delete from public.places where id = %s', pa), '42501');

  -- No session sees nothing.
  perform pg_temp.como(null);
  perform pg_temp.espera_error('select count(*) from public.places', '42501');

  perform pg_temp.yo();
  assert (select label from public.places where id = pa) = 'Finse', 'A''s place untouched';
  raise notice 'places_isolation: OK';
end $$;

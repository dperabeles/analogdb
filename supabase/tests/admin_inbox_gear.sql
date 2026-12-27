-- The admin's counter includes makers, cameras and lenses to review (ANA-218).
-- Run inside BEGIN / ROLLBACK after film_inventory_helpers.sql. Synthetic accounts only.
do $$
declare
  a uuid; adm uuid; maker bigint; mnt bigint; cam bigint; lens bigint;
  base jsonb; now_ jsonb;
begin
  a := pg_temp.inv_user('cinboxa');
  adm := pg_temp.inv_user('cinboxadm');
  update public.user_roles set role = 'admin' where user_id = adm;
  insert into public.manufacturers (name, status) values ('Prueba Contador', 'approved') returning id into maker;
  insert into public.lens_mounts (name) values ('Prueba Contador') returning id into mnt;

  perform pg_temp.como(adm);
  base := public.admin_inbox();
  perform pg_temp.yo();
  assert (base ->> 'es_admin')::boolean, 'the admin is one';

  -- One of each waits: it is counted by its name and in the total.
  perform pg_temp.como(a);
  cam := public.propose_camera_model(maker, 'Contador 1', 'SLR', '35mm');
  lens := public.propose_lens_model(maker, 'Contador 50mm f/2', mnt, 50, 50, 2);
  perform pg_temp.yo();
  insert into public.manufacturers (name, status, created_by) values ('Prueba Contador Nueva', 'pending', a);
  perform pg_temp.como(adm);
  now_ := public.admin_inbox();
  assert (now_ -> 'items' ->> 'cameras_pending')::int = (base -> 'items' ->> 'cameras_pending')::int + 1, 'a camera';
  assert (now_ -> 'items' ->> 'lenses_pending')::int = (base -> 'items' ->> 'lenses_pending')::int + 1, 'a lens';
  assert (now_ -> 'items' ->> 'makers_pending')::int = (base -> 'items' ->> 'makers_pending')::int + 1, 'a maker';
  assert (now_ ->> 'total')::int = (base ->> 'total')::int + 3, 'and all three in the total';
  assert (now_ ->> 'total')::int = (select sum(value::int) from jsonb_each_text(now_ -> 'items')),
    'the total is the sum of what it names';

  -- Reviewed, it stops waiting.
  perform public.admin_camera_model_review(cam, 'approved');
  perform public.admin_lens_model_review(lens, 'rejected');
  now_ := public.admin_inbox();
  assert (now_ ->> 'total')::int = (base ->> 'total')::int + 1, 'only the maker is left';
  perform pg_temp.yo();

  -- Nobody else learns anything, not even their own proposals.
  perform pg_temp.como(a);
  assert public.admin_inbox() = '{"total": 0, "items": {}, "es_admin": false}'::jsonb, 'a member reads nothing';
  perform pg_temp.yo();
  perform pg_temp.como(null);
  perform pg_temp.espera_error('select public.admin_inbox()', '42501');
  perform pg_temp.yo();
end $$;

-- A group of typed lenses can be put away by hand and undone, and a serial
-- number never leaves its owner's lens (20261226070000). Run inside BEGIN /
-- ROLLBACK after film_inventory_helpers.sql and the migration. Synthetic
-- accounts only.
do $$
declare
  a uuid; b uuid; adm uuid;
  mk bigint; k bigint; m42 bigint; x bigint; own bigint;
  l_a bigint; l_b bigint; l_b2 bigint; l_own bigint;
  res jsonb;
begin
  a := pg_temp.inv_user('lhida');
  b := pg_temp.inv_user('lhidb');
  adm := pg_temp.inv_user('lhidadm');
  update public.user_roles set role = 'admin' where user_id = adm;

  insert into public.manufacturers (name, status) values ('Prueba Oculta', 'approved') returning id into mk;
  insert into public.lens_mounts (name) values ('Prueba OK') returning id into k;
  insert into public.lens_mounts (name) values ('Prueba OM42') returning id into m42;
  insert into public.lens_models (manufacturer_id, name, mount_id, status, source)
  values (mk, 'Prueba X 50mm f/2', m42, 'approved', 'curada') returning id into x;
  insert into public.lenses (owner_user_id, maker, model, mount, serial_number)
  values (a, 'Prueba Oculta', 'X vieja', 'Prueba OK', 'SERIE-SECRETA-A') returning id into l_a;
  insert into public.lenses (owner_user_id, maker, model, mount, serial_number)
  values (b, 'Prueba Oculta', 'x  VIEJA', 'Prueba OK', 'SERIE-SECRETA-B') returning id into l_b;
  -- The same name for another mount is another card.
  insert into public.lenses (owner_user_id, maker, model, mount)
  values (b, 'Prueba Oculta', 'X vieja', 'Prueba OM42');

  perform pg_temp.como(a);
  perform pg_temp.espera_error(format('select public.admin_hide_unmatched_lenses(%L, %L, %L)', 'Prueba Oculta', 'X vieja', 'Prueba OK'), 'P1205');
  perform pg_temp.espera_error('select count(*) from app_private.lens_match_hidden', '42501');
  perform pg_temp.yo();
  assert not has_function_privilege('anon', 'public.admin_hide_unmatched_lenses(text, text, text)', 'execute'), 'not for anon';

  -- Put away by hand, and back.
  perform pg_temp.como(adm);
  assert (select count(*) from public.admin_unmatched_lenses() where maker = 'Prueba Oculta') = 2, 'two cards wait';
  res := public.admin_hide_unmatched_lenses('Prueba Oculta', 'X vieja', 'Prueba OK');
  assert (res ->> 'hidden')::int = 2, format('both spellings go (%s)', res);
  assert (select mount from public.admin_unmatched_lenses() where maker = 'Prueba Oculta') = 'Prueba OM42', 'the other mount stays';
  perform pg_temp.espera_error(format('select public.admin_hide_unmatched_lenses(%L, %L, %L)', 'Prueba Oculta', 'X vieja', 'Prueba OK'), 'P1109');
  perform pg_temp.espera_error(format('select public.admin_match_lenses(%L, %L, %L, %s)', 'Prueba Oculta', 'X vieja', 'Prueba OK', x), 'P1109');
  perform pg_temp.yo();

  -- Someone who types the same later still shows.
  -- With the serial of the other: nothing tells them apart.
  insert into public.lenses (owner_user_id, maker, model, mount, serial_number)
  select a, 'Prueba Oculta', 'X-vieja', 'Prueba OK', serial_number
    from public.lenses where id = l_a returning id into l_b2;
  perform pg_temp.como(adm);
  assert (select lenses from public.admin_unmatched_lenses() where maker = 'Prueba Oculta' and mount = 'Prueba OK') = 1, 'a new one shows';
  perform public.admin_lens_match_undo((res ->> 'batch')::uuid);
  assert (select lenses from public.admin_unmatched_lenses() where maker = 'Prueba Oculta' and mount = 'Prueba OK') = 3, 'undo puts them back';
  perform pg_temp.yo();
  assert (select lens_model_id is null and model = 'X vieja' from public.lenses where id = l_a), 'the lens never changed';

  -- ── The serial number is its owner's: proposing, reviewing, correcting,
  --    matching and undoing never read, change or copy it ──
  perform pg_temp.como(a);
  own := public.propose_lens_model(mk, 'Prueba nueva', k);
  insert into public.lenses (owner_user_id, maker, model, lens_model_id, serial_number)
  values (a, '', '', own, 'SERIE-SECRETA-C') returning id into l_own;
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  assert (select bool_and(to_jsonb(u)::text !~* 'seri') from public.admin_unmatched_lenses() u), 'not in the list';
  -- What the owner left out is filled before approving.
  perform public.admin_lens_model_update(own, mk, 'Prueba nueva 35mm f/2.8', m42, 35, 35, 2.8, null, 1970, 1980);
  perform public.admin_lens_model_review(own, 'approved');
  res := public.admin_match_lenses('Prueba Oculta', 'X vieja', 'Prueba OK', x);
  assert (res ->> 'matched')::int = 2, format('A and B (%s)', res);
  perform pg_temp.yo();
  assert (select status = 'approved' and focal_min = 35 and max_aperture = 2.8 and year_from = 1970
            from public.lens_models where id = own), 'corrected, then approved';
  assert (select model = 'Prueba nueva 35mm f/2.8' and mount = 'Prueba OM42' and focal_min = 35
                 and serial_number = 'SERIE-SECRETA-C' from public.lenses where id = l_own), 'her lens follows, her serial stays';
  assert (select serial_number = 'SERIE-SECRETA-A' from public.lenses where id = l_a)
     and (select serial_number = 'SERIE-SECRETA-B' from public.lenses where id = l_b), 'matching leaves it';
  assert not exists (select 1 from public.lens_models m where to_jsonb(m)::text like '%SERIE-SECRETA%')
     and not exists (select 1 from public.catalog_changes c where to_jsonb(c)::text like '%SERIE-SECRETA%')
     and not exists (select 1 from app_private.lens_matches m where to_jsonb(m)::text like '%SERIE-SECRETA%'),
    'nor in the catalog or its log';
  perform pg_temp.como(adm);
  perform public.admin_lens_match_undo((res ->> 'batch')::uuid);
  perform pg_temp.yo();
  assert (select serial_number = 'SERIE-SECRETA-A' and lens_model_id is null from public.lenses where id = l_a), 'undoing too';
end $$;

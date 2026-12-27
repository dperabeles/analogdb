-- Two pieces of the same model and joining a piece given twice
-- (20261227010000). Run inside BEGIN / ROLLBACK after
-- film_inventory_helpers.sql. Synthetic accounts only.
do $$
declare
  a uuid; b uuid;
  c1 bigint; c2 bigint; c3 bigint; b1 bigint;
  r1 bigint; r2 bigint; r3 bigint;
  p1 uuid; p2 uuid; j jsonb; m uuid; m2 uuid;
  k text;
begin
  a := pg_temp.inv_user('gema');
  b := pg_temp.inv_user('gemb');

  -- ── Twins ──
  perform pg_temp.como(a);
  insert into public.cameras (owner_user_id, maker, model, format)
  values (a, 'Prueba Gemela', 'Uno', '35') returning id into c1;
  perform pg_temp.espera_error(format(
    'insert into public.cameras (owner_user_id, maker, model) values (%L, %L, %L)', a, 'prueba gemela', 'UNO'), '23505');
  insert into public.cameras (owner_user_id, maker, model, format, nickname)
  values (a, 'Prueba Gemela', 'Uno', '35', 'Negra') returning id into c2;
  insert into public.cameras (owner_user_id, maker, model, format, serial_number)
  values (a, 'Prueba Gemela', 'Uno', '35', 'S-1') returning id into c3;
  perform pg_temp.espera_error(format(
    'insert into public.cameras (owner_user_id, maker, model, nickname) values (%L, %L, %L, %L)',
    a, 'Prueba Gemela', 'Uno', 'NEGRA'), '23505');
  perform pg_temp.espera_error(format('update public.cameras set nickname = null where id = %s', c2), '23505');
  perform pg_temp.espera_error(format('update public.cameras set nickname = %L where id = %s', '', c2), '23514');
  perform pg_temp.espera_error(format('update public.cameras set nickname = %L where id = %s', repeat('x', 41), c2), '23514');

  insert into public.rolls (owner_user_id, code, status, camera_id) values (a, 'GEM-1', 'In Camera', c2) returning id into r1;
  insert into public.rolls (owner_user_id, code, status, camera_id) values (a, 'GEM-2', 'In Camera', c2) returning id into r2;
  insert into public.rolls (owner_user_id, code, status, camera_id) values (a, 'GEM-3', 'In Camera', c1) returning id into r3;
  assert (select "CAMERA NICKNAME" from public.rolls_flat where id = r1) = 'Negra', 'a roll shows which one it is';
  assert (select "CAMERA NICKNAME" is null from public.rolls_flat where id = r3), 'the other one has no nickname';
  perform pg_temp.yo();

  -- ── Another account can do nothing with them ──
  perform pg_temp.como(b);
  insert into public.cameras (owner_user_id, maker, model) values (b, 'Prueba Gemela', 'Uno') returning id into b1;
  assert public.gear_merge_preview('camera', c2, c1) is null, 'B sees nothing of A';
  perform pg_temp.espera_error(format('select public.gear_merge(%L, %s, %s)', 'camera', c2, c1), 'P1109');
  perform pg_temp.espera_error(format('select public.gear_merge(%L, %s, %s)', 'camera', b1, c1), 'P1109');
  perform pg_temp.espera_error(format('select public.gear_merge(%L, %s, %s)', 'camera', c1, b1), 'P1109');
  perform pg_temp.yo();
  perform pg_temp.como(null);
  perform pg_temp.espera_error(format('select public.gear_merge(%L, %s, %s)', 'camera', c2, c1), '42501');
  perform pg_temp.espera_error('select * from public.gear_merges', '42501');
  perform pg_temp.yo();

  -- ── A camera with everything ──
  insert into public.equipment_purchases (owner_user_id, kind, camera_id, amount_minor, currency)
  values (a, 'camera', c2, 100000, 'MXN') returning id into p1;
  insert into public.equipment_purchases (owner_user_id, kind, camera_id, amount_minor, currency)
  values (a, 'camera', c1, 200000, 'MXN') returning id into p2;
  insert into public.profile_preferences (user_id, favorite_camera_id) values (a, c2)
  on conflict (user_id) do update set favorite_camera_id = excluded.favorite_camera_id;
  update public.cameras set serial_number = 'N-9' where id = c2;

  perform pg_temp.como(a);
  perform pg_temp.espera_error(format('select public.gear_merge(%L, %s, %s)', 'camera', c1, c1), 'P1103');
  perform pg_temp.espera_error(format('select public.gear_merge(%L, %s, %s)', 'lens', c2, c1), 'P1109');
  perform pg_temp.espera_error(format('select public.gear_merge(%L, %s, %s)', 'camera', c2, c3), 'P1117');
  perform pg_temp.espera_error(format('select public.gear_merge(%L, %s, %s)', 'camera', c2, c1), 'P1116');
  j := public.gear_merge_preview('camera', c2, c1);
  assert (j ->> 'rolls')::int = 2 and not (j ->> 'different_serials')::boolean
     and (j #>> '{from_purchase,amount_minor}')::bigint = 100000
     and (j #>> '{into_purchase,amount_minor}')::bigint = 200000, 'the preview says it all: ' || j;
  assert (public.gear_merge_preview('camera', c2, c3) ->> 'different_serials')::boolean, 'two serials are two cameras';

  m := public.gear_merge('camera', c2, c1, c2);
  assert not exists (select 1 from public.cameras where id = c2), 'the joined one is gone';
  assert (select count(*) from public.rolls where camera_id = c1) = 3, 'its rolls moved';
  assert (select serial_number from public.cameras where id = c1) = 'N-9', 'and its serial';
  assert (select favorite_camera_id from public.profile_preferences where user_id = a) = c1, 'and the favourite';
  assert (select source_item_id = c1 and camera_id = c1 and voided_at is null
            from public.equipment_purchases where id = p1), 'and the purchase that was chosen';
  assert (select voided_at is not null from public.equipment_purchases where id = p2), 'the other no longer counts';
  assert (select absorbed_name from public.gear_merges where id = m) = 'Prueba Gemela Uno · Negra', 'it keeps its name';
  -- A phone that did not know yet.
  insert into public.rolls (owner_user_id, code, status, camera_id) values (a, 'GEM-4', 'In Camera', c2);
  assert (select camera_id from public.rolls where owner_user_id = a and code = 'GEM-4') = c1, 'an old id means the one that stayed';
  -- The owner changes one roll afterwards.
  update public.rolls set camera_id = c3 where id = r2;
  perform pg_temp.yo();

  perform pg_temp.como(b);
  assert not exists (select 1 from public.gear_merges), 'B never sees A''s joins';
  perform pg_temp.espera_error(format('select public.gear_merge_undo(%L)', m), 'P1109');
  perform pg_temp.yo();

  -- ── Nothing writes the record by hand ──
  perform pg_temp.como(a);
  perform pg_temp.espera_error(format('update public.gear_merges set kept_id = 1 where id = %L', m), '42501');
  perform pg_temp.espera_error(format('delete from public.gear_merges where id = %L', m), '42501');

  assert public.gear_merge_undo(m) = c2, 'it comes back with its own id';
  assert (select nickname = 'Negra' and serial_number = 'N-9' from public.cameras where id = c2), 'as it was';
  assert (select serial_number is null from public.cameras where id = c1), 'the other gives back the serial';
  assert (select camera_id from public.rolls where id = r1) = c2, 'its roll is back';
  assert (select camera_id from public.rolls where id = r2) = c3, 'a roll changed later stays as its owner left it';
  assert (select camera_id from public.rolls where id = r3) = c1, 'the other''s roll never moved';
  assert (select favorite_camera_id from public.profile_preferences where user_id = a) = c2, 'the favourite is back';
  perform pg_temp.yo();
  assert (select source_item_id = c2 and camera_id = c2 and voided_at is null
            from public.equipment_purchases where id = p1), 'its purchase is back';
  assert (select source_item_id = c1 and camera_id = c1 and voided_at is null
            from public.equipment_purchases where id = p2), 'and the voided one counts again';
  assert not exists (select 1 from public.gear_merges where owner_user_id = a), 'nothing left to undo';
  assert not exists (select 1 from public.deleted_rows where tabla = 'cameras' and fila_id = c2::text), 'nor in the bin';

  -- ── The other way: the purchase that stays is the other's ──
  perform pg_temp.como(a);
  m := public.gear_merge('camera', c2, c1, c1);
  assert (select voided_at is null from public.equipment_purchases where id = p2), 'the kept one stays';
  assert (select voided_at is not null from public.equipment_purchases where id = p1), 'the joined one is voided';
  perform public.gear_merge_undo(m);
  assert (select voided_at is null and camera_id = c2 and label is null from public.equipment_purchases where id = p1), 'and comes back whole';

  -- ── A chain: first the last one ──
  update public.cameras set nickname = 'Tres', serial_number = null where id = c3;
  update public.cameras set serial_number = null where id = c2;
  m := public.gear_merge('camera', c2, c1, c1);
  m2 := public.gear_merge('camera', c1, c3);
  assert (select camera_id from public.rolls where id = r1) = c3, 'everything ends on the last';
  assert app_private.gear_live('camera', c2, a) = c3, 'an old id follows the chain';
  perform pg_temp.espera_error(format('select public.gear_merge_undo(%L)', m), 'P1114');
  perform public.gear_merge_undo(m2);
  perform public.gear_merge_undo(m);
  assert (select camera_id from public.rolls where id = r1) = c2, 'and both can be undone';

  -- Undoing when there is already another just like it.
  m := public.gear_merge('camera', c2, c1, c1);
  insert into public.cameras (owner_user_id, maker, model, nickname) values (a, 'Prueba Gemela', 'Uno', 'negra');
  perform pg_temp.espera_error(format('select public.gear_merge_undo(%L)', m), 'P1115');
  assert (select camera_id from public.rolls where id = r1) = c1, 'a refused undo changes nothing';
  perform pg_temp.yo();

  -- ── Thirty days ──
  update public.gear_merges set merged_at = now() - interval '31 days' where id = m;
  perform pg_temp.como(a);
  perform pg_temp.espera_error(format('select public.gear_merge_undo(%L)', m), 'P1109');
  perform pg_temp.yo();
  perform app_private.purge_old_trash();
  assert not exists (select 1 from public.gear_merges where id = m), 'an old join is forgotten';

  -- ── Closing the account leaves nothing ──
  perform pg_temp.como(a);
  m := public.gear_merge('camera', c3, c1);
  perform public.delete_my_account();
  perform pg_temp.yo();
  -- The flag lasts for the transaction; the next blocks delete as usual.
  perform set_config('app.borrando_cuenta', '', true);
  assert not exists (select 1 from public.gear_merges where owner_user_id = a), 'nor when the account is closed';
end $$;

do $$
declare
  a uuid; l1 bigint; l2 bigint; l3 bigint; r1 bigint; r2 bigint;
  f1 uuid; f2 uuid; f3 uuid; m uuid;
begin
  a := pg_temp.inv_user('gemc');
  perform pg_temp.como(a);
  -- The same lens given twice, once under the mount it is adapted to.
  insert into public.lenses (owner_user_id, maker, model, mount)
  values (a, 'Prueba Gemela', 'Lente', 'M42') returning id into l1;
  insert into public.lenses (owner_user_id, maker, model, mount)
  values (a, 'Prueba Gemela', 'Lente', 'Pentax K') returning id into l2;
  insert into public.lenses (owner_user_id, maker, model, mount, nickname)
  values (a, 'Prueba Gemela', 'Lente', 'M42', 'Plata') returning id into l3;
  insert into public.rolls (owner_user_id, code, status, lens_id) values (a, 'GEL-1', 'In Camera', l2) returning id into r1;
  insert into public.rolls (owner_user_id, code, status, lens_id) values (a, 'GEL-2', 'In Camera', l1) returning id into r2;
  insert into public.roll_exposures (roll_id, frame_number, lens_id, lens_source, lens_snapshot)
  values (r1, 1, l2, 'roll_default', '{"version": 1, "display_name": "x"}') returning id into f1;
  insert into public.roll_exposures (roll_id, frame_number, lens_id, lens_source, lens_snapshot)
  values (r2, 1, l2, 'frame_selected', '{"version": 1, "display_name": "x"}') returning id into f2;
  insert into public.roll_exposures (roll_id, frame_number, lens_id, lens_source, lens_snapshot)
  values (r2, 2, l3, 'frame_selected', '{"version": 1, "display_name": "x"}') returning id into f3;
  assert (select lens_snapshot ->> 'nickname' from public.roll_exposures where id = f3) = 'Plata', 'a frame says which one';
  update public.lenses set nickname = 'Cromo' where id = l3;
  assert (select lens_snapshot ->> 'nickname' from public.roll_exposures where id = f3) = 'Cromo', 'and follows a change';

  assert (public.gear_merge_preview('lens', l2, l1) ->> 'frames')::int = 2, 'its frames are counted';
  m := public.gear_merge('lens', l2, l1);
  assert (select lens_id from public.rolls where id = r1) = l1, 'the roll moved';
  assert (select array_agg(distinct lens_id) from public.roll_exposures where id in (f1, f2)) = array[l1], 'and both frames';
  assert (select lens_snapshot ->> 'mount' from public.roll_exposures where id = f2) = 'M42', 'with what the lens is';
  assert (select adapted_mounts from public.lenses where id = l1) = array['Pentax K'], 'it still fits where it was used';
  -- A frame written offline with the old lens.
  insert into public.roll_exposures (roll_id, frame_number, lens_id, lens_source, lens_snapshot)
  values (r2, 3, l2, 'frame_selected', '{"version": 1, "display_name": "x"}');
  assert (select lens_id from public.roll_exposures where roll_id = r2 and frame_number = 3) = l1, 'an old id means the one that stayed';

  perform public.gear_merge_undo(m);
  assert (select lens_id from public.rolls where id = r1) = l2, 'the roll is back';
  assert (select array_agg(distinct lens_id) from public.roll_exposures where id in (f1, f2)) = array[l2], 'and its frames';
  assert (select adapted_mounts from public.lenses where id = l1) = '{}', 'and the list is as it was';
  assert (select mount from public.lenses where id = l2) = 'Pentax K', 'with its own mount';

  -- A deleted twin keeps its nickname on its rolls.
  update public.rolls set lens_id = l3 where id = r1;
  delete from public.lenses where id = l3;
  assert (select "LENS NICKNAME" from public.rolls_flat where id = r1) = 'Cromo', 'the roll keeps it';
  perform pg_temp.yo();
end $$;

-- A person can link both to the same catalogue model.
do $$
declare
  a uuid; v_model bigint; v_other bigint; v_maker text; v_name text; x bigint; y bigint;
begin
  a := pg_temp.inv_user('gemd');
  select m.id, mf.name, m.name into v_model, v_maker, v_name
    from public.camera_models m join public.manufacturers mf on mf.id = m.manufacturer_id
   where m.status = 'approved' and mf.status = 'approved'
     and app_private.camera_text_model(mf.name, m.name) = m.id
   order by m.id limit 1;
  perform pg_temp.como(a);
  insert into public.cameras (owner_user_id, camera_model_id) values (a, v_model) returning id into x;
  perform pg_temp.espera_error(format(
    'insert into public.cameras (owner_user_id, camera_model_id) values (%L, %s)', a, v_model), '23505');
  insert into public.cameras (owner_user_id, maker, model, nickname)
  values (a, v_maker, v_name, 'Otra') returning id into y;
  assert (select camera_model_id from public.cameras where id = y) = v_model, 'a typed twin follows the catalogue too';
  perform pg_temp.yo();

  -- Merging two models only stops where nothing would tell the pieces apart.
  select m.id into v_other from public.camera_models m
   where m.status = 'approved' and m.id <> v_model order by m.id limit 1;
  update public.cameras set camera_model_id = v_other where id = y;
  assert app_private.camera_model_collisions(v_other, v_model) = 0, 'twins are no collision';
  update public.cameras set nickname = null where id = y;
  assert app_private.camera_model_collisions(v_other, v_model) = 1, 'two alike still are';
end $$;

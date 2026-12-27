-- Lens catalog (20261225120000): models, a user's lens that follows its
-- model, proposals, moderation and matching what was typed. Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; adm uuid;
  mk bigint; mk2 bigint; k bigint; m42 bigint; fd bigint; fixed bigint;
  p50 bigint; zoom bigint; h44 bigint; a_own bigint; b_own bigint; dup bigint; other bigint;
  l1 bigint; l2 bigint; l3 bigint; l4 bigint; l5 bigint; cam bigint; roll bigint;
  r public.lenses; res jsonb; ch bigint; ch2 bigint; n integer;
begin
  -- ── The key: spelling does not make another model, a star does ──
  assert app_private.lens_model_key('New FD 50mm f/1.4') = app_private.lens_model_key('new fd 50mm F1.4'),
    'spelling does not make another lens';
  assert app_private.lens_model_key('EF 28-90mm f/4.0-5.6') = app_private.lens_model_key('EF 28-90mm f4-5.6')
     and app_private.lens_model_key('50mm f2.0') <> app_private.lens_model_key('50mm f/2.8'), 'f/4.0 is f/4';
  assert app_private.lens_model_key('Pentax-A* 300mm f/4') <> app_private.lens_model_key('Pentax-A 300mm f/4'),
    'a star does';

  a := pg_temp.inv_user('lensa');
  b := pg_temp.inv_user('lensb');
  adm := pg_temp.inv_user('lensadm');
  update public.user_roles set role = 'admin' where user_id = adm;

  insert into public.manufacturers (name, status) values ('Prueba Optica', 'approved') returning id into mk;
  insert into public.manufacturers (name, status) values ('KMZ Lentes', 'approved') returning id into mk2;
  insert into public.lens_mounts (name) values ('Prueba K') returning id into k;
  insert into public.lens_mounts (name) values ('Prueba M42') returning id into m42;
  insert into public.lens_mounts (name) values ('Prueba FD') returning id into fd;
  select id into fixed from public.lens_mounts where name = 'Lente integrado';

  insert into public.lens_models (manufacturer_id, name, mount_id, focal_min, focal_max, max_aperture, status, source)
  values (mk, 'Serie A 50mm f/2', k, 50, 50, 2, 'approved', 'curada') returning id into p50;
  insert into public.lens_models (manufacturer_id, name, mount_id, focal_min, focal_max, max_aperture,
                                  max_aperture_tele, status, source)
  values (mk, 'Serie A 28-80mm f/3.5-4.5', k, 28, 80, 3.5, 4.5, 'approved', 'curada') returning id into zoom;
  insert into public.lens_models (manufacturer_id, name, mount_id, focal_min, focal_max, max_aperture, status, source)
  values (mk2, '44-2 58mm f/2', m42, 58, 58, 2, 'approved', 'curada') returning id into h44;
  -- The same name for another mount is another lens; on the same mount, not.
  insert into public.lens_models (manufacturer_id, name, mount_id, status) values (mk, 'Serie A 50mm f/2', fd, 'approved')
  returning id into other;
  perform pg_temp.espera_error(format(
    'insert into public.lens_models (manufacturer_id, name, mount_id, status) values (%s, %L, %s, %L)',
    mk, 'serie a 50 mm F2', k, 'approved'), '23505');
  perform pg_temp.espera_error(format(
    'insert into public.lens_models (manufacturer_id, name, status) values (%s, %L, %L)', mk, 'Sin montura', 'approved'), '23502');
  perform pg_temp.espera_error(format(
    'insert into public.lens_models (manufacturer_id, name, mount_id, focal_min, focal_max) values (%s, %L, %s, 80, 28)',
    mk, 'Al reves', k), '23514');
  perform pg_temp.espera_error(format(
    'insert into public.lens_models (manufacturer_id, name, mount_id, focal_min) values (%s, %L, %s, 80)',
    mk, 'A medias', k), '23514');

  -- What was typed says more than an aperture typed wrong or shared by several.
  insert into public.lens_models (manufacturer_id, name, mount_id, focal_min, focal_max, max_aperture, status)
  values (mk, 'EF 28-90mm f/4-5.6', fd, 28, 90, 4, 'approved'), (mk, 'EF 28-90mm f/4-5.6 II USM', fd, 28, 90, 4, 'approved'),
         (mk, 'Serie M 50mm f/1.7', k, 50, 50, 1.7, 'approved');
  assert (select name from public.lens_models where id = app_private.lens_text_suggestion(
    'Prueba Optica', 'Prueba Optica 28-90 4-5.6 II USM', 'Prueba FD', 28, 90, 4)) = 'EF 28-90mm f/4-5.6 II USM', 'the one it names';
  assert (select name from public.lens_models where id = app_private.lens_text_suggestion(
    'Prueba Optica', 'M 50mm f1.7', 'Prueba K', 50, 50, 2)) = 'Serie M 50mm f/1.7', 'the name before the aperture';
  assert (select id from public.lens_models where id = app_private.lens_text_suggestion(
    'KMZ Lentes', 'Helios viejo', 'Prueba K', 58, 58, 2)) = h44, 'with no name, its optics';

  -- ── Proposals ──
  perform pg_temp.como(a);
  a_own := public.propose_lens_model(mk, '  Secreto   de A 35mm f/2 ', k, 35, 35, 2);
  assert (select name = 'Secreto de A 35mm f/2' and status = 'pending' and created_by = a
            from public.lens_models where id = a_own), 'a proposal, trimmed and pending';
  assert public.propose_lens_model(mk, 'secreto de a 35mm F2', k) = a_own, 'proposed twice is one';
  assert public.propose_lens_model(mk, 'serie a 50mm f2', k) = p50, 'one that exists is that one';
  perform pg_temp.espera_error(format('select public.propose_lens_model(%s, %L, null)', mk, 'X 1'), 'P1103');
  perform pg_temp.espera_error(format('select public.propose_lens_model(%s, %L, %s)', mk, 'X 1', fixed), 'P1103');
  perform pg_temp.espera_error(format('select public.propose_lens_model(%s, %L, %s, 80, 28)', mk, 'X 1', k), 'P1103');
  perform pg_temp.espera_error(format('select public.propose_lens_model(%s, %L, %s, 50, 50, 2, 1.4)', mk, 'X 1', k), 'P1103');
  perform pg_temp.espera_error(format('select public.propose_lens_model(-1, %L, %s)', 'X 1', k), 'P1103');
  perform pg_temp.yo();

  -- ── Isolation ──
  perform pg_temp.como(b);
  assert exists (select 1 from public.lens_models where id = p50), 'B reads the catalog';
  assert not exists (select 1 from public.lens_models where id = a_own), 'B never sees A''s proposal';
  b_own := public.propose_lens_model(mk, 'Secreto de A 35mm f/2', k);
  assert b_own <> a_own, 'nor learns of it by proposing the same';
  perform pg_temp.espera_error(format(
    'insert into public.lenses (owner_user_id, maker, model, lens_model_id) values (%L, ''x'', ''y'', %s)', b, a_own), 'P1103');
  perform pg_temp.espera_error(format(
    'insert into public.lenses (owner_user_id, maker, model, lens_model_id) values (%L, ''x'', ''y'', %s)', b, -1), 'P1103');
  perform pg_temp.espera_error(format(
    'insert into public.lens_models (manufacturer_id, name, mount_id) values (%s, %L, %s)', mk, 'Hack', k), '42501');
  perform pg_temp.espera_error(format('update public.lens_models set name = %L where id = %s', 'Hack', p50), '42501');
  perform pg_temp.espera_error(format('select public.admin_lens_model_review(%s, %L)', a_own, 'approved'), 'P1205');
  perform pg_temp.espera_error('select * from public.admin_unmatched_lenses()', 'P1205');
  perform pg_temp.espera_error('select * from app_private.lens_matches', '42501');
  perform pg_temp.yo();

  -- ── A lens follows its model ──
  perform pg_temp.como(a);
  insert into public.lenses (owner_user_id, maker, model, mount, lens_model_id, serial_number, adapted_mounts)
  values (a, 'otra cosa', 'lo que sea', 'Prueba FD', h44, 'SN-1', array['Prueba K', 'Prueba M42'])
  returning id into l1;
  select * into r from public.lenses where id = l1;
  assert r.maker = 'KMZ Lentes' and r.model = '44-2 58mm f/2' and r.mount = 'Prueba M42', 'the catalog name and mount';
  assert r.focal_min = 58 and r.focal_max = 58 and r.max_aperture = 2 and r.max_aperture_tele is null
     and r.is_zoom = false, 'and its data';
  assert r.serial_number = 'SN-1' and r.adapted_mounts = array['Prueba K'], 'what is hers stays; its own mount goes';

  insert into public.lenses (owner_user_id, maker, model, lens_model_id) values (a, '', '', zoom) returning id into l2;
  select * into r from public.lenses where id = l2;
  assert r.is_zoom and r.focal_min = 28 and r.focal_max = 80 and r.max_aperture_tele = 4.5, 'a zoom';

  -- The installed app rewrites every field: the model wins, the rest is kept.
  update public.lenses set maker = 'Kmz lentes', model = 'Helios', mount = 'Prueba K', focal_min = 50, focal_max = 50,
         show_in_quick_mode = false, serial_number = 'SN-2' where id = l1;
  select * into r from public.lenses where id = l1;
  assert r.model = '44-2 58mm f/2' and r.maker = 'KMZ Lentes' and r.mount = 'Prueba M42' and r.focal_min = 58, 'the model comes back';
  assert not r.show_in_quick_mode and r.serial_number = 'SN-2' and r.adapted_mounts = array['Prueba K'], 'hers is saved';

  -- Her proposal is hers to use; no data in the model leaves what she wrote.
  insert into public.lenses (owner_user_id, maker, model, lens_model_id) values (a, 'x', 'y', a_own) returning id into l3;
  assert (select model from public.lenses where id = l3) = 'Secreto de A 35mm f/2', 'A uses her proposal';
  perform pg_temp.yo();

  -- ── Written by hand: exactly a model links itself, with the mount too ──
  perform pg_temp.como(b);
  insert into public.lenses (owner_user_id, maker, model, mount, focal_min, focal_max)
  values (b, 'prueba optica', 'Prueba Optica serie-a 50mm f2', 'prueba k', 50, 50) returning id into l4;
  insert into public.lenses (owner_user_id, maker, model, mount) values (b, 'kmz lentes', '44-2 58mm f2', 'Prueba K')
  returning id into l5;
  perform pg_temp.yo();
  assert (select lens_model_id = p50 and model = 'Serie A 50mm f/2' and maker = 'Prueba Optica' from public.lenses where id = l4),
    'maker, name and mount: it links itself';
  assert exists (select 1 from app_private.lens_matches where lens_id = l4 and model_id = p50 and matched_by is null), 'recorded';
  assert (select lens_model_id is null and mount = 'Prueba K' from public.lenses where id = l5), 'another mount waits for the panel';

  -- ── The panel ──
  -- B's camera of the K mount and a roll shot with the lens.
  perform pg_temp.como(b);
  insert into public.cameras (owner_user_id, maker, model, mount) values (b, 'Libre', 'Con K', 'Prueba K') returning id into cam;
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  assert (select lenses = 1 and people = 1 and suggestion_id = h44 from public.admin_unmatched_lenses()
           where lower(maker) = 'kmz lentes'), 'one card, with its suggestion';
  perform pg_temp.espera_error(format('select public.admin_match_lenses(%L, %L, %L, %s)', 'KMZ Lentes', '44-2 58mm f/2', 'Prueba K', a_own), 'P1103');
  perform pg_temp.espera_error(format('select public.admin_match_lenses(%L, %L, %L, %s)', 'Nadie', 'Nada', 'Prueba K', h44), 'P1109');
  res := public.admin_match_lenses('KMZ LENTES', '44 2 58mm f2', 'prueba k', h44);
  perform pg_temp.yo();
  assert (res ->> 'matched')::int = 1 and (res ->> 'skipped')::int = 0, format('matched (%s)', res);
  select * into r from public.lenses where id = l5;
  assert r.lens_model_id = h44 and r.mount = 'Prueba M42' and r.adapted_mounts = array['Prueba K'],
    'the Helios is M42 and still goes on the K camera';

  -- Undone, it is as it was; and does not link again.
  perform pg_temp.como(adm);
  assert public.admin_lens_match_undo(gen_random_uuid()) = 0, 'nothing to undo';
  assert public.admin_lens_match_undo((res ->> 'batch')::uuid) = 1, 'one undone';
  perform pg_temp.yo();
  select * into r from public.lenses where id = l5;
  assert r.lens_model_id is null and r.mount = 'Prueba K' and r.model = '44-2 58mm f2' and r.adapted_mounts = '{}'
     and r.focal_min is null and r.is_zoom is null, 'as written';

  -- Without keeping the mount; then the owner edits her list, and undoing leaves hers.
  perform pg_temp.como(adm);
  res := public.admin_match_lenses('KMZ Lentes', '44-2 58mm f/2', 'Prueba K', h44, false);
  perform pg_temp.yo();
  assert (select adapted_mounts = '{}' and mount = 'Prueba M42' from public.lenses where id = l5), 'the mount is not kept';
  perform pg_temp.como(b);
  update public.lenses set adapted_mounts = array['Prueba FD'] where id = l5;
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  perform public.admin_lens_match_undo((res ->> 'batch')::uuid);
  perform pg_temp.yo();
  assert (select adapted_mounts = array['Prueba FD'] and mount = 'Prueba K' from public.lenses where id = l5), 'hers stays';

  -- A second of the same model is skipped, and leaves the list of the panel.
  perform pg_temp.como(a);
  -- With the serial of the first: nothing tells them apart.
  insert into public.lenses (owner_user_id, maker, model, mount, serial_number)
  values (a, 'Kmz Lentes', 'Helios viejo', 'Prueba K',
          (select o.serial_number from public.lenses o where o.owner_user_id = a and o.lens_model_id = h44))
  returning id into l3;
  perform pg_temp.yo();
  perform pg_temp.como(b);
  update public.lenses set model = 'helios  viejo', adapted_mounts = '{}' where id = l5;
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  assert (select lenses = 2 and people = 2 from public.admin_unmatched_lenses() where lower(model) like 'helios%viejo'), 'two spellings, one card';
  res := public.admin_match_lenses('KMZ Lentes', 'Helios viejo', 'Prueba K', h44);
  assert (res ->> 'matched')::int = 1 and (res ->> 'skipped')::int = 1, format('A already has one (%s)', res);
  assert not exists (select 1 from public.admin_unmatched_lenses() where lower(model) like 'helios%viejo'), 'the card is done';
  perform pg_temp.yo();

  -- ── Fixing a model: its lenses follow; the mount is kept by who has a camera of it ──
  perform pg_temp.como(adm);
  ch := public.admin_lens_model_update(p50, mk, 'Serie A 50mm f/1.9', fd, 50, 50, 1.9, null, 1980, null);
  perform pg_temp.espera_error(format('select public.admin_lens_model_update(%s, %s, %L, %s, 50, 50, 2, null, null, null)',
    p50, mk, 'Serie A 50mm f/2', fd), 'P1113');
  perform pg_temp.espera_error(format('select public.admin_lens_model_update(%s, %s, %L, null, 50, 50, 2, null, null, null)', p50, mk, 'X'), 'P1103');
  perform pg_temp.yo();
  select * into r from public.lenses where id = l4;
  assert r.model = 'Serie A 50mm f/1.9' and r.max_aperture = 1.9 and r.mount = 'Prueba FD', 'the lens follows the fix';
  assert r.adapted_mounts = array['Prueba K'], 'and B, with a K camera, keeps it there';
  assert exists (select 1 from public.catalog_changes where id = ch and entity = 'lens_model' and action = 'edit'), 'logged';

  -- ── Review: approving one that exists merges into it ──
  perform pg_temp.como(a);
  dup := public.propose_lens_model(mk, 'Serie A 50mm f/1.9', k);
  insert into public.lenses (owner_user_id, maker, model, lens_model_id) values (a, 'x', 'y', dup) returning id into l3;
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  assert public.admin_lens_model_review(a_own, 'approved') is null, 'approved as it is';
  assert public.admin_lens_model_review(b_own, 'approved') is not null, 'the second is the first';
  assert (select status = 'merged' and merged_into = a_own from public.lens_models where id = b_own), 'merged';
  perform pg_temp.espera_error(format('select public.admin_lens_model_review(%s, %L)', b_own, 'approved'), 'P1114');
  perform pg_temp.espera_error(format('select public.admin_lens_model_review(%s, %L)', a_own, 'quizas'), 'P1103');

  -- ── Merge across mounts, and undo ──
  res := public.admin_lens_model_merge_preview(dup, p50);
  assert (res ->> 'lenses')::int = 1 and (res ->> 'people')::int = 1 and (res ->> 'collisions')::int = 0, format('%s', res);
  ch := public.admin_lens_model_merge(dup, p50);
  perform pg_temp.yo();
  assert (select lens_model_id = p50 and mount = 'Prueba FD' and adapted_mounts = '{}' from public.lenses where id = l3),
    'moved; A has no K camera to keep it for';
  -- An id the app kept from before means its target.
  perform pg_temp.como(b);
  perform pg_temp.espera_error(format(
    'insert into public.lenses (owner_user_id, maker, model, lens_model_id) values (%L, ''x'', ''y'', %s)', b, dup), '23505');
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  perform public.admin_lens_model_undo_merge(ch);
  perform pg_temp.espera_error(format('select public.admin_lens_model_undo_merge(%s)', ch), 'P1114');
  perform pg_temp.yo();
  assert (select lens_model_id = dup and mount = 'Prueba K' and adapted_mounts = '{}' from public.lenses where id = l3), 'undone';

  -- Two lenses of one person would become one name: refused, nothing moved.
  perform pg_temp.como(a);
  insert into public.lenses (owner_user_id, maker, model, lens_model_id) values (a, 'x', 'y', p50);
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  assert (public.admin_lens_model_merge_preview(dup, p50) ->> 'collisions')::int = 1, 'the preview warns';
  perform pg_temp.espera_error(format('select public.admin_lens_model_merge(%s, %s)', dup, p50), 'P1115');

  -- ── Makers and mounts carry the lenses along ──
  perform public.admin_manufacturer_update(mk, 'Prueba Optica Dos');
  perform pg_temp.yo();
  assert (select maker from public.lenses where id = l4) = 'Prueba Optica Dos', 'the maker''s new name';
  perform pg_temp.como(adm);
  assert (public.admin_manufacturer_merge_preview(mk2, mk) ->> 'lens_models')::int = 1, 'the maker preview counts lenses';
  ch := public.admin_manufacturer_merge(mk2, mk);
  perform pg_temp.yo();
  assert (select maker from public.lenses where id = l1) = 'Prueba Optica Dos', 'a merged maker';
  perform pg_temp.como(adm);
  perform public.admin_manufacturer_undo_merge(ch);
  perform pg_temp.yo();
  assert (select maker from public.lenses where id = l1) = 'KMZ Lentes', 'and undone';

  -- A lens and a camera written by hand follow the mount's name too.
  perform pg_temp.como(a);
  insert into public.lenses (owner_user_id, maker, model, mount) values (a, 'Libre', 'A mano', 'Prueba K') returning id into l2;
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  perform public.admin_lens_mount_update(k, 'Prueba K Nueva');
  perform pg_temp.yo();
  assert (select mount from public.lenses where id = l2) = 'Prueba K Nueva', 'a lens written by hand';
  assert (select mount from public.cameras where id = cam) = 'Prueba K Nueva', 'and a camera';
  assert (select mount from public.lenses where id = l3) = 'Prueba K Nueva', 'one with a model';
  assert (select adapted_mounts from public.lenses where id = l4) = array['Prueba K Nueva'], 'and the adapted';

  perform pg_temp.como(adm);
  ch := public.admin_lens_mount_merge(k, m42);
  perform pg_temp.yo();
  assert (select mount from public.lenses where id = l2) = 'Prueba M42'
     and (select mount from public.cameras where id = cam) = 'Prueba M42'
     and (select mount from public.lenses where id = l3) = 'Prueba M42', 'merged';
  perform pg_temp.como(adm);
  perform public.admin_lens_mount_undo_merge(ch);
  perform pg_temp.yo();
  assert (select mount from public.lenses where id = l2) = 'Prueba K Nueva'
     and (select mount from public.cameras where id = cam) = 'Prueba K Nueva'
     and (select mount from public.lenses where id = l3) = 'Prueba K Nueva'
     and (select mount from public.lenses where id = l1) = 'Prueba M42', 'and undone, only what moved';

  -- The same lens on both mounts: refused whole.
  insert into public.lens_models (manufacturer_id, name, mount_id, status) values (mk2, '44-2 58mm f/2', k, 'approved');
  perform pg_temp.como(adm);
  perform pg_temp.espera_error(format('select public.admin_lens_mount_merge(%s, %s)', k, m42), 'P1113');
  assert (select status from public.lens_mounts where id = k) = 'approved', 'nothing half done';

  -- ── Makers of the catalog, by kind ──
  assert exists (select 1 from public.catalog_manufacturers('lens') where id = mk2), 'a maker of lenses';
  assert not exists (select 1 from public.catalog_manufacturers('camera') where id = mk2), 'is not one of cameras';
  perform pg_temp.espera_error('select * from public.catalog_manufacturers(''otra'')', 'P1103');
  perform pg_temp.yo();

  -- ── The bulk match, as a migration runs it ──
  perform set_config('app.lens_keep_text', 'on', true);
  insert into public.lenses (owner_user_id, maker, model, mount) values (b, 'prueba optica dos', 'serie a 28-80mm f3.5-4.5', 'Prueba K Nueva')
  returning id into l2;
  perform set_config('app.lens_keep_text', '', true);
  assert (select lens_model_id is null from public.lenses where id = l2), 'kept as text';
  perform app_private.match_lenses_by_key();
  assert (select lens_model_id = zoom from public.lenses where id = l2), 'then matched';

  -- ── Deleting ──
  delete from public.lenses where id = l4;
  assert not exists (select 1 from app_private.lens_matches where lens_id = l4), 'the record goes with its lens';
  -- As closing an account does it.
  perform set_config('app.borrando_cuenta', 'si', true);
  delete from auth.users where id = b;
  assert not exists (select 1 from app_private.lens_matches where owner_user_id = b), 'and with its account';
  delete from auth.users where id = a;
  perform set_config('app.borrando_cuenta', '', true);
  assert (select created_by is null and status = 'approved' from public.lens_models where id = a_own), 'an approved proposal stays, with no name';
end $$;

-- A lens used on other mounts with an adapter (20261225000000). Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; adm uuid;
  m42 bigint; k bigint; ef bigint; old bigint;
  helios bigint; other bigint; plain bigint; edited bigint;
  roll bigint; change bigint; n integer;
begin
  a := pg_temp.inv_user('adaa');
  b := pg_temp.inv_user('adab');
  adm := pg_temp.inv_user('adaadm');
  update public.user_roles set role = 'admin' where user_id = adm;

  insert into public.lens_mounts (name) values ('Prueba M42') returning id into m42;
  insert into public.lens_mounts (name) values ('Prueba K') returning id into k;
  insert into public.lens_mounts (name) values ('Prueba EF') returning id into ef;
  insert into public.lens_mounts (name) values ('Prueba Vieja') returning id into old;

  -- ── A lens says nothing until its owner does ──
  perform pg_temp.como(a);
  insert into public.lenses (owner_user_id, maker, model, mount)
  values (a, 'Prueba', 'Sola', 'Prueba M42') returning id into plain;
  assert (select adapted_mounts = '{}' from public.lenses where id = plain), 'empty by default';

  -- ── Kept as the catalogue writes it: no copies, not its own, not a fixed lens ──
  insert into public.lenses (owner_user_id, maker, model, mount, adapted_mounts)
  values (a, 'Prueba', 'Helios', 'Prueba M42',
          array['prueba k', 'Prueba K', 'Prueba M42', 'Lente integrado', ' Prueba EF '])
  returning id into helios;
  assert (select adapted_mounts = array['Prueba K', 'Prueba EF'] from public.lenses where id = helios),
    'canonical names, once each';
  perform pg_temp.espera_error(format(
    'update public.lenses set adapted_mounts = %L where id = %s', '{"No Existe"}', helios), 'P1103');
  perform pg_temp.espera_error(format(
    'update public.lenses set adapted_mounts = %L where id = %s', '{NULL}', helios), 'P1103');
  perform pg_temp.espera_error(format(
    'update public.lenses set adapted_mounts = null where id = %s', helios), '23502');

  -- An app that does not know the column leaves it alone.
  update public.lenses set model = 'Helios 2' where id = helios;
  assert (select adapted_mounts = array['Prueba K', 'Prueba EF'] from public.lenses where id = helios),
    'another edit keeps it';
  -- The mount it now has is no adaptation.
  update public.lenses set mount = 'Prueba K' where id = helios;
  assert (select adapted_mounts = array['Prueba EF'] from public.lenses where id = helios),
    'its new mount leaves the list';
  update public.lenses set mount = 'Prueba M42', adapted_mounts = array['Prueba K', 'Prueba EF'] where id = helios;

  -- A roll keeps its lens whatever the list says.
  insert into public.rolls (owner_user_id, code, lens_id) values (a, 'ADA-1', helios) returning id into roll;
  update public.lenses set adapted_mounts = '{}' where id = helios;
  assert (select lens_id = helios from public.rolls where id = roll), 'the roll keeps it';
  update public.lenses set adapted_mounts = array['Prueba K', 'Prueba EF'] where id = helios;

  insert into public.lenses (owner_user_id, maker, model, mount, adapted_mounts)
  values (a, 'Prueba', 'Ambas', 'Prueba M42', array['Prueba Vieja', 'Prueba K']) returning id into other;
  insert into public.lenses (owner_user_id, maker, model, mount, adapted_mounts)
  values (a, 'Prueba', 'Editada', 'Prueba K', array['Prueba Vieja']) returning id into edited;
  perform pg_temp.yo();

  -- ── Only its owner ──
  perform pg_temp.como(b);
  assert not exists (select 1 from public.lenses where id in (plain, helios, other, edited)), 'B sees none';
  update public.lenses set adapted_mounts = array['Prueba EF'] where id = plain;
  get diagnostics n = row_count;
  assert n = 0, 'nor changes one';
  perform pg_temp.yo();
  perform pg_temp.como(null);
  begin
    assert not exists (select 1 from public.lenses), 'without a session there is nothing';
  exception when insufficient_privilege then null;
  end;
  perform pg_temp.yo();

  -- ── Renaming a mount carries the lists ──
  perform pg_temp.como(adm);
  perform public.admin_lens_mount_update(ef, 'Prueba EF Nueva');
  perform pg_temp.yo();
  assert (select adapted_mounts = array['Prueba K', 'Prueba EF Nueva'] from public.lenses where id = helios),
    'the list has the new name';

  -- ── Merging does too, and undoing puts back only what nobody touched ──
  perform pg_temp.como(adm);
  change := public.admin_lens_mount_merge(old, k);
  perform pg_temp.yo();
  assert (select adapted_mounts = array['Prueba K'] from public.lenses where id = other), 'one, not two';
  assert (select adapted_mounts = '{}' from public.lenses where id = edited), 'its own mount is not an adaptation';
  assert (select adapted_mounts = array['Prueba K', 'Prueba EF Nueva'] from public.lenses where id = helios),
    'a lens without the merged one is as it was';
  -- A name kept from before the merge (a cached catalogue) means its target.
  perform pg_temp.como(a);
  update public.lenses set adapted_mounts = array['Prueba Vieja'] where id = plain;
  assert (select adapted_mounts = array['Prueba K'] from public.lenses where id = plain), 'the merged name follows';
  update public.lenses set adapted_mounts = array['Prueba EF Nueva'] where id = edited;
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  perform public.admin_lens_mount_undo_merge(change);
  perform pg_temp.yo();
  assert (select adapted_mounts = array['Prueba Vieja', 'Prueba K'] from public.lenses where id = other), 'back as it was';
  assert (select adapted_mounts = array['Prueba EF Nueva'] from public.lenses where id = edited),
    'what its owner chose after stays';
  assert (select adapted_mounts = array['Prueba K'] from public.lenses where id = plain), 'and what came after too';
end $$;

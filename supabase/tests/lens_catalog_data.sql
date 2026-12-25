-- The lenses of the first batches, as they must be after the migration.
do $$
declare n integer;
begin
  select count(*) into n from public.lens_models where source <> 'usuario';
  assert n >= 596, format('only %s lenses', n);
  assert (select count(*) from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
           where t.name = 'Pentax K' and m.source <> 'usuario') >= 176, 'Pentax K';
  assert (select count(*) from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
           where t.name = 'Mamiya 645' and m.source <> 'usuario') >= 37, 'Mamiya 645';
  assert not exists (select 1 from public.lens_models where source <> 'usuario' and source_ref is null), 'no source';
  assert not exists (select 1 from public.lens_models
                      where source <> 'usuario' and focal_min is null and name not like '%7.5mm%'), 'no focal length';
  assert not exists (select 1 from public.lens_models
                      where source <> 'usuario' and focal_min is not null
                        and strpos(name, focal_min::text) = 0), 'the name says another focal length';
  assert not exists (select 1 from public.lens_models group by manufacturer_id, mount_id, app_private.lens_model_key(name)
                      having count(*) > 1), 'the same lens twice';
  -- A linked lens has the mount of its model.
  assert not exists (select 1 from public.lenses l join public.lens_models m on m.id = l.lens_model_id
                       join public.lens_mounts t on t.id = m.mount_id where l.mount is distinct from t.name), 'mount';
end $$;

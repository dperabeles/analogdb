-- The lenses of the catalogue batches, as they must be after the migration.
do $$
declare n integer;
begin
  select count(*) into n from public.lens_models where source <> 'usuario';
  assert n >= 1655, format('only %s lenses', n);
  assert (select count(*) from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
           where t.name = 'Pentax K' and m.source <> 'usuario') >= 176, 'Pentax K';
  assert (select count(*) from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
           where t.name = 'Mamiya 645' and m.source <> 'usuario') >= 37, 'Mamiya 645';
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
   where f.name = 'Nikon' and m.source <> 'usuario';
  assert n >= 327, format('only %s Nikon', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
   where f.name = 'Leica' and m.source <> 'usuario';
  assert n >= 153, format('only %s Leica', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
   where f.name = 'Hasselblad' and m.source <> 'usuario';
  assert n >= 76, format('only %s Hasselblad', n);
  assert (select count(*) from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
           where f.name = 'Industar') >= 4, 'Industar';
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
   where f.name = 'Olympus' and m.source <> 'usuario';
  assert n >= 78, format('only %s Olympus', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
   where f.name in ('Minolta', 'Konica Minolta') and m.source <> 'usuario';
  assert n >= 264, format('only %s Minolta', n);
  assert (select count(*) from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
           join public.lens_mounts t on t.id = m.mount_id where f.name = 'Pentax' and t.name = 'M42') >= 64, 'Takumar';
  assert (select count(*) from public.lens_models where source = 'kmz') >= 97, 'KMZ';
  -- A maker with lenses only is never offered for a camera.
  assert not exists (select 1 from public.catalog_manufacturers('camera') where name in ('Jupiter', 'Mir', 'Tair', 'Zenitar')), 'camera makers';
  assert (select count(*) from public.catalog_manufacturers('lens') where name in ('Jupiter', 'Mir', 'Tair', 'Zenitar')) = 4, 'lens makers';
  assert not exists (select 1 from public.lens_models where source <> 'usuario' and source_ref is null), 'no source';
  assert not exists (select 1 from public.lens_models
                      where source <> 'usuario' and focal_min is null and name !~ '[0-9]\.[0-9]+mm'), 'no focal length';
  assert not exists (select 1 from public.lens_models
                      where source <> 'usuario' and focal_min is not null
                        and strpos(name, focal_min::text) = 0), 'the name says another focal length';
  assert not exists (select 1 from public.lens_models group by manufacturer_id, mount_id, app_private.lens_model_key(name)
                      having count(*) > 1), 'the same lens twice';
  -- A linked lens has the mount of its model.
  assert not exists (select 1 from public.lenses l join public.lens_models m on m.id = l.lens_model_id
                       join public.lens_mounts t on t.id = m.mount_id where l.mount is distinct from t.name), 'mount';
end $$;

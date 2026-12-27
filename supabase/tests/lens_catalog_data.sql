-- The lenses of the catalogue batches, as they must be after the migration.
do $$
declare n integer;
begin
  select count(*) into n from public.lens_models where source <> 'usuario';
  assert n >= 2765, format('only %s lenses', n);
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
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where f.name = 'Contax' and m.source <> 'usuario';
  assert n >= 69, format('only %s Contax', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where f.name = 'Yashica' and m.source <> 'usuario' and t.name = 'Contax/Yashica';
  assert n >= 61, format('only %s Yashica', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where f.name = 'Pentax' and m.source <> 'usuario' and t.name = 'Pentax 645';
  assert n >= 27, format('only %s Pentax 645', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where f.name = 'Pentax' and m.source <> 'usuario' and t.name = 'Pentax 67';
  assert n >= 44, format('only %s Pentax 67', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where f.name = 'Mamiya' and m.source <> 'usuario' and t.name in ('Mamiya RB67', 'Mamiya RZ67', 'Mamiya 6', 'Mamiya 7');
  assert n >= 66, format('only %s Mamiya medium format', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where f.name = 'Bronica' and m.source <> 'usuario';
  assert n >= 81, format('only %s Bronica', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where m.source <> 'usuario' and f.name = 'Fujica' and t.name in ('M42', 'Fujica X');
  assert n >= 61, format('only %s Fujica', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where m.source <> 'usuario' and f.name = 'Carl Zeiss Jena' and t.name in ('M42', 'Praktica B', 'Pentacon Six');
  assert n >= 41, format('only %s Carl Zeiss Jena', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where m.source <> 'usuario' and f.name = 'Meyer-Optik' and t.name in ('M42', 'Pentacon Six');
  assert n >= 28, format('only %s Meyer-Optik', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where m.source <> 'usuario' and f.name = 'Pentacon' and t.name in ('M42', 'Praktica B', 'Pentacon Six');
  assert n >= 17, format('only %s Pentacon', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where m.source <> 'usuario' and f.name = 'Konica' and t.name in ('Konica AR', 'Konica F');
  assert n >= 72, format('only %s Konica', n);
  select count(*) into n from public.lens_models m join public.manufacturers f on f.id = m.manufacturer_id
    join public.lens_mounts t on t.id = m.mount_id where m.source <> 'usuario' and f.name = 'Rollei' and t.name in ('Rollei QBM', 'Rolleiflex SL66', 'Rollei 6000');
  assert n >= 113, format('only %s Rollei', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Exakta' and m.source <> 'usuario';
  assert n >= 166, format('only %s in Exakta', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Topcon' and m.source <> 'usuario';
  assert n >= 21, format('only %s in Topcon', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Alpa' and m.source <> 'usuario';
  assert n >= 16, format('only %s in Alpa', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Kowa Six' and m.source <> 'usuario';
  assert n >= 10, format('only %s in Kowa Six', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Miranda M44' and m.source <> 'usuario';
  assert n >= 10, format('only %s in Miranda M44', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Petri' and m.source <> 'usuario';
  assert n >= 13, format('only %s in Petri', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Retina DKL' and m.source <> 'usuario';
  assert n >= 18, format('only %s in Retina DKL', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Contax RF' and m.source <> 'usuario';
  assert n >= 14, format('only %s in Contax RF', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Mamiya ZE' and m.source <> 'usuario';
  assert n >= 21, format('only %s in Mamiya ZE', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Mamiya C (TLR)' and m.source <> 'usuario';
  assert n >= 7, format('only %s in Mamiya C (TLR)', n);
  select count(*) into n from public.lens_models m join public.lens_mounts t on t.id = m.mount_id
   where t.name = 'Pentax Auto 110' and m.source <> 'usuario';
  assert n >= 6, format('only %s in Pentax Auto 110', n);
  -- A source that does not allow being read must not come back.
  assert not exists (select 1 from public.lens_models where source_ref like '%camera-wiki.org%'), 'source not allowed';
  -- A maker with lenses only is never offered for a camera.
  assert not exists (select 1 from public.catalog_manufacturers('camera') where name in ('Jupiter', 'Mir', 'Tair', 'Zenitar', 'Carl Zeiss Jena', 'Meyer-Optik', 'Zeiss', 'Schneider-Kreuznach', 'Isco', 'Steinheil', 'Schacht', 'Enna', 'Angénieux', 'Kilfitt', 'Rodenstock', 'Volna', 'Vega', 'Kaleinar', 'Telear', 'Arsat')), 'camera makers';
  assert (select count(*) from public.catalog_manufacturers('lens') where name in ('Jupiter', 'Mir', 'Tair', 'Zenitar', 'Carl Zeiss Jena', 'Meyer-Optik', 'Zeiss', 'Schneider-Kreuznach', 'Isco', 'Steinheil', 'Schacht', 'Enna', 'Angénieux', 'Kilfitt', 'Rodenstock', 'Volna', 'Vega', 'Kaleinar', 'Telear', 'Arsat')) = 20, 'lens makers';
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

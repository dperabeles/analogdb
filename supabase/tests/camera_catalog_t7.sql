-- Camera catalogue, batch 7 (20261226080000). Run after the migration, inside BEGIN / ROLLBACK.
do $$
declare r record; n integer;
begin
  assert (select count(*) from public.camera_models where source <> 'usuario') >= 2308, 'cameras';
  for r in select * from (values ('Rollei', 43), ('Hasselblad', 8), ('Bronica', 3), ('Mamiya', 36), ('Minolta', 108), ('Yashica', 71), ('Ricoh', 94), ('Kowa', 11), ('Fujica', 22), ('Fujifilm', 21), ('Exakta', 21), ('Praktica', 32), ('Plaubel', 3), ('Norita', 1), ('Koni-Omega', 3), ('Seagull', 9), ('Ciro-flex', 1), ('Meopta', 3), ('Voigtländer', 53), ('Zeiss Ikon', 58), ('Agfa', 40), ('Certo', 1), ('Balda', 1), ('Kodak', 53), ('Exa', 8), ('Topcon', 20), ('Miranda', 25), ('Petri', 34), ('Alpa', 16), ('Edixa', 7), ('Contax', 4), ('Pentacon', 3), ('Chinon', 41), ('Cosina', 36), ('Vivitar', 18), ('Revue', 27), ('Sigma', 6), ('Argus', 12), ('Konica', 54), ('Leica', 13), ('Olympus', 59), ('Pentax', 33), ('Minox', 17), ('Robot', 5), ('Werra', 2), ('Foca', 3), ('Horizon', 3), ('Noblex', 1), ('KMZ', 6), ('LOMO', 3), ('Zenit', 1)) v(maker, n) loop
    select count(*) into n from public.camera_models c join public.manufacturers f on f.id = c.manufacturer_id
     where app_private.manufacturer_key(f.name) = app_private.manufacturer_key(r.maker) and f.status = 'approved' and c.status = 'approved';
    assert n >= r.n, format('%s: %s cameras of %s', r.maker, n, r.n);
  end loop;
  assert not exists (select 1 from public.camera_models where source_ref like 'https://butkus.org/%' and year_from is not null), 'the manuals give no year';
  assert not exists (select 1 from public.camera_models c join public.lens_mounts t on t.id = c.mount_id
                      where t.name = 'Lente integrado' and c.interchangeable), 'a fixed lens is not interchangeable';
  assert not exists (select 1 from public.camera_models c where c.status = 'approved' and c.source_ref like 'https://butkus.org/%'
                      and not c.interchangeable and c.mount_id is null), 'a fixed lens says so';
  assert (select t.name from public.camera_models c join public.manufacturers f on f.id = c.manufacturer_id
           join public.lens_mounts t on t.id = c.mount_id where f.name = 'Rollei' and c.name = 'Rolleiflex SLX') = 'Rollei 6000', 'Rolleiflex SLX';
  assert not exists (select 1 from public.camera_models where status = 'approved'
                      group by manufacturer_id, app_private.camera_model_key(name) having count(*) > 1), 'the same camera twice';
end $$;

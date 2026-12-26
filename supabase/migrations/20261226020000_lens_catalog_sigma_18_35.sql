-- Sigma 18-35mm F1.8 DC HSM (Art line), Canon EF mount. Made for APS-C; it also
-- mounts on EF film bodies. The page gives no release year, so none is stored.

insert into public.manufacturers (name, status)
select 'Sigma', 'approved'
 where not exists (select 1 from public.manufacturers m where m.status = 'approved'
                    and app_private.manufacturer_key(m.name) = app_private.manufacturer_key('Sigma'));

insert into public.lens_models (manufacturer_id, name, mount_id, focal_min, focal_max, max_aperture, status, source, source_ref)
select mf.id, '18-35mm f/1.8 DC HSM Art', mt.id, 18, 35, 1.8, 'approved', 'sigma',
       'https://www.sigma-global.com/en/lenses/a013_18_35_18/'
  from public.manufacturers mf, public.lens_mounts mt
 where mf.status = 'approved' and app_private.manufacturer_key(mf.name) = app_private.manufacturer_key('Sigma')
   and mt.status = 'approved' and mt.name = 'Canon EF';

do $$ begin
  assert (select count(*) from public.lens_models where source <> 'usuario') = 1158, 'the lens is missing';
end $$;

-- Lenses typed exactly like it take the model.
select app_private.match_lenses_by_key();

-- 43 lenses cited a site whose robots.txt does not allow the reader that was used.
-- 31 are confirmed, name by name, by pages that do allow it: they keep their data
-- and change their source. The other 12 leave until another source confirms them.

do $$
declare n integer;
begin
  update public.lens_models m
     set source_ref = 'https://iso3200.org/blog/references/contax-yashica-mount-lenses/'
    from public.manufacturers f
   where f.id = m.manufacturer_id and f.name = 'Yashica' and m.source_ref like '%camera-wiki.org%';
  get diagnostics n = row_count;
  assert n = 27, format('%s Yashica', n);

  update public.lens_models m
     set source_ref = 'https://rb67.helluin.org/lenses/'
    from public.lens_mounts t
   where t.id = m.mount_id and t.name = 'Mamiya RB67' and m.source_ref like '%camera-wiki.org%'
     and m.name in ('Sekor 50mm f/4.5', 'Sekor C 100-200mm f/5.2', 'Sekor K/L 150mm f/3.5', 'Sekor L 75mm f/4.5 Shift');
  get diagnostics n = row_count;
  assert n = 4, format('%s RB67', n);

  -- Deleting a model would unlink the lenses that use it: nobody's may be touched.
  assert not exists (select 1 from public.lenses l join public.lens_models m on m.id = l.lens_model_id
                      where m.source_ref like '%camera-wiki.org%'), 'a saved lens uses one';

  delete from public.lens_models m
   using public.lens_mounts t, (values
     ('Mamiya RZ67', 'Sekor Z 50mm f/4.5'),
     ('Mamiya RZ67', 'Sekor Z 65mm f/4'),
     ('Mamiya RZ67', 'Sekor Z 127mm f/3.5'),
     ('Mamiya RZ67', 'Sekor Z 50mm f/4.5 ULD L'),
     ('Mamiya RZ67', 'Sekor M 180mm f/4 Soft Focus'),
     ('Mamiya 7', 'Sekor N 210mm f/8 L'),
     ('Bronica RF', 'Zenzanon-RF 135mm f/4.5'),
     ('Bronica S (EC)', 'Nikkor 85mm f/1.8'),
     ('Bronica S (EC)', 'Nikkor 180mm f/2.5'),
     ('Bronica S (EC)', 'Nikkor 250mm f/4'),
     ('Bronica S (EC)', 'Nikkor 350mm f/4.5'),
     ('Bronica S (EC)', 'Zenzanon MC 80mm f/2.8')
   ) v(mount, name)
   where t.id = m.mount_id and t.name = v.mount and m.name = v.name and m.source_ref like '%camera-wiki.org%';
  get diagnostics n = row_count;
  assert n = 12, format('%s removed', n);

  assert not exists (select 1 from public.lens_models where source_ref like '%camera-wiki.org%'), 'one is left';
  assert (select count(*) from public.lens_models where source <> 'usuario') = 2334, 'total';
end $$;

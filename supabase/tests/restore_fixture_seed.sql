-- Exact synthetic fixture only. Caller checks baseline_contract and commits
-- all rows atomically. No Auth API, password, SMTP, config secret or real owner.
do $restore_seed$
declare
  account constant uuid := 'f1510000-0000-4000-8000-000000000001';
  camera bigint; lens bigint; stock bigint; film bigint;
begin
  assert not exists(select 1 from auth.sessions), 'Fixture source has sessions';
  assert not exists(select 1 from public.cameras), 'Fixture source has cameras';
  assert not exists(select 1 from public.lenses), 'Fixture source has lenses';
  assert not exists(select 1 from public.film_stocks), 'Fixture source has stocks';
  assert not exists(select 1 from public.profile_preferences), 'Fixture source has preferences';
  assert not exists(select 1 from public.annual_film_goals), 'Fixture source has goals';
  assert not exists(select 1 from net.http_request_queue), 'Fixture source has queued HTTP';
  insert into auth.users(id,email,raw_user_meta_data,aud,role)
    values(account,'qa-restore@fixture.invalid',
      '{"display_name":"QA Restore","username":"qa_restore_fixture"}', 'authenticated','authenticated');
  insert into auth.sessions(id,user_id)
    values('f1520000-0000-4000-8000-000000000001',account);
  insert into public.cameras(owner_user_id,maker,model,show_in_quick_mode)
    values(account,'QA Restore','Camera',false) returning id into camera;
  insert into public.lenses(owner_user_id,maker,model,mount,show_in_quick_mode)
    values(account,'QA Restore','Lens 35','QA',false) returning id into lens;
  -- The account's own private stock: rolls may only use a stock their owner can see.
  insert into public.film_stocks(manufacturer,name,iso,type,created_by)
    values('QA Restore','Synthetic 400',400,'B/W',account) returning id into stock;
  insert into public.rolls(owner_user_id,client_uuid,code,film_stock_id,camera_id,lens_id,
    format,exp_count,exp_taken,status,finished,fresh,expiration_date,notes)
    values(account,'f1540000-0000-4000-8000-000000000001','QA-RESTORE-1',stock,camera,lens,
      35,36,1,'Archived','2026-01-20',false,'{"year":2001,"month":7}',
      'Synthetic restore fixture') returning id into film;
  insert into public.roll_exposures(id,roll_id,frame_number,notes,lens_id,lens_source,lens_snapshot)
    values('f1530000-0000-4000-8000-000000000001',film,1,'Fixture exposure',lens,
      'frame_selected','{"version":1,"display_name":"QA Restore Lens 35"}');
  insert into public.profile_preferences(user_id,alias,bio,favorite_film_stock_id,favorite_camera_id,favorite_lens_id)
    values(account,'Alias QA','Restauración sintética',stock,camera,lens);
  insert into public.annual_film_goals(user_id,year,target_rolls) values(account,2026,12);
end $restore_seed$;

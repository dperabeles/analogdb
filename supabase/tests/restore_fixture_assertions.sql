-- Full allowlist of synthetic rows, plus real role/RLS/RPC checks. No row output.
do $restore_assert$
declare
  account constant uuid := 'f1510000-0000-4000-8000-000000000001';
  expected jsonb := '{"auth.users":1,"auth.sessions":1,"public.profiles":1,"public.user_roles":1,
    "public.cameras":1,"public.lenses":1,"public.film_stocks":1,"public.rolls":1,
    "public.roll_exposures":1,"public.profile_preferences":1,"public.annual_film_goals":1,
    "app_private.identity_policy":1,"app_private.username_claims":4,"app_private.profile_identities":1,
    "app_private.feature_flags":3,"public.manufacturers":1}';
  item record; amount bigint; qualified text; fixture_camera bigint; fixture_lens bigint; fixture_stock bigint;
  current_role_name name := current_user; restored_state jsonb;
begin
  -- Every other Auth/application table must be empty; managed migration history
  -- is environment metadata and deliberately excluded from the data dump.
  for item in select n.nspname,c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname in ('auth','public','app_private') and c.relkind in ('r','p')
      and not (n.nspname='auth' and c.relname='schema_migrations')
  loop
    qualified := item.nspname||'.'||item.relname;
    execute format('select count(*) from %I.%I',item.nspname,item.relname) into amount;
    assert amount=coalesce((expected->>qualified)::bigint,0), 'Unexpected fixture row count in '||qualified;
  end loop;
  assert (select email='qa-restore@fixture.invalid' and encrypted_password is null
    and raw_user_meta_data->>'display_name'='QA Restore'
    and raw_user_meta_data->>'username'='qa_restore_fixture' from auth.users where id=account), 'Synthetic Auth values';
  assert exists(select 1 from auth.sessions where id='f1520000-0000-4000-8000-000000000001' and user_id=account), 'Session restored';
  assert exists(select 1 from public.profiles where user_id=account and display_name='QA Restore'
    and email='qa-restore@fixture.invalid' and status='approved'), 'Profile restored';
  assert exists(select 1 from public.user_roles where user_id=account and role='user' and not is_founder), 'No synthetic founder';
  assert exists(select 1 from app_private.profile_identities where user_id=account and username='qa_restore_fixture' and revision=1), 'Identity restored';
  assert exists(select 1 from app_private.username_claims where username='qa_restore_fixture' and state='active'
    and owner_user_id=account and reserved_for_user_id is null), 'Active claim restored';
  assert (select count(*) from app_private.username_claims where username in ('dperabeles','diegoperabeles','perabeles')
    and owner_user_id is null and reserved_for_user_id is null)=3, 'Neutral names have no beneficiary';
  assert not (select require_username_for_signup from app_private.identity_policy where singleton), 'No implicit activation';
  select id into fixture_camera from public.cameras where owner_user_id=account and maker='Qa Restore' and model='Camera' and not show_in_quick_mode;
  select id into fixture_lens from public.lenses where owner_user_id=account and maker='Qa Restore' and model='Lens 35' and mount='QA' and not show_in_quick_mode;
  select id into fixture_stock from public.film_stocks where manufacturer='QA Restore' and name='Synthetic 400' and iso=400 and type='B/W';
  assert fixture_camera is not null and fixture_lens is not null and fixture_stock is not null, 'Inactive own gear and stock restored';
  assert exists(select 1 from public.rolls where owner_user_id=account and code='QA-RESTORE-1'
    and client_uuid='f1540000-0000-4000-8000-000000000001' and camera_id=fixture_camera and lens_id=fixture_lens and film_stock_id=fixture_stock
    and status='Archived' and finished='2026-01-20' and fresh is false and expiration_year=2001
    and expiration_date::jsonb='{"year":2001,"month":7}'::jsonb), 'Archive/partial expiration restored';
  assert exists(select 1 from public.roll_exposures e join public.rolls r on r.id=e.roll_id
    where e.id='f1530000-0000-4000-8000-000000000001' and r.owner_user_id=account and e.frame_number=1
    and e.notes='Fixture exposure' and e.lens_id=fixture_lens and e.lens_source='frame_selected'
    and e.lens_snapshot='{"version":1,"display_name":"QA Restore Lens 35"}'::jsonb), 'UUID exposure restored';
  assert exists(select 1 from public.profile_preferences where user_id=account and alias='Alias QA'
    and bio='Restauración sintética' and favorite_film_stock_id=fixture_stock and favorite_camera_id=fixture_camera and favorite_lens_id=fixture_lens), 'Preferences restored';
  assert exists(select 1 from public.annual_film_goals where user_id=account and year=2026 and target_rolls=12), 'Goal restored';
  assert not exists(select 1 from public.private_app_config), 'No notification secret';
  assert not exists(select 1 from net.http_request_queue), 'No queued HTTP';
  assert (select count(*) from cron.job where jobname='profile_username_cleanup' and active
    and schedule='0 * * * *' and username='postgres')=1, 'One cleanup job owned by postgres';
  assert exists(select 1 from pg_roles where rolname='analog_profile_identity_executor'
    and not rolcanlogin and not rolinherit and not rolsuper and not rolbypassrls
    and not rolcreaterole and not rolcreatedb and not rolreplication), 'Restricted executor role';
  assert not has_schema_privilege('analog_profile_identity_executor','app_private','CREATE'), 'Builder grant removed';
  assert not has_table_privilege('authenticated','app_private.username_claims','SELECT'), 'Registry private';
  assert not has_function_privilege('anon','public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text)','EXECUTE'), 'Anonymous writer denied';
  assert not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relkind in ('r','p') and not c.relrowsecurity), 'Application tables retain RLS';
  -- Some app_private tables have no RLS in production; they must stay out of
  -- reach of the API roles instead.
  assert not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    cross join (values ('anon'),('authenticated')) r(role_name)
    where n.nspname='app_private' and c.relkind in ('r','p') and not c.relrowsecurity
      and has_table_privilege(r.role_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')), 'Private tables without RLS stay unreachable';
  assert (select count(*) from pg_trigger where tgrelid='auth.users'::regclass and not tgisinternal
    and tgname in ('on_auth_user_created_create_profile','zz_auth_user_claim_username','release_username_before_auth_delete'))=3, 'Auth links restored';
  perform set_config('request.jwt.claims','{"sub":"f1510000-0000-4000-8000-000000000001","role":"authenticated","session_id":"f1520000-0000-4000-8000-000000000001"}',true);
  perform set_config('role','authenticated',true);
  restored_state := public.read_my_profile_edit_state();
  assert restored_state->'identity'->>'username'='qa_restore_fixture' and restored_state->'preferences'->>'bio'='Restauración sintética', 'Authenticated RPC uses restored session';
  assert (select count(*) from public.rolls)=1, 'Owner reads restored archive through RLS';
  assert (select count(*) from public.annual_film_goals where year=2026 and target_rolls=12)=1, 'Owner reads restored goal';
  perform set_config('role',current_role_name,true);
end $restore_assert$;

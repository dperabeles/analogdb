-- Metadata assertions only; the runner executes this after a fresh bootstrap
-- and again after rollback of the separate behavioral identity fixture.
do $$
begin
  assert to_regclass('public.labs') is not null, 'labs exists';
  assert exists(select 1 from information_schema.columns where table_schema='public'
    and table_name='labs' and column_name='instagram'), 'labs Instagram CHECK is reconstructible';
  assert (select count(*) from information_schema.columns where table_schema='public'
    and table_name='rolls' and column_name in ('expiration_year','expiration_date'))=2,
    'both installed expiration fields exist';
  assert exists(select 1 from pg_class where oid='public.rolls_flat'::regclass
    and reloptions @> array['security_invoker=true']), 'archive view respects RLS';
  assert (select count(*) from pg_trigger where tgrelid='auth.users'::regclass and not tgisinternal
    and tgname in ('on_auth_user_created_create_profile','zz_auth_user_claim_username',
      'release_username_before_auth_delete'))=3, 'Auth lifecycle links restored';
  assert not has_table_privilege('authenticated','app_private.username_claims','SELECT'), 'registry private';
  assert not has_function_privilege('anon','public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz)','EXECUTE'), 'anonymous writer denied';
  assert (select count(*) from cron.job where jobname='profile_username_cleanup'
    and active and schedule='0 * * * *')=1, 'single cleanup schedule';
  assert (select count(*) from public.profiles)=0, 'no accounts copied';
  assert (select count(*) from auth.users)=0, 'no Auth users copied';
  assert (select count(*) from public.rolls)=0, 'no films copied';
  assert (select count(*) from app_private.profile_identities)=0, 'no identities copied';
  assert not exists(select 1 from public.private_app_config), 'no notification secret copied';
  assert (select count(*) from app_private.username_claims where owner_user_id is not null
    or reserved_for_user_id is not null)=0, 'no real namespace owner copied';
  assert (select count(*) from app_private.username_claims where username in ('dperabeles','diegoperabeles','perabeles'))=3,
    'neutral protected names';
  assert not (select require_username_for_signup from app_private.identity_policy where singleton),
    'activation is not implicit in metadata recreation';
end $$;

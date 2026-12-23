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
      'release_username_before_auth_delete','zz_purge_account_trash'))=4, 'Auth lifecycle links restored';
  assert (select count(*) from pg_trigger where tgrelid='auth.users'::regclass and not tgisinternal)=4,
    'no Auth trigger beyond production''s four';
  assert not has_table_privilege('authenticated','app_private.username_claims','SELECT'), 'registry private';
  assert not has_function_privilege('anon','public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text)','EXECUTE'), 'anonymous writer denied';
  assert (select string_agg(jobname||' '||schedule||' '||command, ' | ' order by jobname) from cron.job where active)
    = 'inactivity_mail_retry 37 * * * * select app_private.inactivity_mail_flush() where app_private.inactivity_mail_due() | '
      'inactivity_monthly 0 15 1 * * select app_private.inactivity_monthly() | '
      'inactivity_purge 30 6 1 * * select app_private.inactivity_purge() | '
      'inbox_tick 7 * * * * select app_private.inbox_tick() | '
      'profile_username_cleanup 0 * * * * select app_private.cleanup_username_holds(); | '
      'trash_purge 17 9 * * * select app_private.purge_old_trash()', 'the same six schedules as production';
  assert (select count(*) from cron.job)=6, 'no other scheduled job';
  assert to_regclass('analog_local.outbound_calls') is not null, 'outbound calls are recorded locally';
  assert current_setting('supautils.hint_roles') = '', 'local engine works around the supautils hint_roles crash';
  assert (select count(*) from net.http_request_queue)=0, 'nothing queued for the network';
  assert (select count(*) from public.profiles)=0, 'no accounts copied';
  assert (select count(*) from auth.users)=0, 'no Auth users copied';
  assert (select count(*) from public.rolls)=0, 'no films copied';
  assert (select count(*) from app_private.profile_identities)=0, 'no identities copied';
  assert not exists(select 1 from public.private_app_config), 'no notification secret copied';
  assert not exists(select 1 from app_private.feature_members), 'nobody is a feature member';
  assert not exists(select 1 from app_private.push_outbox), 'no push queued';
  assert (select count(*) from app_private.username_claims where owner_user_id is not null
    or reserved_for_user_id is not null)=0, 'no real namespace owner copied';
  assert (select count(*) from app_private.username_claims where username in ('dperabeles','diegoperabeles','perabeles'))=3,
    'neutral protected names';
  assert not (select require_username_for_signup from app_private.identity_policy where singleton),
    'activation is not implicit in metadata recreation';
end $$;

-- Nothing reaches the network. Both production paths that call out are
-- exercised inside a subtransaction that is always undone: direct calls to
-- net.http_post, http_get and http_delete, and an admin action whose trigger posts to the production
-- Edge Function URL when a webhook secret exists. The queue pg_net sends
-- from must stay empty; the local record must grow.
do $$
declare
  a uuid := '00000000-0000-4000-8000-0000000000a1';
  b uuid := '00000000-0000-4000-8000-0000000000b2';
  recorded_before bigint := (select count(*) from analog_local.outbound_calls);
begin
  begin
    perform net.http_post(url := 'https://example.invalid/probe');
    -- Every other pg_net sender too: a future capture may call them.
    perform net.http_get(url := 'https://example.invalid/probe-get');
    perform net.http_delete(url := 'https://example.invalid/probe-delete');
    insert into public.private_app_config(config_key, config_value)
      values ('pending_signup_webhook_secret', 'local-probe-not-a-secret');
    insert into auth.users (id, email, raw_user_meta_data, aud, role)
      select u, 'zz-'||u||'@example.invalid',
        jsonb_build_object('username', 'zz'||right(replace(u::text,'-',''),12)),
        'authenticated', 'authenticated'
      from unnest(array[a, b]) u;
    insert into public.admin_actions(action_type, target_user_id, created_by, status)
      values ('promote_to_admin', a, b, 'pending');
    assert (select count(*) from net.http_request_queue) = 0, 'a local call reached the network queue';
    assert (select count(*) from analog_local.outbound_calls) = recorded_before + 4,
      'every outbound path was recorded locally';
    raise exception using errcode = 'P0A01', message = 'undo the outbound probe';
  exception when sqlstate 'P0A01' then
    null;
  end;
  assert (select count(*) from analog_local.outbound_calls) = recorded_before, 'probe left no trace';
  assert (select count(*) from auth.users) = 0, 'probe left no account';
end $$;

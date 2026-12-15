-- Inactive accounts, the edges: an account exempted after its warning, the
-- summary after a paused purge, mail whose date already passed, a late
-- completion, and a deletion that fails only when its deferred checks run.
-- Run inside BEGIN / ROLLBACK, also immediately after applying the migration.
-- Synthetic accounts only (@inactive-edge.invalid); every real account is put
-- on the exempt list first, so not even the rehearsal touches it.

create function pg_temp.cuenta(p_tag text, p_seen timestamptz) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data,
                          raw_app_meta_data, created_at, updated_at, email_confirmed_at, last_sign_in_at)
  values (v, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_tag || '@inactive-edge.invalid', jsonb_build_object('username', 'edge_' || p_tag),
          '{}'::jsonb, p_seen, p_seen, p_seen, p_seen);
  return v;
end $$;

-- An account in the process with its warning delivered in time.
create function pg_temp.avisada(p_uid uuid, p_delete_on date, p_warned timestamptz) returns void
language sql as $$
  insert into app_private.inactivity_accounts (user_id, delete_on, warned_at) values (p_uid, p_delete_on, p_warned);
  insert into app_private.inactivity_mail (kind, user_id, delete_on, status, sent_at, attempts)
  values ('warning', p_uid, p_delete_on, 'sent', p_warned, 1);
$$;

-- A deferred check on rolls that refuses one roll: deleting its owner passes
-- the DELETE and fails only when deferred checks run.
create function public.zz_inactive_edge_refuse() returns trigger language plpgsql as $$
begin
  if old.code = 'RBAD' then raise exception 'zz_inactive_edge_refuse'; end if;
  return null;
end $$;
create constraint trigger zz_inactive_edge_refuse after delete on public.rolls
  deferrable initially deferred for each row execute function public.zz_inactive_edge_refuse();

do $$
declare
  abr timestamptz := '2028-04-01 15:00Z';
  purga timestamptz := '2028-05-01 06:30Z';
  hoy date := (now() at time zone 'America/Mexico_City')::date;
  exento uuid; tarde uuid; normal uuid; mala uuid; buena uuid;
  p jsonb; v_id uuid; n integer;
begin
  insert into app_private.inactivity_exempt (user_id)
  select u.id from auth.users u where u.email not like '%@inactive-edge.invalid'
  on conflict do nothing;
  delete from app_private.inactivity_mail;
  delete from app_private.inactivity_accounts;

  exento := pg_temp.cuenta('exento', '2026-04-10 18:00Z');
  tarde  := pg_temp.cuenta('tarde',  '2026-03-10 18:00Z');
  normal := pg_temp.cuenta('normal', '2026-04-11 18:00Z');
  perform pg_temp.avisada(exento, '2028-04-30', '2028-02-01 15:00Z');
  perform pg_temp.avisada(normal, '2028-04-30', '2028-02-01 15:00Z');
  -- tarde was due on 31-mar, but the purge was paused: it is still here.
  perform pg_temp.avisada(tarde, '2028-03-31', '2028-01-01 15:00Z');

  -- exempt_after_warning: exempted between the warning and the reminder.
  insert into app_private.inactivity_exempt (user_id) values (exento);

  perform app_private.inactivity_monthly(abr);

  assert not exists (select 1 from app_private.inactivity_mail where user_id = exento and kind = 'last_reminder'),
    'exempt_after_warning: no last reminder';
  assert not exists (select 1 from app_private.inactivity_accounts where user_id = exento),
    'exempt_after_warning: out of the process';
  assert exists (select 1 from app_private.inactivity_mail where user_id = normal and kind = 'last_reminder'),
    'exempt_after_warning: the others still get theirs';

  -- overdue_counted: the summary counts what the next purge will delete,
  -- the account left over from the paused month included.
  select m.payload into p from app_private.inactivity_mail m where m.kind = 'admin_summary';
  assert (p ->> 'count')::int = 2, format('overdue_counted: normal and tarde, got %s', p ->> 'count');

  -- stale_mail_skipped: a reminder that failed and whose date passed is never sent.
  delete from app_private.inactivity_mail where status <> 'sent';
  insert into app_private.inactivity_mail (kind, user_id, delete_on, status, attempts)
  values ('last_reminder', tarde, hoy - 1, 'error', 1);
  assert not app_private.inactivity_mail_due(), 'stale_mail_skipped: not due';
  assert (select count(*) from app_private.inactivity_mail_claim(50)) = 0, 'stale_mail_skipped: not claimed';
  insert into app_private.inactivity_mail (kind, user_id, delete_on, status, attempts)
  values ('last_reminder', normal, hoy + 30, 'error', 1);
  assert app_private.inactivity_mail_due(), 'stale_mail_skipped: a current one is still due';

  -- late_completion_ignored: a completion for a row that is not being sent changes nothing.
  select id into v_id from app_private.inactivity_mail where user_id = normal and kind = 'warning';
  perform app_private.inactivity_mail_complete(v_id, 'error');
  assert (select status = 'sent' and attempts = 1 from app_private.inactivity_mail where id = v_id),
    'late_completion_ignored';

  -- deferred_failure_contained: one account fails only at its deferred checks;
  -- the other is still deleted and the purge does not fail.
  delete from app_private.inactivity_mail;
  delete from app_private.inactivity_accounts;
  mala  := pg_temp.cuenta('mala',  '2026-04-12 18:00Z');
  buena := pg_temp.cuenta('buena', '2026-04-13 18:00Z');
  insert into public.rolls (owner_user_id, code, client_uuid, status) values (mala, 'RBAD', gen_random_uuid(), 'Developed');
  perform pg_temp.avisada(mala,  '2028-04-30', '2028-02-01 15:00Z');
  perform pg_temp.avisada(buena, '2028-04-30', '2028-02-01 15:00Z');
  n := app_private.inactivity_purge(purga);
  assert not exists (select 1 from auth.users where id = buena), 'deferred_failure_contained: buena deleted';
  assert exists (select 1 from auth.users where id = mala), 'deferred_failure_contained: mala kept';
  assert n = 1, format('deferred_failure_contained: one deleted, got %s', n);

  raise exception 'RESULTADO: OK';
end $$;

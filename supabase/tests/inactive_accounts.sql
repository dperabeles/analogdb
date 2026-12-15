-- Inactive accounts (privacy 5): an account with no activity is deleted at
-- the end of the month in which it reaches 24 months. It gets an email about
-- 90 days before and a last reminder at the start of that month, and the
-- owner gets the count. A notice that never left restarts the ~90 days; a
-- bounce does not. Activity is opening the app, signing in or refreshing a
-- session. The founder and the exempt list are never touched.
-- Run inside BEGIN / ROLLBACK, also immediately after applying the migration.
-- Synthetic accounts only (@inactive.invalid); every real account is put on
-- the exempt list first, so not even the rehearsal touches it.

create function pg_temp.cuenta(p_tag text, p_created timestamptz, p_sign_in timestamptz,
                               p_mobile timestamptz default null, p_session timestamptz default null)
returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data,
                          raw_app_meta_data, created_at, updated_at, email_confirmed_at, last_sign_in_at)
  values (v, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_tag || '@inactive.invalid', jsonb_build_object('username', 'inact_' || p_tag),
          '{}'::jsonb, p_created, p_created, p_created, p_sign_in);
  update public.profiles set last_mobile_seen_at = p_mobile where user_id = v;
  if p_session is not null then
    insert into auth.sessions (id, user_id, created_at, updated_at, refreshed_at)
    values (gen_random_uuid(), v, p_created, p_created, p_session at time zone 'UTC');
  end if;
  return v;
end $$;

create function pg_temp.fila(p_uid uuid) returns app_private.inactivity_accounts language sql as $$
  select * from app_private.inactivity_accounts a where a.user_id = p_uid;
$$;

create function pg_temp.correos(p_uid uuid, p_kind text) returns integer language sql as $$
  select count(*)::integer from app_private.inactivity_mail m where m.user_id = p_uid and m.kind = p_kind;
$$;

create function pg_temp.salio(p_uid uuid, p_status text, p_at timestamptz) returns void language sql as $$
  update app_private.inactivity_mail m set status = p_status, sent_at = p_at
  where m.user_id = p_uid and m.kind = 'warning' and m.status = 'pending';
$$;

do $$
declare
  feb timestamptz := '2028-02-01 15:00Z';
  mar timestamptz := '2028-03-01 15:00Z';
  abr timestamptz := '2028-04-01 15:00Z';
  purga timestamptz := '2028-05-01 06:30Z';
  a uuid; act uuid; web uuid; nunca uuid; fnd uuid; ex uuid; rej uuid; pend uuid; tarde uuid;
  lento uuid; salto uuid;
  fs bigint; lab bigint; n integer; p jsonb; v_due integer; v_rej integer;
begin
  -- Real accounts stay out of everything this test does.
  insert into app_private.inactivity_exempt (user_id)
  select u.id from auth.users u where u.email not like '%@inactive.invalid'
  on conflict do nothing;

  -- delete_on_dates: the Mexico City month of last activity + 24 months.
  assert app_private.inactivity_delete_on('2026-05-01 05:30Z') = '2028-04-30', 'delete_on_dates: 23:30 on 30-apr in Mexico City is April';
  assert app_private.inactivity_delete_on('2026-08-31 12:00Z') = '2028-08-31', 'delete_on_dates: a 31st';
  assert app_private.inactivity_delete_on('2026-02-28 12:00Z') = '2028-02-29', 'delete_on_dates: leap February';
  assert app_private.inactivity_eom(feb, 2) = '2028-04-30', 'delete_on_dates: two months ahead of 1-feb';

  a     := pg_temp.cuenta('a',     '2026-04-01', '2026-04-26 18:00Z');
  act   := pg_temp.cuenta('act',   '2026-04-01', '2026-06-01 18:00Z');
  web   := pg_temp.cuenta('web',   '2026-04-01', '2026-04-01 18:00Z', null, '2026-07-01 18:00Z');
  nunca := pg_temp.cuenta('nunca', '2026-04-20 18:00Z', null);
  fnd   := pg_temp.cuenta('fnd',   '2026-01-01', '2026-01-01 18:00Z');
  ex    := pg_temp.cuenta('ex',    '2026-01-01', '2026-01-01 18:00Z');
  rej   := pg_temp.cuenta('rej',   '2026-04-01', '2026-04-10 18:00Z');
  pend  := pg_temp.cuenta('pend',  '2026-04-01', '2026-04-11 18:00Z');
  tarde := pg_temp.cuenta('tarde', '2026-04-01', '2026-04-12 18:00Z');
  lento := pg_temp.cuenta('lento', '2026-04-01', '2026-04-13 18:00Z');
  salto := pg_temp.cuenta('salto', '2026-04-01', '2026-04-14 18:00Z');
  insert into public.user_roles (user_id, role, is_founder) values (fnd, 'admin', true)
  on conflict (user_id) do update set is_founder = true;
  insert into app_private.inactivity_exempt (user_id) values (ex);

  -- a owns catalogue contributions and a roll, to see the deletion path.
  insert into public.film_stocks (manufacturer, manufacturer_id, name, created_by)
  select m.name, m.id, 'Inactive test stock', a from public.manufacturers m limit 1 returning id into fs;
  insert into public.labs (name, created_by) values ('Inactive test lab', a) returning id into lab;
  insert into public.rolls (owner_user_id, code, client_uuid, status) values (a, 'R991', gen_random_uuid(), 'Developed');

  perform app_private.inactivity_monthly(feb);

  -- warns_two_months_ahead
  assert (pg_temp.fila(a)).delete_on = '2028-04-30', 'warns_two_months_ahead: a is due 30-apr';
  assert pg_temp.correos(a, 'warning') = 1, 'warns_two_months_ahead: a has one warning';
  assert pg_temp.fila(act) is null, 'warns_two_months_ahead: active in June is not due yet';
  -- session_refresh_counts
  assert pg_temp.fila(web) is null, 'session_refresh_counts: a refreshed session is activity';
  -- never_signed_in_uses_created_at
  assert (pg_temp.fila(nunca)).delete_on = '2028-04-30', 'never_signed_in_uses_created_at';
  -- exempt_and_founder
  assert pg_temp.fila(fnd) is null and pg_temp.fila(ex) is null, 'exempt_and_founder: never warned';

  -- one_warning_only
  perform app_private.inactivity_monthly(feb);
  assert pg_temp.correos(a, 'warning') = 1, 'one_warning_only';
  -- rerun_same_day_keeps_warnings: run again two hours later (the flush had
  -- failed and someone re-ran it). The unsent warnings must survive as they are.
  perform app_private.inactivity_monthly(feb + interval '2 hours');
  assert exists (select 1 from app_private.inactivity_mail where user_id = a and kind = 'warning'
                 and delete_on = '2028-04-30' and status = 'pending'), 'rerun_same_day_keeps_warnings: still queued';
  assert (pg_temp.fila(a)).delete_on = '2028-04-30', 'rerun_same_day_keeps_warnings: same date';
  -- mail_due: there is something to send, so the hourly tick wakes the function.
  assert app_private.inactivity_mail_due(), 'mail_due: pending rows';

  -- The warnings leave, except pend's (the function was down) and rej's (refused).
  perform pg_temp.salio(a, 'sent', feb);
  perform pg_temp.salio(nunca, 'sent', feb);
  perform pg_temp.salio(tarde, 'sent', feb);
  perform pg_temp.salio(rej, 'rejected', feb);

  delete from app_private.inactivity_exempt where user_id = ex;
  perform app_private.inactivity_monthly(mar);
  assert (pg_temp.fila(ex)).delete_on = '2028-05-31', 'exempt_and_founder: leaving the list gives a full period';
  -- undelivered_warning_pushes_date
  assert (pg_temp.fila(pend)).delete_on = '2028-05-31', 'undelivered_warning_pushes_date: date moves';
  assert pg_temp.correos(pend, 'warning') = 1, 'undelivered_warning_pushes_date: the stale warning is replaced';
  assert exists (select 1 from app_private.inactivity_mail where user_id = pend and kind = 'warning'
                 and delete_on = '2028-05-31' and status = 'pending'), 'undelivered_warning_pushes_date: the new one carries the new date';
  assert (pg_temp.fila(a)).delete_on = '2028-04-30', 'a delivered warning keeps its date';

  -- late_warning_restarts: lento's warning left on 20-mar, 41 days before its date.
  perform pg_temp.salio(lento, 'sent', '2028-03-20 12:00Z');
  perform pg_temp.salio(salto, 'sent', feb);

  -- late_activity_saves (set before the reminder run, checked at the purge too)
  update public.profiles set last_mobile_seen_at = '2028-04-29 18:00Z' where user_id = tarde;

  perform app_private.inactivity_monthly(abr);
  -- last_reminder_and_summary
  assert pg_temp.correos(a, 'last_reminder') = 1, 'last_reminder_and_summary: a gets its last reminder';
  assert pg_temp.correos(pend, 'last_reminder') = 0, 'last_reminder_and_summary: pend is not due this month';
  select count(*) filter (where true), count(*) filter (where exists (
           select 1 from app_private.inactivity_mail m
           where m.user_id = x.user_id and m.kind = 'warning' and m.delete_on = x.delete_on and m.status = 'rejected'))
    into v_due, v_rej
  from app_private.inactivity_accounts x where x.delete_on = '2028-04-30';
  select m.payload into p from app_private.inactivity_mail m
   where m.kind = 'admin_summary' and m.delete_on = '2028-04-30';
  assert p is not null, 'last_reminder_and_summary: one summary for the owner';
  assert (p ->> 'count')::int = v_due and v_due >= 3, 'last_reminder_and_summary: count of accounts due';
  assert (p ->> 'undeliverable')::int = v_rej and v_rej = 1, 'last_reminder_and_summary: undeliverable count';
  assert (select count(*) from app_private.inactivity_mail where kind = 'admin_summary') = 1, 'one summary only';
  assert pg_temp.fila(tarde) is null, 'late_activity_saves: the monthly run resets the row';
  assert (pg_temp.fila(lento)).delete_on = '2028-06-30', 'late_warning_restarts: a late warning restarts the ~90 days';
  assert pg_temp.correos(lento, 'last_reminder') = 0, 'late_warning_restarts: no last reminder for the old date';
  -- missed_run_guard: as if the April run never happened, salto's warning left
  -- only on 20-mar for 30-apr. The purge alone must still refuse.
  delete from app_private.inactivity_mail where user_id = salto;
  update app_private.inactivity_accounts set delete_on = '2028-04-30', warned_at = '2028-03-20 12:00Z', reminded_at = null
   where user_id = salto;
  insert into app_private.inactivity_mail (kind, user_id, delete_on, status, sent_at)
  values ('warning', salto, '2028-04-30', 'sent', '2028-03-20 12:00Z');

  -- isolation: nothing of this is reachable from a session.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    perform 1 from app_private.inactivity_accounts limit 1;
    assert false, 'isolation: accounts table readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from app_private.inactivity_mail limit 1;
    assert false, 'isolation: mail table readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from app_private.inactivity_exempt limit 1;
    assert false, 'isolation: exempt table readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from app_private.inactivity_purge_log limit 1;
    assert false, 'isolation: purge log readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform app_private.inactivity_monthly(abr);
    assert false, 'isolation: monthly run callable';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  -- paused_deletes_nothing
  insert into public.private_app_config (config_key, config_value) values ('inactivity_purge_paused', 'true')
  on conflict (config_key) do update set config_value = 'true';
  assert app_private.inactivity_purge(purga) = 0, 'paused_deletes_nothing: returns 0';
  assert exists (select 1 from auth.users where id = a), 'paused_deletes_nothing: a still exists';
  assert (select paused from app_private.inactivity_purge_log where run_at = purga), 'paused_deletes_nothing: logged';
  delete from app_private.inactivity_purge_log where run_at = purga;
  update public.private_app_config set config_value = 'false' where config_key = 'inactivity_purge_paused';

  n := app_private.inactivity_purge(purga);
  -- purge_deletes_and_anonymizes
  assert not exists (select 1 from auth.users where id = a), 'purge_deletes_and_anonymizes: a is gone';
  assert not exists (select 1 from public.rolls where owner_user_id = a), 'purge_deletes_and_anonymizes: rolls gone';
  assert pg_temp.fila(a) is null, 'purge_deletes_and_anonymizes: state row gone';
  assert (select created_by from public.film_stocks where id = fs) is null, 'purge_deletes_and_anonymizes: film stock kept, anonymous';
  assert (select created_by from public.labs where id = lab) is null, 'purge_deletes_and_anonymizes: lab kept, anonymous';
  assert not exists (select 1 from public.deleted_rows where dueno = a), 'purge_deletes_and_anonymizes: nothing in the trash';
  -- rejected_still_deleted
  assert not exists (select 1 from auth.users where id = rej), 'rejected_still_deleted';
  assert not exists (select 1 from auth.users where id = nunca), 'never signed in, warned: deleted';
  -- undelivered_warning_pushes_date
  assert exists (select 1 from auth.users where id = pend), 'undelivered_warning_pushes_date: not deleted';
  -- late_activity_saves
  assert exists (select 1 from auth.users where id = tarde), 'late_activity_saves: not deleted';
  assert exists (select 1 from auth.users where id = lento), 'late_warning_restarts: not deleted';
  assert exists (select 1 from auth.users where id = salto), 'missed_run_guard: less than ~85 days, not deleted';
  -- exempt_and_founder
  assert exists (select 1 from auth.users where id = fnd), 'exempt_and_founder: founder kept';
  assert n = 3, 'the purge returns how many it deleted';
  assert (select deleted from app_private.inactivity_purge_log where run_at = purga) = 3, 'the count is logged';

  -- mail_due: nothing left once everything left or ran out of attempts.
  update app_private.inactivity_mail set status = 'sent', sent_at = purga where status not in ('sent', 'rejected');
  assert not app_private.inactivity_mail_due(), 'mail_due: nothing left';
  update app_private.inactivity_mail set status = 'error', attempts = 5
   where id = (select id from app_private.inactivity_mail where user_id = pend limit 1);
  assert not app_private.inactivity_mail_due(), 'mail_due: out of attempts';
  update app_private.inactivity_mail set attempts = 4 where user_id = pend and status = 'error';
  assert app_private.inactivity_mail_due(), 'mail_due: an error with attempts left';

  -- no_ids_in_log
  assert (select array_agg(column_name::text order by column_name) from information_schema.columns
          where table_schema = 'app_private' and table_name = 'inactivity_purge_log')
         = array['deleted', 'paused', 'run_at'], 'no_ids_in_log';

  raise exception 'RESULTADO: OK';
end $$;

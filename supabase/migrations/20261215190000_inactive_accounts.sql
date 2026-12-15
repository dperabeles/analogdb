-- Inactive accounts (ANA-195, privacy 5). An account with no activity is
-- deleted at the end of the month in which it reaches 24 months: it gets an
-- email about 90 days before and a last reminder at the start of that month,
-- and the owner gets the count the same day. Monthly, on its own.
--
-- Activity is the latest of opening the app, signing in and refreshing a
-- session (last_sign_in_at does not move while a session lives), or the
-- creation if there is none. The founder and app_private.inactivity_exempt
-- are never touched. A bounce does not stop the deletion; a notice that never
-- left (our failure) restarts the ~90 days. Dates are Mexico City dates.
set local lock_timeout = '5s';

create table app_private.inactivity_exempt (
  user_id uuid primary key references auth.users (id) on delete cascade
);

create table app_private.inactivity_accounts (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  delete_on   date not null,
  warned_at   timestamptz not null,
  reminded_at timestamptz
);

create table app_private.inactivity_mail (
  id         uuid primary key default gen_random_uuid(),
  kind       text not null check (kind in ('warning', 'last_reminder', 'admin_summary')),
  user_id    uuid references auth.users (id) on delete cascade,
  delete_on  date not null,
  payload    jsonb not null default '{}'::jsonb,
  status     text not null default 'pending'
             check (status in ('pending', 'sending', 'sent', 'rejected', 'error')),
  attempts   integer not null default 0,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  -- When it left (sent) or was refused (rejected).
  sent_at    timestamptz,
  constraint inactivity_mail_owner check ((kind = 'admin_summary') = (user_id is null)),
  constraint inactivity_mail_once unique nulls not distinct (kind, user_id, delete_on)
);

-- How many each purge deleted. No ids: nothing here points at a person.
create table app_private.inactivity_purge_log (
  run_at  timestamptz primary key,
  deleted integer not null,
  paused  boolean not null
);

revoke all on app_private.inactivity_exempt, app_private.inactivity_accounts,
              app_private.inactivity_mail, app_private.inactivity_purge_log
  from public, anon, authenticated;

create function app_private.inactivity_last_activity(p_uid uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select coalesce(
           greatest(u.last_sign_in_at,
                    (select p.last_mobile_seen_at from public.profiles p where p.user_id = u.id),
                    (select max(coalesce(s.refreshed_at at time zone 'UTC', s.updated_at))
                       from auth.sessions s where s.user_id = u.id)),
           u.created_at)
  from auth.users u where u.id = p_uid;
$$;

-- Last day of the Mexico City month of p_last + 24 months.
create function app_private.inactivity_delete_on(p_last timestamptz) returns date
language sql immutable set search_path = '' as $$
  select (date_trunc('month', (p_last at time zone 'America/Mexico_City') + interval '24 months')
          + interval '1 month')::date - 1;
$$;

-- Last day of the Mexico City month p_months after p_now's.
create function app_private.inactivity_eom(p_now timestamptz, p_months integer) returns date
language sql immutable set search_path = '' as $$
  select (date_trunc('month', p_now at time zone 'America/Mexico_City')
          + make_interval(months => p_months + 1))::date - 1;
$$;

create function app_private.inactivity_mail_flush() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_url text := (select c.config_value from public.private_app_config c where c.config_key = 'inactivity_mail_url');
  v_secret text := (select c.config_value from public.private_app_config c where c.config_key = 'inactivity_mail_secret');
begin
  if nullif(v_url, '') is null or nullif(v_secret, '') is null then
    return;
  end if;
  begin
    perform net.http_post(
      url := v_url,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-inactivity-secret', v_secret),
      body := '{}'::jsonb,
      -- Stay connected while the function sends (its budget is 40 s).
      timeout_milliseconds := 45000
    );
  exception when others then
    raise warning 'inactivity_mail_flush: % %', sqlstate, sqlerrm;
  end;
end;
$$;

create function app_private.inactivity_monthly(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_two date := app_private.inactivity_eom(p_now, 2);
  v_this date := app_private.inactivity_eom(p_now, 0);
  v_due integer;
  v_rejected integer;
begin
  -- 1. Activity after the warning: the clock starts again.
  with back as (
    delete from app_private.inactivity_accounts a
     where app_private.inactivity_last_activity(a.user_id) > a.warned_at
    returning a.user_id
  )
  delete from app_private.inactivity_mail m using back where m.user_id = back.user_id;

  -- 2. New accounts that will be due within two months: warn them now, with
  --    the date two months ahead (about 90 days).
  with due as (
    insert into app_private.inactivity_accounts (user_id, delete_on, warned_at)
    select u.id, v_two, p_now
      from auth.users u
     where not exists (select 1 from app_private.inactivity_accounts a where a.user_id = u.id)
       and not exists (select 1 from app_private.inactivity_exempt e where e.user_id = u.id)
       and not exists (select 1 from public.user_roles r where r.user_id = u.id and r.is_founder)
       and app_private.inactivity_delete_on(app_private.inactivity_last_activity(u.id)) <= v_two
    returning user_id
  )
  insert into app_private.inactivity_mail (kind, user_id, delete_on)
  select 'warning', due.user_id, v_two from due
  on conflict do nothing;

  -- 3. A warning that never left, or left too late (less than ~85 days
  --    before its date): drop it and start the ~90 days again. A warning
  --    already dated this month's v_two is this month's: a second run the same
  --    day leaves it alone.
  with again as (
    update app_private.inactivity_accounts a
       set delete_on = v_two, warned_at = p_now, reminded_at = null
     where a.delete_on < v_two
       and not exists (select 1 from app_private.inactivity_mail m
                        where m.user_id = a.user_id and m.kind = 'warning'
                          and m.delete_on = a.delete_on and m.status in ('sent', 'rejected')
                          and m.sent_at::date <= a.delete_on - 85)
    returning a.user_id
  ), dropped as (
    delete from app_private.inactivity_mail m using again
     where m.user_id = again.user_id and m.status not in ('sent', 'rejected')
    returning m.user_id
  )
  insert into app_private.inactivity_mail (kind, user_id, delete_on)
  select 'warning', again.user_id, v_two from again
  on conflict do nothing;

  -- 4. Due at the end of this month: a last reminder to each, and the count
  --    to the owner.
  with remind as (
    update app_private.inactivity_accounts a
       set reminded_at = p_now
     where a.delete_on = v_this and a.reminded_at is null
    returning a.user_id
  )
  insert into app_private.inactivity_mail (kind, user_id, delete_on)
  select 'last_reminder', remind.user_id, v_this from remind
  on conflict do nothing;

  select count(*),
         count(*) filter (where exists (
           select 1 from app_private.inactivity_mail m
            where m.user_id = a.user_id and m.kind = 'warning'
              and m.delete_on = a.delete_on and m.status = 'rejected'))
    into v_due, v_rejected
    from app_private.inactivity_accounts a
   where a.delete_on = v_this;

  if v_due > 0 then
    insert into app_private.inactivity_mail (kind, user_id, delete_on, payload)
    values ('admin_summary', null, v_this,
            jsonb_build_object('count', v_due, 'undeliverable', v_rejected))
    on conflict do nothing;
  end if;

  perform app_private.inactivity_mail_flush();
end;
$$;

create function app_private.inactivity_purge(p_now timestamptz default now()) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_today date := (p_now at time zone 'America/Mexico_City')::date;
  v_paused boolean := coalesce((select c.config_value = 'true' from public.private_app_config c
                                 where c.config_key = 'inactivity_purge_paused'), false);
  v_deleted integer := 0;
  r record;
begin
  if v_paused then
    insert into app_private.inactivity_purge_log (run_at, deleted, paused) values (p_now, 0, true)
    on conflict (run_at) do update set deleted = 0, paused = true;
    return 0;
  end if;

  for r in
    select a.user_id
      from app_private.inactivity_accounts a
     where a.delete_on < v_today
       and exists (select 1 from app_private.inactivity_mail m
                    where m.user_id = a.user_id and m.kind = 'warning' and m.delete_on = a.delete_on
                      and m.status in ('sent', 'rejected') and m.sent_at::date <= a.delete_on - 85)
       and app_private.inactivity_last_activity(a.user_id) <= a.warned_at
       and app_private.inactivity_delete_on(app_private.inactivity_last_activity(a.user_id)) <= a.delete_on
       and not exists (select 1 from app_private.inactivity_exempt e where e.user_id = a.user_id)
       and not exists (select 1 from public.user_roles x where x.user_id = a.user_id and x.is_founder)
  loop
    begin
      -- The same path as delete_my_account: a legitimate bulk delete that
      -- leaves no copy in the trash; film_stocks and labs keep the rows
      -- without an author (ON DELETE SET NULL).
      perform set_config('app.borrando_cuenta', 'si', true);
      delete from auth.users where id = r.user_id;
      perform set_config('app.borrando_cuenta', '', true);
      v_deleted := v_deleted + 1;
    exception when others then
      raise warning 'inactivity_purge: % %', sqlstate, sqlerrm;
    end;
  end loop;

  insert into app_private.inactivity_purge_log (run_at, deleted, paused) values (p_now, v_deleted, false)
  on conflict (run_at) do update set deleted = excluded.deleted, paused = false;
  return v_deleted;
end;
$$;

-- Something the function should try now: pending, an error with attempts
-- left, or a send that died midway.
create function app_private.inactivity_mail_due() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from app_private.inactivity_mail m
     where m.status = 'pending'
        or (m.status = 'error' and m.attempts < 5)
        or (m.status = 'sending' and m.claimed_at < now() - interval '10 minutes'));
$$;

-- inactivity-mail claims what it will send. A row stuck in «sending» for ten
-- minutes (the function died) is claimed again; errors get five attempts.
create function app_private.inactivity_mail_claim(p_limit integer default 50)
returns table (id uuid, kind text, email text, locale text, delete_on date,
               months_inactive integer, payload jsonb)
language plpgsql security definer set search_path = '' as $$
begin
  return query
  with picked as (
    select m.id from app_private.inactivity_mail m
     where m.status = 'pending'
        or (m.status = 'error' and m.attempts < 5)
        or (m.status = 'sending' and m.claimed_at < now() - interval '10 minutes')
     order by m.attempts, m.created_at
     limit p_limit
     for update skip locked
  ), claimed as (
    update app_private.inactivity_mail m
       set status = 'sending', claimed_at = now()
      from picked where m.id = picked.id
    returning m.*
  )
  select c.id, c.kind, u.email::text,
         coalesce(nullif(u.raw_user_meta_data ->> 'locale', ''), 'es'),
         c.delete_on,
         case when u.id is null then null else
           (select (extract(year from x.g) * 12 + extract(month from x.g))::integer
              from (select age(now(), app_private.inactivity_last_activity(u.id)) as g) x)
         end,
         c.payload
    from claimed c
    left join auth.users u on u.id = c.user_id;
end;
$$;

create function app_private.inactivity_mail_complete(p_id uuid, p_status text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_status not in ('sent', 'rejected', 'error') then
    raise exception 'inactivity_mail_complete: bad status %', p_status;
  end if;
  update app_private.inactivity_mail m
     set status = p_status,
         attempts = m.attempts + 1,
         sent_at = case when p_status in ('sent', 'rejected') then now() else m.sent_at end
   where m.id = p_id;
end;
$$;

revoke all on function app_private.inactivity_last_activity(uuid),
                       app_private.inactivity_delete_on(timestamptz),
                       app_private.inactivity_eom(timestamptz, integer),
                       app_private.inactivity_mail_flush(),
                       app_private.inactivity_monthly(timestamptz),
                       app_private.inactivity_purge(timestamptz),
                       app_private.inactivity_mail_due(),
                       app_private.inactivity_mail_claim(integer),
                       app_private.inactivity_mail_complete(uuid, text)
  from public, anon, authenticated;

-- 00:30 in Mexico City on day 1 (the end of the month before), then the
-- notices at 09:00. Mexico City has no daylight saving time.
select cron.schedule('inactivity_purge', '30 6 1 * *', 'select app_private.inactivity_purge()');
select cron.schedule('inactivity_monthly', '0 15 1 * *', 'select app_private.inactivity_monthly()');
-- What did not leave (Resend busy, the function cut short) is retried every
-- hour, so the last reminder goes out before the end of the month.
select cron.schedule('inactivity_mail_retry', '37 * * * *',
  'select app_private.inactivity_mail_flush() where app_private.inactivity_mail_due()');

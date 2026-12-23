-- Season and annual challenges work like the monthly one: an admin chooses
-- the challenge of each season and of each year, accounts sign up while the
-- period is open, and only an account that signed up keeps a stamp. There is
-- no default: a season or a year nobody chose has no challenge.
--
-- Until now season and annual stamps needed no sign-up, and the app computed
-- them over the whole archive, back to years before challenges existed.
-- Those stamps are deleted here: none had a sign-up, because none could.
--
-- Periods are text, as in challenge_stamps: YYYY for a year, YYYY-E1..E4 for
-- a season (March to May, June to August, September to November, and
-- December with the next January and February under December's year).

-- ── Periods ────────────────────────────────────────────────────────────────
create function app_private.challenge_period_kind(p_period text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_period ~ '^[0-9]{4}-E[1-4]$' then 'season'
    when p_period ~ '^[0-9]{4}$' then 'annual'
  end
$$;

comment on function app_private.challenge_period_kind(text) is
  'The challenge kind a period belongs to: season (YYYY-E1..E4) or annual (YYYY); null for any other shape.';

create function app_private.season_period(p_day date)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when pg_catalog.date_part('month', p_day) between 3 and 5
      then pg_catalog.to_char(p_day, 'YYYY') || '-E1'
    when pg_catalog.date_part('month', p_day) between 6 and 8
      then pg_catalog.to_char(p_day, 'YYYY') || '-E2'
    when pg_catalog.date_part('month', p_day) between 9 and 11
      then pg_catalog.to_char(p_day, 'YYYY') || '-E3'
    when pg_catalog.date_part('month', p_day) = 12
      then pg_catalog.to_char(p_day, 'YYYY') || '-E4'
    else pg_catalog.lpad((pg_catalog.date_part('year', p_day)::integer - 1)::text, 4, '0') || '-E4'
  end
$$;

comment on function app_private.season_period(date) is
  'The season (YYYY-E1..E4) a day belongs to; January and February belong to the previous December''s season.';

create function app_private.challenge_period_start(p_period text)
returns date
language sql
immutable
set search_path = ''
as $$
  select case app_private.challenge_period_kind(p_period)
    when 'annual' then pg_catalog.make_date(p_period::integer, 1, 1)
    when 'season' then pg_catalog.make_date(pg_catalog.left(p_period, 4)::integer,
                                            pg_catalog.right(p_period, 1)::integer * 3, 1)
  end
$$;

create function app_private.challenge_period_end(p_period text)
returns date
language sql
immutable
set search_path = ''
as $$
  select case app_private.challenge_period_kind(p_period)
    when 'annual' then pg_catalog.make_date(p_period::integer + 1, 1, 1)
    when 'season' then (app_private.challenge_period_start(p_period) + interval '3 months')::date
  end
$$;

comment on function app_private.challenge_period_end(text) is
  'The first day after a season or a year.';

-- A period is open to sign up while it is the current season or year
-- somewhere on Earth: UTC-12 to UTC+14.
create function app_private.challenge_period_open(p_period text, p_now timestamptz default now())
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(p_period in (
    app_private.season_period(((p_now - interval '14 hours') at time zone 'UTC')::date),
    app_private.season_period(((p_now + interval '14 hours') at time zone 'UTC')::date),
    pg_catalog.to_char((p_now - interval '14 hours') at time zone 'UTC', 'YYYY'),
    pg_catalog.to_char((p_now + interval '14 hours') at time zone 'UTC', 'YYYY')), false)
$$;

comment on function app_private.challenge_period_open(text, timestamptz) is
  'Whether a season or a year is the current one in some time zone (UTC-12 to UTC+14) at p_now.';

-- ── The choice ─────────────────────────────────────────────────────────────
create table public.challenge_periods (
  period text primary key
    constraint challenge_periods_period_check
    check (app_private.challenge_period_kind(period) is not null),
  challenge_id text not null,
  chosen_by uuid references public.profiles(user_id) on delete set null,
  chosen_at timestamptz not null default now(),
  constraint challenge_periods_challenge_check
    check (app_private.challenge_kind(challenge_id) = app_private.challenge_period_kind(period))
);

comment on table public.challenge_periods is
  'The season or annual challenge an admin chose for a season (YYYY-E1..E4) or a year (YYYY). A period without a row has no challenge.';

alter table public.challenge_periods enable row level security;

create policy challenge_periods_select on public.challenge_periods
  for select to authenticated
  using (true);

revoke all on table public.challenge_periods from anon, authenticated;
grant select (period, challenge_id) on table public.challenge_periods to authenticated;
grant all on table public.challenge_periods to service_role; -- secret-scan: allow (Postgres role name in a grant, no value)

create function public.period_challenge(p_period text)
returns text
language sql
stable
set search_path = ''
as $$
  select c.challenge_id from public.challenge_periods c where c.period = p_period
$$;

comment on function public.period_challenge(text) is
  'The challenge chosen for a season or a year, or null.';

-- ── Sign-ups ───────────────────────────────────────────────────────────────
create table public.challenge_period_enrollments (
  user_id uuid not null references public.profiles(user_id) on delete cascade,
  period text not null
    constraint challenge_period_enrollments_period_check
    check (app_private.challenge_period_kind(period) is not null),
  challenge_id text not null,
  enrolled_at timestamptz not null default now(),
  primary key (user_id, period),
  constraint challenge_period_enrollments_challenge_check
    check (app_private.challenge_kind(challenge_id) = app_private.challenge_period_kind(period))
);

comment on table public.challenge_period_enrollments is
  'Private sign-ups to a season or annual challenge: one per account and period, only while the period is open.';

alter table public.challenge_period_enrollments enable row level security;

create policy challenge_period_enrollments_select_own on public.challenge_period_enrollments
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy challenge_period_enrollments_insert_own on public.challenge_period_enrollments
  for insert to authenticated
  with check (user_id = (select auth.uid())
              and (select 'achievements' = any (public.my_features()))
              and app_private.challenge_period_open(period)
              and challenge_id = public.period_challenge(period));

revoke all on table public.challenge_period_enrollments from anon, authenticated;
grant select on table public.challenge_period_enrollments to authenticated;
grant insert (user_id, period, challenge_id) on table public.challenge_period_enrollments to authenticated;
grant all on table public.challenge_period_enrollments to service_role; -- secret-scan: allow (Postgres role name in a grant, no value)

-- ── Stamps ─────────────────────────────────────────────────────────────────
-- Every stamp needs the sign-up of its period to its challenge.
create or replace function app_private.challenge_stamp_allowed(p_user uuid, p_challenge text, p_period text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select case app_private.challenge_kind(p_challenge)
    when 'annual' then exists (
      select 1 from public.challenge_period_enrollments e
       where e.user_id = p_user and e.challenge_id = p_challenge
         and e.period = p_period and p_period ~ '^[0-9]{4}$')
    when 'season' then exists (
      select 1 from public.challenge_period_enrollments e
       where e.user_id = p_user and e.challenge_id = p_challenge
         and e.period = p_period and p_period ~ '^[0-9]{4}-E[1-4]$')
    when 'monthly' then exists (
      select 1 from public.challenge_enrollments e
       where e.user_id = p_user and e.challenge_id = p_challenge
         and p_period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
         and e.month = (p_period || '-01')::date)
    when 'dated' then exists (
      select 1 from public.challenge_enrollments e
       where e.user_id = p_user and e.challenge_id = p_challenge
         and p_period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
         and e.month = (p_period || '-01')::date)
    else false
  end
$$;

comment on function app_private.challenge_stamp_allowed(uuid, text, text) is
  'Whether an account may keep a stamp: every stamp needs that period''s sign-up to that challenge.';

-- The season and annual stamps given without a sign-up.
delete from public.challenge_stamps s
 where app_private.challenge_kind(s.challenge_id) in ('season', 'annual')
   and not exists (select 1 from public.challenge_period_enrollments e
                    where e.user_id = s.user_id and e.challenge_id = s.challenge_id
                      and e.period = s.period);

-- ── Admin ──────────────────────────────────────────────────────────────────
-- Choose the challenge of a season or a year that has not ended. It can
-- change until somebody signs up.
create function public.admin_set_period_challenge(p_period text, p_challenge_id text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := app_private.require_admin();
  v_kind text := app_private.challenge_period_kind(p_period);
begin
  if v_kind is null then
    raise exception 'not_period' using errcode = 'P1213';
  end if;
  if app_private.challenge_kind(p_challenge_id) is distinct from v_kind then
    raise exception 'wrong_kind' using errcode = 'P1214';
  end if;
  if app_private.challenge_period_end(p_period)
     <= ((now() - interval '14 hours') at time zone 'UTC')::date then
    raise exception 'period_closed' using errcode = 'P1215';
  end if;
  if exists (select 1 from public.challenge_period_enrollments e where e.period = p_period) then
    raise exception 'period_started' using errcode = 'P1216';
  end if;
  insert into public.challenge_periods (period, challenge_id, chosen_by)
  values (p_period, p_challenge_id, v_admin)
  on conflict (period) do update
    set challenge_id = excluded.challenge_id, chosen_by = excluded.chosen_by, chosen_at = now();
end;
$$;

comment on function public.admin_set_period_challenge(text, text) is
  'Admin: set the challenge of a season or a year that has not ended, while nobody signed up to it.';

-- The periods asked for (12 at most), in that order, with their challenge
-- (null when none was chosen) and how many signed up. Counts only: never who.
create function public.admin_challenge_periods(p_periods text[])
returns table (period text, challenge_id text, enrolled integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app_private.require_admin();
  if coalesce(pg_catalog.cardinality(p_periods), 0) > 12 then
    raise exception 'too_many_periods' using errcode = 'P1217';
  end if;
  return query
    select p.x,
           (select c.challenge_id from public.challenge_periods c where c.period = p.x),
           (select pg_catalog.count(*)::integer from public.challenge_period_enrollments e where e.period = p.x)
      from pg_catalog.unnest(p_periods) with ordinality as p(x, i)
     where app_private.challenge_period_kind(p.x) is not null
     order by p.i;
end;
$$;

comment on function public.admin_challenge_periods(text[]) is
  'Admin: each season or year asked for with its challenge and the number of sign-ups.';

revoke all on function public.admin_set_period_challenge(text, text) from public, anon;
revoke all on function public.admin_challenge_periods(text[]) from public, anon;
grant execute on function public.admin_set_period_challenge(text, text) to authenticated;
grant execute on function public.admin_challenge_periods(text[]) to authenticated;
revoke all on function public.period_challenge(text) from public, anon;
grant execute on function public.period_challenge(text) to authenticated;

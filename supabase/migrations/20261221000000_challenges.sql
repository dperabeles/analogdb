-- Challenges. One monthly challenge per month, the same for everyone: the one
-- an admin chose, or else the dated one of that month (August, November,
-- December). Accounts sign up while the month is open and keep a stamp when
-- they meet it; annual challenges need no sign-up. The rules live in the app,
-- which computes them from the archive; the database keeps only the monthly
-- choice, the sign-ups and the stamps.
--
-- Sign-ups and stamps are private per account and written only while the
-- 'achievements' feature is on for the account. A stamp's day never changes:
-- only seen_at can, and nothing is deleted through the API. Deleting the
-- account cascades.
--
-- Also here: a row cap per account on achievement_ranks, nested arrays refused
-- by the featured-achievements check, and the film stock's process at the end
-- of rolls_flat (Four Processes needs it on the phone).

-- ── Catalogue ──────────────────────────────────────────────────────────────
-- The ids the app knows, and their kind. 'semester' and 'season' are allowed
-- by the shapes below but no challenge uses them yet.
create function app_private.challenge_kind(p_id text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_id
    when 'finish_one' then 'monthly'
    when 'finish_pending' then 'monthly'
    when 'bw' then 'monthly'
    when 'new_stock' then 'monthly'
    when 'camera_return' then 'monthly'
    when 'push_two' then 'monthly'
    when 'complete_three' then 'monthly'
    when 'fridge' then 'monthly'
    when 'new_lab' then 'monthly'
    when 'photography_day' then 'dated'
    when 'muertos' then 'dated'
    when 'navidad' then 'dated'
    when 'four_processes' then 'annual'
    when 'three_types' then 'annual'
    when 'one_camera' then 'annual'
    when 'ten_stocks' then 'annual'
    when 'twelve_months' then 'annual'
  end
$$;

comment on function app_private.challenge_kind(text) is
  'Kind of a challenge id (monthly, dated, annual), or null for an unknown id.';

create function app_private.challenge_fixed_month(p_id text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case p_id
    when 'photography_day' then 8
    when 'muertos' then 11
    when 'navidad' then 12
  end
$$;

comment on function app_private.challenge_fixed_month(text) is
  'The only month a dated challenge can be the monthly challenge of.';

-- ── The monthly choice ─────────────────────────────────────────────────────
create table public.challenge_months (
  month date primary key
    constraint challenge_months_month_check
    check (month = pg_catalog.date_trunc('month', month)::date),
  challenge_id text not null
    constraint challenge_months_challenge_check
    check (app_private.challenge_kind(challenge_id) = 'monthly'
           or (app_private.challenge_kind(challenge_id) = 'dated'
               and app_private.challenge_fixed_month(challenge_id)
                   = pg_catalog.date_part('month', month)::integer)),
  chosen_by uuid references public.profiles(user_id) on delete set null,
  chosen_at timestamptz not null default now()
);

comment on table public.challenge_months is
  'The monthly challenge an admin chose for a month. Months without a row fall back to their dated challenge, if any.';

alter table public.challenge_months enable row level security;

create policy challenge_months_select on public.challenge_months
  for select to authenticated
  using (true);

revoke all on table public.challenge_months from anon, authenticated;
grant select (month, challenge_id) on table public.challenge_months to authenticated;
grant all on table public.challenge_months to service_role; -- secret-scan: allow (Postgres role name in a grant, no value)

-- The challenge of a month: the chosen one, else the dated one of that month.
create function public.month_challenge(p_month date)
returns text
language sql
stable
set search_path = ''
as $$
  select coalesce(
    (select c.challenge_id from public.challenge_months c
      where c.month = pg_catalog.date_trunc('month', p_month)::date),
    case pg_catalog.date_part('month', p_month)::integer
      when 8 then 'photography_day'
      when 11 then 'muertos'
      when 12 then 'navidad'
    end)
$$;

comment on function public.month_challenge(date) is
  'The monthly challenge of the month containing p_month, or null.';

-- Every month of a range (24 at most) that has a challenge.
create function public.month_challenges(p_from date, p_to date)
returns table (month date, challenge_id text, chosen boolean)
language sql
stable
set search_path = ''
as $$
  select m::date,
         public.month_challenge(m::date),
         exists (select 1 from public.challenge_months c where c.month = m::date)
    from pg_catalog.generate_series(
           pg_catalog.date_trunc('month', p_from),
           least(pg_catalog.date_trunc('month', p_to),
                 pg_catalog.date_trunc('month', p_from) + interval '23 months'),
           interval '1 month') as m
   where public.month_challenge(m::date) is not null
   order by 1
$$;

comment on function public.month_challenges(date, date) is
  'The monthly challenge of each month in a range of up to 24 months; months without one are left out.';

-- A month is open to sign up while it is the current month somewhere on
-- Earth: UTC-12 to UTC+14.
create function app_private.challenge_month_open(p_month date, p_now timestamptz default now())
returns boolean
language sql
stable
set search_path = ''
as $$
  select p_month between pg_catalog.date_trunc('month', (p_now - interval '14 hours') at time zone 'UTC')::date
                     and pg_catalog.date_trunc('month', (p_now + interval '14 hours') at time zone 'UTC')::date
$$;

comment on function app_private.challenge_month_open(date, timestamptz) is
  'Whether a month is the current month in some time zone (UTC-12 to UTC+14) at p_now.';

-- ── Sign-ups ───────────────────────────────────────────────────────────────
create table public.challenge_enrollments (
  user_id uuid not null references public.profiles(user_id) on delete cascade,
  month date not null
    constraint challenge_enrollments_month_check
    check (month = pg_catalog.date_trunc('month', month)::date),
  challenge_id text not null
    constraint challenge_enrollments_challenge_check
    check (app_private.challenge_kind(challenge_id) in ('monthly', 'dated')),
  enrolled_at timestamptz not null default now(),
  primary key (user_id, month)
);

comment on table public.challenge_enrollments is
  'Private sign-ups to a monthly challenge: one per account and month, only while the month is open.';

alter table public.challenge_enrollments enable row level security;

create policy challenge_enrollments_select_own on public.challenge_enrollments
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy challenge_enrollments_insert_own on public.challenge_enrollments
  for insert to authenticated
  with check (user_id = (select auth.uid())
              and (select 'achievements' = any (public.my_features()))
              and app_private.challenge_month_open(month)
              and challenge_id = public.month_challenge(month));

revoke all on table public.challenge_enrollments from anon, authenticated;
grant select on table public.challenge_enrollments to authenticated;
grant insert (user_id, month, challenge_id) on table public.challenge_enrollments to authenticated;
grant all on table public.challenge_enrollments to service_role; -- secret-scan: allow (Postgres role name in a grant, no value)

-- ── Stamps ─────────────────────────────────────────────────────────────────
create table public.challenge_stamps (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(user_id) on delete cascade,
  challenge_id text not null
    constraint challenge_stamps_challenge_check
    check (app_private.challenge_kind(challenge_id) is not null),
  period text not null
    constraint challenge_stamps_period_check
    check ((app_private.challenge_kind(challenge_id) in ('monthly', 'dated')
            and period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$')
           or (app_private.challenge_kind(challenge_id) = 'annual'
               and period ~ '^[0-9]{4}$')
           or (app_private.challenge_kind(challenge_id) = 'semester'
               and period ~ '^[0-9]{4}-H[12]$')
           or (app_private.challenge_kind(challenge_id) = 'season'
               and period ~ '^[0-9]{4}-E[1-4]$')),
  earned_on date not null,
  seen_at timestamptz,
  created_at timestamptz not null default now(),
  constraint challenge_stamps_user_challenge_period_key
    unique (user_id, challenge_id, period)
);

comment on table public.challenge_stamps is
  'Private challenge stamps: the period met (YYYY-MM or YYYY), the day it was met and when its owner saw it.';

-- A monthly stamp needs the sign-up of that month to that challenge; an
-- annual one, a year that has started somewhere.
create function app_private.challenge_stamp_allowed(p_user uuid, p_challenge text, p_period text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select case app_private.challenge_kind(p_challenge)
    when 'annual' then
      p_period ~ '^[0-9]{4}$'
      and p_period::integer between 2000
          and pg_catalog.date_part('year', (now() + interval '14 hours') at time zone 'UTC')::integer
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
  'Whether an account may keep a stamp: monthly ones need that month''s sign-up; annual ones a started year.';

alter table public.challenge_stamps enable row level security;

create policy challenge_stamps_select_own on public.challenge_stamps
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy challenge_stamps_insert_own on public.challenge_stamps
  for insert to authenticated
  with check (user_id = (select auth.uid())
              and (select 'achievements' = any (public.my_features()))
              and app_private.challenge_stamp_allowed(user_id, challenge_id, period));

create policy challenge_stamps_update_own on public.challenge_stamps
  for update to authenticated
  using (user_id = (select auth.uid())
         and (select 'achievements' = any (public.my_features())))
  with check (user_id = (select auth.uid())
              and (select 'achievements' = any (public.my_features())));

revoke all on table public.challenge_stamps from anon, authenticated;
grant select on table public.challenge_stamps to authenticated;
grant insert (user_id, challenge_id, period, earned_on, seen_at) on table public.challenge_stamps to authenticated;
grant update (seen_at) on table public.challenge_stamps to authenticated;
grant all on table public.challenge_stamps to service_role; -- secret-scan: allow (Postgres role name in a grant, no value)

-- ── Admin ──────────────────────────────────────────────────────────────────
-- Choose a month's challenge. Months that have not started can change; a
-- month that started somewhere can only get its first choice, and only while
-- nobody signed up to its dated default.
create function public.admin_set_month_challenge(p_month date, p_challenge_id text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := app_private.require_admin();
  v_month date := pg_catalog.date_trunc('month', p_month)::date;
  v_kind text := app_private.challenge_kind(p_challenge_id);
begin
  if p_month is null or p_month <> v_month then
    raise exception 'not_month_start' using errcode = 'P1207';
  end if;
  if v_kind is null or v_kind not in ('monthly', 'dated') then
    raise exception 'unknown_challenge' using errcode = 'P1208';
  end if;
  if v_kind = 'dated'
     and app_private.challenge_fixed_month(p_challenge_id) <> pg_catalog.date_part('month', v_month)::integer then
    raise exception 'wrong_month' using errcode = 'P1209';
  end if;
  if v_month < pg_catalog.date_trunc('month', (now() - interval '14 hours') at time zone 'UTC')::date then
    raise exception 'month_closed' using errcode = 'P1210';
  end if;
  if v_month <= pg_catalog.date_trunc('month', (now() + interval '14 hours') at time zone 'UTC')::date
     and (exists (select 1 from public.challenge_months c where c.month = v_month)
          or exists (select 1 from public.challenge_enrollments e where e.month = v_month)) then
    raise exception 'month_started' using errcode = 'P1211';
  end if;
  insert into public.challenge_months (month, challenge_id, chosen_by)
  values (v_month, p_challenge_id, v_admin)
  on conflict (month) do update
    set challenge_id = excluded.challenge_id, chosen_by = excluded.chosen_by, chosen_at = now();
end;
$$;

comment on function public.admin_set_month_challenge(date, text) is
  'Admin: set the monthly challenge of a month that has not started (or the first choice of the current one).';

-- The months of a range with their challenge and how many signed up. Counts
-- only: never who.
create function public.admin_challenge_months(p_from date, p_to date)
returns table (month date, challenge_id text, chosen boolean, enrolled integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform app_private.require_admin();
  return query
    select m.month, m.challenge_id, m.chosen,
           (select pg_catalog.count(*)::integer from public.challenge_enrollments e where e.month = m.month)
      from public.month_challenges(p_from, p_to) as m;
end;
$$;

comment on function public.admin_challenge_months(date, date) is
  'Admin: each month of a range with its challenge and the number of sign-ups.';

revoke all on function public.admin_set_month_challenge(date, text) from public, anon;
revoke all on function public.admin_challenge_months(date, date) from public, anon;
grant execute on function public.admin_set_month_challenge(date, text) to authenticated;
grant execute on function public.admin_challenge_months(date, date) to authenticated;
revoke all on function public.month_challenge(date) from public, anon;
revoke all on function public.month_challenges(date, date) from public, anon;
grant execute on function public.month_challenge(date) to authenticated;
grant execute on function public.month_challenges(date, date) to authenticated;

-- ── Row cap on achievement_ranks ───────────────────────────────────────────
-- The catalogue reaches 195 rows per account; 300 leaves room to grow and
-- stops an account from filling the table.
create function app_private.achievement_ranks_cap()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (select pg_catalog.count(*) from public.achievement_ranks r where r.user_id = new.user_id) >= 300 then
    raise exception 'achievement_ranks_cap' using errcode = 'P1212';
  end if;
  return new;
end;
$$;

create trigger achievement_ranks_cap
  before insert on public.achievement_ranks
  for each row execute function app_private.achievement_ranks_cap();

-- ── Featured achievements: one-dimensional only ────────────────────────────
create or replace function app_private.valid_featured_achievements(ids text[])
returns boolean
language sql
immutable
set search_path = ''
as $$
  select ids is not null
     and coalesce(pg_catalog.array_ndims(ids), 1) = 1
     and coalesce(pg_catalog.cardinality(ids), 0) <= 3
     and pg_catalog.array_position(ids, null) is null
     and (select pg_catalog.count(distinct x) = pg_catalog.count(*)
            and pg_catalog.bool_and(x ~ '^[a-z0-9_]{2,40}$')
                is distinct from false
          from pg_catalog.unnest(ids) as x)
$$;

-- ── rolls_flat: "PROCESS" ──────────────────────────────────────────────────
-- Appended after the last column, from each base's live definition, as in
-- 20261220020000.
do $migration$
declare
  v_def text := pg_get_viewdef('public.rolls_flat'::regclass, true);
  v_anchor text := $a$ AS "ARCHIVED"$a$;
  v_count int;
begin
  v_count := (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor);
  if v_count <> 1 then
    raise exception 'rolls_flat inesperada: el ancla aparece % veces', v_count;
  end if;
  v_def := replace(v_def, v_anchor, v_anchor || $b$,
    fs.process AS "PROCESS"$b$);
  execute 'create or replace view public.rolls_flat with (security_invoker = true) as ' || v_def;
end
$migration$;

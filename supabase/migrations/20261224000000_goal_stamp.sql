-- The personal Meta anual gives a stamp: the account sets how many films it
-- will finish in a year, and reaching that number keeps a stamp of that year
-- with the number it was reached with. Setting the goal is the sign-up, as
-- with any challenge, and only a goal set within its own year counts: a goal
-- for 2024 set in 2026 gives nothing.
--
-- The stamp lives in challenge_stamps under the id 'annual_goal' (kind
-- 'goal', period YYYY) with goal_target, the number of the goal when it was
-- met. Raising the goal later does not change it. Older apps skip the id,
-- as they skip any id they do not know.

-- ── Catalogue ──────────────────────────────────────────────────────────────
create or replace function app_private.challenge_kind(p_id text)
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
    when 'two_films' then 'monthly'
    when 'new_ground' then 'monthly'
    when 'drawer_rescue' then 'monthly'
    when 'slow_film' then 'monthly'
    when 'every_frame' then 'monthly'
    when 'photography_day' then 'dated'
    when 'muertos' then 'dated'
    when 'navidad' then 'dated'
    when 'equinox_march' then 'dated'
    when 'solstice_june' then 'dated'
    when 'equinox_september' then 'dated'
    when 'season_films' then 'season'
    when 'season_sampler' then 'season'
    when 'four_processes' then 'annual'
    when 'three_types' then 'annual'
    when 'one_camera' then 'annual'
    when 'ten_stocks' then 'annual'
    when 'twelve_months' then 'annual'
    when 'loyal_ten' then 'annual'
    when 'globetrotter' then 'annual'
    when 'no_camera_left' then 'annual'
    when 'annual_goal' then 'goal'
  end
$$;

comment on function app_private.challenge_kind(text) is
  'Kind of a challenge id (monthly, dated, season, annual, goal), or null for an unknown id.';

-- A goal set within its year somewhere on Earth: UTC-12 to UTC+14.
create function app_private.goal_created_in_year(p_created timestamptz, p_year integer)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_created >= pg_catalog.make_timestamptz(p_year, 1, 1, 0, 0, 0, 'UTC') - interval '14 hours'
     and p_created < pg_catalog.make_timestamptz(p_year + 1, 1, 1, 0, 0, 0, 'UTC') + interval '14 hours'
$$;

comment on function app_private.goal_created_in_year(timestamptz, integer) is
  'Whether a Meta anual was set within its own year in some time zone (UTC-12 to UTC+14).';

-- ── Stamps ─────────────────────────────────────────────────────────────────
alter table public.challenge_stamps add column goal_target integer;

comment on column public.challenge_stamps.goal_target is
  'For the Meta anual stamp only: the goal (films in the year) when it was met.';

alter table public.challenge_stamps drop constraint challenge_stamps_period_check;
alter table public.challenge_stamps add constraint challenge_stamps_period_check
  check ((app_private.challenge_kind(challenge_id) in ('monthly', 'dated')
          and period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$')
         or (app_private.challenge_kind(challenge_id) in ('annual', 'goal')
             and period ~ '^[0-9]{4}$')
         or (app_private.challenge_kind(challenge_id) = 'semester'
             and period ~ '^[0-9]{4}-H[12]$')
         or (app_private.challenge_kind(challenge_id) = 'season'
             and period ~ '^[0-9]{4}-E[1-4]$'));

alter table public.challenge_stamps add constraint challenge_stamps_goal_target_check
  check (case when app_private.challenge_kind(challenge_id) = 'goal'
              then coalesce(goal_target between 1 and 9999, false)
              else goal_target is null end);

-- Every stamp needs that period's sign-up to that challenge; the Meta anual
-- one, a goal for that year set within that year.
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
    when 'goal' then p_period ~ '^[0-9]{4}$' and exists (
      select 1 from public.annual_film_goals g
       where g.user_id = p_user and g.year = p_period::integer
         and app_private.goal_created_in_year(g.created_at, g.year))
    else false
  end
$$;

comment on function app_private.challenge_stamp_allowed(uuid, text, text) is
  'Whether an account may keep a stamp: every stamp needs that period''s sign-up to that challenge; the Meta anual one, a goal for that year set within it.';

-- The Meta anual stamp keeps the goal as it stands when it is stored.
create function app_private.challenge_stamp_target_ok(p_user uuid, p_challenge text, p_period text, p_target integer)
returns boolean
language sql
stable
set search_path = ''
as $$
  select case when app_private.challenge_kind(p_challenge) = 'goal'
    then p_period ~ '^[0-9]{4}$' and exists (
      select 1 from public.annual_film_goals g
       where g.user_id = p_user and g.year = p_period::integer
         and g.target_rolls = p_target)
    else p_target is null end
$$;

comment on function app_private.challenge_stamp_target_ok(uuid, text, text, integer) is
  'Whether a stamp''s goal_target is right: the account''s goal for that year for the Meta anual stamp, none for any other.';

alter policy challenge_stamps_insert_own on public.challenge_stamps
  with check (user_id = (select auth.uid())
              and (select 'achievements' = any (public.my_features()))
              and app_private.challenge_stamp_allowed(user_id, challenge_id, period)
              and app_private.challenge_stamp_target_ok(user_id, challenge_id, period, goal_target));

grant insert (goal_target) on table public.challenge_stamps to authenticated;

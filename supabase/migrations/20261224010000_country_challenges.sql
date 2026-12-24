-- Challenges by country. Each belongs to a region (Mexico, Argentina, the
-- United States, Spain, the United Kingdom) and falls on fixed days of one
-- month; Thanksgiving moves, on the fourth Thursday of November. The app
-- picks them by the region in the phone's settings, which is never stored
-- nor sent. They count alone: nobody signs up and no admin chooses them, so
-- they sit beside the challenge of the month instead of taking its place.
--
-- The stamp lives in challenge_stamps under its month (kind 'country',
-- period YYYY-MM), only in the challenge's own month and only from 2027 on,
-- when they start. Older apps skip the ids, as they skip any id they do
-- not know.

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
    when 'mx_fiestas_patrias' then 'country'
    when 'ar_primavera' then 'country'
    when 'ar_independencia' then 'country'
    when 'us_fourth_of_july' then 'country'
    when 'us_halloween' then 'country'
    when 'us_thanksgiving' then 'country'
    when 'es_reyes' then 'country'
    when 'es_san_juan' then 'country'
    when 'gb_bonfire_night' then 'country'
  end
$$;

comment on function app_private.challenge_kind(text) is
  'Kind of a challenge id (monthly, dated, season, annual, goal, country), or null for an unknown id.';

create or replace function app_private.challenge_fixed_month(p_id text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case p_id
    when 'equinox_march' then 3
    when 'solstice_june' then 6
    when 'photography_day' then 8
    when 'equinox_september' then 9
    when 'muertos' then 11
    when 'navidad' then 12
    when 'mx_fiestas_patrias' then 9
    when 'ar_primavera' then 9
    when 'ar_independencia' then 7
    when 'us_fourth_of_july' then 7
    when 'us_halloween' then 10
    when 'us_thanksgiving' then 11
    when 'es_reyes' then 1
    when 'es_san_juan' then 6
    when 'gb_bonfire_night' then 11
  end
$$;

comment on function app_private.challenge_fixed_month(text) is
  'The only month a dated challenge can be the monthly challenge of, and the month of a country challenge.';

-- ── Stamps ─────────────────────────────────────────────────────────────────
alter table public.challenge_stamps drop constraint challenge_stamps_period_check;
alter table public.challenge_stamps add constraint challenge_stamps_period_check
  check ((app_private.challenge_kind(challenge_id) in ('monthly', 'dated', 'country')
          and period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$')
         or (app_private.challenge_kind(challenge_id) in ('annual', 'goal')
             and period ~ '^[0-9]{4}$')
         or (app_private.challenge_kind(challenge_id) = 'semester'
             and period ~ '^[0-9]{4}-H[12]$')
         or (app_private.challenge_kind(challenge_id) = 'season'
             and period ~ '^[0-9]{4}-E[1-4]$'));

-- Every stamp needs that period's sign-up to that challenge; the Meta anual
-- one, a goal for that year set within that year; a country one, only its
-- own month, from 2027 on.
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
    when 'country' then case when p_period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
      then p_period >= '2027-01'
           and substring(p_period from 6 for 2)::integer = app_private.challenge_fixed_month(p_challenge)
      else false end
    when 'goal' then p_period ~ '^[0-9]{4}$' and exists (
      select 1 from public.annual_film_goals g
       where g.user_id = p_user and g.year = p_period::integer
         and app_private.goal_created_in_year(g.created_at, g.year))
    else false
  end
$$;

comment on function app_private.challenge_stamp_allowed(uuid, text, text) is
  'Whether an account may keep a stamp: every stamp needs that period''s sign-up to that challenge; the Meta anual one, a goal for that year set within it; a country one, only its own month from 2027 on.';

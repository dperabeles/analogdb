-- Challenges by country: they count alone, so a stamp needs no sign-up, but
-- only in the challenge's own month and only from 2027 on; nobody can sign
-- up to one nor choose it for a month or a period; stamps stay private per
-- account and written only with the 'achievements' feature. Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql, also immediately after
-- applying the migration. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; c uuid;
  n int;
  id text;
  ins text := 'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, %L, %L, current_date)';
begin
  a := pg_temp.inv_user('cca');
  b := pg_temp.inv_user('ccb');
  c := pg_temp.inv_user('ccc');
  -- The feature may be open to everyone in a real database; here only A and
  -- B have it, so C shows the account without it (rolled back with the rest).
  update app_private.feature_flags set enabled_for_everyone = false where feature = 'achievements';
  perform pg_temp.inv_member(a, 'achievements');
  perform pg_temp.inv_member(b, 'achievements');

  -- a) The nine, their kind and their month.
  foreach id in array array['mx_fiestas_patrias', 'ar_primavera', 'ar_independencia',
                            'us_fourth_of_july', 'us_halloween', 'us_thanksgiving',
                            'es_reyes', 'es_san_juan', 'gb_bonfire_night'] loop
    assert app_private.challenge_kind(id) = 'country', 'a) tipo de ' || id;
  end loop;
  assert app_private.challenge_fixed_month('mx_fiestas_patrias') = 9, 'a) mes MX';
  assert app_private.challenge_fixed_month('us_thanksgiving') = 11, 'a) mes Thanksgiving';
  assert app_private.challenge_fixed_month('es_reyes') = 1, 'a) mes Reyes';
  assert app_private.challenge_kind('navidad') = 'dated', 'a) Navidad sigue igual';

  -- b) A keeps a stamp of its month without signing up.
  perform pg_temp.como(a);
  execute format(ins, a, 'mx_fiestas_patrias', '2027-09');
  execute format(ins, a, 'es_reyes', '2028-01');
  select count(*) into n from public.challenge_stamps where user_id = a;
  assert n = 2, 'b) guardó ' || n || ' sellos';

  -- c) Not another month, not before 2027, not a year or a season, not
  -- twice, and never with a goal.
  perform pg_temp.espera_error(format(ins, a, 'mx_fiestas_patrias', '2027-10'), '42501');
  perform pg_temp.espera_error(format(ins, a, 'mx_fiestas_patrias', '2026-09'), '42501');
  perform pg_temp.espera_error(format(ins, a, 'mx_fiestas_patrias', '2027'), '42501');
  perform pg_temp.espera_error(format(ins, a, 'mx_fiestas_patrias', '2027-E3'), '42501');
  perform pg_temp.espera_error(format(ins, a, 'mx_fiestas_patrias', '2027-09'), '23505');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on, goal_target) values (%L, ''us_halloween'', ''2027-10'', current_date, 3)', a), '42501');

  -- d) Nobody signs up to one, and no month or period takes one, also for
  -- the runner.
  perform pg_temp.yo();
  perform pg_temp.espera_error(format(
    'insert into public.challenge_enrollments (user_id, month, challenge_id) values (%L, ''2027-09-01'', ''mx_fiestas_patrias'')', a), '23514');
  perform pg_temp.espera_error(
    'insert into public.challenge_months (month, challenge_id) values (''2027-09-01'', ''mx_fiestas_patrias'')', '23514');
  perform pg_temp.espera_error(
    'insert into public.challenge_periods (period, challenge_id) values (''2027'', ''us_halloween'')', '23514');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (%L, ''2027'', ''us_halloween'')', a), '23514');

  -- e) The table refuses a country stamp kept under a year, also for the
  -- runner.
  perform pg_temp.espera_error(format(ins, a, 'gb_bonfire_night', '2027'), '23514');

  -- f) B sees nothing of A and cannot write as A.
  perform pg_temp.como(b);
  select count(*) into n from public.challenge_stamps;
  assert n = 0, 'f) B ve ' || n || ' sellos de A';
  perform pg_temp.espera_error(format(ins, a, 'us_halloween', '2027-10'), '42501');
  execute format(ins, b, 'us_halloween', '2027-10');

  -- g) C, without the feature, cannot keep one.
  perform pg_temp.como(c);
  perform pg_temp.espera_error(format(ins, c, 'us_halloween', '2027-10'), '42501');

  -- h) Deleting A's account takes its stamps.
  perform pg_temp.como(a);
  perform public.delete_my_account();
  perform pg_temp.yo();
  select count(*) into n from public.challenge_stamps where user_id = a;
  assert n = 0, 'h) quedaron ' || n || ' sellos';
end $$;

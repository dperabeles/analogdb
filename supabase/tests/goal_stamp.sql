-- The Meta anual stamp: only a goal set within its own year counts, the
-- stamp keeps the goal it was met with, it is private per account and
-- written only with the 'achievements' feature, and no other stamp carries
-- a goal. Run inside BEGIN / ROLLBACK after film_inventory_helpers.sql, also
-- immediately after applying the migration. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; c uuid;
  n int;
  cy int := extract(year from now() at time zone 'UTC')::int;
  ins text := 'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on, goal_target) values (%L, %L, %L, current_date, %s)';
begin
  a := pg_temp.inv_user('gsa');
  b := pg_temp.inv_user('gsb');
  c := pg_temp.inv_user('gsc');
  -- The feature may be open to everyone in a real database; here only A and
  -- B have it, so C shows the account without it (rolled back with the rest).
  update app_private.feature_flags set enabled_for_everyone = false where feature = 'achievements';
  perform pg_temp.inv_member(a, 'achievements');
  perform pg_temp.inv_member(b, 'achievements');

  -- a) The kind and the window of a goal's year, UTC-12 to UTC+14.
  assert app_private.challenge_kind('annual_goal') = 'goal', 'a) tipo';
  assert app_private.goal_created_in_year('2026-01-01 00:00+00', 2026), 'a) 1-ene';
  assert app_private.goal_created_in_year('2025-12-31 11:00+00', 2026), 'a) 2026 ya empezó en UTC+14';
  assert app_private.goal_created_in_year('2027-01-01 05:30+00', 2026), 'a) 2026 sigue en CDMX';
  assert not app_private.goal_created_in_year('2027-01-01 15:00+00', 2026), 'a) 2026 ya cerró';
  assert not app_private.goal_created_in_year('2025-06-01 00:00+00', 2026), 'a) puesta el año anterior';

  -- Goals: A's for this year set now, A's for 2024 set now (too late), B's
  -- for this year set now. C has a goal and no feature.
  insert into public.annual_film_goals (user_id, year, target_rolls) values
    (a, cy, 20), (a, 2024, 5), (b, cy, 7), (c, cy, 3);
  update public.annual_film_goals set created_at = make_timestamptz(cy, 1, 10, 12, 0, 0, 'UTC')
   where user_id in (a, b, c) and year = cy;

  -- b) A keeps this year's stamp with its goal.
  perform pg_temp.como(a);
  execute format(ins, a, 'annual_goal', cy::text, 20);
  select goal_target into n from public.challenge_stamps where user_id = a and challenge_id = 'annual_goal';
  assert n = 20, 'b) guardó la meta ' || coalesce(n::text, 'null');

  -- c) Not another number, not without one, not a goal set after its year,
  -- not a year with no goal, not twice, and no other stamp with a number.
  perform pg_temp.espera_error(format(ins, a, 'annual_goal', cy::text, 21), '42501');
  perform pg_temp.espera_error(format(ins, a, 'annual_goal', '2024', 5), '42501');
  perform pg_temp.espera_error(format(ins, a, 'annual_goal', (cy + 1)::text, 20), '42501');
  perform pg_temp.espera_error(format(ins, a, 'annual_goal', cy::text, 20), '23505');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''annual_goal'', %L, current_date)', a, (cy + 1)::text), '42501');
  perform pg_temp.espera_error(format(ins, a, 'annual_goal', cy::text || '-01', 20), '42501');
  perform pg_temp.espera_error(format(ins, a, 'bw', cy::text || '-01', 20), '42501');
  perform pg_temp.espera_error(format(
    'update public.challenge_stamps set goal_target = 99 where user_id = %L', a), '42501');

  -- d) Raising the goal later leaves the stamp as it was met.
  update public.annual_film_goals set target_rolls = 30 where user_id = a and year = cy;
  select goal_target into n from public.challenge_stamps where user_id = a and challenge_id = 'annual_goal';
  assert n = 20, 'd) la meta del sello cambió a ' || n;

  -- e) B sees nothing of A and cannot write as A.
  perform pg_temp.como(b);
  select count(*) into n from public.challenge_stamps;
  assert n = 0, 'e) B ve ' || n || ' sellos de A';
  perform pg_temp.espera_error(format(ins, a, 'annual_goal', cy::text, 30), '42501');
  execute format(ins, b, 'annual_goal', cy::text, 7);

  -- f) C, without the feature, cannot keep it.
  perform pg_temp.como(c);
  perform pg_temp.espera_error(format(ins, c, 'annual_goal', cy::text, 3), '42501');

  -- g) The table refuses a goal on any other stamp, also for the runner.
  perform pg_temp.yo();
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on, goal_target) values (%L, ''ten_stocks'', ''2024'', current_date, 4)', a), '23514');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''annual_goal'', ''2024'', current_date)', a), '23514');

  -- h) Deleting A's account takes its stamp.
  perform pg_temp.como(a);
  perform public.delete_my_account();
  perform pg_temp.yo();
  select count(*) into n from public.challenge_stamps where user_id = a;
  assert n = 0, 'h) quedaron ' || n || ' sellos';
end $$;

-- Challenges: the monthly choice is an admin's, sign-ups and stamps are
-- private per account and written only with the 'achievements' feature, a
-- stamp's day never changes. Also the row cap on achievement_ranks, the
-- one-dimensional featured check and "PROCESS" in rolls_flat. Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql, also immediately after
-- applying the migration. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; c uuid; adm uuid;
  n int;
  cur date := date_trunc('month', now() at time zone 'UTC')::date;
  per text := to_char(now() at time zone 'UTC', 'YYYY-MM');
  yr int := extract(year from now() at time zone 'UTC')::int;
  s text;
  started boolean;
  base int;
  cur_ch text;
  other_ch text;
begin
  a := pg_temp.inv_user('cha');
  b := pg_temp.inv_user('chb');
  c := pg_temp.inv_user('chc');
  adm := pg_temp.inv_user('chadm');
  update public.user_roles set role = 'admin' where user_id = adm;
  -- The feature may be open to everyone in a real database; here only A and
  -- B have it, so C shows the account without it (rolled back with the rest).
  update app_private.feature_flags set enabled_for_everyone = false where feature = 'achievements';
  started := exists (select 1 from public.challenge_months where month = cur)
          or exists (select 1 from public.challenge_enrollments where month = cur);
  select count(*) into base from public.challenge_enrollments where month = cur;
  perform pg_temp.inv_member(a, 'achievements');
  perform pg_temp.inv_member(b, 'achievements');

  -- c) The sign-up window follows the person's month, UTC-12 to UTC+14.
  assert app_private.challenge_month_open('2026-12-01', '2027-01-01 05:30+00'),
    'c) 31-dic 23:30 en CDMX debería estar abierto';
  assert not app_private.challenge_month_open('2026-12-01', '2027-01-01 15:00+00'),
    'c) diciembre no debería seguir abierto el 1-ene a las 15:00 UTC';
  assert app_private.challenge_month_open('2027-01-01', '2026-12-31 11:00+00'),
    'c) enero ya empezó en UTC+14';

  -- h) The challenge of a month: the dated one unless an admin chose.
  assert public.month_challenge('2030-12-15') = 'navidad', 'h) diciembre sin elegir no es navidad';
  assert public.month_challenge('2030-04-01') is null, 'h) abril sin elegir debería no tener reto';

  -- g) The admin chooses.
  perform pg_temp.como(adm);
  perform public.admin_set_month_challenge('2030-12-01', 'bw');
  perform public.admin_set_month_challenge('2030-12-01', 'push_two');
  perform pg_temp.espera_error('select public.admin_set_month_challenge(''2030-03-01'', ''navidad'')', 'P1209');
  perform pg_temp.espera_error('select public.admin_set_month_challenge(''2030-03-15'', ''bw'')', 'P1207');
  perform pg_temp.espera_error('select public.admin_set_month_challenge(''2030-03-01'', ''ten_stocks'')', 'P1208');
  perform pg_temp.espera_error('select public.admin_set_month_challenge(''2020-01-01'', ''bw'')', 'P1210');
  -- The first choice of the current month, unless it already has one or
  -- sign-ups (a real database in the middle of a month): then it is closed.
  if started then
    perform pg_temp.espera_error(format('select public.admin_set_month_challenge(%L, ''finish_one'')', cur), 'P1211');
  else
    perform public.admin_set_month_challenge(cur, 'finish_one');
  end if;
  perform pg_temp.espera_error(format('select public.admin_set_month_challenge(%L, ''bw'')', cur), 'P1211');
  -- From here on, this month's challenge as it stands, and another one.
  cur_ch := public.month_challenge(cur);
  other_ch := case when cur_ch = 'bw' then 'push_two' else 'bw' end;
  assert public.month_challenge('2030-12-01') = 'push_two', 'h) no tomó el elegido';
  select count(*) into n from public.month_challenges('2030-11-01', '2031-01-01');
  assert n = 2, 'h) month_challenges dio ' || n || ' meses, esperaba 2';

  -- f) Others cannot choose nor see the counts.
  perform pg_temp.como(a);
  perform pg_temp.espera_error('select public.admin_set_month_challenge(''2030-05-01'', ''bw'')', 'P1205');
  perform pg_temp.espera_error('select * from public.admin_challenge_months(''2030-01-01'', ''2030-12-01'')', 'P1205');
  perform pg_temp.espera_error('select chosen_by from public.challenge_months', '42501');

  -- a) A signs up to this month's challenge and reads it.
  insert into public.challenge_enrollments (user_id, month, challenge_id) values (a, cur, cur_ch);
  select count(*) into n from public.challenge_enrollments;
  assert n = 1, 'a) A ve ' || n || ' inscripciones';

  -- b) Not twice, not another challenge, not outside the window.
  perform pg_temp.espera_error(format(
    'insert into public.challenge_enrollments (user_id, month, challenge_id) values (%L, %L, %L)', a, cur, cur_ch), '23505');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_enrollments (user_id, month, challenge_id) values (%L, %L, %L)', a, cur, other_ch), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_enrollments (user_id, month, challenge_id) values (%L, ''2030-12-01'', ''push_two'')', a), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_enrollments (user_id, month, challenge_id, enrolled_at) values (%L, ''2030-12-01'', ''push_two'', now())', a), '42501');

  -- d) Stamps: monthly with its sign-up; annual ones need theirs too
  -- (challenge_period_signups.sql).
  insert into public.challenge_stamps (user_id, challenge_id, period, earned_on)
  values (a, cur_ch, per, current_date);
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''twelve_months'', %L, current_date)', a, (yr - 1)::text), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, %L, %L, current_date)', a, other_ch, per), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''ten_stocks'', %L, current_date)', a, (yr + 1)::text), '42501');
  -- The shape of a period is checked by the table itself, without RLS.
  perform pg_temp.yo();
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''ten_stocks'', %L, current_date)', a, per), '23514');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''nope'', %L, current_date)', a, per), '23514');
  perform pg_temp.como(a);

  -- e) The day never changes; seen_at does; nothing is deleted.
  perform pg_temp.espera_error('update public.challenge_stamps set earned_on = ''2020-01-01''', '42501');
  update public.challenge_stamps set seen_at = now() where challenge_id = cur_ch;
  get diagnostics n = row_count;
  assert n = 1, 'e) A marcó ' || n || ' sellos';
  perform pg_temp.espera_error('delete from public.challenge_stamps', '42501');
  perform pg_temp.espera_error('delete from public.challenge_enrollments', '42501');

  -- a) B sees nothing of A and cannot write as A.
  perform pg_temp.como(b);
  select count(*) into n from public.challenge_enrollments;
  assert n = 0, 'a) B ve ' || n || ' inscripciones de A';
  select count(*) into n from public.challenge_stamps;
  assert n = 0, 'a) B ve ' || n || ' sellos de A';
  update public.challenge_stamps set seen_at = now();
  get diagnostics n = row_count;
  assert n = 0, 'a) B marcó ' || n || ' sellos de A';
  perform pg_temp.espera_error(format(
    'insert into public.challenge_enrollments (user_id, month, challenge_id) values (%L, %L, %L)', a, cur, cur_ch), '42501');

  -- b) C, without the feature, cannot sign up.
  perform pg_temp.como(c);
  perform pg_temp.espera_error(format(
    'insert into public.challenge_enrollments (user_id, month, challenge_id) values (%L, %L, %L)', c, cur, cur_ch), '42501');

  -- g) Counts only, for the admin.
  perform pg_temp.como(adm);
  select enrolled into n from public.admin_challenge_months(cur, cur);
  assert n = base + 1, 'g) el admin ve ' || n || ' inscritos, esperaba ' || (base + 1);

  -- f) No session reads nothing and calls nothing.
  perform pg_temp.como(null);
  perform pg_temp.espera_error('select count(*) from public.challenge_enrollments', '42501');
  perform pg_temp.espera_error('select count(*) from public.challenge_stamps', '42501');
  perform pg_temp.espera_error('select count(*) from public.challenge_months', '42501');
  perform pg_temp.espera_error('select public.month_challenge(current_date)', '42501');
  perform pg_temp.espera_error('select public.admin_set_month_challenge(''2030-05-01'', ''bw'')', '42501');

  -- i) The row cap of achievement_ranks.
  perform pg_temp.como(b);
  insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on)
  select b, 'cap_' || i, 0, current_date from generate_series(1, 300) as i;
  perform pg_temp.espera_error(format(
    'insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on) values (%L, ''films'', 0, current_date)', b), 'P1212');
  perform pg_temp.como(a);
  insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on) values (a, 'films', 0, current_date);

  -- j) Featured achievements refuse nested arrays.
  perform pg_temp.yo();
  assert not app_private.valid_featured_achievements('{{films,ghost}}'), 'j) aceptó un arreglo anidado';
  assert app_private.valid_featured_achievements('{films,ghost}'), 'j) rechazó un arreglo válido';

  -- k) rolls_flat keeps security_invoker, gains "PROCESS" and B sees no film of A.
  select array_to_string(reloptions, ',') into s from pg_class where oid = 'public.rolls_flat'::regclass;
  assert s like '%security_invoker=true%', 'k) rolls_flat perdió security_invoker: ' || coalesce(s, 'null');
  assert exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'rolls_flat' and column_name = 'PROCESS'),
    'k) rolls_flat sin PROCESS';
  perform pg_temp.como(a);
  insert into public.rolls (owner_user_id, code, client_uuid, status)
  values (a, 'ZZ-RETO', gen_random_uuid(), 'Developed');
  select count(*) into n from public.rolls_flat where "#" = 'ZZ-RETO';
  assert n = 1, 'k) A no ve su film en rolls_flat';
  perform pg_temp.como(b);
  select count(*) into n from public.rolls_flat where "#" = 'ZZ-RETO';
  assert n = 0, 'k) B ve el film de A en rolls_flat';

  -- l) Deleting A's account takes its sign-ups and stamps.
  perform pg_temp.como(a);
  perform public.delete_my_account();
  perform pg_temp.yo();
  select count(*) into n from public.challenge_enrollments where user_id = a;
  assert n = 0, 'l) quedaron ' || n || ' inscripciones';
  select count(*) into n from public.challenge_stamps where user_id = a;
  assert n = 0, 'l) quedaron ' || n || ' sellos';
end $$;

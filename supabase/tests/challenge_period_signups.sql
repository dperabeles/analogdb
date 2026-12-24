-- Season and annual challenges: an admin chooses them, accounts sign up while
-- the period is open, only a signed-up account keeps a stamp, sign-ups are
-- private per account and written only with the 'achievements' feature, and
-- no season or annual stamp is left without its sign-up. Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql, also immediately after
-- applying the migration. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; c uuid; adm uuid;
  n int;
  today date := (now() at time zone 'UTC')::date;
  cs text := app_private.season_period((now() at time zone 'UTC')::date);
  cy text := to_char(now() at time zone 'UTC', 'YYYY');
  base int;
  cs_ch text;
  cy_ch text;
  other_cs text;
  cs_free boolean;
  cy_free boolean;
begin
  a := pg_temp.inv_user('cpa');
  b := pg_temp.inv_user('cpb');
  c := pg_temp.inv_user('cpc');
  adm := pg_temp.inv_user('cpadm');
  update public.user_roles set role = 'admin' where user_id = adm;
  -- The feature may be open to everyone in a real database; here only A and
  -- B have it, so C shows the account without it (rolled back with the rest).
  update app_private.feature_flags set enabled_for_everyone = false where feature = 'achievements';
  perform pg_temp.inv_member(a, 'achievements');
  perform pg_temp.inv_member(b, 'achievements');

  -- a) Seasons and their window, UTC-12 to UTC+14.
  assert app_private.season_period('2026-12-23') = '2026-E4', 'a) 23-dic';
  assert app_private.season_period('2027-01-15') = '2026-E4', 'a) enero es del invierno anterior';
  assert app_private.season_period('2027-02-28') = '2026-E4', 'a) febrero es del invierno anterior';
  assert app_private.season_period('2027-03-01') = '2027-E1', 'a) marzo';
  assert app_private.season_period('2027-08-31') = '2027-E2', 'a) agosto';
  assert app_private.season_period('2027-11-30') = '2027-E3', 'a) noviembre';
  assert app_private.challenge_period_end('2026-E4') = '2027-03-01', 'a) fin del invierno';
  assert app_private.challenge_period_end('2026') = '2027-01-01', 'a) fin del año';
  assert app_private.challenge_period_open('2026-E4', '2026-12-23 12:00+00'), 'a) invierno abierto';
  assert not app_private.challenge_period_open('2026-E3', '2026-12-23 12:00+00'), 'a) otoño cerrado';
  assert app_private.challenge_period_open('2027', '2026-12-31 11:00+00'), 'a) 2027 ya empezó en UTC+14';
  assert app_private.challenge_period_open('2026', '2027-01-01 05:30+00'), 'a) 2026 sigue en CDMX';
  assert not app_private.challenge_period_open('2026', '2027-01-01 15:00+00'), 'a) 2026 ya cerró';
  assert not app_private.challenge_period_open('2026-E5'), 'a) forma inválida';
  assert public.period_challenge('2030-E1') is null, 'a) sin elegir no hay reto';

  -- b) The admin chooses, and can change until somebody signs up.
  perform pg_temp.como(adm);
  perform public.admin_set_period_challenge('2030-E1', 'season_films');
  perform public.admin_set_period_challenge('2030-E1', 'season_sampler');
  perform public.admin_set_period_challenge('2030', 'ten_stocks');
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2030-E1'', ''ten_stocks'')', 'P1214');
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2030'', ''season_films'')', 'P1214');
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2030'', ''bw'')', 'P1214');
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2030-E5'', ''season_films'')', 'P1213');
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2030-03'', ''season_films'')', 'P1213');
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2020'', ''ten_stocks'')', 'P1215');
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2020-E2'', ''season_films'')', 'P1215');
  perform pg_temp.espera_error(format('select * from public.admin_challenge_periods(%L)',
    array['2030','2031','2032','2033','2034','2035','2036','2037','2038','2039','2040','2041','2042']), 'P1217');
  assert public.period_challenge('2030-E1') = 'season_sampler', 'b) no tomó el cambio';
  select count(*) into n from public.admin_challenge_periods(array['2030-E1', '2031-E1', '2030', 'nope']);
  assert n = 3, 'b) admin_challenge_periods dio ' || n || ' periodos, esperaba 3';
  assert (select p.challenge_id from public.admin_challenge_periods(array['2031-E1']) p) is null,
    'b) un periodo sin elegir debería venir sin reto';
  -- The current season and year, as they stand or chosen now. Whether
  -- somebody already signed up, and how many, is read as the runner: the
  -- admin only sees its own sign-ups, and a real database may have others'.
  perform pg_temp.yo();
  cs_free := not exists (select 1 from public.challenge_period_enrollments where period = cs);
  cy_free := not exists (select 1 from public.challenge_period_enrollments where period = cy);
  select count(*) into base from public.challenge_period_enrollments where period = cs;
  perform pg_temp.como(adm);
  if cs_free then
    perform public.admin_set_period_challenge(cs, 'season_films');
  end if;
  if cy_free then
    perform public.admin_set_period_challenge(cy, 'three_types');
  end if;
  cs_ch := public.period_challenge(cs);
  cy_ch := public.period_challenge(cy);
  other_cs := case when cs_ch = 'season_films' then 'season_sampler' else 'season_films' end;

  -- c) Others cannot choose nor see the counts nor who chose.
  perform pg_temp.como(a);
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2030-E2'', ''season_films'')', 'P1205');
  perform pg_temp.espera_error('select * from public.admin_challenge_periods(array[''2030''])', 'P1205');
  perform pg_temp.espera_error('select chosen_by from public.challenge_periods', '42501');
  assert public.period_challenge(cs) = cs_ch, 'c) A no lee el reto de la temporada';

  -- d) A signs up to the season and reads it.
  insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (a, cs, cs_ch);
  select count(*) into n from public.challenge_period_enrollments;
  assert n = 1, 'd) A ve ' || n || ' inscripciones';

  -- e) Not twice, not another challenge, not a period that is not open, not
  -- with a date of its own.
  perform pg_temp.espera_error(format(
    'insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (%L, %L, %L)', a, cs, cs_ch), '23505');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (%L, %L, %L)', a, cs, other_cs), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (%L, ''2030-E1'', ''season_sampler'')', a), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (%L, ''2030'', ''ten_stocks'')', a), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_period_enrollments (user_id, period, challenge_id, enrolled_at) values (%L, %L, %L, now())', a, cy, cy_ch), '42501');

  -- f) Stamps need the sign-up: the season yes, the year and other seasons no.
  insert into public.challenge_stamps (user_id, challenge_id, period, earned_on)
  values (a, cs_ch, cs, today);
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, %L, %L, current_date)', a, cy_ch, cy), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, %L, ''2024-E2'', current_date)', a, cs_ch), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''ten_stocks'', ''2024'', current_date)', a), '42501');
  -- Signed up to the year, the year's stamp goes in.
  insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (a, cy, cy_ch);
  insert into public.challenge_stamps (user_id, challenge_id, period, earned_on)
  values (a, cy_ch, cy, today);
  perform pg_temp.espera_error('delete from public.challenge_period_enrollments', '42501');
  perform pg_temp.espera_error('update public.challenge_period_enrollments set period = ''2030''', '42501');

  -- g) B sees nothing of A and cannot write as A.
  perform pg_temp.como(b);
  select count(*) into n from public.challenge_period_enrollments;
  assert n = 0, 'g) B ve ' || n || ' inscripciones de A';
  perform pg_temp.espera_error(format(
    'insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (%L, %L, %L)', a, cs, cs_ch), '42501');

  -- h) C, without the feature, cannot sign up.
  perform pg_temp.como(c);
  perform pg_temp.espera_error(format(
    'insert into public.challenge_period_enrollments (user_id, period, challenge_id) values (%L, %L, %L)', c, cs, cs_ch), '42501');

  -- i) Counts only, for the admin; a period with sign-ups no longer changes.
  perform pg_temp.como(adm);
  select p.enrolled into n from public.admin_challenge_periods(array[cs]) p;
  assert n = base + 1, 'i) el admin ve ' || n || ' inscritos, esperaba ' || (base + 1);
  perform pg_temp.espera_error(format('select public.admin_set_period_challenge(%L, %L)', cs, other_cs), 'P1216');

  -- j) No session reads nothing and calls nothing.
  perform pg_temp.como(null);
  perform pg_temp.espera_error('select count(*) from public.challenge_periods', '42501');
  perform pg_temp.espera_error('select count(*) from public.challenge_period_enrollments', '42501');
  perform pg_temp.espera_error('select public.period_challenge(''2030'')', '42501');
  perform pg_temp.espera_error('select public.admin_set_period_challenge(''2030'', ''ten_stocks'')', '42501');
  perform pg_temp.espera_error('select * from public.admin_challenge_periods(array[''2030''])', '42501');

  -- k) No season or annual stamp anywhere lacks its sign-up.
  perform pg_temp.yo();
  select count(*) into n from public.challenge_stamps s
   where app_private.challenge_kind(s.challenge_id) in ('season', 'annual')
     and not exists (select 1 from public.challenge_period_enrollments e
                      where e.user_id = s.user_id and e.challenge_id = s.challenge_id and e.period = s.period);
  assert n = 0, 'k) quedan ' || n || ' sellos de temporada o anuales sin inscripción';

  -- l) Deleting A's account takes its sign-ups.
  perform pg_temp.como(a);
  perform public.delete_my_account();
  perform pg_temp.yo();
  select count(*) into n from public.challenge_period_enrollments where user_id = a;
  assert n = 0, 'l) quedaron ' || n || ' inscripciones';
end $$;

-- Challenges, second batch, and the public lists of places: the new ids and
-- their months, season stamps (no sign-up, a started season, private per
-- account), and landmarks readable by signed-in accounts only and written by
-- nobody through the API. Run inside BEGIN / ROLLBACK after
-- film_inventory_helpers.sql, also immediately after applying the migration.
-- Synthetic accounts only.
do $$
declare
  a uuid; b uuid;
  n int;
  yr int := extract(year from now() at time zone 'UTC')::int;
begin
  a := pg_temp.inv_user('csa');
  b := pg_temp.inv_user('csb');
  perform pg_temp.inv_member(a, 'achievements');
  perform pg_temp.inv_member(b, 'achievements');

  -- a) The catalogue knows the new ids, and the dated ones their month.
  assert app_private.challenge_kind('two_films') = 'monthly', 'a) two_films';
  assert app_private.challenge_kind('every_frame') = 'monthly', 'a) every_frame';
  assert app_private.challenge_kind('equinox_march') = 'dated', 'a) equinox_march';
  assert app_private.challenge_kind('season_films') = 'season', 'a) season_films';
  assert app_private.challenge_kind('season_sampler') = 'season', 'a) season_sampler';
  assert app_private.challenge_kind('no_camera_left') = 'annual', 'a) no_camera_left';
  assert app_private.challenge_kind('complete_three') = 'monthly', 'a) complete_three sigue';
  assert app_private.challenge_fixed_month('solstice_june') = 6, 'a) solstice_june';
  assert public.month_challenge('2030-03-10') = 'equinox_march', 'a) marzo sin elegir';
  assert public.month_challenge('2030-06-01') = 'solstice_june', 'a) junio sin elegir';
  assert public.month_challenge('2030-09-30') = 'equinox_september', 'a) septiembre sin elegir';
  assert public.month_challenge('2030-04-01') is null, 'a) abril no tiene reto con fecha';
  assert public.month_challenge('2030-12-01') = 'navidad', 'a) diciembre sigue';

  -- b) Season stamps: no sign-up, a season that has started, from 2000.
  perform pg_temp.como(a);
  insert into public.challenge_stamps (user_id, challenge_id, period, earned_on)
  values (a, 'season_films', (yr - 1) || '-E4', current_date);
  insert into public.challenge_stamps (user_id, challenge_id, period, earned_on)
  values (a, 'loyal_ten', (yr - 1)::text, current_date);
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''season_sampler'', %L, current_date)',
    a, (yr + 1) || '-E1'), '42501');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''season_sampler'', ''1999-E4'', current_date)',
    a), '42501');
  -- Nor in another account's name.
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''season_films'', %L, current_date)',
    b, (yr - 1) || '-E3'), '42501');
  select count(*) into n from public.challenge_stamps;
  assert n = 2, 'b) A ve ' || n || ' sellos, esperaba 2';
  -- The shape of a season period is checked by the table itself, without RLS.
  perform pg_temp.yo();
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''season_sampler'', %L, current_date)',
    a, yr || '-E5'), '23514');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''season_sampler'', %L, current_date)',
    a, yr::text), '23514');
  perform pg_temp.espera_error(format(
    'insert into public.challenge_stamps (user_id, challenge_id, period, earned_on) values (%L, ''ten_stocks'', %L, current_date)',
    a, (yr - 1) || '-E2'), '23514');
  perform pg_temp.como(a);

  -- c) B sees none of A's stamps.
  perform pg_temp.como(b);
  select count(*) into n from public.challenge_stamps;
  assert n = 0, 'c) B ve ' || n || ' sellos de A';

  -- d) landmarks: signed-in accounts read the lists; nobody writes them
  -- through the API; anon reads nothing.
  select count(*) into n from public.landmarks;
  assert n > 300, 'd) B ve ' || n || ' lugares';
  select count(distinct site_key) into n from public.landmarks where list = 'wonder';
  assert n = 7, 'd) maravillas: ' || n;
  select count(distinct site_key) into n from public.landmarks where list = 'ancient_wonder';
  assert n = 7, 'd) maravillas antiguas: ' || n;
  perform pg_temp.espera_error(
    'insert into public.landmarks (list, site_key, name_es, name_en, lat, lng, radius_m) values (''postcard'', ''mine'', ''x'', ''x'', 0, 0, 100)',
    '42501');
  perform pg_temp.espera_error('update public.landmarks set radius_m = 50000', '42501');
  perform pg_temp.espera_error('delete from public.landmarks', '42501');
  perform pg_temp.como(null);
  perform pg_temp.espera_error('select count(*) from public.landmarks', '42501');
  perform pg_temp.yo();

  assert (select relrowsecurity from pg_class where oid = 'public.landmarks'::regclass),
    'd) landmarks sin RLS';
  assert not exists (select 1 from information_schema.columns
                      where table_schema = 'public' and table_name = 'landmarks'
                        and column_name in ('user_id', 'owner_user_id', 'created_by')),
    'd) landmarks guarda datos de cuentas';
end $$;

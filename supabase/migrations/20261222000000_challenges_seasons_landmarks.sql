-- Challenges, second batch, and the public lists place achievements count
-- against.
--
-- New challenge ids: five monthly, three dated (the March and September
-- equinoxes and the June solstice, the default of their months like the
-- other dated ones), two by season and three annual. A season stamp's period
-- is YYYY-E1..E4: March to May, June to August, September to November, and
-- December with the next January and February under December's year. Season
-- stamps need no sign-up, like annual ones: the season must have started
-- somewhere on Earth. The rules live in the app, as before.
--
-- 'complete_three' stays known (its sign-ups and stamps keep working); the
-- app no longer offers it to the admin.
--
-- landmarks: one row per site of a public list (world capitals, the New
-- Seven Wonders, the sites of the ancient wonders, postcard places, World
-- Cup stadiums: finals still standing, the 2026 venues, Mexico 1970 and
-- 1986). Coordinates from Wikidata (CC0) or set by hand where it had
-- none. The same for every account, readable by signed-in accounts and
-- written only by migrations. It holds no account data.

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
  end
$$;

comment on function app_private.challenge_kind(text) is
  'Kind of a challenge id (monthly, dated, season, annual), or null for an unknown id.';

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
  end
$$;

-- The challenge of a month: the chosen one, else the dated one of that month.
create or replace function public.month_challenge(p_month date)
returns text
language sql
stable
set search_path = ''
as $$
  select coalesce(
    (select c.challenge_id from public.challenge_months c
      where c.month = pg_catalog.date_trunc('month', p_month)::date),
    case pg_catalog.date_part('month', p_month)::integer
      when 3 then 'equinox_march'
      when 6 then 'solstice_june'
      when 8 then 'photography_day'
      when 9 then 'equinox_september'
      when 11 then 'muertos'
      when 12 then 'navidad'
    end)
$$;

-- ── Stamps ─────────────────────────────────────────────────────────────────
-- A season stamp needs a season that has started somewhere (UTC+14), from
-- 2000 on.
create or replace function app_private.challenge_stamp_allowed(p_user uuid, p_challenge text, p_period text)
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
    when 'season' then
      p_period ~ '^[0-9]{4}-E[1-4]$'
      and pg_catalog.left(p_period, 4)::integer >= 2000
      and pg_catalog.make_date(pg_catalog.left(p_period, 4)::integer,
                               pg_catalog.right(p_period, 1)::integer * 3, 1)
          <= ((now() + interval '14 hours') at time zone 'UTC')::date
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
  'Whether an account may keep a stamp: monthly ones need that month''s sign-up; season ones a started season; annual ones a started year.';

comment on table public.challenge_stamps is
  'Private challenge stamps: the period met (YYYY-MM, YYYY-E1..E4 or YYYY), the day it was met and when its owner saw it.';

-- ── Public lists of places ─────────────────────────────────────────────────
create table public.landmarks (
  id bigint generated always as identity primary key,
  list text not null
    constraint landmarks_list_check
    check (list in ('capital', 'wonder', 'ancient_wonder', 'postcard', 'world_cup')),
  site_key text not null
    constraint landmarks_site_key_check
    check (site_key ~ '^[a-z0-9_]{2,60}$'),
  name_es text not null
    constraint landmarks_name_es_check
    check (pg_catalog.length(pg_catalog.btrim(name_es)) between 1 and 120),
  name_en text not null
    constraint landmarks_name_en_check
    check (pg_catalog.length(pg_catalog.btrim(name_en)) between 1 and 120),
  lat double precision not null
    constraint landmarks_lat_check check (lat between -90 and 90),
  lng double precision not null
    constraint landmarks_lng_check check (lng between -180 and 180),
  radius_m integer not null
    constraint landmarks_radius_check check (radius_m between 50 and 50000),
  country_code text
    constraint landmarks_country_code_check check (country_code ~ '^[A-Z]{2}$'),
  -- A long site (the Great Wall) has one row per point, under one key.
  constraint landmarks_point_key unique (list, site_key, lat, lng)
);

comment on table public.landmarks is
  'Public lists place achievements count against: one row per point of a site; a photo within radius_m of a point is at the site. No account data.';

alter table public.landmarks enable row level security;

create policy landmarks_select on public.landmarks
  for select to authenticated
  using (true);

revoke all on table public.landmarks from anon, authenticated;
grant select (id, list, site_key, name_es, name_en, lat, lng, radius_m, country_code)
  on table public.landmarks to authenticated;
grant all on table public.landmarks to service_role; -- secret-scan: allow (Postgres role name in a grant, no value)

-- capital: 203 sites
insert into public.landmarks (list, site_key, name_es, name_en, lat, lng, radius_m, country_code) values
  ('capital', 'ad_andorra_la_vella', 'Andorra la Vieja', 'Andorra la Vella', 42.50722, 1.52222, 3100, 'AD'),
  ('capital', 'ae_abu_dhabi', 'Abu Dhabi', 'Abu Dhabi', 24.45111, 54.39694, 17600, 'AE'),
  ('capital', 'af_kabul', 'Kabul', 'Kabul', 34.53278, 69.16583, 9400, 'AF'),
  ('capital', 'ag_st_john_s', 'Saint John', 'St. John''s', 17.12111, -61.84472, 1800, 'AG'),
  ('capital', 'al_tirana', 'Tirana', 'Tirana', 41.32833, 19.81806, 3600, 'AL'),
  ('capital', 'am_yerevan', 'Ereván', 'Yerevan', 40.18139, 44.51444, 8500, 'AM'),
  ('capital', 'ao_luanda', 'Luanda', 'Luanda', -8.815, 13.23, 6000, 'AO'),
  ('capital', 'ar_buenos_aires', 'Buenos Aires', 'Buenos Aires', -34.59972, -58.38194, 8000, 'AR'),
  ('capital', 'at_vienna', 'Viena', 'Vienna', 48.20833, 16.3725, 11500, 'AT'),
  ('capital', 'au_canberra', 'Canberra', 'Canberra', -35.29306, 149.12694, 12300, 'AU'),
  ('capital', 'az_baku', 'Bakú', 'Baku', 40.36666, 49.83518, 20000, 'AZ'),
  ('capital', 'ba_sarajevo', 'Sarajevo', 'Sarajevo', 43.85639, 18.41306, 6700, 'BA'),
  ('capital', 'bb_bridgetown', 'Bridgetown', 'Bridgetown', 13.0975, -59.61667, 3500, 'BB'),
  ('capital', 'bd_dhaka', 'Daca', 'Dhaka', 23.72889, 90.39444, 10800, 'BD'),
  ('capital', 'be_brussels', 'Bruselas', 'Brussels', 50.84667, 4.35167, 3200, 'BE'),
  ('capital', 'bf_ouagadougou', 'Uagadugú', 'Ouagadougou', 12.36861, -1.5275, 8400, 'BF'),
  ('capital', 'bg_sofia', 'Sofía', 'Sofia', 42.69789, 23.32173, 12500, 'BG'),
  ('capital', 'bh_manama', 'Manama', 'Manama', 26.21667, 50.58333, 3100, 'BH'),
  ('capital', 'bi_gitega', 'Guitega', 'Gitega', -3.42833, 29.925, 2600, 'BI'),
  ('capital', 'bj_porto_novo', 'Porto Novo', 'Porto-Novo', 6.48333, 2.61667, 4100, 'BJ'),
  ('capital', 'bn_bandar_seri_begawan', 'Bandar Seri Begawan', 'Bandar Seri Begawan', 4.91667, 114.91667, 5700, 'BN'),
  ('capital', 'bo_la_paz', 'La Paz', 'La Paz', -16.49583, -68.13333, 7000, 'BO'),
  ('capital', 'bo_sucre', 'Sucre', 'Sucre', -19.0475, -65.26, 20000, 'BO'),
  ('capital', 'br_brasilia', 'Brasilia', 'Brasília', -15.79389, -47.88278, 20000, 'BR'),
  ('capital', 'bs_nassau', 'Nasáu', 'Nassau', 25.07806, -77.33861, 8100, 'BS'),
  ('capital', 'bt_thimphu', 'Timbu', 'Thimphu', 27.47135, 89.63367, 2900, 'BT'),
  ('capital', 'bw_gaborone', 'Gaborone', 'Gaborone', -24.65694, 25.90861, 7300, 'BW'),
  ('capital', 'by_minsk', 'Minsk', 'Minsk', 53.90225, 27.56184, 11400, 'BY'),
  ('capital', 'bz_belmopan', 'Belmopán', 'Belmopan', 17.25, -88.7675, 3200, 'BZ'),
  ('capital', 'ca_ottawa', 'Ottawa', 'Ottawa', 45.42472, -75.695, 20000, 'CA'),
  ('capital', 'cd_kinshasa', 'Kinsasa', 'Kinshasa', -4.32194, 15.31194, 20000, 'CD'),
  ('capital', 'cf_bangui', 'Bangui', 'Bangui', 4.37325, 18.56283, 4600, 'CF'),
  ('capital', 'cg_brazzaville', 'Brazzaville', 'Brazzaville', -4.26944, 15.27111, 13700, 'CG'),
  ('capital', 'ch_bern', 'Berna', 'Bern', 46.94798, 7.44743, 4100, 'CH'),
  ('capital', 'ci_yamoussoukro', 'Yamusukro', 'Yamoussoukro', 6.81611, -5.27417, 20000, 'CI'),
  ('capital', 'cl_santiago', 'Santiago de Chile', 'Santiago', -33.4375, -70.65, 16300, 'CL'),
  ('capital', 'cm_yaounde', 'Yaundé', 'Yaoundé', 3.85778, 11.51806, 7600, 'CM'),
  ('capital', 'cn_beijing', 'Pekín', 'Beijing', 39.90403, 116.40753, 20000, 'CN'),
  ('capital', 'co_bogota', 'Bogotá', 'Bogotá', 4.60971, -74.08175, 20000, 'CO'),
  ('capital', 'cr_san_jose', 'San José', 'San José', 9.93274, -84.07961, 3800, 'CR'),
  ('capital', 'cu_havana', 'La Habana', 'Havana', 23.13667, -82.35889, 15200, 'CU'),
  ('capital', 'cv_praia', 'Praia', 'Praia', 14.91772, -23.50916, 5700, 'CV'),
  ('capital', 'cy_nicosia', 'Nicosia', 'Nicosia', 35.1725, 33.365, 4000, 'CY'),
  ('capital', 'cz_prague', 'Praga', 'Prague', 50.0875, 14.42139, 12600, 'CZ'),
  ('capital', 'de_berlin', 'Berlín', 'Berlin', 52.51667, 13.38333, 16800, 'DE'),
  ('capital', 'dj_djibouti', 'Ciudad de Yibuti', 'Djibouti', 11.595, 43.14806, 8000, 'DJ'),
  ('capital', 'dm_roseau', 'Roseau', 'Roseau', 15.3, -61.38333, 1300, 'DM'),
  ('capital', 'do_santo_domingo', 'Santo Domingo', 'Santo Domingo', 18.4625, -69.93611, 20000, 'DO'),
  ('capital', 'dz_algiers', 'Argel', 'Algiers', 36.77639, 3.05861, 10700, 'DZ'),
  ('capital', 'ec_quito', 'Quito', 'Quito', -0.22, -78.5125, 10900, 'EC'),
  ('capital', 'ee_tallinn', 'Tallin', 'Tallinn', 59.43722, 24.745, 7100, 'EE'),
  ('capital', 'eg_cairo', 'El Cairo', 'Cairo', 30.04444, 31.23583, 13000, 'EG'),
  ('capital', 'er_asmara', 'Asmara', 'Asmara', 15.33333, 38.91667, 20000, 'ER'),
  ('capital', 'es_madrid', 'Madrid', 'Madrid', 40.41694, -3.70333, 13900, 'ES'),
  ('capital', 'et_addis_ababa', 'Adís Abeba', 'Addis Ababa', 9.03583, 38.7525, 13000, 'ET'),
  ('capital', 'fi_helsinki', 'Helsinki', 'Helsinki', 60.17083, 24.9375, 8300, 'FI'),
  ('capital', 'fj_suva', 'Suva', 'Suva', -18.12667, 178.44, 2900, 'FJ'),
  ('capital', 'fm_palikir', 'Palikir', 'Palikir', 6.91778, 158.185, 8000, 'FM'),
  ('capital', 'fr_paris', 'París', 'Paris', 48.85667, 2.35222, 5800, 'FR'),
  ('capital', 'ga_libreville', 'Libreville', 'Libreville', 0.40778, 9.44028, 7800, 'GA'),
  ('capital', 'gb_london', 'Londres', 'London', 51.50722, -0.1275, 20000, 'GB'),
  ('capital', 'gd_st_george_s', 'Saint George', 'St. George''s', 12.0525, -61.75306, 8000, 'GD'),
  ('capital', 'ge_tbilisi', 'Tiflis', 'Tbilisi', 41.7225, 44.7925, 15100, 'GE'),
  ('capital', 'gh_accra', 'Acra', 'Accra', 5.55602, -0.1969, 7400, 'GH'),
  ('capital', 'gm_banjul', 'Banjul', 'Banjul', 13.45306, -16.5775, 2000, 'GM'),
  ('capital', 'gn_conakry', 'Conakri', 'Conakry', 9.50917, -13.71222, 12000, 'GN'),
  ('capital', 'gq_ciudad_de_la_paz', 'Ciudad de la Paz', 'Ciudad de la Paz', 1.59167, 10.82222, 5100, 'GQ'),
  ('capital', 'gr_athens', 'Atenas', 'Athens', 37.98417, 23.72806, 3500, 'GR'),
  ('capital', 'gt_guatemala_city', 'Ciudad de Guatemala', 'Guatemala City', 14.64167, -90.51333, 14800, 'GT'),
  ('capital', 'gw_bissau', 'Bisáu', 'Bissau', 11.86, -15.58333, 5000, 'GW'),
  ('capital', 'gy_georgetown', 'Georgetown', 'Georgetown', 6.80583, -58.15083, 6900, 'GY'),
  ('capital', 'hn_tegucigalpa', 'Tegucigalpa', 'Tegucigalpa', 14.10578, -87.20471, 8000, 'HN'),
  ('capital', 'hr_zagreb', 'Zagreb', 'Zagreb', 45.81306, 15.97722, 12300, 'HR'),
  ('capital', 'ht_port_au_prince', 'Puerto Príncipe', 'Port-au-Prince', 18.54694, -72.34028, 3400, 'HT'),
  ('capital', 'hu_budapest', 'Budapest', 'Budapest', 47.49833, 19.04083, 12900, 'HU'),
  ('capital', 'id_jakarta', 'Yakarta', 'Jakarta', -6.17528, 106.82694, 14500, 'ID'),
  ('capital', 'ie_dublin', 'Dublín', 'Dublin', 53.34972, -6.26028, 6000, 'IE'),
  ('capital', 'il_jerusalem', 'Jerusalén', 'Jerusalem', 31.77668, 35.23416, 6300, 'IL'),
  ('capital', 'in_new_delhi', 'Nueva Delhi', 'New Delhi', 28.61389, 77.20889, 3700, 'IN'),
  ('capital', 'iq_baghdad', 'Bagdad', 'Baghdad', 33.31528, 44.36611, 14600, 'IQ'),
  ('capital', 'ir_tehran', 'Teherán', 'Tehran', 35.68889, 51.38972, 14800, 'IR'),
  ('capital', 'is_reykjavik', 'Reikiavik', 'Reykjavík', 64.1475, -21.935, 8800, 'IS'),
  ('capital', 'it_rome', 'Roma', 'Rome', 41.89306, 12.48278, 20000, 'IT'),
  ('capital', 'jm_kingston', 'Kingston', 'Kingston', 17.97139, -76.79306, 2600, 'JM'),
  ('capital', 'jo_amman', 'Amán', 'Amman', 31.95, 35.93333, 20000, 'JO'),
  ('capital', 'jp_tokyo', 'Tokio', 'Tokyo', 35.68944, 139.69167, 20000, 'JP'),
  ('capital', 'ke_nairobi', 'Nairobi', 'Nairobi', -1.28639, 36.81722, 14900, 'KE'),
  ('capital', 'kg_bishkek', 'Biskek', 'Bishkek', 42.86667, 74.56667, 6400, 'KG'),
  ('capital', 'kh_phnom_penh', 'Nom Pen', 'Phnom Penh', 11.56958, 104.92103, 14700, 'KH'),
  ('capital', 'ki_south_tarawa', 'Tarawa Sur', 'South Tarawa', 1.33333, 172.96667, 2200, 'KI'),
  ('capital', 'km_moroni', 'Moroni', 'Moroni', -11.70361, 43.25361, 3100, 'KM'),
  ('capital', 'kn_basseterre', 'Basseterre', 'Basseterre', 17.29833, -62.73417, 1400, 'KN'),
  ('capital', 'kp_pyongyang', 'Pionyang', 'Pyongyang', 39.01667, 125.7475, 20000, 'KP'),
  ('capital', 'kr_seoul', 'Seúl', 'Seoul', 37.56, 126.99, 13900, 'KR'),
  ('capital', 'kw_kuwait_city', 'Ciudad de Kuwait', 'Kuwait City', 29.375, 47.98, 8000, 'KW'),
  ('capital', 'kz_astana', 'Astaná', 'Astana', 51.13333, 71.43333, 15500, 'KZ'),
  ('capital', 'la_vientiane', 'Vientián', 'Vientiane', 17.98, 102.63, 20000, 'LA'),
  ('capital', 'lb_beirut', 'Beirut', 'Beirut', 33.88694, 35.51306, 2500, 'LB'),
  ('capital', 'lc_castries', 'Castries', 'Castries', 14.01083, -60.98944, 5000, 'LC'),
  ('capital', 'li_vaduz', 'Vaduz', 'Vaduz', 47.14056, 9.52222, 2300, 'LI'),
  ('capital', 'lk_colombo', 'Colombo', 'Colombo', 6.92667, 79.86056, 3400, 'LK'),
  ('capital', 'lk_sri_jayawardenepura_kotte', 'Sri Jayawardenapura Kotte', 'Sri Jayawardenepura Kotte', 6.9, 79.91639, 2300, 'LK'),
  ('capital', 'lr_monrovia', 'Monrovia', 'Monrovia', 6.31056, -10.80472, 7900, 'LR'),
  ('capital', 'ls_maseru', 'Maseru', 'Maseru', -29.31, 27.48, 6600, 'LS'),
  ('capital', 'lt_vilnius', 'Vilna', 'Vilnius', 54.68722, 25.28, 11300, 'LT'),
  ('capital', 'lu_luxembourg', 'Luxemburgo', 'Luxembourg', 49.61139, 6.13, 4000, 'LU'),
  ('capital', 'lv_riga', 'Riga', 'Riga', 56.9475, 24.10694, 9400, 'LV'),
  ('capital', 'ly_tripoli', 'Trípoli', 'Tripoli', 32.8875, 13.1875, 20000, 'LY'),
  ('capital', 'ma_rabat', 'Rabat', 'Rabat', 34.02111, -6.84139, 6100, 'MA'),
  ('capital', 'mc_monaco', 'Mónaco', 'Monaco', 43.73111, 7.42, 800, 'MC'),
  ('capital', 'md_chisinau', 'Chisináu', 'Chișinău', 47.02278, 28.83528, 6300, 'MD'),
  ('capital', 'me_podgorica', 'Podgorica', 'Podgorica', 42.44139, 19.26278, 19600, 'ME'),
  ('capital', 'mg_antananarivo', 'Antananarivo', 'Antananarivo', -18.91, 47.525, 5300, 'MG'),
  ('capital', 'mh_majuro', 'Majuro', 'Majuro', 7.0918, 171.3802, 1800, 'MH'),
  ('capital', 'mk_skopje', 'Skopie', 'Skopje', 41.99611, 21.43167, 13500, 'MK'),
  ('capital', 'ml_bamako', 'Bamako', 'Bamako', 12.64583, -7.99222, 8800, 'ML'),
  ('capital', 'mm_naypyidaw', 'Naipyidó', 'Naypyidaw', 19.7475, 96.115, 20000, 'MM'),
  ('capital', 'mn_ulaanbaatar', 'Ulán Bator', 'Ulaanbaatar', 47.92136, 106.90551, 20000, 'MN'),
  ('capital', 'mr_nouakchott', 'Nuakchot', 'Nouakchott', 18.08581, -15.9785, 17800, 'MR'),
  ('capital', 'mt_valletta', 'La Valeta', 'Valletta', 35.89778, 14.5125, 600, 'MT'),
  ('capital', 'mu_port_louis', 'Port Louis', 'Port Louis', -20.16194, 57.49889, 3900, 'MU'),
  ('capital', 'mv_male', 'Malé', 'Malé', 4.175, 73.50833, 1400, 'MV'),
  ('capital', 'mw_lilongwe', 'Lilongüe', 'Lilongwe', -13.98639, 33.76806, 15200, 'MW'),
  ('capital', 'mx_mexico_city', 'Ciudad de México', 'Mexico City', 19.35377, -99.13589, 20000, 'MX'),
  ('capital', 'my_kuala_lumpur', 'Kuala Lumpur', 'Kuala Lumpur', 3.14778, 101.69528, 8800, 'MY'),
  ('capital', 'mz_maputo', 'Maputo', 'Maputo', -25.96889, 32.57333, 10500, 'MZ'),
  ('capital', 'na_windhoek', 'Windhoek', 'Windhoek', -22.57, 17.08361, 20000, 'NA'),
  ('capital', 'ne_niamey', 'Niamey', 'Niamey', 13.515, 2.1175, 8700, 'NE'),
  ('capital', 'ng_abuja', 'Abuya', 'Abuja', 9.05556, 7.49139, 15100, 'NG'),
  ('capital', 'ni_managua', 'Managua', 'Managua', 12.15468, -86.27372, 8000, 'NI'),
  ('capital', 'nl_amsterdam', 'Ámsterdam', 'Amsterdam', 52.36667, 4.88333, 8300, 'NL'),
  ('capital', 'no_oslo', 'Oslo', 'Oslo', 59.91333, 10.73889, 2900, 'NO'),
  ('capital', 'np_kathmandu', 'Katmandú', 'Kathmandu', 27.71, 85.32, 4000, 'NP'),
  ('capital', 'nr_yaren_district', 'Yaren', 'Yaren District', -0.5477, 166.92087, 700, 'NR'),
  ('capital', 'nz_wellington', 'Wellington', 'Wellington', -41.28889, 174.77722, 11900, 'NZ'),
  ('capital', 'om_muscat', 'Mascate', 'Muscat', 23.61389, 58.59222, 20000, 'OM'),
  ('capital', 'pa_panama_city', 'Ciudad de Panamá', 'Panama City', 8.97111, -79.53472, 9400, 'PA'),
  ('capital', 'pe_lima', 'Lima', 'Lima', -12.06, -77.0375, 20000, 'PE'),
  ('capital', 'pg_port_moresby', 'Puerto Moresby', 'Port Moresby', -9.47889, 147.14944, 8700, 'PG'),
  ('capital', 'ph_manila', 'Manila', 'Manila', 14.59583, 120.97722, 2800, 'PH'),
  ('capital', 'pk_islamabad', 'Islamabad', 'Islamabad', 33.69889, 73.03694, 17000, 'PK'),
  ('capital', 'pl_warsaw', 'Varsovia', 'Warsaw', 52.23, 21.01111, 12800, 'PL'),
  ('capital', 'ps_east_jerusalem', 'Jerusalén Este', 'East Jerusalem', 31.78336, 35.23388, 8000, 'PS'),
  ('capital', 'ps_ramallah', 'Ramala', 'Ramallah', 31.89694, 35.20167, 2300, 'PS'),
  ('capital', 'pt_lisbon', 'Lisboa', 'Lisbon', 38.70804, -9.13902, 5600, 'PT'),
  ('capital', 'pw_ngerulmud', 'Ngerulmud', 'Ngerulmud', 7.50056, 134.62417, 8000, 'PW'),
  ('capital', 'py_asuncion', 'Asunción', 'Asunción', -25.28, -57.63444, 6100, 'PY'),
  ('capital', 'qa_doha', 'Doha', 'Doha', 25.28611, 51.52944, 6500, 'QA'),
  ('capital', 'ro_bucharest', 'Bucarest', 'Bucharest', 44.41336, 26.09778, 8500, 'RO'),
  ('capital', 'rs_belgrade', 'Belgrado', 'Belgrade', 44.81778, 20.45694, 10700, 'RS'),
  ('capital', 'ru_moscow', 'Moscú', 'Moscow', 55.75056, 37.6175, 20000, 'RU'),
  ('capital', 'rw_kigali', 'Kigali', 'Kigali', -1.9525, 30.115, 15200, 'RW'),
  ('capital', 'sa_riyadh', 'Riad', 'Riyadh', 24.63833, 46.715, 20000, 'SA'),
  ('capital', 'sb_honiara', 'Honiara', 'Honiara', -9.43333, 159.95, 2600, 'SB'),
  ('capital', 'sc_victoria', 'Victoria', 'Victoria', -4.62361, 55.45444, 2500, 'SC'),
  ('capital', 'sd_khartoum', 'Jartum', 'Khartoum', 15.60308, 32.52654, 20000, 'SD'),
  ('capital', 'se_stockholm', 'Estocolmo', 'Stockholm', 59.32944, 18.06861, 7700, 'SE'),
  ('capital', 'sg_singapore', 'Singapur', 'Singapore', 1.3, 103.8, 15100, 'SG'),
  ('capital', 'si_ljubljana', 'Liubliana', 'Ljubljana', 46.05139, 14.50611, 7200, 'SI'),
  ('capital', 'sk_bratislava', 'Bratislava', 'Bratislava', 48.1517, 17.10931, 10800, 'SK'),
  ('capital', 'sl_freetown', 'Freetown', 'Freetown', 8.48722, -13.23556, 10700, 'SL'),
  ('capital', 'sm_san_marino', 'San Marino', 'San Marino', 43.93201, 12.44845, 1500, 'SM'),
  ('capital', 'sn_dakar', 'Dakar', 'Dakar', 14.67256, -17.432, 5000, 'SN'),
  ('capital', 'so_mogadishu', 'Mogadiscio', 'Mogadishu', 2.03917, 45.34194, 5400, 'SO'),
  ('capital', 'sr_paramaribo', 'Paramaribo', 'Paramaribo', 5.86667, -55.16667, 7600, 'SR'),
  ('capital', 'ss_juba', 'Yuba', 'Juba', 4.85389, 31.5825, 4100, 'SS'),
  ('capital', 'st_sao_tome', 'Santo Tomé', 'São Tomé', 0.3375, 6.72833, 2300, 'ST'),
  ('capital', 'sv_san_salvador', 'San Salvador', 'San Salvador', 13.6976, -89.19116, 4800, 'SV'),
  ('capital', 'sy_damascus', 'Damasco', 'Damascus', 33.51306, 36.29194, 5400, 'SY'),
  ('capital', 'sz_lobamba', 'Lobamba', 'Lobamba', -26.44648, 31.20641, 8000, 'SZ'),
  ('capital', 'sz_mbabane', 'Mbabane', 'Mbabane', -26.31667, 31.13333, 6900, 'SZ'),
  ('capital', 'td_n_djamena', 'Yamena', 'N''Djamena', 12.11, 15.05, 5600, 'TD'),
  ('capital', 'tg_lome', 'Lomé', 'Lomé', 6.13, 1.21583, 5400, 'TG'),
  ('capital', 'th_bangkok', 'Bangkok', 'Bangkok', 13.75, 100.51667, 20000, 'TH'),
  ('capital', 'tj_dushanbe', 'Dusambé', 'Dushanbe', 38.57306, 68.78639, 6300, 'TJ'),
  ('capital', 'tl_dili', 'Dili', 'Dili', -8.55361, 125.57833, 7500, 'TL'),
  ('capital', 'tm_ashgabat', 'Asjabad', 'Ashgabat', 37.95, 58.38333, 15600, 'TM'),
  ('capital', 'tn_tunis', 'Túnez', 'Tunis', 36.80083, 10.18, 8200, 'TN'),
  ('capital', 'to_nukualofa', 'Nukualofa', 'Nukuʻalofa', -21.13434, -175.20181, 1900, 'TO'),
  ('capital', 'tr_ankara', 'Ankara', 'Ankara', 39.93576, 32.83869, 20000, 'TR'),
  ('capital', 'tt_port_of_spain', 'Puerto España', 'Port of Spain', 10.66667, -61.51667, 2000, 'TT'),
  ('capital', 'tv_funafuti', 'Funafuti', 'Funafuti', -8.50478, 179.11736, 900, 'TV'),
  ('capital', 'tw_taipei', 'Taipéi', 'Taipei', 25.0375, 121.5625, 9300, 'TW'),
  ('capital', 'tz_dodoma', 'Dodoma', 'Dodoma', -6.1835, 35.746, 20000, 'TZ'),
  ('capital', 'ua_kyiv', 'Kiev', 'Kyiv', 50.45, 30.52361, 16400, 'UA'),
  ('capital', 'ug_kampala', 'Kampala', 'Kampala', 0.31361, 32.58111, 7800, 'UG'),
  ('capital', 'us_washington_d_c', 'Washington D. C.', 'Washington, D.C.', 38.895, -77.03667, 8300, 'US'),
  ('capital', 'uy_montevideo', 'Montevideo', 'Montevideo', -34.90592, -56.19131, 15200, 'UY'),
  ('capital', 'uz_tashkent', 'Taskent', 'Tashkent', 41.31111, 69.27972, 10300, 'UZ'),
  ('capital', 'va_vatican_city', 'Ciudad del Vaticano', 'Vatican City', 41.904, 12.453, 600, 'VA'),
  ('capital', 'vc_kingstown', 'Kingstown', 'Kingstown', 13.15527, -61.22742, 1200, 'VC'),
  ('capital', 've_caracas', 'Caracas', 'Caracas', 10.50611, -66.91444, 15700, 'VE'),
  ('capital', 'vn_hanoi', 'Hanói', 'Hanoi', 21.0245, 105.84117, 20000, 'VN'),
  ('capital', 'vu_port_vila', 'Port Vila', 'Port Vila', -17.73333, 168.31667, 2700, 'VU'),
  ('capital', 'ws_apia', 'Apia', 'Apia', -13.83333, -171.83333, 6300, 'WS'),
  ('capital', 'xk_pristina', 'Pristina', 'Pristina', 42.66667, 21.16667, 13200, 'XK'),
  ('capital', 'ye_aden', 'Adén', 'Aden', 12.8, 45.03333, 15600, 'YE'),
  ('capital', 'ye_sanaa', 'Saná', 'Sanaa', 15.35, 44.2, 20000, 'YE'),
  ('capital', 'za_bloemfontein', 'Bloemfontein', 'Bloemfontein', -29.1, 26.21667, 8700, 'ZA'),
  ('capital', 'za_cape_town', 'Ciudad del Cabo', 'Cape Town', -33.92528, 18.42389, 20000, 'ZA'),
  ('capital', 'za_pretoria', 'Pretoria', 'Pretoria', -25.74639, 28.18806, 14800, 'ZA'),
  ('capital', 'zm_lusaka', 'Lusaka', 'Lusaka', -15.41667, 28.28333, 10700, 'ZM'),
  ('capital', 'zw_harare', 'Harare', 'Harare', -17.82917, 31.05222, 17500, 'ZW');

-- wonder: 7 sites
insert into public.landmarks (list, site_key, name_es, name_en, lat, lng, radius_m, country_code) values
  ('wonder', 'chichen_itza', 'Chichén Itzá', 'Chichen Itza', 20.68306, -88.56861, 1500, 'MX'),
  ('wonder', 'christ_the_redeemer', 'Cristo Redentor', 'Christ the Redeemer', -22.95192, -43.21046, 800, 'BR'),
  ('wonder', 'colosseum', 'Coliseo', 'Colosseum', 41.89028, 12.49222, 500, 'IT'),
  ('wonder', 'great_wall', 'Gran Muralla China', 'Great Wall of China', 39.8016, 98.215, 3000, 'CN'),
  ('wonder', 'great_wall', 'Gran Muralla China', 'Great Wall of China', 40.00916, 119.75357, 3000, 'CN'),
  ('wonder', 'great_wall', 'Gran Muralla China', 'Great Wall of China', 40.2894, 116.0682, 2000, 'CN'),
  ('wonder', 'great_wall', 'Gran Muralla China', 'Great Wall of China', 40.35428, 116.00649, 3000, 'CN'),
  ('wonder', 'great_wall', 'Gran Muralla China', 'Great Wall of China', 40.43139, 116.56444, 3000, 'CN'),
  ('wonder', 'great_wall', 'Gran Muralla China', 'Great Wall of China', 40.65914, 117.28176, 3000, 'CN'),
  ('wonder', 'great_wall', 'Gran Muralla China', 'Great Wall of China', 40.67877, 117.25084, 3000, 'CN'),
  ('wonder', 'machu_picchu', 'Machu Picchu', 'Machu Picchu', -13.16333, -72.54556, 1500, 'PE'),
  ('wonder', 'petra', 'Petra', 'Petra', 30.32889, 35.44028, 2500, 'JO'),
  ('wonder', 'taj_mahal', 'Taj Mahal', 'Taj Mahal', 27.175, 78.04194, 800, 'IN');

-- ancient_wonder: 7 sites
insert into public.landmarks (list, site_key, name_es, name_en, lat, lng, radius_m, country_code) values
  ('ancient_wonder', 'colossus_of_rhodes', 'Coloso de Rodas', 'Colossus of Rhodes', 36.45111, 28.22778, 1000, 'GR'),
  ('ancient_wonder', 'great_pyramid', 'Gran Pirámide de Guiza', 'Great Pyramid of Giza', 29.97915, 31.13422, 2000, 'EG'),
  ('ancient_wonder', 'hanging_gardens', 'Jardines Colgantes de Babilonia', 'Hanging Gardens of Babylon', 32.52291, 44.42415, 2000, 'IQ'),
  ('ancient_wonder', 'lighthouse_alexandria', 'Faro de Alejandría', 'Lighthouse of Alexandria', 31.21417, 29.885, 800, 'EG'),
  ('ancient_wonder', 'mausoleum_halicarnassus', 'Mausoleo de Halicarnaso', 'Mausoleum at Halicarnassus', 37.03794, 27.4241, 1000, 'TR'),
  ('ancient_wonder', 'statue_of_zeus', 'Estatua de Zeus en Olimpia', 'Statue of Zeus at Olympia', 37.63786, 21.63, 1500, 'GR'),
  ('ancient_wonder', 'temple_of_artemis', 'Templo de Artemisa en Éfeso', 'Temple of Artemis at Ephesus', 37.94972, 27.36389, 2500, 'TR');

-- postcard: 46 sites
insert into public.landmarks (list, site_key, name_es, name_en, lat, lng, radius_m, country_code) values
  ('postcard', 'acropolis', 'Acrópolis de Atenas', 'Acropolis of Athens', 37.97167, 23.72611, 600, 'GR'),
  ('postcard', 'alhambra', 'Alhambra', 'Alhambra', 37.17634, -3.58821, 600, 'ES'),
  ('postcard', 'angel_independencia', 'Ángel de la Independencia', 'Angel of Independence', 19.42694, -99.1675, 300, 'MX'),
  ('postcard', 'angkor_wat', 'Angkor Wat', 'Angkor Wat', 13.4125, 103.86667, 1500, 'KH'),
  ('postcard', 'arc_de_triomphe', 'Arco del Triunfo', 'Arc de Triomphe', 48.87378, 2.29504, 300, 'FR'),
  ('postcard', 'atomium', 'Atomium', 'Atomium', 50.895, 4.34139, 300, 'BE'),
  ('postcard', 'bellas_artes', 'Palacio de Bellas Artes', 'Palacio de Bellas Artes', 19.43528, -99.14139, 300, 'MX'),
  ('postcard', 'big_ben', 'Big Ben', 'Big Ben', 51.50067, -0.12457, 400, 'GB'),
  ('postcard', 'brandenburg_gate', 'Puerta de Brandeburgo', 'Brandenburg Gate', 52.51627, 13.37772, 300, 'DE'),
  ('postcard', 'burj_khalifa', 'Burj Khalifa', 'Burj Khalifa', 25.19722, 55.27417, 500, 'AE'),
  ('postcard', 'charles_bridge', 'Puente de Carlos', 'Charles Bridge', 50.08639, 14.41194, 300, 'CZ'),
  ('postcard', 'cn_tower', 'Torre CN', 'CN Tower', 43.64275, -79.38715, 400, 'CA'),
  ('postcard', 'eiffel_tower', 'Torre Eiffel', 'Eiffel Tower', 48.8583, 2.29448, 400, 'FR'),
  ('postcard', 'forbidden_city', 'Ciudad Prohibida', 'Forbidden City', 39.91583, 116.39083, 800, 'CN'),
  ('postcard', 'fushimi_inari', 'Fushimi Inari', 'Fushimi Inari-taisha', 34.9672, 135.77339, 800, 'JP'),
  ('postcard', 'gateway_arch', 'Gateway Arch', 'Gateway Arch', 38.62461, -90.18497, 500, 'US'),
  ('postcard', 'gateway_of_india', 'Puerta de la India', 'Gateway of India', 18.92184, 72.8347, 300, 'IN'),
  ('postcard', 'golden_gate_bridge', 'Puente Golden Gate', 'Golden Gate Bridge', 37.81972, -122.47861, 1500, 'US'),
  ('postcard', 'hagia_sophia', 'Santa Sofía', 'Hagia Sophia', 41.00833, 28.98, 400, 'TR'),
  ('postcard', 'hollywood_sign', 'Letrero de Hollywood', 'Hollywood Sign', 34.1341, -118.32169, 1500, 'US'),
  ('postcard', 'iguazu_falls', 'Cataratas del Iguazú', 'Iguazu Falls', -25.69528, -54.43667, 3000, 'AR'),
  ('postcard', 'leaning_tower', 'Torre de Pisa', 'Leaning Tower of Pisa', 43.72301, 10.39662, 300, 'IT'),
  ('postcard', 'little_mermaid', 'La Sirenita', 'The Little Mermaid', 55.69286, 12.59926, 200, 'DK'),
  ('postcard', 'louvre_pyramid', 'Pirámide del Louvre', 'Louvre Pyramid', 48.861, 2.33586, 300, 'FR'),
  ('postcard', 'marina_bay_sands', 'Marina Bay Sands', 'Marina Bay Sands', 1.2825, 103.86, 500, 'SG'),
  ('postcard', 'moai_tongariki', 'Ahu Tongariki', 'Ahu Tongariki', -27.12583, -109.27694, 500, 'CL'),
  ('postcard', 'mount_fuji', 'Monte Fuji', 'Mount Fuji', 35.36056, 138.7275, 8000, 'JP'),
  ('postcard', 'neuschwanstein', 'Neuschwanstein', 'Neuschwanstein Castle', 47.55749, 10.74944, 800, 'DE'),
  ('postcard', 'niagara_falls', 'Cataratas del Niágara', 'Niagara Falls', 43.08, -79.071, 2000, 'US'),
  ('postcard', 'obelisco_buenos_aires', 'Obelisco de Buenos Aires', 'Obelisco de Buenos Aires', -34.60376, -58.38162, 300, 'AR'),
  ('postcard', 'petronas_towers', 'Torres Petronas', 'Petronas Towers', 3.15778, 101.71167, 400, 'MY'),
  ('postcard', 'plaza_espana_sevilla', 'Plaza de España de Sevilla', 'Plaza de España, Seville', 37.37722, -5.98694, 400, 'ES'),
  ('postcard', 'rialto_bridge', 'Puente de Rialto', 'Rialto Bridge', 45.43801, 12.33564, 300, 'IT'),
  ('postcard', 'sagrada_familia', 'Sagrada Familia', 'Sagrada Família', 41.40361, 2.17444, 300, 'ES'),
  ('postcard', 'saint_basils', 'Catedral de San Basilio', 'Saint Basil''s Cathedral', 55.7525, 37.62306, 400, 'RU'),
  ('postcard', 'space_needle', 'Space Needle', 'Space Needle', 47.6204, -122.3491, 300, 'US'),
  ('postcard', 'statue_of_liberty', 'Estatua de la Libertad', 'Statue of Liberty', 40.68921, -74.04443, 600, 'US'),
  ('postcard', 'stonehenge', 'Stonehenge', 'Stonehenge', 51.17889, -1.82611, 600, 'GB'),
  ('postcard', 'sugarloaf', 'Pan de Azúcar', 'Sugarloaf Mountain', -22.94944, -43.15667, 800, 'BR'),
  ('postcard', 'sydney_opera_house', 'Ópera de Sídney', 'Sydney Opera House', -33.85706, 151.2149, 500, 'AU'),
  ('postcard', 'table_mountain', 'Montaña de la Mesa', 'Table Mountain', -33.96216, 18.41352, 3000, 'ZA'),
  ('postcard', 'teotihuacan', 'Teotihuacan', 'Teotihuacan', 19.6925, -98.84389, 2000, 'MX'),
  ('postcard', 'times_square', 'Times Square', 'Times Square', 40.7575, -73.98583, 300, 'US'),
  ('postcard', 'tower_bridge', 'Tower Bridge', 'Tower Bridge', 51.50556, -0.07528, 400, 'GB'),
  ('postcard', 'trevi_fountain', 'Fontana di Trevi', 'Trevi Fountain', 41.90093, 12.48331, 200, 'IT'),
  ('postcard', 'uluru', 'Uluru', 'Uluru', -25.345, 131.03611, 5000, 'AU');

-- world_cup: 42 sites
insert into public.landmarks (list, site_key, name_es, name_en, lat, lng, radius_m, country_code) values
  ('world_cup', 'arrowhead', 'Arrowhead Stadium', 'Arrowhead Stadium', 39.04889, -94.48389, 500, 'US'),
  ('world_cup', 'att_stadium', 'AT&T Stadium', 'AT&T Stadium', 32.74769, -97.09288, 500, 'US'),
  ('world_cup', 'azteca', 'Estadio Azteca', 'Estadio Azteca', 19.30306, -99.15056, 500, 'MX'),
  ('world_cup', 'bc_place', 'BC Place', 'BC Place', 49.27667, -123.11194, 500, 'CA'),
  ('world_cup', 'bernabeu', 'Estadio Santiago Bernabéu', 'Santiago Bernabéu Stadium', 40.45306, -3.68835, 500, 'ES'),
  ('world_cup', 'bmo_field', 'BMO Field', 'BMO Field', 43.63278, -79.41861, 500, 'CA'),
  ('world_cup', 'centenario', 'Estadio Centenario', 'Estadio Centenario', -34.89444, -56.15278, 500, 'UY'),
  ('world_cup', 'colombes', 'Estadio Yves-du-Manoir', 'Stade Yves-du-Manoir', 48.93145, 2.24961, 500, 'FR'),
  ('world_cup', 'estadio_akron', 'Estadio Akron', 'Estadio Akron', 20.68167, -103.46278, 500, 'MX'),
  ('world_cup', 'estadio_bbva', 'Estadio BBVA', 'Estadio BBVA', 25.67017, -100.2437, 500, 'MX'),
  ('world_cup', 'estadio_corregidora', 'Estadio Corregidora', 'Estadio Corregidora', 20.57778, -100.36639, 500, 'MX'),
  ('world_cup', 'estadio_cuauhtemoc', 'Estadio Cuauhtémoc', 'Estadio Cuauhtémoc', 19.07806, -98.16444, 500, 'MX'),
  ('world_cup', 'estadio_jalisco', 'Estadio Jalisco', 'Estadio Jalisco', 20.705, -103.32814, 500, 'MX'),
  ('world_cup', 'estadio_leon', 'Estadio León', 'Estadio León', 21.11554, -101.65774, 500, 'MX'),
  ('world_cup', 'estadio_nacional_chile', 'Estadio Nacional de Chile', 'Estadio Nacional de Chile', -33.46436, -70.61215, 500, 'CL'),
  ('world_cup', 'estadio_universitario', 'Estadio Universitario', 'Estadio Universitario', 25.72281, -100.31206, 500, 'MX'),
  ('world_cup', 'gillette', 'Gillette Stadium', 'Gillette Stadium', 42.09094, -71.26434, 500, 'US'),
  ('world_cup', 'hard_rock', 'Hard Rock Stadium', 'Hard Rock Stadium', 25.95806, -80.23889, 500, 'US'),
  ('world_cup', 'levis', 'Levi''s Stadium', 'Levi''s Stadium', 37.4034, -121.97, 500, 'US'),
  ('world_cup', 'lincoln_financial', 'Lincoln Financial Field', 'Lincoln Financial Field', 39.90089, -75.16776, 500, 'US'),
  ('world_cup', 'lumen_field', 'Lumen Field', 'Lumen Field', 47.59528, -122.33167, 500, 'US'),
  ('world_cup', 'lusail', 'Estadio de Lusail', 'Lusail Stadium', 25.42086, 51.49039, 500, 'QA'),
  ('world_cup', 'luzhniki', 'Estadio Luzhnikí', 'Luzhniki Stadium', 55.71583, 37.55361, 500, 'RU'),
  ('world_cup', 'maracana', 'Estadio Maracaná', 'Maracanã Stadium', -22.91222, -43.23028, 500, 'BR'),
  ('world_cup', 'mercedes_benz_atlanta', 'Mercedes-Benz Stadium', 'Mercedes-Benz Stadium', 33.75528, -84.40083, 500, 'US'),
  ('world_cup', 'metlife', 'MetLife Stadium', 'MetLife Stadium', 40.81361, -74.07444, 500, 'US'),
  ('world_cup', 'monumental', 'Estadio Monumental', 'Estadio Monumental', -34.5453, -58.4498, 500, 'AR'),
  ('world_cup', 'nemesio_diez', 'Estadio Nemesio Díez', 'Estadio Nemesio Díez', 19.28729, -99.66679, 500, 'MX'),
  ('world_cup', 'neza_86', 'Estadio Neza 86', 'Estadio Neza 86', 19.40583, -98.98694, 500, 'MX'),
  ('world_cup', 'nrg', 'NRG Stadium', 'NRG Stadium', 29.6847, -95.4107, 500, 'US'),
  ('world_cup', 'olimpico_universitario', 'Estadio Olímpico Universitario', 'Estadio Olímpico Universitario', 19.33193, -99.19211, 500, 'MX'),
  ('world_cup', 'olympiastadion_berlin', 'Estadio Olímpico de Berlín', 'Olympiastadion', 52.51472, 13.23944, 500, 'DE'),
  ('world_cup', 'olympiastadion_munich', 'Estadio Olímpico de Múnich', 'Olympiastadion Munich', 48.17306, 11.54667, 500, 'DE'),
  ('world_cup', 'rose_bowl', 'Rose Bowl', 'Rose Bowl', 34.16139, -118.1675, 500, 'US'),
  ('world_cup', 'soccer_city', 'Soccer City', 'FNB Stadium', -26.23481, 27.98238, 500, 'ZA'),
  ('world_cup', 'sofi', 'SoFi Stadium', 'SoFi Stadium', 33.9504, -118.338, 500, 'US'),
  ('world_cup', 'stade_de_france', 'Stade de France', 'Stade de France', 48.92444, 2.36, 500, 'FR'),
  ('world_cup', 'stadio_olimpico', 'Estadio Olímpico de Roma', 'Stadio Olimpico', 41.93389, 12.45472, 500, 'IT'),
  ('world_cup', 'tres_de_marzo', 'Estadio Tres de Marzo', 'Estadio Tres de Marzo', 20.69389, -103.41611, 500, 'MX'),
  ('world_cup', 'wankdorf', 'Stadion Wankdorf', 'Stadion Wankdorf', 46.96278, 7.465, 500, 'CH'),
  ('world_cup', 'wembley', 'Estadio de Wembley', 'Wembley Stadium', 51.55556, -0.27944, 500, 'GB'),
  ('world_cup', 'yokohama', 'Estadio Internacional de Yokohama', 'International Stadium Yokohama', 35.51004, 139.60625, 500, 'JP');

-- The four lists added to landmarks (world_heritage, archaeology, magic_town,
-- sacred) and landmarks_version(): the lists are there with sites known to
-- be in them, a photo at one temple is at one site only, signed-in accounts
-- read the version and nobody else, and the version changes when a row
-- does. Run inside BEGIN / ROLLBACK after film_inventory_helpers.sql, also
-- right after applying the migration. Synthetic accounts only.
create function pg_temp.dist_m(lat1 float8, lng1 float8, lat2 float8, lng2 float8)
returns float8 language sql immutable as $$
  select 2 * 6371000 * asin(least(1, sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2)
    + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2))))
$$;

create function pg_temp.sites_at(p_list text, p_lat float8, p_lng float8)
returns bigint language sql stable as $$
  select count(distinct site_key) from public.landmarks
  where list = p_list and pg_temp.dist_m(p_lat, p_lng, lat, lng) <= radius_m
$$;

do $$
declare
  a uuid; n bigint; v1 text; v2 text; t record;
begin
  a := pg_temp.inv_user('lmA');

  -- a) The lists, with sites known to be in them.
  perform pg_temp.como(a);
  select count(distinct site_key) into n from public.landmarks where list = 'world_heritage';
  assert n >= 1200, 'a) world_heritage: ' || n;
  select count(distinct site_key) into n from public.landmarks where list = 'archaeology';
  assert n >= 500, 'a) archaeology: ' || n;
  select count(distinct site_key) into n from public.landmarks where list = 'magic_town';
  assert n >= 170, 'a) magic_town: ' || n;
  select count(distinct site_key) into n from public.landmarks where list = 'sacred';
  assert n >= 5000, 'a) sacred: ' || n;
  assert pg_temp.sites_at('world_heritage', 19.6925, -98.8438) = 1, 'a) Teotihuacan en patrimonio';
  assert pg_temp.sites_at('archaeology', 19.6925, -98.8438) = 1, 'a) Teotihuacan en arqueología';
  assert pg_temp.sites_at('archaeology', 19.4352, -99.1313) = 1, 'a) Templo Mayor en arqueología';
  assert pg_temp.sites_at('magic_town', 18.5560, -99.6050) = 1, 'a) Taxco';
  assert pg_temp.sites_at('sacred', 21.4225, 39.8262) = 1, 'a) La Meca';
  assert pg_temp.sites_at('sacred', 41.4036, 2.1744) >= 1, 'a) Sagrada Familia';
  assert pg_temp.sites_at('sacred', 50.9413, 6.9583) >= 1, 'a) Catedral de Colonia';

  -- b) Jerusalem: the Western Wall and the Al-Aqsa compound are one site each.
  assert pg_temp.sites_at('sacred', 31.77695, 35.23425) = 1, 'b) Muro de los Lamentos';
  assert pg_temp.sites_at('sacred', 31.77806, 35.23528) = 1, 'b) Cúpula de la Roca';
  assert pg_temp.sites_at('sacred', 31.77611, 35.23583) = 1, 'b) Al-Aqsa';

  -- c) A photo on any temple's own point is at that temple only.
  for t in select site_key, lat, lng from public.landmarks
           where list = 'sacred' and site_key !~ '^sac_q[0-9]+$' loop
    assert pg_temp.sites_at('sacred', t.lat, t.lng) = 1, 'c) se encima: ' || t.site_key;
  end loop;

  -- d) The version: signed-in accounts read it, it is stable, and it changes with a row.
  v1 := public.landmarks_version();
  assert v1 ~ '^[0-9a-f]{32}$', 'd) versión: ' || coalesce(v1, 'null');
  assert public.landmarks_version() = v1, 'd) la versión no es estable';
  perform pg_temp.como(null);
  perform pg_temp.espera_error('select public.landmarks_version()', '42501');
  perform pg_temp.yo();
  update public.landmarks set radius_m = radius_m + 1
  where id = (select min(id) from public.landmarks where list = 'magic_town');
  perform pg_temp.como(a);
  v2 := public.landmarks_version();
  assert v2 <> v1, 'd) la versión no cambió con el renglón';
  perform pg_temp.yo();
  update public.landmarks set radius_m = radius_m - 1
  where id = (select min(id) from public.landmarks where list = 'magic_town');
  perform pg_temp.como(a);
  assert public.landmarks_version() = v1, 'd) la versión no volvió';

  -- e) Nobody writes the lists through the API, and the list names are closed.
  perform pg_temp.espera_error(
    'insert into public.landmarks (list, site_key, name_es, name_en, lat, lng, radius_m) values (''sacred'', ''mine'', ''x'', ''x'', 0, 0, 100)',
    '42501');
  perform pg_temp.yo();
  perform pg_temp.espera_error(
    'insert into public.landmarks (list, site_key, name_es, name_en, lat, lng, radius_m) values (''church'', ''mine'', ''x'', ''x'', 0, 0, 100)',
    '23514');

  raise notice 'PRUEBA OK';
end $$;

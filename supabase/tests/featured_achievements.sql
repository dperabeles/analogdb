-- Featured achievements: up to three ids in the owner's private profile
-- preferences, read and written only by that account. Run inside
-- BEGIN / ROLLBACK after film_inventory_helpers.sql, also immediately after
-- applying the migration. Synthetic accounts only.
do $$
declare
  a uuid; b uuid;
  n int;
  v text[];
begin
  a := pg_temp.inv_user('faa');
  b := pg_temp.inv_user('fab');

  -- a) A stores two featured pieces and reads them back.
  perform pg_temp.como(a);
  insert into public.profile_preferences (user_id, featured_achievements)
  values (a, '{films,ghost}')
  on conflict (user_id) do update set featured_achievements = excluded.featured_achievements;
  select featured_achievements into v from public.profile_preferences;
  assert v = '{films,ghost}', 'a) A lee ' || coalesce(v::text, 'null');

  -- c) More than three is refused.
  perform pg_temp.espera_error(
    'update public.profile_preferences set featured_achievements = ''{films,frames,ghost,bonus}''',
    '23514');
  -- d) Ids outside the catalogue's shape are refused.
  perform pg_temp.espera_error(
    'update public.profile_preferences set featured_achievements = ''{Films}''', '23514');
  perform pg_temp.espera_error(
    'update public.profile_preferences set featured_achievements = ''{"two words"}''', '23514');
  -- e) The same id twice is refused.
  perform pg_temp.espera_error(
    'update public.profile_preferences set featured_achievements = ''{films,films}''', '23514');
  -- f) Null is refused; an element null too.
  perform pg_temp.espera_error(
    'update public.profile_preferences set featured_achievements = null', '23502');
  perform pg_temp.espera_error(
    'update public.profile_preferences set featured_achievements = ''{films,NULL}''', '23514');

  -- h) An empty list is the default and is allowed.
  update public.profile_preferences set featured_achievements = '{}';
  update public.profile_preferences set featured_achievements = '{films,ghost}';

  -- b) B reads none of A's preferences and cannot change them.
  perform pg_temp.como(b);
  select count(*) into n from public.profile_preferences where user_id = a;
  assert n = 0, 'b) B ve ' || n || ' filas de A';
  update public.profile_preferences set featured_achievements = '{frames}' where user_id = a;
  get diagnostics n = row_count;
  assert n = 0, 'b) B cambió ' || n || ' filas de A';

  -- g) No session reads nothing.
  perform pg_temp.como(null);
  perform pg_temp.espera_error(
    'select featured_achievements from public.profile_preferences', '42501');

  perform pg_temp.como(a);
  select featured_achievements into v from public.profile_preferences;
  assert v = '{films,ghost}', 'b) lo de A cambió a ' || coalesce(v::text, 'null');
  perform pg_temp.yo();
end $$;

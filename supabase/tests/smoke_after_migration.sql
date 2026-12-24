-- Smoke test to run after EVERY migration, first in staging and then in
-- production, inside a transaction that ends in RAISE (nothing stays).
-- It does what an ordinary account does from the app and the web, by direct
-- table writes and not through security definer RPCs: on 2026-11-11 a
-- trigger without permission broke creating a roll for ~40 minutes because
-- every rehearsal went through RPCs (ANA-191).
--
-- Expected: RESULTADO: OK. Anything else names the step that failed.
set local lock_timeout = '5s';
set local statement_timeout = '120s';
create temp table zz_ids on commit drop as
select gen_random_uuid() a, gen_random_uuid() b;
grant select on zz_ids to authenticated;
do $$
declare z record;
begin
  select * into z from zz_ids;
  insert into auth.users (id, email, raw_user_meta_data, aud, role)
  select u, 'zz-'||u||'@example.invalid', jsonb_build_object('username','zz'||substr(replace(u::text,'-',''),1,12)), 'authenticated','authenticated'
    from unnest(array[z.a, z.b]) u;
  update public.profiles set status = 'approved' where user_id in (z.a, z.b);
  -- Writing frames requires Pro: A has it, B has none (whatever the gift).
  insert into app_private.pro_entitlements (user_id, source) values (z.a, 'beta')
    on conflict (user_id) where source = 'beta' do update set revoked_at = null;
  delete from app_private.pro_entitlements where user_id = z.b;
end $$;
do $$
declare z record; f bigint; r bigint; res text := ''; n int;
begin
  select * into z from zz_ids;
  -- An ordinary approved account, as the app and the web are.
  perform set_config('request.jwt.claims', json_build_object('sub', z.a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';

  begin
    f := public.ensure_film_stock('ZZ Smoke', 'Prueba 200');
  exception when others then res := res || 'film: ' || sqlerrm || '; ';
  end;

  -- Create, as the web and the offline outbox do: a plain insert.
  begin
    insert into public.rolls (code, owner_user_id, film_stock_id, exp_count, exp_taken, status)
      values ('ZZ-SMOKE', z.a, f, 36, 0, 'In Camera') returning id into r;
  exception when others then res := res || 'crear rollo: ' || sqlerrm || '; ';
  end;

  if r is not null then
    -- Edit: the +1 count, notes and status.
    begin
      update public.rolls set exp_taken = 1, notes = 'smoke' where id = r;
      update public.rolls set status = 'To Develop' where id = r;
    exception when others then res := res || 'editar rollo: ' || sqlerrm || '; ';
    end;
    -- A frame.
    begin
      insert into public.roll_exposures (roll_id, frame_number, apertura) values (r, 1, 'f/8');
    exception when others then res := res || 'fotograma: ' || sqlerrm || '; ';
    end;
    -- A frame's location with its country, by a plain write as the outbox
    -- does; removing the location without naming the country (older builds)
    -- clears it. A place picked with its Apple category shows it in
    -- rolls_flat."PLACES".
    begin
      update public.roll_exposures
         set location_lat = 20.21167, location_lng = -87.46583, location_source = 'map',
             location_at = now(), location_country_code = 'MX'
       where roll_id = r and frame_number = 1;
      if (select location_country_code from public.roll_exposures where roll_id = r and frame_number = 1)
         is distinct from 'MX' then
        res := res || 'país del fotograma no se guardó; ';
      end if;
      update public.roll_exposures
         set location_lat = null, location_lng = null, location_source = null, location_at = null
       where roll_id = r and frame_number = 1;
      if (select location_country_code from public.roll_exposures where roll_id = r and frame_number = 1)
         is not null then
        res := res || 'el país sobrevivió a la ubicación; ';
      end if;
      update public.rolls
         set place_ids = array[public.place_from_map(p_lang => 'es', p_name => 'ZZ Playa',
               p_area => null, p_lat => 20.2, p_lng => -87.4, p_country_code => 'MX',
               p_apple_id => 'zz-smoke-apple', p_category => 'beach')]
       where id = r;
      if (select "PLACES" -> 0 ->> 'category' from public.rolls_flat where id = r)
         is distinct from 'beach' then
        res := res || 'PLACES sin categoría; ';
      end if;
    exception when others then res := res || 'categoría y país: ' || sqlerrm || '; ';
    end;
    -- What the web and the app read: the flat view, by the "#" code.
    begin
      select count(*) into n from public.rolls_flat where "#" = 'ZZ-SMOKE';
      if n <> 1 then res := res || 'rolls_flat ve ' || n || ' filas; '; end if;
    exception when others then res := res || 'leer rolls_flat: ' || sqlerrm || '; ';
    end;
    -- Stage dates: taking the film to the lab records the day.
    begin
      update public.rolls set status = 'In Development' where id = r;
      if (select "IN LAB" from public.rolls_flat where id = r) is null then
        res := res || 'sin fecha de En lab; ';
      end if;
      if not exists (select 1 from pg_class
                      where oid = 'public.rolls_flat'::regclass
                        and 'security_invoker=true' = any (reloptions)) then
        res := res || 'rolls_flat sin security_invoker; ';
      end if;
    exception when others then res := res || 'fechas de estado: ' || sqlerrm || '; ';
    end;
  end if;

  execute 'reset role';
  -- Without Pro, a frame is refused.
  perform set_config('request.jwt.claims', json_build_object('sub', z.b, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  declare rb bigint;
  begin
    insert into public.rolls (owner_user_id, code, client_uuid, status)
      values (z.b, 'ZZ-SMOKE-B', gen_random_uuid(), 'In Camera') returning id into rb;
    begin
      insert into public.roll_exposures (roll_id, frame_number, apertura) values (rb, 1, 'f/8');
      res := res || 'fotograma sin Pro aceptado; ';
    exception when insufficient_privilege then null;
    end;
    delete from public.rolls where id = rb;
  exception when others then res := res || 'cuenta sin Pro: ' || sqlerrm || '; ';
  end;
  execute 'reset role';
  -- Another account sees none of it.
  perform set_config('request.jwt.claims', json_build_object('sub', z.b, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.rolls_flat where "#" = 'ZZ-SMOKE';
  if n <> 0 then res := res || 'otra cuenta ve el rollo; '; end if;
  execute 'reset role';

  -- Earned achievement ranks: private, with RLS, closed to anon, and the
  -- owner can read its own (none here).
  begin
    if not exists (select 1 from pg_class
                    where oid = 'public.achievement_ranks'::regclass and relrowsecurity) then
      res := res || 'achievement_ranks sin RLS; ';
    end if;
    if has_table_privilege('anon', 'public.achievement_ranks', 'select') then
      res := res || 'anon lee achievement_ranks; ';
    end if;
    if not exists (select 1 from app_private.feature_flags where feature = 'achievements') then
      res := res || 'sin bandera achievements; ';
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', z.a, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    select count(*) into n from public.achievement_ranks;
    if n <> 0 then res := res || 'achievement_ranks ve ' || n || ' filas; '; end if;
    execute 'reset role';
  exception when others then res := res || 'logros: ' || sqlerrm || '; ';
  end;

  -- Featured achievements: a private preference with an empty default; the
  -- owner writes its own and anon reads none of it.
  begin
    if has_column_privilege('anon', 'public.profile_preferences', 'featured_achievements', 'select') then
      res := res || 'anon lee featured_achievements; ';
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', z.a, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    insert into public.profile_preferences (user_id) values (z.a)
    on conflict (user_id) do nothing;
    if (select featured_achievements from public.profile_preferences where user_id = z.a) is distinct from '{}'::text[] then
      res := res || 'featured_achievements no empieza vacío; ';
    end if;
    update public.profile_preferences set featured_achievements = '{films}' where user_id = z.a;
    execute 'reset role';
  exception when others then res := res || 'destacados: ' || sqlerrm || '; ';
  end;

  -- Challenges: the three tables have RLS and are closed to anon, the owner
  -- reads its own (none here), the catalogue knows its ids and rolls_flat
  -- keeps security_invoker with "PROCESS".
  begin
    if exists (select 1 from pg_class
                where oid in ('public.challenge_months'::regclass, 'public.challenge_enrollments'::regclass,
                              'public.challenge_stamps'::regclass) and not relrowsecurity) then
      res := res || 'retos sin RLS; ';
    end if;
    if exists (select 1 from pg_class
                where oid in ('public.challenge_periods'::regclass, 'public.challenge_period_enrollments'::regclass)
                  and not relrowsecurity) then
      res := res || 'retos de temporada sin RLS; ';
    end if;
    if has_table_privilege('anon', 'public.challenge_periods', 'select')
       or has_table_privilege('anon', 'public.challenge_period_enrollments', 'select') then
      res := res || 'anon lee retos de temporada; ';
    end if;
    if exists (select 1 from public.challenge_stamps s
                where app_private.challenge_kind(s.challenge_id) in ('season', 'annual')
                  and not exists (select 1 from public.challenge_period_enrollments e
                                   where e.user_id = s.user_id and e.challenge_id = s.challenge_id
                                     and e.period = s.period)) then
      res := res || 'sellos de temporada o anuales sin inscripción; ';
    end if;
    if has_table_privilege('anon', 'public.challenge_enrollments', 'select')
       or has_table_privilege('anon', 'public.challenge_stamps', 'select')
       or has_table_privilege('anon', 'public.challenge_months', 'select') then
      res := res || 'anon lee retos; ';
    end if;
    if app_private.challenge_kind('navidad') is distinct from 'dated'
       or app_private.challenge_kind('twelve_months') is distinct from 'annual'
       or app_private.challenge_kind('us_thanksgiving') is distinct from 'country' then
      res := res || 'catálogo de retos incompleto; ';
    end if;
    if exists (select 1 from public.challenge_stamps s
                where app_private.challenge_kind(s.challenge_id) = 'country'
                  and (s.period < '2027-01'
                       or substring(s.period from 6 for 2)::integer
                          <> app_private.challenge_fixed_month(s.challenge_id))) then
      res := res || 'sellos de país fuera de su mes; ';
    end if;
    if not exists (select 1 from pg_class where oid = 'public.rolls_flat'::regclass
                    and array_to_string(reloptions, ',') like '%security_invoker=true%') then
      res := res || 'rolls_flat sin security_invoker; ';
    end if;
    if not exists (select 1 from information_schema.columns where table_schema = 'public'
                    and table_name = 'rolls_flat' and column_name = 'PROCESS') then
      res := res || 'rolls_flat sin PROCESS; ';
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', z.a, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    select count(*) into n from public.challenge_enrollments;
    if n <> 0 then res := res || 'challenge_enrollments ve ' || n || ' filas; '; end if;
    select count(*) into n from public.challenge_stamps;
    if n <> 0 then res := res || 'challenge_stamps ve ' || n || ' filas; '; end if;
    select count(*) into n from public.challenge_period_enrollments;
    if n <> 0 then res := res || 'challenge_period_enrollments ve ' || n || ' filas; '; end if;
    execute 'reset role';
  exception when others then res := res || 'retos: ' || sqlerrm || '; ';
  end;

  -- Season challenges and the public lists of places: the catalogue knows
  -- the new kinds, landmarks has RLS, anon reads none of it and a signed-in
  -- account reads the lists.
  begin
    if app_private.challenge_kind('season_films') is distinct from 'season'
       or app_private.challenge_fixed_month('equinox_march') is distinct from 3 then
      res := res || 'catálogo de retos sin la segunda tanda; ';
    end if;
    if not (select relrowsecurity from pg_class where oid = 'public.landmarks'::regclass) then
      res := res || 'landmarks sin RLS; ';
    end if;
    if has_table_privilege('anon', 'public.landmarks', 'select') then
      res := res || 'anon lee landmarks; ';
    end if;
    if has_table_privilege('authenticated', 'public.landmarks', 'insert')
       or has_table_privilege('authenticated', 'public.landmarks', 'update')
       or has_table_privilege('authenticated', 'public.landmarks', 'delete') then
      res := res || 'authenticated escribe landmarks; ';
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', z.a, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    select count(*) into n from public.landmarks;
    if n = 0 then res := res || 'landmarks vacía para una cuenta; '; end if;
    execute 'reset role';
  exception when others then res := res || 'lugares: ' || sqlerrm || '; ';
  end;

  -- The four larger lists and the version the app checks before downloading
  -- them: a signed-in account reads both, anon reads neither.
  begin
    if has_function_privilege('anon', 'public.landmarks_version()', 'execute') then
      res := res || 'anon lee la versión de landmarks; ';
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', z.a, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    if coalesce(public.landmarks_version(), '') !~ '^[0-9a-f]{32}$' then
      res := res || 'versión de landmarks ilegible; ';
    end if;
    select count(distinct list) into n from public.landmarks
    where list in ('world_heritage', 'archaeology', 'magic_town', 'sacred');
    if n <> 4 then res := res || 'landmarks con ' || n || ' de las 4 listas nuevas; '; end if;
    execute 'reset role';
  exception when others then res := res || 'listas grandes: ' || sqlerrm || '; ';
  end;

  -- Editable name: only the save function writes display_name. anon cannot
  -- call it, and an account cannot update any name directly, its own or not.
  begin
    if has_function_privilege('anon', 'public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text)', 'execute') then
      res := res || 'anon guarda el perfil; ';
    end if;
    if not has_column_privilege('analog_profile_identity_executor', 'public.profiles', 'display_name', 'update') then
      res := res || 'la función no puede guardar el nombre; ';
    end if;
    perform set_config('request.jwt.claims', json_build_object('sub', z.a, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    begin
      update public.profiles set display_name = 'ZZ Directo' where user_id in (z.a, z.b);
      res := res || 'una cuenta cambia el nombre directo; ';
    exception when insufficient_privilege then null;
    end;
    execute 'reset role';
  exception when others then res := res || 'nombre: ' || sqlerrm || '; ';
  end;

  -- Delete, with its frame (the cascade must pass the mass-delete brake).
  perform set_config('request.jwt.claims', json_build_object('sub', z.a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  if r is not null then
    begin
      delete from public.rolls where id = r;
      if exists (select 1 from public.rolls where id = r) then res := res || 'el rollo sigue; '; end if;
    exception when others then res := res || 'borrar rollo: ' || sqlerrm || '; ';
    end;
  end if;
  execute 'reset role';

  raise exception 'RESULTADO: %', case when res = '' then 'OK' else res end;
end $$;

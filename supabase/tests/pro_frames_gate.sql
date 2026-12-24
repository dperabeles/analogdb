-- Writing frames requires Pro; reading and deleting them do not. Each account
-- still sees and touches only its own rolls. Run inside BEGIN / ROLLBACK,
-- also right after the migration. Synthetic accounts only (@pro-test.invalid).
-- Expected: RESULTADO: OK.
set local lock_timeout = '5s';

create function pg_temp.cuenta(p_tag text) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, raw_user_meta_data, aud, role)
  values (v, 'pro-' || p_tag || '-' || substr(v::text, 1, 8) || '@pro-test.invalid',
          jsonb_build_object('username', 'pro' || substr(replace(v::text, '-', ''), 1, 12)),
          'authenticated', 'authenticated');
  update public.profiles set status = 'approved' where user_id = v;
  return v;
end $$;

create function pg_temp.como(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $$;

create temp table zz_pro on commit drop as select null::uuid p, null::uuid n, null::bigint rp, null::bigint rn;
grant select, update on zz_pro to authenticated;

do $$
declare p uuid; n uuid; rp bigint; rn bigint;
begin
  update app_private.pro_settings set beta_gift_open = false;
  p := pg_temp.cuenta('p');
  n := pg_temp.cuenta('n');
  insert into app_private.pro_entitlements (user_id, source) values (p, 'beta');

  perform pg_temp.como(p);
  insert into public.rolls (owner_user_id, code, client_uuid, status)
    values (p, 'ZZ-PRO-P', gen_random_uuid(), 'In Camera') returning id into rp;
  execute 'reset role';
  perform pg_temp.como(n);
  insert into public.rolls (owner_user_id, code, client_uuid, status)
    values (n, 'ZZ-PRO-N', gen_random_uuid(), 'In Camera') returning id into rn;
  execute 'reset role';

  -- N's frame from before (written as postgres, as if from the time before Pro).
  insert into public.roll_exposures (roll_id, frame_number, apertura) values (rn, 1, 'f/8');
  insert into zz_pro values (p, n, rp, rn);
end $$;

do $$
declare z record; c int; ok boolean;
begin
  select * into z from zz_pro where p is not null;

  -- P, with Pro: insert, update, upsert.
  perform pg_temp.como(z.p);
  if not public.current_user_has_pro() then raise exception 'P: current_user_has_pro is false'; end if;
  insert into public.roll_exposures (roll_id, frame_number, apertura) values (z.rp, 1, 'f/2');
  update public.roll_exposures set apertura = 'f/4' where roll_id = z.rp and frame_number = 1;
  get diagnostics c = row_count;
  if c <> 1 then raise exception 'P update changed % rows', c; end if;
  insert into public.roll_exposures (roll_id, frame_number, apertura) values (z.rp, 1, 'f/5.6')
    on conflict (roll_id, frame_number) do update set apertura = excluded.apertura;
  -- P cannot see N's frames.
  select count(*) into c from public.roll_exposures where roll_id = z.rn;
  if c <> 0 then raise exception 'P sees % of N''s frames', c; end if;
  execute 'reset role';

  -- N, without Pro.
  perform pg_temp.como(z.n);
  if public.current_user_has_pro() then raise exception 'N: current_user_has_pro is true'; end if;
  select count(*) into c from public.roll_exposures where roll_id = z.rn;
  if c <> 1 then raise exception 'N sees % of its own frames', c; end if;
  begin
    insert into public.roll_exposures (roll_id, frame_number, apertura) values (z.rn, 2, 'f/8');
    raise exception 'N inserted a frame';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.roll_exposures (roll_id, frame_number, apertura) values (z.rn, 1, 'f/11')
      on conflict (roll_id, frame_number) do update set apertura = excluded.apertura;
    raise exception 'N upserted a frame';
  exception when insufficient_privilege then null;
  end;
  -- An update without Pro matches no row (the policy hides it from UPDATE).
  update public.roll_exposures set apertura = 'f/16' where roll_id = z.rn and frame_number = 1;
  get diagnostics c = row_count;
  if c <> 0 then raise exception 'N updated % frames', c; end if;
  begin
    insert into public.roll_exposures (roll_id, frame_number, apertura) values (z.rp, 9, 'f/8');
    raise exception 'N inserted on P''s roll';
  exception when insufficient_privilege then null;
  end;
  -- N can delete its own frame.
  delete from public.roll_exposures where roll_id = z.rn and frame_number = 1;
  get diagnostics c = row_count;
  if c <> 1 then raise exception 'N delete changed % rows', c; end if;
  execute 'reset role';

  select apertura = 'f/8' into ok from public.roll_exposures where roll_id = z.rn and frame_number = 1;
  if ok is not null then raise exception 'N''s frame is still there'; end if;

  -- Deleting P's roll still deletes its frames.
  perform pg_temp.como(z.p);
  delete from public.rolls where id = z.rp;
  execute 'reset role';
  select count(*) into c from public.roll_exposures where roll_id = z.rp;
  if c <> 0 then raise exception 'P''s roll left % frames', c; end if;

  raise exception 'RESULTADO: OK';
end $$;

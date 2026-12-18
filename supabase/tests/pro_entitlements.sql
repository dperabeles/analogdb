-- Pro entitlements: the beta gift for every approved account, the gift on
-- approval while it is open, what my_features() tells each account, and that
-- no account can read the table or ask about another account.
-- Run inside BEGIN / ROLLBACK, also immediately after applying the migration.
-- Synthetic accounts only (@pro-test.invalid).
-- Expected: RESULTADO: OK.

create function pg_temp.cuenta(p_tag text) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, raw_user_meta_data, aud, role)
  values (v, 'pro-' || p_tag || '-' || substr(v::text, 1, 8) || '@pro-test.invalid',
          jsonb_build_object('username', 'pro' || substr(replace(v::text, '-', ''), 1, 12)),
          'authenticated', 'authenticated');
  return v;
end $$;

create function pg_temp.como(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $$;

do $$
declare
  a uuid; c uuid; d uuid; e uuid; p uuid;
  n int; m int; f text[]; ok boolean;
begin
  -- The backfill: one beta row per approved account, none for the others.
  select count(*) into n from app_private.pro_entitlements where source = 'beta';
  select count(*) into m from public.profiles where status = 'approved';
  if n <> m then raise exception 'backfill: % beta rows for % approved accounts', n, m; end if;

  -- Approving an account while the gift is open gives it a beta row.
  a := pg_temp.cuenta('a');
  update public.profiles set status = 'approved' where user_id = a;
  select count(*) into n from app_private.pro_entitlements where user_id = a and source = 'beta';
  if n <> 1 then raise exception 'approval: % beta rows for A', n; end if;

  -- Approving it again (any status update) does not add a second row.
  update public.profiles set status = 'approved' where user_id = a;
  select count(*) into n from app_private.pro_entitlements where user_id = a;
  if n <> 1 then raise exception 'second approval: % rows for A', n; end if;

  -- With the gift closed, a newly approved account gets nothing.
  update app_private.pro_settings set beta_gift_open = false;
  c := pg_temp.cuenta('c');
  update public.profiles set status = 'approved' where user_id = c;
  select count(*) into n from app_private.pro_entitlements where user_id = c;
  if n <> 0 then raise exception 'closed gift: % rows for C', n; end if;
  update app_private.pro_settings set beta_gift_open = true;

  -- A pending account with a row has no Pro.
  -- (Accounts are born approved; this one is moved back to pending.)
  p := pg_temp.cuenta('p');
  update public.profiles set status = 'pending' where user_id = p;
  select count(*) into n from app_private.pro_entitlements where user_id = p and revoked_at is null;
  if n <> 1 then raise exception 'pending setup: % rows for P', n; end if;
  if app_private.has_pro(p) then raise exception 'pending account has Pro'; end if;
  if not app_private.has_pro(a) then raise exception 'A has no Pro'; end if;
  if app_private.has_pro(c) then raise exception 'C has Pro'; end if;

  -- What each account is told.
  perform pg_temp.como(a);
  f := public.my_features();
  if not ('pro' = any(f)) then raise exception 'my_features for A lacks pro: %', f; end if;
  if 'pro_purchase' = any(f) then raise exception 'my_features for A says pro_purchase: %', f; end if;

  -- Nobody reads the table or asks about another account.
  begin
    select count(*) into n from app_private.pro_entitlements;
    raise exception 'A read pro_entitlements';
  exception when insufficient_privilege then null;
  end;
  begin
    ok := app_private.has_pro(c);
    raise exception 'A asked has_pro about C';
  exception when insufficient_privilege then null;
  end;
  begin
    select count(*) into n from app_private.pro_settings;
    raise exception 'A read pro_settings';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  perform pg_temp.como(c);
  f := public.my_features();
  if 'pro' = any(f) or 'pro_purchase' = any(f) then raise exception 'my_features for C: %', f; end if;
  execute 'reset role';

  -- A purchase row adds pro_purchase.
  d := pg_temp.cuenta('d');
  update public.profiles set status = 'approved' where user_id = d;
  insert into app_private.pro_entitlements (user_id, source, original_transaction_id, environment, product_id)
  values (d, 'apple', 'pro-test-otid-d', 'Production', 'com.analogarchive.analogArchive.pro');
  perform pg_temp.como(d);
  f := public.my_features();
  if not ('pro' = any(f) and 'pro_purchase' = any(f)) then raise exception 'my_features for D: %', f; end if;
  execute 'reset role';

  -- An apple row needs its transaction id, and a beta row cannot carry one.
  begin
    insert into app_private.pro_entitlements (user_id, source) values (c, 'apple');
    raise exception 'apple row without transaction id was accepted';
  exception when check_violation then null;
  end;

  -- Revoked: the row stays, Pro goes.
  update app_private.pro_entitlements set revoked_at = now(), revoke_reason = 'test' where user_id = a;
  perform pg_temp.como(a);
  f := public.my_features();
  if 'pro' = any(f) then raise exception 'revoked A still has pro: %', f; end if;
  execute 'reset role';
  select count(*) into n from app_private.pro_entitlements where user_id = a;
  if n <> 1 then raise exception 'revoked row is gone'; end if;

  -- Deleting an account deletes exactly its rows.
  e := pg_temp.cuenta('e');
  update public.profiles set status = 'approved' where user_id = e;
  select count(*) into m from app_private.pro_entitlements where user_id <> e;
  delete from auth.users where id = e;
  select count(*) into n from app_private.pro_entitlements where user_id = e;
  if n <> 0 then raise exception 'deleted account keeps % rows', n; end if;
  select count(*) into n from app_private.pro_entitlements;
  if n <> m then raise exception 'deleting E changed other rows: % before, % after', m, n; end if;

  -- Of the approved accounts, only C (approved while the gift was closed)
  -- has no beta row.
  select count(*) into n from public.profiles pr where pr.status = 'approved'
    and not exists (select 1 from app_private.pro_entitlements x where x.user_id = pr.user_id and x.source = 'beta');
  if n <> 1 then raise exception 'approved accounts without a beta row: % (expected only C)', n; end if;

  raise exception 'RESULTADO: OK';
end $$;

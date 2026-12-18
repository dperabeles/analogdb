-- Recording App Store purchases: every outcome of record_apple_purchase,
-- revoking without deleting, the notification log, and that app roles call
-- none of it. Run inside BEGIN / ROLLBACK, also right after the migration.
-- Synthetic accounts only (@pro-test.invalid). Expected: RESULTADO: OK.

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

create function pg_temp.compra(p_user uuid, p_token uuid, p_otid text, p_env text, p_revoked boolean default false)
returns text language sql as $$
  select app_private.record_apple_purchase(p_user, p_token, p_otid, p_env,
                                           'com.analogarchive.analogArchive.pro', p_revoked)
$$;

create function pg_temp.manzanas(p_user uuid) returns int language sql as $$
  select count(*)::int from app_private.pro_entitlements where user_id = p_user and source = 'apple'
$$;

do $$
declare
  a uuid; b uuid; c uuid; d uuid; s uuid; x uuid; pend uuid;
  r text; n int;
begin
  -- No gift, so Pro here comes only from purchases.
  update app_private.pro_settings set beta_gift_open = false, sandbox_for_everyone = false, accept_xcode = false;

  -- granted, then already, one row.
  a := pg_temp.cuenta('a');
  r := pg_temp.compra(a, a, 'pro-test-1', 'Production');
  if r <> 'granted' then raise exception 'first purchase: %', r; end if;
  r := pg_temp.compra(a, a, 'pro-test-1', 'Production');
  if r <> 'already' then raise exception 'repeat: %', r; end if;
  if pg_temp.manzanas(a) <> 1 then raise exception 'repeat added rows'; end if;
  if not app_private.has_pro(a) then raise exception 'A has no Pro after granted'; end if;

  -- Sandbox: refused by default, granted once on the allowlist.
  s := pg_temp.cuenta('s');
  r := pg_temp.compra(s, s, 'pro-test-sbx', 'Sandbox');
  if r <> 'environment_refused' then raise exception 'sandbox default: %', r; end if;
  if pg_temp.manzanas(s) <> 0 then raise exception 'refused sandbox wrote a row'; end if;
  insert into app_private.pro_sandbox_accounts (user_id, note) values (s, 'test');
  r := pg_temp.compra(s, s, 'pro-test-sbx', 'Sandbox');
  if r <> 'granted' then raise exception 'sandbox allowlisted: %', r; end if;

  -- Sandbox for everyone (staging).
  x := pg_temp.cuenta('x');
  update app_private.pro_settings set sandbox_for_everyone = true;
  r := pg_temp.compra(x, x, 'pro-test-sbx-all', 'Sandbox');
  if r <> 'granted' then raise exception 'sandbox for everyone: %', r; end if;
  update app_private.pro_settings set sandbox_for_everyone = false;

  -- Xcode: refused unless accept_xcode.
  r := pg_temp.compra(x, x, 'pro-test-xcode', 'Xcode');
  if r <> 'environment_refused' then raise exception 'xcode default: %', r; end if;
  update app_private.pro_settings set accept_xcode = true;
  r := pg_temp.compra(x, x, 'pro-test-xcode', 'Xcode');
  if r <> 'granted' then raise exception 'xcode accepted: %', r; end if;
  update app_private.pro_settings set accept_xcode = false;

  -- An unknown environment is refused.
  r := pg_temp.compra(x, x, 'pro-test-weird', 'Elsewhere');
  if r <> 'environment_refused' then raise exception 'unknown environment: %', r; end if;

  -- B restores A's purchase while A exists: other_account, nothing for B.
  b := pg_temp.cuenta('b');
  c := pg_temp.cuenta('c');
  r := pg_temp.compra(c, c, 'pro-test-c', 'Production');
  if r <> 'granted' then raise exception 'C purchase: %', r; end if;
  r := pg_temp.compra(b, c, 'pro-test-c', 'Production');
  if r <> 'other_account' then raise exception 'B with C''s row: %', r; end if;
  -- A transaction of C's that we never recorded, still with C's token.
  r := pg_temp.compra(b, c, 'pro-test-c-unrecorded', 'Production');
  if r <> 'other_account' then raise exception 'B with C''s token: %', r; end if;
  if pg_temp.manzanas(b) <> 0 then raise exception 'B got a row'; end if;
  if app_private.has_pro(b) then raise exception 'B has Pro'; end if;

  -- After C is deleted, its purchase moves to B.
  delete from auth.users where id = c;
  r := pg_temp.compra(b, c, 'pro-test-c', 'Production');
  if r <> 'transferred' then raise exception 'B after C deleted: %', r; end if;
  if not app_private.has_pro(b) then raise exception 'B has no Pro after transfer'; end if;

  -- A transaction without a token is the caller's when nobody has it.
  d := pg_temp.cuenta('d');
  r := pg_temp.compra(d, null, 'pro-test-notoken', 'Production');
  if r <> 'granted' then raise exception 'no token: %', r; end if;

  -- Revoked by Apple at purchase time: no row.
  r := pg_temp.compra(d, d, 'pro-test-refunded', 'Production', true);
  if r <> 'revoked' then raise exception 'revoked purchase: %', r; end if;
  select count(*) into n from app_private.pro_entitlements where original_transaction_id = 'pro-test-refunded';
  if n <> 0 then raise exception 'revoked purchase wrote a row'; end if;

  -- Refunded later, and the app sends the refunded transaction before any
  -- notification arrives: the row is revoked and kept, and Pro goes.
  r := pg_temp.compra(d, d, 'pro-test-notoken', 'Production', true);
  if r <> 'revoked' then raise exception 'app-sent refund: %', r; end if;
  if app_private.has_pro(d) then raise exception 'D keeps Pro after an app-sent refund'; end if;
  select count(*) into n from app_private.pro_entitlements
   where original_transaction_id = 'pro-test-notoken' and revoked_at is not null
     and revoke_reason = 'transaction_revoked';
  if n <> 1 then raise exception 'app-sent refund revoked % rows', n; end if;

  -- Not approved: nothing.
  pend := pg_temp.cuenta('pend');
  update public.profiles set status = 'pending' where user_id = pend;
  r := pg_temp.compra(pend, pend, 'pro-test-pend', 'Production');
  if r <> 'not_approved' then raise exception 'pending account: %', r; end if;
  if pg_temp.manzanas(pend) <> 0 then raise exception 'pending account got a row'; end if;

  -- Revoke: one row changed, kept, Pro gone; again changes nothing.
  n := app_private.revoke_apple_purchase('pro-test-1', 'REFUND');
  if n <> 1 then raise exception 'revoke changed % rows', n; end if;
  if app_private.has_pro(a) then raise exception 'A still has Pro after revoke'; end if;
  if pg_temp.manzanas(a) <> 1 then raise exception 'revoke deleted the row'; end if;
  n := app_private.revoke_apple_purchase('pro-test-1', 'REFUND');
  if n <> 0 then raise exception 'second revoke changed % rows', n; end if;

  -- A revoked purchase stays revoked, for its owner and for anyone else.
  r := pg_temp.compra(a, a, 'pro-test-1', 'Production');
  if r <> 'revoked' then raise exception 'owner restores a refunded purchase: %', r; end if;
  r := pg_temp.compra(b, a, 'pro-test-1', 'Production');
  if r <> 'revoked' then raise exception 'other restores a refunded purchase: %', r; end if;

  -- Notification log: new once.
  if not app_private.log_apple_notification('00000000-0000-4000-8000-00000000a001', 'REFUND', null,
                                            'pro-test-1', 'Production', now()) then
    raise exception 'first notification not new';
  end if;
  if app_private.log_apple_notification('00000000-0000-4000-8000-00000000a001', 'REFUND', null,
                                        'pro-test-1', 'Production', now()) then
    raise exception 'repeated notification is new';
  end if;

  -- App roles call none of it.
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    perform app_private.record_apple_purchase(a, a, 'pro-test-self', 'Production', 'com.analogarchive.analogArchive.pro', false);
    raise exception 'authenticated called record_apple_purchase';
  exception when insufficient_privilege then null;
  end;
  begin
    perform app_private.revoke_apple_purchase('pro-test-c', 'x');
    raise exception 'authenticated called revoke_apple_purchase';
  exception when insufficient_privilege then null;
  end;
  begin
    perform app_private.log_apple_notification(gen_random_uuid(), 'X', null, null, 'Production', now());
    raise exception 'authenticated called log_apple_notification';
  exception when insufficient_privilege then null;
  end;
  begin
    select count(*) into n from app_private.apple_notifications;
    raise exception 'authenticated read apple_notifications';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  raise exception 'RESULTADO: OK';
end $$;

-- Sign in with Apple (ANA-113): an Apple sign-up may arrive without a
-- username and choose it afterwards; every other sign-up still needs one.
-- Run inside BEGIN / ROLLBACK, also immediately after applying the migration.
-- All accounts here are synthetic and this script returns no secrets.
do $$
#variable_conflict use_column
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); m uuid:=gen_random_uuid();
  sa uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); r jsonb; state jsonb;
begin
  update app_private.identity_policy set require_username_for_signup=true where singleton;

  -- The Auth hook: a missing name is refused unless the provider is Apple.
  r:=public.before_user_created_username(jsonb_build_object('user',jsonb_build_object(
    'id',a,'app_metadata','{"provider":"email"}'::jsonb,'user_metadata','{}'::jsonb)));
  assert r->'error'->>'message' like '[username_invalid]%', 'email sign-up without a name refused';
  r:=public.before_user_created_username(jsonb_build_object('user',jsonb_build_object(
    'id',a,'app_metadata','{"provider":"apple"}'::jsonb,'user_metadata','{}'::jsonb)));
  assert r='{}'::jsonb, 'Apple sign-up without a name passes the hook';
  r:=public.before_user_created_username(jsonb_build_object('user',jsonb_build_object(
    'id',a,'app_metadata','{"provider":"apple"}'::jsonb,'user_metadata','{"username":"Bad Name"}'::jsonb)));
  assert r->'error'->>'message' like '[username_invalid]%', 'a name that is present is still validated';

  -- The insert trigger agrees with the hook.
  insert into auth.users(id,email,raw_app_meta_data,raw_user_meta_data,aud,role) values
    (a,'qa-apple-a@privaterelay.appleid.com','{"provider":"apple","providers":["apple"]}','{}','authenticated','authenticated'),
    (b,b::text||'@identity.invalid','{"provider":"apple","providers":["apple"]}','{}','authenticated','authenticated');
  assert not exists(select 1 from app_private.profile_identities where user_id in (a,b)), 'Apple accounts born without a name';
  begin
    insert into auth.users(id,email,raw_app_meta_data,raw_user_meta_data,aud,role)
      values(m,m::text||'@identity.invalid','{"provider":"email","providers":["email"]}','{}','authenticated','authenticated');
    raise exception 'Email sign-up without a name accepted';
  exception when sqlstate 'P1001' then null; end;

  -- Apple's relay address never becomes the visible name.
  assert (select display_name from public.profiles where user_id=a)='User', 'relay address hidden';
  assert (select display_name from public.profiles where user_id=b)<>'User', 'other addresses keep the old rule';

  insert into auth.sessions(id,user_id) values(sa,a),(sb,b);
  assert not has_function_privilege('anon','public.set_my_first_username(text)','EXECUTE'), 'anonymous denied';
  assert has_function_privilege('authenticated','public.set_my_first_username(text)','EXECUTE'), 'signed-in allowed';

  -- Without a session nothing is claimed.
  perform set_config('request.jwt.claims','{"role":"authenticated"}',true);
  perform set_config('role','authenticated',true);
  begin
    perform public.set_my_first_username('qa.apple.nosession');
    raise exception 'Name claimed without a session';
  exception when sqlstate 'P1006' then null; end;

  -- A chooses a name once.
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa)::text,true);
  begin
    perform public.set_my_first_username('a');
    raise exception 'Invalid name accepted';
  exception when sqlstate 'P1001' then null; end;
  r:=public.set_my_first_username(' QA.Apple.20261213 ');
  assert r->>'username'='qa.apple.20261213', 'first name normalized and returned';
  state:=public.read_my_profile_edit_state();
  assert state->'identity'->>'username'='qa.apple.20261213', 'identity readable by its owner';
  assert state->'identity'->>'username_changed_at' is null, 'first name starts no 30-day wait';
  begin
    perform public.set_my_first_username('qa.apple.second');
    raise exception 'Second first-name accepted';
  exception when sqlstate 'P1007' then null; end;

  -- B cannot take A's name, and does not see A's identity.
  perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',sb)::text,true);
  begin
    perform public.set_my_first_username('qa.apple.20261213');
    raise exception 'Taken name accepted';
  exception when sqlstate 'P1002' then null; end;
  state:=public.read_my_profile_edit_state();
  assert state->>'user_id'=b::text and state->'identity'->>'username' is null, 'B reads only B';

  perform set_config('role','postgres',true);
  assert (select username from app_private.profile_identities where user_id=a)='qa.apple.20261213', 'name stored';
  assert (select username_changed_at from app_private.profile_identities where user_id=a) is null, 'no rename consumed';
  assert (select display_name from public.profiles where user_id=a)='qa.apple.20261213', 'visible name follows the username';
  assert not exists(select 1 from app_private.profile_identities where user_id=b), 'B still without a name';

  raise exception 'RESULTADO: OK apple_sign_in_identity';
end $$;

-- Sign in with Apple (ANA-113). Apple sends no username at sign-up, so an
-- Apple account may be born without one and choose it right after, through
-- set_my_first_username. Every other sign-up still needs a name up front.

-- The executor owns the identity functions; it may create in app_private only
-- while this migration runs (same as 20261010221034_profile_username_identity).
grant usage, create on schema app_private to analog_profile_identity_executor;

-- 1. The Auth hook lets an Apple sign-up without a name through.
CREATE OR REPLACE FUNCTION "public"."before_user_created_username"("event" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare candidate text; required_name boolean; uid uuid; target app_private.username_claims%rowtype;
begin
  select require_username_for_signup into required_name from app_private.identity_policy where singleton;
  if required_name is null then raise exception 'Identity policy unavailable'; end if;
  candidate := app_private.normalize_username(event->'user'->'user_metadata'->>'username');
  if (candidate is null or candidate='') and (not required_name
      or event->'user'->'app_metadata'->>'provider'='apple') then return '{}'::jsonb; end if;
  if not app_private.valid_username(candidate) then
    return jsonb_build_object('error',jsonb_build_object('http_code',400,'message','[username_invalid] Elige un nombre de usuario válido.'));
  end if;
  uid := (event->'user'->>'id')::uuid;
  select * into target from app_private.username_claims where username=candidate;
  if found and not coalesce((
    (target.state='held' and target.held_until<=clock_timestamp()) or
    (target.state='reserved' and target.reserved_for_user_id=uid)
  ),false) then
    return jsonb_build_object('error',jsonb_build_object('http_code',400,'message','[username_unavailable] Ese nombre de usuario no está disponible.'));
  end if;
  return '{}'::jsonb;
end $$;

-- 2. The insert trigger agrees with the hook.
CREATE OR REPLACE FUNCTION "app_private"."signup_identity"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare candidate text; required_name boolean;
begin
  select require_username_for_signup into required_name from app_private.identity_policy where singleton;
  if required_name is null then raise exception 'Identity policy unavailable'; end if;
  candidate := app_private.normalize_username(new.raw_user_meta_data->>'username');
  if candidate is null or candidate='' then
    if required_name and coalesce(new.raw_app_meta_data->>'provider','') <> 'apple' then
      raise exception 'Username required' using errcode='P1001';
    end if;
    return new;
  end if;
  perform app_private.claim_username(new.id,candidate,null,clock_timestamp());
  insert into app_private.profile_identities(user_id,username) values(new.id,candidate);
  return new;
end $$;

-- 3. Apple's relay address never becomes the visible name.
CREATE OR REPLACE FUNCTION "public"."handle_new_auth_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth'
    AS $$
DECLARE
  requested_display_name text;
BEGIN
  requested_display_name := btrim(coalesce(new.raw_user_meta_data ->> 'display_name', ''));

  IF char_length(requested_display_name) < 3 THEN
    IF lower(coalesce(new.email, '')) LIKE '%@privaterelay.appleid.com' THEN
      -- Set to the chosen username by set_my_first_username.
      requested_display_name := 'User';
    ELSE
      requested_display_name := btrim(split_part(coalesce(new.email, 'user'), '@', 1));
    END IF;
  END IF;

  IF char_length(requested_display_name) < 3 THEN
    requested_display_name := 'User';
  END IF;

  requested_display_name := left(requested_display_name, 20);

  INSERT INTO public.profiles (
    user_id, email, display_name, status, approved_at, approved_by, rejected_at, rejected_by
  ) VALUES (
    new.id, new.email, requested_display_name, 'approved', now(), null, null, null
  )
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.user_roles (user_id, role, is_founder, granted_by)
  VALUES (new.id, 'user', false, null)
  ON CONFLICT (user_id) DO NOTHING;

  RETURN new;
END;
$$;

-- 4. The first username of an account that has none (Apple sign-ups).
CREATE OR REPLACE FUNCTION "app_private"."set_first_username"("p_username" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare uid uuid; candidate text; at_time timestamptz := clock_timestamp();
begin
  uid := app_private.require_identity_session(true);
  perform user_id from public.profiles where user_id=uid for update;
  if not found then raise exception 'Profile session invalid' using errcode='P1006'; end if;
  perform user_id from app_private.profile_identities where user_id=uid for update;
  if found then raise exception 'Username already chosen' using errcode='P1007'; end if;
  candidate := app_private.normalize_username(p_username);
  if not app_private.valid_username(candidate) then
    raise exception 'Username invalid' using errcode='P1001';
  end if;
  perform app_private.claim_username(uid,candidate,null,at_time);
  insert into app_private.profile_identities(user_id,username,revision,username_changed_at)
    values(uid,candidate,1,null);
  update public.profiles set display_name=left(candidate,20) where user_id=uid;
  return jsonb_build_object('username',candidate);
end $$;

ALTER FUNCTION "app_private"."set_first_username"("p_username" "text") OWNER TO "analog_profile_identity_executor";
REVOKE ALL ON FUNCTION "app_private"."set_first_username"("p_username" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."set_first_username"("p_username" "text") TO "authenticated";
GRANT UPDATE("display_name") ON TABLE "public"."profiles" TO "analog_profile_identity_executor";

CREATE OR REPLACE FUNCTION "public"."set_my_first_username"("p_username" "text") RETURNS "jsonb"
    LANGUAGE "sql"
    SET "search_path" TO ''
    AS $$
  select app_private.set_first_username(p_username);
$$;

REVOKE ALL ON FUNCTION "public"."set_my_first_username"("p_username" "text") FROM PUBLIC;
REVOKE ALL ON FUNCTION "public"."set_my_first_username"("p_username" "text") FROM "anon";
GRANT ALL ON FUNCTION "public"."set_my_first_username"("p_username" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_my_first_username"("p_username" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)

revoke create on schema app_private from analog_profile_identity_executor;

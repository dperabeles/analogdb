-- Editable display name in Edit profile.
--
-- save_my_profile_edit / app_private.save_profile_edit gain two trailing
-- parameters, both defaulting to null, so every existing 8-argument call
-- (positional or named) lands on the new signature unchanged:
--   p_display_name           null = keep the current name
--   p_expected_display_name  the name the client read; a mismatch is P1004
-- The old 8-parameter signatures are dropped first: with both present an
-- 8-argument call would be ambiguous.
--
-- Name rules (same as the client): trimmed, 3 to 20 code points, no control
-- characters (the field is one line). Invalid -> P1007. No waiting period
-- between changes: the name is not unique and is not used to find anyone.
-- Only the function's owner gets UPDATE(display_name); authenticated does not.

drop function if exists public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz);
drop function if exists app_private.save_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz);

create function app_private.save_profile_edit(
  p_change_username boolean,
  p_username_candidate text,
  p_bio text,
  p_favorite_film_stock_id bigint,
  p_favorite_camera_id bigint,
  p_favorite_lens_id bigint,
  p_expected_identity_revision text,
  p_expected_preferences_updated_at timestamptz,
  p_display_name text default null,
  p_expected_display_name text default null
) returns jsonb
language plpgsql security definer
set search_path to ''
as $$
declare uid uuid; old_identity app_private.profile_identities%rowtype;
  old_prefs public.profile_preferences%rowtype; candidate text; normalized_bio text;
  changed boolean; at_time timestamptz; old_name text; new_name text;
begin
  uid := app_private.require_identity_session(true);
  select display_name into old_name from public.profiles where user_id=uid for update;
  if not found then raise exception 'Profile session invalid' using errcode='P1006'; end if;
  select * into old_identity from app_private.profile_identities where user_id=uid for update;
  if p_expected_identity_revision is distinct from coalesce(old_identity.revision::text,'0') then
    raise exception 'Identity changed' using errcode='P1004';
  end if;
  if p_expected_display_name is not null and p_expected_display_name is distinct from old_name then
    raise exception 'Name changed' using errcode='P1004';
  end if;
  if p_display_name is not null then
    new_name := btrim(p_display_name);
    if char_length(new_name) < 3 or char_length(new_name) > 20 or new_name ~ '[[:cntrl:]]' then
      raise exception 'Name invalid' using errcode='P1007';
    end if;
  end if;
  if p_change_username is null then raise exception 'Username invalid' using errcode='P1001'; end if;
  candidate := case when p_change_username then app_private.normalize_username(p_username_candidate)
    else old_identity.username end;
  if p_change_username and not app_private.valid_username(candidate) then
    raise exception 'Username invalid' using errcode='P1001';
  end if;
  changed := p_change_username and candidate is distinct from old_identity.username;
  at_time := clock_timestamp();
  if changed and old_identity.username_changed_at + interval '720 hours' > at_time then
    raise exception 'Username change not yet available' using errcode='P1003';
  end if;
  -- Name changes are transactional: any invalid favorite/version below also
  -- reverts the name claim. Key-share before prefs avoids gear-delete inversion.
  if changed then
    perform app_private.claim_username(uid,candidate,old_identity.username,at_time);
  end if;
  if p_favorite_film_stock_id is not null then
    perform id from public.film_stocks where id=p_favorite_film_stock_id and (status='approved' or (created_by=uid and status in ('pending','rejected'))) for key share;
    if not found or p_favorite_film_stock_id <= 0 then raise exception 'Favorite invalid' using errcode='P1005'; end if;
  end if;
  if p_favorite_camera_id is not null then
    perform id from public.cameras where id=p_favorite_camera_id and owner_user_id=uid for key share;
    if not found or p_favorite_camera_id <= 0 then raise exception 'Favorite invalid' using errcode='P1005'; end if;
  end if;
  if p_favorite_lens_id is not null then
    perform id from public.lenses where id=p_favorite_lens_id and owner_user_id=uid for key share;
    if not found or p_favorite_lens_id <= 0 then raise exception 'Favorite invalid' using errcode='P1005'; end if;
  end if;
  select * into old_prefs from public.profile_preferences where user_id=uid for update;
  if old_prefs.updated_at is distinct from p_expected_preferences_updated_at then
    raise exception 'Preferences changed' using errcode='P1004';
  end if;
  normalized_bio := nullif(btrim(p_bio),'');
  if char_length(normalized_bio)>160 then raise exception 'Profile text invalid' using errcode='P1001'; end if;
  if changed then
    insert into app_private.profile_identities(user_id,username,revision,username_changed_at)
      values(uid,candidate,1,null)
      on conflict(user_id) do update set username=excluded.username,
        revision=app_private.profile_identities.revision+1,
        username_changed_at=case when app_private.profile_identities.username is null
          then null else at_time end;
  end if;
  insert into public.profile_preferences(user_id,bio,favorite_film_stock_id,favorite_camera_id,favorite_lens_id)
    values(uid,normalized_bio,p_favorite_film_stock_id,p_favorite_camera_id,p_favorite_lens_id)
    on conflict(user_id) do update set bio=excluded.bio,favorite_film_stock_id=excluded.favorite_film_stock_id,
      favorite_camera_id=excluded.favorite_camera_id,favorite_lens_id=excluded.favorite_lens_id;
  if new_name is not null and new_name is distinct from old_name then
    update public.profiles set display_name=new_name where user_id=uid;
  end if;
  return app_private.read_profile_edit();
end $$;

-- The owner needs CREATE on the schema to take the function; only for this step.
grant create on schema app_private to analog_profile_identity_executor;
alter function app_private.save_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text)
  owner to analog_profile_identity_executor;
revoke create on schema app_private from analog_profile_identity_executor;
revoke all on function app_private.save_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text) from public, anon;
grant all on function app_private.save_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text) to authenticated;

create function public.save_my_profile_edit(
  p_change_username boolean,
  p_username_candidate text,
  p_bio text,
  p_favorite_film_stock_id bigint,
  p_favorite_camera_id bigint,
  p_favorite_lens_id bigint,
  p_expected_identity_revision text,
  p_expected_preferences_updated_at timestamptz,
  p_display_name text default null,
  p_expected_display_name text default null
) returns jsonb
language sql
set search_path to ''
as $$
  select app_private.save_profile_edit(p_change_username,p_username_candidate,p_bio,
    p_favorite_film_stock_id,p_favorite_camera_id,p_favorite_lens_id,
    p_expected_identity_revision,p_expected_preferences_updated_at,
    p_display_name,p_expected_display_name)
$$;

alter function public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text)
  owner to postgres;
revoke all on function public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text) from public, anon;
grant all on function public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text) to service_role; -- secret-scan: allow (Postgres role name in a grant, no value)
grant all on function public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text) to authenticated;

grant update (display_name) on public.profiles to analog_profile_identity_executor;

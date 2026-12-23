-- Run inside BEGIN / ROLLBACK, also immediately after applying the migration.
-- Editable display name through save_my_profile_edit. Synthetic accounts only;
-- this script returns no secrets.
do $$
#variable_conflict use_column
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
  sa uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); camera bigint;
  state jsonb; saved jsonb; stamp timestamptz;
  composed20 text := repeat('A',18)||'A'||U&'\0301';   -- 20 code points
  composed21 text := repeat('A',19)||'A'||U&'\0301';   -- 21 code points
begin
  assert not has_function_privilege('anon','public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text)','EXECUTE'), 'anonymous writer denied';
  assert has_function_privilege('authenticated','public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text)','EXECUTE'), 'signed-in writer allowed';
  assert to_regprocedure('public.save_my_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz)') is null, 'old 8-parameter signature gone (no ambiguity)';
  assert not has_column_privilege('authenticated','public.profiles','display_name','UPDATE'), 'accounts cannot update the name directly';
  assert has_column_privilege('analog_profile_identity_executor','public.profiles','display_name','UPDATE'), 'only the save function may update the name';
  assert not has_schema_privilege('analog_profile_identity_executor','app_private','CREATE'), 'owner keeps no CREATE on the schema';
  assert (select pg_get_userbyid(proowner)='analog_profile_identity_executor' from pg_proc where oid='app_private.save_profile_edit(boolean,text,text,bigint,bigint,bigint,text,timestamptz,text,text)'::regprocedure), 'private writer owned by the identity executor';

  update app_private.identity_policy set require_username_for_signup=false where singleton;
  insert into auth.users(id,email,raw_user_meta_data,aud,role) values
    (a,a::text||'@identity.invalid','{"display_name":"QA Nombre A"}','authenticated','authenticated'),
    (b,b::text||'@identity.invalid','{"display_name":"QA Nombre B"}','authenticated','authenticated');
  insert into auth.sessions(id,user_id) values(sa,a),(sb,b);
  insert into public.cameras(owner_user_id,maker,model,show_in_quick_mode)
    values(a,'QA NAME','Camara propia',false) returning id into camera;

  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa)::text,true);
  perform set_config('role','authenticated',true);
  state:=public.read_my_profile_edit_state();
  assert state->>'display_name'='QA Nombre A', 'reader returns the name';
  stamp:=(state->'preferences'->>'updated_at')::timestamptz;

  -- Installed builds: 8 positional arguments, and 8 by name, keep working and keep the name.
  saved:=public.save_my_profile_edit(false,null,'Texto viejo posicional',null,camera,null,'0',stamp);
  assert saved->>'display_name'='QA Nombre A' and saved->'preferences'->>'bio'='Texto viejo posicional', 'old positional call saves, name untouched';
  saved:=public.save_my_profile_edit(p_change_username=>false,p_username_candidate=>null,p_bio=>'Texto viejo por nombre',
    p_favorite_film_stock_id=>null,p_favorite_camera_id=>camera,p_favorite_lens_id=>null,
    p_expected_identity_revision=>'0',p_expected_preferences_updated_at=>(saved->'preferences'->>'updated_at')::timestamptz);
  assert saved->>'display_name'='QA Nombre A' and saved->'preferences'->>'bio'='Texto viejo por nombre', 'old named call saves, name untouched';
  stamp:=(saved->'preferences'->>'updated_at')::timestamptz;

  -- Invalid names: P1007, nothing saved.
  begin perform public.save_my_profile_edit(false,null,'No',null,null,null,'0',stamp,'Ab','QA Nombre A'); raise exception 'two characters accepted';
  exception when sqlstate 'P1007' then null; end;
  begin perform public.save_my_profile_edit(false,null,'No',null,null,null,'0',stamp,repeat('x',21),'QA Nombre A'); raise exception 'twenty-one characters accepted';
  exception when sqlstate 'P1007' then null; end;
  begin perform public.save_my_profile_edit(false,null,'No',null,null,null,'0',stamp,E'Diego\nPerabeles','QA Nombre A'); raise exception 'newline accepted';
  exception when sqlstate 'P1007' then null; end;
  begin perform public.save_my_profile_edit(false,null,'No',null,null,null,'0',stamp,E'Diego\tP','QA Nombre A'); raise exception 'tab accepted';
  exception when sqlstate 'P1007' then null; end;
  begin perform public.save_my_profile_edit(false,null,'No',null,null,null,'0',stamp,'     ','QA Nombre A'); raise exception 'blank accepted';
  exception when sqlstate 'P1007' then null; end;
  begin perform public.save_my_profile_edit(false,null,'No',null,null,null,'0',stamp,composed21,'QA Nombre A'); raise exception '21 code points accepted';
  exception when sqlstate 'P1007' then null; end;
  assert (select display_name='QA Nombre A' from public.profiles where user_id=a), 'invalid names change nothing';
  assert (select bio='Texto viejo por nombre' from public.profile_preferences where user_id=a), 'invalid name reverts the text too';

  -- Stale expected name: P1004, nothing saved.
  begin perform public.save_my_profile_edit(false,null,'No',null,null,null,'0',stamp,'Nombre Nuevo','Otro nombre'); raise exception 'stale name accepted';
  exception when sqlstate 'P1004' then null; end;
  assert (select display_name='QA Nombre A' from public.profiles where user_id=a), 'stale name changes nothing';

  -- A valid name with an invalid favorite reverts the name (one transaction).
  begin perform public.save_my_profile_edit(false,null,'No',null,-5,null,'0',stamp,'Nombre Revertido','QA Nombre A'); raise exception 'invalid favorite accepted';
  exception when sqlstate 'P1005' then null; end;
  assert (select display_name='QA Nombre A' from public.profiles where user_id=a), 'invalid favorite reverts the name';

  -- An invalid name with a valid username reverts the username.
  begin perform public.save_my_profile_edit(true,'qa_nombre_a_20261223','No',null,null,null,'0',stamp,'x','QA Nombre A'); raise exception 'invalid name with username accepted';
  exception when sqlstate 'P1007' then null; end;
  perform set_config('role','postgres',true);
  assert not exists(select 1 from app_private.username_claims where username='qa_nombre_a_20261223'), 'invalid name reverts the username claim';
  perform set_config('role','authenticated',true);

  -- Valid names: trimmed, 20 code points with a composed accent accepted.
  saved:=public.save_my_profile_edit(false,null,'Texto nuevo',null,camera,null,'0',stamp,'  Nombre Nuevo  ','QA Nombre A');
  assert saved->>'display_name'='Nombre Nuevo', 'name saved trimmed';
  assert saved->'preferences'->>'bio'='Texto nuevo', 'text saved with the name';
  stamp:=(saved->'preferences'->>'updated_at')::timestamptz;
  saved:=public.save_my_profile_edit(false,null,'Texto nuevo',null,camera,null,'0',stamp,composed20,'Nombre Nuevo');
  assert saved->>'display_name'=composed20, '20 code points with a composed accent accepted';
  stamp:=(saved->'preferences'->>'updated_at')::timestamptz;
  -- Unchanged name (null) keeps the current one; and no waiting period between changes.
  saved:=public.save_my_profile_edit(false,null,'Texto nuevo',null,camera,null,'0',stamp,null,composed20);
  assert saved->>'display_name'=composed20, 'null name keeps the current one';
  stamp:=(saved->'preferences'->>'updated_at')::timestamptz;
  saved:=public.save_my_profile_edit(false,null,'Texto nuevo',null,camera,null,'0',stamp,'Nombre Final',composed20);
  assert saved->>'display_name'='Nombre Final', 'name can change again right away';

  -- Isolation: A's changes never reach B, and no direct UPDATE of the name.
  begin update public.profiles set display_name='Hackeado' where user_id=a; raise exception 'direct update of own name allowed';
  exception when insufficient_privilege then null; end;
  begin update public.profiles set display_name='Hackeado' where user_id=b; raise exception 'direct update of another name allowed';
  exception when insufficient_privilege then null; end;
  perform set_config('role','postgres',true);
  assert (select display_name='QA Nombre B' from public.profiles where user_id=b), 'other account name untouched';
  assert (select display_name='Nombre Final' from public.profiles where user_id=a), 'own name saved';

  perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',sb)::text,true);
  perform set_config('role','authenticated',true);
  state:=public.read_my_profile_edit_state();
  assert state->>'display_name'='QA Nombre B', 'B reads only its own name';
  saved:=public.save_my_profile_edit(false,null,null,null,null,null,'0',(state->'preferences'->>'updated_at')::timestamptz,'Nombre de B','QA Nombre B');
  assert saved->>'display_name'='Nombre de B', 'B changes its own name';
  perform set_config('role','postgres',true);
  assert (select display_name='Nombre Final' from public.profiles where user_id=a), 'B never changes A';

  delete from auth.users where id in (a,b);
  raise notice 'PASS: editable display name';
end $$;
select 'PASS: editable display name' as result;

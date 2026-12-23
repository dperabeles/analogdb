-- Run inside BEGIN / ROLLBACK, also immediately after applying the migration.
-- Saving Edit profile with a favorite film. Synthetic accounts only;
-- this script returns no secrets.
do $$
#variable_conflict use_column
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
  sa uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid();
  approved bigint; own_pending bigint; own_rejected bigint; other_pending bigint; merged bigint;
  state jsonb; saved jsonb; stamp timestamptz;
begin
  assert has_column_privilege('analog_profile_identity_executor','public.film_stocks','status','SELECT'), 'save function reads the film status';
  assert has_column_privilege('analog_profile_identity_executor','public.film_stocks','created_by','SELECT'), 'save function reads who created the film';
  assert not has_column_privilege('analog_profile_identity_executor','public.film_stocks','name','SELECT'), 'save function reads nothing else of the film';
  assert not has_column_privilege('analog_profile_identity_executor','public.film_stocks','reviewed_by','SELECT'), 'save function never reads the reviewer';

  update app_private.identity_policy set require_username_for_signup=false where singleton;
  insert into auth.users(id,email,raw_user_meta_data,aud,role) values
    (a,a::text||'@identity.invalid','{"display_name":"QA Film A"}','authenticated','authenticated'),
    (b,b::text||'@identity.invalid','{"display_name":"QA Film B"}','authenticated','authenticated');
  insert into auth.sessions(id,user_id) values(sa,a),(sb,b);
  insert into public.film_stocks(manufacturer,name,iso,type,in_catalog,status,created_by)
    values('QA Favorito','Aprobado',400,'COLOR',false,'approved',null) returning id into approved;
  insert into public.film_stocks(manufacturer,name,iso,type,in_catalog,status,created_by)
    values('QA Favorito','Pendiente A',400,'COLOR',false,'pending',a) returning id into own_pending;
  insert into public.film_stocks(manufacturer,name,iso,type,in_catalog,status,created_by)
    values('QA Favorito','Rechazado A',400,'COLOR',false,'rejected',a) returning id into own_rejected;
  insert into public.film_stocks(manufacturer,name,iso,type,in_catalog,status,created_by)
    values('QA Favorito','Pendiente B',400,'COLOR',false,'pending',b) returning id into other_pending;
  insert into public.film_stocks(manufacturer,name,iso,type,in_catalog,status,created_by,merged_into)
    values('QA Favorito','Fusionado',400,'COLOR',false,'merged',null,approved) returning id into merged;

  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa)::text,true);
  perform set_config('role','authenticated',true);
  state:=public.read_my_profile_edit_state();
  stamp:=(state->'preferences'->>'updated_at')::timestamptz;

  -- The reported case: a favorite film plus a new name, as build 46 sends it.
  saved:=public.save_my_profile_edit(false,null,'Texto',approved,null,null,'0',stamp,'Nombre Con Film','QA Film A');
  assert saved->>'display_name'='Nombre Con Film', 'name saved with a favorite film';
  assert (saved->'preferences'->>'favorite_film_stock_id')::bigint=approved, 'approved film saved as favorite';
  stamp:=(saved->'preferences'->>'updated_at')::timestamptz;

  -- Installed 8-argument calls with a favorite film work too.
  saved:=public.save_my_profile_edit(false,null,'Texto',own_pending,null,null,'0',stamp);
  assert (saved->'preferences'->>'favorite_film_stock_id')::bigint=own_pending, 'own pending film accepted';
  stamp:=(saved->'preferences'->>'updated_at')::timestamptz;
  saved:=public.save_my_profile_edit(false,null,'Texto',own_rejected,null,null,'0',stamp);
  assert (saved->'preferences'->>'favorite_film_stock_id')::bigint=own_rejected, 'own rejected film accepted';
  stamp:=(saved->'preferences'->>'updated_at')::timestamptz;

  -- The rule still holds: another account's pending film and a merged film are refused.
  begin perform public.save_my_profile_edit(false,null,'No',other_pending,null,null,'0',stamp,'Nombre Malo','Nombre Con Film'); raise exception 'other account pending film accepted';
  exception when sqlstate 'P1005' then null; end;
  begin perform public.save_my_profile_edit(false,null,'No',merged,null,null,'0',stamp); raise exception 'merged film accepted';
  exception when sqlstate 'P1005' then null; end;
  begin perform public.save_my_profile_edit(false,null,'No',999999999999,null,null,'0',stamp); raise exception 'missing film accepted';
  exception when sqlstate 'P1005' then null; end;

  perform set_config('role','postgres',true);
  assert (select display_name='Nombre Con Film' from public.profiles where user_id=a), 'refused saves revert the name';
  assert (select favorite_film_stock_id=own_rejected and bio='Texto' from public.profile_preferences where user_id=a), 'refused saves change nothing';
  assert (select display_name='QA Film B' from public.profiles where user_id=b), 'other account untouched';
  assert not exists(select 1 from public.profile_preferences where user_id=b and favorite_film_stock_id is not null), 'other account favorites untouched';

  delete from auth.users where id in (a,b);
  delete from public.film_stocks where id in (merged,approved,own_pending,own_rejected,other_pending);
  raise notice 'PASS: favorite film saves';
end $$;
select 'PASS: favorite film saves' as result;

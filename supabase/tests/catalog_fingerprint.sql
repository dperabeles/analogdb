-- Metadata only. Keep search_path identical on both sides so regclass/function
-- rendering cannot depend on the caller. Digests compare state, not history.
with settings as materialized (
  select pg_catalog.set_config('search_path','',true) as path
), objects as (
  select metadata.* from settings cross join lateral (
  select 'columns' as section, n.nspname||'.'||c.relname||'.'||a.attnum as key,
    jsonb_build_array(a.attname,pg_catalog.format_type(a.atttypid,a.atttypmod),
      a.attnotnull,a.attidentity,a.attgenerated,
      pg_catalog.pg_get_expr(d.adbin,d.adrelid))::text as value
  from pg_catalog.pg_attribute a
  join pg_catalog.pg_class c on c.oid=a.attrelid
  join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  left join pg_catalog.pg_attrdef d on d.adrelid=c.oid and d.adnum=a.attnum
  where n.nspname in ('public','app_private') and c.relkind in ('r','p','v')
    and a.attnum>0 and not a.attisdropped
  union all
  select 'constraints',n.nspname||'.'||c.relname||'.'||x.conname,
    pg_catalog.pg_get_constraintdef(x.oid,true)
  from pg_catalog.pg_constraint x join pg_catalog.pg_class c on c.oid=x.conrelid
  join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  where n.nspname in ('public','app_private')
  union all
  select 'functions',n.nspname||'.'||p.proname||'('||pg_catalog.pg_get_function_identity_arguments(p.oid)||')',
    pg_catalog.pg_get_functiondef(p.oid)||' owner='||pg_catalog.pg_get_userbyid(p.proowner)
  from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
  where n.nspname in ('public','app_private') and p.prokind='f'
    and not exists(select 1 from pg_catalog.pg_depend d where d.classid='pg_proc'::regclass
      and d.objid=p.oid and d.deptype='e')
  union all
  select 'policies',n.nspname||'.'||c.relname||'.'||p.polname,
    jsonb_build_array(p.polcmd,p.polpermissive,
      (select jsonb_agg(coalesce(r.rolname,'public') order by coalesce(r.rolname,'public'))
       from unnest(p.polroles) x left join pg_catalog.pg_roles r on r.oid=x),
      pg_catalog.pg_get_expr(p.polqual,p.polrelid),
      pg_catalog.pg_get_expr(p.polwithcheck,p.polrelid))::text
  from pg_catalog.pg_policy p join pg_catalog.pg_class c on c.oid=p.polrelid
  join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  where n.nspname in ('public','app_private')
  union all
  select 'triggers',n.nspname||'.'||c.relname||'.'||t.tgname,pg_catalog.pg_get_triggerdef(t.oid,true)
  from pg_catalog.pg_trigger t join pg_catalog.pg_class c on c.oid=t.tgrelid
  join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  where not t.tgisinternal and (n.nspname in ('public','app_private') or
    (n.nspname='auth' and c.relname='users' and t.tgname in
      ('on_auth_user_created_create_profile','release_username_before_auth_delete','zz_auth_user_claim_username')))
  union all
  select 'table_flags',n.nspname||'.'||c.relname,
    jsonb_build_array(c.relrowsecurity,c.relforcerowsecurity,c.reloptions,
      pg_catalog.pg_get_userbyid(c.relowner))::text
  from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  where n.nspname in ('public','app_private') and c.relkind in ('r','p','v')
  union all
  select 'table_acl',n.nspname||'.'||c.relname||':'||coalesce(r.rolname,'public')||':'||a.privilege_type,
    a.is_grantable::text
  from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  cross join lateral pg_catalog.aclexplode(coalesce(c.relacl,pg_catalog.acldefault('r',c.relowner))) a
  left join pg_catalog.pg_roles r on r.oid=a.grantee
  where n.nspname in ('public','app_private') and c.relkind in ('r','p','v')
  union all
  select 'function_acl',n.nspname||'.'||p.proname||'('||pg_catalog.pg_get_function_identity_arguments(p.oid)||'):'||
    coalesce(r.rolname,'public')||':'||a.privilege_type,a.is_grantable::text
  from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
  cross join lateral pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
  left join pg_catalog.pg_roles r on r.oid=a.grantee
  where n.nspname in ('public','app_private') and p.prokind='f'
    and not exists(select 1 from pg_catalog.pg_depend d where d.classid='pg_proc'::regclass
      and d.objid=p.oid and d.deptype='e')
  ) metadata where settings.path=''
)
select section,count(*) as objects,md5(string_agg(key||'='||value,E'\n' order by key,value)) as fingerprint
from objects group by section order by section;

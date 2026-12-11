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
    (n.nspname='auth' and c.relname='users'))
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
  cross join lateral pg_catalog.aclexplode(coalesce(c.relacl,
    pg_catalog.acldefault(case when c.relkind='S' then 's' else 'r' end::"char",c.relowner))) a
  left join pg_catalog.pg_roles r on r.oid=a.grantee
  where n.nspname in ('public','app_private') and c.relkind in ('r','p','v','m','S')
  union all
  select 'column_acl',n.nspname||'.'||c.relname||'.'||att.attname||':'||coalesce(r.rolname,'public')||':'||a.privilege_type,
    a.is_grantable::text
  from pg_catalog.pg_attribute att join pg_catalog.pg_class c on c.oid=att.attrelid
  join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  cross join lateral pg_catalog.aclexplode(att.attacl) a
  left join pg_catalog.pg_roles r on r.oid=a.grantee
  where n.nspname in ('public','app_private') and att.attacl is not null and not att.attisdropped
  union all
  select 'schema_acl',n.nspname||':'||coalesce(r.rolname,'public')||':'||a.privilege_type,a.is_grantable::text
  from pg_catalog.pg_namespace n
  cross join lateral pg_catalog.aclexplode(coalesce(n.nspacl,pg_catalog.acldefault('n',n.nspowner))) a
  left join pg_catalog.pg_roles r on r.oid=a.grantee
  where n.nspname in ('public','app_private')
  union all
  select 'default_acl',d.defaclrole::regrole::text||':'||coalesce(d.defaclnamespace::regnamespace::text,'*')||':'||
    d.defaclobjtype::text||':'||coalesce(r.rolname,'public')||':'||a.privilege_type,a.is_grantable::text
  from pg_catalog.pg_default_acl d
  cross join lateral pg_catalog.aclexplode(d.defaclacl) a
  left join pg_catalog.pg_roles r on r.oid=a.grantee
  -- Global defaults and the application schemas, like every other section;
  -- platform schemas (the local image adds supabase_functions) stay out.
  where d.defaclnamespace=0 or d.defaclnamespace::regnamespace::text in ('public','app_private')
  union all
  select 'function_acl',n.nspname||'.'||p.proname||'('||pg_catalog.pg_get_function_identity_arguments(p.oid)||'):'||
    coalesce(r.rolname,'public')||':'||a.privilege_type,a.is_grantable::text
  from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
  cross join lateral pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
  left join pg_catalog.pg_roles r on r.oid=a.grantee
  where n.nspname in ('public','app_private') and p.prokind='f'
    and not exists(select 1 from pg_catalog.pg_depend d where d.classid='pg_proc'::regclass
      and d.objid=p.oid and d.deptype='e')
  union all
  select 'indexes',n.nspname||'.'||i.relname,pg_catalog.pg_get_indexdef(i.oid)
  from pg_catalog.pg_index x join pg_catalog.pg_class i on i.oid=x.indexrelid
  join pg_catalog.pg_namespace n on n.oid=i.relnamespace
  where n.nspname in ('public','app_private')
  union all
  select 'views',n.nspname||'.'||c.relname,
    jsonb_build_array(c.relkind,c.reloptions,pg_catalog.pg_get_viewdef(c.oid,true))::text
  from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  where n.nspname in ('public','app_private') and c.relkind in ('v','m')
  union all
  select 'types',n.nspname||'.'||t.typname,
    jsonb_build_array(t.typtype,pg_catalog.pg_get_userbyid(t.typowner),
      case when t.typtype='d' then pg_catalog.format_type(t.typbasetype,t.typtypmod) end,
      t.typnotnull,t.typdefault,
      (select jsonb_agg(e.enumlabel order by e.enumsortorder) from pg_catalog.pg_enum e where e.enumtypid=t.oid),
      (select jsonb_agg(pg_catalog.pg_get_constraintdef(k.oid,true) order by k.conname)
         from pg_catalog.pg_constraint k where k.contypid=t.oid),
      (select jsonb_agg(jsonb_build_array(a.attname,pg_catalog.format_type(a.atttypid,a.atttypmod)) order by a.attnum)
         from pg_catalog.pg_attribute a where t.typtype='c' and a.attrelid=t.typrelid and a.attnum>0 and not a.attisdropped))::text
  from pg_catalog.pg_type t join pg_catalog.pg_namespace n on n.oid=t.typnamespace
  where n.nspname in ('public','app_private') and t.typtype in ('e','d','c','r')
    and (t.typtype<>'c' or (select c.relkind from pg_catalog.pg_class c where c.oid=t.typrelid)='c')
  union all
  select 'sequences',n.nspname||'.'||c.relname,
    jsonb_build_array(pg_catalog.format_type(s.seqtypid,null),s.seqstart,s.seqincrement,s.seqmin,s.seqmax,
      s.seqcycle,s.seqcache,pg_catalog.pg_get_userbyid(c.relowner),
      (select tn.nspname||'.'||tc.relname||'.'||ta.attname from pg_catalog.pg_depend d
         join pg_catalog.pg_class tc on tc.oid=d.refobjid
         join pg_catalog.pg_namespace tn on tn.oid=tc.relnamespace
         join pg_catalog.pg_attribute ta on ta.attrelid=d.refobjid and ta.attnum=d.refobjsubid
       where d.classid='pg_class'::regclass and d.objid=c.oid and d.deptype in ('a','i') limit 1))::text
  from pg_catalog.pg_sequence s join pg_catalog.pg_class c on c.oid=s.seqrelid
  join pg_catalog.pg_namespace n on n.oid=c.relnamespace
  where n.nspname in ('public','app_private')
  union all
  select 'extensions',e.extname,jsonb_build_array(e.extversion,e.extnamespace::regnamespace::text)::text
  from pg_catalog.pg_extension e
  union all
  select 'cron_jobs',j.jobname,jsonb_build_array(j.schedule,j.command,j.active)::text
  from cron.job j
  ) metadata where settings.path=''
)
select section,count(*) as objects,md5(string_agg(key||'='||value,E'\n' order by key,value)) as fingerprint
from objects group by section order by section;

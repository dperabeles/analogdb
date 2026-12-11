-- Only for an EMPTY Supabase-managed foundation, never for an existing app.
-- No DROP, ALTER of application data, API secret, user identity or remote setting.
do $$
begin
  if current_setting('analog.bootstrap_mode',true) is distinct from 'empty-local'
     or to_regclass('public.profiles') is not null
     or to_regnamespace('app_private') is not null then
    raise exception 'Refusing to reconstruct a non-empty application';
  end if;
  if to_regclass('auth.users') is null or to_regclass('auth.sessions') is null then
    raise exception 'Supabase Auth foundation is required';
  end if;
  if not exists (select 1 from information_schema.columns where table_schema='auth'
      and table_name='sessions' and column_name='not_after') then
    raise exception 'Incompatible Auth sessions foundation';
  end if;
  if not exists (select 1 from pg_roles where rolname='analog_profile_identity_executor') then
    create role analog_profile_identity_executor nologin noinherit nobypassrls;
  elsif exists (select 1 from pg_roles where rolname='analog_profile_identity_executor'
      and (rolcanlogin or rolinherit or rolbypassrls or rolsuper)) then
    raise exception 'Unexpected identity executor privileges';
  end if;
end $$;
grant analog_profile_identity_executor to postgres;
create extension if not exists pg_cron;
create extension if not exists pg_net with schema public;

-- Supabase's managed foundation can pre-grant defaults to API roles. pg_dump
-- records the source object's ACL, not revocations of a DIFFERENT target's
-- creation defaults. Clear both scopes before creating application objects;
-- schema.sql then restores each captured ACL and its final public defaults.
alter default privileges for role postgres revoke all on tables from anon,authenticated,service_role; -- secret-scan: allow (Postgres role name, no value)
alter default privileges for role postgres revoke all on sequences from anon,authenticated,service_role; -- secret-scan: allow (Postgres role name, no value)
alter default privileges for role postgres revoke all on functions from anon,authenticated,service_role; -- secret-scan: allow (Postgres role name, no value)
alter default privileges for role postgres in schema public revoke all on tables from anon,authenticated,service_role; -- secret-scan: allow (Postgres role name, no value)
alter default privileges for role postgres in schema public revoke all on sequences from anon,authenticated,service_role; -- secret-scan: allow (Postgres role name, no value)
alter default privileges for role postgres in schema public revoke all on functions from anon,authenticated,service_role; -- secret-scan: allow (Postgres role name, no value)

-- The executor has no Auth-table privileges. Session checks stay in the
-- explicitly postgres-owned helpers from the captured schema.

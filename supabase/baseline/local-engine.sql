-- LOCAL ONLY. Runs as supabase_admin, outside a transaction (ALTER SYSTEM
-- cannot run inside one), before local-guard.sql.
-- The local Supabase image crashes (SIGSEGV) when EXECUTE is denied to anon or
-- authenticated while supautils.hint_roles is set: the supautils bug reported
-- upstream (github.com/supabase/supautils/issues/214). An empty list only drops
-- the role hint from the error message; privileges and SQLSTATE stay the same.
alter system set supautils.hint_roles = '';
select pg_reload_conf();

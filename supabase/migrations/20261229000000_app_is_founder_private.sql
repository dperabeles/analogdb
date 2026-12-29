-- app_is_founder(uuid) answered any signed-in account about any other one.
-- No client calls it: only the three admin-action functions do, and they run
-- as their owner, so they keep working without this grant.
set local lock_timeout = '5s';

revoke execute on function public.app_is_founder(uuid) from public, anon, authenticated;

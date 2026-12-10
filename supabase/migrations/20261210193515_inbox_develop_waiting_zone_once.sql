-- The inbox took ~5 s to open for an account with many «To Develop» rolls.
-- CTE z was inlined, so app_private.inbox_zone() (an exists over
-- pg_timezone_names, ~55 ms) ran twice per roll. Materializing z computes
-- the zone once per call. Same rows, same order.
create or replace function app_private.inbox_develop_waiting(p_uid uuid, p_now timestamp with time zone)
 returns table(roll_id bigint, started_at timestamp with time zone)
 language sql
 stable security definer
 set search_path to ''
as $function$
  with z as materialized (
    select app_private.inbox_zone(p_uid) as zone,
           (select a.activated_at from public.inbox_accounts a where a.user_id = p_uid) as activated_at
  )
  select r.id, coalesce(r.marked_to_develop_at, z.activated_at)
  from public.rolls r, z
  where r.owner_user_id = p_uid and r.status = 'To Develop'
    and (p_now at time zone z.zone)::date
        >= (coalesce(r.marked_to_develop_at, z.activated_at) at time zone z.zone)::date + 14
  order by 2, r.id;
$function$;

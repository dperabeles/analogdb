-- The day a film reaches the lab, is developed and is archived.
--
-- "In Camera" and "To Develop" already have their day (started, finished).
-- The other three stages get a date column each. The app sends the person's
-- local day in the same update that changes the status, also when the change
-- waits offline; when a client sends none (the web), the trigger writes
-- today in the owner's time zone. Going back to an earlier stage clears the
-- dates of the stages after it and keeps the day of the one it returns to. Only status changes fill a date: a film
-- inserted already developed or archived (an import) keeps what it brings,
-- so no date is invented. Films that passed these stages before this change
-- stay without a date: it was never recorded.

alter table public.rolls
  add column in_lab_on date,
  add column developed_on date,
  add column archived_on date;

create or replace function app_private.rolls_status_dates()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_rank int := case new.status
    when 'In Camera' then 1
    when 'To Develop' then 2
    when 'In Development' then 3
    when 'Developed' then 4
    when 'Archived' then 5
  end;
  v_today date;
begin
  if new.status is not distinct from old.status or v_rank is null then
    return new;
  end if;

  select (now() at time zone coalesce(p.timezone, 'UTC'))::date
    into v_today
    from public.profiles p
   where p.user_id = new.owner_user_id;
  v_today := coalesce(v_today, (now() at time zone 'UTC')::date);

  -- The stage it enters keeps a day it already has (going back after a
  -- mis-tap) or the client's day; only an empty one takes today.
  if v_rank = 3 and new.in_lab_on is null then
    new.in_lab_on := v_today;
  elsif v_rank = 4 and new.developed_on is null then
    new.developed_on := v_today;
  elsif v_rank = 5 and new.archived_on is null then
    new.archived_on := v_today;
  end if;

  -- The stages after it have not happened (again) yet.
  if v_rank < 3 then new.in_lab_on := null; end if;
  if v_rank < 4 then new.developed_on := null; end if;
  if v_rank < 5 then new.archived_on := null; end if;
  return new;
end;
$$;

revoke all on function app_private.rolls_status_dates() from public;

create trigger rolls_status_dates
  before update of status, in_lab_on, developed_on, archived_on on public.rolls
  for each row execute function app_private.rolls_status_dates();

-- ── rolls_flat: "IN LAB", "DEVELOPED", "ARCHIVED" ─────────────────────────
-- Appended after the last column, from each base's live definition, as in
-- 20261202165823.
do $migration$
declare
  v_def text := pg_get_viewdef('public.rolls_flat'::regclass, true);
  v_anchor text := $a$ AS "PLACES"$a$;
  v_count int;
begin
  v_count := (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor);
  if v_count <> 1 then
    raise exception 'rolls_flat inesperada: el ancla aparece % veces', v_count;
  end if;
  v_def := replace(v_def, v_anchor, v_anchor || $b$,
    to_char(r.in_lab_on::timestamp with time zone, 'YYYY-MM-DD'::text) AS "IN LAB",
    to_char(r.developed_on::timestamp with time zone, 'YYYY-MM-DD'::text) AS "DEVELOPED",
    to_char(r.archived_on::timestamp with time zone, 'YYYY-MM-DD'::text) AS "ARCHIVED"$b$);
  execute 'create or replace view public.rolls_flat with (security_invoker = true) as ' || v_def;
end
$migration$;

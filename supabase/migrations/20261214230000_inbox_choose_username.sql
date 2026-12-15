-- «Choose your username»: accounts from before the username was required get
-- a notice in their inbox. It is born once per account without a name, is
-- resolved the moment the name is saved, and a deleted one does not come
-- back. No push: push_enqueue only sends develop_reminder and policy_change.

-- Swapping the checks locks the table: give up instead of queueing every
-- inbox read behind a long evaluation.
set local lock_timeout = '5s';

alter table public.inbox_notices drop constraint inbox_notices_kind_check;
alter table public.inbox_notices add constraint inbox_notices_kind_check
  check (kind = any (array['develop_reminder', 'missing_camera', 'missing_lens', 'missing_lab',
                           'camera_lens_question', 'backlog_incomplete', 'policy_change',
                           'choose_username']));

-- Like the account-wide reminders, it is about no roll, camera or policy.
alter table public.inbox_notices drop constraint inbox_notices_subject;
alter table public.inbox_notices add constraint inbox_notices_subject check (
  case
    when kind = 'camera_lens_question' then roll_id is null and camera_id is not null and policy_id is null
    when kind = 'policy_change' then roll_id is null and camera_id is null and policy_id is not null
    when kind = any (array['develop_reminder', 'backlog_incomplete', 'choose_username'])
      then roll_id is null and camera_id is null and policy_id is null
    else roll_id is not null and camera_id is null and policy_id is null
  end);

create or replace function app_private.inbox_has_username(p_uid uuid)
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  select exists (select 1 from app_private.profile_identities i
                 where i.user_id = p_uid and i.username is not null);
$function$;

create or replace function app_private.inbox_eval_username(p_uid uuid, p_now timestamp with time zone)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  if app_private.inbox_has_username(p_uid) then
    return;
  end if;
  -- One per account: the identity index stops a second one, and a deleted
  -- one keeps its row, so it is not born again.
  insert into public.inbox_notices (owner_user_id, kind, detected_at, shown_at, rang_at)
  values (p_uid, 'choose_username', p_now, p_now, p_now)
  on conflict do nothing;
end;
$function$;

create or replace function app_private.inbox_evaluate(p_uid uuid, p_now timestamp with time zone default now())
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  if not exists (select 1 from public.inbox_accounts a where a.user_id = p_uid) then
    return;
  end if;
  perform pg_advisory_xact_lock(hashtext('inbox:' || p_uid::text));
  perform app_private.inbox_eval_gaps(p_uid, p_now);
  perform app_private.inbox_eval_backlog(p_uid, p_now);
  perform app_private.inbox_eval_develop(p_uid, p_now);
  perform app_private.inbox_eval_username(p_uid, p_now);
  perform app_private.inbox_resolve(p_uid, p_now);
  perform app_private.inbox_cleanup(p_uid, p_now);
  update public.inbox_accounts
     set last_evaluated_on = app_private.inbox_local_date(p_uid, p_now),
         last_error = null, last_error_at = null
   where user_id = p_uid;
end;
$function$;

create or replace function app_private.inbox_resolve(p_uid uuid, p_now timestamp with time zone)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  with g as materialized (
    select g.kind, g.roll_id, g.camera_id from app_private.inbox_roll_gaps(p_uid) g where not g.is_old
  ),
  cur as (
    select n.id,
           exists (select 1 from g where g.kind = n.kind
                     and g.roll_id is not distinct from n.roll_id
                     and g.camera_id is not distinct from n.camera_id) as holds
    from public.inbox_notices n
    where n.owner_user_id = p_uid and n.shown_at is not null
      and n.kind in ('missing_camera', 'missing_lens', 'missing_lab', 'camera_lens_question')
  )
  update public.inbox_notices n
     set resolved_at = case when c.holds then null else p_now end,
         rang_at = case when c.holds then p_now else n.rang_at end,
         read_at = case when c.holds then null else n.read_at end,
         -- Missing again after being fixed is new: a deleted notice comes back.
         dismissed_at = case when c.holds then null else n.dismissed_at end
    from cur c
   where c.id = n.id
     and c.holds = (n.resolved_at is not null);  -- solo los que cambian de estado

  update public.inbox_notices n
     set resolved_at = p_now
   where n.owner_user_id = p_uid and n.kind = 'backlog_incomplete'
     and n.resolved_at is null and n.dismissed_at is null
     and not exists (select 1 from app_private.inbox_roll_gaps(p_uid) g where g.is_old);

  update public.inbox_notices n
     set resolved_at = p_now
   where n.owner_user_id = p_uid and n.kind = 'develop_reminder' and n.resolved_at is null
     and (not app_private.inbox_reminders_on(p_uid)
          or not exists (select 1 from app_private.inbox_develop_waiting(p_uid, p_now)));

  update public.inbox_notices n
     set resolved_at = p_now
   where n.owner_user_id = p_uid and n.kind = 'choose_username' and n.resolved_at is null
     and app_private.inbox_has_username(p_uid);
end;
$function$;

-- Saving the name closes the notice in the same transaction: the inbox
-- count drops at once instead of at the next evaluation.
create or replace function app_private.inbox_username_chosen()
 returns trigger
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  if new.username is not null then
    update public.inbox_notices n
       set resolved_at = now()
     where n.owner_user_id = new.user_id and n.kind = 'choose_username' and n.resolved_at is null;
  end if;
  return null;
end;
$function$;

create trigger inbox_username_chosen
  after insert or update of username on app_private.profile_identities
  for each row execute function app_private.inbox_username_chosen();

revoke all on function app_private.inbox_has_username(uuid) from public, anon, authenticated;
revoke all on function app_private.inbox_eval_username(uuid, timestamp with time zone) from public, anon, authenticated;
revoke all on function app_private.inbox_username_chosen() from public, anon, authenticated;

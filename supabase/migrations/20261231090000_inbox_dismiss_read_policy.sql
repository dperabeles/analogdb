-- A policy notice marked read can be deleted without opening its page.
-- Until now it also had to be opened: «mark all read» and then «delete read»
-- left it in the inbox, which looked like a delete that failed. An unread one
-- still stays pinned at the top. The row is kept when deleted, with when it
-- was shown, read and, if it was, opened: the record that the person was told.

create or replace function public.inbox_dismiss(p_ids uuid[])
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := app_private.inbox_caller();
  v_count integer;
begin
  if p_ids is null or cardinality(p_ids) > 500 then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;
  update public.inbox_notices n
     set dismissed_at = now()
   where n.owner_user_id = v_uid and n.id = any (p_ids)
     and n.dismissed_at is null and (n.read_at is not null or (n.resolved_at is not null and n.kind <> 'policy_change'));
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

create or replace function public.inbox_dismiss_read()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := app_private.inbox_caller();
  v_count integer;
begin
  update public.inbox_notices n
     set dismissed_at = now()
   where n.owner_user_id = v_uid
     and n.dismissed_at is null and (n.read_at is not null or (n.resolved_at is not null and n.kind <> 'policy_change'))
     and n.shown_at is not null;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.inbox_dismiss(uuid[]), public.inbox_dismiss_read() from public, anon;
grant execute on function public.inbox_dismiss(uuid[]), public.inbox_dismiss_read() to authenticated;

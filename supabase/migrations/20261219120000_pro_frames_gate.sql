-- Writing frames (roll_exposures insert and update) requires Pro. Reading
-- and deleting them do not: an account without Pro keeps seeing, exporting
-- and deleting the frames it has. Apply after every approved account has
-- its entitlement (20261219100000_pro_entitlements).
--
-- current_user_has_pro() takes no argument, so nobody can ask about another
-- account.
set local lock_timeout = '5s';

create function public.current_user_has_pro() returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and app_private.has_pro(auth.uid())
$$;
revoke all on function public.current_user_has_pro() from public, anon;
grant execute on function public.current_user_has_pro() to authenticated;

drop policy "roll_exposures_owner_insert" on public.roll_exposures;
create policy "roll_exposures_owner_insert" on public.roll_exposures for insert with check (
  exists (
    select 1
    from public.rolls r
    join public.profiles p on p.user_id = auth.uid()
    where r.id = roll_exposures.roll_id and r.owner_user_id = auth.uid() and p.status = 'approved'
  )
  and (select public.current_user_has_pro())
);

drop policy "roll_exposures_owner_update" on public.roll_exposures;
create policy "roll_exposures_owner_update" on public.roll_exposures for update using (
  exists (
    select 1
    from public.rolls r
    join public.profiles p on p.user_id = auth.uid()
    where r.id = roll_exposures.roll_id and r.owner_user_id = auth.uid() and p.status = 'approved'
  )
  and (select public.current_user_has_pro())
) with check (
  exists (
    select 1
    from public.rolls r
    join public.profiles p on p.user_id = auth.uid()
    where r.id = roll_exposures.roll_id and r.owner_user_id = auth.uid() and p.status = 'approved'
  )
  and (select public.current_user_has_pro())
);

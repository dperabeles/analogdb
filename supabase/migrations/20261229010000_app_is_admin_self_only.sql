-- app_is_admin(uuid) answered any signed-in account about any other one. The
-- access rules need it, so it stays callable, but a signed-in account only
-- gets an answer about itself. Jobs with nobody signed in keep asking about
-- any account.
set local lock_timeout = '5s';

create or replace function public.app_is_admin(p_user_id uuid default auth.uid()) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select (auth.uid() is null or p_user_id = auth.uid())
     and exists (select 1 from user_roles ur where ur.user_id = p_user_id and ur.role = 'admin');
$$;

-- Earned achievement ranks, one row per achievement and rank an account
-- reached. The phone computes achievements from the archive; this table keeps
-- what was earned so a rank never drops when a film is deleted or edited, and
-- so the "new rank" moment shows once, also on another phone.
--
-- Private per account. Accounts write their own rows only while the
-- 'achievements' feature is on for them (closed for everyone at first). The
-- day a rank was earned is fixed once written: only seen_at can change, and
-- rows are never deleted through the API. Deleting the account cascades.

create table public.achievement_ranks (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(user_id) on delete cascade,
  achievement_id text not null
    constraint achievement_ranks_achievement_id_check
    check (achievement_id ~ '^[a-z0-9_]{2,40}$'),
  rank smallint not null
    constraint achievement_ranks_rank_check check (rank between 0 and 5),
  earned_on date not null,
  seen_at timestamptz,
  created_at timestamptz not null default now(),
  constraint achievement_ranks_user_achievement_rank_key
    unique (user_id, achievement_id, rank)
);

comment on table public.achievement_ranks is
  'Private earned achievement ranks (0 base .. 5 platinum): the day each was earned and when its owner saw it.';

alter table public.achievement_ranks enable row level security;

create policy achievement_ranks_select_own on public.achievement_ranks
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy achievement_ranks_insert_own on public.achievement_ranks
  for insert to authenticated
  with check (user_id = (select auth.uid())
              and (select 'achievements' = any (public.my_features())));

create policy achievement_ranks_update_own on public.achievement_ranks
  for update to authenticated
  using (user_id = (select auth.uid())
         and (select 'achievements' = any (public.my_features())))
  with check (user_id = (select auth.uid())
              and (select 'achievements' = any (public.my_features())));

revoke all on table public.achievement_ranks from anon, authenticated;
grant select, insert on table public.achievement_ranks to authenticated;
grant update (seen_at) on table public.achievement_ranks to authenticated;
grant all on table public.achievement_ranks to service_role; -- secret-scan: allow (Postgres role name in a grant, no value)

insert into app_private.feature_flags (feature, enabled_for_everyone)
values ('achievements', false)
on conflict (feature) do nothing;

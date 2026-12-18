-- Pro entitlements. Pro is a one-time App Store purchase that lives in the
-- account; beta accounts get it as a gift. One row per grant: 'apple' (a
-- verified App Store transaction) or 'beta'. A refund revokes the row and
-- keeps it, so the history stays. Rows go with the account (cascade).
--
-- While pro_settings.beta_gift_open is on, every account that becomes
-- approved gets the gift; the backfill gives it to every account approved
-- today. my_features() tells the app 'pro' (and 'pro_purchase' when one of
-- the active grants is a purchase), so the app keeps using its per-account
-- cache and works offline as it does for the other features.
--
-- Nothing here is readable or callable by app roles: the purchase functions
-- run as postgres from the Edge Functions.
set local lock_timeout = '5s';

create table app_private.pro_settings (
  singleton            boolean primary key default true check (singleton),
  beta_gift_open       boolean not null default true,
  sandbox_for_everyone boolean not null default false,
  accept_xcode         boolean not null default false
);
insert into app_private.pro_settings default values;

create table app_private.pro_entitlements (
  id                      bigint generated always as identity primary key,
  user_id                 uuid not null references auth.users (id) on delete cascade,
  source                  text not null check (source in ('apple', 'beta')),
  original_transaction_id text unique,
  environment             text check (environment in ('Production', 'Sandbox', 'Xcode')),
  product_id              text,
  granted_at              timestamptz not null default now(),
  revoked_at              timestamptz,
  revoke_reason           text,
  check ((source = 'apple') = (original_transaction_id is not null))
);
create unique index pro_entitlements_one_beta on app_private.pro_entitlements (user_id) where source = 'beta';
create index pro_entitlements_user on app_private.pro_entitlements (user_id);

-- Accounts that may turn on Pro with an App Store sandbox purchase where
-- sandbox_for_everyone is off (production): App Review's demo account and
-- the owner's test accounts.
create table app_private.pro_sandbox_accounts (
  user_id  uuid primary key references auth.users (id) on delete cascade,
  note     text not null,
  added_at timestamptz not null default now()
);

alter table app_private.pro_settings enable row level security;
alter table app_private.pro_entitlements enable row level security;
alter table app_private.pro_sandbox_accounts enable row level security;
revoke all on app_private.pro_settings, app_private.pro_entitlements, app_private.pro_sandbox_accounts
  from public, anon, authenticated;

create function app_private.has_pro(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
           select 1 from public.profiles p
           where p.user_id = p_user and p.status = 'approved'
         )
     and exists (
           select 1 from app_private.pro_entitlements e
           where e.user_id = p_user and e.revoked_at is null
         )
$$;

create function app_private.has_pro_purchase(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select app_private.has_pro(p_user)
     and exists (
           select 1 from app_private.pro_entitlements e
           where e.user_id = p_user and e.source = 'apple' and e.revoked_at is null
         )
$$;

revoke all on function app_private.has_pro(uuid), app_private.has_pro_purchase(uuid)
  from public, anon, authenticated;

create or replace function public.my_features() returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(x.feature order by x.feature), '{}'::text[])
  from (
    select f.feature
    from app_private.feature_flags f
    where auth.uid() is not null
      and app_private.feature_enabled(auth.uid(), f.feature)
    union all
    select 'pro' where auth.uid() is not null and app_private.has_pro(auth.uid())
    union all
    select 'pro_purchase' where auth.uid() is not null and app_private.has_pro_purchase(auth.uid())
  ) x
$$;

-- The gift on approval, only while it is open. Idempotent: an account keeps
-- at most one beta row, revoked or not.
create function app_private.grant_beta_gift() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select s.beta_gift_open from app_private.pro_settings s) then
    insert into app_private.pro_entitlements (user_id, source)
    values (new.user_id, 'beta')
    on conflict (user_id) where source = 'beta' do nothing;
  end if;
  return null;
end $$;
revoke all on function app_private.grant_beta_gift() from public, anon, authenticated;

create trigger pro_beta_gift_on_approval
after insert or update of status on public.profiles
for each row when (new.status = 'approved')
execute function app_private.grant_beta_gift();

-- Every account approved today.
insert into app_private.pro_entitlements (user_id, source)
select p.user_id, 'beta' from public.profiles p
where p.status = 'approved'
on conflict (user_id) where source = 'beta' do nothing;

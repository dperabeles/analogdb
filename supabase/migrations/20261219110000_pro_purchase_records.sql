-- Recording App Store purchases of Pro. The Edge Functions verify Apple's
-- signature first and then call these as postgres; app roles call none of
-- them. A purchase belongs to one account: restoring it from another account
-- works only after the account that made it was deleted. The answer never
-- says which account holds it.
set local lock_timeout = '5s';

create table app_private.apple_notifications (
  notification_uuid       uuid primary key,
  notification_type       text not null,
  subtype                 text,
  original_transaction_id text,
  environment             text not null,
  signed_date             timestamptz,
  received_at             timestamptz not null default now()
);
alter table app_private.apple_notifications enable row level security;
revoke all on app_private.apple_notifications from public, anon, authenticated;

-- Outcomes: not_approved, environment_refused, revoked, already,
-- other_account, transferred, granted.
create function app_private.record_apple_purchase(
  p_user uuid, p_token_user uuid, p_original_transaction_id text,
  p_environment text, p_product_id text, p_revoked boolean
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  s app_private.pro_settings;
  v_row app_private.pro_entitlements;
begin
  if p_user is null or p_original_transaction_id is null then
    raise exception 'record_apple_purchase: user and transaction are required';
  end if;

  if not exists (select 1 from public.profiles p where p.user_id = p_user and p.status = 'approved') then
    return 'not_approved';
  end if;

  select * into s from app_private.pro_settings;
  if not (p_environment = 'Production'
          or (p_environment = 'Sandbox' and (s.sandbox_for_everyone
              or exists (select 1 from app_private.pro_sandbox_accounts x where x.user_id = p_user)))
          or (p_environment = 'Xcode' and s.accept_xcode)) then
    return 'environment_refused';
  end if;

  -- One transaction, one row: serialize concurrent calls for the same id.
  perform pg_advisory_xact_lock(hashtextextended('pro:' || p_original_transaction_id, 0));

  -- Apple signed this transaction as refunded or revoked. The app may hear of
  -- it before any notification does, so revoke the row it granted (kept,
  -- whoever holds it) and grant nothing.
  if p_revoked then
    update app_private.pro_entitlements
       set revoked_at = now(), revoke_reason = 'transaction_revoked'
     where original_transaction_id = p_original_transaction_id and revoked_at is null;
    return 'revoked';
  end if;

  select * into v_row from app_private.pro_entitlements e
  where e.original_transaction_id = p_original_transaction_id;
  if found then
    if v_row.revoked_at is not null then
      return 'revoked';
    end if;
    return case when v_row.user_id = p_user then 'already' else 'other_account' end;
  end if;

  if p_token_user is not null and p_token_user <> p_user
     and exists (select 1 from auth.users u where u.id = p_token_user) then
    return 'other_account';
  end if;

  insert into app_private.pro_entitlements (user_id, source, original_transaction_id, environment, product_id)
  values (p_user, 'apple', p_original_transaction_id, p_environment, p_product_id);

  return case when p_token_user is not null and p_token_user <> p_user then 'transferred' else 'granted' end;
end $$;

-- A refund or revocation from Apple. Keeps the rows; returns how many changed.
create function app_private.revoke_apple_purchase(p_original_transaction_id text, p_reason text)
returns integer
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  update app_private.pro_entitlements
     set revoked_at = now(), revoke_reason = p_reason
   where original_transaction_id = p_original_transaction_id and revoked_at is null;
  get diagnostics n = row_count;
  return n;
end $$;

-- True the first time a notification is seen, false on Apple's retries.
create function app_private.log_apple_notification(
  p_uuid uuid, p_type text, p_subtype text, p_otid text, p_environment text, p_signed timestamptz
) returns boolean
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  insert into app_private.apple_notifications
    (notification_uuid, notification_type, subtype, original_transaction_id, environment, signed_date)
  values (p_uuid, p_type, p_subtype, p_otid, p_environment, p_signed)
  on conflict (notification_uuid) do nothing;
  get diagnostics n = row_count;
  return n = 1;
end $$;

revoke all on function
  app_private.record_apple_purchase(uuid, uuid, text, text, text, boolean),
  app_private.revoke_apple_purchase(text, text),
  app_private.log_apple_notification(uuid, text, text, text, text, timestamptz)
from public, anon, authenticated;

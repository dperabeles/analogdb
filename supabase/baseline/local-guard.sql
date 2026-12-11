-- LOCAL ONLY. Runs as supabase_admin in a fresh local stack before the rest of
-- the bootstrap. A rebuilt base must never reach the network: production's
-- notify_admin_action and push_flush call net.http_post, and cron runs them.
-- Here net.http_post records the call in analog_local.outbound_calls and
-- returns its id; net.http_request_queue stays empty.
do $$
begin
  if current_setting('analog.bootstrap_mode', true) is distinct from 'empty-local'
     or to_regclass('public.profiles') is not null then
    raise exception 'local-guard.sql is only for an empty local reconstruction';
  end if;
end $$;

-- Match production's extensions: the local image ships pg_graphql (production
-- does not have it) and installs pg_net in schema extensions (production: public).
drop extension if exists pg_graphql cascade;
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_net'
             and extnamespace <> 'public'::regnamespace) then
    drop extension pg_net cascade;
  end if;
end $$;
create extension if not exists pg_net with schema public;

create schema if not exists analog_local;
revoke all on schema analog_local from public, anon, authenticated;

create table if not exists analog_local.outbound_calls (
  id bigserial primary key,
  called_at timestamptz not null default now(),
  url text not null,
  body jsonb,
  params jsonb,
  headers jsonb
);
revoke all on analog_local.outbound_calls from public, anon, authenticated;

-- Same signature, owner, SECURITY DEFINER and grants as pg_net 0.20.0's
-- function, so every caller keeps working; only the effect changes.
create or replace function net.http_post(
  url text,
  body jsonb default '{}'::jsonb,
  params jsonb default '{}'::jsonb,
  headers jsonb default '{"Content-Type": "application/json"}'::jsonb,
  timeout_milliseconds integer default 5000
) returns bigint
language plpgsql security definer set search_path = ''
as $local$
declare
  call_id bigint;
begin
  insert into analog_local.outbound_calls(url, body, params, headers)
    values (url, body, params, headers)
    returning id into call_id;
  return call_id;
end
$local$;
comment on function net.http_post(text, jsonb, jsonb, jsonb, integer)
  is 'LOCAL STUB: records the call in analog_local.outbound_calls; nothing leaves the machine.';

-- Catch-all for every pg_net sender (http_get, http_delete and any future
-- one): a row about to enter the queue the background worker sends from is
-- recorded here instead and never inserted.
alter table analog_local.outbound_calls add column if not exists method text;

create or replace function analog_local.hold_outbound_request() returns trigger
language plpgsql security definer set search_path = ''
as $local$
begin
  insert into analog_local.outbound_calls(url, body, params, headers, method)
    values (new.url,
            case when new.body is null then null else to_jsonb(encode(new.body, 'escape')) end,
            null, new.headers, new.method::text);
  return null;
end
$local$;
revoke all on function analog_local.hold_outbound_request() from public, anon, authenticated;

drop trigger if exists zz_local_hold_outbound on net.http_request_queue;
create trigger zz_local_hold_outbound before insert on net.http_request_queue
  for each row execute function analog_local.hold_outbound_request();

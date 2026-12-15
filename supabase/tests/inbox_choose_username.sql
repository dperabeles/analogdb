-- The «choose your username» notice: born once for an account without a
-- username, gone as soon as the name is chosen, a deleted one does not come
-- back, an account with a name never gets it, and nobody reads another
-- account's. Run after inbox_helpers.sql, inside BEGIN / ROLLBACK.

-- An older account: signed up when the username was not required.
create function pg_temp.sin_nombre(p_tag text, p_inbox boolean default true) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid(); was boolean;
begin
  select require_username_for_signup into was from app_private.identity_policy where singleton;
  update app_private.identity_policy set require_username_for_signup = false where singleton;
  insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data,
                          raw_app_meta_data, created_at, updated_at, email_confirmed_at)
  values (v, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_tag || '@buzon.invalid', '{}'::jsonb, '{}'::jsonb, now(), now(), now());
  update app_private.identity_policy set require_username_for_signup = was where singleton;
  if p_inbox then
    insert into public.inbox_accounts (user_id, activated_at) values (v, now() - interval '10 days');
  end if;
  return v;
end $$;

create function pg_temp.aviso(p_uid uuid) returns public.inbox_notices language sql as $$
  select * from public.inbox_notices n where n.owner_user_id = p_uid and n.kind = 'choose_username';
$$;

create function pg_temp.avisos(p_uid uuid) returns integer language sql as $$
  select count(*)::integer from public.inbox_notices n
  where n.owner_user_id = p_uid and n.kind = 'choose_username';
$$;

-- The person chooses a name the way the app does it.
create function pg_temp.elige(p_uid uuid, p_name text) returns void language plpgsql as $$
declare e jsonb; sid uuid := gen_random_uuid();
begin
  -- Editing the profile needs a live session, as in the app.
  insert into auth.sessions (id, user_id, created_at, updated_at) values (sid, p_uid, now(), now());
  perform pg_temp.como(p_uid);
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', sid)::text, true);
  e := app_private.read_profile_edit();
  perform app_private.save_profile_edit(true, p_name, null, null, null, null,
    e -> 'identity' ->> 'revision', (e -> 'preferences' ->> 'updated_at')::timestamptz);
  perform pg_temp.yo();
end $$;

do $$
declare
  a uuid := pg_temp.sin_nombre('cu_a');
  b uuid := pg_temp.sin_nombre('cu_b');
  c uuid := pg_temp.sin_nombre('cu_c');
  n uuid := pg_temp.buzon_user('cu_n');
  d uuid := pg_temp.sin_nombre('cu_d');
  x uuid := pg_temp.sin_nombre('cu_x', false);
  v integer;
  p jsonb;
begin
  insert into public.inbox_accounts (user_id, activated_at) values (n, now() - interval '10 days');

  -- born: an account without a name gets it, shown and unread; with a name, never.
  perform app_private.inbox_evaluate(a, now());
  perform app_private.inbox_evaluate(n, now());
  assert pg_temp.avisos(a) = 1, 'born: one notice';
  assert (pg_temp.aviso(a)).shown_at is not null, 'born: shown';
  assert (pg_temp.aviso(a)).read_at is null and (pg_temp.aviso(a)).resolved_at is null, 'born: open';
  assert pg_temp.avisos(n) = 0, 'with a name: none';
  -- an account that never opened the inbox is not evaluated.
  perform app_private.inbox_evaluate(x, now());
  assert pg_temp.avisos(x) = 0, 'no inbox: none';
  assert app_private.inbox_unread(a) = 1, 'born: counts as unread, got ' || app_private.inbox_unread(a);

  -- no push: the outbox only carries reminders and policy changes.
  assert not exists (select 1 from app_private.push_outbox o where o.notice_id = (pg_temp.aviso(a)).id),
    'no push';

  -- once: evaluating again changes nothing.
  perform app_private.inbox_evaluate(a, now() + interval '1 day');
  assert pg_temp.avisos(a) = 1, 'once: still one';

  -- the payload carries it, and the person reads it as theirs.
  perform pg_temp.como(a);
  p := public.inbox_list();
  perform pg_temp.yo();
  assert exists (select 1 from jsonb_array_elements(p -> 'notices') e
                 where e ->> 'kind' = 'choose_username' and not (e ->> 'resolved')::boolean),
    'payload: listed open';

  -- isolation: B sees only its own notice, never A's.
  perform app_private.inbox_evaluate(b, now());
  perform pg_temp.como(b);
  p := public.inbox_list();
  -- control: B does see its own, so a zero for A means hidden, not unreadable.
  assert (select count(*) from public.inbox_notices where owner_user_id = b) = 1, 'isolation: B sees its own';
  assert (select count(*) from public.inbox_notices where owner_user_id = a) = 0, 'isolation: rls hides A';
  perform pg_temp.yo();
  assert exists (select 1 from jsonb_array_elements(p -> 'notices') e
                 where e ->> 'id' = (pg_temp.aviso(b)).id::text and not (e ->> 'resolved')::boolean),
    'isolation: payload has B''s own';
  assert not exists (select 1 from jsonb_array_elements(p -> 'notices') e
                     where e ->> 'id' = (pg_temp.aviso(a)).id::text), 'isolation: payload';

  -- resolved on choosing: the moment the name is saved, without waiting.
  perform pg_temp.elige(a, 'cu_elegido');
  assert (pg_temp.aviso(a)).resolved_at is not null, 'chosen: resolved at once';
  assert app_private.inbox_unread(a) = 0, 'chosen: no longer unread';
  perform app_private.inbox_evaluate(a, now() + interval '2 days');
  assert (pg_temp.aviso(a)).resolved_at is not null, 'chosen: stays resolved';
  assert pg_temp.avisos(a) = 1, 'chosen: not born again';

  -- inbox_resolve also closes one whose name arrived some other way.
  perform app_private.inbox_evaluate(c, now());
  perform pg_temp.elige(c, 'cu_otro');
  update public.inbox_notices set resolved_at = null where id = (pg_temp.aviso(c)).id;
  perform app_private.inbox_resolve(c, now());
  assert (pg_temp.aviso(c)).resolved_at is not null, 'resolve: closes it';

  -- the update path: an identity row whose name is still empty.
  insert into app_private.profile_identities (user_id, username) values (d, null);
  perform app_private.inbox_evaluate(d, now());
  assert pg_temp.avisos(d) = 1, 'empty row: born';
  perform pg_temp.elige(d, 'cu_vacio');
  assert (pg_temp.aviso(d)).resolved_at is not null, 'empty row: resolved on update';

  -- deleted stays deleted: read, then deleted, it does not come back.
  perform pg_temp.como(b);
  perform public.inbox_mark(array[(pg_temp.aviso(b)).id], true);
  v := public.inbox_dismiss(array[(pg_temp.aviso(b)).id]);
  perform pg_temp.yo();
  assert v = 1, 'dismiss: one deleted';
  perform app_private.inbox_evaluate(b, now() + interval '3 days');
  assert pg_temp.avisos(b) = 1, 'dismiss: no second notice';
  assert (pg_temp.aviso(b)).dismissed_at is not null, 'dismiss: still deleted';
  -- unresolved, its row is kept past 90 days: that is what stops a rebirth.
  perform app_private.inbox_evaluate(b, now() + interval '100 days');
  assert pg_temp.avisos(b) = 1 and (pg_temp.aviso(b)).dismissed_at is not null, 'dismiss: kept after 90 days';

  -- cleanup: a resolved one goes after 90 days, and is not born again.
  perform app_private.inbox_evaluate(a, now() + interval '91 days');
  assert pg_temp.avisos(a) = 0, 'cleanup: gone after 90 days';
  perform app_private.inbox_evaluate(a, now() + interval '92 days');
  assert pg_temp.avisos(a) = 0, 'cleanup: not born again';

  raise exception 'RESULTADO: OK';
end $$;

-- app_is_founder is not for clients (20261229000000). Run inside BEGIN /
-- ROLLBACK after film_inventory_helpers.sql. Synthetic accounts only.
do $$
declare
  adm uuid; boss uuid; plain uuid; msg text;
begin
  adm := pg_temp.inv_user('fpa');
  boss := pg_temp.inv_user('fpb');
  plain := pg_temp.inv_user('fpc');
  insert into public.user_roles (user_id, role, is_founder) values (adm, 'admin', false), (boss, 'admin', true)
    on conflict (user_id) do update set role = excluded.role, is_founder = excluded.is_founder;

  -- Nobody signed in can ask, about themselves or anyone else.
  perform pg_temp.como(plain);
  perform pg_temp.espera_error(format('select public.app_is_founder(%L)', boss), '42501');
  perform pg_temp.espera_error(format('select public.app_is_founder(%L)', plain), '42501');
  perform pg_temp.yo();
  perform pg_temp.como(adm);
  perform pg_temp.espera_error(format('select public.app_is_founder(%L)', boss), '42501');

  -- The admin actions still tell a founder apart.
  begin
    perform public.request_admin_action('demote_from_admin', boss, null);
    msg := 'no error';
  exception when others then msg := sqlerrm;
  end;
  assert msg = 'founder admin cannot be demoted', 'the founder stays protected: ' || msg;
  assert (public.request_admin_action('promote_to_admin', plain, null)).target_user_id = plain, 'an admin still opens an action';
  perform pg_temp.yo();

  assert not has_function_privilege('anon', 'public.app_is_founder(uuid)', 'execute'), 'nor anyone signed out';
  assert has_function_privilege('service_role', 'public.app_is_founder(uuid)', 'execute'), 'the server still can'; -- secret-scan: allow (Postgres role name, no value)
end $$;

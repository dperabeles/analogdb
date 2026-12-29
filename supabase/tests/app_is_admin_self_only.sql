-- app_is_admin only answers about the account that asks (20261229010000).
-- Run inside BEGIN / ROLLBACK after film_inventory_helpers.sql. Synthetic
-- accounts only.
do $$
declare
  adm uuid; plain uuid;
begin
  adm := pg_temp.inv_user('ias');
  plain := pg_temp.inv_user('ibs');
  insert into public.user_roles (user_id, role, is_founder) values (adm, 'admin', false)
    on conflict (user_id) do update set role = excluded.role, is_founder = excluded.is_founder;

  perform pg_temp.como(plain);
  assert public.app_is_admin(adm) is false, 'nobody learns that another account is an admin';
  assert public.app_is_admin() is false and public.app_is_admin(plain) is false, 'and a plain account is not one';
  assert (select count(*) from public.profiles) = 1, 'a plain account still reads only its own profile';
  perform pg_temp.yo();

  perform pg_temp.como(adm);
  assert public.app_is_admin() and public.app_is_admin(adm), 'an admin still is one to itself';
  assert (select count(*) from public.profiles where user_id = plain) = 1, 'and still reads the accounts to review';
  perform pg_temp.yo();

  assert not has_function_privilege('anon', 'public.app_is_admin(uuid)', 'execute'), 'nobody signed out can ask';
end $$;

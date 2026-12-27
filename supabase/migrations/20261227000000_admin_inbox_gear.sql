-- The admin's counter also counts the makers, cameras and lenses waiting for review
-- (ANA-218). Typed gear without a model is not counted: it is optional upkeep, and it
-- would keep the counter lit for good.

create or replace function public.admin_inbox()
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  v_labs    int;
  v_roles   int;
  v_films   int;
  v_makers  int;
  v_cameras int;
  v_lenses  int;
begin
  -- No se lanza a propósito: se responde diciendo QUÉ pasa.
  if not public.app_is_admin(auth.uid()) then
    return jsonb_build_object(
      'total', 0,
      'items', jsonb_build_object(),
      'es_admin', false
    );
  end if;

  select count(*) into v_labs    from public.labs          where status = 'pending';
  select count(*) into v_roles   from public.admin_actions where status = 'pending';
  select count(*) into v_films   from public.film_stocks   where status = 'pending';
  select count(*) into v_makers  from public.manufacturers where status = 'pending';
  select count(*) into v_cameras from public.camera_models where status = 'pending';
  select count(*) into v_lenses  from public.lens_models   where status = 'pending';

  return jsonb_build_object(
    'total', v_labs + v_roles + v_films + v_makers + v_cameras + v_lenses,
    'items', jsonb_build_object(
      'labs_pending',    v_labs,
      'role_requests',   v_roles,
      'films_pending',   v_films,
      'makers_pending',  v_makers,
      'cameras_pending', v_cameras,
      'lenses_pending',  v_lenses
    ),
    'es_admin', true
  );
end $function$;

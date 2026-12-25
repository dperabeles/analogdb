-- A lens can be used on other mounts with an adapter: its owner says which
-- ones, and the app offers it with the cameras of those mounts (ANA-218).
-- The names are the ones of the mount catalogue, so renaming, merging or
-- undoing a merge of a mount carries them.
--
-- Older apps never send the column and leave it as it is.
alter table public.lenses
  add column adapted_mounts text[] not null default '{}';

comment on column public.lenses.adapted_mounts is
  'Other mounts the owner uses this lens on with an adapter, by catalogue name. Only the owner sees it (RLS).';

-- Each name as the catalogue writes it, once, in the order given. Its own
-- mount and the built-in lens say nothing and are left out. A merged name (a
-- cached catalogue) is its target. A name the catalogue does not have, or
-- none, is refused.
create function app_private.lens_adapted_mounts() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_name text;
  v_live text;
  v_own text;
  v_out text[] := '{}';
begin
  if cardinality(new.adapted_mounts) > 200 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  v_own := app_private.manufacturer_key(
    coalesce(app_private.lens_mount_named(new.mount), new.mount));
  foreach v_name in array coalesce(new.adapted_mounts, '{}') loop
    v_live := app_private.lens_mount_named(v_name);
    if v_live is null then
      raise exception 'invalid_input' using errcode = 'P1103';
    end if;
    if v_live <> all (v_out)
       and app_private.manufacturer_key(v_live) not in (v_own, 'lenteintegrado') then
      v_out := v_out || v_live;
    end if;
  end loop;
  -- A null list is left for the column to refuse.
  if new.adapted_mounts is not null then new.adapted_mounts := v_out; end if;
  return new;
end;
$$;

-- The name in use of a mount written this way: the approved one first, then
-- where a merged one went. Null when the catalogue has neither.
create function app_private.lens_mount_named(p_name text) returns text
language sql stable security definer set search_path = '' as $$
  select live.name
    from public.lens_mounts m
    join public.lens_mounts live on live.id = app_private.lens_mount_live(m.id)
   where app_private.manufacturer_key(p_name) <> ''
     and app_private.manufacturer_key(m.name) = app_private.manufacturer_key(p_name)
   order by (m.status = 'approved') desc, m.id
   limit 1
$$;

revoke all on function app_private.lens_adapted_mounts() from public;
revoke all on function app_private.lens_mount_named(text) from public;

create trigger lenses_adapted_mounts
  before insert or update of adapted_mounts, mount on public.lenses
  for each row execute function app_private.lens_adapted_mounts();

CREATE OR REPLACE FUNCTION public.admin_lens_mount_update(p_id bigint, p_name text) RETURNS bigint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_before public.lens_mounts;
  v_after public.lens_mounts;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_change bigint;
begin
  if v_name = '' or length(v_name) > 60 or app_private.manufacturer_key(v_name) = '' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_before from public.lens_mounts where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_before.status = 'merged' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.lens_mounts set name = v_name where id = p_id returning * into v_after;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.camera_models_follow(
    array(select id from public.camera_models where mount_id = p_id));
  update public.lenses
     set adapted_mounts = array_replace(adapted_mounts, v_before.name, v_name)
   where v_before.name = any (adapted_mounts);
  insert into public.catalog_changes (entity, entity_id, action, before, after, changed_by)
  values ('lens_mount', p_id, 'edit', app_private.lens_mount_snapshot(v_before),
          app_private.lens_mount_snapshot(v_after), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;

CREATE OR REPLACE FUNCTION public.admin_lens_mount_merge(p_from bigint, p_into bigint) RETURNS bigint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.lens_mounts;
  v_into public.lens_mounts;
  v_models bigint[];
  v_lenses jsonb;
  v_change bigint;
begin
  if p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_from from public.lens_mounts where id = p_from for update;
  select * into v_into from public.lens_mounts where id = p_into for update;
  if v_from.id is null or v_into.id is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_from.status = 'merged' or v_into.status <> 'approved' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  v_models := array(select id from public.camera_models where mount_id = p_from);
  update public.camera_models set mount_id = p_into where mount_id = p_from;
  update public.lens_mounts set status = 'merged', merged_into = p_into where id = p_from;
  perform app_private.camera_models_follow(v_models);
  -- The lenses used on it with an adapter: their trigger reads the merged
  -- name as its target. Both lists are kept, so undoing leaves alone a list
  -- its owner changed after.
  with held as materialized (
    select id, adapted_mounts as before from public.lenses
     where v_from.name = any (adapted_mounts) for update
  ), followed as (
    update public.lenses l set adapted_mounts = held.before
      from held where l.id = held.id
    returning l.id, held.before, l.adapted_mounts as after
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', id, 'before', to_jsonb(before), 'after', to_jsonb(after)) order by id), '[]')
    into v_lenses from followed;
  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('lens_mount', p_from, 'merge', p_into, app_private.lens_mount_snapshot(v_from),
          app_private.lens_mount_snapshot((select m from public.lens_mounts m where m.id = p_from)),
          jsonb_build_object('models', to_jsonb(v_models), 'lenses', v_lenses), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;

CREATE OR REPLACE FUNCTION public.admin_lens_mount_undo_merge(p_change_id bigint) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
  v_models bigint[];
begin
  select * into v_change from public.catalog_changes
   where id = p_change_id and entity = 'lens_mount' and action = 'merge'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_change.undone_at is not null then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  update public.lens_mounts set status = 'approved', merged_into = null
   where id = v_change.entity_id and status = 'merged' and merged_into = v_change.target_id;
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  v_models := array(select (x)::bigint from jsonb_array_elements_text(v_change.moved -> 'models') x);
  update public.camera_models set mount_id = v_change.entity_id
   where mount_id = v_change.target_id and id = any (v_models);
  perform app_private.camera_models_follow(v_models);
  update public.lenses l
     set adapted_mounts = array(select jsonb_array_elements_text(x -> 'before'))
    from jsonb_array_elements(coalesce(v_change.moved -> 'lenses', '[]')) x
   where l.id = (x ->> 'id')::bigint and to_jsonb(l.adapted_mounts) = x -> 'after';
  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;

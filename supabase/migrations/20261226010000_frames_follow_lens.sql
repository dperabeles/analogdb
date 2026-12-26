-- A frame shows its lens as it is now.
--
-- roll_exposures kept a copy of the lens description that a later rename never
-- touched, so a roll said one name and its frames another. Now:
--   * a frame with a lens always describes that lens as it is today;
--   * 'roll_default' frames use the lens of the roll, and follow it when the
--     roll changes lens;
--   * 'frame_selected' frames keep the lens chosen for them, whatever the roll
--     does.
-- A deleted lens still leaves its last description on the frame, as before:
-- the key is empty and nothing here rewrites it. A roll left without a lens
-- does not take the lens away from its frames.

create or replace function public.preserve_exposure_lens() returns trigger
    language plpgsql
    set search_path to 'public', 'pg_temp'
    as $$
declare
  v_roll_lens bigint;
  v_now jsonb;
begin
  if TG_OP = 'DELETE' then
    -- Legacy clients do not know a lens-only frame contains data. Reject direct
    -- deletion; parent-roll cascades remain valid because the parent is gone.
    if old.lens_source is not null and exists(select 1 from public.rolls where id=old.roll_id) then
      raise exception 'This frame contains lens metadata; use a lens-aware client' using errcode='23514';
    end if;
    return old;
  end if;
  if TG_OP = 'UPDATE' and old.lens_source is not null and new.lens_source is null then
    new.lens_id := old.lens_id;
    new.lens_source := old.lens_source;
    new.lens_snapshot := old.lens_snapshot;
  end if;
  if new.lens_id is not null then
    -- A phone that was offline may still send the roll's previous lens.
    if new.lens_source = 'roll_default' then
      select l.id into v_roll_lens
        from public.rolls r join public.lenses l on l.id = r.lens_id and l.owner_user_id = r.owner_user_id
       where r.id = new.roll_id;
      new.lens_id := coalesce(v_roll_lens, new.lens_id);
    end if;
    if not exists(select 1 from public.lenses l join public.rolls r on r.id=new.roll_id
      where l.id=new.lens_id and l.owner_user_id=r.owner_user_id) then
      raise exception 'Lens must belong to the owner of the roll' using errcode='23514';
    end if;
    -- The description comes from the lens, not from the copy that was sent.
    if new.lens_source in ('roll_default', 'frame_selected') then
      select jsonb_build_object(
               'version', 1,
               'display_name', btrim(concat_ws(' ', l.maker, l.model)),
               'mount', l.mount,
               'max_aperture', l.max_aperture,
               'max_aperture_tele', l.max_aperture_tele,
               'is_zoom', l.is_zoom)
        into v_now
        from public.lenses l
       where l.id = new.lens_id and btrim(concat_ws(' ', l.maker, l.model)) <> '';
      new.lens_snapshot := coalesce(v_now, new.lens_snapshot);
    end if;
  end if;
  return new;
end $$;

-- The lens changed: its frames describe it again (the trigger above does it).
create or replace function app_private.lens_frames_follow() returns trigger
    language plpgsql security definer
    set search_path to ''
    as $$
begin
  update public.roll_exposures e
     set lens_snapshot = e.lens_snapshot
   where e.lens_id = new.id and e.lens_source in ('roll_default', 'frame_selected');
  return null;
end $$;
revoke all on function app_private.lens_frames_follow() from public;

drop trigger if exists lenses_frames_follow on public.lenses;
create trigger lenses_frames_follow after update on public.lenses
  for each row
  when ((old.maker, old.model, old.mount, old.is_zoom, old.max_aperture, old.max_aperture_tele)
        is distinct from
        (new.maker, new.model, new.mount, new.is_zoom, new.max_aperture, new.max_aperture_tele))
  execute function app_private.lens_frames_follow();

-- The roll took another lens: the frames that use the roll's lens go with it.
create or replace function app_private.roll_frames_follow_lens() returns trigger
    language plpgsql security definer
    set search_path to ''
    as $$
begin
  update public.roll_exposures e
     set lens_id = new.lens_id
   where e.roll_id = new.id and e.lens_source = 'roll_default';
  return null;
end $$;
revoke all on function app_private.roll_frames_follow_lens() from public;

drop trigger if exists rolls_frames_follow_lens on public.rolls;
create trigger rolls_frames_follow_lens after update of lens_id on public.rolls
  for each row
  when (new.lens_id is not null and new.lens_id is distinct from old.lens_id)
  execute function app_private.roll_frames_follow_lens();

comment on column public.roll_exposures.lens_source is
  'NULL=legacy/unrecorded; roll_default follows the lens of the roll; frame_selected keeps the lens chosen for that frame.';
comment on column public.roll_exposures.lens_snapshot is
  'Description v1 of the lens in lens_id, kept up to date with it. With lens_id empty, the last one a deleted lens had.';

-- Frames whose copy had already fallen behind.
update public.roll_exposures e
   set lens_snapshot = e.lens_snapshot
  from public.lenses l
 where l.id = e.lens_id and e.lens_source in ('roll_default', 'frame_selected')
   and e.lens_snapshot ->> 'display_name' is distinct from btrim(concat_ws(' ', l.maker, l.model));

-- Two pieces of the same model, and joining a piece given twice (ANA-219,
-- ANA-142).
--
-- Twins: a person may have the same camera or lens twice when something tells
-- them apart, a nickname or a serial number. Without either, the same name is
-- still refused.
--
-- Joining: gear_merge moves everything of one piece to another of the same
-- owner and removes the first. For 30 days, as long as anything deleted is
-- kept, gear_merge_undo brings it back with its own id.

alter table public.cameras add column nickname text
  constraint cameras_nickname_check
  check (nickname is null or (nickname = btrim(nickname) and char_length(nickname) between 1 and 40));
alter table public.lenses add column nickname text
  constraint lenses_nickname_check
  check (nickname is null or (nickname = btrim(nickname) and char_length(nickname) between 1 and 40));

create unique index cameras_owner_piece_idx on public.cameras
  (owner_user_id, match_key, lower(btrim(coalesce(nickname, serial_number, ''))));
create unique index lenses_owner_piece_idx on public.lenses
  (owner_user_id, match_key, lower(btrim(coalesce(nickname, serial_number, ''))));

drop index public.cameras_owner_match_key_idx;
drop index public.lenses_owner_match_key_idx;
alter table public.cameras drop constraint cameras_owner_maker_model_key;
alter table public.lenses drop constraint lenses_owner_user_id_maker_model_mount_key;

create or replace function app_private.cameras_link_by_key() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_model bigint;
begin
  if new.camera_model_id is not null
     or coalesce(current_setting('app.camera_keep_text', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and new.maker is not distinct from old.maker
     and new.model is not distinct from old.model then
    return new;
  end if;
  v_model := app_private.camera_text_model(new.maker, new.model);
  if v_model is null then
    return new;
  end if;
  -- Never the very same piece twice: another of that model needs its own
  -- nickname or serial number.
  if exists (
    select 1 from public.cameras o
      join public.camera_models m on m.id = v_model
      join public.manufacturers mf on mf.id = m.manufacturer_id
     where o.owner_user_id = new.owner_user_id
       and o.id is distinct from new.id
       and (o.camera_model_id = v_model or (o.maker = mf.name and o.model = m.name))
       and lower(btrim(coalesce(o.nickname, o.serial_number, '')))
         = lower(btrim(coalesce(new.nickname, new.serial_number, '')))
  ) then
    return new;
  end if;
  insert into app_private.camera_matches (batch, camera_id, owner_user_id, model_id, before, matched_by)
  values (gen_random_uuid(), new.id, new.owner_user_id, v_model,
          jsonb_build_object(
            'maker', new.maker, 'model', new.model, 'type', new.type, 'format', new.format,
            'mount', new.mount, 'frame_size', new.frame_size,
            'supports_interchangeable_lenses', new.supports_interchangeable_lenses),
          null);
  new.camera_model_id := v_model;
  return new;
end;
$$;

create or replace function app_private.lenses_link_by_key() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_model bigint;
begin
  if new.lens_model_id is not null
     or coalesce(current_setting('app.lens_keep_text', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and new.maker is not distinct from old.maker
     and new.model is not distinct from old.model
     and new.mount is not distinct from old.mount then
    return new;
  end if;
  v_model := app_private.lens_text_model(new.maker, new.model, new.mount);
  if v_model is null then
    return new;
  end if;
  -- Never the very same piece twice, as with cameras.
  if exists (
    select 1 from public.lenses o
      join public.lens_models m on m.id = v_model
      join public.manufacturers mf on mf.id = m.manufacturer_id
      join public.lens_mounts mt on mt.id = m.mount_id
     where o.owner_user_id = new.owner_user_id
       and o.id is distinct from new.id
       and (o.lens_model_id = v_model
            or o.match_key = public.gear_match_key(mf.name, m.name, mt.name))
       and lower(btrim(coalesce(o.nickname, o.serial_number, '')))
         = lower(btrim(coalesce(new.nickname, new.serial_number, '')))
  ) then
    return new;
  end if;
  insert into app_private.lens_matches (batch, lens_id, owner_user_id, model_id, before, adapted_after, matched_by)
  values (gen_random_uuid(), new.id, new.owner_user_id, v_model, app_private.lens_written(new),
          new.adapted_mounts, null);
  new.lens_model_id := v_model;
  return new;
end;
$$;

-- The unique index says it when the owner has the same one already.
create or replace function app_private.match_cameras(p_ids bigint[], p_model bigint, p_batch uuid, p_by uuid) returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  r public.cameras;
  v_n integer := 0;
begin
  for r in
    select c.* from public.cameras c
     where c.id = any (p_ids) and c.camera_model_id is null
     order by c.id
     for update
  loop
    begin
      update public.cameras set camera_model_id = p_model where id = r.id;
    exception when unique_violation then
      continue;
    end;
    insert into app_private.camera_matches (batch, camera_id, owner_user_id, model_id, before, matched_by)
    values (p_batch, r.id, r.owner_user_id, p_model,
            jsonb_build_object(
              'maker', r.maker, 'model', r.model, 'type', r.type, 'format', r.format,
              'mount', r.mount, 'frame_size', r.frame_size,
              'supports_interchangeable_lenses', r.supports_interchangeable_lenses),
            p_by);
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

create or replace function app_private.match_lenses(p_ids bigint[], p_model bigint, p_keep boolean, p_batch uuid, p_by uuid) returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  r public.lenses;
  v_moved jsonb;
  v_n integer := 0;
begin
  for r in
    select l.* from public.lenses l
     where l.id = any (p_ids) and l.lens_model_id is null
     order by l.id
     for update
  loop
    begin
      v_moved := app_private.lenses_to_model(array[r.id], p_model, p_keep);
    exception when sqlstate 'P1115' then
      continue;
    end;
    insert into app_private.lens_matches (batch, lens_id, owner_user_id, model_id, before, adapted_after, matched_by)
    values (p_batch, r.id, r.owner_user_id, p_model, app_private.lens_written(r),
            array(select jsonb_array_elements_text(v_moved -> 0 -> 'after')), p_by);
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

-- Two pieces told apart are no collision when their models are merged.
create or replace function app_private.camera_model_collisions(p_from bigint, p_into bigint) returns integer
language sql stable security definer set search_path = ''
as $$
  select count(distinct c.owner_user_id)::integer
    from public.cameras c
    join public.camera_models t on t.id = p_into
    join public.manufacturers tm on tm.id = t.manufacturer_id
   where c.camera_model_id = p_from
     and exists (select 1 from public.cameras d
                  where d.owner_user_id = c.owner_user_id and d.id <> c.id
                    and d.match_key = public.gear_match_key(tm.name, t.name)
                    and lower(btrim(coalesce(d.nickname, d.serial_number, '')))
                      = lower(btrim(coalesce(c.nickname, c.serial_number, ''))))
$$;

create or replace function app_private.lens_model_collisions(p_from bigint, p_into bigint) returns integer
language sql stable security definer set search_path = ''
as $$
  select count(distinct l.owner_user_id)::integer
    from public.lenses l
    join public.lens_models t on t.id = p_into
    join public.manufacturers tm on tm.id = t.manufacturer_id
    join public.lens_mounts tt on tt.id = t.mount_id
   where l.lens_model_id = p_from
     and exists (select 1 from public.lenses d
                  where d.owner_user_id = l.owner_user_id and d.id <> l.id
                    and d.match_key = public.gear_match_key(tm.name, t.name, tt.name)
                    and lower(btrim(coalesce(d.nickname, d.serial_number, '')))
                      = lower(btrim(coalesce(l.nickname, l.serial_number, ''))))
$$;

create or replace function public.admin_manufacturer_merge_preview(p_from bigint, p_into bigint) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_into text;
begin
  perform app_private.require_admin();
  select name into v_into from public.manufacturers where id = p_into;
  return jsonb_build_object(
    'films', (select count(*) from public.film_stocks where manufacturer_id = p_from),
    'camera_models', (select count(*) from public.camera_models where manufacturer_id = p_from),
    'cameras', (select count(*) from public.cameras c join public.camera_models m on m.id = c.camera_model_id
                 where m.manufacturer_id = p_from),
    'lens_models', (select count(*) from public.lens_models where manufacturer_id = p_from),
    'lenses', (select count(*) from public.lenses l join public.lens_models m on m.id = l.lens_model_id
                where m.manufacturer_id = p_from),
    'collisions', (select count(*) from (
                     select c.owner_user_id
                       from public.cameras c join public.camera_models m on m.id = c.camera_model_id
                      where m.manufacturer_id = p_from
                        and exists (select 1 from public.cameras d
                                     where d.owner_user_id = c.owner_user_id and d.id <> c.id
                                       and d.match_key = public.gear_match_key(v_into, m.name)
                                       and lower(btrim(coalesce(d.nickname, d.serial_number, '')))
                                         = lower(btrim(coalesce(c.nickname, c.serial_number, ''))))
                     union
                     select l.owner_user_id
                       from public.lenses l
                       join public.lens_models m on m.id = l.lens_model_id
                       join public.lens_mounts mt on mt.id = m.mount_id
                      where m.manufacturer_id = p_from
                        and exists (select 1 from public.lenses d
                                     where d.owner_user_id = l.owner_user_id and d.id <> l.id
                                       and d.match_key = public.gear_match_key(v_into, m.name, mt.name)
                                       and lower(btrim(coalesce(d.nickname, d.serial_number, '')))
                                         = lower(btrim(coalesce(l.nickname, l.serial_number, ''))))) p));
end;
$$;

-- ── The nickname travels with the piece ──────────────────────────────────

create or replace function app_private.rolls_freeze_gear() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  -- El mismo texto que arma rolls_flat, para que el rollo se vea igual.
  v_name text := nullif(btrim(concat_ws(' ', old.maker, old.model)), '');
begin
  -- El cierre de cuenta se lleva los rollos en la misma cascada, con o sin la
  -- bandera de delete_my_account. Y una pieza sin marca ni modelo no tiene
  -- nombre que conservar.
  if public.borrado_de_cuenta_en_curso()
     or not exists (select 1 from auth.users u where u.id = old.owner_user_id)
     or v_name is null then
    return old;
  end if;

  -- Solo rollos del mismo dueño: nunca copiar el nombre de un equipo ajeno.
  if tg_table_name = 'cameras' then
    update public.rolls
       set camera_snapshot = jsonb_build_object(
             'version', 1,
             'display_name', v_name,
             'maker', old.maker,
             'model', old.model,
             'nickname', old.nickname,
             'format', old.format,
             'type', old.type,
             'mount', old.mount,
             'interchangeable', old.supports_interchangeable_lenses,
             'camera_id', old.id,
             'frozen_at', now())
     where camera_id = old.id and owner_user_id = old.owner_user_id;
  else
    update public.rolls
       set lens_snapshot = jsonb_build_object(
             'version', 1,
             'display_name', v_name,
             'maker', old.maker,
             'model', old.model,
             'nickname', old.nickname,
             'mount', old.mount,
             'is_zoom', old.is_zoom,
             'focal_min', old.focal_min,
             'focal_max', old.focal_max,
             'max_aperture', old.max_aperture,
             'max_aperture_tele', old.max_aperture_tele,
             'lens_id', old.id,
             'frozen_at', now())
     where lens_id = old.id and owner_user_id = old.owner_user_id;
  end if;
  return old;
end;
$$;

drop trigger lenses_frames_follow on public.lenses;
create trigger lenses_frames_follow after update on public.lenses
for each row when (
  old.maker is distinct from new.maker or old.model is distinct from new.model
  or old.nickname is distinct from new.nickname
  or old.mount is distinct from new.mount or old.is_zoom is distinct from new.is_zoom
  or old.max_aperture is distinct from new.max_aperture
  or old.max_aperture_tele is distinct from new.max_aperture_tele)
execute function app_private.lens_frames_follow();

CREATE OR REPLACE VIEW "public"."rolls_flat" WITH ("security_invoker"='true') AS
 SELECT "r"."id",
    "r"."code" AS "#",
    "fs"."type" AS "FILM TYPE",
    "r"."format" AS "FORMAT",
        CASE
            WHEN ("r"."fresh" IS NULL) THEN NULL::"text"
            WHEN "r"."fresh" THEN 'FRESH'::"text"
            ELSE 'EXPIRED'::"text"
        END AS "EXP/FRESH",
    "fs"."name" AS "FILM STOCK",
    "fs"."manufacturer" AS "MANUFACTURER",
    "fs"."iso" AS "ISO",
    "r"."exp_count" AS "EXP",
        CASE
            WHEN ("c"."id" IS NULL) THEN ("r"."camera_snapshot" ->> 'maker'::"text")
            ELSE "c"."maker"
        END AS "MAKER",
        CASE
            WHEN ("c"."id" IS NULL) THEN ("r"."camera_snapshot" ->> 'model'::"text")
            ELSE "c"."model"
        END AS "MODEL NAME",
        CASE
            WHEN ("c"."id" IS NULL) THEN ("r"."camera_snapshot" ->> 'format'::"text")
            ELSE "c"."format"
        END AS "C. FORMAT",
        CASE
            WHEN ("c"."id" IS NULL) THEN ("r"."camera_snapshot" ->> 'type'::"text")
            ELSE "c"."type"
        END AS "C. TYPE",
        CASE
            WHEN ("c"."id" IS NULL) THEN ("r"."camera_snapshot" ->> 'mount'::"text")
            ELSE "c"."mount"
        END AS "C. MOUNT",
    COALESCE(NULLIF(TRIM(BOTH FROM "concat_ws"(' '::"text", "l"."maker", "l"."model")), ''::"text"),
        CASE
            WHEN ("l"."id" IS NULL) THEN ("r"."lens_snapshot" ->> 'display_name'::"text")
            ELSE NULL::"text"
        END, "r"."lens") AS "LENS",
        CASE
            WHEN ("l"."id" IS NULL) THEN ("r"."lens_snapshot" ->> 'mount'::"text")
            ELSE "l"."mount"
        END AS "LENS MOUNT",
    "array_to_string"("r"."locations", ', '::"text") AS "LOCATIONS",
    "array_to_string"("r"."photo_types", ', '::"text") AS "PHOTO TYPE",
    "array_to_string"("r"."tags", ', '::"text") AS "TAGS",
    "r"."iso_pushed" AS "ISO @",
    "to_char"(("r"."started")::timestamp with time zone, 'YYYY-MM-DD'::"text") AS "STARTED",
    "to_char"(("r"."finished")::timestamp with time zone, 'YYYY-MM-DD'::"text") AS "FINISHED",
    "r"."exp_taken" AS "# EXP",
    "r"."push_pull" AS "PUSH/PULL",
    "dl"."name" AS "DEV",
    "sl"."name" AS "SCAN",
    "r"."status" AS "STATUS",
    "r"."rating" AS "RATING",
    "r"."notes" AS "NOTES",
    "r"."updated_at",
    (COALESCE("re_stats"."frame_settings_count", (0)::bigint))::integer AS "FRAME SETTINGS",
    "r"."dev_lab_id" AS "DEV LAB ID",
    "r"."scan_lab_id" AS "SCAN LAB ID",
    "r"."camera_id" AS "CAMERA ID",
    "r"."lens_id" AS "LENS ID",
        CASE
            WHEN ("c"."id" IS NULL) THEN (("r"."camera_snapshot" ->> 'interchangeable'::"text"))::boolean
            ELSE "c"."supports_interchangeable_lenses"
        END AS "CAMERA INTERCHANGEABLE",
    "r"."expiration_year" AS "EXPIRATION YEAR",
    ("r"."expiration_date")::"jsonb" AS "EXPIRATION DATE",
    (("r"."camera_id" IS NULL) AND ("r"."camera_snapshot" IS NOT NULL)) AS "CAMERA DELETED",
    (("r"."lens_id" IS NULL) AND ("r"."lens_snapshot" IS NOT NULL)) AS "LENS DELETED",
    "r"."film_refrigerated" AS "FILM REFRIGERATED",
    "r"."film_respooled" AS "FILM RESPOOLED",
    COALESCE(( SELECT "jsonb_agg"("jsonb_build_object"('id', "p"."id", 'kind', "p"."kind", 'label', "p"."label", 'names', "p"."names", 'lat', "p"."lat", 'lng', "p"."lng", 'country_code', "p"."country_code", 'category', "p"."category") ORDER BY "u"."ord") AS "jsonb_agg"
           FROM ("unnest"("r"."place_ids") WITH ORDINALITY "u"("id", "ord")
             JOIN "public"."places" "p" ON (("p"."id" = "u"."id")))), '[]'::"jsonb") AS "PLACES",
    "to_char"(("r"."in_lab_on")::timestamp with time zone, 'YYYY-MM-DD'::"text") AS "IN LAB",
    "to_char"(("r"."developed_on")::timestamp with time zone, 'YYYY-MM-DD'::"text") AS "DEVELOPED",
    "to_char"(("r"."archived_on")::timestamp with time zone, 'YYYY-MM-DD'::"text") AS "ARCHIVED",
    "fs"."process" AS "PROCESS",
        CASE
            WHEN ("c"."id" IS NULL) THEN ("r"."camera_snapshot" ->> 'nickname'::"text")
            ELSE "c"."nickname"
        END AS "CAMERA NICKNAME",
        CASE
            WHEN ("l"."id" IS NULL) THEN ("r"."lens_snapshot" ->> 'nickname'::"text")
            ELSE "l"."nickname"
        END AS "LENS NICKNAME"
   FROM (((((("public"."rolls" "r"
     LEFT JOIN "public"."film_stocks" "fs" ON (("fs"."id" = "r"."film_stock_id")))
     LEFT JOIN "public"."cameras" "c" ON (("c"."id" = "r"."camera_id")))
     LEFT JOIN "public"."lenses" "l" ON (("l"."id" = "r"."lens_id")))
     LEFT JOIN "public"."labs" "dl" ON (("dl"."id" = "r"."dev_lab_id")))
     LEFT JOIN "public"."labs" "sl" ON (("sl"."id" = "r"."scan_lab_id")))
     LEFT JOIN LATERAL ( SELECT "count"(*) FILTER (WHERE (("re"."lens_source" IS NOT NULL) OR COALESCE("re"."luz_natural", false) OR ("re"."apertura" IS NOT NULL) OR ("re"."shutter_speed" IS NOT NULL) OR COALESCE("re"."tripie", false) OR COALESCE("re"."filtros", false) OR COALESCE("re"."flash", false) OR COALESCE("re"."multiple_exposures", false) OR (NULLIF(TRIM(BOTH FROM "re"."notes"), ''::"text") IS NOT NULL))) AS "frame_settings_count"
           FROM "public"."roll_exposures" "re"
          WHERE ("re"."roll_id" = "r"."id")) "re_stats" ON (true));

-- ── Joining two pieces ───────────────────────────────────────────────────

create table public.gear_merges (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('camera', 'lens')),
  kept_id bigint not null,
  absorbed_id bigint not null,
  absorbed_name text not null,
  absorbed jsonb not null,
  moved jsonb not null,
  merged_at timestamptz not null default now(),
  check (kept_id <> absorbed_id),
  unique (kind, absorbed_id)
);
comment on table public.gear_merges is
  'A piece joined into another of its owner: what it was and what moved, to undo it within 30 days. Written only by gear_merge and gear_merge_undo.';
create index gear_merges_kept_idx on public.gear_merges (owner_user_id, kind, kept_id);

alter table public.gear_merges enable row level security;
revoke all on public.gear_merges from public, anon, authenticated;
grant select on public.gear_merges to authenticated;
create policy gear_merges_select_own on public.gear_merges
  for select to authenticated
  using (owner_user_id = (select auth.uid())
         and exists (select 1 from public.profiles p
                      where p.user_id = (select auth.uid()) and p.status = 'approved'));

-- The piece an id means today. Same id when it was never joined.
create function app_private.gear_live(p_kind text, p_id bigint, p_owner uuid) returns bigint
language plpgsql stable set search_path = '' as $$
declare
  v_id bigint := p_id;
  v_next bigint;
begin
  for i in 1..10 loop
    select kept_id into v_next from public.gear_merges
     where kind = p_kind and absorbed_id = v_id and owner_user_id = p_owner;
    exit when not found;
    v_id := v_next;
  end loop;
  return v_id;
end;
$$;
revoke all on function app_private.gear_live(text, bigint, uuid) from public;
grant execute on function app_private.gear_live(text, bigint, uuid) to authenticated;

-- A phone that was offline may still send a piece that was joined.
create or replace function app_private.rolls_gear_same_owner() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- A piece joined into another means the one that stayed.
  if new.camera_id is not null and not exists (select 1 from public.cameras c where c.id = new.camera_id) then
    new.camera_id := app_private.gear_live('camera', new.camera_id, new.owner_user_id);
  end if;
  if new.lens_id is not null and not exists (select 1 from public.lenses l where l.id = new.lens_id) then
    new.lens_id := app_private.gear_live('lens', new.lens_id, new.owner_user_id);
  end if;
  if new.camera_id is not null and not exists (
    select 1 from public.cameras c
    where c.id = new.camera_id and c.owner_user_id = new.owner_user_id
  ) then
    raise exception 'Camera must belong to the owner of the roll' using errcode = '23514';
  end if;
  if new.lens_id is not null and not exists (
    select 1 from public.lenses l
    where l.id = new.lens_id and l.owner_user_id = new.owner_user_id
  ) then
    raise exception 'Lens must belong to the owner of the roll' using errcode = '23514';
  end if;
  return new;
end;
$$;

create or replace function public.preserve_exposure_lens() returns trigger
language plpgsql set search_path = 'public', 'pg_temp'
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
    -- A lens joined into another means the one that stayed.
    if not exists (select 1 from public.lenses l where l.id = new.lens_id) then
      new.lens_id := app_private.gear_live('lens', new.lens_id,
        (select r.owner_user_id from public.rolls r where r.id = new.roll_id));
    end if;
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
               'nickname', l.nickname,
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


ALTER FUNCTION "public"."preserve_exposure_lens"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."propose_camera_model"("p_manufacturer_id" bigint, "p_name" "text", "p_type" "text" DEFAULT NULL::"text", "p_format" "text" DEFAULT NULL::"text", "p_frame_sizes" "text"[] DEFAULT NULL::"text"[], "p_mount_id" bigint DEFAULT NULL::bigint, "p_interchangeable" boolean DEFAULT NULL::boolean, "p_year_from" integer DEFAULT NULL::integer, "p_year_to" integer DEFAULT NULL::integer) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.require_approved();
  v_maker public.manufacturers;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_key text := app_private.camera_model_key(v_name);
  v_id bigint;
begin
  -- A mount merged after the app read it means the mount it went into.
  p_mount_id := app_private.lens_mount_live(p_mount_id);
  select * into v_maker from public.manufacturers m
   where m.id = p_manufacturer_id
     and (m.status = 'approved'
          or (m.created_by = v_user and m.status in ('pending', 'rejected')));
  if not found or v_key = ''
     or not app_private.camera_model_fields_ok(v_name, p_type, p_format, p_frame_sizes,
                                                p_mount_id, p_year_from, p_year_to) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('camera_model:' || v_maker.id || ':' || v_key, 0));
  select id into v_id from public.camera_models
   where status = 'approved' and manufacturer_id = v_maker.id
     and app_private.camera_model_key(name) = v_key;
  if found then return v_id; end if;
  select id into v_id from public.camera_models
   where created_by = v_user and status in ('pending', 'rejected') and manufacturer_id = v_maker.id
     and app_private.camera_model_key(name) = v_key;
  if found then return v_id; end if;
  insert into public.camera_models
    (manufacturer_id, name, type, format, frame_sizes, mount_id, interchangeable,
     year_from, year_to, source, status, created_by)
  values (v_maker.id, v_name, p_type, p_format, coalesce(p_frame_sizes, '{}'), p_mount_id,
          p_interchangeable, p_year_from, p_year_to, 'usuario', 'pending', v_user)
  returning id into v_id;
  return v_id;
end;
$$;

-- What joining would do, to say it before doing it.
create function public.gear_merge_preview(p_kind text, p_from bigint, p_into bigint) returns jsonb
language sql stable set search_path = '' as $$
  with pieces as (
    select id, serial_number from public.cameras
     where p_kind = 'camera' and id in (p_from, p_into) and owner_user_id = (select auth.uid())
    union all
    select id, serial_number from public.lenses
     where p_kind = 'lens' and id in (p_from, p_into) and owner_user_id = (select auth.uid())
  ), paid as (
    select e.source_item_id, jsonb_build_object('amount_minor', e.amount_minor,
             'currency', e.currency, 'purchased_on', e.purchased_on) as purchase
      from public.equipment_purchases e
     where e.owner_user_id = (select auth.uid()) and e.kind = p_kind and e.voided_at is null
       and e.source_item_id in (p_from, p_into)
  )
  select jsonb_build_object(
    'rolls', (select count(*) from public.rolls r
               where r.owner_user_id = (select auth.uid())
                 and case p_kind when 'camera' then r.camera_id else r.lens_id end = p_from),
    'frames', (select count(*) from public.roll_exposures x join public.rolls r on r.id = x.roll_id
                where p_kind = 'lens' and r.owner_user_id = (select auth.uid()) and x.lens_id = p_from),
    'different_serials', (select count(distinct lower(btrim(serial_number))) > 1 from pieces),
    'from_purchase', (select purchase from paid where source_item_id = p_from),
    'into_purchase', (select purchase from paid where source_item_id = p_into))
   where p_kind in ('camera', 'lens') and (select count(*) from pieces) = 2
$$;
revoke all on function public.gear_merge_preview(text, bigint, bigint) from public, anon;
grant execute on function public.gear_merge_preview(text, bigint, bigint) to authenticated;

create function public.gear_merge(p_kind text, p_from bigint, p_into bigint, p_keep_purchase bigint default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := app_private.require_approved();
  v_from jsonb;
  v_into jsonb;
  v_name text;
  v_paid_from public.equipment_purchases;
  v_paid_into public.equipment_purchases;
  v_moved jsonb;
  v_before jsonb;
  v_after jsonb;
  v_id uuid;
begin
  if p_kind is null or p_kind not in ('camera', 'lens')
     or p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  -- Always in the same order, so two at once wait for each other.
  if p_kind = 'camera' then
    perform 1 from public.cameras
     where id in (p_from, p_into) and owner_user_id = v_user order by id for update;
    select to_jsonb(c) into v_from from public.cameras c where c.id = p_from and c.owner_user_id = v_user;
    select to_jsonb(c) into v_into from public.cameras c where c.id = p_into and c.owner_user_id = v_user;
  else
    perform 1 from public.lenses
     where id in (p_from, p_into) and owner_user_id = v_user order by id for update;
    select to_jsonb(l) into v_from from public.lenses l where l.id = p_from and l.owner_user_id = v_user;
    select to_jsonb(l) into v_into from public.lenses l where l.id = p_into and l.owner_user_id = v_user;
  end if;
  if v_from is null or v_into is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  -- Two serial numbers are two real pieces.
  if lower(btrim(v_from ->> 'serial_number')) <> lower(btrim(v_into ->> 'serial_number')) then
    raise exception 'different_serials' using errcode = 'P1117';
  end if;

  select * into v_paid_from from public.equipment_purchases
   where owner_user_id = v_user and kind = p_kind and source_item_id = p_from and voided_at is null
   for update;
  select * into v_paid_into from public.equipment_purchases
   where owner_user_id = v_user and kind = p_kind and source_item_id = p_into and voided_at is null
   for update;
  -- One piece was paid once: its owner says which purchase is the real one.
  if v_paid_from.id is not null and v_paid_into.id is not null
     and (p_keep_purchase is null or p_keep_purchase not in (p_from, p_into)) then
    raise exception 'purchase_choice' using errcode = 'P1116';
  end if;

  -- Written down before moving: afterwards nobody could tell them apart.
  v_moved := jsonb_build_object(
    'rolls', coalesce((select jsonb_agg(r.id order by r.id) from public.rolls r
                        where r.owner_user_id = v_user
                          and case p_kind when 'camera' then r.camera_id else r.lens_id end = p_from), '[]'),
    'frames', coalesce((select jsonb_agg(x.id) from public.roll_exposures x
                          join public.rolls r on r.id = x.roll_id
                         where p_kind = 'lens' and r.owner_user_id = v_user and x.lens_id = p_from), '[]'),
    'favorite', exists (select 1 from public.profile_preferences f
                         where f.user_id = v_user
                           and case p_kind when 'camera' then f.favorite_camera_id else f.favorite_lens_id end = p_from),
    'serial', (v_from ->> 'serial_number') is not null and (v_into ->> 'serial_number') is null);

  if p_kind = 'camera' then
    update public.rolls set camera_id = p_into where camera_id = p_from and owner_user_id = v_user;
    update public.profile_preferences set favorite_camera_id = p_into
     where user_id = v_user and favorite_camera_id = p_from;
  else
    -- Frames that follow the roll move with it; the rest are moved after.
    update public.rolls set lens_id = p_into where lens_id = p_from and owner_user_id = v_user;
    update public.roll_exposures x set lens_id = p_into
      from public.rolls r
     where r.id = x.roll_id and r.owner_user_id = v_user and x.lens_id = p_from;
    update public.profile_preferences set favorite_lens_id = p_into
     where user_id = v_user and favorite_lens_id = p_from;
    -- What it was used on keeps fitting: its mounts join the other's list.
    if v_into ->> 'mount' is not null then
      v_before := v_into -> 'adapted_mounts';
      update public.lenses l
         set adapted_mounts = l.adapted_mounts
               || array(select jsonb_array_elements_text(v_from -> 'adapted_mounts'))
               || array_remove(array[app_private.lens_mount_named(v_from ->> 'mount')], null)
       where l.id = p_into
      returning to_jsonb(l.adapted_mounts) into v_after;
      v_moved := v_moved || jsonb_build_object('adapted_before', v_before, 'adapted_after', v_after);
    end if;
  end if;

  if v_paid_from.id is not null and v_paid_into.id is not null then
    if p_keep_purchase = p_from then
      update public.equipment_purchases
         set voided_at = now(), version = app_private.next_equipment_version(p_kind, p_into)
       where id = v_paid_into.id;
      v_moved := v_moved || jsonb_build_object('voided', v_paid_into.id);
    else
      update public.equipment_purchases
         set voided_at = now(), version = app_private.next_equipment_version(p_kind, p_from)
       where id = v_paid_from.id;
      v_moved := v_moved || jsonb_build_object('voided', v_paid_from.id);
    end if;
  end if;
  if v_paid_from.id is not null and v_moved ->> 'voided' is distinct from v_paid_from.id::text then
    update public.equipment_purchases
       set camera_id = case p_kind when 'camera' then p_into end,
           lens_id = case p_kind when 'lens' then p_into end,
           source_item_id = p_into,
           version = greatest(version + 1, app_private.next_equipment_version(p_kind, p_into))
     where id = v_paid_from.id;
    v_moved := v_moved || jsonb_build_object('purchase', v_paid_from.id);
  end if;

  v_name := coalesce(nullif(btrim(concat_ws(' ', v_from ->> 'maker', v_from ->> 'model')), ''), '—');
  if v_from ->> 'nickname' is not null then
    v_name := v_name || ' · ' || (v_from ->> 'nickname');
  end if;

  begin
    if p_kind = 'camera' then
      delete from public.cameras where id = p_from;
      if (v_moved ->> 'serial')::boolean then
        update public.cameras set serial_number = v_from ->> 'serial_number' where id = p_into;
      end if;
    else
      delete from public.lenses where id = p_from;
      if (v_moved ->> 'serial')::boolean then
        update public.lenses set serial_number = v_from ->> 'serial_number' where id = p_into;
      end if;
    end if;
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;

  insert into public.gear_merges (owner_user_id, kind, kept_id, absorbed_id, absorbed_name, absorbed, moved)
  values (v_user, p_kind, p_into, p_from, v_name, v_from, v_moved)
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.gear_merge(text, bigint, bigint, bigint) from public, anon;
grant execute on function public.gear_merge(text, bigint, bigint, bigint) to authenticated;

-- Only what is still where the join left it goes back: a roll the owner gave
-- to another camera afterwards stays as they left it.
create function public.gear_merge_undo(p_id uuid) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := app_private.require_approved();
  m public.gear_merges;
  v_rolls bigint[];
begin
  select * into m from public.gear_merges
   where id = p_id and owner_user_id = v_user and merged_at > now() - interval '30 days'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if m.kind = 'camera' then
    perform 1 from public.cameras where id = m.kept_id and owner_user_id = v_user for update;
  else
    perform 1 from public.lenses where id = m.kept_id and owner_user_id = v_user for update;
  end if;
  -- The one that stayed was joined into a third, or deleted.
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  v_rolls := array(select (x)::bigint from jsonb_array_elements_text(m.moved -> 'rolls') x);

  begin
    if m.kind = 'camera' then
      if (m.moved ->> 'serial')::boolean then
        update public.cameras set serial_number = null
         where id = m.kept_id and serial_number = m.absorbed ->> 'serial_number';
      end if;
      perform set_config('app.camera_keep_text', 'on', true);
      insert into public.cameras overriding system value
      select (jsonb_populate_record(null::public.cameras, m.absorbed)).*;
      perform set_config('app.camera_keep_text', '', true);
    else
      update public.lenses l
         set serial_number = case when (m.moved ->> 'serial')::boolean
                                   and l.serial_number = m.absorbed ->> 'serial_number'
                                  then null else l.serial_number end,
             adapted_mounts = case when to_jsonb(l.adapted_mounts) = m.moved -> 'adapted_after'
                                   then array(select jsonb_array_elements_text(m.moved -> 'adapted_before'))
                                   else l.adapted_mounts end
       where l.id = m.kept_id;
      perform set_config('app.lens_keep_text', 'on', true);
      insert into public.lenses overriding system value
      select (jsonb_populate_record(null::public.lenses, m.absorbed)).*;
      perform set_config('app.lens_keep_text', '', true);
    end if;
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  -- It is back: the copy of what was deleted is no longer one.
  delete from public.deleted_rows
   where dueno = v_user and fila_id = m.absorbed_id::text
     and tabla = case m.kind when 'camera' then 'cameras' else 'lenses' end;

  if m.kind = 'camera' then
    update public.rolls set camera_id = m.absorbed_id
     where id = any (v_rolls) and camera_id = m.kept_id and owner_user_id = v_user;
    if (m.moved ->> 'favorite')::boolean then
      update public.profile_preferences set favorite_camera_id = m.absorbed_id
       where user_id = v_user and favorite_camera_id = m.kept_id;
    end if;
  else
    update public.rolls set lens_id = m.absorbed_id
     where id = any (v_rolls) and lens_id = m.kept_id and owner_user_id = v_user;
    update public.roll_exposures x set lens_id = m.absorbed_id
      from public.rolls r
     where r.id = x.roll_id and r.owner_user_id = v_user and x.lens_id = m.kept_id
       and x.id in (select (f)::uuid from jsonb_array_elements_text(m.moved -> 'frames') f);
    if (m.moved ->> 'favorite')::boolean then
      update public.profile_preferences set favorite_lens_id = m.absorbed_id
       where user_id = v_user and favorite_lens_id = m.kept_id;
    end if;
  end if;

  if m.moved ? 'purchase' then
    update public.equipment_purchases
       set camera_id = case m.kind when 'camera' then m.absorbed_id end,
           lens_id = case m.kind when 'lens' then m.absorbed_id end,
           source_item_id = m.absorbed_id,
           version = greatest(version + 1, app_private.next_equipment_version(m.kind, m.absorbed_id))
     where id = (m.moved ->> 'purchase')::uuid and owner_user_id = v_user and source_item_id = m.kept_id;
  end if;
  if m.moved ? 'voided' then
    update public.equipment_purchases e
       set voided_at = null,
           camera_id = case m.kind when 'camera' then e.source_item_id end,
           lens_id = case m.kind when 'lens' then e.source_item_id end,
           label = case when e.source_item_id = m.absorbed_id then null else e.label end,
           version = app_private.next_equipment_version(m.kind, e.source_item_id)
     where e.id = (m.moved ->> 'voided')::uuid and e.owner_user_id = v_user
       and not exists (select 1 from public.equipment_purchases o
                        where o.kind = e.kind and o.source_item_id = e.source_item_id
                          and o.voided_at is null);
  end if;

  delete from public.gear_merges where id = m.id;
  return m.absorbed_id;
end;
$$;
revoke all on function public.gear_merge_undo(uuid) from public, anon;
grant execute on function public.gear_merge_undo(uuid) to authenticated;

-- A join can be undone as long as anything deleted can be recovered.
create or replace function app_private.purge_old_trash() returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_n integer;
begin
  delete from public.deleted_rows where borrado_en < now() - interval '30 days';
  get diagnostics v_n = row_count;
  delete from public.gear_merges where merged_at < now() - interval '30 days';
  return v_n;
end;
$$;

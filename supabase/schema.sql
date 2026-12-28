-- Structure of production (public + app_private) captured 2026-12-28.
-- No rows, credentials, Auth settings, cron rows or Storage files.
-- Historical migrations are provenance, NOT a list to replay after this file.
-- Rebuild with tools/database/rebuild-local.mjs; prerequisites and Auth links are separate.
DO $empty_target$
BEGIN
  IF current_setting('analog.bootstrap_mode', true) IS DISTINCT FROM 'empty-local'
     OR to_regclass('public.profiles') IS NOT NULL
     OR to_regnamespace('app_private') IS NOT NULL THEN
    RAISE EXCEPTION 'Baseline requires the guarded empty-local reconstruction workflow';
  END IF;
END
$empty_target$;




SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "app_private";


ALTER SCHEMA "app_private" OWNER TO "postgres";

-- ALTER FUNCTION OWNER requires CREATE during reconstruction. The captured
-- final ACL grants only USAGE; revoke this temporary builder privilege below.
GRANT USAGE, CREATE ON SCHEMA "app_private" TO "analog_profile_identity_executor";



CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE DOMAIN "public"."film_expiration_date" AS "jsonb"
	CONSTRAINT "film_expiration_date_valid" CHECK (((VALUE IS NULL) OR
CASE
    WHEN (("jsonb_typeof"(VALUE) = 'object'::"text") AND (VALUE ? 'year'::"text") AND ("jsonb_typeof"((VALUE -> 'year'::"text")) = 'number'::"text")) THEN (((((VALUE ->> 'year'::"text"))::numeric >= (1000)::numeric) AND (((VALUE ->> 'year'::"text"))::numeric <= (9999)::numeric)) AND ("trunc"(((VALUE ->> 'year'::"text"))::numeric) = ((VALUE ->> 'year'::"text"))::numeric) AND (((VALUE - 'year'::"text") - 'month'::"text") = '{}'::"jsonb") AND
    CASE
        WHEN ((NOT (VALUE ? 'month'::"text")) OR ((VALUE -> 'month'::"text") = 'null'::"jsonb")) THEN true
        WHEN ("jsonb_typeof"((VALUE -> 'month'::"text")) = 'number'::"text") THEN (((((VALUE ->> 'month'::"text"))::numeric >= (1)::numeric) AND (((VALUE ->> 'month'::"text"))::numeric <= (12)::numeric)) AND ("trunc"(((VALUE ->> 'month'::"text"))::numeric) = ((VALUE ->> 'month'::"text"))::numeric))
        ELSE false
    END)
    ELSE false
END));


ALTER DOMAIN "public"."film_expiration_date" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."achievement_ranks_cap"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if (select pg_catalog.count(*) from public.achievement_ranks r where r.user_id = new.user_id) >= 300 then
    raise exception 'achievement_ranks_cap' using errcode = 'P1212';
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."achievement_ranks_cap"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_format_ok"("p_format" "text") RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select p_format is null or p_format in (
    '35mm', '120', '220', '620', '127', '126', '110', 'APS', 'Super8', '16mm',
    'Large Format')
$$;


ALTER FUNCTION "app_private"."camera_format_ok"("p_format" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_frame_ok"("p_format" "text", "p_frame" "text") RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select p_frame is null
      or coalesce(p_frame = any (app_private.camera_frame_sizes(p_format)), false)
$$;


ALTER FUNCTION "app_private"."camera_frame_ok"("p_format" "text", "p_frame" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_frame_sizes"("p_format" "text") RETURNS "text"[]
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case
    when p_format in ('120', '220', '620')
      then array['6x4.5', '6x6', '6x7', '6x8', '6x9', '6x12', '6x17']
    when p_format = 'Large Format' then array['4x5', '5x7', '8x10']
  end
$$;


ALTER FUNCTION "app_private"."camera_frame_sizes"("p_format" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_frames_ok"("p_format" "text", "p_frames" "text"[]) RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select p_frames is null
      or not exists (select 1 from unnest(p_frames) f
                      where f is null or not app_private.camera_frame_ok(p_format, f))
$$;


ALTER FUNCTION "app_private"."camera_frames_ok"("p_format" "text", "p_frames" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_model_collisions"("p_from" bigint, "p_into" bigint) RETURNS integer
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."camera_model_collisions"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_model_fields_ok"("p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_year_from" integer, "p_year_to" integer) RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select p_name <> '' and length(p_name) <= 120
     and app_private.camera_type_ok(p_type)
     and app_private.camera_format_ok(p_format)
     and app_private.camera_frames_ok(p_format, p_frame_sizes)
     and (p_mount_id is null
          or exists (select 1 from public.lens_mounts where id = p_mount_id and status = 'approved'))
     and (p_year_from is null or p_year_from between 1839 and 2100)
     and (p_year_to is null or p_year_to between 1839 and 2100)
     and (p_year_from is null or p_year_to is null or p_year_to >= p_year_from)
$$;


ALTER FUNCTION "app_private"."camera_model_fields_ok"("p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_year_from" integer, "p_year_to" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_model_key"("p_name" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select app_private.manufacturer_key(replace(lower(coalesce(p_name, '')), 'α', 'alpha'))
$$;


ALTER FUNCTION "app_private"."camera_model_key"("p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_type_ok"("p_type" "text") RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select p_type is null or p_type in (
    'SLR', 'Rangefinder', 'TLR', 'P&S', 'Folding', 'Vista / Gran formato',
    'Cine', 'Caja', 'Half-frame', 'Otro')
$$;


ALTER FUNCTION "app_private"."camera_type_ok"("p_type" "text") OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."camera_models" (
    "id" bigint NOT NULL,
    "manufacturer_id" bigint NOT NULL,
    "name" "text" NOT NULL,
    "type" "text",
    "format" "text",
    "frame_sizes" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "mount_id" bigint,
    "interchangeable" boolean,
    "year_from" integer,
    "year_to" integer,
    "source" "text" DEFAULT 'usuario'::"text" NOT NULL,
    "source_ref" "text",
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "merged_into" bigint,
    "created_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "reviewed_by" "uuid",
    "reviewed_at" timestamp with time zone,
    CONSTRAINT "camera_models_format_check" CHECK ("app_private"."camera_format_ok"("format")),
    CONSTRAINT "camera_models_frames" CHECK ("app_private"."camera_frames_ok"("format", "frame_sizes")),
    CONSTRAINT "camera_models_merged_has_target" CHECK ((("status" = 'merged'::"text") = ("merged_into" IS NOT NULL))),
    CONSTRAINT "camera_models_name_check" CHECK ((("btrim"("name") <> ''::"text") AND ("length"("name") <= 120))),
    CONSTRAINT "camera_models_source_check" CHECK (("btrim"("source") <> ''::"text")),
    CONSTRAINT "camera_models_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'merged'::"text"]))),
    CONSTRAINT "camera_models_type_check" CHECK ("app_private"."camera_type_ok"("type")),
    CONSTRAINT "camera_models_year_from_check" CHECK ((("year_from" >= 1839) AND ("year_from" <= 2100))),
    CONSTRAINT "camera_models_year_to_check" CHECK ((("year_to" >= 1839) AND ("year_to" <= 2100))),
    CONSTRAINT "camera_models_years" CHECK ((("year_to" IS NULL) OR ("year_from" IS NULL) OR ("year_to" >= "year_from")))
);


ALTER TABLE "public"."camera_models" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_model_snapshot"("m" "public"."camera_models") RETURNS "jsonb"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select jsonb_build_object('manufacturer_id', m.manufacturer_id, 'name', m.name,
    'type', m.type, 'format', m.format, 'frame_sizes', to_jsonb(m.frame_sizes),
    'mount_id', m.mount_id, 'interchangeable', m.interchangeable,
    'year_from', m.year_from, 'year_to', m.year_to, 'status', m.status,
    'merged_into', m.merged_into, 'reviewed_by', m.reviewed_by, 'reviewed_at', m.reviewed_at)
$$;


ALTER FUNCTION "app_private"."camera_model_snapshot"("m" "public"."camera_models") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_models_follow"("p_models" bigint[]) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.cameras set camera_model_id = camera_model_id
   where camera_model_id = any (p_models);
exception when unique_violation then
  raise exception 'gear_collision' using errcode = 'P1115';
end;
$$;


ALTER FUNCTION "app_private"."camera_models_follow"("p_models" bigint[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_roll_format"("p_format" "text") RETURNS integer
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case lower(btrim(p_format))
    when '35' then 35 when '35mm' then 35 when '135' then 35
    when '120' then 120 when '6x4.5' then 120 when 'medium format' then 120 when 'mf' then 120
    when '110' then 110
    when '8' then 8 when 'super8' then 8 when 'super 8' then 8
    when '16' then 16 when '16mm' then 16 when '16 mm' then 16
    when '45' then 45 when 'large format' then 45 when 'lf' then 45 when 'gran formato' then 45
  end
$$;


ALTER FUNCTION "app_private"."camera_roll_format"("p_format" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_text_key"("p_maker" "text", "p_model" "text") RETURNS "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select app_private.manufacturer_key(s.maker) || '|' || app_private.camera_model_key(s.model)
    from app_private.camera_text_split(p_maker, p_model) s
$$;


ALTER FUNCTION "app_private"."camera_text_key"("p_maker" "text", "p_model" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_text_model"("p_maker" "text", "p_model" "text") RETURNS bigint
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select m.id
    from app_private.camera_text_split(p_maker, p_model) s
    join public.manufacturers mf on app_private.manufacturer_key(mf.name) = app_private.manufacturer_key(s.maker)
    join public.camera_models m on m.manufacturer_id = mf.id
   where m.status = 'approved'
     and app_private.camera_model_key(m.name) in (
           app_private.camera_model_key(s.model),
           app_private.camera_model_key(
             case when lower(left(btrim(s.model), length(btrim(s.maker)) + 1)) = lower(btrim(s.maker)) || ' '
                  then substr(btrim(s.model), length(btrim(s.maker)) + 2)
                  else s.model end))
   order by m.id
   limit 1
$$;


ALTER FUNCTION "app_private"."camera_text_model"("p_maker" "text", "p_model" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_text_split"("p_maker" "text", "p_model" "text", OUT "maker" "text", OUT "model" "text") RETURNS "record"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
  v_name text;
begin
  maker := p_maker;
  model := p_model;
  if nullif(btrim(coalesce(p_model, '')), '') is not null or p_maker is null then
    return;
  end if;
  select mf.name into v_name
    from public.manufacturers mf
   where mf.status = 'approved'
     and exists (select 1 from public.camera_models m
                  where m.manufacturer_id = mf.id and m.status = 'approved')
     and lower(left(btrim(p_maker), length(mf.name) + 1)) = lower(mf.name) || ' '
   order by length(mf.name) desc
   limit 1;
  if v_name is not null then
    maker := v_name;
    model := btrim(substr(btrim(p_maker), length(v_name) + 2));
  end if;
end;
$$;


ALTER FUNCTION "app_private"."camera_text_split"("p_maker" "text", "p_model" "text", OUT "maker" "text", OUT "model" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."camera_text_suggestion"("p_maker" "text", "p_model" "text") RETURNS bigint
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  with s as (select * from app_private.camera_text_split(p_maker, p_model)),
  typed as (
    -- The model as written, without the maker in front («Mamiya 645J» → «645J»).
    select s.maker,
           app_private.camera_model_key(
             case when lower(left(btrim(s.model), length(btrim(s.maker)) + 1)) = lower(btrim(s.maker)) || ' '
                  then substr(btrim(s.model), length(btrim(s.maker)) + 2)
                  else s.model end) k
      from s
  )
  select coalesce(
    app_private.camera_text_model(p_maker, p_model),
    (select m.id
       from public.camera_models m
       join public.manufacturers mf on mf.id = m.manufacturer_id
       cross join typed t
      where m.status = 'approved'
        and app_private.manufacturer_key(mf.name) = app_private.manufacturer_key(t.maker)
        -- A key of one or two characters («6») is inside too many others.
        and least(length(app_private.camera_model_key(m.name)), length(t.k)) >= 3
        and (strpos(t.k, app_private.camera_model_key(m.name)) > 0
             or strpos(app_private.camera_model_key(m.name), t.k) > 0)
      order by abs(length(app_private.camera_model_key(m.name)) - length(t.k)), m.id
      limit 1))
$$;


ALTER FUNCTION "app_private"."camera_text_suggestion"("p_maker" "text", "p_model" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."cameras_follow_model"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_model public.camera_models;
  v_maker text;
  v_mount text;
begin
  if new.camera_model_id is null then
    return new;
  end if;
  -- An id kept from before a merge (an app's cache) means its target.
  select m.* into v_model from public.camera_models m where m.id = new.camera_model_id;
  for i in 1..10 loop
    exit when v_model.id is null or v_model.status <> 'merged';
    select m.* into v_model from public.camera_models m where m.id = v_model.merged_into;
  end loop;
  if v_model.id is null
     or not (v_model.status = 'approved'
             or (v_model.created_by = new.owner_user_id
                 and v_model.status in ('pending', 'rejected'))) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  -- Nor a maker that is someone else's proposal.
  select m.name into v_maker from public.manufacturers m
   where m.id = v_model.manufacturer_id
     and (m.status = 'approved'
          or (m.created_by = new.owner_user_id and m.status in ('pending', 'rejected')));
  if v_maker is null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  new.camera_model_id := v_model.id;
  select name into v_mount from public.lens_mounts where id = v_model.mount_id;

  new.maker := v_maker;
  new.model := v_model.name;
  new.type := v_model.type;
  new.format := v_model.format;
  new.mount := v_mount;
  new.supports_interchangeable_lenses :=
    coalesce(v_model.interchangeable, new.supports_interchangeable_lenses);
  -- An older app sends no frame outside 120: the camera keeps its own.
  if tg_op = 'UPDATE' and new.frame_size is null and old.frame_size = any (v_model.frame_sizes) then
    new.frame_size := old.frame_size;
  end if;
  if cardinality(v_model.frame_sizes) = 0 then
    new.frame_size := null;
  elsif new.frame_size is null or not (new.frame_size = any (v_model.frame_sizes)) then
    new.frame_size := v_model.frame_sizes[1];
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."cameras_follow_model"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."cameras_frame_size_only_120"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if new.format in ('6x4.5', '6x6', '6x7', '6x8', '6x9', '6x12', '6x17') then
    new.frame_size := new.format;
    new.format := '120';
  elsif app_private.camera_frame_sizes(new.format) is null then
    new.frame_size := null;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."cameras_frame_size_only_120"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."cameras_link_by_key"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."cameras_link_by_key"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."challenge_fixed_month"("p_id" "text") RETURNS integer
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case p_id
    when 'equinox_march' then 3
    when 'solstice_june' then 6
    when 'photography_day' then 8
    when 'equinox_september' then 9
    when 'muertos' then 11
    when 'navidad' then 12
    when 'mx_fiestas_patrias' then 9
    when 'ar_primavera' then 9
    when 'ar_independencia' then 7
    when 'us_fourth_of_july' then 7
    when 'us_halloween' then 10
    when 'us_thanksgiving' then 11
    when 'es_reyes' then 1
    when 'es_san_juan' then 6
    when 'gb_bonfire_night' then 11
  end
$$;


ALTER FUNCTION "app_private"."challenge_fixed_month"("p_id" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."challenge_fixed_month"("p_id" "text") IS 'The only month a dated challenge can be the monthly challenge of, and the month of a country challenge.';



CREATE OR REPLACE FUNCTION "app_private"."challenge_kind"("p_id" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case p_id
    when 'finish_one' then 'monthly'
    when 'finish_pending' then 'monthly'
    when 'bw' then 'monthly'
    when 'new_stock' then 'monthly'
    when 'camera_return' then 'monthly'
    when 'push_two' then 'monthly'
    when 'complete_three' then 'monthly'
    when 'fridge' then 'monthly'
    when 'new_lab' then 'monthly'
    when 'two_films' then 'monthly'
    when 'new_ground' then 'monthly'
    when 'drawer_rescue' then 'monthly'
    when 'slow_film' then 'monthly'
    when 'every_frame' then 'monthly'
    when 'photography_day' then 'dated'
    when 'muertos' then 'dated'
    when 'navidad' then 'dated'
    when 'equinox_march' then 'dated'
    when 'solstice_june' then 'dated'
    when 'equinox_september' then 'dated'
    when 'season_films' then 'season'
    when 'season_sampler' then 'season'
    when 'four_processes' then 'annual'
    when 'three_types' then 'annual'
    when 'one_camera' then 'annual'
    when 'ten_stocks' then 'annual'
    when 'twelve_months' then 'annual'
    when 'loyal_ten' then 'annual'
    when 'globetrotter' then 'annual'
    when 'no_camera_left' then 'annual'
    when 'annual_goal' then 'goal'
    when 'mx_fiestas_patrias' then 'country'
    when 'ar_primavera' then 'country'
    when 'ar_independencia' then 'country'
    when 'us_fourth_of_july' then 'country'
    when 'us_halloween' then 'country'
    when 'us_thanksgiving' then 'country'
    when 'es_reyes' then 'country'
    when 'es_san_juan' then 'country'
    when 'gb_bonfire_night' then 'country'
  end
$$;


ALTER FUNCTION "app_private"."challenge_kind"("p_id" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."challenge_kind"("p_id" "text") IS 'Kind of a challenge id (monthly, dated, season, annual, goal, country), or null for an unknown id.';



CREATE OR REPLACE FUNCTION "app_private"."challenge_month_open"("p_month" "date", "p_now" timestamp with time zone DEFAULT "now"()) RETURNS boolean
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select p_month between pg_catalog.date_trunc('month', (p_now - interval '14 hours') at time zone 'UTC')::date
                     and pg_catalog.date_trunc('month', (p_now + interval '14 hours') at time zone 'UTC')::date
$$;


ALTER FUNCTION "app_private"."challenge_month_open"("p_month" "date", "p_now" timestamp with time zone) OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."challenge_month_open"("p_month" "date", "p_now" timestamp with time zone) IS 'Whether a month is the current month in some time zone (UTC-12 to UTC+14) at p_now.';



CREATE OR REPLACE FUNCTION "app_private"."challenge_period_end"("p_period" "text") RETURNS "date"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case app_private.challenge_period_kind(p_period)
    when 'annual' then pg_catalog.make_date(p_period::integer + 1, 1, 1)
    when 'season' then (app_private.challenge_period_start(p_period) + interval '3 months')::date
  end
$$;


ALTER FUNCTION "app_private"."challenge_period_end"("p_period" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."challenge_period_end"("p_period" "text") IS 'The first day after a season or a year.';



CREATE OR REPLACE FUNCTION "app_private"."challenge_period_kind"("p_period" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
  select case
    when p_period ~ '^[0-9]{4}-E[1-4]$' then 'season'
    when p_period ~ '^[0-9]{4}$' then 'annual'
  end
$_$;


ALTER FUNCTION "app_private"."challenge_period_kind"("p_period" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."challenge_period_kind"("p_period" "text") IS 'The challenge kind a period belongs to: season (YYYY-E1..E4) or annual (YYYY); null for any other shape.';



CREATE OR REPLACE FUNCTION "app_private"."challenge_period_open"("p_period" "text", "p_now" timestamp with time zone DEFAULT "now"()) RETURNS boolean
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select coalesce(p_period in (
    app_private.season_period(((p_now - interval '14 hours') at time zone 'UTC')::date),
    app_private.season_period(((p_now + interval '14 hours') at time zone 'UTC')::date),
    pg_catalog.to_char((p_now - interval '14 hours') at time zone 'UTC', 'YYYY'),
    pg_catalog.to_char((p_now + interval '14 hours') at time zone 'UTC', 'YYYY')), false)
$$;


ALTER FUNCTION "app_private"."challenge_period_open"("p_period" "text", "p_now" timestamp with time zone) OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."challenge_period_open"("p_period" "text", "p_now" timestamp with time zone) IS 'Whether a season or a year is the current one in some time zone (UTC-12 to UTC+14) at p_now.';



CREATE OR REPLACE FUNCTION "app_private"."challenge_period_start"("p_period" "text") RETURNS "date"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case app_private.challenge_period_kind(p_period)
    when 'annual' then pg_catalog.make_date(p_period::integer, 1, 1)
    when 'season' then pg_catalog.make_date(pg_catalog.left(p_period, 4)::integer,
                                            pg_catalog.right(p_period, 1)::integer * 3, 1)
  end
$$;


ALTER FUNCTION "app_private"."challenge_period_start"("p_period" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."challenge_stamp_allowed"("p_user" "uuid", "p_challenge" "text", "p_period" "text") RETURNS boolean
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $_$
  select case app_private.challenge_kind(p_challenge)
    when 'annual' then exists (
      select 1 from public.challenge_period_enrollments e
       where e.user_id = p_user and e.challenge_id = p_challenge
         and e.period = p_period and p_period ~ '^[0-9]{4}$')
    when 'season' then exists (
      select 1 from public.challenge_period_enrollments e
       where e.user_id = p_user and e.challenge_id = p_challenge
         and e.period = p_period and p_period ~ '^[0-9]{4}-E[1-4]$')
    when 'monthly' then exists (
      select 1 from public.challenge_enrollments e
       where e.user_id = p_user and e.challenge_id = p_challenge
         and p_period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
         and e.month = (p_period || '-01')::date)
    when 'dated' then exists (
      select 1 from public.challenge_enrollments e
       where e.user_id = p_user and e.challenge_id = p_challenge
         and p_period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
         and e.month = (p_period || '-01')::date)
    when 'country' then case when p_period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
      then p_period >= '2027-01'
           and substring(p_period from 6 for 2)::integer = app_private.challenge_fixed_month(p_challenge)
      else false end
    when 'goal' then p_period ~ '^[0-9]{4}$' and exists (
      select 1 from public.annual_film_goals g
       where g.user_id = p_user and g.year = p_period::integer
         and app_private.goal_created_in_year(g.created_at, g.year))
    else false
  end
$_$;


ALTER FUNCTION "app_private"."challenge_stamp_allowed"("p_user" "uuid", "p_challenge" "text", "p_period" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."challenge_stamp_allowed"("p_user" "uuid", "p_challenge" "text", "p_period" "text") IS 'Whether an account may keep a stamp: every stamp needs that period''s sign-up to that challenge; the Meta anual one, a goal for that year set within it; a country one, only its own month from 2027 on.';



CREATE OR REPLACE FUNCTION "app_private"."challenge_stamp_target_ok"("p_user" "uuid", "p_challenge" "text", "p_period" "text", "p_target" integer) RETURNS boolean
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $_$
  select case when app_private.challenge_kind(p_challenge) = 'goal'
    then p_period ~ '^[0-9]{4}$' and exists (
      select 1 from public.annual_film_goals g
       where g.user_id = p_user and g.year = p_period::integer
         and g.target_rolls = p_target)
    else p_target is null end
$_$;


ALTER FUNCTION "app_private"."challenge_stamp_target_ok"("p_user" "uuid", "p_challenge" "text", "p_period" "text", "p_target" integer) OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."challenge_stamp_target_ok"("p_user" "uuid", "p_challenge" "text", "p_period" "text", "p_target" integer) IS 'Whether a stamp''s goal_target is right: the account''s goal for that year for the Meta anual stamp, none for any other.';



CREATE OR REPLACE FUNCTION "app_private"."charge_lab"("p_kind" "text", "p_dev_lab" bigint, "p_scan_lab" bigint) RETURNS bigint
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case p_kind
           when 'scan' then p_scan_lab
           when 'dev' then p_dev_lab
           else coalesce(p_dev_lab, p_scan_lab)
         end
$$;


ALTER FUNCTION "app_private"."charge_lab"("p_kind" "text", "p_dev_lab" bigint, "p_scan_lab" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."check_film_line"("p_film_stock_id" bigint, "p_format" integer) RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
begin
  if p_format is null or p_format not in (35, 120, 110, 8, 16, 45)
     or not exists (
       select 1 from public.film_stocks s
       where s.id = p_film_stock_id
         and (s.status = 'approved'
              or (s.created_by = auth.uid() and s.status in ('pending', 'rejected')))
     ) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
end;
$$;


ALTER FUNCTION "app_private"."check_film_line"("p_film_stock_id" bigint, "p_format" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."check_identity_links"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare uid uuid; candidate uuid[];
begin
  candidate := array[
    (to_jsonb(new)->>'user_id')::uuid, (to_jsonb(old)->>'user_id')::uuid,
    (to_jsonb(new)->>'owner_user_id')::uuid, (to_jsonb(old)->>'owner_user_id')::uuid
  ];
  foreach uid in array candidate loop
    if uid is null then continue; end if;
    if exists (
      select 1 from app_private.profile_identities i
      where i.user_id=uid and i.username is not null and not exists (
        select 1 from app_private.username_claims c
        where c.username=i.username and c.state='active' and c.owner_user_id=i.user_id
      )
    ) or exists (
      select 1 from app_private.username_claims c where c.owner_user_id=uid and c.state='active'
      and not exists (select 1 from app_private.profile_identities i
        where i.user_id=uid and i.username=c.username)
    ) then
      raise exception 'Identity and active username must match' using errcode='23514';
    end if;
  end loop;
  return null;
end $$;


ALTER FUNCTION "app_private"."check_identity_links"() OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."check_local_date"("p_today" "date") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
begin
  if p_today is null or p_today > current_date + 1 or p_today < current_date - 365 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
end;
$$;


ALTER FUNCTION "app_private"."check_local_date"("p_today" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."check_purchase_fields"("p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
begin
  if (p_unit_price_minor is null) <> (p_currency is null)
     or (p_unit_price_minor is not null
         and (p_unit_price_minor < 0 or p_unit_price_minor > 1000000000000))
     or (p_currency is not null and not exists (
           select 1 from public.currencies c where c.code = p_currency and c.active))
     or (p_purchased_on is not null
         and (p_purchased_on > current_date + 1 or p_purchased_on < date '1900-01-01')) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
end;
$$;


ALTER FUNCTION "app_private"."check_purchase_fields"("p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."claim_username"("uid" "uuid", "candidate" "text", "old_name" "text", "at_time" timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare key text; target app_private.username_claims%rowtype;
begin
  if not app_private.valid_username(candidate) then
    raise exception 'Username invalid' using errcode='P1001';
  end if;
  for key in select distinct value collate "C" as value from unnest(array[candidate,old_name]) value
    where value is not null order by value loop
    perform pg_advisory_xact_lock(hashtextextended('analog.username:'||key,0));
  end loop;
  select * into target from app_private.username_claims where username=candidate for update;
  if found and not coalesce((
    (target.state='held' and target.held_until <= at_time) or
    (target.state='reserved' and target.reserved_for_user_id=uid)
  ),false) then
    raise exception 'Username unavailable' using errcode='P1002';
  end if;
  if old_name is not null then
    update app_private.username_claims set
      state=case when reserved_for_user_id is not null then 'reserved' else 'held' end,
      owner_user_id=null,
      held_until=case when reserved_for_user_id is not null then null else at_time+interval '720 hours' end
    where username=old_name and state='active' and owner_user_id=uid;
    if not found then raise exception 'Identity changed' using errcode='P1004'; end if;
  end if;
  insert into app_private.username_claims(username,state,owner_user_id)
    values(candidate,'active',uid)
    on conflict(username) do update set state='active',owner_user_id=excluded.owner_user_id,held_until=null;
end $$;


ALTER FUNCTION "app_private"."claim_username"("uid" "uuid", "candidate" "text", "old_name" "text", "at_time" timestamp with time zone) OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."cleanup_username_holds"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare n integer;
begin
  -- No account link remains in a hold. Recheck state/deadline after waiting on
  -- row locks; a concurrent claim changes state and cannot be removed here.
  with expired as (select username from app_private.username_claims
    where state='held' and held_until<=clock_timestamp() order by held_until limit 500 for update skip locked)
  delete from app_private.username_claims c using expired e
    where c.username=e.username and c.state='held' and c.held_until<=clock_timestamp();
  get diagnostics n = row_count;
  return n;
end $$;


ALTER FUNCTION "app_private"."cleanup_username_holds"() OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."command_record"("p_owner" "uuid", "p_command_id" "uuid", "p_kind" "text", "p_request" "jsonb", "p_result" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.inventory_commands (command_id, owner_user_id, kind, request_hash, result)
  values (p_command_id, p_owner, p_kind, md5(p_request::text), p_result);
  return p_result;
end;
$$;


ALTER FUNCTION "app_private"."command_record"("p_owner" "uuid", "p_command_id" "uuid", "p_kind" "text", "p_request" "jsonb", "p_result" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."command_replay"("p_owner" "uuid", "p_command_id" "uuid", "p_kind" "text", "p_request" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_receipt public.inventory_commands%rowtype;
begin
  if p_command_id is null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  -- Dos llegadas simultáneas del mismo comando se ordenan aquí: la segunda
  -- espera a que la primera termine y encuentra su recibo.
  perform pg_advisory_xact_lock(hashtextextended('inventory_cmd:' || p_command_id::text, 0));
  -- Y las escrituras de una misma cuenta, aunque sean comandos distintos.
  perform pg_advisory_xact_lock(hashtextextended('inventory_owner:' || p_owner::text, 0));
  select * into v_receipt from public.inventory_commands where command_id = p_command_id;
  if not found then
    return null;
  end if;
  if v_receipt.owner_user_id is distinct from p_owner
     or v_receipt.kind is distinct from p_kind
     or v_receipt.request_hash is distinct from md5(p_request::text) then
    raise exception 'command_conflict' using errcode = 'P1106';
  end if;
  return v_receipt.result;
end;
$$;


ALTER FUNCTION "app_private"."command_replay"("p_owner" "uuid", "p_command_id" "uuid", "p_kind" "text", "p_request" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."costs_freeze_equipment"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if public.borrado_de_cuenta_en_curso()
     or not exists (select 1 from auth.users u where u.id = old.owner_user_id) then
    return old;
  end if;
  if tg_table_name = 'cameras' then
    update public.equipment_purchases
       set label = btrim(coalesce(old.maker, '') || ' ' || coalesce(old.model, '')), version = version + 1
     where camera_id = old.id and owner_user_id = old.owner_user_id;
  else
    update public.equipment_purchases
       set label = btrim(coalesce(old.maker, '') || ' ' || coalesce(old.model, '')), version = version + 1
     where lens_id = old.id and owner_user_id = old.owner_user_id;
  end if;
  return old;
end;
$$;


ALTER FUNCTION "app_private"."costs_freeze_equipment"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."costs_freeze_roll"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if public.borrado_de_cuenta_en_curso()
     or not exists (select 1 from auth.users u where u.id = old.owner_user_id) then
    return old;
  end if;
  update public.film_purchases
     set film_stock_id = old.film_stock_id, format = old.format, roll_code = old.code,
         version = version + 1
   where roll_id = old.id and origin = 'roll' and owner_user_id = old.owner_user_id;
  update public.lab_charges
     set lab_id = app_private.charge_lab(kind, old.dev_lab_id, old.scan_lab_id), roll_code = old.code,
         version = version + 1
   where roll_id = old.id and owner_user_id = old.owner_user_id;
  return old;
end;
$$;


ALTER FUNCTION "app_private"."costs_freeze_roll"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."costs_set_source"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if tg_table_name = 'film_purchases' then
    if new.origin = 'roll' then
      new.source_roll_id := coalesce(new.source_roll_id, new.roll_id);
    end if;
  elsif tg_table_name = 'lab_charges' then
    new.source_roll_id := coalesce(new.source_roll_id, new.roll_id);
  else
    new.source_item_id := coalesce(new.source_item_id, new.camera_id, new.lens_id);
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."costs_set_source"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."costs_writer"() RETURNS "uuid"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'not_authenticated' using errcode = 'P1101';
  end if;
  if not app_private.feature_enabled(v_user, 'costs') then
    raise exception 'not_enabled' using errcode = 'P1102';
  end if;
  return v_user;
end;
$$;


ALTER FUNCTION "app_private"."costs_writer"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."current_request_user"() RETURNS "uuid"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select auth.uid()
$$;


ALTER FUNCTION "app_private"."current_request_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."dedupe_film_stocks"() RETURNS integer
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  g record;
  v_winner bigint;
  v_loser bigint;
  n integer := 0;
begin
  for g in
    select array_agg(id order by (in_catalog is true) desc, id) as ids
      from public.film_stocks
     where status = 'approved'
     group by app_private.film_stock_key(manufacturer, name)
    having count(*) > 1
    union all
    select array_agg(id order by id)
      from public.film_stocks
     where status in ('pending', 'rejected')
     group by created_by, app_private.film_stock_key(manufacturer, name)
    having count(*) > 1
  loop
    v_winner := g.ids[1];
    update public.film_stocks w
       set iso = coalesce(w.iso, (select s.iso from public.film_stocks s
                                   where s.id = any (g.ids[2:]) and s.iso is not null
                                   order by s.id limit 1)),
           type = coalesce(w.type, (select s.type from public.film_stocks s
                                     where s.id = any (g.ids[2:]) and s.type is not null
                                     order by s.id limit 1))
     where w.id = v_winner;
    foreach v_loser in array g.ids[2:] loop
      perform app_private.merge_film_stock(v_loser, v_winner);
      n := n + 1;
    end loop;
  end loop;
  return n;
end;
$$;


ALTER FUNCTION "app_private"."dedupe_film_stocks"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."exposure_location_country_follows"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if new.location_lat is null then
    new.location_country_code := null;
  end if;
  return new;
end
$$;


ALTER FUNCTION "app_private"."exposure_location_country_follows"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."feature_enabled"("p_user" "uuid", "p_feature" "text") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select coalesce((
    select exists (
             select 1 from public.profiles p
             where p.user_id = p_user and p.status = 'approved'
           )
       and (f.enabled_for_everyone or exists (
             select 1 from app_private.feature_members m
             where m.feature = f.feature and m.user_id = p_user
           ))
    from app_private.feature_flags f
    where f.feature = p_feature
  ), false)
$$;


ALTER FUNCTION "app_private"."feature_enabled"("p_user" "uuid", "p_feature" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."film_process_ok"("p_process" "text") RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select p_process is null
      or p_process in ('C-41', 'E-6', 'ECN-2', 'ECN-2/C-41', 'BW', 'OTHER')
$$;


ALTER FUNCTION "app_private"."film_process_ok"("p_process" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."film_stock_key"("p_manufacturer" "text", "p_name" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select lower(btrim(regexp_replace(
    coalesce(p_manufacturer, '') || ' ' || coalesce(p_name, ''),
    '\s+', ' ', 'g')))
$$;


ALTER FUNCTION "app_private"."film_stock_key"("p_manufacturer" "text", "p_name" "text") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."film_stocks" (
    "id" bigint NOT NULL,
    "manufacturer" "text" NOT NULL,
    "name" "text" NOT NULL,
    "iso" integer,
    "type" "text",
    "in_catalog" boolean DEFAULT true,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"(),
    "reviewed_by" "uuid",
    "reviewed_at" timestamp with time zone,
    "merged_into" bigint,
    "manufacturer_id" bigint NOT NULL,
    "process" "text",
    CONSTRAINT "film_stocks_iso_positive" CHECK ((("iso" IS NULL) OR ("iso" >= 1))),
    CONSTRAINT "film_stocks_merged_into_check" CHECK ((("status" = 'merged'::"text") = ("merged_into" IS NOT NULL))),
    CONSTRAINT "film_stocks_process_check" CHECK ((("process" IS NULL) OR ("process" = ANY (ARRAY['C-41'::"text", 'E-6'::"text", 'ECN-2'::"text", 'ECN-2/C-41'::"text", 'BW'::"text", 'OTHER'::"text"])))),
    CONSTRAINT "film_stocks_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'merged'::"text"]))),
    CONSTRAINT "film_stocks_type_check" CHECK (("type" = ANY (ARRAY['COLOR'::"text", 'B/W'::"text", 'SLIDE'::"text"])))
);


ALTER TABLE "public"."film_stocks" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."film_stock_snapshot"("f" "public"."film_stocks") RETURNS "jsonb"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select jsonb_build_object('manufacturer_id', f.manufacturer_id, 'manufacturer', f.manufacturer,
    'name', f.name, 'iso', f.iso, 'type', f.type, 'process', f.process, 'status', f.status,
    'merged_into', f.merged_into, 'reviewed_by', f.reviewed_by, 'reviewed_at', f.reviewed_at)
$$;


ALTER FUNCTION "app_private"."film_stock_snapshot"("f" "public"."film_stocks") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."film_stocks_manufacturer"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if tg_op = 'INSERT' and new.manufacturer_id is null
     or tg_op = 'UPDATE' and new.manufacturer is distinct from old.manufacturer
        and new.manufacturer_id is not distinct from old.manufacturer_id then
    new.manufacturer_id := app_private.manufacturer_for(
      new.manufacturer, new.created_by, new.status = 'approved');
  end if;
  select m.name into new.manufacturer
    from public.manufacturers m where m.id = new.manufacturer_id;
  if new.manufacturer is null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."film_stocks_manufacturer"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."film_unit_expired"("p_expiration" "jsonb", "p_declared_fresh" boolean, "p_on" "date") RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case
    when p_expiration is null then not coalesce(p_declared_fresh, true)
    when jsonb_typeof(p_expiration -> 'month') = 'number' then
      p_on > (make_date((p_expiration ->> 'year')::integer, (p_expiration ->> 'month')::integer, 1)
              + interval '1 month' - interval '1 day')::date
    else p_on > make_date((p_expiration ->> 'year')::integer, 12, 31)
  end
$$;


ALTER FUNCTION "app_private"."film_unit_expired"("p_expiration" "jsonb", "p_declared_fresh" boolean, "p_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."gear_live"("p_kind" "text", "p_id" bigint, "p_owner" "uuid") RETURNS bigint
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."gear_live"("p_kind" "text", "p_id" bigint, "p_owner" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."goal_created_in_year"("p_created" timestamp with time zone, "p_year" integer) RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select p_created >= pg_catalog.make_timestamptz(p_year, 1, 1, 0, 0, 0, 'UTC') - interval '14 hours'
     and p_created < pg_catalog.make_timestamptz(p_year + 1, 1, 1, 0, 0, 0, 'UTC') + interval '14 hours'
$$;


ALTER FUNCTION "app_private"."goal_created_in_year"("p_created" timestamp with time zone, "p_year" integer) OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."goal_created_in_year"("p_created" timestamp with time zone, "p_year" integer) IS 'Whether a Meta anual was set within its own year in some time zone (UTC-12 to UTC+14).';



CREATE OR REPLACE FUNCTION "app_private"."inactivity_delete_on"("p_last" timestamp with time zone) RETURNS "date"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select (date_trunc('month', (p_last at time zone 'America/Mexico_City') + interval '24 months')
          + interval '1 month')::date - 1;
$$;


ALTER FUNCTION "app_private"."inactivity_delete_on"("p_last" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inactivity_eom"("p_now" timestamp with time zone, "p_months" integer) RETURNS "date"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select (date_trunc('month', p_now at time zone 'America/Mexico_City')
          + make_interval(months => p_months + 1))::date - 1;
$$;


ALTER FUNCTION "app_private"."inactivity_eom"("p_now" timestamp with time zone, "p_months" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inactivity_last_activity"("p_uid" "uuid") RETURNS timestamp with time zone
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select coalesce(
           greatest(u.last_sign_in_at,
                    (select p.last_mobile_seen_at from public.profiles p where p.user_id = u.id),
                    (select max(coalesce(s.refreshed_at at time zone 'UTC', s.updated_at))
                       from auth.sessions s where s.user_id = u.id)),
           u.created_at)
  from auth.users u where u.id = p_uid;
$$;


ALTER FUNCTION "app_private"."inactivity_last_activity"("p_uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inactivity_mail_claim"("p_limit" integer DEFAULT 50) RETURNS TABLE("id" "uuid", "kind" "text", "email" "text", "locale" "text", "delete_on" "date", "months_inactive" integer, "payload" "jsonb")
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  return query
  with picked as (
    select m.id from app_private.inactivity_mail m
     where m.delete_on >= (now() at time zone 'America/Mexico_City')::date
       and (m.status = 'pending'
        or (m.status = 'error' and m.attempts < 5)
        or (m.status = 'sending' and m.claimed_at < now() - interval '10 minutes'))
     order by m.attempts, m.created_at
     limit p_limit
     for update skip locked
  ), claimed as (
    update app_private.inactivity_mail m
       set status = 'sending', claimed_at = now()
      from picked where m.id = picked.id
    returning m.*
  )
  select c.id, c.kind, u.email::text,
         coalesce(nullif(u.raw_user_meta_data ->> 'locale', ''), 'es'),
         c.delete_on,
         case when u.id is null then null else
           (select (extract(year from x.g) * 12 + extract(month from x.g))::integer
              from (select age(now(), app_private.inactivity_last_activity(u.id)) as g) x)
         end,
         c.payload
    from claimed c
    left join auth.users u on u.id = c.user_id;
end;
$$;


ALTER FUNCTION "app_private"."inactivity_mail_claim"("p_limit" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inactivity_mail_complete"("p_id" "uuid", "p_status" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if p_status not in ('sent', 'rejected', 'error') then
    raise exception 'inactivity_mail_complete: bad status %', p_status;
  end if;
  update app_private.inactivity_mail m
     set status = p_status,
         attempts = m.attempts + 1,
         sent_at = case when p_status in ('sent', 'rejected') then now() else m.sent_at end
   where m.id = p_id and m.status = 'sending';
end;
$$;


ALTER FUNCTION "app_private"."inactivity_mail_complete"("p_id" "uuid", "p_status" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inactivity_mail_due"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select exists (
    select 1 from app_private.inactivity_mail m
     where m.delete_on >= (now() at time zone 'America/Mexico_City')::date
       and (m.status = 'pending'
        or (m.status = 'error' and m.attempts < 5)
        or (m.status = 'sending' and m.claimed_at < now() - interval '10 minutes')));
$$;


ALTER FUNCTION "app_private"."inactivity_mail_due"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inactivity_mail_flush"() RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_url text := (select c.config_value from public.private_app_config c where c.config_key = 'inactivity_mail_url');
  v_secret text := (select c.config_value from public.private_app_config c where c.config_key = 'inactivity_mail_secret');
begin
  if nullif(v_url, '') is null or nullif(v_secret, '') is null then
    return;
  end if;
  begin
    perform net.http_post(
      url := v_url,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-inactivity-secret', v_secret),
      body := '{}'::jsonb,
      -- Stay connected while the function sends (its budget is 40 s).
      timeout_milliseconds := 45000
    );
  exception when others then
    raise warning 'inactivity_mail_flush: % %', sqlstate, sqlerrm;
  end;
end;
$$;


ALTER FUNCTION "app_private"."inactivity_mail_flush"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inactivity_monthly"("p_now" timestamp with time zone DEFAULT "now"()) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_two date := app_private.inactivity_eom(p_now, 2);
  v_this date := app_private.inactivity_eom(p_now, 0);
  v_due integer;
  v_rejected integer;
begin
  -- 0. Exempted (or made founder) after the warning: out of the process, and
  --    what was still waiting to be sent is dropped.
  with gone as (
    delete from app_private.inactivity_accounts a
     where exists (select 1 from app_private.inactivity_exempt e where e.user_id = a.user_id)
        or exists (select 1 from public.user_roles r where r.user_id = a.user_id and r.is_founder)
    returning a.user_id
  )
  delete from app_private.inactivity_mail m using gone
   where m.user_id = gone.user_id and m.status not in ('sent', 'rejected');

  -- 1. Activity after the warning: the clock starts again.
  with back as (
    delete from app_private.inactivity_accounts a
     where app_private.inactivity_last_activity(a.user_id) > a.warned_at
    returning a.user_id
  )
  delete from app_private.inactivity_mail m using back where m.user_id = back.user_id;

  -- 2. New accounts that will be due within two months: warn them now, with
  --    the date two months ahead (about 90 days).
  with due as (
    insert into app_private.inactivity_accounts (user_id, delete_on, warned_at)
    select u.id, v_two, p_now
      from auth.users u
     where not exists (select 1 from app_private.inactivity_accounts a where a.user_id = u.id)
       and not exists (select 1 from app_private.inactivity_exempt e where e.user_id = u.id)
       and not exists (select 1 from public.user_roles r where r.user_id = u.id and r.is_founder)
       and app_private.inactivity_delete_on(app_private.inactivity_last_activity(u.id)) <= v_two
    returning user_id
  )
  insert into app_private.inactivity_mail (kind, user_id, delete_on)
  select 'warning', due.user_id, v_two from due
  on conflict do nothing;

  -- 3. A warning that never left, or left too late (less than ~85 days
  --    before its date): drop it and start the ~90 days again. A warning
  --    already dated this month's v_two is this month's: a second run the same
  --    day leaves it alone.
  with again as (
    update app_private.inactivity_accounts a
       set delete_on = v_two, warned_at = p_now, reminded_at = null
     where a.delete_on < v_two
       and not exists (select 1 from app_private.inactivity_mail m
                        where m.user_id = a.user_id and m.kind = 'warning'
                          and m.delete_on = a.delete_on and m.status in ('sent', 'rejected')
                          and m.sent_at::date <= a.delete_on - 85)
    returning a.user_id
  ), dropped as (
    delete from app_private.inactivity_mail m using again
     where m.user_id = again.user_id and m.status not in ('sent', 'rejected')
    returning m.user_id
  )
  insert into app_private.inactivity_mail (kind, user_id, delete_on)
  select 'warning', again.user_id, v_two from again
  on conflict do nothing;

  -- 4. Due at the end of this month: a last reminder to each, and the count
  --    to the owner. The count is what the next purge will delete: this
  --    month's accounts and any left over from a paused month.
  with remind as (
    update app_private.inactivity_accounts a
       set reminded_at = p_now
     where a.delete_on = v_this and a.reminded_at is null
    returning a.user_id
  )
  insert into app_private.inactivity_mail (kind, user_id, delete_on)
  select 'last_reminder', remind.user_id, v_this from remind
  on conflict do nothing;

  select count(*),
         count(*) filter (where exists (
           select 1 from app_private.inactivity_mail m
            where m.user_id = a.user_id and m.kind = 'warning'
              and m.delete_on = a.delete_on and m.status = 'rejected'))
    into v_due, v_rejected
    from app_private.inactivity_accounts a
   where a.delete_on <= v_this;

  if v_due > 0 then
    insert into app_private.inactivity_mail (kind, user_id, delete_on, payload)
    values ('admin_summary', null, v_this,
            jsonb_build_object('count', v_due, 'undeliverable', v_rejected))
    on conflict do nothing;
  end if;

  perform app_private.inactivity_mail_flush();
end;
$$;


ALTER FUNCTION "app_private"."inactivity_monthly"("p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inactivity_purge"("p_now" timestamp with time zone DEFAULT "now"()) RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_today date := (p_now at time zone 'America/Mexico_City')::date;
  v_paused boolean := coalesce((select c.config_value = 'true' from public.private_app_config c
                                 where c.config_key = 'inactivity_purge_paused'), false);
  v_deleted integer := 0;
  r record;
begin
  if v_paused then
    insert into app_private.inactivity_purge_log (run_at, deleted, paused) values (p_now, 0, true)
    on conflict (run_at) do update set deleted = 0, paused = true;
    return 0;
  end if;

  for r in
    select a.user_id
      from app_private.inactivity_accounts a
     where a.delete_on < v_today
       and exists (select 1 from app_private.inactivity_mail m
                    where m.user_id = a.user_id and m.kind = 'warning' and m.delete_on = a.delete_on
                      and m.status in ('sent', 'rejected') and m.sent_at::date <= a.delete_on - 85)
       and app_private.inactivity_last_activity(a.user_id) <= a.warned_at
       and app_private.inactivity_delete_on(app_private.inactivity_last_activity(a.user_id)) <= a.delete_on
       and not exists (select 1 from app_private.inactivity_exempt e where e.user_id = a.user_id)
       and not exists (select 1 from public.user_roles x where x.user_id = a.user_id and x.is_founder)
  loop
    begin
      -- The same path as delete_my_account: a legitimate bulk delete that
      -- leaves no copy in the trash; film_stocks and labs keep the rows
      -- without an author (ON DELETE SET NULL). Checks stay deferred during
      -- the delete, as at commit (the identity check needs the whole cascade
      -- done), and run right after it, inside this account's block: a failure
      -- rolls back this account only, not the whole purge at commit.
      set constraints all deferred;
      perform set_config('app.borrando_cuenta', 'si', true);
      delete from auth.users where id = r.user_id;
      set constraints all immediate;
      perform set_config('app.borrando_cuenta', '', true);
      v_deleted := v_deleted + 1;
    exception when others then
      raise warning 'inactivity_purge: % %', sqlstate, sqlerrm;
    end;
  end loop;

  insert into app_private.inactivity_purge_log (run_at, deleted, paused) values (p_now, v_deleted, false)
  on conflict (run_at) do update set deleted = excluded.deleted, paused = false;
  return v_deleted;
end;
$$;


ALTER FUNCTION "app_private"."inactivity_purge"("p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_activate"("p_uid" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_new integer;
begin
  insert into public.inbox_accounts (user_id, activated_at) values (p_uid, now())
  on conflict do nothing;
  get diagnostics v_new = row_count;
  if v_new > 0 then
    perform app_private.inbox_evaluate(p_uid, now());
  end if;
end;
$$;


ALTER FUNCTION "app_private"."inbox_activate"("p_uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_admin_block"("p_uid" "uuid") RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select case when public.app_is_admin(p_uid) then jsonb_build_object(
    'es_admin', true,
    'labs_pending', (select count(*) from public.labs l where l.status = 'pending'),
    'role_requests', (select count(*) from public.admin_actions x where x.status = 'pending'),
    'has_news', coalesce(
      greatest((select max(l.created_at) from public.labs l where l.status = 'pending'),
               (select max(x.created_at) from public.admin_actions x where x.status = 'pending'))
        > coalesce((select a.admin_read_at from public.inbox_accounts a where a.user_id = p_uid),
                   '-infinity'::timestamptz),
      false))
  else jsonb_build_object('es_admin', false)
  end;
$$;


ALTER FUNCTION "app_private"."inbox_admin_block"("p_uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_caller"() RETURNS "uuid"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = 'P1201';
  end if;
  if not exists (select 1 from public.profiles p where p.user_id = v_uid and p.status = 'approved') then
    raise exception 'profile_not_approved' using errcode = 'P1202';
  end if;
  return v_uid;
end;
$$;


ALTER FUNCTION "app_private"."inbox_caller"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_camera_kind"("p_camera_id" bigint) RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select case
    when c.lens_setup_confirmed_at is not null then
      case when c.supports_interchangeable_lenses then 'interchangeable' else 'fixed' end
    when not c.supports_interchangeable_lenses then 'fixed'
    when exists (select 1 from public.roll_exposures e join public.rolls r on r.id = e.roll_id
                 where r.camera_id = c.id and r.owner_user_id = c.owner_user_id
                   and e.lens_source = 'fixed_camera') then 'fixed'
    when nullif(btrim(coalesce(c.mount, '')), '') is not null then 'interchangeable'
    when exists (select 1 from public.rolls r
                 where r.camera_id = c.id and r.owner_user_id = c.owner_user_id
                   and app_private.inbox_roll_has_lens(r.id)) then 'interchangeable'
    else 'unknown'
  end
  from public.cameras c
  where c.id = p_camera_id;
$$;


ALTER FUNCTION "app_private"."inbox_camera_kind"("p_camera_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_cleanup"("p_uid" "uuid", "p_now" timestamp with time zone) RETURNS "void"
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  delete from public.inbox_notices n
  where n.owner_user_id = p_uid
    and n.kind <> 'policy_change'
    and not (n.kind = 'backlog_incomplete' and n.dismissed_at is not null)
    -- Deleted but still true stays: removing it would let the inbox create it
    -- again with nothing new. It goes 90 days after being resolved.
    and n.resolved_at <= p_now - interval '90 days';
$$;


ALTER FUNCTION "app_private"."inbox_cleanup"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_develop_waiting"("p_uid" "uuid", "p_now" timestamp with time zone) RETURNS TABLE("roll_id" bigint, "started_at" timestamp with time zone)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  with z as materialized (
    select app_private.inbox_zone(p_uid) as zone,
           (select a.activated_at from public.inbox_accounts a where a.user_id = p_uid) as activated_at
  )
  select r.id, coalesce(r.marked_to_develop_at, z.activated_at)
  from public.rolls r, z
  where r.owner_user_id = p_uid and r.status = 'To Develop'
    and (p_now at time zone z.zone)::date
        >= (coalesce(r.marked_to_develop_at, z.activated_at) at time zone z.zone)::date + 14
  order by 2, r.id;
$$;


ALTER FUNCTION "app_private"."inbox_develop_waiting"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_eval_backlog"("p_uid" "uuid", "p_now" timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_first boolean := (select a.last_evaluated_on is null from public.inbox_accounts a where a.user_id = p_uid);
begin
  if not exists (select 1 from app_private.inbox_roll_gaps(p_uid) g where g.is_old) then
    return;
  end if;
  insert into public.inbox_notices (owner_user_id, kind, detected_at, shown_at, rang_at, read_at)
  values (p_uid, 'backlog_incomplete', p_now, p_now, p_now, case when v_first then null else p_now end)
  on conflict do nothing;
  update public.inbox_notices n
     set resolved_at = null
   where n.owner_user_id = p_uid and n.kind = 'backlog_incomplete'
     and n.resolved_at is not null and n.dismissed_at is null;
end;
$$;


ALTER FUNCTION "app_private"."inbox_eval_backlog"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_eval_develop"("p_uid" "uuid", "p_now" timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_zone text := app_private.inbox_zone(p_uid);
  v_today date := (p_now at time zone v_zone)::date;
  v_activated timestamptz := (select a.activated_at from public.inbox_accounts a where a.user_id = p_uid);
  v_rang boolean;
begin
  -- Un rollo que salió de Por revelar olvida su cuenta.
  delete from public.inbox_develop_rings d
   where d.owner_user_id = p_uid
     and not exists (select 1 from public.rolls r where r.id = d.roll_id and r.status = 'To Develop');

  if not app_private.inbox_reminders_on(p_uid) then
    return;
  end if;

  with w as (
    select r.id, coalesce(r.marked_to_develop_at, v_activated) as started
    from public.rolls r
    where r.owner_user_id = p_uid and r.status = 'To Develop'
  ),
  t as (
    select w.id, w.started,
           case when v_today >= (w.started at time zone v_zone)::date + 44 then 2
                when v_today >= (w.started at time zone v_zone)::date + 14 then 1
                else 0 end as target,
           -- Si la fecha cambió, el rollo volvió a entrar: cuenta nueva.
           case when d.roll_id is null or d.started_at <> w.started then 0 else d.rings end as prev
    from w left join public.inbox_develop_rings d on d.roll_id = w.id
  ),
  up as (
    insert into public.inbox_develop_rings (roll_id, owner_user_id, started_at, rings)
    select t.id, p_uid, t.started, t.target from t
    on conflict (roll_id) do update
      set started_at = excluded.started_at, rings = excluded.rings
  )
  select exists (select 1 from t where t.target > t.prev) into v_rang;

  if v_rang then
    insert into public.inbox_notices (owner_user_id, kind, detected_at, shown_at, rang_at)
    values (p_uid, 'develop_reminder', p_now, p_now, p_now)
    on conflict do nothing;
    update public.inbox_notices n
       set shown_at = coalesce(n.shown_at, p_now), rang_at = p_now, read_at = null, resolved_at = null,
           dismissed_at = null  -- a new ring brings a deleted reminder back
     where n.owner_user_id = p_uid and n.kind = 'develop_reminder';
  end if;
end;
$$;


ALTER FUNCTION "app_private"."inbox_eval_develop"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_eval_gaps"("p_uid" "uuid", "p_now" timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_today date := app_private.inbox_local_date(p_uid, p_now);
begin
  insert into public.inbox_notices (owner_user_id, kind, roll_id, camera_id, detected_at)
  select p_uid, g.kind, g.roll_id, g.camera_id, p_now
  from app_private.inbox_roll_gaps(p_uid) g
  where not g.is_old
  on conflict do nothing;

  -- Se completó antes de verse: se borra, y si vuelve a faltar empieza otro margen.
  with g as materialized (
    select g.kind, g.roll_id, g.camera_id from app_private.inbox_roll_gaps(p_uid) g where not g.is_old
  )
  delete from public.inbox_notices n
  where n.owner_user_id = p_uid and n.shown_at is null
    and n.kind in ('missing_camera', 'missing_lens', 'missing_lab', 'camera_lens_question')
    and not exists (select 1 from g where g.kind = n.kind
                      and g.roll_id is not distinct from n.roll_id
                      and g.camera_id is not distinct from n.camera_id);

  update public.inbox_notices n
     set shown_at = p_now, rang_at = p_now, read_at = null
   where n.owner_user_id = p_uid and n.shown_at is null
     and n.kind in ('missing_camera', 'missing_lens', 'missing_lab', 'camera_lens_question')
     and v_today >= app_private.inbox_local_date(p_uid, n.detected_at) + 3;
end;
$$;


ALTER FUNCTION "app_private"."inbox_eval_gaps"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_eval_username"("p_uid" "uuid", "p_now" timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if app_private.inbox_has_username(p_uid) then
    return;
  end if;
  -- One per account: the identity index stops a second one, and a deleted
  -- one keeps its row, so it is not born again.
  insert into public.inbox_notices (owner_user_id, kind, detected_at, shown_at, rang_at)
  values (p_uid, 'choose_username', p_now, p_now, p_now)
  on conflict do nothing;
end;
$$;


ALTER FUNCTION "app_private"."inbox_eval_username"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_evaluate"("p_uid" "uuid", "p_now" timestamp with time zone DEFAULT "now"()) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if not exists (select 1 from public.inbox_accounts a where a.user_id = p_uid) then
    return;
  end if;
  perform pg_advisory_xact_lock(hashtext('inbox:' || p_uid::text));
  perform app_private.inbox_eval_gaps(p_uid, p_now);
  perform app_private.inbox_eval_backlog(p_uid, p_now);
  perform app_private.inbox_eval_develop(p_uid, p_now);
  perform app_private.inbox_eval_username(p_uid, p_now);
  perform app_private.inbox_resolve(p_uid, p_now);
  perform app_private.inbox_cleanup(p_uid, p_now);
  update public.inbox_accounts
     set last_evaluated_on = app_private.inbox_local_date(p_uid, p_now),
         last_error = null, last_error_at = null
   where user_id = p_uid;
end;
$$;


ALTER FUNCTION "app_private"."inbox_evaluate"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_has_username"("p_uid" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select exists (select 1 from app_private.profile_identities i
                 where i.user_id = p_uid and i.username is not null);
$$;


ALTER FUNCTION "app_private"."inbox_has_username"("p_uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_local_date"("p_uid" "uuid", "p_at" timestamp with time zone) RETURNS "date"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select (p_at at time zone app_private.inbox_zone(p_uid))::date;
$$;


ALTER FUNCTION "app_private"."inbox_local_date"("p_uid" "uuid", "p_at" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_payload"("p_uid" "uuid", "p_now" timestamp with time zone) RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  with roll_json as (
    select r.id, r.camera_id,
           jsonb_build_object('id', r.id, 'code', r.code, 'film_stock_id', r.film_stock_id,
                              'camera_id', r.camera_id) as j
    from public.rolls r where r.owner_user_id = p_uid
  ),
  camera_json as (
    select c.id, jsonb_build_object('id', c.id, 'maker', c.maker, 'model', c.model) as j
    from public.cameras c where c.owner_user_id = p_uid
  ),
  develop_items as (
    select coalesce(jsonb_agg(jsonb_build_object('kind', 'to_develop', 'roll', rj.j, 'camera', cj.j,
                                                 'started_at', w.started_at)
                              order by w.started_at, w.roll_id), '[]'::jsonb) as j
    from app_private.inbox_develop_waiting(p_uid, p_now) w
    join roll_json rj on rj.id = w.roll_id
    left join camera_json cj on cj.id = rj.camera_id
  ),
  backlog_items as (
    select coalesce(jsonb_agg(jsonb_build_object('kind', g.kind, 'roll', rj.j, 'camera', cj.j)
                              order by g.kind, g.roll_id, g.camera_id), '[]'::jsonb) as j
    from app_private.inbox_roll_gaps(p_uid) g
    left join roll_json rj on rj.id = g.roll_id
    left join camera_json cj on cj.id = coalesce(g.camera_id, rj.camera_id)
    where g.is_old
  ),
  notices as (
    select n.*, (n.kind = 'policy_change' and n.first_opened_at is null) as pinned
    from public.inbox_notices n
    where n.owner_user_id = p_uid and n.shown_at is not null and n.dismissed_at is null
  )
  select jsonb_build_object(
    'unread', app_private.inbox_unread(p_uid),
    'notices', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', n.id, 'kind', n.kind, 'shown_at', n.shown_at, 'rang_at', n.rang_at,
               'read', n.read_at is not null, 'resolved', n.resolved_at is not null, 'pinned', n.pinned,
               'roll', rj.j, 'camera', cj.j,
               'policy', case when p.id is not null then jsonb_build_object(
                 'id', p.id, 'title_es', p.title_es, 'title_en', p.title_en,
                 'summary_es', p.summary_es, 'summary_en', p.summary_en,
                 'url', p.url, 'effective_on', p.effective_on) end,
               'items', case n.kind when 'develop_reminder' then (select j from develop_items)
                                    when 'backlog_incomplete' then (select j from backlog_items) end)
             order by n.pinned desc, n.rang_at desc nulls last, n.id)
      from notices n
      left join roll_json rj on rj.id = n.roll_id
      left join camera_json cj on cj.id = coalesce(n.camera_id, rj.camera_id)
      left join public.inbox_policy_notices p on p.id = n.policy_id), '[]'::jsonb),
    'admin', app_private.inbox_admin_block(p_uid),
    'seen_keys', coalesce((select jsonb_agg(s.key order by s.key) from public.inbox_seen_keys s
                           where s.user_id = p_uid), '[]'::jsonb));
$$;


ALTER FUNCTION "app_private"."inbox_payload"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_reminders_on"("p_uid" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select coalesce((select lower(btrim(p.notification_prefs ->> 'roll_reminders'))
                          not in ('false', 'f', '0', 'no', 'off')
                   from public.profiles p where p.user_id = p_uid), true);
$$;


ALTER FUNCTION "app_private"."inbox_reminders_on"("p_uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_resolve"("p_uid" "uuid", "p_now" timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  with g as materialized (
    select g.kind, g.roll_id, g.camera_id from app_private.inbox_roll_gaps(p_uid) g where not g.is_old
  ),
  cur as (
    select n.id,
           exists (select 1 from g where g.kind = n.kind
                     and g.roll_id is not distinct from n.roll_id
                     and g.camera_id is not distinct from n.camera_id) as holds
    from public.inbox_notices n
    where n.owner_user_id = p_uid and n.shown_at is not null
      and n.kind in ('missing_camera', 'missing_lens', 'missing_lab', 'camera_lens_question')
  )
  update public.inbox_notices n
     set resolved_at = case when c.holds then null else p_now end,
         rang_at = case when c.holds then p_now else n.rang_at end,
         read_at = case when c.holds then null else n.read_at end,
         -- Missing again after being fixed is new: a deleted notice comes back.
         dismissed_at = case when c.holds then null else n.dismissed_at end
    from cur c
   where c.id = n.id
     and c.holds = (n.resolved_at is not null);  -- solo los que cambian de estado

  update public.inbox_notices n
     set resolved_at = p_now
   where n.owner_user_id = p_uid and n.kind = 'backlog_incomplete'
     and n.resolved_at is null and n.dismissed_at is null
     and not exists (select 1 from app_private.inbox_roll_gaps(p_uid) g where g.is_old);

  update public.inbox_notices n
     set resolved_at = p_now
   where n.owner_user_id = p_uid and n.kind = 'develop_reminder' and n.resolved_at is null
     and (not app_private.inbox_reminders_on(p_uid)
          or not exists (select 1 from app_private.inbox_develop_waiting(p_uid, p_now)));

  update public.inbox_notices n
     set resolved_at = p_now
   where n.owner_user_id = p_uid and n.kind = 'choose_username' and n.resolved_at is null
     and app_private.inbox_has_username(p_uid);
end;
$$;


ALTER FUNCTION "app_private"."inbox_resolve"("p_uid" "uuid", "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_roll_gaps"("p_uid" "uuid") RETURNS TABLE("kind" "text", "roll_id" bigint, "camera_id" bigint, "is_old" boolean)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  with acct as (
    select coalesce((select a.activated_at from public.inbox_accounts a where a.user_id = p_uid),
                    'infinity'::timestamptz) as activated_at
  ),
  r as (
    select r.id, r.status, r.camera_id, r.camera_snapshot, r.dev_lab_id, r.scan_lab_id,
           coalesce(r.created_at < (select activated_at from acct), true) as is_old
    from public.rolls r
    where r.owner_user_id = p_uid and r.status <> 'In Camera'
  ),
  lensless as (
    select r.id, r.camera_id, r.is_old
    from r join public.cameras c on c.id = r.camera_id and c.owner_user_id = p_uid
    where not app_private.inbox_roll_has_lens(r.id)
  ),
  kinds as (
    select k.camera_id, app_private.inbox_camera_kind(k.camera_id) as kind
    from (select distinct l.camera_id from lensless l) k
  )
  select 'missing_camera', r.id, null::bigint, r.is_old
  from r where r.camera_id is null and r.camera_snapshot is null
  union all
  select 'missing_lab', r.id, null::bigint, r.is_old
  from r where r.status in ('Developed', 'Archived') and r.dev_lab_id is null and r.scan_lab_id is null
  union all
  select 'missing_lens', l.id, null::bigint, l.is_old
  from lensless l join kinds k on k.camera_id = l.camera_id where k.kind = 'interchangeable'
  union all
  select 'camera_lens_question', null::bigint, l.camera_id, bool_and(l.is_old)
  from lensless l join kinds k on k.camera_id = l.camera_id where k.kind = 'unknown'
  group by l.camera_id;
$$;


ALTER FUNCTION "app_private"."inbox_roll_gaps"("p_uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_roll_has_lens"("p_roll_id" bigint) RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select exists (select 1 from public.rolls r
                 where r.id = p_roll_id
                   and (r.lens_id is not null or r.lens_snapshot is not null
                        or nullif(btrim(coalesce(r.lens, '')), '') is not null))
      or exists (select 1 from public.roll_exposures e
                 where e.roll_id = p_roll_id and e.lens_source in ('roll_default', 'frame_selected'));
$$;


ALTER FUNCTION "app_private"."inbox_roll_has_lens"("p_roll_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_tick"("p_now" timestamp with time zone DEFAULT "now"()) RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid;
  v_count integer := 0;
begin
  for v_uid in
    select a.user_id from public.inbox_accounts a
    where (p_now at time zone app_private.inbox_zone(a.user_id))::time >= time '08:00'
      and (a.last_evaluated_on is null
           or a.last_evaluated_on < app_private.inbox_local_date(a.user_id, p_now))
  loop
    begin
      perform app_private.inbox_evaluate(v_uid, p_now);
      v_count := v_count + 1;
    exception when others then
      update public.inbox_accounts
         set last_error = left(sqlstate || ': ' || sqlerrm, 500), last_error_at = p_now
       where user_id = v_uid;
      raise warning 'inbox_tick: % falló: % %', v_uid, sqlstate, sqlerrm;
    end;
  end loop;

  begin
    perform app_private.push_cleanup(p_now);
  exception when others then
    raise warning 'inbox_tick: push_cleanup falló: % %', sqlstate, sqlerrm;
  end;
  perform app_private.push_flush();
  return v_count;
end;
$$;


ALTER FUNCTION "app_private"."inbox_tick"("p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_unread"("p_uid" "uuid") RETURNS integer
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select (select count(*)::integer from public.inbox_notices n
          where n.owner_user_id = p_uid and n.shown_at is not null and n.dismissed_at is null
            and n.read_at is null and n.resolved_at is null)
       + case when coalesce((app_private.inbox_admin_block(p_uid) ->> 'has_news')::boolean, false)
              then 1 else 0 end;
$$;


ALTER FUNCTION "app_private"."inbox_unread"("p_uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_username_chosen"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if new.username is not null then
    update public.inbox_notices n
       set resolved_at = now()
     where n.owner_user_id = new.user_id and n.kind = 'choose_username' and n.resolved_at is null;
  end if;
  return null;
end;
$$;


ALTER FUNCTION "app_private"."inbox_username_chosen"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inbox_zone"("p_uid" "uuid") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select coalesce(
    (select p.timezone from public.profiles p
     where p.user_id = p_uid
       and exists (select 1 from pg_catalog.pg_timezone_names z where z.name = p.timezone)),
    'America/Mexico_City');
$$;


ALTER FUNCTION "app_private"."inbox_zone"("p_uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."inventory_writer"() RETURNS "uuid"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'not_authenticated' using errcode = 'P1101';
  end if;
  if not app_private.feature_enabled(v_user, 'film_inventory') then
    raise exception 'not_enabled' using errcode = 'P1102';
  end if;
  return v_user;
end;
$$;


ALTER FUNCTION "app_private"."inventory_writer"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."iso_at_thirds"("p_iso" integer, "p_thirds" integer) RETURNS integer
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  with scale as (
    select v, i::integer as i
    from unnest(array[1, 1, 2, 2, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 25, 32,
      40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000,
      1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800,
      16000, 20000, 25600, 32000, 40000, 51200, 64000, 80000, 102400, 128000,
      160000, 204800, 256000, 320000, 409600, 512000, 640000, 819200, 1024000,
      1280000, 1638400, 2048000, 2560000, 3276800, 4096000, 5120000,
      6553600]) with ordinality as t(v, i)
  ), nearest as (
    select i from scale
    order by greatest(v::numeric / p_iso, p_iso::numeric / v), i
    limit 1
  )
  select case when p_thirds = 0 then p_iso
    else (select v from scale
          where i = least(greatest((select i from nearest) + p_thirds, 1),
                          (select max(i) from scale)))
  end
$$;


ALTER FUNCTION "app_private"."iso_at_thirds"("p_iso" integer, "p_thirds" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_adapted_mounts"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."lens_adapted_mounts"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_frames_follow"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.roll_exposures e
     set lens_snapshot = e.lens_snapshot
   where e.lens_id = new.id and e.lens_source in ('roll_default', 'frame_selected');
  return null;
end $$;


ALTER FUNCTION "app_private"."lens_frames_follow"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_model_collisions"("p_from" bigint, "p_into" bigint) RETURNS integer
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."lens_model_collisions"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_model_fields_ok"("p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric, "p_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select app_private.lens_model_key(p_name) <> '' and length(p_name) <= 120
     and exists (select 1 from public.lens_mounts
                  where id = p_mount_id and status = 'approved'
                    and app_private.manufacturer_key(name) <> 'lenteintegrado')
     and app_private.lens_optics_ok(p_focal_min, p_focal_max, p_aperture, p_aperture_tele)
     and (p_year_from is null or p_year_from between 1839 and 2100)
     and (p_year_to is null or p_year_to between 1839 and 2100)
     and (p_year_from is null or p_year_to is null or p_year_to >= p_year_from)
$$;


ALTER FUNCTION "app_private"."lens_model_fields_ok"("p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric, "p_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_model_key"("p_name" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select app_private.camera_model_key(regexp_replace(
    replace(replace(coalesce(p_name, ''), '*', 'star'), '★', 'star'), '(\d)\.0(?!\d)', '\1', 'g'))
$$;


ALTER FUNCTION "app_private"."lens_model_key"("p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_optics_ok"("p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric, "p_aperture_tele" numeric) RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select (p_focal_min is null) = (p_focal_max is null)
     and (p_focal_min is null or (p_focal_min between 1 and 5000 and p_focal_max between p_focal_min and 5000))
     and (p_aperture is null or p_aperture between 0.5 and 64)
     and (p_aperture_tele is null
          or (p_aperture is not null and p_aperture_tele between p_aperture and 64
              and p_focal_min is not null and p_focal_max > p_focal_min))
$$;


ALTER FUNCTION "app_private"."lens_optics_ok"("p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric, "p_aperture_tele" numeric) OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."lens_models" (
    "id" bigint NOT NULL,
    "manufacturer_id" bigint NOT NULL,
    "name" "text" NOT NULL,
    "mount_id" bigint NOT NULL,
    "focal_min" integer,
    "focal_max" integer,
    "max_aperture" numeric,
    "max_aperture_tele" numeric,
    "year_from" integer,
    "year_to" integer,
    "source" "text" DEFAULT 'usuario'::"text" NOT NULL,
    "source_ref" "text",
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "merged_into" bigint,
    "created_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "reviewed_by" "uuid",
    "reviewed_at" timestamp with time zone,
    CONSTRAINT "lens_models_merged_has_target" CHECK ((("status" = 'merged'::"text") = ("merged_into" IS NOT NULL))),
    CONSTRAINT "lens_models_name_check" CHECK ((("btrim"("name") <> ''::"text") AND ("length"("name") <= 120))),
    CONSTRAINT "lens_models_optics" CHECK ("app_private"."lens_optics_ok"("focal_min", "focal_max", "max_aperture", "max_aperture_tele")),
    CONSTRAINT "lens_models_source_check" CHECK (("btrim"("source") <> ''::"text")),
    CONSTRAINT "lens_models_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'merged'::"text"]))),
    CONSTRAINT "lens_models_year_from_check" CHECK ((("year_from" >= 1839) AND ("year_from" <= 2100))),
    CONSTRAINT "lens_models_year_to_check" CHECK ((("year_to" >= 1839) AND ("year_to" <= 2100))),
    CONSTRAINT "lens_models_years" CHECK ((("year_to" IS NULL) OR ("year_from" IS NULL) OR ("year_to" >= "year_from")))
);


ALTER TABLE "public"."lens_models" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_model_snapshot"("m" "public"."lens_models") RETURNS "jsonb"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select jsonb_build_object('manufacturer_id', m.manufacturer_id, 'name', m.name,
    'mount_id', m.mount_id, 'focal_min', m.focal_min, 'focal_max', m.focal_max,
    'max_aperture', m.max_aperture, 'max_aperture_tele', m.max_aperture_tele,
    'year_from', m.year_from, 'year_to', m.year_to, 'status', m.status,
    'merged_into', m.merged_into, 'reviewed_by', m.reviewed_by, 'reviewed_at', m.reviewed_at)
$$;


ALTER FUNCTION "app_private"."lens_model_snapshot"("m" "public"."lens_models") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_models_follow"("p_models" bigint[]) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.lenses set lens_model_id = lens_model_id
   where lens_model_id = any (p_models);
exception when unique_violation then
  raise exception 'gear_collision' using errcode = 'P1115';
end;
$$;


ALTER FUNCTION "app_private"."lens_models_follow"("p_models" bigint[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_mount_live"("p_id" bigint) RETURNS bigint
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_id bigint := p_id;
  v_next bigint;
begin
  for i in 1..5 loop
    select merged_into into v_next from public.lens_mounts where id = v_id and status = 'merged';
    exit when v_next is null;
    v_id := v_next;
  end loop;
  return v_id;
end;
$$;


ALTER FUNCTION "app_private"."lens_mount_live"("p_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_mount_named"("p_name" "text") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select live.name
    from public.lens_mounts m
    join public.lens_mounts live on live.id = app_private.lens_mount_live(m.id)
   where app_private.manufacturer_key(p_name) <> ''
     and app_private.manufacturer_key(m.name) = app_private.manufacturer_key(p_name)
   order by (m.status = 'approved') desc, m.id
   limit 1
$$;


ALTER FUNCTION "app_private"."lens_mount_named"("p_name" "text") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."lens_mounts" (
    "id" bigint NOT NULL,
    "name" "text" NOT NULL,
    "status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "merged_into" bigint,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "lens_mounts_merged_has_target" CHECK ((("status" = 'merged'::"text") = ("merged_into" IS NOT NULL))),
    CONSTRAINT "lens_mounts_name_check" CHECK ((("btrim"("name") <> ''::"text") AND ("length"("name") <= 60))),
    CONSTRAINT "lens_mounts_status_check" CHECK (("status" = ANY (ARRAY['approved'::"text", 'merged'::"text"])))
);


ALTER TABLE "public"."lens_mounts" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_mount_snapshot"("m" "public"."lens_mounts") RETURNS "jsonb"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select jsonb_build_object('name', m.name, 'status', m.status, 'merged_into', m.merged_into)
$$;


ALTER FUNCTION "app_private"."lens_mount_snapshot"("m" "public"."lens_mounts") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_text_key"("p_maker" "text", "p_model" "text", "p_mount" "text") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select app_private.manufacturer_key(p_maker) || '|' || app_private.lens_typed_key(p_maker, p_model)
      || '|' || app_private.manufacturer_key(coalesce(app_private.lens_mount_named(p_mount), p_mount))
$$;


ALTER FUNCTION "app_private"."lens_text_key"("p_maker" "text", "p_model" "text", "p_mount" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_text_model"("p_maker" "text", "p_model" "text", "p_mount" "text") RETURNS bigint
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select m.id
    from public.lens_models m
    join public.manufacturers mf on mf.id = m.manufacturer_id
    join public.lens_mounts mt on mt.id = m.mount_id
   where m.status = 'approved'
     and app_private.manufacturer_key(mf.name) = app_private.manufacturer_key(p_maker)
     and mt.name = app_private.lens_mount_named(p_mount)
     and app_private.lens_model_key(m.name) in (
           app_private.lens_model_key(p_model), app_private.lens_typed_key(p_maker, p_model))
   order by m.id
   limit 1
$$;


ALTER FUNCTION "app_private"."lens_text_model"("p_maker" "text", "p_model" "text", "p_mount" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_text_suggestion"("p_maker" "text", "p_model" "text", "p_mount" "text", "p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric) RETURNS bigint
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  with typed as (select app_private.lens_typed_key(p_maker, p_model) k),
  c as (
    select m.id, app_private.lens_model_key(m.name) mk, t.k,
           mt.name is not distinct from app_private.lens_mount_named(p_mount) as same_mount,
           coalesce(m.focal_min = p_focal_min and m.focal_max = coalesce(p_focal_max, p_focal_min)
             and m.max_aperture = p_aperture, false) as same_optics
      from public.lens_models m
      join public.manufacturers mf on mf.id = m.manufacturer_id
      join public.lens_mounts mt on mt.id = m.mount_id
      cross join typed t
     where m.status = 'approved'
       and app_private.manufacturer_key(mf.name) = app_private.manufacturer_key(p_maker)
  ), l as (
    select c.*, regexp_replace(replace(mk, 'mm', ''), 'f(\d)', '\1', 'g') lm,
           regexp_replace(replace(k, 'mm', ''), 'f(\d)', '\1', 'g') lk
      from c
  ), n as (
    select l.*, least(length(lm), length(lk)) >= 3
                and (strpos(lk, lm) > 0 or strpos(lm, lk) > 0) as inside
      from l
  )
  select id from n
   where mk = k or inside or same_optics
   order by (mk = k) desc, inside desc, same_optics desc, same_mount desc,
            abs(length(mk) - length(k)), id
   limit 1
$$;


ALTER FUNCTION "app_private"."lens_text_suggestion"("p_maker" "text", "p_model" "text", "p_mount" "text", "p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lens_typed_key"("p_maker" "text", "p_model" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select app_private.lens_model_key(
    case when lower(left(btrim(p_model), length(btrim(p_maker)) + 1)) = lower(btrim(p_maker)) || ' '
         then substr(btrim(p_model), length(btrim(p_maker)) + 2)
         else p_model end)
$$;


ALTER FUNCTION "app_private"."lens_typed_key"("p_maker" "text", "p_model" "text") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."lenses" (
    "id" bigint NOT NULL,
    "maker" "text" NOT NULL,
    "model" "text" NOT NULL,
    "mount" "text",
    "show_in_quick_mode" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "owner_user_id" "uuid" NOT NULL,
    "is_zoom" boolean,
    "focal_min" integer,
    "focal_max" integer,
    "max_aperture" numeric,
    "max_aperture_tele" numeric,
    "match_key" "text" NOT NULL,
    "serial_number" "text",
    "adapted_mounts" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "lens_model_id" bigint,
    "nickname" "text",
    CONSTRAINT "lenses_nickname_check" CHECK ((("nickname" IS NULL) OR (("nickname" = "btrim"("nickname")) AND (("char_length"("nickname") >= 1) AND ("char_length"("nickname") <= 40))))),
    CONSTRAINT "lenses_serial_number_check" CHECK ((("serial_number" IS NULL) OR (("char_length"("btrim"("serial_number")) >= 1) AND ("char_length"("btrim"("serial_number")) <= 64))))
);


ALTER TABLE "public"."lenses" OWNER TO "postgres";


COMMENT ON COLUMN "public"."lenses"."show_in_quick_mode" IS 'ACTIVO/INACTIVO (no solo "modo rapido"). Ver cameras.show_in_quick_mode.';



COMMENT ON COLUMN "public"."lenses"."match_key" IS 'Calculada por trigger (incluye la montura). No escribir desde el cliente.';



COMMENT ON COLUMN "public"."lenses"."serial_number" IS 'Optional serial number the owner types; only the owner sees it (RLS). From 2026-11-25.';



COMMENT ON COLUMN "public"."lenses"."adapted_mounts" IS 'Other mounts the owner uses this lens on with an adapter, by catalogue name. Only the owner sees it (RLS).';



CREATE OR REPLACE FUNCTION "app_private"."lens_written"("l" "public"."lenses") RETURNS "jsonb"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select jsonb_build_object('maker', l.maker, 'model', l.model, 'mount', l.mount,
    'is_zoom', l.is_zoom, 'focal_min', l.focal_min, 'focal_max', l.focal_max,
    'max_aperture', l.max_aperture, 'max_aperture_tele', l.max_aperture_tele,
    'adapted_mounts', to_jsonb(l.adapted_mounts))
$$;


ALTER FUNCTION "app_private"."lens_written"("l" "public"."lenses") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lenses_follow_model"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_model public.lens_models;
  v_maker text;
begin
  if new.lens_model_id is null then
    return new;
  end if;
  -- An id kept from before a merge (an app's cache) means its target.
  select m.* into v_model from public.lens_models m where m.id = new.lens_model_id;
  for i in 1..10 loop
    exit when v_model.id is null or v_model.status <> 'merged';
    select m.* into v_model from public.lens_models m where m.id = v_model.merged_into;
  end loop;
  if v_model.id is null
     or not (v_model.status = 'approved'
             or (v_model.created_by = new.owner_user_id
                 and v_model.status in ('pending', 'rejected'))) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  -- Nor a maker that is someone else's proposal.
  select m.name into v_maker from public.manufacturers m
   where m.id = v_model.manufacturer_id
     and (m.status = 'approved'
          or (m.created_by = new.owner_user_id and m.status in ('pending', 'rejected')));
  if v_maker is null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  new.lens_model_id := v_model.id;
  new.maker := v_maker;
  new.model := v_model.name;
  select name into new.mount from public.lens_mounts where id = v_model.mount_id;
  -- What the catalogue does not know stays as the owner wrote it.
  if v_model.focal_min is not null then
    new.focal_min := v_model.focal_min;
    new.focal_max := v_model.focal_max;
    new.is_zoom := v_model.focal_max > v_model.focal_min;
  end if;
  if v_model.max_aperture is not null then
    new.max_aperture := v_model.max_aperture;
    new.max_aperture_tele := v_model.max_aperture_tele;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."lenses_follow_model"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lenses_link_by_key"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."lenses_link_by_key"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."lenses_to_model"("p_ids" bigint[], "p_model" bigint, "p_keep" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_out jsonb;
begin
  with held as materialized (
    select id, adapted_mounts as before from public.lenses where id = any (p_ids) for update
  ), moved as (
    update public.lenses l
       set lens_model_id = p_model,
           adapted_mounts = l.adapted_mounts || case
             when coalesce(p_keep, exists (
               select 1 from public.cameras c
                where c.owner_user_id = l.owner_user_id
                  and app_private.manufacturer_key(c.mount) = app_private.manufacturer_key(l.mount)))
             then array_remove(array[app_private.lens_mount_named(l.mount)], null)
             else '{}'::text[] end
      from held where l.id = held.id
    returning l.id, held.before, l.adapted_mounts as after
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', id, 'before', to_jsonb(before), 'after', to_jsonb(after)) order by id), '[]')
    into v_out from moved;
  return v_out;
exception when unique_violation then
  raise exception 'gear_collision' using errcode = 'P1115';
end;
$$;


ALTER FUNCTION "app_private"."lenses_to_model"("p_ids" bigint[], "p_model" bigint, "p_keep" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."line_flags_request"("p_refrigerated" boolean, "p_respooled" boolean) RETURNS "jsonb"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case when coalesce(p_refrigerated, false) or coalesce(p_respooled, false)
              then jsonb_build_object('refrigerated', coalesce(p_refrigerated, false),
                                      'respooled', coalesce(p_respooled, false))
              else '{}'::jsonb end
$$;


ALTER FUNCTION "app_private"."line_flags_request"("p_refrigerated" boolean, "p_respooled" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."manufacturer_cameras_follow"("p_maker" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.camera_models_follow(
    array(select id from public.camera_models where manufacturer_id = p_maker));
end;
$$;


ALTER FUNCTION "app_private"."manufacturer_cameras_follow"("p_maker" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."manufacturer_films_follow"("p_maker" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.film_stocks f
     set manufacturer = m.name
    from public.manufacturers m
   where m.id = p_maker and f.manufacturer_id = p_maker
     and f.manufacturer is distinct from m.name;
exception when unique_violation then
  raise exception 'name_taken' using errcode = 'P1113';
end;
$$;


ALTER FUNCTION "app_private"."manufacturer_films_follow"("p_maker" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."manufacturer_for"("p_name" "text", "p_owner" "uuid", "p_approved" boolean) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_key text := app_private.manufacturer_key(p_name);
  v_id bigint;
begin
  if v_key = '' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('manufacturer:' || v_key, 0));
  select id into v_id from public.manufacturers
   where status = 'approved' and app_private.manufacturer_key(name) = v_key;
  if found then return v_id; end if;
  if p_owner is not null then
    select id into v_id from public.manufacturers
     where created_by = p_owner and status in ('pending', 'rejected')
       and app_private.manufacturer_key(name) = v_key;
    if found then return v_id; end if;
  end if;
  insert into public.manufacturers (name, status, created_by, reviewed_at)
  values (regexp_replace(btrim(p_name), '\s+', ' ', 'g'),
          case when p_approved and p_owner is null then 'approved' else 'pending' end,
          p_owner,
          case when p_approved and p_owner is null then now() end)
  returning id into v_id;
  return v_id;
end;
$$;


ALTER FUNCTION "app_private"."manufacturer_for"("p_name" "text", "p_owner" "uuid", "p_approved" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."manufacturer_key"("p_name" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select regexp_replace(
    translate(lower(coalesce(p_name, '')),
              'áàäâãéèëêíìïîóòöôõúùüûñç',
              'aaaaaeeeeiiiiooooouuuunc'),
    '[^a-z0-9]', '', 'g')
$$;


ALTER FUNCTION "app_private"."manufacturer_key"("p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."manufacturer_lenses_follow"("p_maker" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.lens_models_follow(
    array(select id from public.lens_models where manufacturer_id = p_maker));
end;
$$;


ALTER FUNCTION "app_private"."manufacturer_lenses_follow"("p_maker" bigint) OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."manufacturers" (
    "id" bigint NOT NULL,
    "name" "text" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "reviewed_by" "uuid",
    "reviewed_at" timestamp with time zone,
    "merged_into" bigint,
    CONSTRAINT "manufacturers_merged_has_target" CHECK ((("status" = 'merged'::"text") = ("merged_into" IS NOT NULL))),
    CONSTRAINT "manufacturers_name_check" CHECK ((("btrim"("name") <> ''::"text") AND ("length"("name") <= 80))),
    CONSTRAINT "manufacturers_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'merged'::"text"])))
);


ALTER TABLE "public"."manufacturers" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."manufacturer_snapshot"("m" "public"."manufacturers") RETURNS "jsonb"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select jsonb_build_object('name', m.name, 'status', m.status, 'merged_into', m.merged_into,
    'reviewed_by', m.reviewed_by, 'reviewed_at', m.reviewed_at)
$$;


ALTER FUNCTION "app_private"."manufacturer_snapshot"("m" "public"."manufacturers") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."match_cameras"("p_ids" bigint[], "p_model" bigint, "p_batch" "uuid", "p_by" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."match_cameras"("p_ids" bigint[], "p_model" bigint, "p_batch" "uuid", "p_by" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."match_cameras_by_key"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_batch uuid := gen_random_uuid();
  v_n integer := 0;
  r record;
begin
  for r in
    select s.mid, array_agg(s.id order by s.id) ids
      from (select c.id, app_private.camera_text_model(c.maker, c.model) mid
              from public.cameras c where c.camera_model_id is null) s
     where s.mid is not null
     group by s.mid
  loop
    v_n := v_n + app_private.match_cameras(r.ids, r.mid, v_batch, null);
  end loop;
  return v_n;
end;
$$;


ALTER FUNCTION "app_private"."match_cameras_by_key"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."match_lenses"("p_ids" bigint[], "p_model" bigint, "p_keep" boolean, "p_batch" "uuid", "p_by" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."match_lenses"("p_ids" bigint[], "p_model" bigint, "p_keep" boolean, "p_batch" "uuid", "p_by" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."match_lenses_by_key"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_batch uuid := gen_random_uuid();
  v_n integer := 0;
  r record;
begin
  for r in
    select s.mid, array_agg(s.id order by s.id) ids
      from (select l.id, app_private.lens_text_model(l.maker, l.model, l.mount) mid
              from public.lenses l where l.lens_model_id is null) s
     where s.mid is not null
     group by s.mid
  loop
    v_n := v_n + app_private.match_lenses(r.ids, r.mid, false, v_batch, null);
  end loop;
  return v_n;
end;
$$;


ALTER FUNCTION "app_private"."match_lenses_by_key"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."merge_film_stock"("p_from" bigint, "p_into" bigint) RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  update public.rolls set film_stock_id = p_into where film_stock_id = p_from;
  update public.film_units
     set film_stock_id = p_into, version = version + 1
   where film_stock_id = p_from;
  update public.film_purchases set film_stock_id = p_into where film_stock_id = p_from;
  update public.profile_preferences
     set favorite_film_stock_id = p_into
   where favorite_film_stock_id = p_from;
  update public.film_stocks
     set status = 'merged', merged_into = p_into,
         reviewed_by = auth.uid(), reviewed_at = now()
   where id = p_from;
end;
$$;


ALTER FUNCTION "app_private"."merge_film_stock"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."normalize_expiration"("p" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare
  v_year numeric;
  v_month numeric;
begin
  if p is null or p = 'null'::jsonb then
    return null;
  end if;
  if jsonb_typeof(p) <> 'object' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  if exists (select 1 from jsonb_object_keys(p) k where k not in ('year', 'month'))
     or jsonb_typeof(p -> 'year') is distinct from 'number'
     or coalesce(jsonb_typeof(p -> 'month'), 'null') not in ('number', 'null') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  v_year := (p ->> 'year')::numeric;
  if jsonb_typeof(p -> 'month') = 'number' then
    v_month := (p ->> 'month')::numeric;
  end if;
  if v_year <> trunc(v_year) or v_year not between 1000 and 9999
     or (v_month is not null and (v_month <> trunc(v_month) or v_month not between 1 and 12)) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  if v_month is null then
    return jsonb_build_object('year', v_year::integer);
  end if;
  return jsonb_build_object('year', v_year::integer, 'month', v_month::integer);
end;
$$;


ALTER FUNCTION "app_private"."normalize_expiration"("p" "jsonb") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."film_units" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "purchase_id" "uuid",
    "film_stock_id" bigint NOT NULL,
    "format" integer NOT NULL,
    "expiration_date" "jsonb",
    "declared_fresh" boolean DEFAULT true NOT NULL,
    "status" "text" DEFAULT 'available'::"text" NOT NULL,
    "roll_id" bigint,
    "loaded_on" "date",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "version" integer DEFAULT 1 NOT NULL,
    "refrigerated" boolean DEFAULT false NOT NULL,
    "respooled" boolean DEFAULT false NOT NULL,
    CONSTRAINT "film_units_expiration_shape" CHECK ((("expiration_date" IS NULL) OR ("app_private"."normalize_expiration"("expiration_date") = "expiration_date"))),
    CONSTRAINT "film_units_format_check" CHECK (("format" = ANY (ARRAY[35, 120, 110, 8, 16, 45]))),
    CONSTRAINT "film_units_load_state" CHECK (((("status" = 'loaded'::"text") AND ("loaded_on" IS NOT NULL)) OR (("status" <> 'loaded'::"text") AND ("roll_id" IS NULL) AND ("loaded_on" IS NULL)))),
    CONSTRAINT "film_units_status_check" CHECK (("status" = ANY (ARRAY['available'::"text", 'loaded'::"text", 'removed'::"text"])))
);


ALTER TABLE "public"."film_units" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."next_available_unit"("p_owner" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean DEFAULT false, "p_respooled" boolean DEFAULT false) RETURNS "public"."film_units"
    LANGUAGE "sql"
    SET "search_path" TO ''
    AS $$
  select u.*
  from public.film_units u
  left join public.film_purchases p on p.id = u.purchase_id
  where u.owner_user_id = p_owner
    and u.status = 'available'
    and app_private.unit_in_line(u, p_film_stock_id, p_format, p_expiration_date,
                                 p_declared_fresh, p_refrigerated, p_respooled)
  order by (u.purchase_id is null),
           coalesce(p.purchased_on, (p.created_at at time zone 'UTC')::date),
           p.created_at, u.created_at, u.id
  limit 1
  for update of u skip locked
$$;


ALTER FUNCTION "app_private"."next_available_unit"("p_owner" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."next_equipment_version"("p_kind" "text", "p_item_id" bigint) RETURNS integer
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select coalesce(max(version), 0) + 1 from public.equipment_purchases
  where kind = p_kind and source_item_id = p_item_id
$$;


ALTER FUNCTION "app_private"."next_equipment_version"("p_kind" "text", "p_item_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."next_roll_code"("p_owner" "uuid") RETURNS "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $_$
  select 'R' || lpad(s.n::text, greatest(3, length(s.n::text)), '0')
  from (
    select coalesce(max((m[1])::numeric), 0) + 1 as n
    from public.rolls r
    cross join lateral regexp_match(btrim(r.code), '^R-?(\d+)$', 'i') as m
    where r.owner_user_id = p_owner
  ) s
$_$;


ALTER FUNCTION "app_private"."next_roll_code"("p_owner" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."next_roll_purchase_version"("p_roll_id" bigint) RETURNS integer
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select coalesce(max(version), 0) + 1 from public.film_purchases
  where origin = 'roll' and source_roll_id = p_roll_id
$$;


ALTER FUNCTION "app_private"."next_roll_purchase_version"("p_roll_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."normalize_username"("candidate" "text") RETURNS "text"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare v text;
begin
  -- Unicode White_Space plus BOM matches client trim, but only ASCII folds.
  v := btrim(candidate, E' \t\n\r\v\f' || U&'\0085\00a0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200a\2028\2029\202f\205f\3000\feff');
  if left(v,1) = '@' then v := substr(v,2); end if;
  return translate(v,'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz');
end $$;


ALTER FUNCTION "app_private"."normalize_username"("candidate" "text") OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."places_label_sync"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.rolls r
     set locations = app_private.places_labels(r.owner_user_id, r.place_ids)
   where r.owner_user_id = new.owner_user_id
     and r.place_ids @> array[new.id];
  return null;
end
$$;


ALTER FUNCTION "app_private"."places_label_sync"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."places_labels"("p_owner" "uuid", "p_ids" bigint[]) RETURNS "text"[]
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_out text[];
begin
  if (select count(distinct x) from unnest(p_ids) x) <> cardinality(p_ids)
     or exists (select 1 from unnest(p_ids) x
                 where x is null
                    or not exists (select 1 from public.places p
                                    where p.id = x and p.owner_user_id = p_owner)) then
    raise exception 'place not yours' using errcode = 'P0001';
  end if;
  select coalesce(array_agg(p.label order by u.ord), '{}') into v_out
    from unnest(p_ids) with ordinality as u(id, ord)
    join public.places p on p.id = u.id;
  return v_out;
end
$$;


ALTER FUNCTION "app_private"."places_labels"("p_owner" "uuid", "p_ids" bigint[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."places_resolve"("p_owner" "uuid", "p_names" "text"[]) RETURNS bigint[]
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_name text;
  v_id bigint;
  v_out bigint[] := '{}';
begin
  foreach v_name in array coalesce(p_names, '{}') loop
    v_name := btrim(v_name);
    continue when v_name is null or v_name = '';
    v_id := null;
    select p.id into v_id from public.places p
     where p.owner_user_id = p_owner and lower(p.label) = lower(v_name)
     order by p.id limit 1;
    if v_id is null then
      select p.id into v_id from public.places p
       where p.owner_user_id = p_owner
         and exists (select 1 from jsonb_each(p.names) n
                      where jsonb_typeof(n.value) = 'object'
                        and lower(n.value ->> 'name') = lower(v_name))
       order by p.id limit 1;
    end if;
    if v_id is null then
      insert into public.places (owner_user_id, kind, label)
      values (p_owner, 'own', v_name) returning id into v_id;
    end if;
    if not v_id = any (v_out) then
      v_out := v_out || v_id;
    end if;
  end loop;
  return v_out;
end
$$;


ALTER FUNCTION "app_private"."places_resolve"("p_owner" "uuid", "p_names" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."policy_notice_min_days"() RETURNS integer
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select 0
$$;


ALTER FUNCTION "app_private"."policy_notice_min_days"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."purge_account_trash"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  delete from public.deleted_rows where dueno = old.id;
  return old;
end;
$$;


ALTER FUNCTION "app_private"."purge_account_trash"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."purge_old_trash"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_n integer;
begin
  delete from public.deleted_rows where borrado_en < now() - interval '30 days';
  get diagnostics v_n = row_count;
  delete from public.gear_merges where merged_at < now() - interval '30 days';
  return v_n;
end;
$$;


ALTER FUNCTION "app_private"."purge_old_trash"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."push_cleanup"("p_now" timestamp with time zone) RETURNS "void"
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  delete from app_private.push_outbox o
   where o.status <> 'pending' and o.created_at <= p_now - interval '90 days';
  delete from public.push_log l
   where l.created_at <= p_now - interval '90 days';
$$;


ALTER FUNCTION "app_private"."push_cleanup"("p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."push_enqueue"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if new.kind in ('develop_reminder', 'policy_change')
     and new.rang_at is not null
     and (tg_op = 'INSERT' or old.rang_at is distinct from new.rang_at) then
    insert into app_private.push_outbox (user_id, notice_id, kind, rang_at)
    values (new.owner_user_id, new.id, new.kind, new.rang_at)
    on conflict (notice_id, rang_at) do nothing;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."push_enqueue"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."push_flush"() RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_url text := (select c.config_value from public.private_app_config c where c.config_key = 'push_flush_url');
  v_secret text := (select c.config_value from public.private_app_config c where c.config_key = 'push_flush_secret');
begin
  if nullif(v_url, '') is null or nullif(v_secret, '') is null then
    return;
  end if;
  begin
    perform net.http_post(
      url := v_url,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret),
      body := '{}'::jsonb
    );
  exception when others then
    raise warning 'push_flush: % %', sqlstate, sqlerrm;
  end;
end;
$$;


ALTER FUNCTION "app_private"."push_flush"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."push_pull_thirds"("p" "text") RETURNS integer
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
  select case when m is null or (m[2] = '' and m[3] = '') then null
    else (case when m[1] in ('-', '−') then -1 else 1 end)
         * (coalesce(nullif(m[2], '')::integer, 0) * 3
            + case m[3] when '⅓' then 1 when '⅔' then 2 else 0 end)
  end
  from (select regexp_match(btrim(p), '^([+\-−]?)([0-9]*)([⅓⅔]?)$') as m) s
$_$;


ALTER FUNCTION "app_private"."push_pull_thirds"("p" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."read_profile_edit"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare uid uuid; result jsonb;
begin
  uid := app_private.require_identity_session(false);
  -- ONE SELECT: two separately valid snapshots cannot become a mixed baseline.
  select jsonb_build_object('user_id',p.user_id,'display_name',p.display_name,
    'identity',jsonb_build_object('username',i.username,'revision',coalesce(i.revision::text,'0'),
      'username_changed_at',i.username_changed_at,
      'username_change_available_at',case when i.username_changed_at + interval '720 hours' > clock_timestamp()
        then i.username_changed_at + interval '720 hours' else null end),
    'preferences',case when f.user_id is null then null else jsonb_build_object(
      'user_id',f.user_id,'alias',f.alias,'bio',f.bio,
      'favorite_film_stock_id',f.favorite_film_stock_id,'favorite_camera_id',f.favorite_camera_id,
      'favorite_lens_id',f.favorite_lens_id,'updated_at',f.updated_at) end)
  into result from public.profiles p
    left join app_private.profile_identities i on i.user_id=p.user_id
    left join public.profile_preferences f on f.user_id=p.user_id where p.user_id=uid;
  if result is null then raise exception 'Profile session invalid' using errcode='P1006'; end if;
  return result;
end $$;


ALTER FUNCTION "app_private"."read_profile_edit"() OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."release_deleted_identity"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare old_name text;
begin
  select username into old_name from app_private.profile_identities where user_id=old.id for update;
  if old_name is not null then
    perform pg_advisory_xact_lock(hashtextextended('analog.username:'||old_name,0));
    update app_private.username_claims set
      state=case when reserved_for_user_id is not null then 'reserved' else 'held' end,
      owner_user_id=null,
      held_until=case when reserved_for_user_id is not null then null else clock_timestamp()+interval '720 hours' end
      where username=old_name and owner_user_id=old.id and state='active';
  end if;
  return old;
end $$;


ALTER FUNCTION "app_private"."release_deleted_identity"() OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."require_admin"() RETURNS "uuid"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = 'P1201';
  end if;
  if not public.app_is_admin(auth.uid()) then
    raise exception 'not_admin' using errcode = 'P1205';
  end if;
  return auth.uid();
end;
$$;


ALTER FUNCTION "app_private"."require_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."require_approved"() RETURNS "uuid"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = 'P1201';
  end if;
  if not exists (select 1 from public.profiles p
                 where p.user_id = auth.uid() and p.status = 'approved') then
    raise exception 'profile_not_approved' using errcode = 'P1202';
  end if;
  return auth.uid();
end;
$$;


ALTER FUNCTION "app_private"."require_approved"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."require_identity_session"("lock_rows" boolean) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare uid uuid := auth.uid(); sid uuid;
begin
  begin sid := (auth.jwt()->>'session_id')::uuid;
  exception when invalid_text_representation then sid := null; end;
  if uid is null or sid is null then
    raise exception 'Profile session invalid' using errcode='P1006';
  end if;
  if lock_rows then
    perform id from auth.users where id=uid for key share;
    if not found then raise exception 'Profile session invalid' using errcode='P1006'; end if;
    perform id from auth.sessions where id=sid and user_id=uid
      and (not_after is null or not_after > clock_timestamp()) for share;
  else
    perform s.id from auth.sessions s join auth.users u on u.id=s.user_id
      where s.id=sid and s.user_id=uid and (s.not_after is null or s.not_after > clock_timestamp());
  end if;
  if not found then raise exception 'Profile session invalid' using errcode='P1006'; end if;
  return uid;
end $$;


ALTER FUNCTION "app_private"."require_identity_session"("lock_rows" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."resolve_film_line"("p_film_stock_id" bigint, "p_format" integer) RETURNS bigint
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  v_id bigint;
begin
  if p_format is null or p_format not in (35, 120, 110, 8, 16, 45) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  v_id := app_private.resolve_film_stock(p_film_stock_id, auth.uid());
  if v_id is null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  return v_id;
end;
$$;


ALTER FUNCTION "app_private"."resolve_film_line"("p_film_stock_id" bigint, "p_format" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."resolve_film_stock"("p_id" bigint, "p_owner" "uuid") RETURNS bigint
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  v public.film_stocks;
  v_id bigint := p_id;
begin
  for i in 1..5 loop
    select * into v from public.film_stocks where id = v_id for key share;
    if not found then
      return null;
    end if;
    if v.status = 'approved'
       or (v.created_by = p_owner and v.status in ('pending', 'rejected')) then
      return v_id;
    end if;
    if v.status = 'merged' and (v.created_by = p_owner or v.created_by is null) then
      v_id := v.merged_into;
    else
      return null;
    end if;
  end loop;
  return null;
end;
$$;


ALTER FUNCTION "app_private"."resolve_film_stock"("p_id" bigint, "p_owner" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."roll_frames_follow_lens"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.roll_exposures e
     set lens_id = new.lens_id
   where e.roll_id = new.id and e.lens_source = 'roll_default';
  return null;
end $$;


ALTER FUNCTION "app_private"."roll_frames_follow_lens"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."rolls_film_visible"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_id bigint;
  v_as uuid := auth.uid();
begin
  if new.film_stock_id is not null then
    if v_as is null or public.app_is_admin(v_as) then
      v_as := new.owner_user_id;
    end if;
    v_id := app_private.resolve_film_stock(new.film_stock_id, v_as);
    if v_id is null then
      raise exception 'Film stock not available' using errcode = '23514';
    end if;
    new.film_stock_id := v_id;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."rolls_film_visible"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."rolls_freeze_gear"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."rolls_freeze_gear"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."rolls_gear_same_owner"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "app_private"."rolls_gear_same_owner"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."rolls_guard_gear_snapshot"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  -- Un cliente no inventa ni borra un snapshot. El congelado y la llave corren
  -- como el dueño de las tablas, no como authenticated.
  if current_user in ('authenticated', 'anon') then
    if tg_op = 'INSERT' then
      new.camera_snapshot := null;
      new.lens_snapshot := null;
    else
      new.camera_snapshot := old.camera_snapshot;
      new.lens_snapshot := old.lens_snapshot;
    end if;
  end if;

  if tg_op = 'UPDATE' then
    -- Elegir otra pieza deja atrás la borrada. Guardar el rollo con la llave
    -- vacía (lo que manda la app para un rollo así) no cambia nada.
    if new.camera_id is not null and new.camera_id is distinct from old.camera_id then
      new.camera_snapshot := null;
    end if;
    if new.lens_id is not null and new.lens_id is distinct from old.lens_id then
      new.lens_snapshot := null;
    end if;
    -- La web escribe el lente como texto. Si el usuario escribió otro, el
    -- snapshot no debe taparlo en rolls_flat.
    if new.lens is distinct from old.lens then
      new.lens_snapshot := null;
    end if;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."rolls_guard_gear_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."rolls_iso_from_push"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_thirds integer := app_private.push_pull_thirds(new.push_pull);
  v_iso integer;
begin
  if tg_op = 'UPDATE'
     and new.push_pull is not distinct from old.push_pull
     and new.film_stock_id is not distinct from old.film_stock_id then
    return new;
  end if;
  if v_thirds is null then
    return new;
  end if;
  if v_thirds = 0 then
    if tg_op = 'UPDATE' then new.iso_pushed := null; end if;
    return new;
  end if;
  if tg_op = 'INSERT' and new.iso_pushed is not null then
    return new;
  end if;
  select fs.iso into v_iso from public.film_stocks fs where fs.id = new.film_stock_id;
  if v_iso is not null and v_iso > 0 then
    new.iso_pushed := app_private.iso_at_thirds(v_iso, v_thirds);
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."rolls_iso_from_push"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."rolls_mark_to_develop"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if new.status = 'To Develop' and (tg_op = 'INSERT' or old.status is distinct from 'To Develop') then
    new.marked_to_develop_at := now();
  elsif tg_op = 'UPDATE' and new.status = 'To Develop' and current_user in ('authenticated', 'anon') then
    new.marked_to_develop_at := old.marked_to_develop_at;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."rolls_mark_to_develop"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."rolls_places_sync"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  new.place_ids := coalesce(new.place_ids, '{}');
  new.locations := coalesce(new.locations, '{}');
  if tg_op = 'INSERT' then
    if cardinality(new.place_ids) > 0 then
      new.locations := app_private.places_labels(new.owner_user_id, new.place_ids);
    else
      new.place_ids := app_private.places_resolve(new.owner_user_id, new.locations);
    end if;
  elsif new.place_ids is distinct from old.place_ids
     or new.owner_user_id is distinct from old.owner_user_id then
    new.locations := app_private.places_labels(new.owner_user_id, new.place_ids);
  elsif new.locations is distinct from old.locations
     -- A rename rewrites locations from the same ids: nothing to resolve.
     and new.locations is distinct from
         app_private.places_labels(new.owner_user_id, new.place_ids) then
    new.place_ids := app_private.places_resolve(new.owner_user_id, new.locations);
  end if;
  return new;
end
$$;


ALTER FUNCTION "app_private"."rolls_places_sync"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."rolls_status_dates"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_rank int := case new.status
    when 'In Camera' then 1
    when 'To Develop' then 2
    when 'In Development' then 3
    when 'Developed' then 4
    when 'Archived' then 5
  end;
  v_today date;
begin
  if new.status is not distinct from old.status or v_rank is null then
    return new;
  end if;

  select (now() at time zone coalesce(p.timezone, 'UTC'))::date
    into v_today
    from public.profiles p
   where p.user_id = new.owner_user_id;
  v_today := coalesce(v_today, (now() at time zone 'UTC')::date);

  -- The stage it enters keeps a day it already has (going back after a
  -- mis-tap) or the client's day; only an empty one takes today.
  if v_rank = 3 and new.in_lab_on is null then
    new.in_lab_on := v_today;
  elsif v_rank = 4 and new.developed_on is null then
    new.developed_on := v_today;
  elsif v_rank = 5 and new.archived_on is null then
    new.archived_on := v_today;
  end if;

  -- The stages after it have not happened (again) yet.
  if v_rank < 3 then new.in_lab_on := null; end if;
  if v_rank < 4 then new.developed_on := null; end if;
  if v_rank < 5 then new.archived_on := null; end if;
  return new;
end;
$$;


ALTER FUNCTION "app_private"."rolls_status_dates"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."save_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text" DEFAULT NULL::"text", "p_expected_display_name" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare uid uuid; old_identity app_private.profile_identities%rowtype;
  old_prefs public.profile_preferences%rowtype; candidate text; normalized_bio text;
  changed boolean; at_time timestamptz; old_name text; new_name text;
begin
  uid := app_private.require_identity_session(true);
  select display_name into old_name from public.profiles where user_id=uid for update;
  if not found then raise exception 'Profile session invalid' using errcode='P1006'; end if;
  select * into old_identity from app_private.profile_identities where user_id=uid for update;
  if p_expected_identity_revision is distinct from coalesce(old_identity.revision::text,'0') then
    raise exception 'Identity changed' using errcode='P1004';
  end if;
  if p_expected_display_name is not null and p_expected_display_name is distinct from old_name then
    raise exception 'Name changed' using errcode='P1004';
  end if;
  if p_display_name is not null then
    new_name := btrim(p_display_name);
    if char_length(new_name) < 3 or char_length(new_name) > 20 or new_name ~ '[[:cntrl:]]' then
      raise exception 'Name invalid' using errcode='P1007';
    end if;
  end if;
  if p_change_username is null then raise exception 'Username invalid' using errcode='P1001'; end if;
  candidate := case when p_change_username then app_private.normalize_username(p_username_candidate)
    else old_identity.username end;
  if p_change_username and not app_private.valid_username(candidate) then
    raise exception 'Username invalid' using errcode='P1001';
  end if;
  changed := p_change_username and candidate is distinct from old_identity.username;
  at_time := clock_timestamp();
  if changed and old_identity.username_changed_at + interval '720 hours' > at_time then
    raise exception 'Username change not yet available' using errcode='P1003';
  end if;
  -- Name changes are transactional: any invalid favorite/version below also
  -- reverts the name claim. Key-share before prefs avoids gear-delete inversion.
  if changed then
    perform app_private.claim_username(uid,candidate,old_identity.username,at_time);
  end if;
  if p_favorite_film_stock_id is not null then
    perform id from public.film_stocks where id=p_favorite_film_stock_id and (status='approved' or (created_by=uid and status in ('pending','rejected'))) for key share;
    if not found or p_favorite_film_stock_id <= 0 then raise exception 'Favorite invalid' using errcode='P1005'; end if;
  end if;
  if p_favorite_camera_id is not null then
    perform id from public.cameras where id=p_favorite_camera_id and owner_user_id=uid for key share;
    if not found or p_favorite_camera_id <= 0 then raise exception 'Favorite invalid' using errcode='P1005'; end if;
  end if;
  if p_favorite_lens_id is not null then
    perform id from public.lenses where id=p_favorite_lens_id and owner_user_id=uid for key share;
    if not found or p_favorite_lens_id <= 0 then raise exception 'Favorite invalid' using errcode='P1005'; end if;
  end if;
  select * into old_prefs from public.profile_preferences where user_id=uid for update;
  if old_prefs.updated_at is distinct from p_expected_preferences_updated_at then
    raise exception 'Preferences changed' using errcode='P1004';
  end if;
  normalized_bio := nullif(btrim(p_bio),'');
  if char_length(normalized_bio)>160 then raise exception 'Profile text invalid' using errcode='P1001'; end if;
  if changed then
    insert into app_private.profile_identities(user_id,username,revision,username_changed_at)
      values(uid,candidate,1,null)
      on conflict(user_id) do update set username=excluded.username,
        revision=app_private.profile_identities.revision+1,
        username_changed_at=case when app_private.profile_identities.username is null
          then null else at_time end;
  end if;
  insert into public.profile_preferences(user_id,bio,favorite_film_stock_id,favorite_camera_id,favorite_lens_id)
    values(uid,normalized_bio,p_favorite_film_stock_id,p_favorite_camera_id,p_favorite_lens_id)
    on conflict(user_id) do update set bio=excluded.bio,favorite_film_stock_id=excluded.favorite_film_stock_id,
      favorite_camera_id=excluded.favorite_camera_id,favorite_lens_id=excluded.favorite_lens_id;
  if new_name is not null and new_name is distinct from old_name then
    update public.profiles set display_name=new_name where user_id=uid;
  end if;
  return app_private.read_profile_edit();
end $$;


ALTER FUNCTION "app_private"."save_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text", "p_expected_display_name" "text") OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."season_period"("p_day" "date") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select case
    when pg_catalog.date_part('month', p_day) between 3 and 5
      then pg_catalog.to_char(p_day, 'YYYY') || '-E1'
    when pg_catalog.date_part('month', p_day) between 6 and 8
      then pg_catalog.to_char(p_day, 'YYYY') || '-E2'
    when pg_catalog.date_part('month', p_day) between 9 and 11
      then pg_catalog.to_char(p_day, 'YYYY') || '-E3'
    when pg_catalog.date_part('month', p_day) = 12
      then pg_catalog.to_char(p_day, 'YYYY') || '-E4'
    else pg_catalog.lpad((pg_catalog.date_part('year', p_day)::integer - 1)::text, 4, '0') || '-E4'
  end
$$;


ALTER FUNCTION "app_private"."season_period"("p_day" "date") OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."season_period"("p_day" "date") IS 'The season (YYYY-E1..E4) a day belongs to; January and February belong to the previous December''s season.';



CREATE OR REPLACE FUNCTION "app_private"."set_first_username"("p_username" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare uid uuid; candidate text; at_time timestamptz := clock_timestamp();
begin
  uid := app_private.require_identity_session(true);
  perform user_id from public.profiles where user_id=uid for update;
  if not found then raise exception 'Profile session invalid' using errcode='P1006'; end if;
  perform user_id from app_private.profile_identities where user_id=uid for update;
  if found then raise exception 'Username already chosen' using errcode='P1007'; end if;
  candidate := app_private.normalize_username(p_username);
  if not app_private.valid_username(candidate) then
    raise exception 'Username invalid' using errcode='P1001';
  end if;
  perform app_private.claim_username(uid,candidate,null,at_time);
  insert into app_private.profile_identities(user_id,username,revision,username_changed_at)
    values(uid,candidate,1,null);
  update public.profiles set display_name=left(candidate,20) where user_id=uid;
  return jsonb_build_object('username',candidate);
end $$;


ALTER FUNCTION "app_private"."set_first_username"("p_username" "text") OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."signup_identity"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare candidate text; required_name boolean;
begin
  select require_username_for_signup into required_name from app_private.identity_policy where singleton;
  if required_name is null then raise exception 'Identity policy unavailable'; end if;
  candidate := app_private.normalize_username(new.raw_user_meta_data->>'username');
  if candidate is null or candidate='' then
    if required_name and coalesce(new.raw_app_meta_data->>'provider','') <> 'apple' then
      raise exception 'Username required' using errcode='P1001';
    end if;
    return new;
  end if;
  perform app_private.claim_username(new.id,candidate,null,clock_timestamp());
  insert into app_private.profile_identities(user_id,username) values(new.id,candidate);
  return new;
end $$;


ALTER FUNCTION "app_private"."signup_identity"() OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "app_private"."unit_in_line"("u" "public"."film_units", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean DEFAULT false, "p_respooled" boolean DEFAULT false) RETURNS boolean
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
  v_expiration jsonb := app_private.normalize_expiration(p_expiration_date);
begin
  return u.film_stock_id = p_film_stock_id
     and u.format = p_format
     and u.expiration_date is not distinct from v_expiration
     and (v_expiration is not null or u.declared_fresh = coalesce(p_declared_fresh, true))
     and u.refrigerated = coalesce(p_refrigerated, false)
     and u.respooled = coalesce(p_respooled, false);
end;
$$;


ALTER FUNCTION "app_private"."unit_in_line"("u" "public"."film_units", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "app_private"."valid_featured_achievements"("ids" "text"[]) RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
  select ids is not null
     and coalesce(pg_catalog.array_ndims(ids), 1) = 1
     and coalesce(pg_catalog.cardinality(ids), 0) <= 3
     and pg_catalog.array_position(ids, null) is null
     and (select pg_catalog.count(distinct x) = pg_catalog.count(*)
            and pg_catalog.bool_and(x ~ '^[a-z0-9_]{2,40}$')
                is distinct from false
          from pg_catalog.unnest(ids) as x)
$_$;


ALTER FUNCTION "app_private"."valid_featured_achievements"("ids" "text"[]) OWNER TO "postgres";


COMMENT ON FUNCTION "app_private"."valid_featured_achievements"("ids" "text"[]) IS 'Shape of profile_preferences.featured_achievements: up to three distinct catalogue-like ids, no nulls.';



CREATE OR REPLACE FUNCTION "app_private"."valid_username"("candidate" "text") RETURNS boolean
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
  select coalesce(char_length(candidate) between 3 and 24 and
    candidate ~ '^[a-z0-9]+([._][a-z0-9]+)*$', false)
$_$;


ALTER FUNCTION "app_private"."valid_username"("candidate" "text") OWNER TO "analog_profile_identity_executor";


CREATE OR REPLACE FUNCTION "public"."admin_behavior_stats"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  resultado jsonb;
begin
  if not public.app_is_admin(auth.uid()) then
    raise exception 'admin only';
  end if;

  with
  -- Un usuario "activo" es uno que registró al menos un rollo en la ventana.
  actividad as (
    select
      count(distinct owner_user_id) filter (where created_at > now() - interval '7 days')  as activos_7d,
      count(distinct owner_user_id) filter (where created_at > now() - interval '30 days') as activos_30d,
      count(*) filter (where created_at > now() - interval '7 days')  as rollos_7d,
      count(*) filter (where created_at > now() - interval '30 days') as rollos_30d
    from public.rolls
  ),
  altas as (
    select
      count(*) filter (where created_at > now() - interval '30 days') as altas_30d,
      count(*) filter (where created_at > now() - interval '7 days')  as altas_7d
    from public.profiles
  ),
  -- Rollos por usuario, solo entre quienes tienen al menos uno.
  por_usuario as (
    select owner_user_id, count(*) as n
    from public.rolls
    group by owner_user_id
  ),
  -- Retención: de los que llevan 30+ días registrados, cuántos siguen vivos.
  -- El denominador excluye a los recién llegados, que aún no tuvieron tiempo
  -- de irse — incluirlos inflaría el número sin decir nada.
  cohorte as (
    select
      count(*) as veteranos,
      count(*) filter (
        where exists (
          select 1 from public.rolls r
          where r.owner_user_id = p.user_id
            and r.created_at > now() - interval '30 days'
        )
      ) as retenidos
    from public.profiles p
    where p.created_at < now() - interval '30 days'
  ),
  -- El número que más dice sobre el onboarding: cuántos se registraron y
  -- nunca llegaron a cargar un rollo.
  -- Aperturas de la app, que NO es lo mismo que rollos cargados.
  --
  -- "Activo" significaba una sola cosa: registró un rollo. Eso confunde dos
  -- situaciones opuestas — abrió y no cargó nada (algo le estorbó) vs. ni
  -- siquiera abrió (se le olvidó). La primera se arregla con producto; la
  -- segunda con un recordatorio.
  aperturas as (
    select
      count(*) filter (where last_mobile_seen_at > now() - interval '7 days')  as abrieron_7d,
      count(*) filter (where last_mobile_seen_at > now() - interval '30 days') as abrieron_30d,
      -- Denominador honesto: quien nunca abrió desde que existe la columna no
      -- es "alguien que dejó de venir", es alguien de quien no sabemos.
      count(last_mobile_seen_at) as han_abierto,
      count(distinct timezone) as zonas
    from public.profiles
    where status = 'approved'
  ),
  -- El escalón que faltaba en el embudo: quién llegó a cargar EQUIPO.
  --
  -- "Se registró → cargó un rollo" mete en el mismo saco a quien no volvió a
  -- abrir la app y a quien se montó su cámara y se atascó en el formulario de
  -- rollo. Son diagnósticos opuestos: el primero es un problema de recordar,
  -- el segundo es un problema del producto, y solo el segundo se arregla
  -- tocando código.
  con_equipo as (
    select count(*) as n
    from public.profiles p
    where exists (select 1 from public.cameras c where c.owner_user_id = p.user_id)
       or exists (select 1 from public.lenses l where l.owner_user_id = p.user_id)
  ),
  sin_estrenar as (
    select count(*) as n
    from public.profiles p
    where not exists (select 1 from public.rolls r where r.owner_user_id = p.user_id)
  ),
  profundidad as (
    select
      count(*) as total_rollos,
      count(*) filter (
        where exists (select 1 from public.roll_exposures e where e.roll_id = r.id)
      ) as con_fotogramas,
      count(*) filter (where r.dev_lab_id is not null) as con_lab
    from public.rolls r
  ),
  -- Serie de las últimas 12 semanas. Se generan TODAS las semanas y se hace
  -- left join: sin eso, una semana sin rollos desaparecería y la gráfica
  -- mentiría uniendo dos puntos lejanos como si fueran contiguos.
  semanas as (
    select generate_series(
      date_trunc('week', now() - interval '11 weeks'),
      date_trunc('week', now()),
      interval '1 week'
    ) as semana
  ),
  serie as (
    select s.semana, count(r.id) as n
    from semanas s
    left join public.rolls r
      on date_trunc('week', r.created_at) = s.semana
    group by s.semana
    order by s.semana
  )
  select jsonb_build_object(
    'active_7d',        (select activos_7d from actividad),
    'active_30d',       (select activos_30d from actividad),
    'rolls_7d',         (select rollos_7d from actividad),
    'rolls_30d',        (select rollos_30d from actividad),
    'signups_7d',       (select altas_7d from altas),
    'signups_30d',      (select altas_30d from altas),
    'users_total',      (select count(*) from public.profiles),
    'users_with_rolls', (select count(*) from por_usuario),
    'never_started',    (select n from sin_estrenar),
    'users_with_gear',  (select n from con_equipo),
    'cohort_30d',       (select veteranos from cohorte),
    'retained_30d',     (select retenidos from cohorte),
    'median_rolls',     coalesce(
                          (select percentile_cont(0.5) within group (order by n)
                           from por_usuario), 0),
    'max_rolls',        coalesce((select max(n) from por_usuario), 0),
    'rolls_with_frames',(select con_fotogramas from profundidad),
    'rolls_with_lab',   (select con_lab from profundidad),
    'rolls_total',      (select total_rollos from profundidad),
    'opened_7d',        (select abrieron_7d from aperturas),
    'opened_30d',       (select abrieron_30d from aperturas),
    'ever_opened',      (select han_abierto from aperturas),
    'timezones',        (select zonas from aperturas),
    'weekly',           (select coalesce(jsonb_agg(
                            jsonb_build_object('week', to_char(semana, 'YYYY-MM-DD'), 'rolls', n)
                            order by semana), '[]'::jsonb) from serie)
  )
  into resultado;

  return resultado;
end;
$$;


ALTER FUNCTION "public"."admin_behavior_stats"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."admin_behavior_stats"() IS 'Métricas de comportamiento agregadas para el panel de admin. Solo totales y tendencias: nunca baja al nivel de usuario individual.';



CREATE OR REPLACE FUNCTION "public"."admin_camera_match_undo"("p_batch" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  r app_private.camera_matches;
  v_n integer := 0;
begin
  perform set_config('app.camera_keep_text', 'on', true);
  for r in
    select * from app_private.camera_matches
     where batch = p_batch and undone_at is null
     order by id
     for update
  loop
    update public.cameras
       set camera_model_id = null,
           maker = r.before ->> 'maker',
           model = r.before ->> 'model',
           type = r.before ->> 'type',
           format = r.before ->> 'format',
           mount = r.before ->> 'mount',
           frame_size = r.before ->> 'frame_size',
           supports_interchangeable_lenses = (r.before ->> 'supports_interchangeable_lenses')::boolean
     where id = r.camera_id and camera_model_id = r.model_id;
    if found then
      v_n := v_n + 1;
    end if;
    update app_private.camera_matches set undone_at = now() where id = r.id;
  end loop;
  delete from app_private.camera_match_hidden where batch = p_batch;
  perform set_config('app.camera_keep_text', '', true);
  return v_n;
end;
$$;


ALTER FUNCTION "public"."admin_camera_match_undo"("p_batch" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_camera_model_merge"("p_from" bigint, "p_into" bigint) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.camera_models;
  v_into public.camera_models;
  v_moved jsonb;
  v_change bigint;
begin
  if p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_from from public.camera_models where id = p_from for update;
  select * into v_into from public.camera_models where id = p_into for update;
  if v_from.id is null or v_into.id is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_from.status = 'merged' or v_into.status <> 'approved' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  if app_private.camera_model_collisions(p_from, p_into) > 0 then
    raise exception 'gear_collision' using errcode = 'P1115';
  end if;
  v_moved := jsonb_build_object('cameras',
    coalesce((select jsonb_agg(id) from public.cameras where camera_model_id = p_from), '[]'));
  begin
    update public.cameras set camera_model_id = p_into where camera_model_id = p_from;
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  update public.camera_models
     set status = 'merged', merged_into = p_into, reviewed_by = v_admin, reviewed_at = now()
   where id = p_from;
  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('camera_model', p_from, 'merge', p_into, app_private.camera_model_snapshot(v_from),
          app_private.camera_model_snapshot((select m from public.camera_models m where m.id = p_from)),
          v_moved, v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_camera_model_merge"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_camera_model_merge_preview"("p_from" bigint, "p_into" bigint) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.require_admin();
  return jsonb_build_object(
    'cameras', (select count(*) from public.cameras where camera_model_id = p_from),
    'people', (select count(distinct owner_user_id) from public.cameras where camera_model_id = p_from),
    'collisions', app_private.camera_model_collisions(p_from, p_into));
end;
$$;


ALTER FUNCTION "public"."admin_camera_model_merge_preview"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_camera_model_review"("p_id" bigint, "p_decision" "text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_model public.camera_models;
  v_target bigint;
begin
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_model from public.camera_models where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_model.status not in ('pending', 'rejected') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(
    'camera_model:' || v_model.manufacturer_id || ':' || app_private.camera_model_key(v_model.name), 0));
  if p_decision = 'rejected' then
    update public.camera_models
       set status = 'rejected', reviewed_by = v_admin, reviewed_at = now()
     where id = p_id;
    return null;
  end if;
  if not exists (select 1 from public.manufacturers
                  where id = v_model.manufacturer_id and status = 'approved') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  select id into v_target from public.camera_models
   where status = 'approved' and manufacturer_id = v_model.manufacturer_id
     and app_private.camera_model_key(name) = app_private.camera_model_key(v_model.name);
  if found then
    return public.admin_camera_model_merge(p_id, v_target);
  end if;
  update public.camera_models
     set status = 'approved', reviewed_by = v_admin, reviewed_at = now()
   where id = p_id;
  return null;
end;
$$;


ALTER FUNCTION "public"."admin_camera_model_review"("p_id" bigint, "p_decision" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_camera_model_undo_merge"("p_change_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
begin
  select * into v_change from public.catalog_changes
   where id = p_change_id and entity = 'camera_model' and action = 'merge'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_change.undone_at is not null then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  -- Primero el modelo: el disparador de cámaras solo acepta uno visible.
  update public.camera_models
     set status = v_change.before ->> 'status',
         merged_into = (v_change.before ->> 'merged_into')::bigint,
         reviewed_by = (v_change.before ->> 'reviewed_by')::uuid,
         reviewed_at = (v_change.before ->> 'reviewed_at')::timestamptz
   where id = v_change.entity_id and status = 'merged' and merged_into = v_change.target_id;
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.cameras set camera_model_id = v_change.entity_id
     where camera_model_id = v_change.target_id
       and id in (select (x)::bigint from jsonb_array_elements_text(v_change.moved -> 'cameras') x);
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;


ALTER FUNCTION "public"."admin_camera_model_undo_merge"("p_change_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_camera_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_model public.camera_models;
  v_before jsonb;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_change bigint;
begin
  -- A mount merged after the app read it means the mount it went into.
  p_mount_id := app_private.lens_mount_live(p_mount_id);
  select * into v_model from public.camera_models where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  v_before := app_private.camera_model_snapshot(v_model);
  if v_model.status not in ('pending', 'approved', 'rejected') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  if not exists (select 1 from public.manufacturers m
                  where m.id = p_manufacturer_id
                    and (m.status = 'approved'
                         or (v_model.status in ('pending', 'rejected')
                             and m.status in ('pending', 'rejected')
                             and m.created_by = v_model.created_by)))
     or app_private.camera_model_key(v_name) = ''
     or not app_private.camera_model_fields_ok(v_name, p_type, p_format, p_frame_sizes,
                                                p_mount_id, p_year_from, p_year_to) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  begin
    update public.camera_models
       set manufacturer_id = p_manufacturer_id, name = v_name, type = p_type, format = p_format,
           frame_sizes = coalesce(p_frame_sizes, '{}'), mount_id = p_mount_id,
           interchangeable = p_interchangeable, year_from = p_year_from, year_to = p_year_to
     where id = p_id
    returning * into v_model;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.camera_models_follow(array[p_id]);
  insert into public.catalog_changes (entity, entity_id, action, before, after, changed_by)
  values ('camera_model', p_id, 'edit', v_before, app_private.camera_model_snapshot(v_model), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_camera_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_challenge_months"("p_from" "date", "p_to" "date") RETURNS TABLE("month" "date", "challenge_id" "text", "chosen" boolean, "enrolled" integer)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.require_admin();
  return query
    select m.month, m.challenge_id, m.chosen,
           (select pg_catalog.count(*)::integer from public.challenge_enrollments e where e.month = m.month)
      from public.month_challenges(p_from, p_to) as m;
end;
$$;


ALTER FUNCTION "public"."admin_challenge_months"("p_from" "date", "p_to" "date") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."admin_challenge_months"("p_from" "date", "p_to" "date") IS 'Admin: each month of a range with its challenge and the number of sign-ups.';



CREATE OR REPLACE FUNCTION "public"."admin_challenge_periods"("p_periods" "text"[]) RETURNS TABLE("period" "text", "challenge_id" "text", "enrolled" integer)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.require_admin();
  if coalesce(pg_catalog.cardinality(p_periods), 0) > 12 then
    raise exception 'too_many_periods' using errcode = 'P1217';
  end if;
  return query
    select p.x,
           (select c.challenge_id from public.challenge_periods c where c.period = p.x),
           (select pg_catalog.count(*)::integer from public.challenge_period_enrollments e where e.period = p.x)
      from pg_catalog.unnest(p_periods) with ordinality as p(x, i)
     where app_private.challenge_period_kind(p.x) is not null
     order by p.i;
end;
$$;


ALTER FUNCTION "public"."admin_challenge_periods"("p_periods" "text"[]) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."admin_challenge_periods"("p_periods" "text"[]) IS 'Admin: each season or year asked for with its challenge and the number of sign-ups.';



CREATE OR REPLACE FUNCTION "public"."admin_film_stock_merge"("p_from" bigint, "p_into" bigint) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.film_stocks;
  v_into public.film_stocks;
  v_moved jsonb;
  v_change bigint;
begin
  if p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_from from public.film_stocks where id = p_from for update;
  select * into v_into from public.film_stocks where id = p_into for update;
  if v_from.id is null or v_into.id is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_from.status = 'merged' or v_into.status <> 'approved' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;

  v_moved := jsonb_build_object(
    'rolls', coalesce((select jsonb_agg(id) from public.rolls where film_stock_id = p_from), '[]'),
    'units', coalesce((select jsonb_agg(id) from public.film_units where film_stock_id = p_from), '[]'),
    'purchases', coalesce((select jsonb_agg(id) from public.film_purchases where film_stock_id = p_from), '[]'),
    'favorites', coalesce((select jsonb_agg(user_id) from public.profile_preferences
                           where favorite_film_stock_id = p_from), '[]'));

  perform app_private.merge_film_stock(p_from, p_into);

  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('film_stock', p_from, 'merge', p_into, app_private.film_stock_snapshot(v_from),
          app_private.film_stock_snapshot((select f from public.film_stocks f where f.id = p_from)),
          v_moved, v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_film_stock_merge"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_film_stock_merge_preview"("p_from" bigint, "p_into" bigint) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.require_admin();
  return jsonb_build_object(
    'rolls', (select count(*) from public.rolls where film_stock_id = p_from),
    'units', (select count(*) from public.film_units where film_stock_id = p_from),
    'purchases', (select count(*) from public.film_purchases where film_stock_id = p_from),
    'favorites', (select count(*) from public.profile_preferences where favorite_film_stock_id = p_from),
    'accounts', (select count(distinct o) from (
        select owner_user_id as o from public.rolls where film_stock_id = p_from
        union select owner_user_id from public.film_units where film_stock_id = p_from) x));
end;
$$;


ALTER FUNCTION "public"."admin_film_stock_merge_preview"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_film_stock_undo_merge"("p_change_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
  v_from bigint;
  v_into bigint;
begin
  select * into v_change from public.catalog_changes
   where id = p_change_id and entity = 'film_stock' and action = 'merge'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_change.undone_at is not null then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  v_from := v_change.entity_id;
  v_into := v_change.target_id;

  -- Primero el film, o el disparador de rollos lo seguiría al destino.
  update public.film_stocks
     set status = v_change.before ->> 'status',
         merged_into = (v_change.before ->> 'merged_into')::bigint,
         reviewed_by = (v_change.before ->> 'reviewed_by')::uuid,
         reviewed_at = (v_change.before ->> 'reviewed_at')::timestamptz
   where id = v_from and status = 'merged' and merged_into = v_into;
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;

  update public.rolls set film_stock_id = v_from
   where film_stock_id = v_into
     and id in (select (x)::bigint from jsonb_array_elements_text(v_change.moved -> 'rolls') x);
  update public.film_units set film_stock_id = v_from, version = version + 1
   where film_stock_id = v_into
     and id in (select (x)::uuid from jsonb_array_elements_text(v_change.moved -> 'units') x);
  update public.film_purchases set film_stock_id = v_from
   where film_stock_id = v_into
     and id in (select (x)::uuid from jsonb_array_elements_text(v_change.moved -> 'purchases') x);
  update public.profile_preferences set favorite_film_stock_id = v_from
   where favorite_film_stock_id = v_into
     and user_id in (select (x)::uuid from jsonb_array_elements_text(v_change.moved -> 'favorites') x);

  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;


ALTER FUNCTION "public"."admin_film_stock_undo_merge"("p_change_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_film_stock_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_film public.film_stocks;
  v_maker public.manufacturers;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_before jsonb;
  v_change bigint;
begin
  select * into v_film from public.film_stocks where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  v_before := app_private.film_stock_snapshot(v_film);
  if v_film.status not in ('pending', 'approved', 'rejected') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  select * into v_maker from public.manufacturers m
   where m.id = p_manufacturer_id
     and (m.status = 'approved'
          or (m.status in ('pending', 'rejected') and m.created_by = v_film.created_by));
  if not found
     or v_name = '' or length(v_name) > 80
     or (p_iso is not null and p_iso not between 1 and 25600)
     or (p_type is not null and p_type not in ('COLOR', 'B/W', 'SLIDE'))
     or not app_private.film_process_ok(p_process) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  begin
    update public.film_stocks
       set manufacturer_id = v_maker.id, name = v_name, iso = p_iso, type = p_type,
           process = p_process
     where id = p_id
    returning * into v_film;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  insert into public.catalog_changes (entity, entity_id, action, before, after, changed_by)
  values ('film_stock', p_id, 'edit', v_before, app_private.film_stock_snapshot(v_film), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_film_stock_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_global_stats"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare result jsonb;
begin
  if not public.app_is_admin(auth.uid()) then raise exception 'admin only'; end if;
  select jsonb_build_object(
    'total_rolls',      (select count(*) from rolls),
    'total_users',      (select count(*) from profiles),
    'total_exposures',  (select count(*) from roll_exposures),
    'rolls_this_month', (select count(*) from rolls where started >= date_trunc('month', now())::date),
    'active_users',     (select count(distinct owner_user_id) from rolls),
    'new_users_this_month', (select count(*) from profiles where created_at >= date_trunc('month', now())),

    -- ── Escalares heredados (los lee la webapp) ────────────────────────────
    'top_stock',  (select trim(fs.manufacturer||' '||fs.name) from rolls r join film_stocks fs on fs.id=r.film_stock_id group by fs.manufacturer, fs.name order by count(*) desc limit 1),
    'top_camera', (select trim(coalesce(c.maker,'')||' '||coalesce(c.model,'')) from rolls r join cameras c on c.id=r.camera_id group by c.maker, c.model order by count(*) desc limit 1),
    'top_format', (select r.format from rolls r where r.format is not null group by r.format order by count(*) desc limit 1),

    -- ── Rankings con cantidades Y usuarios distintos ───────────────────────
    --
    -- El desempate por nombre no es cosmético: sin él, dos stocks con el mismo
    -- número salen en orden arbitrario y la lista baila entre recargas.
    'top_stocks', (
      select coalesce(jsonb_agg(jsonb_build_object('name', t.name, 'rolls', t.n, 'users', t.u) order by t.n desc, t.name), '[]'::jsonb)
      from (
        select trim(fs.manufacturer||' '||fs.name) as name, count(*) as n, count(distinct r.owner_user_id) as u
        from rolls r join film_stocks fs on fs.id = r.film_stock_id
        
        group by trim(fs.manufacturer||' '||fs.name)
        order by count(*) desc, trim(fs.manufacturer||' '||fs.name)
        limit 25
      ) t
    ),
    'top_cameras', (
      select coalesce(jsonb_agg(jsonb_build_object('name', t.name, 'rolls', t.n, 'users', t.u) order by t.n desc, t.name), '[]'::jsonb)
      from (
        select trim(coalesce(c.maker,'')||' '||coalesce(c.model,'')) as name, count(*) as n, count(distinct r.owner_user_id) as u
        from rolls r join cameras c on c.id = r.camera_id
        
        group by trim(coalesce(c.maker,'')||' '||coalesce(c.model,''))
        order by count(*) desc, trim(coalesce(c.maker,'')||' '||coalesce(c.model,''))
        limit 25
      ) t
    ),
    'top_formats', (
      select coalesce(jsonb_agg(jsonb_build_object('name', t.name, 'rolls', t.n, 'users', t.u) order by t.n desc, t.name), '[]'::jsonb)
      from (
        select r.format as name, count(*) as n, count(distinct r.owner_user_id) as u
        from rolls r 
        where r.format is not null
        group by r.format
        order by count(*) desc, r.format
        limit 25
      ) t
    ),
    'rolls_by_status', (
      select coalesce(jsonb_agg(jsonb_build_object('name', t.status, 'rolls', t.n) order by t.n desc), '[]'::jsonb)
      from (select r.status, count(*) as n from rolls r where r.status is not null group by r.status) t
    )
  ) into result;
  return result;
end; $$;


ALTER FUNCTION "public"."admin_global_stats"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_hide_unmatched"("p_maker" "text", "p_model" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_batch uuid := gen_random_uuid();
  v_key text := app_private.camera_text_key(p_maker, p_model);
  v_n integer;
begin
  insert into app_private.camera_match_hidden (camera_id, batch, hidden_by)
  select c.id, v_batch, v_admin
    from public.cameras c
   where c.camera_model_id is null
     and app_private.camera_text_key(c.maker, c.model) = v_key
  on conflict (camera_id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  return jsonb_build_object('batch', v_batch, 'hidden', v_n);
end;
$$;


ALTER FUNCTION "public"."admin_hide_unmatched"("p_maker" "text", "p_model" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_hide_unmatched_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_batch uuid := gen_random_uuid();
  v_key text := app_private.lens_text_key(p_maker, p_model, p_mount);
  v_n integer;
begin
  insert into app_private.lens_match_hidden (lens_id, batch, hidden_by)
  select l.id, v_batch, v_admin
    from public.lenses l
   where l.lens_model_id is null
     and app_private.lens_text_key(l.maker, l.model, l.mount) = v_key
  on conflict (lens_id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  return jsonb_build_object('batch', v_batch, 'hidden', v_n);
end;
$$;


ALTER FUNCTION "public"."admin_hide_unmatched_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_inbox"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
end $$;


ALTER FUNCTION "public"."admin_inbox"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lab_update"("p_id" bigint, "p_fields" "jsonb") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_before public.labs;
  v_after public.labs;
  v_allowed constant text[] := array['name', 'city', 'country', 'country_code', 'self_processed',
    'instagram', 'place_id', 'address', 'website', 'accepts_mail', 'services', 'formats', 'processes'];
  v_key text;
  v_change bigint;
begin
  if p_fields is null or jsonb_typeof(p_fields) <> 'object' or p_fields = '{}' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  for v_key in select jsonb_object_keys(p_fields) loop
    if not v_key = any (v_allowed) then
      raise exception 'invalid_input' using errcode = 'P1103';
    end if;
  end loop;
  if p_fields ? 'name' and btrim(coalesce(p_fields ->> 'name', '')) = '' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_before from public.labs where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  begin
    update public.labs l
       set (name, city, country, country_code, self_processed, instagram, place_id, address,
            website, accepts_mail, services, formats, processes) =
           (select r.name, r.city, r.country, r.country_code, r.self_processed, r.instagram,
                   r.place_id, r.address, r.website, r.accepts_mail, r.services, r.formats,
                   r.processes
              from jsonb_populate_record(l, p_fields) r)
     where l.id = p_id
    returning * into v_after;
  exception
    when unique_violation then
      raise exception 'name_taken' using errcode = 'P1113';
    -- Fuera del vocabulario de formatos, servicios o procesos, o un dato con
    -- otra forma: lo mismo que cualquier dato inválido.
    when check_violation or invalid_text_representation or datatype_mismatch
         or invalid_parameter_value then
      raise exception 'invalid_input' using errcode = 'P1103';
  end;
  insert into public.catalog_changes (entity, entity_id, action, before, after, changed_by)
  values ('lab', p_id, 'edit', to_jsonb(v_before) - 'match_key', to_jsonb(v_after) - 'match_key',
          v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_lab_update"("p_id" bigint, "p_fields" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_match_undo"("p_batch" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  r app_private.lens_matches;
  v_n integer := 0;
begin
  perform set_config('app.lens_keep_text', 'on', true);
  for r in
    select * from app_private.lens_matches
     where batch = p_batch and undone_at is null
     order by id
     for update
  loop
    begin
      update public.lenses l
         set lens_model_id = null,
             maker = r.before ->> 'maker',
             model = r.before ->> 'model',
             mount = r.before ->> 'mount',
             is_zoom = (r.before ->> 'is_zoom')::boolean,
             focal_min = (r.before ->> 'focal_min')::integer,
             focal_max = (r.before ->> 'focal_max')::integer,
             max_aperture = (r.before ->> 'max_aperture')::numeric,
             max_aperture_tele = (r.before ->> 'max_aperture_tele')::numeric,
             adapted_mounts = case when l.adapted_mounts = r.adapted_after
                                   then array(select jsonb_array_elements_text(r.before -> 'adapted_mounts'))
                                   else l.adapted_mounts end
       where l.id = r.lens_id and l.lens_model_id = r.model_id;
    exception when unique_violation then
      raise exception 'gear_collision' using errcode = 'P1115';
    end;
    if found then
      v_n := v_n + 1;
    end if;
    update app_private.lens_matches set undone_at = now() where id = r.id;
  end loop;
  delete from app_private.lens_match_hidden where batch = p_batch;
  perform set_config('app.lens_keep_text', '', true);
  return v_n;
end;
$$;


ALTER FUNCTION "public"."admin_lens_match_undo"("p_batch" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_model_merge"("p_from" bigint, "p_into" bigint) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.lens_models;
  v_into public.lens_models;
  v_lenses jsonb;
  v_change bigint;
begin
  if p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_from from public.lens_models where id = p_from for update;
  select * into v_into from public.lens_models where id = p_into for update;
  if v_from.id is null or v_into.id is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_from.status = 'merged' or v_into.status <> 'approved' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  if app_private.lens_model_collisions(p_from, p_into) > 0 then
    raise exception 'gear_collision' using errcode = 'P1115';
  end if;
  v_lenses := app_private.lenses_to_model(
    array(select id from public.lenses where lens_model_id = p_from), p_into, null);
  update public.lens_models
     set status = 'merged', merged_into = p_into, reviewed_by = v_admin, reviewed_at = now()
   where id = p_from;
  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('lens_model', p_from, 'merge', p_into, app_private.lens_model_snapshot(v_from),
          app_private.lens_model_snapshot((select m from public.lens_models m where m.id = p_from)),
          jsonb_build_object('lenses', v_lenses), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_lens_model_merge"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_model_merge_preview"("p_from" bigint, "p_into" bigint) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.require_admin();
  return jsonb_build_object(
    'lenses', (select count(*) from public.lenses where lens_model_id = p_from),
    'people', (select count(distinct owner_user_id) from public.lenses where lens_model_id = p_from),
    'collisions', app_private.lens_model_collisions(p_from, p_into));
end;
$$;


ALTER FUNCTION "public"."admin_lens_model_merge_preview"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_model_review"("p_id" bigint, "p_decision" "text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_model public.lens_models;
  v_target bigint;
begin
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_model from public.lens_models where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_model.status not in ('pending', 'rejected') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(
    'lens_model:' || v_model.manufacturer_id || ':' || v_model.mount_id || ':'
      || app_private.lens_model_key(v_model.name), 0));
  if p_decision = 'rejected' then
    update public.lens_models
       set status = 'rejected', reviewed_by = v_admin, reviewed_at = now()
     where id = p_id;
    return null;
  end if;
  if not exists (select 1 from public.manufacturers
                  where id = v_model.manufacturer_id and status = 'approved') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  select id into v_target from public.lens_models
   where status = 'approved' and manufacturer_id = v_model.manufacturer_id
     and mount_id = v_model.mount_id
     and app_private.lens_model_key(name) = app_private.lens_model_key(v_model.name);
  if found then
    return public.admin_lens_model_merge(p_id, v_target);
  end if;
  update public.lens_models
     set status = 'approved', reviewed_by = v_admin, reviewed_at = now()
   where id = p_id;
  return null;
end;
$$;


ALTER FUNCTION "public"."admin_lens_model_review"("p_id" bigint, "p_decision" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_model_undo_merge"("p_change_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
begin
  select * into v_change from public.catalog_changes
   where id = p_change_id and entity = 'lens_model' and action = 'merge'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_change.undone_at is not null then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  -- Primero el modelo: el disparador de lentes solo acepta uno visible.
  update public.lens_models
     set status = v_change.before ->> 'status',
         merged_into = (v_change.before ->> 'merged_into')::bigint,
         reviewed_by = (v_change.before ->> 'reviewed_by')::uuid,
         reviewed_at = (v_change.before ->> 'reviewed_at')::timestamptz
   where id = v_change.entity_id and status = 'merged' and merged_into = v_change.target_id;
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.lenses l
       set lens_model_id = v_change.entity_id,
           adapted_mounts = case when to_jsonb(l.adapted_mounts) = x -> 'after'
                                 then array(select jsonb_array_elements_text(x -> 'before'))
                                 else l.adapted_mounts end
      from jsonb_array_elements(v_change.moved -> 'lenses') x
     where l.id = (x ->> 'id')::bigint and l.lens_model_id = v_change.target_id;
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;


ALTER FUNCTION "public"."admin_lens_model_undo_merge"("p_change_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_model public.lens_models;
  v_before jsonb;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_lenses jsonb;
  v_change bigint;
begin
  p_mount_id := app_private.lens_mount_live(p_mount_id);
  select * into v_model from public.lens_models where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  v_before := app_private.lens_model_snapshot(v_model);
  if v_model.status not in ('pending', 'approved', 'rejected') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  if not exists (select 1 from public.manufacturers m
                  where m.id = p_manufacturer_id
                    and (m.status = 'approved'
                         or (v_model.status in ('pending', 'rejected')
                             and m.status in ('pending', 'rejected')
                             and m.created_by = v_model.created_by)))
     or not app_private.lens_model_fields_ok(v_name, p_mount_id, p_focal_min, p_focal_max,
              p_max_aperture, p_max_aperture_tele, p_year_from, p_year_to) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  begin
    update public.lens_models
       set manufacturer_id = p_manufacturer_id, name = v_name, mount_id = p_mount_id,
           focal_min = p_focal_min, focal_max = p_focal_max, max_aperture = p_max_aperture,
           max_aperture_tele = p_max_aperture_tele, year_from = p_year_from, year_to = p_year_to
     where id = p_id
    returning * into v_model;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  v_lenses := app_private.lenses_to_model(
    array(select id from public.lenses where lens_model_id = p_id), p_id, null);
  insert into public.catalog_changes (entity, entity_id, action, before, after, moved, changed_by)
  values ('lens_model', p_id, 'edit', v_before, app_private.lens_model_snapshot(v_model),
          jsonb_build_object('lenses', v_lenses), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_lens_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_mount_merge"("p_from" bigint, "p_into" bigint) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.lens_mounts;
  v_into public.lens_mounts;
  v_models bigint[];
  v_lens_models bigint[];
  v_text_cameras bigint[];
  v_text_lenses bigint[];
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
  v_lens_models := array(select id from public.lens_models where mount_id = p_from);
  v_text_cameras := array(select id from public.cameras
                           where camera_model_id is null and mount = v_from.name);
  v_text_lenses := array(select id from public.lenses
                          where lens_model_id is null and mount = v_from.name);
  -- The lists this changes: with the merged mount, or of a lens of it that is
  -- also used on the target. Both versions are kept, so undoing leaves alone a
  -- list its owner changed after.
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'before', to_jsonb(adapted_mounts)) order by id), '[]')
    into v_lenses
    from (select id, adapted_mounts from public.lenses
           where v_from.name = any (adapted_mounts)
              or (mount = v_from.name and v_into.name = any (adapted_mounts))
           for update) l;
  begin
    update public.lens_models set mount_id = p_into where mount_id = p_from;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  update public.camera_models set mount_id = p_into where mount_id = p_from;
  update public.lens_mounts set status = 'merged', merged_into = p_into where id = p_from;
  perform app_private.camera_models_follow(v_models);
  perform app_private.lens_models_follow(v_lens_models);
  update public.cameras set mount = v_into.name where id = any (v_text_cameras);
  begin
    update public.lenses set mount = v_into.name where id = any (v_text_lenses);
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  -- The trigger reads the merged name as its target.
  update public.lenses set adapted_mounts = adapted_mounts
   where v_from.name = any (adapted_mounts);
  select coalesce(jsonb_agg(x || jsonb_build_object('after', to_jsonb(l.adapted_mounts)) order by l.id), '[]')
    into v_lenses
    from jsonb_array_elements(v_lenses) x join public.lenses l on l.id = (x ->> 'id')::bigint;
  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('lens_mount', p_from, 'merge', p_into, app_private.lens_mount_snapshot(v_from),
          app_private.lens_mount_snapshot((select m from public.lens_mounts m where m.id = p_from)),
          jsonb_build_object('models', to_jsonb(v_models), 'lens_models', to_jsonb(v_lens_models),
            'text_cameras', to_jsonb(v_text_cameras), 'text_lenses', to_jsonb(v_text_lenses),
            'lenses', v_lenses), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_lens_mount_merge"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_mount_undo_merge"("p_change_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
  v_models bigint[];
  v_lens_models bigint[];
  v_name text;
  v_target text;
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
  v_lens_models := array(select (x)::bigint from jsonb_array_elements_text(
                           coalesce(v_change.moved -> 'lens_models', '[]')) x);
  begin
    update public.lens_models set mount_id = v_change.entity_id
     where mount_id = v_change.target_id and id = any (v_lens_models);
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.lens_models_follow(v_lens_models);
  select name into v_name from public.lens_mounts where id = v_change.entity_id;
  select name into v_target from public.lens_mounts where id = v_change.target_id;
  update public.cameras set mount = v_name
   where camera_model_id is null and mount = v_target
     and id in (select (x)::bigint from jsonb_array_elements_text(
                  coalesce(v_change.moved -> 'text_cameras', '[]')) x);
  begin
    update public.lenses set mount = v_name
     where lens_model_id is null and mount = v_target
       and id in (select (x)::bigint from jsonb_array_elements_text(
                    coalesce(v_change.moved -> 'text_lenses', '[]')) x);
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  update public.lenses l
     set adapted_mounts = array(select jsonb_array_elements_text(x -> 'before'))
    from jsonb_array_elements(coalesce(v_change.moved -> 'lenses', '[]')) x
   where l.id = (x ->> 'id')::bigint and to_jsonb(l.adapted_mounts) = x -> 'after';
  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;


ALTER FUNCTION "public"."admin_lens_mount_undo_merge"("p_change_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_lens_mount_update"("p_id" bigint, "p_name" "text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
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
  update public.lenses
     set adapted_mounts = array_replace(adapted_mounts, v_before.name, v_name)
   where v_before.name = any (adapted_mounts);
  perform app_private.camera_models_follow(
    array(select id from public.camera_models where mount_id = p_id));
  perform app_private.lens_models_follow(
    array(select id from public.lens_models where mount_id = p_id));
  -- What was written by hand follows too: the app offers a lens by the name of
  -- its mount.
  update public.cameras set mount = v_name
   where camera_model_id is null and mount = v_before.name;
  begin
    update public.lenses set mount = v_name
     where lens_model_id is null and mount = v_before.name;
  exception when unique_violation then
    raise exception 'gear_collision' using errcode = 'P1115';
  end;
  insert into public.catalog_changes (entity, entity_id, action, before, after, changed_by)
  values ('lens_mount', p_id, 'edit', app_private.lens_mount_snapshot(v_before),
          app_private.lens_mount_snapshot(v_after), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_lens_mount_update"("p_id" bigint, "p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_manufacturer_merge"("p_from" bigint, "p_into" bigint) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_from public.manufacturers;
  v_into public.manufacturers;
  v_films jsonb;
  v_models jsonb;
  v_lens_models jsonb;
  v_change bigint;
begin
  if p_from is null or p_into is null or p_from = p_into then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_from from public.manufacturers where id = p_from for update;
  select * into v_into from public.manufacturers where id = p_into for update;
  if v_from.id is null or v_into.id is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_from.status = 'merged' or v_into.status <> 'approved' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  v_films := coalesce((select jsonb_agg(id) from public.film_stocks where manufacturer_id = p_from), '[]');
  v_models := coalesce((select jsonb_agg(id) from public.camera_models where manufacturer_id = p_from), '[]');
  v_lens_models := coalesce((select jsonb_agg(id) from public.lens_models where manufacturer_id = p_from), '[]');
  begin
    update public.film_stocks set manufacturer_id = p_into where manufacturer_id = p_from;
    update public.camera_models set manufacturer_id = p_into where manufacturer_id = p_from;
    update public.lens_models set manufacturer_id = p_into where manufacturer_id = p_from;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.manufacturer_cameras_follow(p_into);
  perform app_private.manufacturer_lenses_follow(p_into);
  update public.manufacturers
     set status = 'merged', merged_into = p_into, reviewed_by = v_admin, reviewed_at = now()
   where id = p_from;
  insert into public.catalog_changes
    (entity, entity_id, action, target_id, before, after, moved, changed_by)
  values ('manufacturer', p_from, 'merge', p_into, app_private.manufacturer_snapshot(v_from),
          app_private.manufacturer_snapshot((select m from public.manufacturers m where m.id = p_from)),
          jsonb_build_object('films', v_films, 'camera_models', v_models, 'lens_models', v_lens_models), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_manufacturer_merge"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_manufacturer_merge_preview"("p_from" bigint, "p_into" bigint) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."admin_manufacturer_merge_preview"("p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_manufacturer_review"("p_id" bigint, "p_decision" "text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_maker public.manufacturers;
  v_target bigint;
begin
  if p_decision not in ('approved', 'rejected') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_maker from public.manufacturers where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_maker.status not in ('pending', 'rejected') then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  perform pg_advisory_xact_lock(
    hashtextextended('manufacturer:' || app_private.manufacturer_key(v_maker.name), 0));
  if p_decision = 'rejected' then
    update public.manufacturers
       set status = 'rejected', reviewed_by = v_admin, reviewed_at = now()
     where id = p_id;
    return null;
  end if;
  select id into v_target from public.manufacturers
   where status = 'approved'
     and app_private.manufacturer_key(name) = app_private.manufacturer_key(v_maker.name);
  if found then
    return public.admin_manufacturer_merge(p_id, v_target);
  end if;
  update public.manufacturers
     set status = 'approved', reviewed_by = v_admin, reviewed_at = now()
   where id = p_id;
  return null;
end;
$$;


ALTER FUNCTION "public"."admin_manufacturer_review"("p_id" bigint, "p_decision" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_manufacturer_undo_merge"("p_change_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_change public.catalog_changes;
begin
  select * into v_change from public.catalog_changes
   where id = p_change_id and entity = 'manufacturer' and action = 'merge'
   for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_change.undone_at is not null then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  -- Back to a proposal, while something it carried was approved since: the
  -- proposal's name would reach everyone who uses that film, camera or lens.
  if v_change.before ->> 'status' <> 'approved'
     and (exists (select 1 from public.film_stocks f
                   where f.status = 'approved'
                     and f.id in (select (x)::bigint from jsonb_array_elements_text(v_change.moved -> 'films') x))
          or exists (select 1 from public.camera_models c
                      where c.status = 'approved'
                        and c.id in (select (x)::bigint from jsonb_array_elements_text(
                                       coalesce(v_change.moved -> 'camera_models', '[]')) x))
          or exists (select 1 from public.lens_models c
                      where c.status = 'approved'
                        and c.id in (select (x)::bigint from jsonb_array_elements_text(
                                       coalesce(v_change.moved -> 'lens_models', '[]')) x))) then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  update public.manufacturers
     set status = v_change.before ->> 'status', merged_into = null,
         reviewed_by = (v_change.before ->> 'reviewed_by')::uuid,
         reviewed_at = (v_change.before ->> 'reviewed_at')::timestamptz
   where id = v_change.entity_id and status = 'merged' and merged_into = v_change.target_id;
  if not found then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.film_stocks set manufacturer_id = v_change.entity_id
     where manufacturer_id = v_change.target_id
       and id in (select (x)::bigint from jsonb_array_elements_text(v_change.moved -> 'films') x);
    update public.camera_models set manufacturer_id = v_change.entity_id
     where manufacturer_id = v_change.target_id
       and id in (select (x)::bigint from jsonb_array_elements_text(
                    coalesce(v_change.moved -> 'camera_models', '[]')) x);
    update public.lens_models set manufacturer_id = v_change.entity_id
     where manufacturer_id = v_change.target_id
       and id in (select (x)::bigint from jsonb_array_elements_text(
                    coalesce(v_change.moved -> 'lens_models', '[]')) x);
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.manufacturer_cameras_follow(v_change.entity_id);
  perform app_private.manufacturer_lenses_follow(v_change.entity_id);
  update public.catalog_changes set undone_at = now(), undone_by = v_admin
   where id = p_change_id;
end;
$$;


ALTER FUNCTION "public"."admin_manufacturer_undo_merge"("p_change_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_manufacturer_update"("p_id" bigint, "p_name" "text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_before public.manufacturers;
  v_after public.manufacturers;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_change bigint;
begin
  if v_name = '' or length(v_name) > 80 or app_private.manufacturer_key(v_name) = '' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select * into v_before from public.manufacturers where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_before.status = 'merged' then
    raise exception 'merge_chain' using errcode = 'P1114';
  end if;
  begin
    update public.manufacturers set name = v_name where id = p_id returning * into v_after;
  exception when unique_violation then
    raise exception 'name_taken' using errcode = 'P1113';
  end;
  perform app_private.manufacturer_films_follow(p_id);
  perform app_private.manufacturer_cameras_follow(p_id);
  perform app_private.manufacturer_lenses_follow(p_id);
  insert into public.catalog_changes (entity, entity_id, action, before, after, changed_by)
  values ('manufacturer', p_id, 'edit', app_private.manufacturer_snapshot(v_before),
          app_private.manufacturer_snapshot(v_after), v_admin)
  returning id into v_change;
  return v_change;
end;
$$;


ALTER FUNCTION "public"."admin_manufacturer_update"("p_id" bigint, "p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_match_cameras"("p_maker" "text", "p_model" "text", "p_model_id" bigint) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_batch uuid := gen_random_uuid();
  v_key text := app_private.camera_text_key(p_maker, p_model);
  v_ids bigint[];
  v_n integer;
begin
  if not exists (select 1 from public.camera_models where id = p_model_id and status = 'approved') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select array_agg(c.id order by c.id) into v_ids
    from public.cameras c
   where c.camera_model_id is null
     and app_private.camera_text_key(c.maker, c.model) = v_key
     and not exists (select 1 from app_private.camera_match_hidden h where h.camera_id = c.id);
  if v_ids is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  v_n := app_private.match_cameras(v_ids, p_model_id, v_batch, v_admin);
  if v_n > 0 then
    insert into app_private.camera_match_hidden (camera_id, batch, hidden_by)
    select c.id, v_batch, v_admin
      from public.cameras c
     where c.id = any (v_ids) and c.camera_model_id is null
    on conflict (camera_id) do nothing;
  end if;
  return jsonb_build_object('batch', v_batch, 'matched', v_n,
                            'skipped', cardinality(v_ids) - v_n);
end;
$$;


ALTER FUNCTION "public"."admin_match_cameras"("p_maker" "text", "p_model" "text", "p_model_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_match_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text", "p_model_id" bigint, "p_keep_mount" boolean DEFAULT true) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_batch uuid := gen_random_uuid();
  v_key text := app_private.lens_text_key(p_maker, p_model, p_mount);
  v_ids bigint[];
  v_n integer;
begin
  if p_keep_mount is null
     or not exists (select 1 from public.lens_models where id = p_model_id and status = 'approved') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  select array_agg(l.id order by l.id) into v_ids
    from public.lenses l
   where l.lens_model_id is null
     and app_private.lens_text_key(l.maker, l.model, l.mount) = v_key
     and not exists (select 1 from app_private.lens_match_hidden h where h.lens_id = l.id);
  if v_ids is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  v_n := app_private.match_lenses(v_ids, p_model_id, p_keep_mount, v_batch, v_admin);
  if v_n > 0 then
    insert into app_private.lens_match_hidden (lens_id, batch, hidden_by)
    select l.id, v_batch, v_admin
      from public.lenses l
     where l.id = any (v_ids) and l.lens_model_id is null
    on conflict (lens_id) do nothing;
  end if;
  return jsonb_build_object('batch', v_batch, 'matched', v_n,
                            'skipped', cardinality(v_ids) - v_n);
end;
$$;


ALTER FUNCTION "public"."admin_match_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text", "p_model_id" bigint, "p_keep_mount" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_merge_labs"("p_absorbed" bigint, "p_canonical" bigint) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_movidos jsonb;
  v_id      bigint;
begin
  if not public.app_is_admin(auth.uid()) then
    raise exception 'admin only';
  end if;
  if p_absorbed is null or p_canonical is null or p_absorbed = p_canonical then
    raise exception 'hay que dar dos labs distintos';
  end if;
  if not exists (select 1 from labs where id = p_absorbed) then
    raise exception 'el lab a absorber no existe';
  end if;
  if not exists (select 1 from labs where id = p_canonical) then
    raise exception 'el lab destino no existe';
  end if;

  -- Encadenar fusiones deja el deshacer sin sentido: para revertir la primera
  -- habria que revertir antes la segunda, y nada obliga a hacerlo en ese
  -- orden. Se prohibe, y con eso cada fusion se deshace sola.
  if exists (select 1 from labs where id = p_absorbed and merged_into_id is not null) then
    raise exception 'ese lab ya fue fusionado dentro de otro';
  end if;
  if exists (select 1 from labs where id = p_canonical and merged_into_id is not null) then
    raise exception 'el lab destino esta fusionado dentro de otro: usa ese';
  end if;

  -- Se anota ANTES de mover: despues ya no se sabria cuales eran.
  select coalesce(jsonb_agg(m), '[]'::jsonb) into v_movidos
  from (
    select jsonb_build_object('roll_id', id, 'field', 'dev') as m
    from rolls where dev_lab_id = p_absorbed
    union all
    select jsonb_build_object('roll_id', id, 'field', 'scan')
    from rolls where scan_lab_id = p_absorbed
  ) t;

  update rolls set dev_lab_id  = p_canonical where dev_lab_id  = p_absorbed;
  update rolls set scan_lab_id = p_canonical where scan_lab_id = p_absorbed;

  -- Inactivo, no borrado: borrarlo pondria los rollos en null por la FK.
  update labs
     set active = false,
         merged_into_id = p_canonical
   where id = p_absorbed;

  insert into lab_merges (absorbed_lab_id, canonical_lab_id, moved, merged_by)
  values (p_absorbed, p_canonical, v_movidos, auth.uid())
  returning id into v_id;

  return v_id;
end;
$$;


ALTER FUNCTION "public"."admin_merge_labs"("p_absorbed" bigint, "p_canonical" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_set_month_challenge"("p_month" "date", "p_challenge_id" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_month date := pg_catalog.date_trunc('month', p_month)::date;
  v_kind text := app_private.challenge_kind(p_challenge_id);
begin
  if p_month is null or p_month <> v_month then
    raise exception 'not_month_start' using errcode = 'P1207';
  end if;
  if v_kind is null or v_kind not in ('monthly', 'dated') then
    raise exception 'unknown_challenge' using errcode = 'P1208';
  end if;
  if v_kind = 'dated'
     and app_private.challenge_fixed_month(p_challenge_id) <> pg_catalog.date_part('month', v_month)::integer then
    raise exception 'wrong_month' using errcode = 'P1209';
  end if;
  if v_month < pg_catalog.date_trunc('month', (now() - interval '14 hours') at time zone 'UTC')::date then
    raise exception 'month_closed' using errcode = 'P1210';
  end if;
  if v_month <= pg_catalog.date_trunc('month', (now() + interval '14 hours') at time zone 'UTC')::date
     and (exists (select 1 from public.challenge_months c where c.month = v_month)
          or exists (select 1 from public.challenge_enrollments e where e.month = v_month)) then
    raise exception 'month_started' using errcode = 'P1211';
  end if;
  insert into public.challenge_months (month, challenge_id, chosen_by)
  values (v_month, p_challenge_id, v_admin)
  on conflict (month) do update
    set challenge_id = excluded.challenge_id, chosen_by = excluded.chosen_by, chosen_at = now();
end;
$$;


ALTER FUNCTION "public"."admin_set_month_challenge"("p_month" "date", "p_challenge_id" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."admin_set_month_challenge"("p_month" "date", "p_challenge_id" "text") IS 'Admin: set the monthly challenge of a month that has not started (or the first choice of the current one).';



CREATE OR REPLACE FUNCTION "public"."admin_set_period_challenge"("p_period" "text", "p_challenge_id" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_admin uuid := app_private.require_admin();
  v_kind text := app_private.challenge_period_kind(p_period);
begin
  if v_kind is null then
    raise exception 'not_period' using errcode = 'P1213';
  end if;
  if app_private.challenge_kind(p_challenge_id) is distinct from v_kind then
    raise exception 'wrong_kind' using errcode = 'P1214';
  end if;
  if app_private.challenge_period_end(p_period)
     <= ((now() - interval '14 hours') at time zone 'UTC')::date then
    raise exception 'period_closed' using errcode = 'P1215';
  end if;
  if exists (select 1 from public.challenge_period_enrollments e where e.period = p_period) then
    raise exception 'period_started' using errcode = 'P1216';
  end if;
  insert into public.challenge_periods (period, challenge_id, chosen_by)
  values (p_period, p_challenge_id, v_admin)
  on conflict (period) do update
    set challenge_id = excluded.challenge_id, chosen_by = excluded.chosen_by, chosen_at = now();
end;
$$;


ALTER FUNCTION "public"."admin_set_period_challenge"("p_period" "text", "p_challenge_id" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."admin_set_period_challenge"("p_period" "text", "p_challenge_id" "text") IS 'Admin: set the challenge of a season or a year that has not ended, while nobody signed up to it.';



CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "user_id" "uuid" NOT NULL,
    "email" "text" NOT NULL,
    "display_name" "text" NOT NULL,
    "status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "approved_at" timestamp with time zone,
    "approved_by" "uuid",
    "rejected_at" timestamp with time zone,
    "rejected_by" "uuid",
    "fcm_token" "text",
    "fcm_platform" "text",
    "fcm_token_updated_at" timestamp with time zone,
    "last_mobile_version" "text",
    "last_mobile_seen_at" timestamp with time zone,
    "last_terms_accepted_version" "text",
    "last_terms_accepted_at" timestamp with time zone,
    "notification_prefs" "jsonb" DEFAULT '{"legal_updates": true, "account_status": true, "roll_reminders": true}'::"jsonb",
    "timezone" "text",
    CONSTRAINT "profiles_display_name_check" CHECK ((("char_length"("btrim"("display_name")) >= 3) AND ("char_length"("btrim"("display_name")) <= 20))),
    CONSTRAINT "profiles_display_name_check1" CHECK (("display_name" = "btrim"("display_name"))),
    CONSTRAINT "profiles_fcm_platform_check" CHECK (("fcm_platform" = ANY (ARRAY['ios'::"text", 'android'::"text"]))),
    CONSTRAINT "profiles_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


COMMENT ON COLUMN "public"."profiles"."status" IS 'User status: pending|approved|rejected. Default: approved (changed 2026-05-26 for TestFlight public launch). Admin can manually set to rejected for suspensions via admin_set_profile_status RPC.';



COMMENT ON COLUMN "public"."profiles"."fcm_token" IS 'Firebase Cloud Messaging token. Used by send-push-notif Edge Function. Updated on app launch and on token refresh.';



COMMENT ON COLUMN "public"."profiles"."notification_prefs" IS 'Notification preferences per user. Schema: {account_status, roll_reminders, legal_updates}: bool. Default opt-in. legal_updates always sent if fcm_token present (compliance).';



COMMENT ON COLUMN "public"."profiles"."timezone" IS 'Zona IANA reportada por la app en cada apertura (ej. America/Monterrey). NUNCA un desfase: el horario de verano lo rompería dos veces al año.';



CREATE OR REPLACE FUNCTION "public"."admin_set_profile_status"("p_target_user_id" "uuid", "p_status" "text") RETURNS "public"."profiles"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
                                                                                                                                  declare
                                                                                                                                    actor_id uuid := auth.uid();
                                                                                                                                      updated_profile profiles;
                                                                                                                                      begin
                                                                                                                                        if not app_is_admin(actor_id) then
                                                                                                                                            raise exception 'admin required';
                                                                                                                                              end if;

                                                                                                                                                if p_status not in ('approved', 'rejected') then
                                                                                                                                                    raise exception 'invalid status';
                                                                                                                                                      end if;

                                                                                                                                                        update profiles
                                                                                                                                                          set
                                                                                                                                                              status = p_status,
                                                                                                                                                                  approved_at = case when p_status = 'approved' then now() else null end,
                                                                                                                                                                      approved_by = case when p_status = 'approved' then actor_id else null end,
                                                                                                                                                                          rejected_at = case when p_status = 'rejected' then now() else null end,
                                                                                                                                                                              rejected_by = case when p_status = 'rejected' then actor_id else null end
                                                                                                                                                                                where user_id = p_target_user_id
                                                                                                                                                                                  returning * into updated_profile;

                                                                                                                                                                                    if not found then
                                                                                                                                                                                        raise exception 'profile not found';
                                                                                                                                                                                          end if;

                                                                                                                                                                                            return updated_profile;
                                                                                                                                                                                            end;
                                                                                                                                                                                            $$;


ALTER FUNCTION "public"."admin_set_profile_status"("p_target_user_id" "uuid", "p_status" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_undo_lab_merge"("p_merge_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_fusion lab_merges%rowtype;
begin
  if not public.app_is_admin(auth.uid()) then
    raise exception 'admin only';
  end if;

  select * into v_fusion from lab_merges where id = p_merge_id;
  if not found then raise exception 'esa fusion no existe'; end if;
  if v_fusion.undone_at is not null then raise exception 'esa fusion ya se deshizo'; end if;

  -- Solo se devuelven los rollos que SIGUEN apuntando al lab bueno en ese
  -- campo. Si alguien cambio el lab de su rollo despues de la fusion, esa
  -- decision es suya y deshacer no la pisa.
  update rolls r
     set dev_lab_id = v_fusion.absorbed_lab_id
    from jsonb_array_elements(v_fusion.moved) e
   where (e->>'field') = 'dev'
     and r.id = (e->>'roll_id')::bigint
     and r.dev_lab_id = v_fusion.canonical_lab_id;

  update rolls r
     set scan_lab_id = v_fusion.absorbed_lab_id
    from jsonb_array_elements(v_fusion.moved) e
   where (e->>'field') = 'scan'
     and r.id = (e->>'roll_id')::bigint
     and r.scan_lab_id = v_fusion.canonical_lab_id;

  update labs
     set active = true,
         merged_into_id = null
   where id = v_fusion.absorbed_lab_id;

  update lab_merges
     set undone_at = now(), undone_by = auth.uid()
   where id = p_merge_id;
end;
$$;


ALTER FUNCTION "public"."admin_undo_lab_merge"("p_merge_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_unmatched_cameras"() RETURNS TABLE("maker" "text", "model" "text", "cameras" bigint, "people" bigint, "suggestion_id" bigint)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.require_admin();
  return query
    with g as (
      select app_private.camera_text_key(c.maker, c.model) k,
             min(c.maker) maker, min(c.model) model,
             count(*) cameras, count(distinct c.owner_user_id) people
        from public.cameras c
       where c.camera_model_id is null
         and not exists (select 1 from app_private.camera_match_hidden h where h.camera_id = c.id)
       group by 1
    )
    select g.maker, g.model, g.cameras, g.people,
           app_private.camera_text_suggestion(g.maker, g.model)
      from g
     order by lower(coalesce(g.maker, '')), lower(coalesce(g.model, ''));
end;
$$;


ALTER FUNCTION "public"."admin_unmatched_cameras"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_unmatched_lenses"() RETURNS TABLE("maker" "text", "model" "text", "mount" "text", "focal_min" integer, "focal_max" integer, "max_aperture" numeric, "lenses" bigint, "people" bigint, "suggestion_id" bigint)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  perform app_private.require_admin();
  return query
    with g as (
      select app_private.lens_text_key(l.maker, l.model, l.mount) k,
             min(l.maker) maker, min(l.model) model, min(l.mount) mount,
             min(l.focal_min) focal_min, max(l.focal_max) focal_max, min(l.max_aperture) max_aperture,
             count(*) lenses, count(distinct l.owner_user_id) people
        from public.lenses l
       where l.lens_model_id is null
         and not exists (select 1 from app_private.lens_match_hidden h where h.lens_id = l.id)
       group by 1
    )
    select g.maker, g.model, g.mount, g.focal_min, g.focal_max, g.max_aperture, g.lenses, g.people,
           app_private.lens_text_suggestion(g.maker, g.model, g.mount, g.focal_min, g.focal_max, g.max_aperture)
      from g
     order by lower(coalesce(g.maker, '')), lower(coalesce(g.model, ''));
end;
$$;


ALTER FUNCTION "public"."admin_unmatched_lenses"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."app_is_admin"("p_user_id" "uuid" DEFAULT "auth"."uid"()) RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
                                                                                        select exists(
                                                                                            select 1
                                                                                                from user_roles ur
                                                                                                    where ur.user_id = p_user_id
                                                                                                          and ur.role = 'admin'
                                                                                                            );
                                                                                                            $$;


ALTER FUNCTION "public"."app_is_admin"("p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."app_is_founder"("p_user_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
                                                                                                              select exists(
                                                                                                                  select 1
                                                                                                                      from user_roles ur
                                                                                                                          where ur.user_id = p_user_id
                                                                                                                                and ur.is_founder = true
                                                                                                                                  );
                                                                                                                                  $$;


ALTER FUNCTION "public"."app_is_founder"("p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."archivar_fila_borrada"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_dueno uuid;
  v_fila  jsonb := to_jsonb(old);
begin
  -- El cierre de cuenta NO se archiva: quien pide borrarse tiene derecho a
  -- que no quede copia.
  if public.borrado_de_cuenta_en_curso() then
    return old;
  end if;

  -- El dueño solo si la tabla lo tiene; `labs` es compartida y no lo tiene.
  v_dueno := nullif(v_fila->>'owner_user_id', '')::uuid;

  insert into public.deleted_rows (tabla, fila_id, dueno, fila, borrado_por)
  values (tg_table_name, coalesce(v_fila->>'id', '?'), v_dueno, v_fila, auth.uid());

  return old;
end;
$$;


ALTER FUNCTION "public"."archivar_fila_borrada"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."before_user_created_username"("event" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare candidate text; required_name boolean; uid uuid; target app_private.username_claims%rowtype;
begin
  select require_username_for_signup into required_name from app_private.identity_policy where singleton;
  if required_name is null then raise exception 'Identity policy unavailable'; end if;
  candidate := app_private.normalize_username(event->'user'->'user_metadata'->>'username');
  if (candidate is null or candidate='') and (not required_name
      or event->'user'->'app_metadata'->>'provider'='apple') then return '{}'::jsonb; end if;
  if not app_private.valid_username(candidate) then
    return jsonb_build_object('error',jsonb_build_object('http_code',400,'message','[username_invalid] Elige un nombre de usuario válido.'));
  end if;
  uid := (event->'user'->>'id')::uuid;
  select * into target from app_private.username_claims where username=candidate;
  if found and not coalesce((
    (target.state='held' and target.held_until<=clock_timestamp()) or
    (target.state='reserved' and target.reserved_for_user_id=uid)
  ),false) then
    return jsonb_build_object('error',jsonb_build_object('http_code',400,'message','[username_unavailable] Ese nombre de usuario no está disponible.'));
  end if;
  return '{}'::jsonb;
end $$;


ALTER FUNCTION "public"."before_user_created_username"("event" "jsonb") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."before_user_created_username"("event" "jsonb") IS 'Read-only preflight; Auth trigger and PK remain the transactional authority.';



CREATE OR REPLACE FUNCTION "public"."borrado_de_cuenta_en_curso"() RETURNS boolean
    LANGUAGE "sql" STABLE
    AS $$
  select coalesce(current_setting('app.borrando_cuenta', true), '') = 'si';
$$;


ALTER FUNCTION "public"."borrado_de_cuenta_en_curso"() OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."admin_actions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "action_type" "text" NOT NULL,
    "target_user_id" "uuid" NOT NULL,
    "created_by" "uuid" NOT NULL,
    "status" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "resolved_at" timestamp with time zone,
    "resolved_reason" "text",
    "request_reason" "text",
    "expires_at" timestamp with time zone,
    CONSTRAINT "admin_actions_action_type_check" CHECK (("action_type" = ANY (ARRAY['promote_to_admin'::"text", 'demote_from_admin'::"text"]))),
    CONSTRAINT "admin_actions_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'executed'::"text", 'cancelled'::"text"])))
);


ALTER TABLE "public"."admin_actions" OWNER TO "postgres";


COMMENT ON COLUMN "public"."admin_actions"."request_reason" IS 'Por qué se propuso el cambio. Lo escribe quien propone; complementa a resolved_reason, que lo escribe el sistema al resolver.';



COMMENT ON COLUMN "public"."admin_actions"."expires_at" IS 'A partir de aquí la propuesta ya no se puede votar y se auto-cancela. NULL = sin caducidad (filas anteriores a esta migración).';



CREATE OR REPLACE FUNCTION "public"."cancel_admin_action"("p_action_id" "uuid", "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."admin_actions"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  actor_id uuid := auth.uid();
  action_row public.admin_actions;
  actor_is_requester boolean;
begin
  if not public.app_is_admin(actor_id) then
    raise exception 'admin required';
  end if;

  select *
  into action_row
  from public.admin_actions
  where id = p_action_id;

  if not found then
    raise exception 'admin action not found';
  end if;

  -- Idempotente: si ya se resolvió (ejecutada, rechazada o cancelada), se
  -- devuelve tal cual. Cancelar dos veces no es un error.
  if action_row.status <> 'pending' then
    return action_row;
  end if;

  actor_is_requester := action_row.created_by = actor_id;

  if not actor_is_requester and not public.app_is_founder(actor_id) then
    raise exception 'only the requester or the founder can cancel';
  end if;

  update public.admin_actions
  set
    status = 'cancelled',
    resolved_at = now(),
    resolved_reason = coalesce(
      nullif(btrim(coalesce(p_reason, '')), ''),
      case when actor_is_requester
        then 'Cancelled by requester'
        else 'Cancelled by founder'
      end
    )
  where id = p_action_id
  returning * into action_row;

  return action_row;
end;
$$;


ALTER FUNCTION "public"."cancel_admin_action"("p_action_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."cast_admin_action_vote"("p_action_id" "uuid", "p_decision" "text") RETURNS "public"."admin_actions"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  actor_id uuid := auth.uid();
  action_row public.admin_actions;
  target_is_founder boolean;
  eligible_admin_count integer;
  approved_vote_count integer;
  has_rejection boolean;
  first_approval_at timestamptz;
begin
  if not public.app_is_admin(actor_id) then
    raise exception 'admin required';
  end if;

  if p_decision not in ('approved', 'rejected') then
    raise exception 'invalid decision';
  end if;

  select *
  into action_row
  from public.admin_actions
  where id = p_action_id;

  if not found then
    raise exception 'admin action not found';
  end if;

  if action_row.status <> 'pending' then
    return action_row;
  end if;

  -- Caducidad: una propuesta vencida no se vota, se auto-cancela.
  if action_row.expires_at is not null and now() > action_row.expires_at then
    update public.admin_actions
    set
      status = 'cancelled',
      resolved_at = now(),
      resolved_reason = 'Expired without unanimous approval'
    where id = p_action_id
    returning * into action_row;
    return action_row;
  end if;

  if action_row.target_user_id = actor_id then
    raise exception 'target user cannot vote on own role change';
  end if;

  target_is_founder := public.app_is_founder(action_row.target_user_id);
  if action_row.action_type = 'demote_from_admin' and target_is_founder then
    update public.admin_actions
    set
      status = 'rejected',
      resolved_at = now(),
      resolved_reason = 'Founder admin cannot be demoted'
    where id = p_action_id
    returning * into action_row;
    return action_row;
  end if;

  -- El `decided_at` solo se refresca si el voto cambia de sentido. Si no,
  -- confirmar reiniciaría el enfriamiento y nunca se cumpliría.
  insert into public.admin_action_approvals (action_id, admin_user_id, decision)
  values (p_action_id, actor_id, p_decision)
  on conflict (action_id, admin_user_id)
  do update set
    decision = excluded.decision,
    decided_at = case
      when public.admin_action_approvals.decision = excluded.decision
        then public.admin_action_approvals.decided_at
      else now()
    end;

  select exists(
    select 1
    from public.admin_action_approvals aaa
    where aaa.action_id = p_action_id
      and aaa.decision = 'rejected'
  ) into has_rejection;

  if has_rejection then
    update public.admin_actions
    set
      status = 'rejected',
      resolved_at = now(),
      resolved_reason = 'Rejected by admin vote'
    where id = p_action_id
    returning * into action_row;
    return action_row;
  end if;

  select count(*)
  into eligible_admin_count
  from public.user_roles ur
  where ur.role = 'admin'
    and ur.user_id <> action_row.target_user_id;

  select count(*)
  into approved_vote_count
  from public.admin_action_approvals aaa
  where aaa.action_id = p_action_id
    and aaa.decision = 'approved';

  if approved_vote_count < eligible_admin_count then
    return action_row;
  end if;

  -- ▼ NUEVO: enfriamiento cuando la unanimidad la firma una sola persona.
  --
  -- Solo al PROMOVER. Degradar es inmediato a propósito: revocar acceso
  -- deprisa es una propiedad deseable, retrasarlo sería el error contrario.
  if eligible_admin_count = 1 and action_row.action_type = 'promote_to_admin' then
    select min(aaa.decided_at)
    into first_approval_at
    from public.admin_action_approvals aaa
    where aaa.action_id = p_action_id
      and aaa.decision = 'approved';

    if first_approval_at is null
       or now() < first_approval_at + interval '24 hours' then
      -- Queda aprobada pero sin ejecutar. Vuelve a llamarse a esta función
      -- pasadas las 24 h para confirmar.
      return action_row;
    end if;
  end if;
  -- ▲ NUEVO

  if action_row.action_type = 'promote_to_admin' then
    insert into public.user_roles (user_id, role, is_founder, granted_by)
    values (action_row.target_user_id, 'admin', false, actor_id)
    on conflict (user_id)
    do update set role = 'admin', granted_by = actor_id;
  elsif action_row.action_type = 'demote_from_admin' then
    update public.user_roles
    set role = 'user', granted_by = actor_id
    where user_id = action_row.target_user_id
      and is_founder = false;
  end if;

  update public.admin_actions
  set
    status = 'executed',
    resolved_at = now(),
    resolved_reason = case
      when eligible_admin_count = 1 then 'Approved by sole admin after cooling-off'
      else 'Unanimous approval reached'
    end
  where id = p_action_id
  returning * into action_row;

  return action_row;
end;
$$;


ALTER FUNCTION "public"."cast_admin_action_vote"("p_action_id" "uuid", "p_decision" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."catalog_manufacturers"("p_kind" "text") RETURNS SETOF "public"."manufacturers"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
begin
  if p_kind is null or p_kind not in ('film', 'camera', 'lens') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  return query
  select m.* from public.manufacturers m
   where (m.status in ('pending', 'rejected') and m.created_by = (select auth.uid()))
      or (m.status = 'approved' and p_kind = 'film'
          and exists (select 1 from public.film_stocks f
                       where f.manufacturer_id = m.id and f.status = 'approved'))
      or (m.status = 'approved' and p_kind = 'camera'
          and exists (select 1 from public.camera_models c
                       where c.manufacturer_id = m.id and c.status = 'approved'))
      or (m.status = 'approved' and p_kind = 'lens'
          and exists (select 1 from public.lens_models l
                       where l.manufacturer_id = m.id and l.status = 'approved'))
   order by m.name;
end;
$$;


ALTER FUNCTION "public"."catalog_manufacturers"("p_kind" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."clear_push_token"() RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  update public.profiles
     set fcm_token = null, fcm_platform = null, fcm_token_updated_at = now()
   where user_id = v_uid;
end;
$$;


ALTER FUNCTION "public"."clear_push_token"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."costs_summary"("p_currency" "text", "p_year" integer) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if p_currency is null
     or not exists (select 1 from public.currencies c where c.code = p_currency)
     or (p_year is not null and (p_year < 1900 or p_year > 9999)) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  with o as (
    select e.* from public.expense_origins e
    where e.owner_user_id = v_uid
      and e.currency = p_currency
      and (p_year is null or extract(year from e.paid_on)::integer = p_year)
  ),
  evolution as (
    select coalesce(jsonb_agg(jsonb_build_object('period', g.period, 'amount_minor', coalesce(s.amount, 0))
                              order by g.period), '[]'::jsonb) as j
    from (
      select generate_series(1, 12) as period where p_year is not null
      union
      select extract(year from paid_on)::integer from o where p_year is null and paid_on is not null
    ) g
    left join (
      select case when p_year is null then extract(year from paid_on)::integer
                  else extract(month from paid_on)::integer end as period,
             sum(amount_minor)::bigint as amount
      from o where paid_on is not null
      group by 1
    ) s on s.period = g.period
  ),
  breakdown as (
    select jsonb_agg(jsonb_build_object('category', k.category, 'amount_minor', coalesce(s.amount, 0))
                     order by k.ord) as j
    from unnest(array['film', 'dev_scan', 'dev', 'scan', 'camera', 'lens']) with ordinality as k(category, ord)
    left join (select category, sum(amount_minor)::bigint as amount from o group by category) s
      on s.category = k.category
  ),
  -- Las compras en 0 (regalos) no entran al precio medio.
  film_avg as (
    select jsonb_build_object(
             'avg_minor', case when sum(quantity) > 0
                               then round(sum(amount_minor)::numeric / sum(quantity))::bigint end,
             'units', coalesce(sum(quantity), 0)::bigint) as j
    from o where category = 'film' and unit_price_minor > 0
  ),
  -- Rollos terminados del periodo según su fecha de término; cuentan los que
  -- tienen film y lab conocidos, todo en esta moneda.
  finished as (
    select r.id from public.rolls r
    where r.owner_user_id = v_uid
      and r.status in ('Developed', 'Archived')
      and (p_year is null or extract(year from r.finished)::integer = p_year)
  ),
  roll_cost as (
    select f.id,
           fo.unit_price_minor as film_minor,
           lab.amount as lab_minor,
           fo.unit_price_minor is not null and fo.currency = p_currency
             and lab.other_currency = 0
             and (lab.dev_scan > 0 or (lab.dev > 0 and lab.scan > 0)) as complete
    from finished f
    left join public.roll_film_origin fo on fo.roll_id = f.id
    cross join lateral (
      select coalesce(sum(c.amount_minor), 0)::bigint as amount,
             count(*) filter (where c.currency <> p_currency) as other_currency,
             count(*) filter (where c.kind = 'dev_scan') as dev_scan,
             count(*) filter (where c.kind = 'dev') as dev,
             count(*) filter (where c.kind = 'scan') as scan
      from public.lab_charges c
      where c.roll_id = f.id and c.voided_at is null
    ) lab
  ),
  roll_avg as (
    select jsonb_build_object(
             'avg_minor', case when count(*) filter (where complete) > 0
                               then round(sum(film_minor + lab_minor) filter (where complete)::numeric
                                          / count(*) filter (where complete))::bigint end,
             'rolls_counted', count(*) filter (where complete),
             'rolls_finished', count(*),
             'rolls_without_finish', (select count(*) from public.rolls r
                                      where r.owner_user_id = v_uid
                                        and r.status in ('Developed', 'Archived')
                                        and r.finished is null)) as j
    from roll_cost
  ),
  -- Foto de hoy, sin periodo.
  inventory as (
    select jsonb_build_object(
             'value_minor', coalesce(sum(p.unit_price_minor) filter (where p.currency = p_currency), 0)::bigint,
             'units_priced', count(*) filter (where p.currency = p_currency),
             'units_unpriced', count(*) filter (where p.unit_price_minor is null)) as j
    from public.film_units u
    left join public.film_purchases p on p.id = u.purchase_id
    where u.owner_user_id = v_uid and u.status = 'available'
  ),
  film_details as (
    select coalesce(jsonb_agg(jsonb_build_object('film_stock_id', film_stock_id, 'format', format,
                                                 'amount_minor', amount, 'units', units)
                              order by amount desc, film_stock_id, format), '[]'::jsonb) as j
    from (select film_stock_id, format, sum(amount_minor)::bigint as amount, sum(quantity)::bigint as units
          from o where category = 'film'
          group by film_stock_id, format) t
  ),
  lab_details as (
    select coalesce(jsonb_agg(jsonb_build_object('lab_id', lab_id, 'dev_scan_minor', ds, 'dev_minor', d,
                                                 'scan_minor', s, 'amount_minor', ds + d + s)
                              order by ds + d + s desc, lab_id nulls last), '[]'::jsonb) as j
    from (select lab_id,
                 coalesce(sum(amount_minor) filter (where category = 'dev_scan'), 0)::bigint as ds,
                 coalesce(sum(amount_minor) filter (where category = 'dev'), 0)::bigint as d,
                 coalesce(sum(amount_minor) filter (where category = 'scan'), 0)::bigint as s
          from o where category in ('dev_scan', 'dev', 'scan')
          group by lab_id) t
  ),
  -- Lo que no tiene precio no tiene moneda: se cuenta sin filtrarla.
  coverage as (
    select jsonb_build_object(
             'film_units_unpriced', (select coalesce(sum(p.quantity), 0)::bigint from public.film_purchases p
                                     where p.owner_user_id = v_uid and p.voided_at is null
                                       and p.unit_price_minor is null
                                       and (p_year is null or extract(year from p.purchased_on)::integer = p_year)),
             'equipment_unpriced',
               (select count(*) from public.equipment_purchases e
                where e.owner_user_id = v_uid and e.voided_at is null
                  and e.amount_minor is null
                  and (p_year is null or extract(year from e.purchased_on)::integer = p_year))
               -- En Todo cuentan también las cámaras y lentes sin ninguna
               -- compra activa: no tienen fecha, así que un año no las ve.
               + case when p_year is null then
                   (select count(*) from public.cameras c
                    where c.owner_user_id = v_uid
                      and not exists (select 1 from public.equipment_purchases e
                                      where e.kind = 'camera' and e.source_item_id = c.id
                                        and e.voided_at is null))
                   + (select count(*) from public.lenses l
                      where l.owner_user_id = v_uid
                        and not exists (select 1 from public.equipment_purchases e
                                        where e.kind = 'lens' and e.source_item_id = l.id
                                          and e.voided_at is null))
                 else 0 end) as j
  )
  select jsonb_build_object(
           'currency', p_currency,
           'year', p_year,
           'total_minor', (select coalesce(sum(amount_minor), 0)::bigint from o),
           'undated_minor', (select coalesce(sum(amount_minor), 0)::bigint from o where paid_on is null),
           'evolution', (select j from evolution),
           'breakdown', (select j from breakdown),
           'film_avg', (select j from film_avg),
           'roll_avg', (select j from roll_avg),
           'inventory', (select j from inventory),
           'film_details', (select j from film_details),
           'lab_details', (select j from lab_details),
           'coverage', (select j from coverage))
    into v_result;
  return v_result;
end;
$$;


ALTER FUNCTION "public"."costs_summary"("p_currency" "text", "p_year" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_my_account"() RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth'
    AS $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;

  -- Candado del founder: es la única cuenta irreemplazable del proyecto
  -- (is_founder es exclusivo del dueño) y perderla no tiene vuelta atrás.
  -- App Review nunca lo toca: los revisores usan su propia cuenta de prueba.
  if exists (
    select 1 from public.user_roles
    where user_id = uid and is_founder
  ) then
    raise exception 'founder account cannot be self-deleted';
  end if;

  -- Esto es un borrado masivo LEGÍTIMO, y además no debe dejar copia en la
  -- papelera. La bandera dice las dos cosas de una vez.
  perform set_config('app.borrando_cuenta', 'si', true);

  delete from auth.users where id = uid;
end;
$$;


ALTER FUNCTION "public"."delete_my_account"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ensure_film_stock"("p_manufacturer" "text", "p_name" "text", "p_iso" integer DEFAULT NULL::integer, "p_type" "text" DEFAULT NULL::"text") RETURNS bigint
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  v_maker text := coalesce(
    (select m.name from public.manufacturers m
      where m.status = 'approved'
        and app_private.manufacturer_key(m.name) = app_private.manufacturer_key(p_manufacturer)),
    btrim(coalesce(p_manufacturer, '')));
  v_key text := app_private.film_stock_key(v_maker, p_name);
  v_id bigint;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = 'P1101';
  end if;
  if v_key = '' or app_private.manufacturer_key(v_maker) = '' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  -- Waits for a review of this name in progress, so it finds the approved
  -- film instead of leaving a private copy beside it.
  perform pg_advisory_xact_lock(hashtextextended('film_stock:' || v_key, 0));
  for i in 1..2 loop
    select s.id into v_id from public.film_stocks s
     where s.status = 'approved'
       and app_private.film_stock_key(s.manufacturer, s.name) = v_key;
    if found then return v_id; end if;
    select s.id into v_id from public.film_stocks s
     where s.created_by = auth.uid() and s.status in ('pending', 'rejected')
       and app_private.film_stock_key(s.manufacturer, s.name) = v_key;
    if found then return v_id; end if;
    begin
      insert into public.film_stocks (manufacturer, name, iso, type, in_catalog)
      values (v_maker, btrim(coalesce(p_name, '')), p_iso, p_type, false)
      returning id into v_id;
      return v_id;
    exception when unique_violation then
      -- Another request made it first: read it again.
      null;
    end;
  end loop;
  raise exception 'stock_conflict' using errcode = 'P1104';
end;
$$;


ALTER FUNCTION "public"."ensure_film_stock"("p_manufacturer" "text", "p_name" "text", "p_iso" integer, "p_type" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."equipment_cost_set"("p_command_id" "uuid", "p_kind" "text", "p_item_id" bigint, "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_purchased_on" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.costs_writer();
  v_request jsonb := jsonb_build_object(
    'kind', p_kind, 'item_id', p_item_id, 'expected_version', p_expected_version,
    'amount_minor', p_amount_minor, 'currency', p_currency, 'purchased_on', p_purchased_on);
  v_replay jsonb;
  v_purchase public.equipment_purchases%rowtype;
  v_clear boolean := p_amount_minor is null and p_currency is null and p_purchased_on is null;
  v_result jsonb;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'equipment_cost_set', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  if p_kind is null or p_kind not in ('camera', 'lens') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  if p_kind = 'camera' then
    perform 1 from public.cameras where id = p_item_id and owner_user_id = v_user for update;
  else
    perform 1 from public.lenses where id = p_item_id and owner_user_id = v_user for update;
  end if;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  perform app_private.check_purchase_fields(p_amount_minor, p_currency, p_purchased_on);

  select * into v_purchase from public.equipment_purchases
  where voided_at is null and kind = p_kind and source_item_id = p_item_id
  for update;
  if (v_purchase.id is null) <> (p_expected_version is null)
     or v_purchase.version is distinct from p_expected_version then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  if v_clear and v_purchase.id is null then
    v_result := jsonb_build_object('id', null, 'version', null, 'active', false);
  elsif v_clear then
    update public.equipment_purchases
       set voided_at = now(), version = app_private.next_equipment_version(p_kind, p_item_id)
     where id = v_purchase.id
    returning * into v_purchase;
    v_result := jsonb_build_object('id', v_purchase.id, 'version', v_purchase.version, 'active', false);
  elsif v_purchase.id is null then
    insert into public.equipment_purchases (owner_user_id, kind, camera_id, lens_id, source_item_id,
                                            amount_minor, currency, purchased_on, version)
    values (v_user, p_kind,
            case when p_kind = 'camera' then p_item_id end,
            case when p_kind = 'lens' then p_item_id end,
            p_item_id, p_amount_minor, p_currency, p_purchased_on,
            app_private.next_equipment_version(p_kind, p_item_id))
    returning * into v_purchase;
    v_result := jsonb_build_object('id', v_purchase.id, 'version', v_purchase.version, 'active', true);
  else
    update public.equipment_purchases
       set amount_minor = p_amount_minor, currency = p_currency, purchased_on = p_purchased_on,
           version = app_private.next_equipment_version(p_kind, p_item_id)
     where id = v_purchase.id
    returning * into v_purchase;
    v_result := jsonb_build_object('id', v_purchase.id, 'version', v_purchase.version, 'active', true);
  end if;

  return app_private.command_record(v_user, p_command_id, 'equipment_cost_set', v_request, v_result);
end;
$$;


ALTER FUNCTION "public"."equipment_cost_set"("p_command_id" "uuid", "p_kind" "text", "p_item_id" bigint, "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_purchased_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."expense_restore"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.costs_writer();
  v_request jsonb := jsonb_build_object(
    'source', p_source, 'id', p_id, 'expected_version', p_expected_version);
  v_replay jsonb;
  v_film public.film_purchases%rowtype;
  v_lab public.lab_charges%rowtype;
  v_gear public.equipment_purchases%rowtype;
  v_voided_at timestamptz;
  v_version integer;
  v_taken boolean;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'expense_restore', v_request);
  if v_replay is not null then
    return v_replay;
  end if;
  if p_source is null or p_source not in ('film_roll', 'lab', 'equipment') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  if p_source = 'film_roll' then
    select * into v_film from public.film_purchases
    where id = p_id and owner_user_id = v_user and origin = 'roll' for update;
    v_voided_at := v_film.voided_at;
    v_version := v_film.version;
  elsif p_source = 'lab' then
    select * into v_lab from public.lab_charges
    where id = p_id and owner_user_id = v_user for update;
    v_voided_at := v_lab.voided_at;
    v_version := v_lab.version;
  else
    select * into v_gear from public.equipment_purchases
    where id = p_id and owner_user_id = v_user for update;
    v_voided_at := v_gear.voided_at;
    v_version := v_gear.version;
  end if;
  if v_version is null then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_voided_at is null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  if v_version is distinct from p_expected_version then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  if p_source = 'film_roll' then
    v_taken := exists (select 1 from public.film_purchases p
                       where p.origin = 'roll' and p.source_roll_id = v_film.source_roll_id
                         and p.voided_at is null)
            or exists (select 1 from public.film_units u where u.roll_id = v_film.source_roll_id);
  elsif p_source = 'lab' then
    v_taken := exists (select 1 from public.lab_charges c
                       where c.source_roll_id = v_lab.source_roll_id and c.voided_at is null
                         and (c.kind = v_lab.kind or c.kind = 'dev_scan' or v_lab.kind = 'dev_scan'));
  else
    v_taken := exists (select 1 from public.equipment_purchases e
                       where e.kind = v_gear.kind and e.source_item_id = v_gear.source_item_id
                         and e.voided_at is null);
  end if;
  if v_taken then
    raise exception 'already_replaced' using errcode = 'P1111';
  end if;

  if p_source = 'film_roll' then
    update public.film_purchases
       set voided_at = null, version = app_private.next_roll_purchase_version(v_film.source_roll_id)
     where id = p_id returning version into v_version;
  elsif p_source = 'lab' then
    update public.lab_charges set voided_at = null, version = version + 1
    where id = p_id returning version into v_version;
  else
    update public.equipment_purchases
       set voided_at = null, version = app_private.next_equipment_version(v_gear.kind, v_gear.source_item_id)
     where id = p_id returning version into v_version;
  end if;

  return app_private.command_record(v_user, p_command_id, 'expense_restore', v_request,
    jsonb_build_object('id', p_id, 'version', v_version, 'active', true));
end;
$$;


ALTER FUNCTION "public"."expense_restore"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."expense_update"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_paid_on" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.costs_writer();
  v_request jsonb := jsonb_build_object(
    'source', p_source, 'id', p_id, 'expected_version', p_expected_version,
    'amount_minor', p_amount_minor, 'currency', p_currency, 'paid_on', p_paid_on);
  v_replay jsonb;
  v_voided_at timestamptz;
  v_version integer;
  v_kind text;
  v_origin bigint;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'expense_update', v_request);
  if v_replay is not null then
    return v_replay;
  end if;
  if p_source is null or p_source not in ('film_roll', 'lab', 'equipment') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  if p_source = 'film_roll' then
    select voided_at, version, source_roll_id into v_voided_at, v_version, v_origin
    from public.film_purchases
    where id = p_id and owner_user_id = v_user and origin = 'roll' for update;
  elsif p_source = 'lab' then
    select voided_at, version into v_voided_at, v_version from public.lab_charges
    where id = p_id and owner_user_id = v_user for update;
  else
    select voided_at, version, kind, source_item_id into v_voided_at, v_version, v_kind, v_origin
    from public.equipment_purchases
    where id = p_id and owner_user_id = v_user for update;
  end if;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  -- Corregir no anula: quitar todo es expense_void. Un cargo de lab siempre
  -- lleva importe.
  if v_voided_at is not null
     or (p_amount_minor is null and p_currency is null and p_paid_on is null)
     or (p_source = 'lab' and p_amount_minor is null) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  perform app_private.check_purchase_fields(p_amount_minor, p_currency, p_paid_on);
  if v_version is distinct from p_expected_version then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  if p_source = 'film_roll' then
    update public.film_purchases
       set unit_price_minor = p_amount_minor, currency = p_currency, purchased_on = p_paid_on,
           version = app_private.next_roll_purchase_version(v_origin)
     where id = p_id
    returning version into v_version;
  elsif p_source = 'lab' then
    update public.lab_charges
       set amount_minor = p_amount_minor, currency = p_currency,
           charged_on = p_paid_on, version = version + 1
     where id = p_id
    returning version into v_version;
  else
    update public.equipment_purchases
       set amount_minor = p_amount_minor, currency = p_currency, purchased_on = p_paid_on,
           version = app_private.next_equipment_version(v_kind, v_origin)
     where id = p_id
    returning version into v_version;
  end if;

  return app_private.command_record(v_user, p_command_id, 'expense_update', v_request,
    jsonb_build_object('id', p_id, 'version', v_version, 'active', true));
end;
$$;


ALTER FUNCTION "public"."expense_update"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_paid_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."expense_void"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.costs_writer();
  v_request jsonb := jsonb_build_object(
    'source', p_source, 'id', p_id, 'expected_version', p_expected_version);
  v_replay jsonb;
  v_voided_at timestamptz;
  v_version integer;
  v_kind text;
  v_origin bigint;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'expense_void', v_request);
  if v_replay is not null then
    return v_replay;
  end if;
  if p_source is null or p_source not in ('film_roll', 'lab', 'equipment') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  if p_source = 'film_roll' then
    select voided_at, version, source_roll_id into v_voided_at, v_version, v_origin
    from public.film_purchases
    where id = p_id and owner_user_id = v_user and origin = 'roll' for update;
  elsif p_source = 'lab' then
    select voided_at, version into v_voided_at, v_version from public.lab_charges
    where id = p_id and owner_user_id = v_user for update;
  else
    select voided_at, version, kind, source_item_id into v_voided_at, v_version, v_kind, v_origin
    from public.equipment_purchases
    where id = p_id and owner_user_id = v_user for update;
  end if;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_voided_at is not null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  if v_version is distinct from p_expected_version then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  if p_source = 'film_roll' then
    update public.film_purchases
       set voided_at = now(), version = app_private.next_roll_purchase_version(v_origin)
     where id = p_id returning version into v_version;
  elsif p_source = 'lab' then
    update public.lab_charges set voided_at = now(), version = version + 1
    where id = p_id returning version into v_version;
  else
    update public.equipment_purchases
       set voided_at = now(), version = app_private.next_equipment_version(v_kind, v_origin)
     where id = p_id returning version into v_version;
  end if;

  return app_private.command_record(v_user, p_command_id, 'expense_void', v_request,
    jsonb_build_object('id', p_id, 'version', v_version, 'active', false));
end;
$$;


ALTER FUNCTION "public"."expense_void"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."exposure_set_country"("p_id" "uuid", "p_lat" double precision, "p_lng" double precision, "p_country" "text") RETURNS boolean
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $_$
begin
  if p_country is null or p_country !~ '^[A-Z]{2}$' then
    return false;
  end if;
  update public.roll_exposures
     set location_country_code = p_country
   where id = p_id
     and location_lat = p_lat
     and location_lng = p_lng
     and location_country_code is null;
  return found;
end
$_$;


ALTER FUNCTION "public"."exposure_set_country"("p_id" "uuid", "p_lat" double precision, "p_lng" double precision, "p_country" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."exposure_set_country"("p_id" "uuid", "p_lat" double precision, "p_lng" double precision, "p_country" "text") IS 'Fills the country of one of the caller''s frames, if empty and the point has not moved. RLS decides whose frames.';



CREATE OR REPLACE FUNCTION "public"."film_cost_set"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.costs_writer();
  v_request jsonb := jsonb_build_object(
    'roll_id', p_roll_id, 'expected_version', p_expected_version,
    'unit_price_minor', p_unit_price_minor, 'currency', p_currency,
    'purchased_on', p_purchased_on);
  v_replay jsonb;
  v_roll public.rolls%rowtype;
  v_purchase public.film_purchases%rowtype;
  v_clear boolean := p_unit_price_minor is null and p_currency is null and p_purchased_on is null;
  v_result jsonb;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'film_cost_set', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  select * into v_roll from public.rolls
  where id = p_roll_id and owner_user_id = v_user
  for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if exists (select 1 from public.film_units u where u.roll_id = p_roll_id) then
    raise exception 'managed_by_inventory' using errcode = 'P1110';
  end if;
  perform app_private.check_purchase_fields(p_unit_price_minor, p_currency, p_purchased_on);

  select * into v_purchase from public.film_purchases
  where source_roll_id = p_roll_id and origin = 'roll' and voided_at is null
  for update;
  if (v_purchase.id is null) <> (p_expected_version is null)
     or v_purchase.version is distinct from p_expected_version then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  if v_clear and v_purchase.id is null then
    v_result := jsonb_build_object('id', null, 'version', null, 'active', false);
  elsif v_clear then
    update public.film_purchases
       set voided_at = now(), version = app_private.next_roll_purchase_version(p_roll_id)
     where id = v_purchase.id
    returning * into v_purchase;
    v_result := jsonb_build_object('id', v_purchase.id, 'version', v_purchase.version, 'active', false);
  elsif v_purchase.id is null then
    insert into public.film_purchases (owner_user_id, film_stock_id, format, quantity,
                                       unit_price_minor, currency, purchased_on, origin, roll_id,
                                       source_roll_id, version)
    values (v_user, null, null, 1,
            p_unit_price_minor, p_currency, p_purchased_on, 'roll', p_roll_id,
            p_roll_id, app_private.next_roll_purchase_version(p_roll_id))
    returning * into v_purchase;
    v_result := jsonb_build_object('id', v_purchase.id, 'version', v_purchase.version, 'active', true);
  else
    update public.film_purchases
       set unit_price_minor = p_unit_price_minor, currency = p_currency,
           purchased_on = p_purchased_on, version = app_private.next_roll_purchase_version(p_roll_id)
     where id = v_purchase.id
    returning * into v_purchase;
    v_result := jsonb_build_object('id', v_purchase.id, 'version', v_purchase.version, 'active', true);
  end if;

  return app_private.command_record(v_user, p_command_id, 'film_cost_set', v_request, v_result);
end;
$$;


ALTER FUNCTION "public"."film_cost_set"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."frenar_borrado_masivo"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
declare
  n bigint;
  tope int := 5;
begin
  if public.borrado_de_cuenta_en_curso() then
    return null;
  end if;

  select count(*) into n from borradas;

  if n > tope then
    raise exception
      'FRENO DE SEGURIDAD: se intentaron borrar % filas de "%" en una sola '
      'sentencia (el tope es %). Nada legitimo de la app borra mas de una fila '
      'por sentencia. Si esto es intencional, hazlo por lotes o revisa el '
      'WHERE — que casi siempre es lo que falta.',
      n, tg_table_name, tope;
  end if;
  return null;
end;
$$;


ALTER FUNCTION "public"."frenar_borrado_masivo"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."frenar_borrado_masivo_exposiciones"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  n            bigint;
  padres_vivos bigint;
  tope         int := 5;
begin
  -- El cierre de cuenta es el único borrado masivo legítimo.
  if public.borrado_de_cuenta_en_curso() then
    return null;
  end if;

  select count(*) into n from borradas;

  -- Por debajo del tope no hace falta averiguar nada más.
  if n <= tope then
    return null;
  end if;

  select count(*) into padres_vivos
    from public.rolls r
   where r.id in (select distinct roll_id from borradas);

  -- Ningún padre vivo = esto lo arrastró el borrado de los rollos, que ya pasó
  -- su propio freno. Las filas SÍ quedan archivadas en la papelera: eso lo hace
  -- el trigger `zz_archivar_borrado`, que es por fila y BEFORE, y la cascada
  -- también lo dispara.
  if padres_vivos = 0 then
    return null;
  end if;

  raise exception
    'FRENO DE SEGURIDAD: se intentaron borrar % exposiciones en una sola '
    'sentencia (el tope es %) y sus rollos siguen existiendo, asi que no es '
    'una cascada. Revisa el WHERE — que casi siempre es lo que falta.',
    n, tope;
end;
$$;


ALTER FUNCTION "public"."frenar_borrado_masivo_exposiciones"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."gear_match_key"("p_maker" "text", "p_model" "text", "p_mount" "text" DEFAULT NULL::"text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    AS $$
  select lower(btrim(regexp_replace(coalesce(p_maker, ''), '\s+', ' ', 'g')))
      || '|'
      || lower(btrim(regexp_replace(coalesce(p_model, ''), '\s+', ' ', 'g')))
      || case
           when p_mount is null then ''
           else '|' || lower(btrim(regexp_replace(p_mount, '\s+', ' ', 'g')))
         end;
$$;


ALTER FUNCTION "public"."gear_match_key"("p_maker" "text", "p_model" "text", "p_mount" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."gear_match_key"("p_maker" "text", "p_model" "text", "p_mount" "text") IS 'Identidad de una pieza de equipo ignorando mayúsculas y espacios de más. Conservadora a propósito: no quita acentos ni puntuación, porque fusionar de más borra historial.';



CREATE OR REPLACE FUNCTION "public"."gear_merge"("p_kind" "text", "p_from" bigint, "p_into" bigint, "p_keep_purchase" bigint DEFAULT NULL::bigint) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."gear_merge"("p_kind" "text", "p_from" bigint, "p_into" bigint, "p_keep_purchase" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."gear_merge_preview"("p_kind" "text", "p_from" bigint, "p_into" bigint) RETURNS "jsonb"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."gear_merge_preview"("p_kind" "text", "p_from" bigint, "p_into" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."gear_merge_undo"("p_id" "uuid") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."gear_merge_undo"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."gear_normalize_camera"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  if new.camera_model_id is null then
    new.maker := public.normalize_gear_maker(new.maker);
  end if;
  new.match_key := public.gear_match_key(new.maker, new.model);
  return new;
end;
$$;


ALTER FUNCTION "public"."gear_normalize_camera"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."gear_normalize_lens"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  if new.lens_model_id is null then
    new.maker := public.normalize_gear_maker(new.maker);
  end if;
  new.match_key := public.gear_match_key(new.maker, new.model, new.mount);
  return new;
end;
$$;


ALTER FUNCTION "public"."gear_normalize_lens"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_new_auth_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth'
    AS $$
DECLARE
  requested_display_name text;
BEGIN
  requested_display_name := btrim(coalesce(new.raw_user_meta_data ->> 'display_name', ''));

  IF char_length(requested_display_name) < 3 THEN
    IF lower(coalesce(new.email, '')) LIKE '%@privaterelay.appleid.com' THEN
      -- Set to the chosen username by set_my_first_username.
      requested_display_name := 'User';
    ELSE
      requested_display_name := btrim(split_part(coalesce(new.email, 'user'), '@', 1));
    END IF;
  END IF;

  IF char_length(requested_display_name) < 3 THEN
    requested_display_name := 'User';
  END IF;

  requested_display_name := left(requested_display_name, 20);

  INSERT INTO public.profiles (
    user_id, email, display_name, status, approved_at, approved_by, rejected_at, rejected_by
  ) VALUES (
    new.id, new.email, requested_display_name, 'approved', now(), null, null, null
  )
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.user_roles (user_id, role, is_founder, granted_by)
  VALUES (new.id, 'user', false, null)
  ON CONFLICT (user_id) DO NOTHING;

  RETURN new;
END;
$$;


ALTER FUNCTION "public"."handle_new_auth_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_answer_camera_lens"("p_camera_id" bigint, "p_interchangeable" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
begin
  if p_camera_id is null or p_interchangeable is null then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;
  update public.cameras c
     set lens_setup_confirmed_at = now(), supports_interchangeable_lenses = p_interchangeable
   where c.id = p_camera_id and c.owner_user_id = v_uid;
  if not found then
    raise exception 'not_found' using errcode = 'P1204';
  end if;
  perform app_private.inbox_resolve(v_uid, now());
end;
$$;


ALTER FUNCTION "public"."inbox_answer_camera_lens"("p_camera_id" bigint, "p_interchangeable" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_dismiss"("p_ids" "uuid"[]) RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
  v_count integer;
begin
  if p_ids is null or cardinality(p_ids) > 500 then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;
  update public.inbox_notices n
     set dismissed_at = now()
   where n.owner_user_id = v_uid and n.id = any (p_ids)
     and n.dismissed_at is null and (n.read_at is not null or n.resolved_at is not null)
     and (n.kind <> 'policy_change' or n.first_opened_at is not null);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;


ALTER FUNCTION "public"."inbox_dismiss"("p_ids" "uuid"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_dismiss_backlog"() RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
begin
  update public.inbox_notices n
     set dismissed_at = now()
   where n.owner_user_id = v_uid and n.kind = 'backlog_incomplete' and n.dismissed_at is null;
  return exists (select 1 from public.inbox_notices n
                 where n.owner_user_id = v_uid and n.kind = 'backlog_incomplete' and n.dismissed_at is not null);
end;
$$;


ALTER FUNCTION "public"."inbox_dismiss_backlog"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_dismiss_read"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
  v_count integer;
begin
  update public.inbox_notices n
     set dismissed_at = now()
   where n.owner_user_id = v_uid
     and n.dismissed_at is null and (n.read_at is not null or n.resolved_at is not null)
     and n.shown_at is not null
     and (n.kind <> 'policy_change' or n.first_opened_at is not null);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;


ALTER FUNCTION "public"."inbox_dismiss_read"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_list"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
begin
  perform app_private.inbox_activate(v_uid);
  perform pg_advisory_xact_lock(hashtext('inbox:' || v_uid::text));
  perform app_private.inbox_resolve(v_uid, now());
  return app_private.inbox_payload(v_uid, now());
end;
$$;


ALTER FUNCTION "public"."inbox_list"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_mark"("p_ids" "uuid"[], "p_read" boolean) RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
  v_count integer;
begin
  if p_ids is null or p_read is null or cardinality(p_ids) > 500 then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;
  update public.inbox_notices n
     set read_at = case when p_read then coalesce(n.read_at, now()) end,
         first_opened_at = case when p_read and n.kind = 'policy_change'
                                then coalesce(n.first_opened_at, now()) else n.first_opened_at end
   where n.owner_user_id = v_uid and n.id = any (p_ids) and n.shown_at is not null
     and ((p_read and (n.read_at is null or (n.kind = 'policy_change' and n.first_opened_at is null)))
          or (not p_read and n.read_at is not null));
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;


ALTER FUNCTION "public"."inbox_mark"("p_ids" "uuid"[], "p_read" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_mark_admin"("p_read" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
begin
  if not public.app_is_admin(v_uid) then
    raise exception 'not_admin' using errcode = 'P1205';
  end if;
  if p_read is null then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;
  update public.inbox_accounts set admin_read_at = case when p_read then now() end where user_id = v_uid;
end;
$$;


ALTER FUNCTION "public"."inbox_mark_admin"("p_read" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_mark_all_read"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
  v_count integer;
begin
  update public.inbox_notices n
     set read_at = now()
   where n.owner_user_id = v_uid and n.shown_at is not null and n.dismissed_at is null and n.read_at is null;
  get diagnostics v_count = row_count;
  update public.inbox_accounts set admin_read_at = now() where user_id = v_uid;
  return v_count;
end;
$$;


ALTER FUNCTION "public"."inbox_mark_all_read"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_mark_seen"("p_keys" "text"[]) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $_$
declare
  v_uid uuid := app_private.inbox_caller();
begin
  if p_keys is null or cardinality(p_keys) > 100
     or exists (select 1 from unnest(p_keys) k where k is null or k !~ '^[a-z0-9._:-]{1,100}$') then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;
  insert into public.inbox_seen_keys (user_id, key)
  select v_uid, k from unnest(p_keys) k
  on conflict do nothing;
end;
$_$;


ALTER FUNCTION "public"."inbox_mark_seen"("p_keys" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_publish_policy"("p_title_es" "text", "p_title_en" "text", "p_summary_es" "text", "p_summary_en" "text", "p_url" "text", "p_effective_on" "date") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
  v_at timestamptz := now();
  v_id uuid;
begin
  if not public.app_is_admin(v_uid) then
    raise exception 'not_admin' using errcode = 'P1205';
  end if;
  if nullif(btrim(p_title_es), '') is null or nullif(btrim(p_title_en), '') is null
     or nullif(btrim(p_summary_es), '') is null or nullif(btrim(p_summary_en), '') is null
     or p_url is null or p_url not like 'https://%' or p_effective_on is null then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;
  if p_effective_on < (v_at at time zone 'America/Mexico_City')::date + app_private.policy_notice_min_days() then
    raise exception 'policy_notice_too_soon' using errcode = 'P1206';
  end if;

  insert into public.inbox_policy_notices
    (title_es, title_en, summary_es, summary_en, url, effective_on, published_at, published_by)
  values (btrim(p_title_es), btrim(p_title_en), btrim(p_summary_es), btrim(p_summary_en), p_url,
          p_effective_on, v_at, v_uid)
  returning id into v_id;

  insert into public.inbox_notices (owner_user_id, kind, policy_id, detected_at, shown_at, rang_at)
  select p.user_id, 'policy_change', v_id, v_at, v_at, v_at
  from public.profiles p
  where p.created_at < v_at;

  perform app_private.push_flush();
  return v_id;
end;
$$;


ALTER FUNCTION "public"."inbox_publish_policy"("p_title_es" "text", "p_title_en" "text", "p_summary_es" "text", "p_summary_en" "text", "p_url" "text", "p_effective_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inbox_unread_count"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := app_private.inbox_caller();
begin
  perform app_private.inbox_activate(v_uid);
  perform pg_advisory_xact_lock(hashtext('inbox:' || v_uid::text));
  perform app_private.inbox_resolve(v_uid, now());
  return app_private.inbox_unread(v_uid);
end;
$$;


ALTER FUNCTION "public"."inbox_unread_count"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inventory_adjust"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_expected_available" integer, "p_new_available" integer, "p_refrigerated" boolean DEFAULT false, "p_respooled" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
  v_request jsonb := jsonb_build_object(
    'film_stock_id', p_film_stock_id, 'format', p_format,
    'expiration_date', p_expiration_date, 'declared_fresh', p_declared_fresh,
    'expected_available', p_expected_available, 'new_available', p_new_available)
    || app_private.line_flags_request(p_refrigerated, p_respooled);
  v_replay jsonb;
  v_expiration jsonb;
  v_count integer;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'adjust', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  perform app_private.check_film_line(p_film_stock_id, p_format);
  v_expiration := app_private.normalize_expiration(p_expiration_date);
  if p_expected_available is null or p_expected_available < 0
     or p_new_available is null or p_new_available not between 0 and 9999 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  select count(*) into v_count
  from (
    select u.id from public.film_units u
    where u.owner_user_id = v_user and u.status = 'available'
      and app_private.unit_in_line(u, p_film_stock_id, p_format, v_expiration,
                                   p_declared_fresh, p_refrigerated, p_respooled)
    for update
  ) locked;
  if v_count <> p_expected_available then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  if p_new_available < v_count then
    update public.film_units set status = 'removed', version = version + 1
    where id in (
      select u.id from public.film_units u
      where u.owner_user_id = v_user and u.status = 'available'
        and app_private.unit_in_line(u, p_film_stock_id, p_format, v_expiration,
                                     p_declared_fresh, p_refrigerated, p_respooled)
      order by u.created_at desc, u.id desc
      limit v_count - p_new_available
    );
  elsif p_new_available > v_count then
    -- Unidades encontradas: sin compra, costo desconocido, con las casillas
    -- de su línea.
    insert into public.film_units
      (owner_user_id, purchase_id, film_stock_id, format, expiration_date, declared_fresh,
       refrigerated, respooled)
    select v_user, null, p_film_stock_id, p_format, v_expiration,
           case when v_expiration is null then coalesce(p_declared_fresh, true) else true end,
           coalesce(p_refrigerated, false), coalesce(p_respooled, false)
    from generate_series(1, p_new_available - v_count);
  end if;

  return app_private.command_record(v_user, p_command_id, 'adjust', v_request,
    jsonb_build_object('available', p_new_available));
end;
$$;


ALTER FUNCTION "public"."inventory_adjust"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_expected_available" integer, "p_new_available" integer, "p_refrigerated" boolean, "p_respooled" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inventory_delete_roll"("p_command_id" "uuid", "p_roll_id" bigint, "p_return_unit" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
  v_request jsonb := jsonb_build_object('roll_id', p_roll_id, 'return_unit', p_return_unit);
  v_replay jsonb;
  v_unit public.film_units;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'delete_roll', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  if not exists (
    select 1 from public.rolls r where r.id = p_roll_id and r.owner_user_id = v_user
  ) then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  select * into v_unit from public.film_units u
  where u.roll_id = p_roll_id and u.owner_user_id = v_user and u.status = 'loaded'
  for update;
  if not found or p_return_unit is null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  if p_return_unit then
    update public.film_units
       set status = 'available', roll_id = null, loaded_on = null, version = version + 1
     where id = v_unit.id;
  end if;
  -- Sin regreso, el on delete set null deja la unidad usada.
  delete from public.rolls where id = p_roll_id and owner_user_id = v_user;

  return app_private.command_record(v_user, p_command_id, 'delete_roll', v_request,
    jsonb_build_object('roll_id', p_roll_id, 'returned', p_return_unit));
end;
$$;


ALTER FUNCTION "public"."inventory_delete_roll"("p_command_id" "uuid", "p_roll_id" bigint, "p_return_unit" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inventory_edit_line"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean, "p_expected_available" integer, "p_new_film_stock_id" bigint, "p_new_expiration_date" "jsonb", "p_new_declared_fresh" boolean, "p_new_refrigerated" boolean, "p_new_respooled" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
  v_request jsonb := jsonb_build_object(
    'film_stock_id', p_film_stock_id, 'format', p_format,
    'expiration_date', p_expiration_date, 'declared_fresh', p_declared_fresh,
    'refrigerated', p_refrigerated, 'respooled', p_respooled,
    'expected_available', p_expected_available,
    'new_film_stock_id', p_new_film_stock_id, 'new_expiration_date', p_new_expiration_date,
    'new_declared_fresh', p_new_declared_fresh, 'new_refrigerated', p_new_refrigerated,
    'new_respooled', p_new_respooled);
  v_replay jsonb;
  v_expiration jsonb;
  v_new_expiration jsonb;
  v_new_film bigint;
  v_ids uuid[];
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'edit_line', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  if p_refrigerated is null or p_respooled is null
     or p_new_refrigerated is null or p_new_respooled is null
     or p_expected_available is null or p_expected_available < 1 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  p_film_stock_id := app_private.resolve_film_line(p_film_stock_id, p_format);
  v_new_film := app_private.resolve_film_line(p_new_film_stock_id, p_format);
  v_expiration := app_private.normalize_expiration(p_expiration_date);
  v_new_expiration := app_private.normalize_expiration(p_new_expiration_date);

  -- Las unidades de la línea, con candado; deben ser las que la persona vio.
  select array_agg(locked.id) into v_ids
  from (
    select u.id from public.film_units u
    where u.owner_user_id = v_user and u.status = 'available'
      and app_private.unit_in_line(u, p_film_stock_id, p_format, v_expiration,
                                   p_declared_fresh, p_refrigerated, p_respooled)
    for update
  ) locked;
  if coalesce(array_length(v_ids, 1), 0) <> p_expected_available then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  if v_new_film <> p_film_stock_id then
    -- Una compra con un rollo cargado o con unidades fuera de esta línea ya
    -- usó su film: no se reescribe desde aquí.
    if exists (
      select 1 from public.film_units other
      where other.owner_user_id = v_user
        and other.purchase_id in (
          select u.purchase_id from public.film_units u
          where u.id = any (v_ids) and u.purchase_id is not null)
        and not (other.id = any (v_ids))
    ) then
      raise exception 'film_in_use' using errcode = 'P1112';
    end if;
    update public.film_purchases p
       set film_stock_id = v_new_film, version = p.version + 1
     where p.owner_user_id = v_user
       and p.id in (
         select u.purchase_id from public.film_units u
         where u.id = any (v_ids) and u.purchase_id is not null);
  end if;

  update public.film_units
     set film_stock_id = v_new_film,
         expiration_date = v_new_expiration,
         declared_fresh = case when v_new_expiration is null
                               then coalesce(p_new_declared_fresh, true) else true end,
         refrigerated = p_new_refrigerated,
         respooled = p_new_respooled,
         version = version + 1
   where owner_user_id = v_user and id = any (v_ids);

  return app_private.command_record(v_user, p_command_id, 'edit_line', v_request,
    jsonb_build_object('units', p_expected_available));
end;
$$;


ALTER FUNCTION "public"."inventory_edit_line"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean, "p_expected_available" integer, "p_new_film_stock_id" bigint, "p_new_expiration_date" "jsonb", "p_new_declared_fresh" boolean, "p_new_refrigerated" boolean, "p_new_respooled" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inventory_load"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_today" "date", "p_camera_id" bigint, "p_lens_id" bigint, "p_exp_count" integer, "p_push_pull" "text", "p_created_at" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_refrigerated" boolean DEFAULT false, "p_respooled" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
  v_request jsonb := jsonb_build_object(
    'film_stock_id', p_film_stock_id, 'format', p_format,
    'expiration_date', p_expiration_date, 'declared_fresh', p_declared_fresh,
    'today', p_today, 'camera_id', p_camera_id, 'lens_id', p_lens_id,
    'exp_count', p_exp_count, 'push_pull', p_push_pull, 'created_at', p_created_at)
    || app_private.line_flags_request(p_refrigerated, p_respooled);
  v_replay jsonb;
  v_camera_format text;
  v_unit public.film_units;
  v_roll_id bigint;
  v_code text;
  v_attempt integer := 0;
  v_constraint text;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'load', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  perform app_private.check_local_date(p_today);
  -- El momento cae en el mismo día local (±1 por zona horaria) y no en el futuro.
  if p_created_at is not null
     and (p_created_at > now() + interval '1 day'
          or abs((p_created_at at time zone 'UTC')::date - p_today) > 1) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  p_film_stock_id := app_private.resolve_film_line(p_film_stock_id, p_format);
  select c.format into v_camera_format
  from public.cameras c
  where c.id = p_camera_id and c.owner_user_id = v_user;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if app_private.camera_roll_format(v_camera_format) is distinct from p_format then
    raise exception 'incompatible_camera' using errcode = 'P1107';
  end if;
  if p_lens_id is not null and not exists (
    select 1 from public.lenses l where l.id = p_lens_id and l.owner_user_id = v_user
  ) then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if p_exp_count is null or p_exp_count not between 1 and 100 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  v_unit := app_private.next_available_unit(
    v_user, p_film_stock_id, p_format, p_expiration_date, p_declared_fresh,
    p_refrigerated, p_respooled);
  if v_unit.id is null then
    raise exception 'stock_conflict' using errcode = 'P1104';
  end if;

  -- El código se asigna aquí, con candado por cuenta; si una inserción de la
  -- app gana el mismo código, se toma el siguiente.
  perform pg_advisory_xact_lock(hashtextextended('roll_code:' || v_user::text, 0));
  loop
    v_attempt := v_attempt + 1;
    v_code := app_private.next_roll_code(v_user);
    begin
      insert into public.rolls (
        code, client_uuid, owner_user_id, status, film_stock_id, format, exp_count,
        camera_id, lens_id, push_pull, started, created_at, expiration_date, fresh,
        film_refrigerated, film_respooled)
      values (
        v_code, p_command_id, v_user, 'In Camera', p_film_stock_id, p_format, p_exp_count,
        p_camera_id, p_lens_id, coalesce(nullif(btrim(p_push_pull), ''), '0'), p_today,
        coalesce(p_created_at, now()), v_unit.expiration_date,
        not app_private.film_unit_expired(v_unit.expiration_date, v_unit.declared_fresh, p_today),
        v_unit.refrigerated, v_unit.respooled)
      returning id into v_roll_id;
    exception when unique_violation then
      get stacked diagnostics v_constraint = constraint_name;
      if v_constraint = 'rolls_client_uuid_key' then
        raise exception 'command_conflict' using errcode = 'P1106';
      elsif v_constraint is distinct from 'rolls_owner_code_unique' or v_attempt >= 6 then
        raise;
      end if;
    end;
    exit when v_roll_id is not null;
  end loop;

  update public.film_units
     set status = 'loaded', roll_id = v_roll_id, loaded_on = p_today, version = version + 1
   where id = v_unit.id;

  return app_private.command_record(v_user, p_command_id, 'load', v_request,
    jsonb_build_object('roll_id', v_roll_id, 'code', v_code, 'unit_id', v_unit.id));
end;
$$;


ALTER FUNCTION "public"."inventory_load"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_today" "date", "p_camera_id" bigint, "p_lens_id" bigint, "p_exp_count" integer, "p_push_pull" "text", "p_created_at" timestamp with time zone, "p_refrigerated" boolean, "p_respooled" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inventory_receive"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date", "p_groups" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
  v_request jsonb := jsonb_build_object(
    'film_stock_id', p_film_stock_id, 'format', p_format,
    'unit_price_minor', p_unit_price_minor, 'currency', p_currency,
    'purchased_on', p_purchased_on, 'groups', p_groups);
  v_replay jsonb;
  v_group jsonb;
  v_quantity numeric;
  v_total integer := 0;
  v_purchase uuid;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'receive', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  p_film_stock_id := app_private.resolve_film_line(p_film_stock_id, p_format);
  perform app_private.check_purchase_fields(p_unit_price_minor, p_currency, p_purchased_on);
  if p_groups is null or jsonb_typeof(p_groups) <> 'array'
     or jsonb_array_length(p_groups) not between 1 and 50 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  for v_group in select value from jsonb_array_elements(p_groups) loop
    if jsonb_typeof(v_group) <> 'object'
       or jsonb_typeof(v_group -> 'quantity') is distinct from 'number'
       or coalesce(jsonb_typeof(v_group -> 'declared_fresh'), 'null') not in ('boolean', 'null')
       or coalesce(jsonb_typeof(v_group -> 'refrigerated'), 'null') not in ('boolean', 'null')
       or coalesce(jsonb_typeof(v_group -> 'respooled'), 'null') not in ('boolean', 'null') then
      raise exception 'invalid_input' using errcode = 'P1103';
    end if;
    v_quantity := (v_group ->> 'quantity')::numeric;
    if v_quantity <> trunc(v_quantity) or v_quantity not between 1 and 9999 then
      raise exception 'invalid_input' using errcode = 'P1103';
    end if;
    v_total := v_total + v_quantity::integer;
    perform app_private.normalize_expiration(v_group -> 'expiration_date');
  end loop;
  if v_total > 9999 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  insert into public.film_purchases
    (owner_user_id, film_stock_id, format, quantity, unit_price_minor, currency, purchased_on)
  values (v_user, p_film_stock_id, p_format, v_total, p_unit_price_minor, p_currency, p_purchased_on)
  returning id into v_purchase;

  -- Con fecha manda la fecha; la declaración solo se guarda sin fecha.
  insert into public.film_units
    (owner_user_id, purchase_id, film_stock_id, format, expiration_date, declared_fresh,
     refrigerated, respooled)
  select v_user, v_purchase, p_film_stock_id, p_format, g.expiration,
         case when g.expiration is null then g.declared_fresh else true end,
         g.refrigerated, g.respooled
  from (
    select app_private.normalize_expiration(e.value -> 'expiration_date') as expiration,
           coalesce((e.value ->> 'declared_fresh')::boolean, true) as declared_fresh,
           coalesce((e.value ->> 'refrigerated')::boolean, false) as refrigerated,
           coalesce((e.value ->> 'respooled')::boolean, false) as respooled,
           (e.value ->> 'quantity')::integer as quantity
    from jsonb_array_elements(p_groups) e
  ) g
  cross join lateral generate_series(1, g.quantity);

  return app_private.command_record(v_user, p_command_id, 'receive', v_request,
    jsonb_build_object('purchase_id', v_purchase, 'units', v_total));
end;
$$;


ALTER FUNCTION "public"."inventory_receive"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date", "p_groups" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inventory_swap"("p_command_id" "uuid", "p_roll_id" bigint, "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean DEFAULT false, "p_respooled" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
  v_request jsonb := jsonb_build_object(
    'roll_id', p_roll_id, 'film_stock_id', p_film_stock_id, 'format', p_format,
    'expiration_date', p_expiration_date, 'declared_fresh', p_declared_fresh)
    || app_private.line_flags_request(p_refrigerated, p_respooled);
  v_replay jsonb;
  v_current public.film_units;
  v_next public.film_units;
  v_fresh boolean;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'swap', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  select * into v_current from public.film_units u
  where u.roll_id = p_roll_id and u.owner_user_id = v_user and u.status = 'loaded'
  for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if p_format is distinct from v_current.format then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  p_film_stock_id := app_private.resolve_film_line(p_film_stock_id, p_format);

  if app_private.unit_in_line(v_current, p_film_stock_id, p_format, p_expiration_date,
                              p_declared_fresh, p_refrigerated, p_respooled) then
    v_next := v_current;
  else
    v_next := app_private.next_available_unit(
      v_user, p_film_stock_id, p_format, p_expiration_date, p_declared_fresh,
      p_refrigerated, p_respooled);
    if v_next.id is null then
      raise exception 'stock_conflict' using errcode = 'P1104';
    end if;
    update public.film_units
       set status = 'available', roll_id = null, loaded_on = null, version = version + 1
     where id = v_current.id;
    update public.film_units
       set status = 'loaded', roll_id = p_roll_id, loaded_on = v_current.loaded_on, version = version + 1
     where id = v_next.id;
  end if;

  -- El rollo queda igual a su unidad, aunque se haya editado por la vía de
  -- siempre. La condición se calcula con el día en que se cargó, no con hoy.
  v_fresh := not app_private.film_unit_expired(
    v_next.expiration_date, v_next.declared_fresh, v_current.loaded_on);
  update public.rolls
     set film_stock_id = v_next.film_stock_id,
         expiration_date = v_next.expiration_date,
         fresh = v_fresh,
         film_refrigerated = v_next.refrigerated,
         film_respooled = v_next.respooled
   where id = p_roll_id
     and owner_user_id = v_user
     and (film_stock_id, expiration_date, fresh, film_refrigerated, film_respooled)
         is distinct from (v_next.film_stock_id, v_next.expiration_date, v_fresh,
                           v_next.refrigerated, v_next.respooled);

  return app_private.command_record(v_user, p_command_id, 'swap', v_request,
    jsonb_build_object('roll_id', p_roll_id, 'unit_id', v_next.id));
end;
$$;


ALTER FUNCTION "public"."inventory_swap"("p_command_id" "uuid", "p_roll_id" bigint, "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inventory_update_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
  v_request jsonb := jsonb_build_object(
    'purchase_id', p_purchase_id, 'expected_version', p_expected_version,
    'unit_price_minor', p_unit_price_minor, 'currency', p_currency,
    'purchased_on', p_purchased_on);
  v_replay jsonb;
  v_purchase public.film_purchases%rowtype;
  v_version integer;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'update_purchase', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  select * into v_purchase from public.film_purchases
  where id = p_purchase_id and owner_user_id = v_user and origin = 'inventory'
  for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_purchase.voided_at is not null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  perform app_private.check_purchase_fields(p_unit_price_minor, p_currency, p_purchased_on);
  if v_purchase.version is distinct from p_expected_version then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  update public.film_purchases
     set unit_price_minor = p_unit_price_minor, currency = p_currency,
         purchased_on = p_purchased_on, version = version + 1
   where id = p_purchase_id
  returning version into v_version;

  return app_private.command_record(v_user, p_command_id, 'update_purchase', v_request,
    jsonb_build_object('purchase_id', p_purchase_id, 'version', v_version));
end;
$$;


ALTER FUNCTION "public"."inventory_update_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."inventory_void_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
  v_request jsonb := jsonb_build_object(
    'purchase_id', p_purchase_id, 'expected_version', p_expected_version);
  v_replay jsonb;
  v_purchase public.film_purchases%rowtype;
  v_removed integer;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'void_purchase', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  select * into v_purchase from public.film_purchases
  where id = p_purchase_id and owner_user_id = v_user and origin = 'inventory'
  for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;
  if v_purchase.voided_at is not null then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  if v_purchase.version is distinct from p_expected_version then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;
  if exists (select 1 from public.film_units u
             where u.purchase_id = p_purchase_id and u.status = 'loaded') then
    raise exception 'purchase_in_use' using errcode = 'P1108';
  end if;

  update public.film_purchases set voided_at = now(), version = version + 1
  where id = p_purchase_id;
  update public.film_units set status = 'removed', version = version + 1
  where purchase_id = p_purchase_id and status = 'available';
  get diagnostics v_removed = row_count;

  return app_private.command_record(v_user, p_command_id, 'void_purchase', v_request,
    jsonb_build_object('purchase_id', p_purchase_id, 'removed', v_removed));
end;
$$;


ALTER FUNCTION "public"."inventory_void_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."lab_costs_save"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected" "jsonb", "p_charges" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $_$
declare
  v_user uuid := app_private.costs_writer();
  v_request jsonb := jsonb_build_object(
    'roll_id', p_roll_id, 'expected', p_expected, 'charges', p_charges);
  v_replay jsonb;
  v_item jsonb;
  v_kinds text[] := '{}';
  v_kind text;
  v_amount bigint;
  v_date date;
  v_wanted jsonb := '{}';
  v_expected jsonb;
  v_current jsonb;
  v_row public.lab_charges%rowtype;
  v_voided jsonb := '[]';
  v_result jsonb;
begin
  v_replay := app_private.command_replay(v_user, p_command_id, 'lab_costs_save', v_request);
  if v_replay is not null then
    return v_replay;
  end if;

  perform 1 from public.rolls where id = p_roll_id and owner_user_id = v_user for update;
  if not found then
    raise exception 'not_found' using errcode = 'P1109';
  end if;

  if jsonb_typeof(p_charges) is distinct from 'array'
     or jsonb_typeof(p_expected) is distinct from 'array' then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  -- Cada cargo pedido: tipo conocido, importe entero, moneda activa y fecha
  -- real en formato AAAA-MM-DD. Cualquier otra cosa es invalid_input.
  for v_item in select e from jsonb_array_elements(p_charges) e loop
    if jsonb_typeof(v_item) is distinct from 'object'
       or v_item ->> 'kind' is null
       or v_item ->> 'kind' not in ('dev_scan', 'dev', 'scan')
       or jsonb_typeof(v_item -> 'amount_minor') is distinct from 'number'
       or v_item ->> 'amount_minor' !~ '^[0-9]{1,13}$'
       or jsonb_typeof(v_item -> 'currency') is distinct from 'string'
       or coalesce(jsonb_typeof(v_item -> 'charged_on'), 'null') not in ('null', 'string')
       or (jsonb_typeof(v_item -> 'charged_on') = 'string'
           and v_item ->> 'charged_on' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') then
      raise exception 'invalid_input' using errcode = 'P1103';
    end if;
    v_kind := v_item ->> 'kind';
    v_amount := (v_item ->> 'amount_minor')::bigint;
    begin
      v_date := (v_item ->> 'charged_on')::date;
    exception when others then
      raise exception 'invalid_input' using errcode = 'P1103';
    end;
    perform app_private.check_purchase_fields(v_amount, v_item ->> 'currency', v_date);
    if v_kind = any (v_kinds) then
      raise exception 'invalid_input' using errcode = 'P1103';
    end if;
    v_kinds := v_kinds || v_kind;
    v_wanted := v_wanted || jsonb_build_object(v_kind, jsonb_build_object(
      'amount_minor', v_amount, 'currency', v_item ->> 'currency', 'charged_on', v_date));
  end loop;
  if 'dev_scan' = any (v_kinds) and cardinality(v_kinds) > 1 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;

  -- Lo que la app tenía a la vista debe ser exactamente lo activo ahora: una
  -- lista de {id, version}; cualquier otra forma es invalid_input.
  if exists (select 1 from jsonb_array_elements(p_expected) e
             where jsonb_typeof(e) is distinct from 'object'
                or jsonb_typeof(e -> 'id') is distinct from 'string'
                or jsonb_typeof(e -> 'version') is distinct from 'number') then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', (e ->> 'id')::uuid, 'version', (e ->> 'version')::integer)
                              order by (e ->> 'id')::uuid), '[]')
      into v_expected
      from jsonb_array_elements(p_expected) e;
  exception when others then
    raise exception 'invalid_input' using errcode = 'P1103';
  end;
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'version', c.version) order by c.id), '[]')
    into v_current
    from (select id, version from public.lab_charges
          where roll_id = p_roll_id and voided_at is null
          for update) c;
  if v_expected is distinct from v_current then
    raise exception 'version_conflict' using errcode = 'P1105';
  end if;

  foreach v_kind in array array['dev_scan', 'dev', 'scan'] loop
    select * into v_row from public.lab_charges
    where roll_id = p_roll_id and kind = v_kind and voided_at is null;
    if v_row.id is not null and not v_wanted ? v_kind then
      update public.lab_charges set voided_at = now(), version = version + 1
      where id = v_row.id
      returning * into v_row;
      v_voided := v_voided || jsonb_build_array(jsonb_build_object(
        'id', v_row.id, 'kind', v_row.kind, 'version', v_row.version));
    elsif v_row.id is not null then
      update public.lab_charges
         set amount_minor = (v_wanted -> v_kind ->> 'amount_minor')::bigint,
             currency = v_wanted -> v_kind ->> 'currency',
             charged_on = (v_wanted -> v_kind ->> 'charged_on')::date,
             version = version + 1
       where id = v_row.id
         and (amount_minor, currency::text, charged_on) is distinct from
             ((v_wanted -> v_kind ->> 'amount_minor')::bigint, v_wanted -> v_kind ->> 'currency',
              (v_wanted -> v_kind ->> 'charged_on')::date);
    elsif v_wanted ? v_kind then
      insert into public.lab_charges (owner_user_id, roll_id, kind, amount_minor, currency, charged_on)
      values (v_user, p_roll_id, v_kind, (v_wanted -> v_kind ->> 'amount_minor')::bigint,
              v_wanted -> v_kind ->> 'currency', (v_wanted -> v_kind ->> 'charged_on')::date);
    end if;
  end loop;

  select jsonb_build_object(
           'charges', coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'kind', c.kind, 'version', c.version)
                                order by array_position(array['dev_scan', 'dev', 'scan'], c.kind)), '[]'),
           'voided', v_voided)
    into v_result
    from public.lab_charges c
   where c.roll_id = p_roll_id and c.voided_at is null;

  return app_private.command_record(v_user, p_command_id, 'lab_costs_save', v_request, v_result);
end;
$_$;


ALTER FUNCTION "public"."lab_costs_save"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected" "jsonb", "p_charges" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."lab_usage_stats"() RETURNS TABLE("match_key" "text", "name" "text", "city" "text", "country" "text", "country_code" "text", "rolls" bigint)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if not public.app_is_admin(auth.uid()) then
    raise exception 'admin only';
  end if;
  return query
  select l.match_key,
         min(l.name),
         l.city,
         min(l.country),
         l.country_code,
         count(distinct r.id)::bigint
  from public.rolls r
  join public.labs l on l.id in (r.dev_lab_id, r.scan_lab_id)
  group by l.match_key, l.city, l.country_code;
end;
$$;


ALTER FUNCTION "public"."lab_usage_stats"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."labs_force_submission"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  new.created_by := auth.uid();
  new.created_at := now();
  new.reviewed_by := null;
  new.reviewed_at := null;
  -- Un admin que da de alta un lab no se hace cola a sí mismo.
  if public.app_is_admin(auth.uid()) then
    new.status := coalesce(nullif(new.status, ''), 'approved');
  else
    new.status := 'pending';
  end if;
  return new;
end $$;


ALTER FUNCTION "public"."labs_force_submission"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."labs_normalize_match_key"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  new.match_key := regexp_replace(
    translate(lower(coalesce(new.name, '')),
              'áàäâãéèëêíìïîóòöôõúùüûñç',
              'aaaaaeeeeiiiiooooouuuunc'),
    '[^a-z0-9]', '', 'g');
  return new;
end $$;


ALTER FUNCTION "public"."labs_normalize_match_key"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."landing_metrics"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  with roll_count as (
    select count(*)::bigint as total_rolls
    from public.rolls
  ),
  top_stock as (
    select
      coalesce(fs.name, '—') as stock_name,
      count(*)::bigint as stock_count
    from public.rolls r
    left join public.film_stocks fs on fs.id = r.film_stock_id
    where fs.id is null or fs.status = 'approved'
    group by fs.name
    order by count(*) desc, fs.name asc
    limit 1
  ),
  unique_locations as (
    select count(distinct loc)::bigint as unique_locations
    from public.rolls r
    cross join lateral unnest(coalesce(r.locations, '{}'::text[])) as loc
    where nullif(trim(loc), '') is not null
  )
  select jsonb_build_object(
    'totalRolls', (select total_rolls from roll_count),
    'topStockLabel', coalesce((select stock_name from top_stock), '—'),
    'topStockCount', coalesce((select stock_count from top_stock), 0),
    'supportedFormats', 6,
    'uniqueLocations', coalesce((select unique_locations from unique_locations), 0)
  );
$$;


ALTER FUNCTION "public"."landing_metrics"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."landmarks_version"() RETURNS "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select pg_catalog.md5(coalesce(pg_catalog.string_agg(
    pg_catalog.concat_ws('|', l.id, l.list, l.site_key, l.name_es, l.name_en,
      l.lat, l.lng, l.radius_m, l.country_code),
    ',' order by l.id), ''))
  from public.landmarks l
$$;


ALTER FUNCTION "public"."landmarks_version"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."landmarks_version"() IS 'Fingerprint of the public lists of places: changes whenever a row is added, removed or edited.';



CREATE OR REPLACE FUNCTION "public"."month_challenge"("p_month" "date") RETURNS "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select coalesce(
    (select c.challenge_id from public.challenge_months c
      where c.month = pg_catalog.date_trunc('month', p_month)::date),
    case pg_catalog.date_part('month', p_month)::integer
      when 3 then 'equinox_march'
      when 6 then 'solstice_june'
      when 8 then 'photography_day'
      when 9 then 'equinox_september'
      when 11 then 'muertos'
      when 12 then 'navidad'
    end)
$$;


ALTER FUNCTION "public"."month_challenge"("p_month" "date") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."month_challenge"("p_month" "date") IS 'The monthly challenge of the month containing p_month, or null.';



CREATE OR REPLACE FUNCTION "public"."month_challenges"("p_from" "date", "p_to" "date") RETURNS TABLE("month" "date", "challenge_id" "text", "chosen" boolean)
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select m::date,
         public.month_challenge(m::date),
         exists (select 1 from public.challenge_months c where c.month = m::date)
    from pg_catalog.generate_series(
           pg_catalog.date_trunc('month', p_from),
           least(pg_catalog.date_trunc('month', p_to),
                 pg_catalog.date_trunc('month', p_from) + interval '23 months'),
           interval '1 month') as m
   where public.month_challenge(m::date) is not null
   order by 1
$$;


ALTER FUNCTION "public"."month_challenges"("p_from" "date", "p_to" "date") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."month_challenges"("p_from" "date", "p_to" "date") IS 'The monthly challenge of each month in a range of up to 24 months; months without one are left out.';



CREATE OR REPLACE FUNCTION "public"."my_features"() RETURNS "text"[]
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select coalesce(array_agg(f.feature order by f.feature), '{}'::text[])
  from app_private.feature_flags f
  where auth.uid() is not null
    and app_private.feature_enabled(auth.uid(), f.feature)
$$;


ALTER FUNCTION "public"."my_features"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."normalize_gear_maker"("p_maker" "text") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    AS $$
  select nullif(initcap(lower(btrim(p_maker))), '');
$$;


ALTER FUNCTION "public"."normalize_gear_maker"("p_maker" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."normalize_gear_maker"("p_maker" "text") IS 'Casing canónico de una marca de equipo: PENTAX/pentax → Pentax. Espejo de normalizeMaker() en la webapp.';



CREATE OR REPLACE FUNCTION "public"."notify_admin_action"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  webhook_secret text;
  event_name text;
  target_email text;
  target_name text;
  actor_email text;
  actor_name text;
begin
  if tg_op = 'INSERT' then
    event_name := 'requested';
  elsif new.status = 'executed' and old.status is distinct from 'executed' then
    event_name := 'executed';
  else
    return new;
  end if;

  begin
    select pac.config_value
    into webhook_secret
    from public.private_app_config pac
    where pac.config_key = 'pending_signup_webhook_secret'
    limit 1;

    if webhook_secret is null or webhook_secret = '' then
      raise notice 'admin action notification skipped: missing webhook secret';
      return new;
    end if;

    -- Un correo con dos UUID no le sirve a nadie. La resolución de nombres se
    -- hace aquí, que es donde hay permiso (security definer), y no en la Edge
    -- Function — que necesitaría una credencial elevada propia para lograr lo
    -- mismo. Menos secretos circulando.
    select p.email, p.display_name into target_email, target_name
    from public.profiles p where p.user_id = new.target_user_id;

    select p.email, p.display_name into actor_email, actor_name
    from public.profiles p where p.user_id = new.created_by;

    perform net.http_post(
      url := 'https://dqjjxxqruxxfsfoejdzl.supabase.co/functions/v1/notify-admin-action',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-webhook-secret', webhook_secret
      ),
      body := jsonb_build_object(
        'event', event_name,
        'record', to_jsonb(new),
        'target', jsonb_build_object('email', target_email, 'display_name', target_name),
        'actor', jsonb_build_object('email', actor_email, 'display_name', actor_name)
      )
    );
  exception
    -- El aviso NUNCA debe tumbar un cambio de rol: si falla, se anota y sigue.
    -- Misma lección que el aviso de registros nuevos.
    when others then
      raise notice 'admin action notification skipped: %', sqlerrm;
  end;

  return new;
end;
$$;


ALTER FUNCTION "public"."notify_admin_action"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."period_challenge"("p_period" "text") RETURNS "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select c.challenge_id from public.challenge_periods c where c.period = p_period
$$;


ALTER FUNCTION "public"."period_challenge"("p_period" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."period_challenge"("p_period" "text") IS 'The challenge chosen for a season or a year, or null.';



CREATE OR REPLACE FUNCTION "public"."place_add_name"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $_$
declare
  v_lang text := p_lang;
begin
  if p_lang is null or p_lang !~ '^[a-z]{2}$' then
    raise exception 'language must be a two-letter code' using errcode = '22023';
  end if;
  if nullif(btrim(p_name), '') is null then
    raise exception 'a place needs a name' using errcode = '22023';
  end if;
  update public.places
     set names = names || jsonb_build_object(v_lang, jsonb_build_object('name', btrim(p_name), 'area', nullif(btrim(p_area), '')))
   where id = p_id and owner_user_id = auth.uid();
end
$_$;


ALTER FUNCTION "public"."place_add_name"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."place_from_map"("p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text" DEFAULT NULL::"text") RETURNS bigint
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $_$
declare
  v_lang text := p_lang;
  v_entry jsonb := jsonb_build_object('name', btrim(p_name), 'area', nullif(btrim(p_area), ''));
  v_uid uuid := auth.uid();
  v_id bigint;
  v_category text := case when p_category ~ '^[a-z][a-zA-Z]{1,40}$' then p_category end;
begin
  if p_lang is null or p_lang !~ '^[a-z]{2}$' then
    raise exception 'language must be a two-letter code' using errcode = '22023';
  end if;
  if nullif(btrim(p_name), '') is null then
    raise exception 'a place needs a name' using errcode = '22023';
  end if;
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if nullif(p_apple_id, '') is not null then
    select id into v_id from public.places
     where owner_user_id = v_uid and apple_id = p_apple_id;
  end if;
  if v_id is null then
    select id into v_id from public.places
     where owner_user_id = v_uid and kind = 'map'
       and lower(coalesce(names -> v_lang ->> 'name', label)) = lower(v_entry ->> 'name')
       and 111.32 * sqrt(power(lat - p_lat, 2)
                         + power((lng - p_lng) * cos(radians((lat + p_lat) / 2)), 2)) < 1
     order by id limit 1;
  end if;
  if v_id is not null then
    update public.places
       set names = names || jsonb_build_object(v_lang, v_entry)
     where id = v_id and (names -> v_lang) is null;
    update public.places
       set category = v_category
     where id = v_id and category is null and v_category is not null;
    return v_id;
  end if;
  insert into public.places (owner_user_id, kind, label, names, lat, lng, country_code, apple_id, category)
  values (v_uid, 'map', v_entry ->> 'name', jsonb_build_object(v_lang, v_entry),
          p_lat, p_lng, upper(nullif(p_country_code, '')), nullif(p_apple_id, ''), v_category)
  returning id into v_id;
  return v_id;
end
$_$;


ALTER FUNCTION "public"."place_from_map"("p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."place_link_to_map"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text" DEFAULT NULL::"text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $_$
declare
  v_uid uuid := auth.uid();
  v_lang text := p_lang;
  v_entry jsonb := jsonb_build_object('name', btrim(p_name), 'area', nullif(btrim(p_area), ''));
  v_other bigint;
  v_category text := case when p_category ~ '^[a-z][a-zA-Z]{1,40}$' then p_category end;
begin
  if p_lang is null or p_lang !~ '^[a-z]{2}$' then
    raise exception 'language must be a two-letter code' using errcode = '22023';
  end if;
  if nullif(btrim(p_name), '') is null then
    raise exception 'a place needs a name' using errcode = '22023';
  end if;
  perform 1 from public.places
   where id = p_id and owner_user_id = v_uid and kind = 'own'
   for update;
  if not found then
    raise exception 'place not yours' using errcode = 'P0001';
  end if;
  if nullif(p_apple_id, '') is not null then
    select id into v_other from public.places
     where owner_user_id = v_uid and apple_id = p_apple_id and id <> p_id;
  end if;
  if v_other is not null then
    update public.rolls r
       set place_ids = array(
             select x from unnest(array_replace(r.place_ids, p_id, v_other))
                    with ordinality u(x, o)
              group by x order by min(o))
     where r.owner_user_id = v_uid and r.place_ids @> array[p_id];
    update public.places
       set names = names || jsonb_build_object(v_lang, v_entry)
     where id = v_other and (names -> v_lang) is null;
    update public.places
       set category = v_category
     where id = v_other and category is null and v_category is not null;
    delete from public.places where id = p_id;
    return v_other;
  end if;
  update public.places
     set kind = 'map',
         label = v_entry ->> 'name',
         names = names || jsonb_build_object(v_lang, v_entry),
         lat = p_lat, lng = p_lng,
         country_code = upper(nullif(p_country_code, '')),
         apple_id = nullif(p_apple_id, ''),
         category = v_category
   where id = p_id;
  return p_id;
end
$_$;


ALTER FUNCTION "public"."place_link_to_map"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."place_own"("p_label" "text") RETURNS bigint
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
  v_label text := nullif(btrim(p_label), '');
  v_id bigint;
begin
  if v_label is null then
    raise exception 'a place needs a name' using errcode = '22023';
  end if;
  select id into v_id from public.places
   where owner_user_id = auth.uid() and kind = 'own' and lower(label) = lower(v_label)
   order by id limit 1;
  if v_id is null then
    insert into public.places (kind, label) values ('own', v_label) returning id into v_id;
  end if;
  return v_id;
end
$$;


ALTER FUNCTION "public"."place_own"("p_label" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."place_set_category"("p_id" bigint, "p_apple_id" "text", "p_category" "text") RETURNS boolean
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $_$
begin
  if p_category is null or p_category !~ '^[a-z][a-zA-Z]{1,40}$' then
    return false;
  end if;
  update public.places
     set category = p_category
   where id = p_id
     and owner_user_id = (select auth.uid())
     and apple_id = p_apple_id
     and category is null;
  return found;
end
$_$;


ALTER FUNCTION "public"."place_set_category"("p_id" bigint, "p_apple_id" "text", "p_category" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."place_set_category"("p_id" bigint, "p_apple_id" "text", "p_category" "text") IS 'Fills the Apple category of one of the caller''s places, if empty and still that Apple place.';



CREATE OR REPLACE FUNCTION "public"."preserve_exposure_lens"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."propose_camera_model"("p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."propose_film_stock"("p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer DEFAULT NULL::integer, "p_type" "text" DEFAULT NULL::"text", "p_process" "text" DEFAULT NULL::"text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.require_approved();
  v_maker public.manufacturers;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_key text;
  v_id bigint;
begin
  select * into v_maker from public.manufacturers m
   where m.id = p_manufacturer_id
     and (m.status = 'approved'
          or (m.created_by = v_user and m.status in ('pending', 'rejected')));
  if not found
     or v_name = '' or length(v_name) > 80
     or (p_iso is not null and p_iso not between 1 and 25600)
     or (p_type is not null and p_type not in ('COLOR', 'B/W', 'SLIDE'))
     or not app_private.film_process_ok(p_process) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  v_key := app_private.film_stock_key(v_maker.name, v_name);
  perform pg_advisory_xact_lock(hashtextextended('film_stock:' || v_key, 0));
  select s.id into v_id from public.film_stocks s
   where s.status = 'approved' and app_private.film_stock_key(s.manufacturer, s.name) = v_key;
  if found then return v_id; end if;
  select s.id into v_id from public.film_stocks s
   where s.created_by = v_user and s.status in ('pending', 'rejected')
     and app_private.film_stock_key(s.manufacturer, s.name) = v_key;
  if found then return v_id; end if;
  insert into public.film_stocks
    (manufacturer, manufacturer_id, name, iso, type, process, in_catalog, status, created_by)
  values (v_maker.name, v_maker.id, v_name, p_iso, p_type, p_process, false, 'pending', v_user)
  returning id into v_id;
  return v_id;
end;
$$;


ALTER FUNCTION "public"."propose_film_stock"("p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."propose_lens_model"("p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer DEFAULT NULL::integer, "p_focal_max" integer DEFAULT NULL::integer, "p_max_aperture" numeric DEFAULT NULL::numeric, "p_max_aperture_tele" numeric DEFAULT NULL::numeric, "p_year_from" integer DEFAULT NULL::integer, "p_year_to" integer DEFAULT NULL::integer) RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.require_approved();
  v_maker public.manufacturers;
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_key text := app_private.lens_model_key(v_name);
  v_id bigint;
begin
  -- A mount merged after the app read it means the mount it went into.
  p_mount_id := app_private.lens_mount_live(p_mount_id);
  select * into v_maker from public.manufacturers m
   where m.id = p_manufacturer_id
     and (m.status = 'approved'
          or (m.created_by = v_user and m.status in ('pending', 'rejected')));
  if not found
     or not app_private.lens_model_fields_ok(v_name, p_mount_id, p_focal_min, p_focal_max,
              p_max_aperture, p_max_aperture_tele, p_year_from, p_year_to) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(
    'lens_model:' || v_maker.id || ':' || p_mount_id || ':' || v_key, 0));
  select id into v_id from public.lens_models
   where status = 'approved' and manufacturer_id = v_maker.id and mount_id = p_mount_id
     and app_private.lens_model_key(name) = v_key;
  if found then return v_id; end if;
  select id into v_id from public.lens_models
   where created_by = v_user and status in ('pending', 'rejected')
     and manufacturer_id = v_maker.id and mount_id = p_mount_id
     and app_private.lens_model_key(name) = v_key;
  if found then return v_id; end if;
  insert into public.lens_models
    (manufacturer_id, name, mount_id, focal_min, focal_max, max_aperture, max_aperture_tele,
     year_from, year_to, source, status, created_by)
  values (v_maker.id, v_name, p_mount_id, p_focal_min, p_focal_max, p_max_aperture,
          p_max_aperture_tele, p_year_from, p_year_to, 'usuario', 'pending', v_user)
  returning id into v_id;
  return v_id;
end;
$$;


ALTER FUNCTION "public"."propose_lens_model"("p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."propose_manufacturer"("p_name" "text") RETURNS bigint
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.require_approved();
begin
  if p_name is null or length(btrim(p_name)) > 80 then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  return app_private.manufacturer_for(p_name, v_user, false);
end;
$$;


ALTER FUNCTION "public"."propose_manufacturer"("p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."push_claim"("p_limit" integer DEFAULT 100, "p_now" timestamp with time zone DEFAULT "now"()) RETURNS TABLE("outbox_id" "uuid", "user_id" "uuid", "kind" "text", "rang_at" timestamp with time zone, "attempts" integer, "fcm_token" "text", "fcm_platform" "text", "locale" "text", "zone" "text", "legal_updates" boolean, "develop_count" integer, "title_es" "text", "title_en" "text", "summary_es" "text", "summary_en" "text")
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  with c as (
    select o.id
    from app_private.push_outbox o
    where o.status = 'pending'
      and (o.claimed_at is null or o.claimed_at <= p_now - interval '2 minutes')
      and (o.rang_at <= p_now - interval '24 hours'
           or (p_now at time zone app_private.inbox_zone(o.user_id))::time
                between time '08:00' and time '21:59:59')
    order by o.created_at, o.id
    limit greatest(1, least(coalesce(p_limit, 100), 500))
    for update skip locked
  ),
  u as (
    update app_private.push_outbox o
       set claimed_at = p_now
      from c
     where o.id = c.id
    returning o.*
  )
  select u.id, u.user_id, u.kind, u.rang_at, u.attempts,
         p.fcm_token, p.fcm_platform,
         coalesce(nullif(au.raw_user_meta_data ->> 'locale', ''), 'es'),
         app_private.inbox_zone(u.user_id),
         coalesce((p.notification_prefs ->> 'legal_updates')::boolean, true),
         case when u.kind = 'develop_reminder'
              then (select count(*)::int from app_private.inbox_develop_waiting(u.user_id, p_now)) end,
         pn.title_es, pn.title_en, pn.summary_es, pn.summary_en
  from u
  join public.profiles p on p.user_id = u.user_id
  join auth.users au on au.id = u.user_id
  left join public.inbox_notices n on n.id = u.notice_id
  left join public.inbox_policy_notices pn on pn.id = n.policy_id;
$$;


ALTER FUNCTION "public"."push_claim"("p_limit" integer, "p_now" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."push_complete"("p_outbox_id" "uuid", "p_status" "text", "p_fcm_code" integer, "p_title" "text", "p_body" "text", "p_clear_token" boolean, "p_token" "text") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  o app_private.push_outbox;
  v_final text;
  v_log text;
begin
  if p_status is null or p_status not in ('sent', 'failed', 'retry', 'opted_out', 'skipped', 'release') then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;
  select * into o from app_private.push_outbox where id = p_outbox_id for update;
  if not found then
    return null;
  end if;

  if p_status = 'release' then
    update app_private.push_outbox set claimed_at = null where id = o.id;
    return 'pending';
  end if;

  v_final := case p_status
               when 'sent' then 'sent'
               when 'failed' then 'failed'
               when 'retry' then case when o.attempts + 1 >= 3 then 'failed' else 'pending' end
               else 'skipped'
             end;
  v_log := case
             when p_status = 'sent' then 'sent'
             when p_status = 'opted_out' then 'opted_out'
             when v_final = 'failed' then 'failed'
           end;

  update app_private.push_outbox
     set status = v_final,
         attempts = attempts + case when p_status = 'retry' then 1 else 0 end,
         claimed_at = null,
         sent_at = case when v_final = 'sent' then now() else sent_at end
   where id = o.id;

  if v_log is not null then
    insert into public.push_log (user_id, type, title, body, status, fcm_response_code)
    values (o.user_id, o.kind, coalesce(p_title, ''), coalesce(p_body, ''), v_log, p_fcm_code);
  end if;

  -- A dead token is removed only if the account still has that same one.
  if p_clear_token and p_token is not null then
    update public.profiles
       set fcm_token = null, fcm_platform = null, fcm_token_updated_at = now()
     where user_id = o.user_id and fcm_token = p_token;
  end if;

  return v_final;
end;
$$;


ALTER FUNCTION "public"."push_complete"("p_outbox_id" "uuid", "p_status" "text", "p_fcm_code" integer, "p_title" "text", "p_body" "text", "p_clear_token" boolean, "p_token" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."read_my_profile_edit_state"() RETURNS "jsonb"
    LANGUAGE "sql"
    SET "search_path" TO ''
    AS $$
  select app_private.read_profile_edit()
$$;


ALTER FUNCTION "public"."read_my_profile_edit_state"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."register_push_token"("p_token" "text", "p_platform" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_token is null or btrim(p_token) = '' or char_length(p_token) > 4096
     or p_platform is null or p_platform not in ('ios', 'android') then
    raise exception 'invalid_input' using errcode = 'P1203';
  end if;

  -- Same phone, another account: that account stops receiving on it.
  update public.profiles
     set fcm_token = null, fcm_platform = null, fcm_token_updated_at = now()
   where fcm_token = p_token and user_id <> v_uid;

  update public.profiles
     set fcm_token = p_token, fcm_platform = p_platform, fcm_token_updated_at = now()
   where user_id = v_uid;
end;
$$;


ALTER FUNCTION "public"."register_push_token"("p_token" "text", "p_platform" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."request_admin_action"("p_action_type" "text", "p_target_user_id" "uuid", "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."admin_actions"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  actor_id uuid := auth.uid();
  created_action public.admin_actions;
  existing_action public.admin_actions;
begin
  if not public.app_is_admin(actor_id) then
    raise exception 'admin required';
  end if;

  if p_action_type not in ('promote_to_admin', 'demote_from_admin') then
    raise exception 'invalid action type';
  end if;

  if p_target_user_id = actor_id then
    raise exception 'self role changes are not allowed';
  end if;

  if p_action_type = 'demote_from_admin' and public.app_is_founder(p_target_user_id) then
    raise exception 'founder admin cannot be demoted';
  end if;

  -- Idempotente: si ya hay una propuesta viva para el mismo usuario y el
  -- mismo tipo, se devuelve esa en vez de crear una segunda.
  --
  -- Se eligió devolver y no lanzar excepción para no estrenar un camino de
  -- error nuevo en el panel de la webapp, que hoy no lo espera. El efecto
  -- práctico es el mismo: no se acumulan duplicados, que era lo que hacía
  -- incoherente poder cancelar (cancelas una y la gemela sigue viva).
  select *
  into existing_action
  from public.admin_actions
  where action_type = p_action_type
    and target_user_id = p_target_user_id
    and status = 'pending'
    and (expires_at is null or now() <= expires_at)
  order by created_at desc
  limit 1;

  if found then
    return existing_action;
  end if;

  insert into public.admin_actions (
    action_type, target_user_id, created_by, status, request_reason, expires_at
  )
  values (
    p_action_type,
    p_target_user_id,
    actor_id,
    'pending',
    nullif(btrim(coalesce(p_reason, '')), ''),
    now() + interval '30 days'
  )
  returning * into created_action;

  return created_action;
end;
$$;


ALTER FUNCTION "public"."request_admin_action"("p_action_type" "text", "p_target_user_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."review_film_stock"("p_stock_id" bigint, "p_decision" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_film public.film_stocks;
  v_key text;
  v_target bigint;
  r record;
begin
  if not public.app_is_admin(auth.uid()) then
    raise exception 'admin only';
  end if;
  if p_decision not in ('approved', 'rejected') then
    raise exception 'decision must be approved or rejected';
  end if;

  select app_private.film_stock_key(manufacturer, name) into v_key
    from public.film_stocks where id = p_stock_id;
  if not found then
    raise exception 'film stock not found';
  end if;
  -- One review (or new copy) of a name at a time.
  perform pg_advisory_xact_lock(hashtextextended('film_stock:' || v_key, 0));

  select * into v_film from public.film_stocks where id = p_stock_id for update;
  if v_film.status <> 'pending' then
    -- The review before this one merged it into the approved film.
    if p_decision = 'approved' and v_film.status in ('approved', 'merged') then
      return;
    end if;
    raise exception 'film stock already reviewed';
  end if;

  if p_decision = 'rejected' then
    update public.film_stocks
       set status = 'rejected', reviewed_by = auth.uid(), reviewed_at = now()
     where id = p_stock_id;
    return;
  end if;

  select id into v_target from public.film_stocks
   where status = 'approved'
     and app_private.film_stock_key(manufacturer, name) = v_key
   for update;

  if v_target is null then
    update public.film_stocks
       set status = 'approved', reviewed_by = auth.uid(), reviewed_at = now()
     where id = p_stock_id;
    v_target := p_stock_id;
  else
    perform app_private.merge_film_stock(p_stock_id, v_target);
  end if;

  for r in
    select id from public.film_stocks
     where id <> v_target
       and status in ('pending', 'rejected')
       and app_private.film_stock_key(manufacturer, name) = v_key
     for update
  loop
    perform app_private.merge_film_stock(r.id, v_target);
  end loop;
end $$;


ALTER FUNCTION "public"."review_film_stock"("p_stock_id" bigint, "p_decision" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."review_lab"("p_lab_id" bigint, "p_decision" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if not public.app_is_admin(auth.uid()) then
    raise exception 'admin only';
  end if;
  if p_decision not in ('approved', 'rejected') then
    raise exception 'decision must be approved or rejected';
  end if;

  update public.labs
     set status = p_decision,
         reviewed_by = auth.uid(),
         reviewed_at = now()
   where id = p_lab_id;

  if not found then
    raise exception 'lab not found';
  end if;
end $$;


ALTER FUNCTION "public"."review_lab"("p_lab_id" bigint, "p_decision" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."save_my_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text" DEFAULT NULL::"text", "p_expected_display_name" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "sql"
    SET "search_path" TO ''
    AS $$
  select app_private.save_profile_edit(p_change_username,p_username_candidate,p_bio,
    p_favorite_film_stock_id,p_favorite_camera_id,p_favorite_lens_id,
    p_expected_identity_revision,p_expected_preferences_updated_at,
    p_display_name,p_expected_display_name)
$$;


ALTER FUNCTION "public"."save_my_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text", "p_expected_display_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_default_currency"("p_currency" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := app_private.inventory_writer();
begin
  if not exists (
    select 1 from public.currencies c where c.code = p_currency and c.active
  ) then
    raise exception 'invalid_input' using errcode = 'P1103';
  end if;
  insert into public.finance_preferences (user_id, default_currency)
  values (v_user, p_currency)
  on conflict (user_id) do update
    set default_currency = excluded.default_currency, updated_at = now();
end;
$$;


ALTER FUNCTION "public"."set_default_currency"("p_currency" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_my_first_username"("p_username" "text") RETURNS "jsonb"
    LANGUAGE "sql"
    SET "search_path" TO ''
    AS $$
  select app_private.set_first_username(p_username);
$$;


ALTER FUNCTION "public"."set_my_first_username"("p_username" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_roll_expiration_date"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'pg_catalog', 'public'
    AS $$
begin
 if TG_OP='INSERT' then
   if NEW.expiration_date is not null then
     NEW.expiration_year:=case when NEW.fresh is false
       then (NEW.expiration_date->>'year')::numeric::integer else null end;
   elsif NEW.expiration_year is not null and NEW.fresh is false then
     NEW.expiration_date:=jsonb_build_object('year',NEW.expiration_year);
   end if;
   return NEW;
 end if;
 if NEW.expiration_date is distinct from OLD.expiration_date then
   NEW.expiration_year:=case when NEW.fresh is false
     then (NEW.expiration_date->>'year')::numeric::integer else null end;
   return NEW;
 end if;
 -- A legacy editor can mark Expired and submit a year in the same PATCH.
 -- Honor that year before projecting; never discard a month it cannot see.
 if NEW.fresh is distinct from OLD.fresh then
   if NEW.fresh is false and NEW.expiration_year is not null
      and NEW.expiration_year is distinct from OLD.expiration_year then
     if OLD.expiration_date->'month' is not null
        and OLD.expiration_date->'month'<>'null'::jsonb then
       if NEW.expiration_year is distinct from
          (OLD.expiration_date->>'year')::numeric::integer then
         raise exception 'Expiration includes a month; update the app to edit its date'
           using errcode='23514';
       end if;
     else
       NEW.expiration_date:=jsonb_build_object('year',NEW.expiration_year);
     end if;
   end if;
   -- Changing to Fresh implicitly clears the legacy year, never the date.
   NEW.expiration_year:=case when NEW.fresh is false
     then (NEW.expiration_date->>'year')::numeric::integer else null end;
   return NEW;
 end if;
 if NEW.expiration_year is distinct from OLD.expiration_year then
   if OLD.expiration_date->'month' is not null
      and OLD.expiration_date->'month'<>'null'::jsonb then
     raise exception 'Expiration includes a month; update the app to edit its date'
       using errcode='23514';
   end if;
   NEW.expiration_date:=case when NEW.expiration_year is null then null
     else jsonb_build_object('year',NEW.expiration_year) end;
 end if;
 return NEW;
end $$;


ALTER FUNCTION "public"."sync_roll_expiration_date"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."touch_mobile_seen"("p_version" "text" DEFAULT NULL::"text", "p_timezone" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_tz text;
begin
  if auth.uid() is null then
    return;
  end if;

  -- Se valida contra el catálogo de Postgres antes de guardarla. Un cliente
  -- puede mandar cualquier texto, y una zona inventada haría fallar el
  -- `AT TIME ZONE` del cron MESES después, lejísimos de aquí.
  if nullif(btrim(p_timezone), '') is not null
     and exists (select 1 from pg_timezone_names where name = btrim(p_timezone))
  then
    v_tz := btrim(p_timezone);
  end if;

  update public.profiles
     set last_mobile_seen_at = now(),
         last_mobile_version = coalesce(nullif(btrim(p_version), ''), last_mobile_version),
         -- Igual que la versión: solo se pisa si viene algo válido, para que
         -- una llamada sin argumento no borre lo que ya había.
         timezone = coalesce(v_tz, timezone)
   where user_id = auth.uid();
end $$;


ALTER FUNCTION "public"."touch_mobile_seen"("p_version" "text", "p_timezone" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."touch_private_profile_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.updated_at := now();
  return new;
end $$;


ALTER FUNCTION "public"."touch_private_profile_updated_at"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."touch_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
                                                                                begin
                                                                                  new.updated_at = now();
                                                                                    return new;
                                                                                    end $$;


ALTER FUNCTION "public"."touch_updated_at"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_profile_favorites"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_id bigint;
  v_as uuid := auth.uid();
begin
  if new.favorite_camera_id is not null and not exists (
    select 1 from public.cameras c
    where c.id = new.favorite_camera_id and c.owner_user_id = new.user_id
  ) then
    raise exception 'Favorite camera must belong to profile owner' using errcode = '23514';
  end if;
  if new.favorite_lens_id is not null and not exists (
    select 1 from public.lenses l
    where l.id = new.favorite_lens_id and l.owner_user_id = new.user_id
  ) then
    raise exception 'Favorite lens must belong to profile owner' using errcode = '23514';
  end if;
  -- Checked when it is set or changed, so an old favourite never blocks
  -- saving the rest of the profile.
  if new.favorite_film_stock_id is not null then
    if tg_op = 'INSERT'
       or new.favorite_film_stock_id is distinct from old.favorite_film_stock_id then
      if v_as is null or public.app_is_admin(v_as) then
        v_as := new.user_id;
      end if;
      v_id := app_private.resolve_film_stock(new.favorite_film_stock_id, v_as);
      if v_id is null then
        raise exception 'Favorite film must be visible to profile owner' using errcode = '23514';
      end if;
      new.favorite_film_stock_id := v_id;
    end if;
  end if;
  return new;
end
$$;


ALTER FUNCTION "public"."validate_profile_favorites"() OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."camera_match_hidden" (
    "camera_id" bigint NOT NULL,
    "batch" "uuid" NOT NULL,
    "hidden_by" "uuid",
    "hidden_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "app_private"."camera_match_hidden" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."camera_matches" (
    "id" bigint NOT NULL,
    "batch" "uuid" NOT NULL,
    "camera_id" bigint NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "model_id" bigint NOT NULL,
    "before" "jsonb" NOT NULL,
    "matched_by" "uuid",
    "matched_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "undone_at" timestamp with time zone
);


ALTER TABLE "app_private"."camera_matches" OWNER TO "postgres";


ALTER TABLE "app_private"."camera_matches" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "app_private"."camera_matches_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "app_private"."feature_flags" (
    "feature" "text" NOT NULL,
    "enabled_for_everyone" boolean DEFAULT false NOT NULL
);


ALTER TABLE "app_private"."feature_flags" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."feature_members" (
    "feature" "text" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "granted_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "app_private"."feature_members" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."identity_policy" (
    "singleton" boolean DEFAULT true NOT NULL,
    "require_username_for_signup" boolean DEFAULT false NOT NULL,
    CONSTRAINT "identity_policy_singleton_check" CHECK ("singleton")
);


ALTER TABLE "app_private"."identity_policy" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."inactivity_accounts" (
    "user_id" "uuid" NOT NULL,
    "delete_on" "date" NOT NULL,
    "warned_at" timestamp with time zone NOT NULL,
    "reminded_at" timestamp with time zone
);


ALTER TABLE "app_private"."inactivity_accounts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."inactivity_exempt" (
    "user_id" "uuid" NOT NULL
);


ALTER TABLE "app_private"."inactivity_exempt" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."inactivity_mail" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "kind" "text" NOT NULL,
    "user_id" "uuid",
    "delete_on" "date" NOT NULL,
    "payload" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "attempts" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "claimed_at" timestamp with time zone,
    "sent_at" timestamp with time zone,
    CONSTRAINT "inactivity_mail_kind_check" CHECK (("kind" = ANY (ARRAY['warning'::"text", 'last_reminder'::"text", 'admin_summary'::"text"]))),
    CONSTRAINT "inactivity_mail_owner" CHECK ((("kind" = 'admin_summary'::"text") = ("user_id" IS NULL))),
    CONSTRAINT "inactivity_mail_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'sending'::"text", 'sent'::"text", 'rejected'::"text", 'error'::"text"])))
);


ALTER TABLE "app_private"."inactivity_mail" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."inactivity_purge_log" (
    "run_at" timestamp with time zone NOT NULL,
    "deleted" integer NOT NULL,
    "paused" boolean NOT NULL
);


ALTER TABLE "app_private"."inactivity_purge_log" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."lens_match_hidden" (
    "lens_id" bigint NOT NULL,
    "batch" "uuid" NOT NULL,
    "hidden_by" "uuid",
    "hidden_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "app_private"."lens_match_hidden" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."lens_matches" (
    "id" bigint NOT NULL,
    "batch" "uuid" NOT NULL,
    "lens_id" bigint NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "model_id" bigint NOT NULL,
    "before" "jsonb" NOT NULL,
    "adapted_after" "text"[],
    "matched_by" "uuid",
    "matched_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "undone_at" timestamp with time zone
);


ALTER TABLE "app_private"."lens_matches" OWNER TO "postgres";


ALTER TABLE "app_private"."lens_matches" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "app_private"."lens_matches_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "app_private"."profile_identities" (
    "user_id" "uuid" NOT NULL,
    "username" "text",
    "revision" bigint DEFAULT 1 NOT NULL,
    "username_changed_at" timestamp with time zone,
    CONSTRAINT "profile_identities_check" CHECK ((("username" IS NOT NULL) OR ("username_changed_at" IS NULL))),
    CONSTRAINT "profile_identities_revision_check" CHECK (("revision" > 0))
);


ALTER TABLE "app_private"."profile_identities" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."push_outbox" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "notice_id" "uuid" NOT NULL,
    "kind" "text" NOT NULL,
    "rang_at" timestamp with time zone NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "attempts" integer DEFAULT 0 NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "sent_at" timestamp with time zone,
    "claimed_at" timestamp with time zone,
    CONSTRAINT "push_outbox_kind_check" CHECK (("kind" = ANY (ARRAY['develop_reminder'::"text", 'policy_change'::"text"]))),
    CONSTRAINT "push_outbox_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'sent'::"text", 'failed'::"text", 'skipped'::"text"])))
);


ALTER TABLE "app_private"."push_outbox" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "app_private"."username_claims" (
    "username" "text" NOT NULL,
    "state" "text" NOT NULL,
    "owner_user_id" "uuid",
    "reserved_for_user_id" "uuid",
    "held_until" timestamp with time zone,
    CONSTRAINT "username_claims_check" CHECK (((("state" = 'active'::"text") AND ("owner_user_id" IS NOT NULL) AND ("held_until" IS NULL) AND (("reserved_for_user_id" IS NULL) OR ("reserved_for_user_id" = "owner_user_id"))) OR (("state" = 'held'::"text") AND ("owner_user_id" IS NULL) AND ("held_until" IS NOT NULL) AND ("reserved_for_user_id" IS NULL)) OR (("state" = 'reserved'::"text") AND ("owner_user_id" IS NULL) AND ("held_until" IS NULL)) OR (("state" = 'blocked'::"text") AND ("owner_user_id" IS NULL) AND ("held_until" IS NULL) AND ("reserved_for_user_id" IS NULL)))),
    CONSTRAINT "username_claims_state_check" CHECK (("state" = ANY (ARRAY['active'::"text", 'held'::"text", 'reserved'::"text", 'blocked'::"text"]))),
    CONSTRAINT "username_claims_username_check" CHECK (((("char_length"("username") >= 3) AND ("char_length"("username") <= 24)) AND ("username" ~ '^[a-z0-9]+([._][a-z0-9]+)*$'::"text")))
);


ALTER TABLE "app_private"."username_claims" OWNER TO "postgres";


COMMENT ON TABLE "app_private"."username_claims" IS 'Private namespace. Held names retain only name and deadline, never previous owner.';



CREATE TABLE IF NOT EXISTS "public"."achievement_ranks" (
    "id" bigint NOT NULL,
    "user_id" "uuid" NOT NULL,
    "achievement_id" "text" NOT NULL,
    "rank" smallint NOT NULL,
    "earned_on" "date" NOT NULL,
    "seen_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "achievement_ranks_achievement_id_check" CHECK (("achievement_id" ~ '^[a-z0-9_]{2,40}$'::"text")),
    CONSTRAINT "achievement_ranks_rank_check" CHECK ((("rank" >= 0) AND ("rank" <= 5)))
);


ALTER TABLE "public"."achievement_ranks" OWNER TO "postgres";


COMMENT ON TABLE "public"."achievement_ranks" IS 'Private earned achievement ranks (0 base .. 5 platinum): the day each was earned and when its owner saw it.';



ALTER TABLE "public"."achievement_ranks" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."achievement_ranks_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."admin_action_approvals" (
    "action_id" "uuid" NOT NULL,
    "admin_user_id" "uuid" NOT NULL,
    "decision" "text" NOT NULL,
    "decided_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "admin_action_approvals_decision_check" CHECK (("decision" = ANY (ARRAY['approved'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."admin_action_approvals" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."annual_film_goals" (
    "user_id" "uuid" NOT NULL,
    "year" integer NOT NULL,
    "target_rolls" integer NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "annual_film_goals_target_rolls_check" CHECK ((("target_rolls" >= 1) AND ("target_rolls" <= 9999))),
    CONSTRAINT "annual_film_goals_year_check" CHECK ((("year" >= 2000) AND ("year" <= 2100)))
);


ALTER TABLE "public"."annual_film_goals" OWNER TO "postgres";


COMMENT ON TABLE "public"."annual_film_goals" IS 'Private per-calendar-year targets for distinct rolls finished in that year.';



ALTER TABLE "public"."camera_models" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."camera_models_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."cameras" (
    "id" bigint NOT NULL,
    "maker" "text",
    "model" "text",
    "format" "text",
    "type" "text",
    "owner_user_id" "uuid" NOT NULL,
    "mount" "text",
    "supports_interchangeable_lenses" boolean DEFAULT true NOT NULL,
    "show_in_quick_mode" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "match_key" "text" NOT NULL,
    "lens_setup_confirmed_at" timestamp with time zone,
    "frame_size" "text",
    "camera_model_id" bigint,
    "serial_number" "text",
    "nickname" "text",
    CONSTRAINT "cameras_frame_size_valid" CHECK ("app_private"."camera_frame_ok"("format", "frame_size")),
    CONSTRAINT "cameras_nickname_check" CHECK ((("nickname" IS NULL) OR (("nickname" = "btrim"("nickname")) AND (("char_length"("nickname") >= 1) AND ("char_length"("nickname") <= 40))))),
    CONSTRAINT "cameras_serial_number_check" CHECK ((("serial_number" IS NULL) OR (("char_length"("btrim"("serial_number")) >= 1) AND ("char_length"("btrim"("serial_number")) <= 64))))
);


ALTER TABLE "public"."cameras" OWNER TO "postgres";


COMMENT ON COLUMN "public"."cameras"."show_in_quick_mode" IS 'ACTIVO/INACTIVO (no solo "modo rapido"). true = la persona sigue teniendo la camara. false = la vendio o ya no la usa: sale del modo rapido y del alta rapida, pero sigue disponible en el formulario completo (un rollo se puede capturar un ano despues de dispararse) y sigue en los rollos que ya la usaron. El nombre de la columna es historico.';



COMMENT ON COLUMN "public"."cameras"."match_key" IS 'Calculada por trigger. No escribir desde el cliente.';



COMMENT ON COLUMN "public"."cameras"."frame_size" IS 'Frame size of a 120 camera (6x4.5 to 6x17). Informative only; null for any other format.';



COMMENT ON COLUMN "public"."cameras"."serial_number" IS 'Optional serial number the owner types; only the owner sees it (RLS). From 2026-11-25.';



ALTER TABLE "public"."cameras" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."cameras_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."catalog_changes" (
    "id" bigint NOT NULL,
    "entity" "text" NOT NULL,
    "entity_id" bigint NOT NULL,
    "action" "text" NOT NULL,
    "target_id" bigint,
    "before" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "after" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "moved" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "changed_by" "uuid",
    "changed_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "undone_by" "uuid",
    "undone_at" timestamp with time zone,
    CONSTRAINT "catalog_changes_action_check" CHECK (("action" = ANY (ARRAY['edit'::"text", 'merge'::"text"]))),
    CONSTRAINT "catalog_changes_entity_check" CHECK (("entity" = ANY (ARRAY['film_stock'::"text", 'manufacturer'::"text", 'lab'::"text", 'camera_model'::"text", 'lens_mount'::"text", 'lens_model'::"text"]))),
    CONSTRAINT "catalog_changes_merge_target" CHECK ((("action" = 'merge'::"text") = ("target_id" IS NOT NULL)))
);


ALTER TABLE "public"."catalog_changes" OWNER TO "postgres";


ALTER TABLE "public"."catalog_changes" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."catalog_changes_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."challenge_enrollments" (
    "user_id" "uuid" NOT NULL,
    "month" "date" NOT NULL,
    "challenge_id" "text" NOT NULL,
    "enrolled_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "challenge_enrollments_challenge_check" CHECK (("app_private"."challenge_kind"("challenge_id") = ANY (ARRAY['monthly'::"text", 'dated'::"text"]))),
    CONSTRAINT "challenge_enrollments_month_check" CHECK (("month" = ("date_trunc"('month'::"text", ("month")::timestamp with time zone))::"date"))
);


ALTER TABLE "public"."challenge_enrollments" OWNER TO "postgres";


COMMENT ON TABLE "public"."challenge_enrollments" IS 'Private sign-ups to a monthly challenge: one per account and month, only while the month is open.';



CREATE TABLE IF NOT EXISTS "public"."challenge_months" (
    "month" "date" NOT NULL,
    "challenge_id" "text" NOT NULL,
    "chosen_by" "uuid",
    "chosen_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "challenge_months_challenge_check" CHECK ((("app_private"."challenge_kind"("challenge_id") = 'monthly'::"text") OR (("app_private"."challenge_kind"("challenge_id") = 'dated'::"text") AND ("app_private"."challenge_fixed_month"("challenge_id") = ("date_part"('month'::"text", "month"))::integer)))),
    CONSTRAINT "challenge_months_month_check" CHECK (("month" = ("date_trunc"('month'::"text", ("month")::timestamp with time zone))::"date"))
);


ALTER TABLE "public"."challenge_months" OWNER TO "postgres";


COMMENT ON TABLE "public"."challenge_months" IS 'The monthly challenge an admin chose for a month. Months without a row fall back to their dated challenge, if any.';



CREATE TABLE IF NOT EXISTS "public"."challenge_period_enrollments" (
    "user_id" "uuid" NOT NULL,
    "period" "text" NOT NULL,
    "challenge_id" "text" NOT NULL,
    "enrolled_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "challenge_period_enrollments_challenge_check" CHECK (("app_private"."challenge_kind"("challenge_id") = "app_private"."challenge_period_kind"("period"))),
    CONSTRAINT "challenge_period_enrollments_period_check" CHECK (("app_private"."challenge_period_kind"("period") IS NOT NULL))
);


ALTER TABLE "public"."challenge_period_enrollments" OWNER TO "postgres";


COMMENT ON TABLE "public"."challenge_period_enrollments" IS 'Private sign-ups to a season or annual challenge: one per account and period, only while the period is open.';



CREATE TABLE IF NOT EXISTS "public"."challenge_periods" (
    "period" "text" NOT NULL,
    "challenge_id" "text" NOT NULL,
    "chosen_by" "uuid",
    "chosen_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "challenge_periods_challenge_check" CHECK (("app_private"."challenge_kind"("challenge_id") = "app_private"."challenge_period_kind"("period"))),
    CONSTRAINT "challenge_periods_period_check" CHECK (("app_private"."challenge_period_kind"("period") IS NOT NULL))
);


ALTER TABLE "public"."challenge_periods" OWNER TO "postgres";


COMMENT ON TABLE "public"."challenge_periods" IS 'The season or annual challenge an admin chose for a season (YYYY-E1..E4) or a year (YYYY). A period without a row has no challenge.';



CREATE TABLE IF NOT EXISTS "public"."challenge_stamps" (
    "id" bigint NOT NULL,
    "user_id" "uuid" NOT NULL,
    "challenge_id" "text" NOT NULL,
    "period" "text" NOT NULL,
    "earned_on" "date" NOT NULL,
    "seen_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "goal_target" integer,
    CONSTRAINT "challenge_stamps_challenge_check" CHECK (("app_private"."challenge_kind"("challenge_id") IS NOT NULL)),
    CONSTRAINT "challenge_stamps_goal_target_check" CHECK (
CASE
    WHEN ("app_private"."challenge_kind"("challenge_id") = 'goal'::"text") THEN COALESCE((("goal_target" >= 1) AND ("goal_target" <= 9999)), false)
    ELSE ("goal_target" IS NULL)
END),
    CONSTRAINT "challenge_stamps_period_check" CHECK (((("app_private"."challenge_kind"("challenge_id") = ANY (ARRAY['monthly'::"text", 'dated'::"text", 'country'::"text"])) AND ("period" ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'::"text")) OR (("app_private"."challenge_kind"("challenge_id") = ANY (ARRAY['annual'::"text", 'goal'::"text"])) AND ("period" ~ '^[0-9]{4}$'::"text")) OR (("app_private"."challenge_kind"("challenge_id") = 'semester'::"text") AND ("period" ~ '^[0-9]{4}-H[12]$'::"text")) OR (("app_private"."challenge_kind"("challenge_id") = 'season'::"text") AND ("period" ~ '^[0-9]{4}-E[1-4]$'::"text"))))
);


ALTER TABLE "public"."challenge_stamps" OWNER TO "postgres";


COMMENT ON TABLE "public"."challenge_stamps" IS 'Private challenge stamps: the period met (YYYY-MM, YYYY-E1..E4 or YYYY), the day it was met and when its owner saw it.';



COMMENT ON COLUMN "public"."challenge_stamps"."goal_target" IS 'For the Meta anual stamp only: the goal (films in the year) when it was met.';



ALTER TABLE "public"."challenge_stamps" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."challenge_stamps_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."currencies" (
    "code" character(3) NOT NULL,
    "minor_unit" smallint NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    CONSTRAINT "currencies_code_check" CHECK (("code" ~ '^[A-Z]{3}$'::"text")),
    CONSTRAINT "currencies_minor_unit_check" CHECK ((("minor_unit" >= 0) AND ("minor_unit" <= 4)))
);


ALTER TABLE "public"."currencies" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."deleted_rows" (
    "id" bigint NOT NULL,
    "tabla" "text" NOT NULL,
    "fila_id" "text" NOT NULL,
    "dueno" "uuid",
    "fila" "jsonb" NOT NULL,
    "borrado_por" "uuid",
    "borrado_en" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."deleted_rows" OWNER TO "postgres";


COMMENT ON TABLE "public"."deleted_rows" IS 'Papelera. Cada fila borrada se copia aquí ANTES de irse, salvo las que se van por cierre de cuenta (esas deben desaparecer de verdad). Las copias se borran a los 30 días (trash_purge) o al cerrar la cuenta.';



CREATE SEQUENCE IF NOT EXISTS "public"."deleted_rows_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE "public"."deleted_rows_id_seq" OWNER TO "postgres";


ALTER SEQUENCE "public"."deleted_rows_id_seq" OWNED BY "public"."deleted_rows"."id";



CREATE TABLE IF NOT EXISTS "public"."equipment_purchases" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "kind" "text" NOT NULL,
    "camera_id" bigint,
    "lens_id" bigint,
    "label" "text",
    "amount_minor" bigint,
    "currency" character(3),
    "purchased_on" "date",
    "voided_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "version" integer DEFAULT 1 NOT NULL,
    "source_item_id" bigint NOT NULL,
    CONSTRAINT "equipment_purchases_amount_has_currency" CHECK ((("amount_minor" IS NULL) = ("currency" IS NULL))),
    CONSTRAINT "equipment_purchases_amount_minor_check" CHECK ((("amount_minor" >= 0) AND ("amount_minor" <= '1000000000000'::bigint))),
    CONSTRAINT "equipment_purchases_camera_ref" CHECK ((("kind" = 'camera'::"text") OR ("camera_id" IS NULL))),
    CONSTRAINT "equipment_purchases_kind_check" CHECK (("kind" = ANY (ARRAY['camera'::"text", 'lens'::"text"]))),
    CONSTRAINT "equipment_purchases_lens_ref" CHECK ((("kind" = 'lens'::"text") OR ("lens_id" IS NULL))),
    CONSTRAINT "equipment_purchases_something_known" CHECK ((("amount_minor" IS NOT NULL) OR ("purchased_on" IS NOT NULL)))
);


ALTER TABLE "public"."equipment_purchases" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."film_purchases" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "film_stock_id" bigint,
    "format" integer,
    "quantity" integer NOT NULL,
    "unit_price_minor" bigint,
    "currency" character(3),
    "purchased_on" "date",
    "voided_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "version" integer DEFAULT 1 NOT NULL,
    "origin" "text" DEFAULT 'inventory'::"text" NOT NULL,
    "roll_id" bigint,
    "source_roll_id" bigint,
    "roll_code" "text",
    CONSTRAINT "film_purchases_inventory_line" CHECK ((("origin" = 'roll'::"text") OR (("film_stock_id" IS NOT NULL) AND ("format" = ANY (ARRAY[35, 120, 110, 8, 16, 45]))))),
    CONSTRAINT "film_purchases_origin_check" CHECK (("origin" = ANY (ARRAY['inventory'::"text", 'roll'::"text"]))),
    CONSTRAINT "film_purchases_price_has_currency" CHECK ((("unit_price_minor" IS NULL) = ("currency" IS NULL))),
    CONSTRAINT "film_purchases_quantity_check" CHECK ((("quantity" >= 1) AND ("quantity" <= 9999))),
    CONSTRAINT "film_purchases_roll_only_for_roll" CHECK ((("origin" = 'roll'::"text") OR ("roll_id" IS NULL))),
    CONSTRAINT "film_purchases_roll_single_unit" CHECK ((("origin" = 'inventory'::"text") OR ("quantity" = 1))),
    CONSTRAINT "film_purchases_roll_source" CHECK ((("origin" = 'roll'::"text") = ("source_roll_id" IS NOT NULL))),
    CONSTRAINT "film_purchases_unit_price_minor_check" CHECK ((("unit_price_minor" >= 0) AND ("unit_price_minor" <= '1000000000000'::bigint)))
);


ALTER TABLE "public"."film_purchases" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."lab_charges" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "roll_id" bigint,
    "kind" "text" NOT NULL,
    "amount_minor" bigint NOT NULL,
    "currency" character(3) NOT NULL,
    "charged_on" "date",
    "lab_id" bigint,
    "roll_code" "text",
    "voided_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "version" integer DEFAULT 1 NOT NULL,
    "source_roll_id" bigint NOT NULL,
    CONSTRAINT "lab_charges_amount_minor_check" CHECK ((("amount_minor" >= 0) AND ("amount_minor" <= '1000000000000'::bigint))),
    CONSTRAINT "lab_charges_kind_check" CHECK (("kind" = ANY (ARRAY['dev_scan'::"text", 'dev'::"text", 'scan'::"text"])))
);


ALTER TABLE "public"."lab_charges" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."labs" (
    "id" bigint NOT NULL,
    "name" "text" NOT NULL,
    "match_key" "text",
    "city" "text",
    "country" "text",
    "country_code" "text",
    "self_processed" boolean DEFAULT false NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "instagram" "text",
    "place_id" "text",
    "address" "text",
    "website" "text",
    "accepts_mail" boolean DEFAULT false NOT NULL,
    "services" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "formats" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "processes" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "reviewed_by" "uuid",
    "reviewed_at" timestamp with time zone,
    "merged_into_id" bigint,
    CONSTRAINT "labs_formats_vocab" CHECK (("formats" <@ ARRAY['35mm'::"text", '120'::"text", 'large'::"text", '110'::"text", 'aps'::"text", 'super8'::"text", '8mm'::"text", '16mm'::"text"])),
    CONSTRAINT "labs_instagram_handle" CHECK ((("instagram" IS NULL) OR ("btrim"("instagram") = ''::"text") OR ("instagram" ~ '^@?[A-Za-z0-9._]{1,30}$'::"text"))),
    CONSTRAINT "labs_processes_vocab" CHECK (("processes" <@ ARRAY['c41'::"text", 'e6'::"text", 'bw'::"text", 'ecn2'::"text"])),
    CONSTRAINT "labs_services_vocab" CHECK (("services" <@ ARRAY['develop'::"text", 'scan'::"text", 'print'::"text"])),
    CONSTRAINT "labs_status_vocab" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."labs" OWNER TO "postgres";


COMMENT ON COLUMN "public"."labs"."address" IS 'Dirección de calle. Se usa con place_id para abrir Maps.';



COMMENT ON COLUMN "public"."labs"."website" IS 'URL del sitio. Sin teléfono a propósito: el móvil de un lab pequeño suele ser personal.';



COMMENT ON COLUMN "public"."labs"."accepts_mail" IS 'Recibe rollos por correo. Permite usar un lab de otra ciudad.';



COMMENT ON COLUMN "public"."labs"."services" IS 'Qué hacen, independiente de la química. Vocabulario cerrado: develop · scan · print.';



COMMENT ON COLUMN "public"."labs"."formats" IS 'Tamaños que aceptan. Cerrado: 35mm · 120 · large · 110 · aps · super8 · 8mm · 16mm.';



COMMENT ON COLUMN "public"."labs"."processes" IS 'Química que procesan. Vocabulario cerrado: c41 · e6 · bw · ecn2.';



COMMENT ON COLUMN "public"."labs"."merged_into_id" IS 'Si este lab se fusionó dentro de otro, cuál. Va junto a active=false.';



CREATE TABLE IF NOT EXISTS "public"."rolls" (
    "id" bigint NOT NULL,
    "code" "text" NOT NULL,
    "film_stock_id" bigint,
    "iso_pushed" integer,
    "format" integer,
    "exp_count" integer,
    "exp_taken" integer,
    "fresh" boolean,
    "push_pull" "text",
    "camera_id" bigint,
    "lens" "text",
    "locations" "text"[] DEFAULT '{}'::"text"[],
    "photo_types" "text"[] DEFAULT '{}'::"text"[],
    "started" "date",
    "finished" "date",
    "status" "text",
    "dev_lab_id" bigint,
    "scan_lab_id" bigint,
    "rating" integer,
    "notes" "text",
    "created_at" timestamp with time zone DEFAULT "now"(),
    "updated_at" timestamp with time zone DEFAULT "now"(),
    "tags" "text"[],
    "owner_user_id" "uuid" NOT NULL,
    "lens_id" bigint,
    "marked_to_develop_at" timestamp with time zone,
    "last_reminder_sent_at" timestamp with time zone,
    "client_uuid" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "expiration_year" integer,
    "expiration_date" "public"."film_expiration_date",
    "camera_snapshot" "jsonb",
    "lens_snapshot" "jsonb",
    "film_refrigerated" boolean DEFAULT false NOT NULL,
    "film_respooled" boolean DEFAULT false NOT NULL,
    "place_ids" bigint[] DEFAULT '{}'::bigint[] NOT NULL,
    "in_lab_on" "date",
    "developed_on" "date",
    "archived_on" "date",
    CONSTRAINT "rolls_camera_snapshot_v1" CHECK (((("camera_snapshot" IS NULL) OR (("jsonb_typeof"("camera_snapshot") = 'object'::"text") AND (("camera_snapshot" -> 'version'::"text") = '1'::"jsonb") AND ("jsonb_typeof"(("camera_snapshot" -> 'display_name'::"text")) = 'string'::"text") AND ("length"("btrim"(("camera_snapshot" ->> 'display_name'::"text"))) > 0))) IS TRUE)),
    CONSTRAINT "rolls_exp_count_max" CHECK ((("exp_count" IS NULL) OR ("exp_count" <= 100))),
    CONSTRAINT "rolls_exp_count_positive" CHECK ((("exp_count" IS NULL) OR ("exp_count" >= 1))),
    CONSTRAINT "rolls_exp_taken_max" CHECK ((("exp_taken" IS NULL) OR ("exp_taken" <= 100))),
    CONSTRAINT "rolls_exp_taken_not_negative" CHECK ((("exp_taken" IS NULL) OR ("exp_taken" >= 0))),
    CONSTRAINT "rolls_expiration_year_valid" CHECK ((("expiration_year" IS NULL) OR (("fresh" IS FALSE) AND (("expiration_year" >= 1000) AND ("expiration_year" <= 9999))))),
    CONSTRAINT "rolls_iso_pushed_positive" CHECK ((("iso_pushed" IS NULL) OR ("iso_pushed" >= 1))),
    CONSTRAINT "rolls_lens_snapshot_v1" CHECK (((("lens_snapshot" IS NULL) OR (("jsonb_typeof"("lens_snapshot") = 'object'::"text") AND (("lens_snapshot" -> 'version'::"text") = '1'::"jsonb") AND ("jsonb_typeof"(("lens_snapshot" -> 'display_name'::"text")) = 'string'::"text") AND ("length"("btrim"(("lens_snapshot" ->> 'display_name'::"text"))) > 0))) IS TRUE)),
    CONSTRAINT "rolls_rating_check" CHECK ((("rating" >= 0) AND ("rating" <= 5))),
    CONSTRAINT "rolls_status_allowed" CHECK (("status" = ANY (ARRAY['In Camera'::"text", 'To Develop'::"text", 'In Development'::"text", 'Developed'::"text", 'Archived'::"text"])))
);


ALTER TABLE "public"."rolls" OWNER TO "postgres";


COMMENT ON COLUMN "public"."rolls"."marked_to_develop_at" IS 'Timestamp when status was set to to_develop. Auto-managed by trigger. Used by check-overdue-rolls cron.';



COMMENT ON COLUMN "public"."rolls"."client_uuid" IS 'Permanent id of the film: made by the app when it creates one offline, here otherwise. The QR of a printed label points to it, so it never changes.';



COMMENT ON COLUMN "public"."rolls"."expiration_year" IS 'Optional expiration year for a film explicitly marked expired when used. No inference from the current date.';



COMMENT ON COLUMN "public"."rolls"."expiration_date" IS 'Printed partial expiration: year with optional month. Independent of condition when used. Never invents a day or missing month.';



COMMENT ON COLUMN "public"."rolls"."camera_snapshot" IS 'La camara tal como era al borrarla (v1: display_name, maker, model, format, type, mount, interchangeable, camera_id original, frozen_at). Null mientras exista. Solo la escribe el servidor; elegir otra camara la borra.';



COMMENT ON COLUMN "public"."rolls"."lens_snapshot" IS 'El lente tal como era al borrarlo (v1, como roll_exposures.lens_snapshot, mas lens_id original y frozen_at). Null mientras exista. Solo la escribe el servidor; elegir otro lente o escribir otro texto de lente la borra.';



CREATE OR REPLACE VIEW "public"."expense_origins" WITH ("security_invoker"='true') AS
 SELECT
        CASE "p"."origin"
            WHEN 'roll'::"text" THEN 'film_roll'::"text"
            ELSE 'film_purchase'::"text"
        END AS "source",
    "p"."id",
    "p"."version",
    "p"."owner_user_id",
    'film'::"text" AS "category",
    ("p"."unit_price_minor" * "p"."quantity") AS "amount_minor",
    ("p"."currency")::"text" AS "currency",
    "p"."purchased_on" AS "paid_on",
    "p"."quantity",
    "p"."unit_price_minor",
        CASE
            WHEN ("r"."id" IS NOT NULL) THEN "r"."film_stock_id"
            ELSE "p"."film_stock_id"
        END AS "film_stock_id",
        CASE
            WHEN ("r"."id" IS NOT NULL) THEN "r"."format"
            ELSE "p"."format"
        END AS "format",
    "p"."roll_id",
    NULL::bigint AS "lab_id",
    NULL::bigint AS "camera_id",
    NULL::bigint AS "lens_id",
    NULLIF("btrim"(((COALESCE("fs"."manufacturer", ''::"text") || ' '::"text") || COALESCE("fs"."name", ''::"text"))), ''::"text") AS "label",
        CASE
            WHEN ("r"."id" IS NOT NULL) THEN "r"."code"
            ELSE "p"."roll_code"
        END AS "roll_code"
   FROM (("public"."film_purchases" "p"
     LEFT JOIN "public"."rolls" "r" ON ((("r"."id" = "p"."roll_id") AND ("p"."origin" = 'roll'::"text"))))
     LEFT JOIN "public"."film_stocks" "fs" ON (("fs"."id" =
        CASE
            WHEN ("r"."id" IS NOT NULL) THEN "r"."film_stock_id"
            ELSE "p"."film_stock_id"
        END)))
  WHERE (("p"."voided_at" IS NULL) AND ("p"."unit_price_minor" IS NOT NULL))
UNION ALL
 SELECT 'lab'::"text" AS "source",
    "c"."id",
    "c"."version",
    "c"."owner_user_id",
    "c"."kind" AS "category",
    "c"."amount_minor",
    ("c"."currency")::"text" AS "currency",
    "c"."charged_on" AS "paid_on",
    NULL::integer AS "quantity",
    NULL::bigint AS "unit_price_minor",
    NULL::bigint AS "film_stock_id",
    NULL::integer AS "format",
    "c"."roll_id",
    COALESCE("l"."merged_into_id", "k"."lab_id") AS "lab_id",
    NULL::bigint AS "camera_id",
    NULL::bigint AS "lens_id",
    COALESCE("lm"."name", "l"."name") AS "label",
    COALESCE("r"."code", "c"."roll_code") AS "roll_code"
   FROM (((("public"."lab_charges" "c"
     LEFT JOIN "public"."rolls" "r" ON (("r"."id" = "c"."roll_id")))
     CROSS JOIN LATERAL ( SELECT
                CASE
                    WHEN ("r"."id" IS NULL) THEN "c"."lab_id"
                    WHEN ("c"."kind" = 'scan'::"text") THEN "r"."scan_lab_id"
                    WHEN ("c"."kind" = 'dev'::"text") THEN "r"."dev_lab_id"
                    ELSE COALESCE("r"."dev_lab_id", "r"."scan_lab_id")
                END AS "lab_id") "k")
     LEFT JOIN "public"."labs" "l" ON (("l"."id" = "k"."lab_id")))
     LEFT JOIN "public"."labs" "lm" ON (("lm"."id" = "l"."merged_into_id")))
  WHERE ("c"."voided_at" IS NULL)
UNION ALL
 SELECT 'equipment'::"text" AS "source",
    "e"."id",
    "e"."version",
    "e"."owner_user_id",
    "e"."kind" AS "category",
    "e"."amount_minor",
    ("e"."currency")::"text" AS "currency",
    "e"."purchased_on" AS "paid_on",
    NULL::integer AS "quantity",
    NULL::bigint AS "unit_price_minor",
    NULL::bigint AS "film_stock_id",
    NULL::integer AS "format",
    NULL::bigint AS "roll_id",
    NULL::bigint AS "lab_id",
    "e"."camera_id",
    "e"."lens_id",
    COALESCE(NULLIF("btrim"(((COALESCE("cam"."maker", "ln"."maker", ''::"text") || ' '::"text") || COALESCE("cam"."model", "ln"."model", ''::"text"))), ''::"text"), "e"."label") AS "label",
    NULL::"text" AS "roll_code"
   FROM (("public"."equipment_purchases" "e"
     LEFT JOIN "public"."cameras" "cam" ON (("cam"."id" = "e"."camera_id")))
     LEFT JOIN "public"."lenses" "ln" ON (("ln"."id" = "e"."lens_id")))
  WHERE (("e"."voided_at" IS NULL) AND ("e"."amount_minor" IS NOT NULL));


ALTER VIEW "public"."expense_origins" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."expense_currencies" WITH ("security_invoker"='true') AS
 SELECT DISTINCT "owner_user_id",
    "currency"
   FROM "public"."expense_origins";


ALTER VIEW "public"."expense_currencies" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."film_inventory_lines" WITH ("security_invoker"='true') AS
 WITH "available_units" AS (
         SELECT "u"."owner_user_id",
            "u"."film_stock_id",
            "u"."format",
            "u"."expiration_date",
                CASE
                    WHEN ("u"."expiration_date" IS NULL) THEN "u"."declared_fresh"
                    ELSE NULL::boolean
                END AS "line_declared_fresh",
            "u"."refrigerated",
            "u"."respooled",
            "p"."unit_price_minor",
            "p"."currency"
           FROM ("public"."film_units" "u"
             LEFT JOIN "public"."film_purchases" "p" ON (("p"."id" = "u"."purchase_id")))
          WHERE ("u"."status" = 'available'::"text")
        ), "per_currency" AS (
         SELECT "available_units"."owner_user_id",
            "available_units"."film_stock_id",
            "available_units"."format",
            "available_units"."expiration_date",
            "available_units"."line_declared_fresh",
            "available_units"."refrigerated",
            "available_units"."respooled",
            "available_units"."currency",
            ("count"(*))::integer AS "units",
            "min"("available_units"."unit_price_minor") AS "min_minor",
            "max"("available_units"."unit_price_minor") AS "max_minor",
            ("round"("avg"("available_units"."unit_price_minor")))::bigint AS "avg_minor"
           FROM "available_units"
          WHERE ("available_units"."currency" IS NOT NULL)
          GROUP BY "available_units"."owner_user_id", "available_units"."film_stock_id", "available_units"."format", "available_units"."expiration_date", "available_units"."line_declared_fresh", "available_units"."refrigerated", "available_units"."respooled", "available_units"."currency"
        )
 SELECT "owner_user_id",
    "film_stock_id",
    "format",
    "expiration_date",
    "line_declared_fresh",
    ("count"(*))::integer AS "available",
    ("count"(*) FILTER (WHERE ("currency" IS NULL)))::integer AS "unpriced",
    COALESCE(( SELECT "jsonb_agg"("jsonb_build_object"('currency', "c"."currency", 'units', "c"."units", 'min_minor', "c"."min_minor", 'max_minor', "c"."max_minor", 'avg_minor', "c"."avg_minor") ORDER BY "c"."currency") AS "jsonb_agg"
           FROM "per_currency" "c"
          WHERE (("c"."owner_user_id" = "l"."owner_user_id") AND ("c"."film_stock_id" = "l"."film_stock_id") AND ("c"."format" = "l"."format") AND (NOT ("c"."expiration_date" IS DISTINCT FROM "l"."expiration_date")) AND (NOT ("c"."line_declared_fresh" IS DISTINCT FROM "l"."line_declared_fresh")) AND ("c"."refrigerated" = "l"."refrigerated") AND ("c"."respooled" = "l"."respooled"))), '[]'::"jsonb") AS "prices",
    "refrigerated",
    "respooled"
   FROM "available_units" "l"
  GROUP BY "owner_user_id", "film_stock_id", "format", "expiration_date", "line_declared_fresh", "refrigerated", "respooled";


ALTER VIEW "public"."film_inventory_lines" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."film_purchase_status" AS
SELECT
    NULL::"uuid" AS "purchase_id",
    NULL::"uuid" AS "owner_user_id",
    NULL::bigint AS "film_stock_id",
    NULL::integer AS "format",
    NULL::integer AS "quantity",
    NULL::bigint AS "unit_price_minor",
    NULL::character(3) AS "currency",
    NULL::"date" AS "purchased_on",
    NULL::timestamp with time zone AS "voided_at",
    NULL::integer AS "version",
    NULL::timestamp with time zone AS "created_at",
    NULL::integer AS "available",
    NULL::integer AS "loaded",
    NULL::integer AS "removed";


ALTER VIEW "public"."film_purchase_status" OWNER TO "postgres";


ALTER TABLE "public"."film_stocks" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."film_stocks_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."finance_preferences" (
    "user_id" "uuid" NOT NULL,
    "default_currency" character(3) NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."finance_preferences" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."frame_tags" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "roll_id" "text" NOT NULL,
    "frame_start" integer NOT NULL,
    "frame_end" integer NOT NULL,
    "tag" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"()
);


ALTER TABLE "public"."frame_tags" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."gear_merges" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "kind" "text" NOT NULL,
    "kept_id" bigint NOT NULL,
    "absorbed_id" bigint NOT NULL,
    "absorbed_name" "text" NOT NULL,
    "absorbed" "jsonb" NOT NULL,
    "moved" "jsonb" NOT NULL,
    "merged_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "gear_merges_check" CHECK (("kept_id" <> "absorbed_id")),
    CONSTRAINT "gear_merges_kind_check" CHECK (("kind" = ANY (ARRAY['camera'::"text", 'lens'::"text"])))
);


ALTER TABLE "public"."gear_merges" OWNER TO "postgres";


COMMENT ON TABLE "public"."gear_merges" IS 'A piece joined into another of its owner: what it was and what moved, to undo it within 30 days. Written only by gear_merge and gear_merge_undo.';



CREATE TABLE IF NOT EXISTS "public"."inbox_accounts" (
    "user_id" "uuid" NOT NULL,
    "activated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "last_evaluated_on" "date",
    "admin_read_at" timestamp with time zone,
    "last_error" "text",
    "last_error_at" timestamp with time zone
);


ALTER TABLE "public"."inbox_accounts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."inbox_develop_rings" (
    "roll_id" bigint NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "started_at" timestamp with time zone NOT NULL,
    "rings" smallint DEFAULT 0 NOT NULL,
    CONSTRAINT "inbox_develop_rings_rings_check" CHECK ((("rings" >= 0) AND ("rings" <= 2)))
);


ALTER TABLE "public"."inbox_develop_rings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."inbox_notices" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "kind" "text" NOT NULL,
    "roll_id" bigint,
    "camera_id" bigint,
    "policy_id" "uuid",
    "detected_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "shown_at" timestamp with time zone,
    "rang_at" timestamp with time zone,
    "read_at" timestamp with time zone,
    "first_opened_at" timestamp with time zone,
    "resolved_at" timestamp with time zone,
    "dismissed_at" timestamp with time zone,
    CONSTRAINT "inbox_notices_kind_check" CHECK (("kind" = ANY (ARRAY['develop_reminder'::"text", 'missing_camera'::"text", 'missing_lens'::"text", 'missing_lab'::"text", 'camera_lens_question'::"text", 'backlog_incomplete'::"text", 'policy_change'::"text", 'choose_username'::"text"]))),
    CONSTRAINT "inbox_notices_subject" CHECK (
CASE
    WHEN ("kind" = 'camera_lens_question'::"text") THEN (("roll_id" IS NULL) AND ("camera_id" IS NOT NULL) AND ("policy_id" IS NULL))
    WHEN ("kind" = 'policy_change'::"text") THEN (("roll_id" IS NULL) AND ("camera_id" IS NULL) AND ("policy_id" IS NOT NULL))
    WHEN ("kind" = ANY (ARRAY['develop_reminder'::"text", 'backlog_incomplete'::"text", 'choose_username'::"text"])) THEN (("roll_id" IS NULL) AND ("camera_id" IS NULL) AND ("policy_id" IS NULL))
    ELSE (("roll_id" IS NOT NULL) AND ("camera_id" IS NULL) AND ("policy_id" IS NULL))
END)
);


ALTER TABLE "public"."inbox_notices" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."inbox_policy_notices" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "title_es" "text" NOT NULL,
    "title_en" "text" NOT NULL,
    "summary_es" "text" NOT NULL,
    "summary_en" "text" NOT NULL,
    "url" "text" NOT NULL,
    "effective_on" "date" NOT NULL,
    "published_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "published_by" "uuid",
    CONSTRAINT "inbox_policy_notices_url_check" CHECK (("url" ~~ 'https://%'::"text"))
);


ALTER TABLE "public"."inbox_policy_notices" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."inbox_seen_keys" (
    "user_id" "uuid" NOT NULL,
    "key" "text" NOT NULL,
    "seen_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "inbox_seen_keys_key_check" CHECK (("key" ~ '^[a-z0-9._:-]{1,100}$'::"text"))
);


ALTER TABLE "public"."inbox_seen_keys" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."inventory_commands" (
    "command_id" "uuid" NOT NULL,
    "owner_user_id" "uuid" NOT NULL,
    "kind" "text" NOT NULL,
    "request_hash" "text" NOT NULL,
    "result" "jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."inventory_commands" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."lab_merges" (
    "id" bigint NOT NULL,
    "absorbed_lab_id" bigint NOT NULL,
    "canonical_lab_id" bigint NOT NULL,
    "moved" "jsonb" DEFAULT '[]'::"jsonb" NOT NULL,
    "merged_by" "uuid" NOT NULL,
    "merged_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "undone_by" "uuid",
    "undone_at" timestamp with time zone,
    CONSTRAINT "lab_merges_distintos" CHECK (("absorbed_lab_id" <> "canonical_lab_id"))
);


ALTER TABLE "public"."lab_merges" OWNER TO "postgres";


CREATE SEQUENCE IF NOT EXISTS "public"."lab_merges_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE "public"."lab_merges_id_seq" OWNER TO "postgres";


ALTER SEQUENCE "public"."lab_merges_id_seq" OWNED BY "public"."lab_merges"."id";



ALTER TABLE "public"."labs" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."labs_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."landmarks" (
    "id" bigint NOT NULL,
    "list" "text" NOT NULL,
    "site_key" "text" NOT NULL,
    "name_es" "text" NOT NULL,
    "name_en" "text" NOT NULL,
    "lat" double precision NOT NULL,
    "lng" double precision NOT NULL,
    "radius_m" integer NOT NULL,
    "country_code" "text",
    CONSTRAINT "landmarks_country_code_check" CHECK (("country_code" ~ '^[A-Z]{2}$'::"text")),
    CONSTRAINT "landmarks_lat_check" CHECK ((("lat" >= ('-90'::integer)::double precision) AND ("lat" <= (90)::double precision))),
    CONSTRAINT "landmarks_list_check" CHECK (("list" = ANY (ARRAY['capital'::"text", 'wonder'::"text", 'ancient_wonder'::"text", 'postcard'::"text", 'world_cup'::"text", 'world_heritage'::"text", 'archaeology'::"text", 'magic_town'::"text", 'sacred'::"text"]))),
    CONSTRAINT "landmarks_lng_check" CHECK ((("lng" >= ('-180'::integer)::double precision) AND ("lng" <= (180)::double precision))),
    CONSTRAINT "landmarks_name_en_check" CHECK ((("length"("btrim"("name_en")) >= 1) AND ("length"("btrim"("name_en")) <= 120))),
    CONSTRAINT "landmarks_name_es_check" CHECK ((("length"("btrim"("name_es")) >= 1) AND ("length"("btrim"("name_es")) <= 120))),
    CONSTRAINT "landmarks_radius_check" CHECK ((("radius_m" >= 50) AND ("radius_m" <= 50000))),
    CONSTRAINT "landmarks_site_key_check" CHECK (("site_key" ~ '^[a-z0-9_]{2,60}$'::"text"))
);


ALTER TABLE "public"."landmarks" OWNER TO "postgres";


COMMENT ON TABLE "public"."landmarks" IS 'Public lists place achievements count against: one row per point of a site; a photo within radius_m of a point is at the site. No account data.';



ALTER TABLE "public"."landmarks" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."landmarks_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



ALTER TABLE "public"."lens_models" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."lens_models_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



ALTER TABLE "public"."lens_mounts" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."lens_mounts_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



ALTER TABLE "public"."lenses" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."lenses_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



ALTER TABLE "public"."manufacturers" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."manufacturers_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."places" (
    "id" bigint NOT NULL,
    "owner_user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "kind" "text" NOT NULL,
    "label" "text" NOT NULL,
    "names" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "lat" double precision,
    "lng" double precision,
    "country_code" "text",
    "apple_id" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "category" "text",
    CONSTRAINT "places_category_check" CHECK (("category" ~ '^[a-z][a-zA-Z]{1,40}$'::"text")),
    CONSTRAINT "places_country_code_check" CHECK (("country_code" ~ '^[A-Z]{2}$'::"text")),
    CONSTRAINT "places_kind_check" CHECK (("kind" = ANY (ARRAY['map'::"text", 'own'::"text"]))),
    CONSTRAINT "places_label_check" CHECK ((("btrim"("label") <> ''::"text") AND ("label" = "btrim"("label")))),
    CONSTRAINT "places_lat_check" CHECK ((("lat" >= ('-90'::integer)::double precision) AND ("lat" <= (90)::double precision))),
    CONSTRAINT "places_lng_check" CHECK ((("lng" >= ('-180'::integer)::double precision) AND ("lng" <= (180)::double precision))),
    CONSTRAINT "places_map_has_coordinates" CHECK ((("kind" = 'own'::"text") OR (("lat" IS NOT NULL) AND ("lng" IS NOT NULL)))),
    CONSTRAINT "places_names_check" CHECK (("jsonb_typeof"("names") = 'object'::"text"))
);


ALTER TABLE "public"."places" OWNER TO "postgres";


COMMENT ON COLUMN "public"."places"."category" IS 'Apple Maps point-of-interest category (beach, museum, nationalPark…), or null.';



ALTER TABLE "public"."places" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."places_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."private_app_config" (
    "config_key" "text" NOT NULL,
    "config_value" "text" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."private_app_config" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."profile_preferences" (
    "user_id" "uuid" NOT NULL,
    "alias" "text",
    "bio" "text",
    "favorite_film_stock_id" bigint,
    "favorite_camera_id" bigint,
    "favorite_lens_id" bigint,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "featured_achievements" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    CONSTRAINT "profile_preferences_alias_check" CHECK ((("alias" IS NULL) OR ((("char_length"("alias") >= 1) AND ("char_length"("alias") <= 40)) AND ("alias" = "btrim"("alias"))))),
    CONSTRAINT "profile_preferences_bio_check" CHECK ((("bio" IS NULL) OR ((("char_length"("bio") >= 1) AND ("char_length"("bio") <= 160)) AND ("bio" = "btrim"("bio"))))),
    CONSTRAINT "profile_preferences_featured_achievements_check" CHECK ("app_private"."valid_featured_achievements"("featured_achievements"))
);


ALTER TABLE "public"."profile_preferences" OWNER TO "postgres";


COMMENT ON TABLE "public"."profile_preferences" IS 'Private owner-selected profile content. Never expose this table for social profile reads.';



COMMENT ON COLUMN "public"."profile_preferences"."featured_achievements" IS 'Up to three achievement ids the owner chose to feature, in order.';



CREATE TABLE IF NOT EXISTS "public"."push_log" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid",
    "type" "text" NOT NULL,
    "title" "text" NOT NULL,
    "body" "text" NOT NULL,
    "deeplink" "text",
    "status" "text" NOT NULL,
    "fcm_response_code" integer,
    "created_at" timestamp with time zone DEFAULT "now"(),
    CONSTRAINT "push_log_status_check" CHECK (("status" = ANY (ARRAY['sent'::"text", 'failed'::"text", 'opted_out'::"text"])))
);


ALTER TABLE "public"."push_log" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."roll_film_origin" WITH ("security_invoker"='true') AS
 SELECT "u"."roll_id",
    "u"."id" AS "unit_id",
    "u"."purchase_id",
    "u"."film_stock_id",
    "u"."format",
    "u"."expiration_date",
    "p"."unit_price_minor",
    "p"."currency",
    "p"."purchased_on",
    "u"."loaded_on",
    "u"."owner_user_id",
    'inventory'::"text" AS "origin",
    "p"."version" AS "purchase_version"
   FROM ("public"."film_units" "u"
     LEFT JOIN "public"."film_purchases" "p" ON (("p"."id" = "u"."purchase_id")))
  WHERE (("u"."status" = 'loaded'::"text") AND ("u"."roll_id" IS NOT NULL))
UNION ALL
 SELECT "r"."id" AS "roll_id",
    NULL::"uuid" AS "unit_id",
    "p"."id" AS "purchase_id",
    "r"."film_stock_id",
    "r"."format",
    ("r"."expiration_date")::"jsonb" AS "expiration_date",
    "p"."unit_price_minor",
    "p"."currency",
    "p"."purchased_on",
    NULL::"date" AS "loaded_on",
    "p"."owner_user_id",
    'roll'::"text" AS "origin",
    "p"."version" AS "purchase_version"
   FROM ("public"."film_purchases" "p"
     JOIN "public"."rolls" "r" ON (("r"."id" = "p"."roll_id")))
  WHERE (("p"."origin" = 'roll'::"text") AND ("p"."voided_at" IS NULL));


ALTER VIEW "public"."roll_film_origin" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."roll_costs" WITH ("security_invoker"='true') AS
 WITH "film" AS (
         SELECT "o"."roll_id",
            "o"."owner_user_id",
            "o"."unit_price_minor",
            "o"."currency",
            "jsonb_build_object"('origin', "o"."origin", 'purchase_id', "o"."purchase_id", 'unit_price_minor', "o"."unit_price_minor", 'currency', "o"."currency", 'purchased_on', "o"."purchased_on", 'version', "o"."purchase_version") AS "film"
           FROM "public"."roll_film_origin" "o"
        ), "lab" AS (
         SELECT "c"."roll_id",
            "c"."owner_user_id",
            "jsonb_agg"("jsonb_build_object"('id', "c"."id", 'kind', "c"."kind", 'amount_minor', "c"."amount_minor", 'currency', "c"."currency", 'charged_on', "c"."charged_on", 'version', "c"."version", 'lab_id',
                CASE "c"."kind"
                    WHEN 'scan'::"text" THEN "r"."scan_lab_id"
                    WHEN 'dev'::"text" THEN "r"."dev_lab_id"
                    ELSE COALESCE("r"."dev_lab_id", "r"."scan_lab_id")
                END) ORDER BY ("array_position"(ARRAY['dev_scan'::"text", 'dev'::"text", 'scan'::"text"], "c"."kind"))) AS "lab"
           FROM ("public"."lab_charges" "c"
             JOIN "public"."rolls" "r" ON (("r"."id" = "c"."roll_id")))
          WHERE ("c"."voided_at" IS NULL)
          GROUP BY "c"."roll_id", "c"."owner_user_id"
        ), "amounts" AS (
         SELECT "film"."roll_id",
            "film"."currency",
            "film"."unit_price_minor" AS "amount_minor"
           FROM "film"
          WHERE ("film"."unit_price_minor" IS NOT NULL)
        UNION ALL
         SELECT "c"."roll_id",
            "c"."currency",
            "c"."amount_minor"
           FROM "public"."lab_charges" "c"
          WHERE (("c"."voided_at" IS NULL) AND ("c"."roll_id" IS NOT NULL))
        ), "totals" AS (
         SELECT "t_1"."roll_id",
            "jsonb_agg"("jsonb_build_object"('currency', "t_1"."currency", 'amount_minor', "t_1"."amount_minor") ORDER BY "t_1"."currency") AS "totals"
           FROM ( SELECT "amounts"."roll_id",
                    "amounts"."currency",
                    ("sum"("amounts"."amount_minor"))::bigint AS "amount_minor"
                   FROM "amounts"
                  GROUP BY "amounts"."roll_id", "amounts"."currency") "t_1"
          GROUP BY "t_1"."roll_id"
        )
 SELECT COALESCE("f"."roll_id", "l"."roll_id") AS "roll_id",
    COALESCE("f"."owner_user_id", "l"."owner_user_id") AS "owner_user_id",
    "f"."film",
    COALESCE("l"."lab", '[]'::"jsonb") AS "lab",
    COALESCE("t"."totals", '[]'::"jsonb") AS "totals"
   FROM (("film" "f"
     FULL JOIN "lab" "l" ON (("l"."roll_id" = "f"."roll_id")))
     LEFT JOIN "totals" "t" ON (("t"."roll_id" = COALESCE("f"."roll_id", "l"."roll_id"))));


ALTER VIEW "public"."roll_costs" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."roll_exposures" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "roll_id" bigint NOT NULL,
    "frame_number" integer NOT NULL,
    "apertura" "text",
    "shutter_speed" "text",
    "tripie" boolean,
    "filtros" boolean,
    "flash" boolean,
    "luz_natural" boolean,
    "multiple_exposures" boolean,
    "notes" "text",
    "captured_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "lens_id" bigint,
    "lens_source" "text",
    "lens_snapshot" "jsonb",
    "location_lat" double precision,
    "location_lng" double precision,
    "location_accuracy_m" real,
    "location_source" "text",
    "location_at" timestamp with time zone,
    "location_name" "text",
    "location_area" "text",
    "location_country_code" "text",
    CONSTRAINT "exposure_lens_contract" CHECK ((((("lens_source" IS NULL) AND ("lens_id" IS NULL) AND ("lens_snapshot" IS NULL)) OR (("lens_source" = ANY (ARRAY['unknown'::"text", 'fixed_camera'::"text"])) AND ("lens_id" IS NULL) AND ("lens_snapshot" IS NULL)) OR (("lens_source" = ANY (ARRAY['roll_default'::"text", 'frame_selected'::"text"])) AND ("lens_snapshot" IS NOT NULL) AND ("jsonb_typeof"("lens_snapshot") = 'object'::"text") AND (("lens_snapshot" -> 'version'::"text") = '1'::"jsonb") AND ("jsonb_typeof"(("lens_snapshot" -> 'display_name'::"text")) = 'string'::"text") AND ("length"(TRIM(BOTH FROM ("lens_snapshot" ->> 'display_name'::"text"))) > 0))) IS TRUE)),
    CONSTRAINT "exposure_lens_snapshot_keys" CHECK ((("lens_snapshot" IS NULL) OR (("lens_snapshot" ? 'version'::"text") AND ("lens_snapshot" ? 'display_name'::"text")))),
    CONSTRAINT "exposure_lens_source" CHECK ((("lens_source" IS NULL) OR ("lens_source" = ANY (ARRAY['roll_default'::"text", 'frame_selected'::"text", 'unknown'::"text", 'fixed_camera'::"text"])))),
    CONSTRAINT "roll_exposures_frame_number_check" CHECK (("frame_number" > 0)),
    CONSTRAINT "roll_exposures_location_accuracy_m_check" CHECK (("location_accuracy_m" >= (0)::double precision)),
    CONSTRAINT "roll_exposures_location_complete" CHECK (("num_nulls"("location_lat", "location_lng", "location_source", "location_at") = ANY (ARRAY[0, 4]))),
    CONSTRAINT "roll_exposures_location_country_check" CHECK (("location_country_code" ~ '^[A-Z]{2}$'::"text")),
    CONSTRAINT "roll_exposures_location_country_point" CHECK ((("location_lat" IS NOT NULL) OR ("location_country_code" IS NULL))),
    CONSTRAINT "roll_exposures_location_lat_check" CHECK ((("location_lat" >= ('-90'::integer)::double precision) AND ("location_lat" <= (90)::double precision))),
    CONSTRAINT "roll_exposures_location_lng_check" CHECK ((("location_lng" >= ('-180'::integer)::double precision) AND ("location_lng" <= (180)::double precision))),
    CONSTRAINT "roll_exposures_location_source_check" CHECK (("location_source" = ANY (ARRAY['device'::"text", 'map'::"text", 'copied'::"text"]))),
    CONSTRAINT "roll_exposures_location_text" CHECK ((("location_lat" IS NOT NULL) OR (("location_name" IS NULL) AND ("location_area" IS NULL))))
);


ALTER TABLE "public"."roll_exposures" OWNER TO "postgres";


COMMENT ON COLUMN "public"."roll_exposures"."lens_source" IS 'NULL=legacy/unrecorded; roll_default follows the lens of the roll; frame_selected keeps the lens chosen for that frame.';



COMMENT ON COLUMN "public"."roll_exposures"."lens_snapshot" IS 'Description v1 of the lens in lens_id, kept up to date with it. With lens_id empty, the last one a deleted lens had.';



COMMENT ON COLUMN "public"."roll_exposures"."location_lat" IS 'Latitude of where the frame was taken, rounded to 5 decimals by the app. Null: no location.';



COMMENT ON COLUMN "public"."roll_exposures"."location_lng" IS 'Longitude, rounded to 5 decimals. Set together with location_lat, _source and _at.';



COMMENT ON COLUMN "public"."roll_exposures"."location_accuracy_m" IS 'Horizontal accuracy of the phone reading, in meters. Null when picked on the map or copied without one.';



COMMENT ON COLUMN "public"."roll_exposures"."location_source" IS 'device (the phone, on a tap), map (a pin the person placed) or copied (from another frame).';



COMMENT ON COLUMN "public"."roll_exposures"."location_at" IS 'When the location was saved, not when the photo was taken.';



COMMENT ON COLUMN "public"."roll_exposures"."location_name" IS 'Street address Apple gave for the point when it was saved, if any.';



COMMENT ON COLUMN "public"."roll_exposures"."location_area" IS 'Neighborhood, city, region and country for the point, if any.';



COMMENT ON COLUMN "public"."roll_exposures"."location_country_code" IS 'ISO code of the country Apple gave for the point, if any. Cleared with the location.';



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
        END AS "LENS NICKNAME",
    "r"."client_uuid" AS "CLIENT UUID"
   FROM (((((("public"."rolls" "r"
     LEFT JOIN "public"."film_stocks" "fs" ON (("fs"."id" = "r"."film_stock_id")))
     LEFT JOIN "public"."cameras" "c" ON (("c"."id" = "r"."camera_id")))
     LEFT JOIN "public"."lenses" "l" ON (("l"."id" = "r"."lens_id")))
     LEFT JOIN "public"."labs" "dl" ON (("dl"."id" = "r"."dev_lab_id")))
     LEFT JOIN "public"."labs" "sl" ON (("sl"."id" = "r"."scan_lab_id")))
     LEFT JOIN LATERAL ( SELECT "count"(*) FILTER (WHERE (("re"."lens_source" IS NOT NULL) OR COALESCE("re"."luz_natural", false) OR ("re"."apertura" IS NOT NULL) OR ("re"."shutter_speed" IS NOT NULL) OR COALESCE("re"."tripie", false) OR COALESCE("re"."filtros", false) OR COALESCE("re"."flash", false) OR COALESCE("re"."multiple_exposures", false) OR (NULLIF(TRIM(BOTH FROM "re"."notes"), ''::"text") IS NOT NULL))) AS "frame_settings_count"
           FROM "public"."roll_exposures" "re"
          WHERE ("re"."roll_id" = "r"."id")) "re_stats" ON (true));


ALTER VIEW "public"."rolls_flat" OWNER TO "postgres";


ALTER TABLE "public"."rolls" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."rolls_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."user_roles" (
    "user_id" "uuid" NOT NULL,
    "role" "text" NOT NULL,
    "is_founder" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "granted_by" "uuid",
    CONSTRAINT "user_roles_role_check" CHECK (("role" = ANY (ARRAY['user'::"text", 'admin'::"text"])))
);


ALTER TABLE "public"."user_roles" OWNER TO "postgres";


ALTER TABLE ONLY "public"."deleted_rows" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."deleted_rows_id_seq"'::"regclass");



ALTER TABLE ONLY "public"."lab_merges" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."lab_merges_id_seq"'::"regclass");



ALTER TABLE ONLY "app_private"."camera_match_hidden"
    ADD CONSTRAINT "camera_match_hidden_pkey" PRIMARY KEY ("camera_id");



ALTER TABLE ONLY "app_private"."camera_matches"
    ADD CONSTRAINT "camera_matches_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "app_private"."feature_flags"
    ADD CONSTRAINT "feature_flags_pkey" PRIMARY KEY ("feature");



ALTER TABLE ONLY "app_private"."feature_members"
    ADD CONSTRAINT "feature_members_pkey" PRIMARY KEY ("feature", "user_id");



ALTER TABLE ONLY "app_private"."identity_policy"
    ADD CONSTRAINT "identity_policy_pkey" PRIMARY KEY ("singleton");



ALTER TABLE ONLY "app_private"."inactivity_accounts"
    ADD CONSTRAINT "inactivity_accounts_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "app_private"."inactivity_exempt"
    ADD CONSTRAINT "inactivity_exempt_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "app_private"."inactivity_mail"
    ADD CONSTRAINT "inactivity_mail_once" UNIQUE NULLS NOT DISTINCT ("kind", "user_id", "delete_on");



ALTER TABLE ONLY "app_private"."inactivity_mail"
    ADD CONSTRAINT "inactivity_mail_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "app_private"."inactivity_purge_log"
    ADD CONSTRAINT "inactivity_purge_log_pkey" PRIMARY KEY ("run_at");



ALTER TABLE ONLY "app_private"."lens_match_hidden"
    ADD CONSTRAINT "lens_match_hidden_pkey" PRIMARY KEY ("lens_id");



ALTER TABLE ONLY "app_private"."lens_matches"
    ADD CONSTRAINT "lens_matches_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "app_private"."profile_identities"
    ADD CONSTRAINT "profile_identities_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "app_private"."push_outbox"
    ADD CONSTRAINT "push_outbox_notice_id_rang_at_key" UNIQUE ("notice_id", "rang_at");



ALTER TABLE ONLY "app_private"."push_outbox"
    ADD CONSTRAINT "push_outbox_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "app_private"."username_claims"
    ADD CONSTRAINT "username_claims_pkey" PRIMARY KEY ("username");



ALTER TABLE ONLY "public"."achievement_ranks"
    ADD CONSTRAINT "achievement_ranks_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."achievement_ranks"
    ADD CONSTRAINT "achievement_ranks_user_achievement_rank_key" UNIQUE ("user_id", "achievement_id", "rank");



ALTER TABLE ONLY "public"."admin_action_approvals"
    ADD CONSTRAINT "admin_action_approvals_pkey" PRIMARY KEY ("action_id", "admin_user_id");



ALTER TABLE ONLY "public"."admin_actions"
    ADD CONSTRAINT "admin_actions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."annual_film_goals"
    ADD CONSTRAINT "annual_film_goals_pkey" PRIMARY KEY ("user_id", "year");



ALTER TABLE ONLY "public"."camera_models"
    ADD CONSTRAINT "camera_models_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."cameras"
    ADD CONSTRAINT "cameras_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."catalog_changes"
    ADD CONSTRAINT "catalog_changes_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."challenge_enrollments"
    ADD CONSTRAINT "challenge_enrollments_pkey" PRIMARY KEY ("user_id", "month");



ALTER TABLE ONLY "public"."challenge_months"
    ADD CONSTRAINT "challenge_months_pkey" PRIMARY KEY ("month");



ALTER TABLE ONLY "public"."challenge_period_enrollments"
    ADD CONSTRAINT "challenge_period_enrollments_pkey" PRIMARY KEY ("user_id", "period");



ALTER TABLE ONLY "public"."challenge_periods"
    ADD CONSTRAINT "challenge_periods_pkey" PRIMARY KEY ("period");



ALTER TABLE ONLY "public"."challenge_stamps"
    ADD CONSTRAINT "challenge_stamps_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."challenge_stamps"
    ADD CONSTRAINT "challenge_stamps_user_challenge_period_key" UNIQUE ("user_id", "challenge_id", "period");



ALTER TABLE ONLY "public"."currencies"
    ADD CONSTRAINT "currencies_pkey" PRIMARY KEY ("code");



ALTER TABLE ONLY "public"."deleted_rows"
    ADD CONSTRAINT "deleted_rows_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."equipment_purchases"
    ADD CONSTRAINT "equipment_purchases_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."film_purchases"
    ADD CONSTRAINT "film_purchases_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."film_stocks"
    ADD CONSTRAINT "film_stocks_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."film_units"
    ADD CONSTRAINT "film_units_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."finance_preferences"
    ADD CONSTRAINT "finance_preferences_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."frame_tags"
    ADD CONSTRAINT "frame_tags_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."gear_merges"
    ADD CONSTRAINT "gear_merges_kind_absorbed_id_key" UNIQUE ("kind", "absorbed_id");



ALTER TABLE ONLY "public"."gear_merges"
    ADD CONSTRAINT "gear_merges_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."inbox_accounts"
    ADD CONSTRAINT "inbox_accounts_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."inbox_develop_rings"
    ADD CONSTRAINT "inbox_develop_rings_pkey" PRIMARY KEY ("roll_id");



ALTER TABLE ONLY "public"."inbox_notices"
    ADD CONSTRAINT "inbox_notices_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."inbox_policy_notices"
    ADD CONSTRAINT "inbox_policy_notices_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."inbox_seen_keys"
    ADD CONSTRAINT "inbox_seen_keys_pkey" PRIMARY KEY ("user_id", "key");



ALTER TABLE ONLY "public"."inventory_commands"
    ADD CONSTRAINT "inventory_commands_pkey" PRIMARY KEY ("command_id");



ALTER TABLE ONLY "public"."lab_charges"
    ADD CONSTRAINT "lab_charges_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."lab_merges"
    ADD CONSTRAINT "lab_merges_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."labs"
    ADD CONSTRAINT "labs_match_city_key" UNIQUE NULLS NOT DISTINCT ("match_key", "city");



ALTER TABLE ONLY "public"."labs"
    ADD CONSTRAINT "labs_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."landmarks"
    ADD CONSTRAINT "landmarks_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."landmarks"
    ADD CONSTRAINT "landmarks_point_key" UNIQUE ("list", "site_key", "lat", "lng");



ALTER TABLE ONLY "public"."lens_models"
    ADD CONSTRAINT "lens_models_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."lens_mounts"
    ADD CONSTRAINT "lens_mounts_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."lenses"
    ADD CONSTRAINT "lenses_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."manufacturers"
    ADD CONSTRAINT "manufacturers_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."places"
    ADD CONSTRAINT "places_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."private_app_config"
    ADD CONSTRAINT "private_app_config_pkey" PRIMARY KEY ("config_key");



ALTER TABLE ONLY "public"."profile_preferences"
    ADD CONSTRAINT "profile_preferences_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."push_log"
    ADD CONSTRAINT "push_log_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."roll_exposures"
    ADD CONSTRAINT "roll_exposures_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."roll_exposures"
    ADD CONSTRAINT "roll_exposures_roll_id_frame_number_key" UNIQUE ("roll_id", "frame_number");



ALTER TABLE ONLY "public"."rolls"
    ADD CONSTRAINT "rolls_owner_code_unique" UNIQUE ("owner_user_id", "code");



ALTER TABLE ONLY "public"."rolls"
    ADD CONSTRAINT "rolls_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."user_roles"
    ADD CONSTRAINT "user_roles_pkey" PRIMARY KEY ("user_id");



CREATE INDEX "camera_match_hidden_batch_idx" ON "app_private"."camera_match_hidden" USING "btree" ("batch");



CREATE INDEX "camera_matches_batch_idx" ON "app_private"."camera_matches" USING "btree" ("batch");



CREATE INDEX "camera_matches_camera_idx" ON "app_private"."camera_matches" USING "btree" ("camera_id");



CREATE INDEX "feature_members_user_id_idx" ON "app_private"."feature_members" USING "btree" ("user_id");



CREATE INDEX "lens_match_hidden_batch_idx" ON "app_private"."lens_match_hidden" USING "btree" ("batch");



CREATE INDEX "lens_matches_batch_idx" ON "app_private"."lens_matches" USING "btree" ("batch");



CREATE INDEX "lens_matches_lens_idx" ON "app_private"."lens_matches" USING "btree" ("lens_id");



CREATE INDEX "push_outbox_pending_idx" ON "app_private"."push_outbox" USING "btree" ("created_at") WHERE ("status" = 'pending'::"text");



CREATE INDEX "push_outbox_user_idx" ON "app_private"."push_outbox" USING "btree" ("user_id");



CREATE INDEX "username_expired_holds" ON "app_private"."username_claims" USING "btree" ("held_until") WHERE ("state" = 'held'::"text");



CREATE UNIQUE INDEX "username_one_active_per_owner" ON "app_private"."username_claims" USING "btree" ("owner_user_id") WHERE ("state" = 'active'::"text");



CREATE UNIQUE INDEX "camera_models_approved_key" ON "public"."camera_models" USING "btree" ("manufacturer_id", "app_private"."camera_model_key"("name")) WHERE ("status" = 'approved'::"text");



CREATE INDEX "camera_models_manufacturer_idx" ON "public"."camera_models" USING "btree" ("manufacturer_id");



CREATE INDEX "camera_models_merged_into_idx" ON "public"."camera_models" USING "btree" ("merged_into");



CREATE INDEX "camera_models_mount_idx" ON "public"."camera_models" USING "btree" ("mount_id");



CREATE UNIQUE INDEX "camera_models_own_key" ON "public"."camera_models" USING "btree" ("created_by", "manufacturer_id", "app_private"."camera_model_key"("name")) WHERE ("status" = ANY (ARRAY['pending'::"text", 'rejected'::"text"]));



CREATE INDEX "cameras_camera_model_idx" ON "public"."cameras" USING "btree" ("camera_model_id");



CREATE UNIQUE INDEX "cameras_owner_piece_idx" ON "public"."cameras" USING "btree" ("owner_user_id", "match_key", "lower"("btrim"(COALESCE("nickname", "serial_number", ''::"text"))));



CREATE INDEX "cameras_owner_user_id_idx" ON "public"."cameras" USING "btree" ("owner_user_id");



CREATE INDEX "catalog_changes_entity_idx" ON "public"."catalog_changes" USING "btree" ("entity", "entity_id");



CREATE INDEX "deleted_rows_borrado_en_idx" ON "public"."deleted_rows" USING "btree" ("borrado_en");



CREATE INDEX "deleted_rows_dueno_idx" ON "public"."deleted_rows" USING "btree" ("dueno");



CREATE INDEX "deleted_rows_tabla_idx" ON "public"."deleted_rows" USING "btree" ("tabla", "borrado_en" DESC);



CREATE UNIQUE INDEX "equipment_purchases_active_item_uidx" ON "public"."equipment_purchases" USING "btree" ("kind", "source_item_id") WHERE ("voided_at" IS NULL);



CREATE INDEX "equipment_purchases_camera_id_idx" ON "public"."equipment_purchases" USING "btree" ("camera_id");



CREATE INDEX "equipment_purchases_currency_idx" ON "public"."equipment_purchases" USING "btree" ("currency");



CREATE INDEX "equipment_purchases_lens_id_idx" ON "public"."equipment_purchases" USING "btree" ("lens_id");



CREATE INDEX "equipment_purchases_owner_user_id_idx" ON "public"."equipment_purchases" USING "btree" ("owner_user_id");



CREATE INDEX "equipment_purchases_source_item_idx" ON "public"."equipment_purchases" USING "btree" ("kind", "source_item_id");



CREATE UNIQUE INDEX "film_purchases_active_roll_uidx" ON "public"."film_purchases" USING "btree" ("source_roll_id") WHERE (("origin" = 'roll'::"text") AND ("voided_at" IS NULL));



CREATE INDEX "film_purchases_currency_idx" ON "public"."film_purchases" USING "btree" ("currency");



CREATE INDEX "film_purchases_film_stock_id_idx" ON "public"."film_purchases" USING "btree" ("film_stock_id");



CREATE INDEX "film_purchases_owner_user_id_idx" ON "public"."film_purchases" USING "btree" ("owner_user_id");



CREATE INDEX "film_purchases_roll_id_idx" ON "public"."film_purchases" USING "btree" ("roll_id");



CREATE INDEX "film_purchases_source_roll_id_idx" ON "public"."film_purchases" USING "btree" ("source_roll_id") WHERE ("source_roll_id" IS NOT NULL);



CREATE UNIQUE INDEX "film_stocks_approved_key" ON "public"."film_stocks" USING "btree" ("app_private"."film_stock_key"("manufacturer", "name")) WHERE ("status" = 'approved'::"text");



CREATE INDEX "film_stocks_manufacturer_id_idx" ON "public"."film_stocks" USING "btree" ("manufacturer_id");



CREATE UNIQUE INDEX "film_stocks_own_key" ON "public"."film_stocks" USING "btree" ("created_by", "app_private"."film_stock_key"("manufacturer", "name")) WHERE ("status" = ANY (ARRAY['pending'::"text", 'rejected'::"text"]));



CREATE INDEX "film_units_film_stock_id_idx" ON "public"."film_units" USING "btree" ("film_stock_id");



CREATE INDEX "film_units_line_idx" ON "public"."film_units" USING "btree" ("owner_user_id", "film_stock_id", "format", "status");



CREATE INDEX "film_units_purchase_id_idx" ON "public"."film_units" USING "btree" ("purchase_id");



CREATE UNIQUE INDEX "film_units_roll_id_uidx" ON "public"."film_units" USING "btree" ("roll_id") WHERE ("roll_id" IS NOT NULL);



CREATE INDEX "finance_preferences_default_currency_idx" ON "public"."finance_preferences" USING "btree" ("default_currency");



CREATE INDEX "gear_merges_kept_idx" ON "public"."gear_merges" USING "btree" ("owner_user_id", "kind", "kept_id");



CREATE INDEX "idx_frame_tags_roll_id" ON "public"."frame_tags" USING "btree" ("roll_id");



CREATE INDEX "idx_frame_tags_tag" ON "public"."frame_tags" USING "btree" ("tag");



CREATE INDEX "inbox_develop_rings_owner" ON "public"."inbox_develop_rings" USING "btree" ("owner_user_id");



CREATE INDEX "inbox_notices_camera" ON "public"."inbox_notices" USING "btree" ("camera_id") WHERE ("camera_id" IS NOT NULL);



CREATE UNIQUE INDEX "inbox_notices_identity" ON "public"."inbox_notices" USING "btree" ("owner_user_id", "kind", COALESCE(("roll_id")::"text", ("camera_id")::"text", ("policy_id")::"text", ''::"text"));



CREATE INDEX "inbox_notices_policy" ON "public"."inbox_notices" USING "btree" ("policy_id") WHERE ("policy_id" IS NOT NULL);



CREATE INDEX "inbox_notices_roll" ON "public"."inbox_notices" USING "btree" ("roll_id") WHERE ("roll_id" IS NOT NULL);



CREATE INDEX "inbox_policy_notices_published_by" ON "public"."inbox_policy_notices" USING "btree" ("published_by");



CREATE INDEX "inventory_commands_owner_user_id_idx" ON "public"."inventory_commands" USING "btree" ("owner_user_id");



CREATE UNIQUE INDEX "lab_charges_active_kind_uidx" ON "public"."lab_charges" USING "btree" ("source_roll_id", "kind") WHERE ("voided_at" IS NULL);



CREATE INDEX "lab_charges_currency_idx" ON "public"."lab_charges" USING "btree" ("currency");



CREATE INDEX "lab_charges_lab_id_idx" ON "public"."lab_charges" USING "btree" ("lab_id");



CREATE INDEX "lab_charges_owner_user_id_idx" ON "public"."lab_charges" USING "btree" ("owner_user_id");



CREATE INDEX "lab_charges_roll_id_idx" ON "public"."lab_charges" USING "btree" ("roll_id");



CREATE INDEX "lab_merges_absorbed_idx" ON "public"."lab_merges" USING "btree" ("absorbed_lab_id");



CREATE INDEX "labs_status_idx" ON "public"."labs" USING "btree" ("status") WHERE ("status" <> 'approved'::"text");



CREATE UNIQUE INDEX "lens_models_approved_key" ON "public"."lens_models" USING "btree" ("manufacturer_id", "app_private"."lens_model_key"("name"), "mount_id") WHERE ("status" = 'approved'::"text");



CREATE INDEX "lens_models_manufacturer_idx" ON "public"."lens_models" USING "btree" ("manufacturer_id");



CREATE INDEX "lens_models_merged_into_idx" ON "public"."lens_models" USING "btree" ("merged_into");



CREATE INDEX "lens_models_mount_idx" ON "public"."lens_models" USING "btree" ("mount_id");



CREATE UNIQUE INDEX "lens_models_own_key" ON "public"."lens_models" USING "btree" ("created_by", "manufacturer_id", "app_private"."lens_model_key"("name"), "mount_id") WHERE ("status" = ANY (ARRAY['pending'::"text", 'rejected'::"text"]));



CREATE UNIQUE INDEX "lens_mounts_approved_key" ON "public"."lens_mounts" USING "btree" ("app_private"."manufacturer_key"("name")) WHERE ("status" = 'approved'::"text");



CREATE INDEX "lenses_lens_model_idx" ON "public"."lenses" USING "btree" ("lens_model_id");



CREATE INDEX "lenses_owner_mount_idx" ON "public"."lenses" USING "btree" ("owner_user_id", "mount");



CREATE UNIQUE INDEX "lenses_owner_piece_idx" ON "public"."lenses" USING "btree" ("owner_user_id", "match_key", "lower"("btrim"(COALESCE("nickname", "serial_number", ''::"text"))));



CREATE INDEX "lenses_owner_user_id_idx" ON "public"."lenses" USING "btree" ("owner_user_id");



CREATE UNIQUE INDEX "manufacturers_approved_key" ON "public"."manufacturers" USING "btree" ("app_private"."manufacturer_key"("name")) WHERE ("status" = 'approved'::"text");



CREATE INDEX "manufacturers_merged_into_idx" ON "public"."manufacturers" USING "btree" ("merged_into");



CREATE UNIQUE INDEX "manufacturers_own_key" ON "public"."manufacturers" USING "btree" ("created_by", "app_private"."manufacturer_key"("name")) WHERE ("status" = ANY (ARRAY['pending'::"text", 'rejected'::"text"]));



CREATE UNIQUE INDEX "places_owner_apple_id_key" ON "public"."places" USING "btree" ("owner_user_id", "apple_id") WHERE ("apple_id" IS NOT NULL);



CREATE INDEX "places_owner_idx" ON "public"."places" USING "btree" ("owner_user_id");



CREATE INDEX "push_log_user_id_created_at_idx" ON "public"."push_log" USING "btree" ("user_id", "created_at" DESC);



CREATE INDEX "roll_exposures_lens_id_idx" ON "public"."roll_exposures" USING "btree" ("lens_id");



CREATE INDEX "roll_exposures_roll_frame_idx" ON "public"."roll_exposures" USING "btree" ("roll_id", "frame_number");



CREATE INDEX "roll_exposures_roll_id_idx" ON "public"."roll_exposures" USING "btree" ("roll_id");



CREATE INDEX "rolls_camera_id_idx" ON "public"."rolls" USING "btree" ("camera_id");



CREATE UNIQUE INDEX "rolls_client_uuid_key" ON "public"."rolls" USING "btree" ("client_uuid") WHERE ("client_uuid" IS NOT NULL);



CREATE INDEX "rolls_film_stock_id_idx" ON "public"."rolls" USING "btree" ("film_stock_id");



CREATE INDEX "rolls_lens_id_idx" ON "public"."rolls" USING "btree" ("lens_id");



CREATE INDEX "rolls_owner_user_id_idx" ON "public"."rolls" USING "btree" ("owner_user_id");



CREATE INDEX "rolls_place_ids_idx" ON "public"."rolls" USING "gin" ("place_ids");



CREATE INDEX "rolls_started_idx" ON "public"."rolls" USING "btree" ("started");



CREATE INDEX "rolls_status_idx" ON "public"."rolls" USING "btree" ("status");



CREATE OR REPLACE VIEW "public"."film_purchase_status" WITH ("security_invoker"='true') AS
 SELECT "p"."id" AS "purchase_id",
    "p"."owner_user_id",
    "p"."film_stock_id",
    "p"."format",
    "p"."quantity",
    "p"."unit_price_minor",
    "p"."currency",
    "p"."purchased_on",
    "p"."voided_at",
    "p"."version",
    "p"."created_at",
    ("count"("u"."id") FILTER (WHERE ("u"."status" = 'available'::"text")))::integer AS "available",
    ("count"("u"."id") FILTER (WHERE ("u"."status" = 'loaded'::"text")))::integer AS "loaded",
    ("count"("u"."id") FILTER (WHERE ("u"."status" = 'removed'::"text")))::integer AS "removed"
   FROM ("public"."film_purchases" "p"
     LEFT JOIN "public"."film_units" "u" ON (("u"."purchase_id" = "p"."id")))
  WHERE ("p"."origin" = 'inventory'::"text")
  GROUP BY "p"."id";



CREATE CONSTRAINT TRIGGER "claim_matches_identity" AFTER INSERT OR DELETE OR UPDATE ON "app_private"."username_claims" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "app_private"."check_identity_links"();



CREATE CONSTRAINT TRIGGER "identity_matches_claim" AFTER INSERT OR DELETE OR UPDATE ON "app_private"."profile_identities" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "app_private"."check_identity_links"();



CREATE OR REPLACE TRIGGER "inbox_username_chosen" AFTER INSERT OR UPDATE OF "username" ON "app_private"."profile_identities" FOR EACH ROW EXECUTE FUNCTION "app_private"."inbox_username_chosen"();



CREATE OR REPLACE TRIGGER "aa_preserve_exposure_lens" BEFORE INSERT OR DELETE OR UPDATE ON "public"."roll_exposures" FOR EACH ROW EXECUTE FUNCTION "public"."preserve_exposure_lens"();



CREATE OR REPLACE TRIGGER "achievement_ranks_cap" BEFORE INSERT ON "public"."achievement_ranks" FOR EACH ROW EXECUTE FUNCTION "app_private"."achievement_ranks_cap"();



CREATE OR REPLACE TRIGGER "admin_actions_notify" AFTER INSERT OR UPDATE OF "status" ON "public"."admin_actions" FOR EACH ROW EXECUTE FUNCTION "public"."notify_admin_action"();



CREATE OR REPLACE TRIGGER "annual_film_goals_updated_at" BEFORE UPDATE ON "public"."annual_film_goals" FOR EACH ROW EXECUTE FUNCTION "public"."touch_private_profile_updated_at"();



CREATE OR REPLACE TRIGGER "cameras_a_link_by_key" BEFORE INSERT OR UPDATE ON "public"."cameras" FOR EACH ROW EXECUTE FUNCTION "app_private"."cameras_link_by_key"();



CREATE OR REPLACE TRIGGER "cameras_aa_follow_model" BEFORE INSERT OR UPDATE ON "public"."cameras" FOR EACH ROW EXECUTE FUNCTION "app_private"."cameras_follow_model"();



CREATE OR REPLACE TRIGGER "cameras_frame_size_only_120" BEFORE INSERT OR UPDATE ON "public"."cameras" FOR EACH ROW EXECUTE FUNCTION "app_private"."cameras_frame_size_only_120"();



CREATE OR REPLACE TRIGGER "cameras_gear_normalize" BEFORE INSERT OR UPDATE ON "public"."cameras" FOR EACH ROW EXECUTE FUNCTION "public"."gear_normalize_camera"();



CREATE OR REPLACE TRIGGER "cameras_touch" BEFORE UPDATE ON "public"."cameras" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "costs_freeze_equipment" BEFORE DELETE ON "public"."cameras" FOR EACH ROW EXECUTE FUNCTION "app_private"."costs_freeze_equipment"();



CREATE OR REPLACE TRIGGER "costs_freeze_equipment" BEFORE DELETE ON "public"."lenses" FOR EACH ROW EXECUTE FUNCTION "app_private"."costs_freeze_equipment"();



CREATE OR REPLACE TRIGGER "costs_freeze_roll" BEFORE DELETE ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "app_private"."costs_freeze_roll"();



CREATE OR REPLACE TRIGGER "costs_set_source" BEFORE INSERT ON "public"."equipment_purchases" FOR EACH ROW EXECUTE FUNCTION "app_private"."costs_set_source"();



CREATE OR REPLACE TRIGGER "costs_set_source" BEFORE INSERT ON "public"."film_purchases" FOR EACH ROW EXECUTE FUNCTION "app_private"."costs_set_source"();



CREATE OR REPLACE TRIGGER "costs_set_source" BEFORE INSERT ON "public"."lab_charges" FOR EACH ROW EXECUTE FUNCTION "app_private"."costs_set_source"();



CREATE OR REPLACE TRIGGER "equipment_purchases_touch" BEFORE UPDATE ON "public"."equipment_purchases" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "film_purchases_touch" BEFORE UPDATE ON "public"."film_purchases" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "film_stocks_manufacturer" BEFORE INSERT OR UPDATE OF "manufacturer", "manufacturer_id" ON "public"."film_stocks" FOR EACH ROW EXECUTE FUNCTION "app_private"."film_stocks_manufacturer"();



CREATE OR REPLACE TRIGGER "film_units_touch" BEFORE UPDATE ON "public"."film_units" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "gear_freeze_rolls" BEFORE DELETE ON "public"."cameras" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_freeze_gear"();



CREATE OR REPLACE TRIGGER "gear_freeze_rolls" BEFORE DELETE ON "public"."lenses" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_freeze_gear"();



CREATE OR REPLACE TRIGGER "inbox_notices_push_enqueue" AFTER INSERT OR UPDATE OF "rang_at" ON "public"."inbox_notices" FOR EACH ROW EXECUTE FUNCTION "app_private"."push_enqueue"();



CREATE OR REPLACE TRIGGER "lab_charges_touch" BEFORE UPDATE ON "public"."lab_charges" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "labs_force_submission_trg" BEFORE INSERT ON "public"."labs" FOR EACH ROW EXECUTE FUNCTION "public"."labs_force_submission"();



CREATE OR REPLACE TRIGGER "labs_match_key_trg" BEFORE INSERT OR UPDATE OF "name" ON "public"."labs" FOR EACH ROW EXECUTE FUNCTION "public"."labs_normalize_match_key"();



CREATE OR REPLACE TRIGGER "lenses_a_link_by_key" BEFORE INSERT OR UPDATE ON "public"."lenses" FOR EACH ROW EXECUTE FUNCTION "app_private"."lenses_link_by_key"();



CREATE OR REPLACE TRIGGER "lenses_aa_follow_model" BEFORE INSERT OR UPDATE ON "public"."lenses" FOR EACH ROW EXECUTE FUNCTION "app_private"."lenses_follow_model"();



CREATE OR REPLACE TRIGGER "lenses_adapted_mounts" BEFORE INSERT OR UPDATE OF "adapted_mounts", "mount", "maker", "model", "lens_model_id" ON "public"."lenses" FOR EACH ROW EXECUTE FUNCTION "app_private"."lens_adapted_mounts"();



CREATE OR REPLACE TRIGGER "lenses_frames_follow" AFTER UPDATE ON "public"."lenses" FOR EACH ROW WHEN ((("old"."maker" IS DISTINCT FROM "new"."maker") OR ("old"."model" IS DISTINCT FROM "new"."model") OR ("old"."nickname" IS DISTINCT FROM "new"."nickname") OR ("old"."mount" IS DISTINCT FROM "new"."mount") OR ("old"."is_zoom" IS DISTINCT FROM "new"."is_zoom") OR ("old"."max_aperture" IS DISTINCT FROM "new"."max_aperture") OR ("old"."max_aperture_tele" IS DISTINCT FROM "new"."max_aperture_tele"))) EXECUTE FUNCTION "app_private"."lens_frames_follow"();



CREATE OR REPLACE TRIGGER "lenses_gear_normalize" BEFORE INSERT OR UPDATE ON "public"."lenses" FOR EACH ROW EXECUTE FUNCTION "public"."gear_normalize_lens"();



CREATE OR REPLACE TRIGGER "lenses_touch" BEFORE UPDATE ON "public"."lenses" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "places_label_sync" AFTER UPDATE OF "label" ON "public"."places" FOR EACH ROW WHEN (("new"."label" IS DISTINCT FROM "old"."label")) EXECUTE FUNCTION "app_private"."places_label_sync"();



CREATE OR REPLACE TRIGGER "places_touch" BEFORE UPDATE ON "public"."places" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "profile_preferences_updated_at" BEFORE UPDATE ON "public"."profile_preferences" FOR EACH ROW EXECUTE FUNCTION "public"."touch_private_profile_updated_at"();



CREATE OR REPLACE TRIGGER "roll_exposures_location_country" BEFORE INSERT OR UPDATE ON "public"."roll_exposures" FOR EACH ROW EXECUTE FUNCTION "app_private"."exposure_location_country_follows"();



CREATE OR REPLACE TRIGGER "roll_exposures_touch" BEFORE UPDATE ON "public"."roll_exposures" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "rolls_expiration_date" BEFORE INSERT OR UPDATE ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "public"."sync_roll_expiration_date"();



CREATE OR REPLACE TRIGGER "rolls_film_visible" BEFORE INSERT OR UPDATE OF "film_stock_id", "owner_user_id" ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_film_visible"();



CREATE OR REPLACE TRIGGER "rolls_frames_follow_lens" AFTER UPDATE OF "lens_id" ON "public"."rolls" FOR EACH ROW WHEN ((("new"."lens_id" IS NOT NULL) AND ("new"."lens_id" IS DISTINCT FROM "old"."lens_id"))) EXECUTE FUNCTION "app_private"."roll_frames_follow_lens"();



CREATE OR REPLACE TRIGGER "rolls_gear_same_owner" BEFORE INSERT OR UPDATE OF "camera_id", "lens_id", "owner_user_id" ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_gear_same_owner"();



CREATE OR REPLACE TRIGGER "rolls_gear_snapshot_guard" BEFORE INSERT OR UPDATE ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_guard_gear_snapshot"();



CREATE OR REPLACE TRIGGER "rolls_iso_from_push" BEFORE INSERT OR UPDATE OF "push_pull", "film_stock_id" ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_iso_from_push"();



CREATE OR REPLACE TRIGGER "rolls_mark_to_develop" BEFORE INSERT OR UPDATE OF "status", "marked_to_develop_at" ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_mark_to_develop"();



CREATE OR REPLACE TRIGGER "rolls_places_sync" BEFORE INSERT OR UPDATE ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_places_sync"();



CREATE OR REPLACE TRIGGER "rolls_status_dates" BEFORE UPDATE OF "status", "in_lab_on", "developed_on", "archived_on" ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "app_private"."rolls_status_dates"();



CREATE OR REPLACE TRIGGER "rolls_touch" BEFORE UPDATE ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "public"."touch_updated_at"();



CREATE OR REPLACE TRIGGER "validate_profile_favorites_before_write" BEFORE INSERT OR UPDATE ON "public"."profile_preferences" FOR EACH ROW EXECUTE FUNCTION "public"."validate_profile_favorites"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."cameras" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."equipment_purchases" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."film_purchases" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."film_units" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."lab_charges" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."labs" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."lenses" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."roll_exposures" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_archivar_borrado" BEFORE DELETE ON "public"."rolls" FOR EACH ROW EXECUTE FUNCTION "public"."archivar_fila_borrada"();



CREATE OR REPLACE TRIGGER "zz_frenar_masivo" AFTER DELETE ON "public"."cameras" REFERENCING OLD TABLE AS "borradas" FOR EACH STATEMENT EXECUTE FUNCTION "public"."frenar_borrado_masivo"();



CREATE OR REPLACE TRIGGER "zz_frenar_masivo" AFTER DELETE ON "public"."equipment_purchases" REFERENCING OLD TABLE AS "borradas" FOR EACH STATEMENT EXECUTE FUNCTION "public"."frenar_borrado_masivo"();



CREATE OR REPLACE TRIGGER "zz_frenar_masivo" AFTER DELETE ON "public"."film_purchases" REFERENCING OLD TABLE AS "borradas" FOR EACH STATEMENT EXECUTE FUNCTION "public"."frenar_borrado_masivo"();



CREATE OR REPLACE TRIGGER "zz_frenar_masivo" AFTER DELETE ON "public"."film_units" REFERENCING OLD TABLE AS "borradas" FOR EACH STATEMENT EXECUTE FUNCTION "public"."frenar_borrado_masivo"();



CREATE OR REPLACE TRIGGER "zz_frenar_masivo" AFTER DELETE ON "public"."lab_charges" REFERENCING OLD TABLE AS "borradas" FOR EACH STATEMENT EXECUTE FUNCTION "public"."frenar_borrado_masivo"();



CREATE OR REPLACE TRIGGER "zz_frenar_masivo" AFTER DELETE ON "public"."lenses" REFERENCING OLD TABLE AS "borradas" FOR EACH STATEMENT EXECUTE FUNCTION "public"."frenar_borrado_masivo"();



CREATE OR REPLACE TRIGGER "zz_frenar_masivo" AFTER DELETE ON "public"."roll_exposures" REFERENCING OLD TABLE AS "borradas" FOR EACH STATEMENT EXECUTE FUNCTION "public"."frenar_borrado_masivo_exposiciones"();



CREATE OR REPLACE TRIGGER "zz_frenar_masivo" AFTER DELETE ON "public"."rolls" REFERENCING OLD TABLE AS "borradas" FOR EACH STATEMENT EXECUTE FUNCTION "public"."frenar_borrado_masivo"();



ALTER TABLE ONLY "app_private"."camera_match_hidden"
    ADD CONSTRAINT "camera_match_hidden_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."cameras"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."camera_matches"
    ADD CONSTRAINT "camera_matches_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."cameras"("id") ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED;



ALTER TABLE ONLY "app_private"."feature_members"
    ADD CONSTRAINT "feature_members_feature_fkey" FOREIGN KEY ("feature") REFERENCES "app_private"."feature_flags"("feature");



ALTER TABLE ONLY "app_private"."feature_members"
    ADD CONSTRAINT "feature_members_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."inactivity_accounts"
    ADD CONSTRAINT "inactivity_accounts_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."inactivity_exempt"
    ADD CONSTRAINT "inactivity_exempt_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."inactivity_mail"
    ADD CONSTRAINT "inactivity_mail_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."lens_match_hidden"
    ADD CONSTRAINT "lens_match_hidden_lens_id_fkey" FOREIGN KEY ("lens_id") REFERENCES "public"."lenses"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."lens_matches"
    ADD CONSTRAINT "lens_matches_lens_id_fkey" FOREIGN KEY ("lens_id") REFERENCES "public"."lenses"("id") ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED;



ALTER TABLE ONLY "app_private"."profile_identities"
    ADD CONSTRAINT "profile_identities_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."profile_identities"
    ADD CONSTRAINT "profile_identities_username_fkey" FOREIGN KEY ("username") REFERENCES "app_private"."username_claims"("username") DEFERRABLE INITIALLY DEFERRED;



ALTER TABLE ONLY "app_private"."push_outbox"
    ADD CONSTRAINT "push_outbox_notice_id_fkey" FOREIGN KEY ("notice_id") REFERENCES "public"."inbox_notices"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."push_outbox"
    ADD CONSTRAINT "push_outbox_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "app_private"."username_claims"
    ADD CONSTRAINT "username_claims_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "app_private"."username_claims"
    ADD CONSTRAINT "username_claims_reserved_for_user_id_fkey" FOREIGN KEY ("reserved_for_user_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."achievement_ranks"
    ADD CONSTRAINT "achievement_ranks_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."admin_action_approvals"
    ADD CONSTRAINT "admin_action_approvals_action_id_fkey" FOREIGN KEY ("action_id") REFERENCES "public"."admin_actions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."admin_action_approvals"
    ADD CONSTRAINT "admin_action_approvals_admin_user_id_fkey" FOREIGN KEY ("admin_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."admin_actions"
    ADD CONSTRAINT "admin_actions_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."admin_actions"
    ADD CONSTRAINT "admin_actions_target_user_id_fkey" FOREIGN KEY ("target_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."annual_film_goals"
    ADD CONSTRAINT "annual_film_goals_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."camera_models"
    ADD CONSTRAINT "camera_models_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."camera_models"
    ADD CONSTRAINT "camera_models_manufacturer_id_fkey" FOREIGN KEY ("manufacturer_id") REFERENCES "public"."manufacturers"("id");



ALTER TABLE ONLY "public"."camera_models"
    ADD CONSTRAINT "camera_models_merged_into_fkey" FOREIGN KEY ("merged_into") REFERENCES "public"."camera_models"("id");



ALTER TABLE ONLY "public"."camera_models"
    ADD CONSTRAINT "camera_models_mount_id_fkey" FOREIGN KEY ("mount_id") REFERENCES "public"."lens_mounts"("id");



ALTER TABLE ONLY "public"."camera_models"
    ADD CONSTRAINT "camera_models_reviewed_by_fkey" FOREIGN KEY ("reviewed_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."cameras"
    ADD CONSTRAINT "cameras_camera_model_id_fkey" FOREIGN KEY ("camera_model_id") REFERENCES "public"."camera_models"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."cameras"
    ADD CONSTRAINT "cameras_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."catalog_changes"
    ADD CONSTRAINT "catalog_changes_changed_by_fkey" FOREIGN KEY ("changed_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."catalog_changes"
    ADD CONSTRAINT "catalog_changes_undone_by_fkey" FOREIGN KEY ("undone_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."challenge_enrollments"
    ADD CONSTRAINT "challenge_enrollments_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."challenge_months"
    ADD CONSTRAINT "challenge_months_chosen_by_fkey" FOREIGN KEY ("chosen_by") REFERENCES "public"."profiles"("user_id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."challenge_period_enrollments"
    ADD CONSTRAINT "challenge_period_enrollments_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."challenge_periods"
    ADD CONSTRAINT "challenge_periods_chosen_by_fkey" FOREIGN KEY ("chosen_by") REFERENCES "public"."profiles"("user_id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."challenge_stamps"
    ADD CONSTRAINT "challenge_stamps_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."equipment_purchases"
    ADD CONSTRAINT "equipment_purchases_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."cameras"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."equipment_purchases"
    ADD CONSTRAINT "equipment_purchases_currency_fkey" FOREIGN KEY ("currency") REFERENCES "public"."currencies"("code");



ALTER TABLE ONLY "public"."equipment_purchases"
    ADD CONSTRAINT "equipment_purchases_lens_id_fkey" FOREIGN KEY ("lens_id") REFERENCES "public"."lenses"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."equipment_purchases"
    ADD CONSTRAINT "equipment_purchases_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."film_purchases"
    ADD CONSTRAINT "film_purchases_currency_fkey" FOREIGN KEY ("currency") REFERENCES "public"."currencies"("code");



ALTER TABLE ONLY "public"."film_purchases"
    ADD CONSTRAINT "film_purchases_film_stock_id_fkey" FOREIGN KEY ("film_stock_id") REFERENCES "public"."film_stocks"("id");



ALTER TABLE ONLY "public"."film_purchases"
    ADD CONSTRAINT "film_purchases_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."film_purchases"
    ADD CONSTRAINT "film_purchases_roll_id_fkey" FOREIGN KEY ("roll_id") REFERENCES "public"."rolls"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."film_stocks"
    ADD CONSTRAINT "film_stocks_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."film_stocks"
    ADD CONSTRAINT "film_stocks_manufacturer_id_fkey" FOREIGN KEY ("manufacturer_id") REFERENCES "public"."manufacturers"("id");



ALTER TABLE ONLY "public"."film_stocks"
    ADD CONSTRAINT "film_stocks_merged_into_fkey" FOREIGN KEY ("merged_into") REFERENCES "public"."film_stocks"("id");



ALTER TABLE ONLY "public"."film_stocks"
    ADD CONSTRAINT "film_stocks_reviewed_by_fkey" FOREIGN KEY ("reviewed_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."film_units"
    ADD CONSTRAINT "film_units_film_stock_id_fkey" FOREIGN KEY ("film_stock_id") REFERENCES "public"."film_stocks"("id");



ALTER TABLE ONLY "public"."film_units"
    ADD CONSTRAINT "film_units_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."film_units"
    ADD CONSTRAINT "film_units_purchase_id_fkey" FOREIGN KEY ("purchase_id") REFERENCES "public"."film_purchases"("id");



ALTER TABLE ONLY "public"."film_units"
    ADD CONSTRAINT "film_units_roll_id_fkey" FOREIGN KEY ("roll_id") REFERENCES "public"."rolls"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."finance_preferences"
    ADD CONSTRAINT "finance_preferences_default_currency_fkey" FOREIGN KEY ("default_currency") REFERENCES "public"."currencies"("code");



ALTER TABLE ONLY "public"."finance_preferences"
    ADD CONSTRAINT "finance_preferences_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."gear_merges"
    ADD CONSTRAINT "gear_merges_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inbox_accounts"
    ADD CONSTRAINT "inbox_accounts_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inbox_develop_rings"
    ADD CONSTRAINT "inbox_develop_rings_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inbox_develop_rings"
    ADD CONSTRAINT "inbox_develop_rings_roll_id_fkey" FOREIGN KEY ("roll_id") REFERENCES "public"."rolls"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inbox_notices"
    ADD CONSTRAINT "inbox_notices_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."cameras"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inbox_notices"
    ADD CONSTRAINT "inbox_notices_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inbox_notices"
    ADD CONSTRAINT "inbox_notices_policy_id_fkey" FOREIGN KEY ("policy_id") REFERENCES "public"."inbox_policy_notices"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."inbox_notices"
    ADD CONSTRAINT "inbox_notices_roll_id_fkey" FOREIGN KEY ("roll_id") REFERENCES "public"."rolls"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inbox_policy_notices"
    ADD CONSTRAINT "inbox_policy_notices_published_by_fkey" FOREIGN KEY ("published_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."inbox_seen_keys"
    ADD CONSTRAINT "inbox_seen_keys_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."inventory_commands"
    ADD CONSTRAINT "inventory_commands_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."lab_charges"
    ADD CONSTRAINT "lab_charges_currency_fkey" FOREIGN KEY ("currency") REFERENCES "public"."currencies"("code");



ALTER TABLE ONLY "public"."lab_charges"
    ADD CONSTRAINT "lab_charges_lab_id_fkey" FOREIGN KEY ("lab_id") REFERENCES "public"."labs"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."lab_charges"
    ADD CONSTRAINT "lab_charges_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."lab_charges"
    ADD CONSTRAINT "lab_charges_roll_id_fkey" FOREIGN KEY ("roll_id") REFERENCES "public"."rolls"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."lab_merges"
    ADD CONSTRAINT "lab_merges_absorbed_lab_id_fkey" FOREIGN KEY ("absorbed_lab_id") REFERENCES "public"."labs"("id");



ALTER TABLE ONLY "public"."lab_merges"
    ADD CONSTRAINT "lab_merges_canonical_lab_id_fkey" FOREIGN KEY ("canonical_lab_id") REFERENCES "public"."labs"("id");



ALTER TABLE ONLY "public"."labs"
    ADD CONSTRAINT "labs_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."labs"
    ADD CONSTRAINT "labs_merged_into_id_fkey" FOREIGN KEY ("merged_into_id") REFERENCES "public"."labs"("id");



ALTER TABLE ONLY "public"."labs"
    ADD CONSTRAINT "labs_reviewed_by_fkey" FOREIGN KEY ("reviewed_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."lens_models"
    ADD CONSTRAINT "lens_models_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."lens_models"
    ADD CONSTRAINT "lens_models_manufacturer_id_fkey" FOREIGN KEY ("manufacturer_id") REFERENCES "public"."manufacturers"("id");



ALTER TABLE ONLY "public"."lens_models"
    ADD CONSTRAINT "lens_models_merged_into_fkey" FOREIGN KEY ("merged_into") REFERENCES "public"."lens_models"("id");



ALTER TABLE ONLY "public"."lens_models"
    ADD CONSTRAINT "lens_models_mount_id_fkey" FOREIGN KEY ("mount_id") REFERENCES "public"."lens_mounts"("id");



ALTER TABLE ONLY "public"."lens_models"
    ADD CONSTRAINT "lens_models_reviewed_by_fkey" FOREIGN KEY ("reviewed_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."lens_mounts"
    ADD CONSTRAINT "lens_mounts_merged_into_fkey" FOREIGN KEY ("merged_into") REFERENCES "public"."lens_mounts"("id");



ALTER TABLE ONLY "public"."lenses"
    ADD CONSTRAINT "lenses_lens_model_id_fkey" FOREIGN KEY ("lens_model_id") REFERENCES "public"."lens_models"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."lenses"
    ADD CONSTRAINT "lenses_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."manufacturers"
    ADD CONSTRAINT "manufacturers_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."manufacturers"
    ADD CONSTRAINT "manufacturers_merged_into_fkey" FOREIGN KEY ("merged_into") REFERENCES "public"."manufacturers"("id");



ALTER TABLE ONLY "public"."manufacturers"
    ADD CONSTRAINT "manufacturers_reviewed_by_fkey" FOREIGN KEY ("reviewed_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."places"
    ADD CONSTRAINT "places_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profile_preferences"
    ADD CONSTRAINT "profile_preferences_favorite_camera_id_fkey" FOREIGN KEY ("favorite_camera_id") REFERENCES "public"."cameras"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."profile_preferences"
    ADD CONSTRAINT "profile_preferences_favorite_film_stock_id_fkey" FOREIGN KEY ("favorite_film_stock_id") REFERENCES "public"."film_stocks"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."profile_preferences"
    ADD CONSTRAINT "profile_preferences_favorite_lens_id_fkey" FOREIGN KEY ("favorite_lens_id") REFERENCES "public"."lenses"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."profile_preferences"
    ADD CONSTRAINT "profile_preferences_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_approved_by_fkey" FOREIGN KEY ("approved_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_rejected_by_fkey" FOREIGN KEY ("rejected_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."push_log"
    ADD CONSTRAINT "push_log_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."roll_exposures"
    ADD CONSTRAINT "roll_exposures_lens_id_fkey" FOREIGN KEY ("lens_id") REFERENCES "public"."lenses"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."roll_exposures"
    ADD CONSTRAINT "roll_exposures_roll_id_fkey" FOREIGN KEY ("roll_id") REFERENCES "public"."rolls"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."rolls"
    ADD CONSTRAINT "rolls_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."cameras"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."rolls"
    ADD CONSTRAINT "rolls_dev_lab_id_fkey" FOREIGN KEY ("dev_lab_id") REFERENCES "public"."labs"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."rolls"
    ADD CONSTRAINT "rolls_film_stock_id_fkey" FOREIGN KEY ("film_stock_id") REFERENCES "public"."film_stocks"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."rolls"
    ADD CONSTRAINT "rolls_lens_id_fkey" FOREIGN KEY ("lens_id") REFERENCES "public"."lenses"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."rolls"
    ADD CONSTRAINT "rolls_owner_user_id_fkey" FOREIGN KEY ("owner_user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."rolls"
    ADD CONSTRAINT "rolls_scan_lab_id_fkey" FOREIGN KEY ("scan_lab_id") REFERENCES "public"."labs"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."user_roles"
    ADD CONSTRAINT "user_roles_granted_by_fkey" FOREIGN KEY ("granted_by") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."user_roles"
    ADD CONSTRAINT "user_roles_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



CREATE POLICY "claims_auth_read" ON "app_private"."username_claims" FOR SELECT TO "supabase_auth_admin" USING (true);



CREATE POLICY "claims_executor_policy" ON "app_private"."username_claims" TO "analog_profile_identity_executor" USING (true) WITH CHECK (true);



CREATE POLICY "identities_executor_policy" ON "app_private"."profile_identities" TO "analog_profile_identity_executor" USING (true) WITH CHECK (true);



CREATE POLICY "identity_auth_policy" ON "app_private"."identity_policy" FOR SELECT TO "supabase_auth_admin" USING (true);



CREATE POLICY "identity_executor_policy" ON "app_private"."identity_policy" FOR SELECT TO "analog_profile_identity_executor" USING (true);



ALTER TABLE "app_private"."identity_policy" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "app_private"."profile_identities" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "app_private"."username_claims" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."achievement_ranks" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "achievement_ranks_insert_own" ON "public"."achievement_ranks" FOR INSERT TO "authenticated" WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT ('achievements'::"text" = ANY ("public"."my_features"())))));



CREATE POLICY "achievement_ranks_select_own" ON "public"."achievement_ranks" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "achievement_ranks_update_own" ON "public"."achievement_ranks" FOR UPDATE TO "authenticated" USING ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT ('achievements'::"text" = ANY ("public"."my_features"()))))) WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT ('achievements'::"text" = ANY ("public"."my_features"())))));



ALTER TABLE "public"."admin_action_approvals" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "admin_action_approvals_select" ON "public"."admin_action_approvals" FOR SELECT USING ("public"."app_is_admin"("auth"."uid"()));



ALTER TABLE "public"."admin_actions" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "admin_actions_select" ON "public"."admin_actions" FOR SELECT USING ("public"."app_is_admin"("auth"."uid"()));



CREATE POLICY "admin_profiles_select" ON "public"."profiles" FOR SELECT USING ("public"."app_is_admin"("auth"."uid"()));



CREATE POLICY "admin_roles_select" ON "public"."user_roles" FOR SELECT USING ("public"."app_is_admin"("auth"."uid"()));



ALTER TABLE "public"."annual_film_goals" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "annual_film_goals_delete_own" ON "public"."annual_film_goals" FOR DELETE TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "annual_film_goals_insert_own" ON "public"."annual_film_goals" FOR INSERT TO "authenticated" WITH CHECK (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "annual_film_goals_select_own" ON "public"."annual_film_goals" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "annual_film_goals_update_own" ON "public"."annual_film_goals" FOR UPDATE TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid"))) WITH CHECK (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."camera_models" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "camera_models_select" ON "public"."camera_models" FOR SELECT TO "authenticated" USING ((("status" = 'approved'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND ("status" = ANY (ARRAY['pending'::"text", 'rejected'::"text"]))) OR "public"."app_is_admin"(( SELECT "auth"."uid"() AS "uid"))));



ALTER TABLE "public"."cameras" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "cameras_owner_delete" ON "public"."cameras" FOR DELETE USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "cameras_owner_insert" ON "public"."cameras" FOR INSERT WITH CHECK ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "cameras_owner_select" ON "public"."cameras" FOR SELECT USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "cameras_owner_update" ON "public"."cameras" FOR UPDATE USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text")))))) WITH CHECK (("owner_user_id" = "auth"."uid"()));



ALTER TABLE "public"."catalog_changes" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "catalog_changes_admin_select" ON "public"."catalog_changes" FOR SELECT TO "authenticated" USING ("public"."app_is_admin"(( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."challenge_enrollments" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "challenge_enrollments_insert_own" ON "public"."challenge_enrollments" FOR INSERT TO "authenticated" WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT ('achievements'::"text" = ANY ("public"."my_features"()))) AND "app_private"."challenge_month_open"("month") AND ("challenge_id" = "public"."month_challenge"("month"))));



CREATE POLICY "challenge_enrollments_select_own" ON "public"."challenge_enrollments" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."challenge_months" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "challenge_months_select" ON "public"."challenge_months" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."challenge_period_enrollments" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "challenge_period_enrollments_insert_own" ON "public"."challenge_period_enrollments" FOR INSERT TO "authenticated" WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT ('achievements'::"text" = ANY ("public"."my_features"()))) AND "app_private"."challenge_period_open"("period") AND ("challenge_id" = "public"."period_challenge"("period"))));



CREATE POLICY "challenge_period_enrollments_select_own" ON "public"."challenge_period_enrollments" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."challenge_periods" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "challenge_periods_select" ON "public"."challenge_periods" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."challenge_stamps" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "challenge_stamps_insert_own" ON "public"."challenge_stamps" FOR INSERT TO "authenticated" WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT ('achievements'::"text" = ANY ("public"."my_features"()))) AND "app_private"."challenge_stamp_allowed"("user_id", "challenge_id", "period") AND "app_private"."challenge_stamp_target_ok"("user_id", "challenge_id", "period", "goal_target")));



CREATE POLICY "challenge_stamps_select_own" ON "public"."challenge_stamps" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "challenge_stamps_update_own" ON "public"."challenge_stamps" FOR UPDATE TO "authenticated" USING ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT ('achievements'::"text" = ANY ("public"."my_features"()))))) WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT ('achievements'::"text" = ANY ("public"."my_features"())))));



ALTER TABLE "public"."currencies" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "currencies_read" ON "public"."currencies" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."deleted_rows" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "deleted_rows_admin_select" ON "public"."deleted_rows" FOR SELECT USING ("public"."app_is_admin"("auth"."uid"()));



ALTER TABLE "public"."equipment_purchases" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "equipment_purchases_select_own" ON "public"."equipment_purchases" FOR SELECT TO "authenticated" USING ((("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."film_purchases" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "film_purchases_select_own" ON "public"."film_purchases" FOR SELECT TO "authenticated" USING ((("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."film_stocks" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."film_units" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "film_units_select_own" ON "public"."film_units" FOR SELECT TO "authenticated" USING ((("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."finance_preferences" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "finance_preferences_select_own" ON "public"."finance_preferences" FOR SELECT TO "authenticated" USING ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."frame_tags" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."gear_merges" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "gear_merges_select_own" ON "public"."gear_merges" FOR SELECT TO "authenticated" USING ((("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "identity_insert_preferences" ON "public"."profile_preferences" FOR INSERT TO "analog_profile_identity_executor" WITH CHECK (("user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



CREATE POLICY "identity_lock_camera" ON "public"."cameras" FOR UPDATE TO "analog_profile_identity_executor" USING (("owner_user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user"))) WITH CHECK (("owner_user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



CREATE POLICY "identity_lock_lens" ON "public"."lenses" FOR UPDATE TO "analog_profile_identity_executor" USING (("owner_user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user"))) WITH CHECK (("owner_user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



CREATE POLICY "identity_lock_profile" ON "public"."profiles" FOR UPDATE TO "analog_profile_identity_executor" USING (("user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user"))) WITH CHECK (("user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



CREATE POLICY "identity_lock_stock" ON "public"."film_stocks" FOR UPDATE TO "analog_profile_identity_executor" USING (true) WITH CHECK (true);



CREATE POLICY "identity_read_camera" ON "public"."cameras" FOR SELECT TO "analog_profile_identity_executor" USING (("owner_user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



CREATE POLICY "identity_read_lens" ON "public"."lenses" FOR SELECT TO "analog_profile_identity_executor" USING (("owner_user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



CREATE POLICY "identity_read_preferences" ON "public"."profile_preferences" FOR SELECT TO "analog_profile_identity_executor" USING (("user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



CREATE POLICY "identity_read_profile" ON "public"."profiles" FOR SELECT TO "analog_profile_identity_executor" USING (("user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



CREATE POLICY "identity_read_stock" ON "public"."film_stocks" FOR SELECT TO "analog_profile_identity_executor" USING (true);



CREATE POLICY "identity_update_preferences" ON "public"."profile_preferences" FOR UPDATE TO "analog_profile_identity_executor" USING (("user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user"))) WITH CHECK (("user_id" = ( SELECT "app_private"."current_request_user"() AS "current_request_user")));



ALTER TABLE "public"."inbox_accounts" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "inbox_accounts_select_own" ON "public"."inbox_accounts" FOR SELECT TO "authenticated" USING ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."inbox_develop_rings" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "inbox_develop_rings_select_own" ON "public"."inbox_develop_rings" FOR SELECT TO "authenticated" USING ((("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."inbox_notices" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "inbox_notices_select_own" ON "public"."inbox_notices" FOR SELECT TO "authenticated" USING ((("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."inbox_policy_notices" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "inbox_policy_notices_select_approved" ON "public"."inbox_policy_notices" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text")))));



ALTER TABLE "public"."inbox_seen_keys" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "inbox_seen_keys_select_own" ON "public"."inbox_seen_keys" FOR SELECT TO "authenticated" USING ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."inventory_commands" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "inventory_commands_select_own" ON "public"."inventory_commands" FOR SELECT TO "authenticated" USING ((("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."lab_charges" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "lab_charges_select_own" ON "public"."lab_charges" FOR SELECT TO "authenticated" USING ((("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("p"."status" = 'approved'::"text"))))));



ALTER TABLE "public"."lab_merges" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "lab_merges_admin_select" ON "public"."lab_merges" FOR SELECT USING ("public"."app_is_admin"("auth"."uid"()));



ALTER TABLE "public"."labs" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."landmarks" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "landmarks_select" ON "public"."landmarks" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."lens_models" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "lens_models_select" ON "public"."lens_models" FOR SELECT TO "authenticated" USING ((("status" = 'approved'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND ("status" = ANY (ARRAY['pending'::"text", 'rejected'::"text"]))) OR "public"."app_is_admin"(( SELECT "auth"."uid"() AS "uid"))));



ALTER TABLE "public"."lens_mounts" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "lens_mounts_select" ON "public"."lens_mounts" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."lenses" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "lenses_owner_delete" ON "public"."lenses" FOR DELETE USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "lenses_owner_insert" ON "public"."lenses" FOR INSERT WITH CHECK ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "lenses_owner_select" ON "public"."lenses" FOR SELECT USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "lenses_owner_update" ON "public"."lenses" FOR UPDATE USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text")))))) WITH CHECK (("owner_user_id" = "auth"."uid"()));



ALTER TABLE "public"."manufacturers" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "manufacturers_select" ON "public"."manufacturers" FOR SELECT TO "authenticated" USING ((("status" = 'approved'::"text") OR (("created_by" = ( SELECT "auth"."uid"() AS "uid")) AND ("status" = ANY (ARRAY['pending'::"text", 'rejected'::"text"]))) OR "public"."app_is_admin"(( SELECT "auth"."uid"() AS "uid"))));



ALTER TABLE "public"."places" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "places_insert_own" ON "public"."places" FOR INSERT TO "authenticated" WITH CHECK (("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "places_select_own" ON "public"."places" FOR SELECT TO "authenticated" USING (("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "places_update_own" ON "public"."places" FOR UPDATE TO "authenticated" USING (("owner_user_id" = ( SELECT "auth"."uid"() AS "uid"))) WITH CHECK (("owner_user_id" = ( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."private_app_config" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profile_preferences" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profile_preferences_insert_own" ON "public"."profile_preferences" FOR INSERT TO "authenticated" WITH CHECK (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "profile_preferences_select_own" ON "public"."profile_preferences" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "profile_preferences_update_own" ON "public"."profile_preferences" FOR UPDATE TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid"))) WITH CHECK (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profiles_self_insert" ON "public"."profiles" FOR INSERT WITH CHECK ((("user_id" = "auth"."uid"()) AND ("email" = ("auth"."jwt"() ->> 'email'::"text")) AND ("status" = ANY (ARRAY['pending'::"text", 'approved'::"text"])) AND ("rejected_at" IS NULL) AND ("rejected_by" IS NULL)));



CREATE POLICY "profiles_self_select" ON "public"."profiles" FOR SELECT USING (("user_id" = "auth"."uid"()));



CREATE POLICY "profiles_self_update_mobile" ON "public"."profiles" FOR UPDATE USING (("user_id" = "auth"."uid"())) WITH CHECK (("user_id" = "auth"."uid"()));



ALTER TABLE "public"."push_log" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."roll_exposures" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "roll_exposures_owner_delete" ON "public"."roll_exposures" FOR DELETE USING ((EXISTS ( SELECT 1
   FROM ("public"."rolls" "r"
     JOIN "public"."profiles" "p" ON (("p"."user_id" = "auth"."uid"())))
  WHERE (("r"."id" = "roll_exposures"."roll_id") AND ("r"."owner_user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text")))));



CREATE POLICY "roll_exposures_owner_insert" ON "public"."roll_exposures" FOR INSERT WITH CHECK ((EXISTS ( SELECT 1
   FROM ("public"."rolls" "r"
     JOIN "public"."profiles" "p" ON (("p"."user_id" = "auth"."uid"())))
  WHERE (("r"."id" = "roll_exposures"."roll_id") AND ("r"."owner_user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text")))));



CREATE POLICY "roll_exposures_owner_select" ON "public"."roll_exposures" FOR SELECT USING ((EXISTS ( SELECT 1
   FROM ("public"."rolls" "r"
     JOIN "public"."profiles" "p" ON (("p"."user_id" = "auth"."uid"())))
  WHERE (("r"."id" = "roll_exposures"."roll_id") AND ("r"."owner_user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text")))));



CREATE POLICY "roll_exposures_owner_update" ON "public"."roll_exposures" FOR UPDATE USING ((EXISTS ( SELECT 1
   FROM ("public"."rolls" "r"
     JOIN "public"."profiles" "p" ON (("p"."user_id" = "auth"."uid"())))
  WHERE (("r"."id" = "roll_exposures"."roll_id") AND ("r"."owner_user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM ("public"."rolls" "r"
     JOIN "public"."profiles" "p" ON (("p"."user_id" = "auth"."uid"())))
  WHERE (("r"."id" = "roll_exposures"."roll_id") AND ("r"."owner_user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text")))));



ALTER TABLE "public"."rolls" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "rolls_owner_delete" ON "public"."rolls" FOR DELETE USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "rolls_owner_insert" ON "public"."rolls" FOR INSERT WITH CHECK ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "rolls_owner_select" ON "public"."rolls" FOR SELECT USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text"))))));



CREATE POLICY "rolls_owner_update" ON "public"."rolls" FOR UPDATE USING ((("owner_user_id" = "auth"."uid"()) AND (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."user_id" = "auth"."uid"()) AND ("p"."status" = 'approved'::"text")))))) WITH CHECK (("owner_user_id" = "auth"."uid"()));



CREATE POLICY "shared_film_stocks_insert" ON "public"."film_stocks" FOR INSERT WITH CHECK ((("auth"."role"() = 'authenticated'::"text") AND ("created_by" = "auth"."uid"()) AND ("status" = 'pending'::"text") AND ("reviewed_by" IS NULL) AND ("reviewed_at" IS NULL) AND ("merged_into" IS NULL) AND ("in_catalog" IS NOT TRUE)));



CREATE POLICY "shared_film_stocks_select" ON "public"."film_stocks" FOR SELECT USING ((("auth"."role"() = 'authenticated'::"text") AND (("status" = 'approved'::"text") OR (("created_by" = "auth"."uid"()) AND ("status" = ANY (ARRAY['pending'::"text", 'rejected'::"text"]))) OR "public"."app_is_admin"("auth"."uid"()))));



CREATE POLICY "shared_film_stocks_update" ON "public"."film_stocks" FOR UPDATE USING ("public"."app_is_admin"("auth"."uid"())) WITH CHECK ("public"."app_is_admin"("auth"."uid"()));



CREATE POLICY "shared_labs_insert" ON "public"."labs" FOR INSERT WITH CHECK (("auth"."role"() = 'authenticated'::"text"));



CREATE POLICY "shared_labs_select" ON "public"."labs" FOR SELECT USING ((("status" = 'approved'::"text") OR ("created_by" = "auth"."uid"()) OR "public"."app_is_admin"("auth"."uid"())));



CREATE POLICY "shared_labs_update" ON "public"."labs" FOR UPDATE USING ("public"."app_is_admin"("auth"."uid"())) WITH CHECK ("public"."app_is_admin"("auth"."uid"()));



ALTER TABLE "public"."user_roles" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "user_roles_self_insert" ON "public"."user_roles" FOR INSERT WITH CHECK ((("user_id" = "auth"."uid"()) AND ("role" = 'user'::"text") AND ("is_founder" = false) AND ("granted_by" IS NULL)));



CREATE POLICY "user_roles_self_select" ON "public"."user_roles" FOR SELECT USING (("user_id" = "auth"."uid"()));



GRANT USAGE ON SCHEMA "app_private" TO "analog_profile_identity_executor";
GRANT USAGE ON SCHEMA "app_private" TO "authenticated";
GRANT USAGE ON SCHEMA "app_private" TO "supabase_auth_admin";



GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT USAGE ON SCHEMA "public" TO "analog_profile_identity_executor";
GRANT USAGE ON SCHEMA "public" TO "supabase_auth_admin";



REVOKE ALL ON FUNCTION "app_private"."camera_model_collisions"("p_from" bigint, "p_into" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."camera_model_fields_ok"("p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_year_from" integer, "p_year_to" integer) FROM PUBLIC;



GRANT ALL ON TABLE "public"."camera_models" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."camera_models" TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."camera_model_snapshot"("m" "public"."camera_models") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."camera_models_follow"("p_models" bigint[]) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."camera_roll_format"("p_format" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."camera_text_key"("p_maker" "text", "p_model" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."camera_text_model"("p_maker" "text", "p_model" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."camera_text_split"("p_maker" "text", "p_model" "text", OUT "maker" "text", OUT "model" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."camera_text_suggestion"("p_maker" "text", "p_model" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."cameras_follow_model"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."cameras_link_by_key"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."charge_lab"("p_kind" "text", "p_dev_lab" bigint, "p_scan_lab" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."check_film_line"("p_film_stock_id" bigint, "p_format" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."check_identity_links"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."check_local_date"("p_today" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."check_purchase_fields"("p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."claim_username"("uid" "uuid", "candidate" "text", "old_name" "text", "at_time" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."cleanup_username_holds"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."command_record"("p_owner" "uuid", "p_command_id" "uuid", "p_kind" "text", "p_request" "jsonb", "p_result" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."command_replay"("p_owner" "uuid", "p_command_id" "uuid", "p_kind" "text", "p_request" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."costs_freeze_equipment"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."costs_freeze_roll"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."costs_set_source"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."costs_writer"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."current_request_user"() FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."current_request_user"() TO "analog_profile_identity_executor";



REVOKE ALL ON FUNCTION "app_private"."dedupe_film_stocks"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."feature_enabled"("p_user" "uuid", "p_feature" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."film_process_ok"("p_process" "text") FROM PUBLIC;



GRANT ALL ON FUNCTION "app_private"."film_stock_key"("p_manufacturer" "text", "p_name" "text") TO "authenticated";



GRANT ALL ON TABLE "public"."film_stocks" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."film_stocks" TO "authenticated";



GRANT SELECT("id"),UPDATE("id") ON TABLE "public"."film_stocks" TO "analog_profile_identity_executor";



GRANT SELECT("status") ON TABLE "public"."film_stocks" TO "analog_profile_identity_executor";



GRANT SELECT("created_by") ON TABLE "public"."film_stocks" TO "analog_profile_identity_executor";



REVOKE ALL ON FUNCTION "app_private"."film_stock_snapshot"("f" "public"."film_stocks") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."film_stocks_manufacturer"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."film_unit_expired"("p_expiration" "jsonb", "p_declared_fresh" boolean, "p_on" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."gear_live"("p_kind" "text", "p_id" bigint, "p_owner" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."gear_live"("p_kind" "text", "p_id" bigint, "p_owner" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."inactivity_delete_on"("p_last" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inactivity_eom"("p_now" timestamp with time zone, "p_months" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inactivity_last_activity"("p_uid" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inactivity_mail_claim"("p_limit" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inactivity_mail_complete"("p_id" "uuid", "p_status" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inactivity_mail_due"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inactivity_mail_flush"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inactivity_monthly"("p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inactivity_purge"("p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_activate"("p_uid" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_admin_block"("p_uid" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_caller"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_camera_kind"("p_camera_id" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_cleanup"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_develop_waiting"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_eval_backlog"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_eval_develop"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_eval_gaps"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_eval_username"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_evaluate"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_has_username"("p_uid" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_local_date"("p_uid" "uuid", "p_at" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_payload"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_reminders_on"("p_uid" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_resolve"("p_uid" "uuid", "p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_roll_gaps"("p_uid" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_roll_has_lens"("p_roll_id" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_tick"("p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_unread"("p_uid" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_username_chosen"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inbox_zone"("p_uid" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."inventory_writer"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."iso_at_thirds"("p_iso" integer, "p_thirds" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_adapted_mounts"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_frames_follow"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_model_collisions"("p_from" bigint, "p_into" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_model_fields_ok"("p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric, "p_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_model_key"("p_name" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_optics_ok"("p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric, "p_aperture_tele" numeric) FROM PUBLIC;



GRANT ALL ON TABLE "public"."lens_models" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."lens_models" TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."lens_model_snapshot"("m" "public"."lens_models") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_models_follow"("p_models" bigint[]) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_mount_live"("p_id" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_mount_named"("p_name" "text") FROM PUBLIC;



GRANT ALL ON TABLE "public"."lens_mounts" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."lens_mounts" TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."lens_mount_snapshot"("m" "public"."lens_mounts") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_text_key"("p_maker" "text", "p_model" "text", "p_mount" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_text_model"("p_maker" "text", "p_model" "text", "p_mount" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_text_suggestion"("p_maker" "text", "p_model" "text", "p_mount" "text", "p_focal_min" integer, "p_focal_max" integer, "p_aperture" numeric) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lens_typed_key"("p_maker" "text", "p_model" "text") FROM PUBLIC;



GRANT ALL ON TABLE "public"."lenses" TO "anon";
GRANT ALL ON TABLE "public"."lenses" TO "authenticated";
GRANT ALL ON TABLE "public"."lenses" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT("id"),UPDATE("id") ON TABLE "public"."lenses" TO "analog_profile_identity_executor";



GRANT SELECT("owner_user_id") ON TABLE "public"."lenses" TO "analog_profile_identity_executor";



REVOKE ALL ON FUNCTION "app_private"."lens_written"("l" "public"."lenses") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lenses_follow_model"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lenses_link_by_key"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."lenses_to_model"("p_ids" bigint[], "p_model" bigint, "p_keep" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."line_flags_request"("p_refrigerated" boolean, "p_respooled" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."manufacturer_cameras_follow"("p_maker" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."manufacturer_films_follow"("p_maker" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."manufacturer_for"("p_name" "text", "p_owner" "uuid", "p_approved" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."manufacturer_key"("p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."manufacturer_key"("p_name" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."manufacturer_lenses_follow"("p_maker" bigint) FROM PUBLIC;



GRANT ALL ON TABLE "public"."manufacturers" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."manufacturers" TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."manufacturer_snapshot"("m" "public"."manufacturers") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."match_cameras"("p_ids" bigint[], "p_model" bigint, "p_batch" "uuid", "p_by" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."match_cameras_by_key"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."match_lenses"("p_ids" bigint[], "p_model" bigint, "p_keep" boolean, "p_batch" "uuid", "p_by" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."match_lenses_by_key"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."merge_film_stock"("p_from" bigint, "p_into" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."normalize_expiration"("p" "jsonb") FROM PUBLIC;



GRANT SELECT,REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."film_units" TO "authenticated";
GRANT ALL ON TABLE "public"."film_units" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "app_private"."next_available_unit"("p_owner" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."next_equipment_version"("p_kind" "text", "p_item_id" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."next_roll_code"("p_owner" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."next_roll_purchase_version"("p_roll_id" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."normalize_username"("candidate" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."normalize_username"("candidate" "text") TO "supabase_auth_admin";



REVOKE ALL ON FUNCTION "app_private"."places_label_sync"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."places_labels"("p_owner" "uuid", "p_ids" bigint[]) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."places_resolve"("p_owner" "uuid", "p_names" "text"[]) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."policy_notice_min_days"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."purge_account_trash"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."purge_old_trash"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."push_cleanup"("p_now" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."push_enqueue"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."push_flush"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."push_pull_thirds"("p" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."read_profile_edit"() FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."read_profile_edit"() TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."release_deleted_identity"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."require_admin"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."require_approved"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."require_identity_session"("lock_rows" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."require_identity_session"("lock_rows" boolean) TO "analog_profile_identity_executor";



REVOKE ALL ON FUNCTION "app_private"."resolve_film_line"("p_film_stock_id" bigint, "p_format" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."resolve_film_stock"("p_id" bigint, "p_owner" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."roll_frames_follow_lens"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."rolls_film_visible"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."rolls_freeze_gear"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."rolls_gear_same_owner"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."rolls_guard_gear_snapshot"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."rolls_iso_from_push"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."rolls_mark_to_develop"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."rolls_places_sync"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."rolls_status_dates"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."save_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text", "p_expected_display_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."save_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text", "p_expected_display_name" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."set_first_username"("p_username" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."set_first_username"("p_username" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "app_private"."signup_identity"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."unit_in_line"("u" "public"."film_units", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "app_private"."valid_username"("candidate" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "app_private"."valid_username"("candidate" "text") TO "supabase_auth_admin";



REVOKE ALL ON FUNCTION "public"."admin_behavior_stats"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_behavior_stats"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_behavior_stats"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_camera_match_undo"("p_batch" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_camera_match_undo"("p_batch" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_camera_match_undo"("p_batch" "uuid") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_camera_model_merge"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_camera_model_merge"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_camera_model_merge"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_camera_model_merge_preview"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_camera_model_merge_preview"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_camera_model_merge_preview"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_camera_model_review"("p_id" bigint, "p_decision" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_camera_model_review"("p_id" bigint, "p_decision" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_camera_model_review"("p_id" bigint, "p_decision" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_camera_model_undo_merge"("p_change_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_camera_model_undo_merge"("p_change_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_camera_model_undo_merge"("p_change_id" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_camera_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_camera_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_camera_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_challenge_months"("p_from" "date", "p_to" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_challenge_months"("p_from" "date", "p_to" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_challenge_months"("p_from" "date", "p_to" "date") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_challenge_periods"("p_periods" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_challenge_periods"("p_periods" "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_challenge_periods"("p_periods" "text"[]) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_film_stock_merge"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_film_stock_merge"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_film_stock_merge"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_film_stock_merge_preview"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_film_stock_merge_preview"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_film_stock_merge_preview"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_film_stock_undo_merge"("p_change_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_film_stock_undo_merge"("p_change_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_film_stock_undo_merge"("p_change_id" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_film_stock_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_film_stock_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_film_stock_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_global_stats"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_global_stats"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_global_stats"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_hide_unmatched"("p_maker" "text", "p_model" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_hide_unmatched"("p_maker" "text", "p_model" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_hide_unmatched"("p_maker" "text", "p_model" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_hide_unmatched_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_hide_unmatched_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_hide_unmatched_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_inbox"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_inbox"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_inbox"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lab_update"("p_id" bigint, "p_fields" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lab_update"("p_id" bigint, "p_fields" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lab_update"("p_id" bigint, "p_fields" "jsonb") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_match_undo"("p_batch" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_match_undo"("p_batch" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_match_undo"("p_batch" "uuid") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_model_merge"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_model_merge"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_model_merge"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_model_merge_preview"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_model_merge_preview"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_model_merge_preview"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_model_review"("p_id" bigint, "p_decision" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_model_review"("p_id" bigint, "p_decision" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_model_review"("p_id" bigint, "p_decision" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_model_undo_merge"("p_change_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_model_undo_merge"("p_change_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_model_undo_merge"("p_change_id" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_model_update"("p_id" bigint, "p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_mount_merge"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_mount_merge"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_mount_merge"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_mount_undo_merge"("p_change_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_mount_undo_merge"("p_change_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_mount_undo_merge"("p_change_id" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_lens_mount_update"("p_id" bigint, "p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_lens_mount_update"("p_id" bigint, "p_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_lens_mount_update"("p_id" bigint, "p_name" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_manufacturer_merge"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_manufacturer_merge"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_manufacturer_merge"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_manufacturer_merge_preview"("p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_manufacturer_merge_preview"("p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_manufacturer_merge_preview"("p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_manufacturer_review"("p_id" bigint, "p_decision" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_manufacturer_review"("p_id" bigint, "p_decision" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_manufacturer_review"("p_id" bigint, "p_decision" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_manufacturer_undo_merge"("p_change_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_manufacturer_undo_merge"("p_change_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_manufacturer_undo_merge"("p_change_id" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_manufacturer_update"("p_id" bigint, "p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_manufacturer_update"("p_id" bigint, "p_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_manufacturer_update"("p_id" bigint, "p_name" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_match_cameras"("p_maker" "text", "p_model" "text", "p_model_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_match_cameras"("p_maker" "text", "p_model" "text", "p_model_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_match_cameras"("p_maker" "text", "p_model" "text", "p_model_id" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_match_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text", "p_model_id" bigint, "p_keep_mount" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_match_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text", "p_model_id" bigint, "p_keep_mount" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_match_lenses"("p_maker" "text", "p_model" "text", "p_mount" "text", "p_model_id" bigint, "p_keep_mount" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_merge_labs"("p_absorbed" bigint, "p_canonical" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_merge_labs"("p_absorbed" bigint, "p_canonical" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_merge_labs"("p_absorbed" bigint, "p_canonical" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_set_month_challenge"("p_month" "date", "p_challenge_id" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_set_month_challenge"("p_month" "date", "p_challenge_id" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_set_month_challenge"("p_month" "date", "p_challenge_id" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_set_period_challenge"("p_period" "text", "p_challenge_id" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_set_period_challenge"("p_period" "text", "p_challenge_id" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_set_period_challenge"("p_period" "text", "p_challenge_id" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."profiles" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT ON TABLE "public"."profiles" TO "authenticated";



GRANT SELECT("user_id"),UPDATE("user_id") ON TABLE "public"."profiles" TO "analog_profile_identity_executor";



GRANT SELECT("display_name"),UPDATE("display_name") ON TABLE "public"."profiles" TO "analog_profile_identity_executor";



GRANT SELECT("status") ON TABLE "public"."profiles" TO "analog_profile_identity_executor";



GRANT UPDATE("last_mobile_version") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("last_mobile_seen_at") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("last_terms_accepted_version") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("last_terms_accepted_at") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("notification_prefs") ON TABLE "public"."profiles" TO "authenticated";



REVOKE ALL ON FUNCTION "public"."admin_set_profile_status"("p_target_user_id" "uuid", "p_status" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_set_profile_status"("p_target_user_id" "uuid", "p_status" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT ALL ON FUNCTION "public"."admin_set_profile_status"("p_target_user_id" "uuid", "p_status" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."admin_undo_lab_merge"("p_merge_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_undo_lab_merge"("p_merge_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_undo_lab_merge"("p_merge_id" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_unmatched_cameras"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_unmatched_cameras"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_unmatched_cameras"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."admin_unmatched_lenses"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_unmatched_lenses"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_unmatched_lenses"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."app_is_admin"("p_user_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."app_is_admin"("p_user_id" "uuid") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT ALL ON FUNCTION "public"."app_is_admin"("p_user_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."app_is_admin"("p_user_id" "uuid") TO "analog_profile_identity_executor";



REVOKE ALL ON FUNCTION "public"."app_is_founder"("p_user_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."app_is_founder"("p_user_id" "uuid") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT ALL ON FUNCTION "public"."app_is_founder"("p_user_id" "uuid") TO "authenticated";



GRANT ALL ON FUNCTION "public"."archivar_fila_borrada"() TO "anon";
GRANT ALL ON FUNCTION "public"."archivar_fila_borrada"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."archivar_fila_borrada"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."before_user_created_username"("event" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."before_user_created_username"("event" "jsonb") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT ALL ON FUNCTION "public"."before_user_created_username"("event" "jsonb") TO "supabase_auth_admin";



REVOKE ALL ON FUNCTION "public"."borrado_de_cuenta_en_curso"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."borrado_de_cuenta_en_curso"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."borrado_de_cuenta_en_curso"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."admin_actions" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."admin_actions" TO "authenticated";



REVOKE ALL ON FUNCTION "public"."cancel_admin_action"("p_action_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_admin_action"("p_action_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."cancel_admin_action"("p_action_id" "uuid", "p_reason" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."cast_admin_action_vote"("p_action_id" "uuid", "p_decision" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cast_admin_action_vote"("p_action_id" "uuid", "p_decision" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT ALL ON FUNCTION "public"."cast_admin_action_vote"("p_action_id" "uuid", "p_decision" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."catalog_manufacturers"("p_kind" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."catalog_manufacturers"("p_kind" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."catalog_manufacturers"("p_kind" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."clear_push_token"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."clear_push_token"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."clear_push_token"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."costs_summary"("p_currency" "text", "p_year" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."costs_summary"("p_currency" "text", "p_year" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."costs_summary"("p_currency" "text", "p_year" integer) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."delete_my_account"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_my_account"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."delete_my_account"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."ensure_film_stock"("p_manufacturer" "text", "p_name" "text", "p_iso" integer, "p_type" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ensure_film_stock"("p_manufacturer" "text", "p_name" "text", "p_iso" integer, "p_type" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ensure_film_stock"("p_manufacturer" "text", "p_name" "text", "p_iso" integer, "p_type" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."equipment_cost_set"("p_command_id" "uuid", "p_kind" "text", "p_item_id" bigint, "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_purchased_on" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."equipment_cost_set"("p_command_id" "uuid", "p_kind" "text", "p_item_id" bigint, "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_purchased_on" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."equipment_cost_set"("p_command_id" "uuid", "p_kind" "text", "p_item_id" bigint, "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_purchased_on" "date") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."expense_restore"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."expense_restore"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."expense_restore"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."expense_update"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_paid_on" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."expense_update"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_paid_on" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."expense_update"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer, "p_amount_minor" bigint, "p_currency" "text", "p_paid_on" "date") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."expense_void"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."expense_void"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."expense_void"("p_command_id" "uuid", "p_source" "text", "p_id" "uuid", "p_expected_version" integer) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."exposure_set_country"("p_id" "uuid", "p_lat" double precision, "p_lng" double precision, "p_country" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."exposure_set_country"("p_id" "uuid", "p_lat" double precision, "p_lng" double precision, "p_country" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."exposure_set_country"("p_id" "uuid", "p_lat" double precision, "p_lng" double precision, "p_country" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."film_cost_set"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."film_cost_set"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."film_cost_set"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."frenar_borrado_masivo"() TO "anon";
GRANT ALL ON FUNCTION "public"."frenar_borrado_masivo"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."frenar_borrado_masivo"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."frenar_borrado_masivo_exposiciones"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."frenar_borrado_masivo_exposiciones"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."frenar_borrado_masivo_exposiciones"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."gear_match_key"("p_maker" "text", "p_model" "text", "p_mount" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."gear_match_key"("p_maker" "text", "p_model" "text", "p_mount" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."gear_match_key"("p_maker" "text", "p_model" "text", "p_mount" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."gear_merge"("p_kind" "text", "p_from" bigint, "p_into" bigint, "p_keep_purchase" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."gear_merge"("p_kind" "text", "p_from" bigint, "p_into" bigint, "p_keep_purchase" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."gear_merge"("p_kind" "text", "p_from" bigint, "p_into" bigint, "p_keep_purchase" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."gear_merge_preview"("p_kind" "text", "p_from" bigint, "p_into" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."gear_merge_preview"("p_kind" "text", "p_from" bigint, "p_into" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."gear_merge_preview"("p_kind" "text", "p_from" bigint, "p_into" bigint) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."gear_merge_undo"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."gear_merge_undo"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."gear_merge_undo"("p_id" "uuid") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."gear_normalize_camera"() TO "anon";
GRANT ALL ON FUNCTION "public"."gear_normalize_camera"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."gear_normalize_camera"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."gear_normalize_lens"() TO "anon";
GRANT ALL ON FUNCTION "public"."gear_normalize_lens"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."gear_normalize_lens"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."handle_new_auth_user"() TO "anon";
GRANT ALL ON FUNCTION "public"."handle_new_auth_user"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."handle_new_auth_user"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_answer_camera_lens"("p_camera_id" bigint, "p_interchangeable" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_answer_camera_lens"("p_camera_id" bigint, "p_interchangeable" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_answer_camera_lens"("p_camera_id" bigint, "p_interchangeable" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_dismiss"("p_ids" "uuid"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_dismiss"("p_ids" "uuid"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_dismiss"("p_ids" "uuid"[]) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_dismiss_backlog"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_dismiss_backlog"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_dismiss_backlog"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_dismiss_read"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_dismiss_read"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_dismiss_read"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_list"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_list"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_list"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_mark"("p_ids" "uuid"[], "p_read" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_mark"("p_ids" "uuid"[], "p_read" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_mark"("p_ids" "uuid"[], "p_read" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_mark_admin"("p_read" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_mark_admin"("p_read" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_mark_admin"("p_read" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_mark_all_read"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_mark_all_read"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_mark_all_read"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_mark_seen"("p_keys" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_mark_seen"("p_keys" "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_mark_seen"("p_keys" "text"[]) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_publish_policy"("p_title_es" "text", "p_title_en" "text", "p_summary_es" "text", "p_summary_en" "text", "p_url" "text", "p_effective_on" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_publish_policy"("p_title_es" "text", "p_title_en" "text", "p_summary_es" "text", "p_summary_en" "text", "p_url" "text", "p_effective_on" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_publish_policy"("p_title_es" "text", "p_title_en" "text", "p_summary_es" "text", "p_summary_en" "text", "p_url" "text", "p_effective_on" "date") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inbox_unread_count"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inbox_unread_count"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."inbox_unread_count"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inventory_adjust"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_expected_available" integer, "p_new_available" integer, "p_refrigerated" boolean, "p_respooled" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inventory_adjust"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_expected_available" integer, "p_new_available" integer, "p_refrigerated" boolean, "p_respooled" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inventory_adjust"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_expected_available" integer, "p_new_available" integer, "p_refrigerated" boolean, "p_respooled" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inventory_delete_roll"("p_command_id" "uuid", "p_roll_id" bigint, "p_return_unit" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inventory_delete_roll"("p_command_id" "uuid", "p_roll_id" bigint, "p_return_unit" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inventory_delete_roll"("p_command_id" "uuid", "p_roll_id" bigint, "p_return_unit" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inventory_edit_line"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean, "p_expected_available" integer, "p_new_film_stock_id" bigint, "p_new_expiration_date" "jsonb", "p_new_declared_fresh" boolean, "p_new_refrigerated" boolean, "p_new_respooled" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inventory_edit_line"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean, "p_expected_available" integer, "p_new_film_stock_id" bigint, "p_new_expiration_date" "jsonb", "p_new_declared_fresh" boolean, "p_new_refrigerated" boolean, "p_new_respooled" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inventory_edit_line"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean, "p_expected_available" integer, "p_new_film_stock_id" bigint, "p_new_expiration_date" "jsonb", "p_new_declared_fresh" boolean, "p_new_refrigerated" boolean, "p_new_respooled" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inventory_load"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_today" "date", "p_camera_id" bigint, "p_lens_id" bigint, "p_exp_count" integer, "p_push_pull" "text", "p_created_at" timestamp with time zone, "p_refrigerated" boolean, "p_respooled" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inventory_load"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_today" "date", "p_camera_id" bigint, "p_lens_id" bigint, "p_exp_count" integer, "p_push_pull" "text", "p_created_at" timestamp with time zone, "p_refrigerated" boolean, "p_respooled" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inventory_load"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_today" "date", "p_camera_id" bigint, "p_lens_id" bigint, "p_exp_count" integer, "p_push_pull" "text", "p_created_at" timestamp with time zone, "p_refrigerated" boolean, "p_respooled" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inventory_receive"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date", "p_groups" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inventory_receive"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date", "p_groups" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."inventory_receive"("p_command_id" "uuid", "p_film_stock_id" bigint, "p_format" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date", "p_groups" "jsonb") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inventory_swap"("p_command_id" "uuid", "p_roll_id" bigint, "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inventory_swap"("p_command_id" "uuid", "p_roll_id" bigint, "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inventory_swap"("p_command_id" "uuid", "p_roll_id" bigint, "p_film_stock_id" bigint, "p_format" integer, "p_expiration_date" "jsonb", "p_declared_fresh" boolean, "p_refrigerated" boolean, "p_respooled" boolean) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inventory_update_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inventory_update_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."inventory_update_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer, "p_unit_price_minor" bigint, "p_currency" "text", "p_purchased_on" "date") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."inventory_void_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."inventory_void_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."inventory_void_purchase"("p_command_id" "uuid", "p_purchase_id" "uuid", "p_expected_version" integer) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."lab_costs_save"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected" "jsonb", "p_charges" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."lab_costs_save"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected" "jsonb", "p_charges" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."lab_costs_save"("p_command_id" "uuid", "p_roll_id" bigint, "p_expected" "jsonb", "p_charges" "jsonb") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."lab_usage_stats"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."lab_usage_stats"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."lab_usage_stats"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."labs_force_submission"() TO "anon";
GRANT ALL ON FUNCTION "public"."labs_force_submission"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."labs_force_submission"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."labs_normalize_match_key"() TO "anon";
GRANT ALL ON FUNCTION "public"."labs_normalize_match_key"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."labs_normalize_match_key"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."landing_metrics"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."landing_metrics"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT ALL ON FUNCTION "public"."landing_metrics"() TO "anon";
GRANT ALL ON FUNCTION "public"."landing_metrics"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."landmarks_version"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."landmarks_version"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."landmarks_version"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."month_challenge"("p_month" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."month_challenge"("p_month" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."month_challenge"("p_month" "date") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."month_challenges"("p_from" "date", "p_to" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."month_challenges"("p_from" "date", "p_to" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."month_challenges"("p_from" "date", "p_to" "date") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."my_features"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."my_features"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."my_features"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."normalize_gear_maker"("p_maker" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."normalize_gear_maker"("p_maker" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."normalize_gear_maker"("p_maker" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."notify_admin_action"() TO "anon";
GRANT ALL ON FUNCTION "public"."notify_admin_action"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."notify_admin_action"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."period_challenge"("p_period" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."period_challenge"("p_period" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."period_challenge"("p_period" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."place_add_name"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."place_add_name"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."place_add_name"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."place_from_map"("p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."place_from_map"("p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."place_from_map"("p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."place_link_to_map"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."place_link_to_map"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."place_link_to_map"("p_id" bigint, "p_lang" "text", "p_name" "text", "p_area" "text", "p_lat" double precision, "p_lng" double precision, "p_country_code" "text", "p_apple_id" "text", "p_category" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."place_own"("p_label" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."place_own"("p_label" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."place_own"("p_label" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."place_set_category"("p_id" bigint, "p_apple_id" "text", "p_category" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."place_set_category"("p_id" bigint, "p_apple_id" "text", "p_category" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."place_set_category"("p_id" bigint, "p_apple_id" "text", "p_category" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."preserve_exposure_lens"() TO "anon";
GRANT ALL ON FUNCTION "public"."preserve_exposure_lens"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."preserve_exposure_lens"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."propose_camera_model"("p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."propose_camera_model"("p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."propose_camera_model"("p_manufacturer_id" bigint, "p_name" "text", "p_type" "text", "p_format" "text", "p_frame_sizes" "text"[], "p_mount_id" bigint, "p_interchangeable" boolean, "p_year_from" integer, "p_year_to" integer) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."propose_film_stock"("p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."propose_film_stock"("p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."propose_film_stock"("p_manufacturer_id" bigint, "p_name" "text", "p_iso" integer, "p_type" "text", "p_process" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."propose_lens_model"("p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."propose_lens_model"("p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."propose_lens_model"("p_manufacturer_id" bigint, "p_name" "text", "p_mount_id" bigint, "p_focal_min" integer, "p_focal_max" integer, "p_max_aperture" numeric, "p_max_aperture_tele" numeric, "p_year_from" integer, "p_year_to" integer) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."propose_manufacturer"("p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."propose_manufacturer"("p_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."propose_manufacturer"("p_name" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."push_claim"("p_limit" integer, "p_now" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."push_claim"("p_limit" integer, "p_now" timestamp with time zone) TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."push_complete"("p_outbox_id" "uuid", "p_status" "text", "p_fcm_code" integer, "p_title" "text", "p_body" "text", "p_clear_token" boolean, "p_token" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."push_complete"("p_outbox_id" "uuid", "p_status" "text", "p_fcm_code" integer, "p_title" "text", "p_body" "text", "p_clear_token" boolean, "p_token" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."read_my_profile_edit_state"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."read_my_profile_edit_state"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT ALL ON FUNCTION "public"."read_my_profile_edit_state"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."register_push_token"("p_token" "text", "p_platform" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."register_push_token"("p_token" "text", "p_platform" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."register_push_token"("p_token" "text", "p_platform" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."request_admin_action"("p_action_type" "text", "p_target_user_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."request_admin_action"("p_action_type" "text", "p_target_user_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."request_admin_action"("p_action_type" "text", "p_target_user_id" "uuid", "p_reason" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."review_film_stock"("p_stock_id" bigint, "p_decision" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."review_film_stock"("p_stock_id" bigint, "p_decision" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."review_film_stock"("p_stock_id" bigint, "p_decision" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."review_lab"("p_lab_id" bigint, "p_decision" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."review_lab"("p_lab_id" bigint, "p_decision" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."review_lab"("p_lab_id" bigint, "p_decision" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."save_my_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text", "p_expected_display_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."save_my_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text", "p_expected_display_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."save_my_profile_edit"("p_change_username" boolean, "p_username_candidate" "text", "p_bio" "text", "p_favorite_film_stock_id" bigint, "p_favorite_camera_id" bigint, "p_favorite_lens_id" bigint, "p_expected_identity_revision" "text", "p_expected_preferences_updated_at" timestamp with time zone, "p_display_name" "text", "p_expected_display_name" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."set_default_currency"("p_currency" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_default_currency"("p_currency" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_default_currency"("p_currency" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."set_my_first_username"("p_username" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_my_first_username"("p_username" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_my_first_username"("p_username" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."sync_roll_expiration_date"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."sync_roll_expiration_date"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."touch_mobile_seen"("p_version" "text", "p_timezone" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."touch_mobile_seen"("p_version" "text", "p_timezone" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."touch_mobile_seen"("p_version" "text", "p_timezone" "text") TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."touch_private_profile_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."touch_private_profile_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."touch_private_profile_updated_at"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON FUNCTION "public"."touch_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."touch_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."touch_updated_at"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



REVOKE ALL ON FUNCTION "public"."validate_profile_favorites"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."validate_profile_favorites"() TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT ON TABLE "app_private"."identity_policy" TO "analog_profile_identity_executor";
GRANT SELECT ON TABLE "app_private"."identity_policy" TO "supabase_auth_admin";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "app_private"."profile_identities" TO "analog_profile_identity_executor";



GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "app_private"."username_claims" TO "analog_profile_identity_executor";
GRANT SELECT ON TABLE "app_private"."username_claims" TO "supabase_auth_admin";



GRANT ALL ON TABLE "public"."achievement_ranks" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT ON TABLE "public"."achievement_ranks" TO "authenticated";



GRANT UPDATE("seen_at") ON TABLE "public"."achievement_ranks" TO "authenticated";



GRANT ALL ON SEQUENCE "public"."achievement_ranks_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."achievement_ranks_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."achievement_ranks_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."admin_action_approvals" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."admin_action_approvals" TO "authenticated";



GRANT ALL ON TABLE "public"."annual_film_goals" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."annual_film_goals" TO "authenticated";



GRANT ALL ON SEQUENCE "public"."camera_models_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."camera_models_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."camera_models_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."cameras" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."cameras" TO "authenticated";



GRANT SELECT("id"),UPDATE("id") ON TABLE "public"."cameras" TO "analog_profile_identity_executor";



GRANT SELECT("owner_user_id") ON TABLE "public"."cameras" TO "analog_profile_identity_executor";



GRANT ALL ON SEQUENCE "public"."cameras_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."cameras_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."catalog_changes" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."catalog_changes" TO "authenticated";



GRANT ALL ON SEQUENCE "public"."catalog_changes_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."catalog_changes_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."catalog_changes_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."challenge_enrollments" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."challenge_enrollments" TO "authenticated";



GRANT INSERT("user_id") ON TABLE "public"."challenge_enrollments" TO "authenticated";



GRANT INSERT("month") ON TABLE "public"."challenge_enrollments" TO "authenticated";



GRANT INSERT("challenge_id") ON TABLE "public"."challenge_enrollments" TO "authenticated";



GRANT ALL ON TABLE "public"."challenge_months" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT("month") ON TABLE "public"."challenge_months" TO "authenticated";



GRANT SELECT("challenge_id") ON TABLE "public"."challenge_months" TO "authenticated";



GRANT ALL ON TABLE "public"."challenge_period_enrollments" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."challenge_period_enrollments" TO "authenticated";



GRANT INSERT("user_id") ON TABLE "public"."challenge_period_enrollments" TO "authenticated";



GRANT INSERT("period") ON TABLE "public"."challenge_period_enrollments" TO "authenticated";



GRANT INSERT("challenge_id") ON TABLE "public"."challenge_period_enrollments" TO "authenticated";



GRANT ALL ON TABLE "public"."challenge_periods" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT("period") ON TABLE "public"."challenge_periods" TO "authenticated";



GRANT SELECT("challenge_id") ON TABLE "public"."challenge_periods" TO "authenticated";



GRANT ALL ON TABLE "public"."challenge_stamps" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."challenge_stamps" TO "authenticated";



GRANT INSERT("user_id") ON TABLE "public"."challenge_stamps" TO "authenticated";



GRANT INSERT("challenge_id") ON TABLE "public"."challenge_stamps" TO "authenticated";



GRANT INSERT("period") ON TABLE "public"."challenge_stamps" TO "authenticated";



GRANT INSERT("earned_on") ON TABLE "public"."challenge_stamps" TO "authenticated";



GRANT INSERT("seen_at"),UPDATE("seen_at") ON TABLE "public"."challenge_stamps" TO "authenticated";



GRANT INSERT("goal_target") ON TABLE "public"."challenge_stamps" TO "authenticated";



GRANT ALL ON SEQUENCE "public"."challenge_stamps_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."challenge_stamps_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."challenge_stamps_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT,REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."currencies" TO "authenticated";
GRANT ALL ON TABLE "public"."currencies" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."deleted_rows" TO "anon";
GRANT ALL ON TABLE "public"."deleted_rows" TO "authenticated";
GRANT ALL ON TABLE "public"."deleted_rows" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON SEQUENCE "public"."deleted_rows_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."deleted_rows_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."deleted_rows_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT,REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."equipment_purchases" TO "authenticated";
GRANT ALL ON TABLE "public"."equipment_purchases" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT,REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."film_purchases" TO "authenticated";
GRANT ALL ON TABLE "public"."film_purchases" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT,REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."lab_charges" TO "authenticated";
GRANT ALL ON TABLE "public"."lab_charges" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."labs" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."labs" TO "authenticated";



GRANT ALL ON TABLE "public"."rolls" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."rolls" TO "authenticated";



GRANT ALL ON TABLE "public"."expense_origins" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."expense_origins" TO "authenticated";



GRANT ALL ON TABLE "public"."expense_currencies" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."expense_currencies" TO "authenticated";



GRANT ALL ON TABLE "public"."film_inventory_lines" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."film_inventory_lines" TO "authenticated";



GRANT ALL ON TABLE "public"."film_purchase_status" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."film_purchase_status" TO "authenticated";



GRANT ALL ON SEQUENCE "public"."film_stocks_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."film_stocks_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT,REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."finance_preferences" TO "authenticated";
GRANT ALL ON TABLE "public"."finance_preferences" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."frame_tags" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."gear_merges" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."gear_merges" TO "authenticated";



GRANT ALL ON TABLE "public"."inbox_accounts" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."inbox_accounts" TO "authenticated";



GRANT ALL ON TABLE "public"."inbox_develop_rings" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."inbox_develop_rings" TO "authenticated";



GRANT ALL ON TABLE "public"."inbox_notices" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."inbox_notices" TO "authenticated";



GRANT ALL ON TABLE "public"."inbox_policy_notices" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT("id") ON TABLE "public"."inbox_policy_notices" TO "authenticated";



GRANT SELECT("title_es") ON TABLE "public"."inbox_policy_notices" TO "authenticated";



GRANT SELECT("title_en") ON TABLE "public"."inbox_policy_notices" TO "authenticated";



GRANT SELECT("summary_es") ON TABLE "public"."inbox_policy_notices" TO "authenticated";



GRANT SELECT("summary_en") ON TABLE "public"."inbox_policy_notices" TO "authenticated";



GRANT SELECT("url") ON TABLE "public"."inbox_policy_notices" TO "authenticated";



GRANT SELECT("effective_on") ON TABLE "public"."inbox_policy_notices" TO "authenticated";



GRANT SELECT("published_at") ON TABLE "public"."inbox_policy_notices" TO "authenticated";



GRANT ALL ON TABLE "public"."inbox_seen_keys" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."inbox_seen_keys" TO "authenticated";



GRANT SELECT,REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."inventory_commands" TO "authenticated";
GRANT ALL ON TABLE "public"."inventory_commands" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."lab_merges" TO "anon";
GRANT ALL ON TABLE "public"."lab_merges" TO "authenticated";
GRANT ALL ON TABLE "public"."lab_merges" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON SEQUENCE "public"."lab_merges_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."lab_merges_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."lab_merges_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON SEQUENCE "public"."labs_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."labs_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."landmarks" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT SELECT("id") ON TABLE "public"."landmarks" TO "authenticated";



GRANT SELECT("list") ON TABLE "public"."landmarks" TO "authenticated";



GRANT SELECT("site_key") ON TABLE "public"."landmarks" TO "authenticated";



GRANT SELECT("name_es") ON TABLE "public"."landmarks" TO "authenticated";



GRANT SELECT("name_en") ON TABLE "public"."landmarks" TO "authenticated";



GRANT SELECT("lat") ON TABLE "public"."landmarks" TO "authenticated";



GRANT SELECT("lng") ON TABLE "public"."landmarks" TO "authenticated";



GRANT SELECT("radius_m") ON TABLE "public"."landmarks" TO "authenticated";



GRANT SELECT("country_code") ON TABLE "public"."landmarks" TO "authenticated";



GRANT ALL ON SEQUENCE "public"."landmarks_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."landmarks_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."landmarks_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON SEQUENCE "public"."lens_models_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."lens_models_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."lens_models_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON SEQUENCE "public"."lens_mounts_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."lens_mounts_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."lens_mounts_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON SEQUENCE "public"."lenses_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."lenses_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."lenses_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON SEQUENCE "public"."manufacturers_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."manufacturers_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."manufacturers_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."places" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."places" TO "authenticated";



GRANT ALL ON SEQUENCE "public"."places_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."places_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."places_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."private_app_config" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."profile_preferences" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."profile_preferences" TO "authenticated";
GRANT SELECT,INSERT ON TABLE "public"."profile_preferences" TO "analog_profile_identity_executor";



GRANT UPDATE("bio") ON TABLE "public"."profile_preferences" TO "analog_profile_identity_executor";



GRANT UPDATE("favorite_film_stock_id") ON TABLE "public"."profile_preferences" TO "analog_profile_identity_executor";



GRANT UPDATE("favorite_camera_id") ON TABLE "public"."profile_preferences" TO "analog_profile_identity_executor";



GRANT UPDATE("favorite_lens_id") ON TABLE "public"."profile_preferences" TO "analog_profile_identity_executor";



GRANT ALL ON TABLE "public"."push_log" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."roll_film_origin" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."roll_film_origin" TO "authenticated";



GRANT ALL ON TABLE "public"."roll_costs" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT ON TABLE "public"."roll_costs" TO "authenticated";



GRANT ALL ON TABLE "public"."roll_exposures" TO "anon";
GRANT ALL ON TABLE "public"."roll_exposures" TO "authenticated";
GRANT ALL ON TABLE "public"."roll_exposures" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."rolls_flat" TO "anon";
GRANT ALL ON TABLE "public"."rolls_flat" TO "authenticated";
GRANT ALL ON TABLE "public"."rolls_flat" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON SEQUENCE "public"."rolls_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."rolls_id_seq" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)



GRANT ALL ON TABLE "public"."user_roles" TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)
GRANT SELECT,INSERT ON TABLE "public"."user_roles" TO "authenticated";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role"; -- secret-scan: allow (Postgres role name in a grant, no value)

REVOKE CREATE ON SCHEMA "app_private" FROM "analog_profile_identity_executor";

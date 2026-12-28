-- Every film has a permanent id for its printed label (ANA-190).
--
-- `client_uuid` came with offline creation (20260706230000) and left empty the
-- films made before it. The QR of a label points to that id, so each film
-- needs one: the empty ones get theirs, a film made without one gets it here,
-- and rolls_flat carries it. The film code (R041) does not change.
--
-- The backfill runs without the table's triggers: only client_uuid changes,
-- updated_at included. The migration checks it and stops if anything else did.

lock table public.rolls in share row exclusive mode;

do $migration$
declare
  v_before text;
  v_after text;
begin
  select md5(string_agg((to_jsonb(r) - 'client_uuid')::text
                        || case when r.client_uuid is null then '' else r.client_uuid::text end, '|' order by r.id))
    into v_before from public.rolls r;
  create temp table roll_link_id_empty on commit drop as
    select id from public.rolls where client_uuid is null;

  alter table public.rolls disable trigger user;
  update public.rolls set client_uuid = gen_random_uuid() where client_uuid is null;
  alter table public.rolls enable trigger user;

  select md5(string_agg((to_jsonb(r) - 'client_uuid')::text
                        || case when e.id is not null then '' else r.client_uuid::text end, '|' order by r.id))
    into v_after from public.rolls r left join roll_link_id_empty e on e.id = r.id;
  if v_before is distinct from v_after then
    raise exception 'the backfill changed more than the empty ids';
  end if;
end
$migration$;

alter table public.rolls
  alter column client_uuid set default gen_random_uuid(),
  alter column client_uuid set not null;

comment on column public.rolls.client_uuid is
  'Permanent id of the film: made by the app when it creates one offline, here otherwise. The QR of a printed label points to it, so it never changes.';

do $migration$
declare
  v_def text := pg_get_viewdef('public.rolls_flat'::regclass, true);
  v_pattern text := $p$ AS "LENS NICKNAME"\s+FROM rolls r$p$;
  v_count int;
begin
  select count(*) into v_count from regexp_matches(v_def, v_pattern, 'g');
  if v_count <> 1 then
    raise exception 'unexpected rolls_flat: its last column appears % times', v_count;
  end if;
  v_def := regexp_replace(v_def, v_pattern,
    E' AS "LENS NICKNAME",\n    r.client_uuid AS "CLIENT UUID"\n   FROM rolls r');
  execute 'create or replace view public.rolls_flat with (security_invoker = true) as ' || v_def;
end
$migration$;

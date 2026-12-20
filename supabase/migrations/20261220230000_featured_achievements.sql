-- Featured achievements: up to three earned pieces an account chooses to
-- show first on its private profile. Kept with the other private profile
-- preferences, so the existing owner-only policies and the account export and
-- deletion already cover it. The app shows only pieces the account earned;
-- the database checks the shape: at most three, no repeats, catalogue-like ids.

create function app_private.valid_featured_achievements(ids text[])
returns boolean
language sql
immutable
set search_path = ''
as $$
  select ids is not null
     and coalesce(pg_catalog.cardinality(ids), 0) <= 3
     and pg_catalog.array_position(ids, null) is null
     and (select pg_catalog.count(distinct x) = pg_catalog.count(*)
            and pg_catalog.bool_and(x ~ '^[a-z0-9_]{2,40}$')
                is distinct from false
          from pg_catalog.unnest(ids) as x)
$$;

comment on function app_private.valid_featured_achievements(text[]) is
  'Shape of profile_preferences.featured_achievements: up to three distinct catalogue-like ids, no nulls.';

alter table public.profile_preferences
  add column featured_achievements text[] not null default '{}'
    constraint profile_preferences_featured_achievements_check
    check (app_private.valid_featured_achievements(featured_achievements));

comment on column public.profile_preferences.featured_achievements is
  'Up to three achievement ids the owner chose to feature, in order.';

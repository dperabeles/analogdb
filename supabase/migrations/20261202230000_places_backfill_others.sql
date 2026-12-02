-- Existing place names become places (places plan, Task 8).
--
-- Every roll that has names and no place ids yet gets them, resolved by the
-- same function the base uses on every write (app_private.places_resolve): a
-- name the owner already has, in any casing or language, reuses that place;
-- otherwise it becomes an own place with the text as written. Nobody's places
-- are shared: each id is one of the roll owner's.
--
-- The rolls keep their names byte for byte and their updated_at: the touch
-- and sync triggers are off for this one statement (the sync would rewrite a
-- name typed in other casing with the place's label).
alter table public.rolls disable trigger rolls_touch;
alter table public.rolls disable trigger rolls_places_sync;

update public.rolls r
   set place_ids = app_private.places_resolve(r.owner_user_id, r.locations)
 where cardinality(r.locations) > 0
   and cardinality(r.place_ids) = 0;

alter table public.rolls enable trigger rolls_places_sync;
alter table public.rolls enable trigger rolls_touch;

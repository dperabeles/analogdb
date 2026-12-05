-- An optional location on each frame (ANA-169). The person adds it from the
-- frame editor: "Where I am" (one GPS reading), a pin on the map, or a copy
-- from another frame. The roll's RLS (owner of the parent roll) already
-- covers the new columns; no view or function reads them. The trash copy
-- (archivar_fila_borrada) keeps them for 30 days, as the privacy policy says.

alter table public.roll_exposures
  add column location_lat double precision
    check (location_lat between -90 and 90),
  add column location_lng double precision
    check (location_lng between -180 and 180),
  add column location_accuracy_m real
    check (location_accuracy_m >= 0),
  add column location_source text
    check (location_source in ('device', 'map', 'copied')),
  add column location_at timestamptz,
  add column location_name text,
  add column location_area text;

-- A point is all or nothing: latitude, longitude, how and when.
alter table public.roll_exposures
  add constraint roll_exposures_location_complete
    check (num_nulls(location_lat, location_lng, location_source, location_at) in (0, 4)),
  add constraint roll_exposures_location_text
    check (location_lat is not null or (location_name is null and location_area is null));

comment on column public.roll_exposures.location_lat is
  'Latitude of where the frame was taken, rounded to 5 decimals by the app. Null: no location.';
comment on column public.roll_exposures.location_lng is
  'Longitude, rounded to 5 decimals. Set together with location_lat, _source and _at.';
comment on column public.roll_exposures.location_accuracy_m is
  'Horizontal accuracy of the phone reading, in meters. Null when picked on the map or copied without one.';
comment on column public.roll_exposures.location_source is
  'device (the phone, on a tap), map (a pin the person placed) or copied (from another frame).';
comment on column public.roll_exposures.location_at is
  'When the location was saved, not when the photo was taken.';
comment on column public.roll_exposures.location_name is
  'Street address Apple gave for the point when it was saved, if any.';
comment on column public.roll_exposures.location_area is
  'Neighborhood, city, region and country for the point, if any.';

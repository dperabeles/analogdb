-- Saving Edit profile with a favorite film failed with 42501.
--
-- app_private.save_profile_edit runs as analog_profile_identity_executor and
-- checks the favorite film with
--   where id = ... and (status = 'approved' or (created_by = uid and status in ('pending','rejected')))
-- but since 20261010221034 the executor could only read film_stocks.id, so
-- every save that carried a favorite film was refused before writing anything.
-- Grant exactly the two columns that check reads. The function returns
-- neither column; nothing new reaches any account.

grant select(status, created_by) on public.film_stocks to analog_profile_identity_executor;

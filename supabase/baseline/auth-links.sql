-- These triggers belong to auth.users, so a public/app_private dump omits them.
-- Same four triggers, timing and functions as production (read 2026-12-11).
-- Fully qualify the functions: schema.sql intentionally clears search_path.
create trigger on_auth_user_created_create_profile after insert on auth.users
  for each row execute function public.handle_new_auth_user();
create trigger release_username_before_auth_delete before delete on auth.users
  for each row execute function app_private.release_deleted_identity();
create trigger zz_auth_user_claim_username after insert on auth.users
  for each row execute function app_private.signup_identity();
create trigger zz_purge_account_trash after delete on auth.users
  for each row execute function app_private.purge_account_trash();

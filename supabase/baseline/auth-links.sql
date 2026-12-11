-- These triggers belong to auth.users, so a public/app_private dump omits them.
-- Fully qualify the bootstrap function: schema.sql intentionally clears search_path.
create trigger on_auth_user_created_create_profile after insert on auth.users
  for each row execute function public.handle_new_auth_user();
create trigger release_username_before_auth_delete before delete on auth.users
  for each row execute function app_private.release_deleted_identity();
create trigger zz_auth_user_claim_username after insert on auth.users
  for each row execute function app_private.signup_identity();

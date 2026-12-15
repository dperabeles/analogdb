-- Neutral state for a new isolated environment, NOT production account data.
-- Requiring a username at signup is off here; turning it on is its own operation.
insert into app_private.identity_policy(singleton, require_username_for_signup)
  values (true, false);
-- Names kept away from new accounts. No UUID or beneficiary is copied.
insert into app_private.username_claims(username, state) values
  ('dperabeles', 'reserved'), ('diegoperabeles', 'blocked'), ('perabeles', 'blocked');
-- Features open to everyone, as in production. Nobody is a member.
insert into app_private.feature_flags(feature, enabled_for_everyone) values
  ('costs', true), ('film_inventory', true);
-- The same scheduled jobs as production. Locally nothing reaches the network:
-- local-guard.sql replaces net.http_post before this runs.
select cron.schedule('inbox_tick', '7 * * * *', 'select app_private.inbox_tick()');
select cron.schedule('profile_username_cleanup', '0 * * * *',
  'select app_private.cleanup_username_holds();');
select cron.schedule('trash_purge', '17 9 * * *', 'select app_private.purge_old_trash()');
select cron.schedule('inactivity_purge', '30 6 1 * *', 'select app_private.inactivity_purge()');
select cron.schedule('inactivity_monthly', '0 15 1 * *', 'select app_private.inactivity_monthly()');
select cron.schedule('inactivity_mail_retry', '37 * * * *',
  'select app_private.inactivity_mail_flush() where app_private.inactivity_mail_due()');

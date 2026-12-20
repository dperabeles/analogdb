-- Earned achievement ranks: private per account, written only by accounts
-- with the 'achievements' feature, and the day a rank was earned never
-- changes. Run inside BEGIN / ROLLBACK after film_inventory_helpers.sql,
-- also immediately after applying the migration. Synthetic accounts only.
do $$
declare
  a uuid; b uuid; c uuid;
  n int;
  d date;
begin
  a := pg_temp.inv_user('ara');
  b := pg_temp.inv_user('arb');
  c := pg_temp.inv_user('arc');
  perform pg_temp.inv_member(a, 'achievements');
  perform pg_temp.inv_member(b, 'achievements');

  -- a) A, with the feature, stores two ranks of its own.
  perform pg_temp.como(a);
  insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on)
  values (a, 'films', 0, '2026-01-05'), (a, 'ghost', 0, '2026-02-01');
  select count(*) into n from public.achievement_ranks;
  assert n = 2, 'a) A ve ' || n || ' filas, esperaba 2';

  -- b) The same rank again changes nothing: the first day stays.
  insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on)
  values (a, 'films', 0, '2027-01-01')
  on conflict (user_id, achievement_id, rank) do nothing;
  select earned_on into d from public.achievement_ranks
   where achievement_id = 'films' and rank = 0;
  assert d = '2026-01-05', 'b) earned_on cambió a ' || d;

  -- c) A marks its rank as seen.
  update public.achievement_ranks set seen_at = now()
   where achievement_id = 'films' and rank = 0;
  assert (select seen_at from public.achievement_ranks
           where achievement_id = 'films' and rank = 0) is not null,
    'c) seen_at no se guardó';

  -- d) The day and the rank cannot be rewritten.
  perform pg_temp.espera_error(
    'update public.achievement_ranks set earned_on = ''2020-01-01''', '42501');
  perform pg_temp.espera_error(
    'update public.achievement_ranks set rank = 5', '42501');

  -- e) Nobody deletes a rank through the API.
  perform pg_temp.espera_error('delete from public.achievement_ranks', '42501');

  -- h) Ranks and ids outside the catalogue's shape are refused.
  perform pg_temp.espera_error(format(
    'insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on)
     values (%L, ''films'', 6, ''2026-01-01'')', a), '23514');
  perform pg_temp.espera_error(format(
    'insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on)
     values (%L, ''Films!'', 0, ''2026-01-01'')', a), '23514');

  -- f) B sees none of A's rows, cannot write as A, nor mark A's as seen.
  perform pg_temp.como(b);
  select count(*) into n from public.achievement_ranks;
  assert n = 0, 'f) B ve ' || n || ' filas de A';
  perform pg_temp.espera_error(format(
    'insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on)
     values (%L, ''frames'', 0, ''2026-01-01'')', a), '42501');
  update public.achievement_ranks set seen_at = now();
  get diagnostics n = row_count;
  assert n = 0, 'f) B marcó ' || n || ' filas de A';

  -- g) C, without the feature, reads its own (none) but cannot write.
  perform pg_temp.como(c);
  select count(*) into n from public.achievement_ranks;
  assert n = 0, 'g) C ve ' || n || ' filas';
  perform pg_temp.espera_error(format(
    'insert into public.achievement_ranks (user_id, achievement_id, rank, earned_on)
     values (%L, ''films'', 0, ''2026-01-01'')', c), '42501');

  -- j) No session reads nothing.
  perform pg_temp.como(null);
  perform pg_temp.espera_error('select count(*) from public.achievement_ranks', '42501');

  -- i) Deleting A's account takes its ranks with it.
  perform pg_temp.como(a);
  perform public.delete_my_account();
  perform pg_temp.yo();
  select count(*) into n from public.achievement_ranks where user_id = a;
  assert n = 0, 'i) quedaron ' || n || ' filas de la cuenta borrada';
end $$;

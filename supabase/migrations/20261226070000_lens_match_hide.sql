-- Putting a group of typed lenses away without linking it to a model, as
-- cameras can (20261121210000). The batch undoes it with
-- admin_lens_match_undo; a lens typed the same way later still shows.
create function public.admin_hide_unmatched_lenses(p_maker text, p_model text, p_mount text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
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

revoke all on function public.admin_hide_unmatched_lenses(text, text, text) from public, anon;
grant execute on function public.admin_hide_unmatched_lenses(text, text, text) to authenticated;

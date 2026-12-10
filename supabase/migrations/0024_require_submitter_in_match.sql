drop policy if exists "linked users create submissions" on public.game_submissions;
create policy "linked users create submissions" on public.game_submissions
for insert to authenticated with check (
  submitter_id = auth.uid()
  and exists (
    select 1 from public.profiles p
    where p.user_id = auth.uid() and p.active and p.player_id is not null
      and (
        exists (select 1 from jsonb_array_elements_text(coalesce(payload->'sideA','[]'::jsonb)) as side(player_id) where side.player_id = p.player_id)
        or exists (select 1 from jsonb_array_elements_text(coalesce(payload->'sideB','[]'::jsonb)) as side(player_id) where side.player_id = p.player_id)
      )
  )
);

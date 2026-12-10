alter table public.profiles add column if not exists avatar_path text;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('player-avatars','player-avatars',true,524288,array['image/webp'])
on conflict (id) do update set public=true,file_size_limit=524288,allowed_mime_types=array['image/webp'];

drop policy if exists "Public can view player avatars" on storage.objects;
create policy "Public can view player avatars" on storage.objects for select to anon, authenticated using (bucket_id='player-avatars');
drop policy if exists "Users upload own player avatar" on storage.objects;
create policy "Users upload own player avatar" on storage.objects for insert to authenticated with check (
  bucket_id='player-avatars' and name like auth.uid()::text || '/%.webp'
  and exists (select 1 from public.profiles p where p.user_id=auth.uid() and p.active)
);
drop policy if exists "Users delete own player avatar" on storage.objects;
create policy "Users delete own player avatar" on storage.objects for delete to authenticated using (
  bucket_id='player-avatars' and name like auth.uid()::text || '/%.webp'
);

drop function if exists public.set_own_profile_customization(text,text);
create or replace function public.set_own_profile_customization(p_nickname text,p_accent text,p_avatar_path text)
returns public.profiles language plpgsql security definer set search_path=public
as $$
declare result public.profiles; previous public.profiles; clean_nickname text;
begin
  clean_nickname := nullif(trim(regexp_replace(coalesce(p_nickname,''),'[[:cntrl:]]','','g')),'');
  if clean_nickname is not null and char_length(clean_nickname)>24 then raise exception 'Nickname must be 24 characters or fewer'; end if;
  if p_accent is not null and p_accent not in ('amber','mint','coral','violet','sky','gold') then raise exception 'Invalid accent color'; end if;
  if p_avatar_path is not null and p_avatar_path !~ ('^'||auth.uid()::text||'/[0-9a-f-]+\.webp$') then raise exception 'Invalid avatar path'; end if;
  select * into previous from public.profiles where user_id=auth.uid() and active for update;
  if previous.user_id is null then raise exception 'Active profile required'; end if;
  update public.profiles set display_nickname=clean_nickname,accent=p_accent,avatar_path=p_avatar_path
    where user_id=auth.uid() and active returning * into result;
  perform public.log_audit_event('set_profile_customization','profile',auth.uid()::text,jsonb_build_object(
    'before',jsonb_build_object('nickname',previous.display_nickname,'accent',previous.accent,'avatar_path',previous.avatar_path),
    'after',jsonb_build_object('nickname',result.display_nickname,'accent',result.accent,'avatar_path',result.avatar_path)));
  return result;
end $$;
grant execute on function public.set_own_profile_customization(text,text,text) to authenticated;

create or replace function public.list_public_player_customizations()
returns table(player_id text,display_nickname text,accent text,avatar_path text)
language sql stable security definer set search_path=public
as $$
  select p.player_id,p.display_nickname,p.accent,p.avatar_path
  from public.profiles p where p.active and p.player_id is not null;
$$;
grant execute on function public.list_public_player_customizations() to anon,authenticated;

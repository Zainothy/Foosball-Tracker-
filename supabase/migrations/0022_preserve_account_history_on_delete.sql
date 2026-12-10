alter table public.game_submissions add column if not exists submitter_username text;
alter table public.profile_requests add column if not exists requester_username text;
alter table public.game_submissions add column if not exists reviewer_username text;
alter table public.profile_requests add column if not exists reviewer_username text;

update public.game_submissions s set submitter_username=p.username from public.profiles p where p.user_id=s.submitter_id and s.submitter_username is null;
update public.profile_requests r set requester_username=p.username from public.profiles p where p.user_id=r.user_id and r.requester_username is null;
update public.game_submissions s set reviewer_username=p.username from public.profiles p where p.user_id=s.reviewed_by and s.reviewer_username is null;
update public.profile_requests r set reviewer_username=p.username from public.profiles p where p.user_id=r.reviewed_by and r.reviewer_username is null;

alter table public.game_submissions alter column submitter_id drop not null;
alter table public.profile_requests alter column user_id drop not null;
alter table public.game_submissions drop constraint if exists game_submissions_submitter_id_fkey;
alter table public.profile_requests drop constraint if exists profile_requests_user_id_fkey;
alter table public.game_submissions drop constraint if exists game_submissions_reviewed_by_fkey;
alter table public.profile_requests drop constraint if exists profile_requests_reviewed_by_fkey;
alter table public.game_submissions add constraint game_submissions_submitter_id_fkey foreign key (submitter_id) references auth.users(id) on delete set null;
alter table public.profile_requests add constraint profile_requests_user_id_fkey foreign key (user_id) references auth.users(id) on delete set null;
alter table public.game_submissions add constraint game_submissions_reviewed_by_fkey foreign key (reviewed_by) references auth.users(id) on delete set null;
alter table public.profile_requests add constraint profile_requests_reviewed_by_fkey foreign key (reviewed_by) references auth.users(id) on delete set null;

create or replace function public.snapshot_account_activity()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if tg_table_name='game_submissions' then
    select username into new.submitter_username from public.profiles where user_id=new.submitter_id;
  else
    select username into new.requester_username from public.profiles where user_id=new.user_id;
  end if;
  return new;
end $$;

drop trigger if exists snapshot_game_submitter on public.game_submissions;
create trigger snapshot_game_submitter before insert on public.game_submissions for each row execute function public.snapshot_account_activity();
drop trigger if exists snapshot_profile_requester on public.profile_requests;
create trigger snapshot_profile_requester before insert on public.profile_requests for each row execute function public.snapshot_account_activity();

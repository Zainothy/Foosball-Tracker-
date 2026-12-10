create or replace function public.audit_account_activity()
returns trigger language plpgsql security definer set search_path = public
as $$
declare actor public.profiles; subject uuid; action_name text; target_name text; detail jsonb; target_id text;
begin
  if tg_table_name = 'game_submissions' then
    subject := new.submitter_id; action_name := 'submit_game'; target_name := 'game_submission';
    target_id := new.id::text;
    detail := jsonb_build_object('played_at', new.played_at, 'payload', new.payload);
  else
    subject := new.user_id; action_name := 'request_profile_link'; target_name := 'profile_request';
    target_id := new.id::text;
    detail := jsonb_build_object('request_type', new.request_type, 'player_id', new.player_id, 'canonical_name', new.canonical_name);
  end if;
  select * into actor from public.profiles where user_id = auth.uid() and active;
  if actor.user_id is null or actor.user_id <> subject then
    raise exception 'Active account required';
  end if;
  insert into public.audit_log(actor_user_id, actor_call_sign, actor_role, action, target_type, target_id, details)
  values (
    actor.user_id, coalesce(actor.username, actor.call_sign), actor.role,
    action_name, target_name, target_id, detail
  );
  return new;
end $$;

drop trigger if exists audit_game_submission_insert on public.game_submissions;
create trigger audit_game_submission_insert after insert on public.game_submissions
for each row execute function public.audit_account_activity();

drop trigger if exists audit_profile_request_insert on public.profile_requests;
create trigger audit_profile_request_insert after insert on public.profile_requests
for each row execute function public.audit_account_activity();

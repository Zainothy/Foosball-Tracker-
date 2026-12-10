create or replace function public.user_has_capability(p_user_id uuid,p_capability text)
returns boolean language sql stable security definer set search_path=public
as $$
  select coalesce((select p.active from public.profiles p where p.user_id=p_user_id),false)
  and case when exists(select 1 from public.authz_user_exceptions e where e.user_id=p_user_id and e.capability_id=p_capability)
    then exists(select 1 from public.authz_user_exceptions e where e.user_id=p_user_id and e.capability_id=p_capability and e.effect='ALLOW')
    else exists(select 1 from public.authz_user_roles ur join public.authz_roles r on r.id=ur.role_id and r.active join public.authz_role_capabilities rc on rc.role_id=r.id and rc.capability_id=p_capability where ur.user_id=p_user_id)
      or (p_capability='games:score_match' and exists(select 1 from public.profiles p where p.user_id=p_user_id and public.role_rank(p.role::text)>=public.role_rank('referee')))
      or (p_capability in ('games:approve_match','authz:manage_roles','authz:assign_roles','audit:view_all','audit:rewind','roster:manage_access') and exists(select 1 from public.profiles p where p.user_id=p_user_id and public.role_rank(p.role::text)>=public.role_rank('sysadmin')))
  end;
$$;
revoke all on function public.user_has_capability(uuid,text) from public,anon,authenticated;
grant execute on function public.user_has_capability(uuid,text) to service_role;

create or replace function public.publish_reviewed_game(p_actor_user_id uuid,p_submission_id uuid,p_expected_v integer,p_new_state jsonb)
returns boolean language plpgsql security definer set search_path=public
as $$
declare actor public.profiles; submission public.game_submissions; current_state jsonb; current_v integer; recovery_id bigint; matching_games integer;
begin
  if not public.user_has_capability(p_actor_user_id,'games:approve_match') then raise exception 'Active game approval permission required'; end if;
  select * into actor from public.profiles where user_id=p_actor_user_id and active;
  select * into submission from public.game_submissions where id=p_submission_id and status='pending' for update;
  if submission.id is null then raise exception 'Submission not found or already reviewed'; end if;
  select state into current_state from public.app_state where id=1 for update;
  if current_state is null then raise exception 'League state not found'; end if;
  current_v:=coalesce((current_state->>'_v')::integer,0);
  if current_v<>p_expected_v then return false; end if;
  if coalesce((p_new_state->>'_v')::integer,-1)<>current_v+1 then raise exception 'Invalid new state version'; end if;
  select count(*) into matching_games from jsonb_array_elements(coalesce(p_new_state->'games','[]'::jsonb)) g(value)
  where g.value->>'id'=submission.payload->>'id'
    and g.value->'sideA'=submission.payload->'sideA' and g.value->'sideB'=submission.payload->'sideB'
    and g.value->'scoreA'=submission.payload->'scoreA' and g.value->'scoreB'=submission.payload->'scoreB';
  if matching_games<>1 then raise exception 'Published result does not match the submitted game'; end if;
  if exists(select 1 from jsonb_array_elements(coalesce(current_state->'games','[]'::jsonb)) g(value) where g.value->>'id'=submission.payload->>'id') then raise exception 'Game is already in official history'; end if;
  insert into public.app_state_history(state) values(current_state) returning id into recovery_id;
  update public.app_state set state=p_new_state where id=1;
  update public.game_submissions set status='approved',reviewed_by=p_actor_user_id,reviewer_username=coalesce(actor.username,actor.call_sign),reviewed_at=now()
    where id=submission.id and status='pending';
  if not found then raise exception 'Submission was reviewed concurrently'; end if;
  insert into public.audit_log(actor_user_id,actor_call_sign,actor_role,action,target_type,target_id,details)
  values(p_actor_user_id,coalesce(actor.username,actor.call_sign),actor.role,'review_game_submission',
    'game_submission',submission.id::text,jsonb_build_object('status','approved','submitter_id',submission.submitter_id,
      'submitter_username',submission.submitter_username,'played_at',submission.played_at,'payload',submission.payload,
      'game_id',submission.payload->>'id','recovery_id',recovery_id,'expected_v',current_v,'new_v',current_v+1));
  return true;
end $$;
revoke all on function public.publish_reviewed_game(uuid,uuid,integer,jsonb) from public,anon,authenticated;
grant execute on function public.publish_reviewed_game(uuid,uuid,integer,jsonb) to service_role;

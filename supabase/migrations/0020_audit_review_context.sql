create or replace function public.review_game_submission(p_submission_id uuid, p_status text)
returns public.game_submissions language plpgsql security definer set search_path = public
as $$
declare submission public.game_submissions;
begin
  if not public.has_capability('games:approve_match') then raise exception 'Not permitted'; end if;
  if p_status not in ('approved','rejected') then raise exception 'Invalid status'; end if;
  update public.game_submissions set status=p_status, reviewed_by=auth.uid(), reviewed_at=now()
    where id=p_submission_id and status='pending' returning * into submission;
  if submission.id is null then raise exception 'Submission not found or already reviewed'; end if;
  perform public.log_audit_event('review_game_submission','game_submission',submission.id::text,
    jsonb_build_object('status',p_status,'submitter_id',submission.submitter_id,'played_at',submission.played_at,'payload',submission.payload));
  return submission;
end $$;

create or replace function public.review_profile_request(p_request_id uuid, p_status text, p_player_id text default null)
returns public.profile_requests language plpgsql security definer set search_path = public
as $$
declare request_row public.profile_requests;
begin
  if not public.has_admin_role('sysadmin') and not public.has_capability('roster:manage_access') then raise exception 'Access management permission required'; end if;
  if p_status not in ('approved','rejected','cancelled') then raise exception 'Invalid request status'; end if;
  update public.profile_requests set status=p_status, reviewed_by=auth.uid(), reviewed_at=now(), player_id=coalesce(p_player_id, player_id)
    where id=p_request_id and status='pending' returning * into request_row;
  if request_row.id is null then raise exception 'Request not found or already reviewed'; end if;
  if p_status='approved' and request_row.request_type='profile_claim' and request_row.player_id is not null then
    update public.profiles set player_id=request_row.player_id where user_id=request_row.user_id;
  end if;
  perform public.log_audit_event('review_profile_request','profile_request',request_row.id::text,
    jsonb_build_object('status',p_status,'request_type',request_row.request_type,'player_id',request_row.player_id,'canonical_name',request_row.canonical_name,'requester_id',request_row.user_id));
  return request_row;
end $$;

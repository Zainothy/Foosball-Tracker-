create or replace function public.review_game_submission(p_submission_id uuid,p_status text)
returns public.game_submissions language plpgsql security definer set search_path=public
as $$
declare submission public.game_submissions;
begin
  if not public.has_capability('games:approve_match') then raise exception 'Not permitted'; end if;
  if p_status<>'rejected' then raise exception 'Approval must use the atomic review endpoint'; end if;
  update public.game_submissions set status='rejected',reviewed_by=auth.uid(),reviewed_at=now()
    where id=p_submission_id and status='pending' returning * into submission;
  if submission.id is null then raise exception 'Submission not found or already reviewed'; end if;
  perform public.log_audit_event('review_game_submission','game_submission',submission.id::text,
    jsonb_build_object('status','rejected','submitter_id',submission.submitter_id,'submitter_username',submission.submitter_username,'played_at',submission.played_at,'payload',submission.payload));
  return submission;
end $$;

create or replace function public.restore_audit_change(p_audit_id bigint,p_expected_v integer)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare event_row public.audit_log; current_state jsonb; prior_state jsonb; restored_state jsonb; current_v integer; rollback_id bigint; target_recovery_id bigint;
begin
  if not public.has_capability('audit:rewind') then raise exception 'Audit rewind permission required'; end if;
  select * into event_row from public.audit_log where id=p_audit_id for share;
  if event_row.id is null or event_row.action not in ('update_state','review_game_submission','restore_audit_change')
    or coalesce(event_row.details->>'recovery_id','') !~ '^[0-9]+$' then raise exception 'This audit event has no exact recovery point'; end if;
  target_recovery_id:=(event_row.details->>'recovery_id')::bigint;
  select state into prior_state from public.app_state_history where id=target_recovery_id;
  if prior_state is null then raise exception 'Recovery point is unavailable'; end if;
  select state into current_state from public.app_state where id=1 for update;
  if current_state is null then raise exception 'League state is unavailable'; end if;
  current_v:=coalesce((current_state->>'_v')::integer,0);
  if current_v<>p_expected_v then return null; end if;
  insert into public.app_state_history(state) values(current_state) returning id into rollback_id;
  restored_state:=prior_state || jsonb_build_object('_v',current_v+1,'_meta',coalesce(prior_state->'_meta','{}'::jsonb)||jsonb_build_object('lastWriteAt',now(),'lastWriterId','audit-rewind:'||p_audit_id));
  update public.app_state set state=restored_state where id=1;
  perform public.log_audit_event('restore_audit_change',event_row.target_type,event_row.target_id,
    jsonb_build_object('reverted_audit_id',p_audit_id,'reverted_action',event_row.action,'recovery_id',rollback_id,
      'restored_from_recovery_id',target_recovery_id,'expected_v',current_v,'new_v',current_v+1));
  return restored_state;
end $$;
revoke all on function public.restore_audit_change(bigint,integer) from public,anon;
grant execute on function public.restore_audit_change(bigint,integer) to authenticated;

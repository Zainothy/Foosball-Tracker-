create or replace function public.cleanup_state_history(p_before timestamptz)
returns integer language plpgsql security definer set search_path=public
as $$
declare removed integer;
begin
  if not public.has_admin_role('sysadmin') then raise exception 'Only an active sysadmin can clean up history'; end if;
  delete from public.app_state_history h
  where h.saved_at<p_before
    and not exists(select 1 from public.audit_log a where a.details->>'recovery_id'=h.id::text);
  get diagnostics removed=row_count;
  return removed;
end $$;
revoke all on function public.cleanup_state_history(timestamptz) from public,anon;
grant execute on function public.cleanup_state_history(timestamptz) to authenticated;

create or replace function public.admin_reorder_authz_roles(p_role_ids uuid[])
returns void language plpgsql security definer set search_path=public
as $$
declare role_count integer; before_order jsonb; after_order jsonb; i integer;
begin
  if not public.has_admin_role('sysadmin') then raise exception 'Only an active sysadmin can reorder roles'; end if;
  select count(*) into role_count from public.authz_roles where active;
  if p_role_ids is null or cardinality(p_role_ids)<>role_count
    or (select count(distinct id) from unnest(p_role_ids) as supplied(id))<>role_count
    or exists(select 1 from unnest(p_role_ids) supplied(id) where not exists(select 1 from public.authz_roles r where r.id=supplied.id and r.active))
  then raise exception 'Role order is out of date; reload and try again'; end if;
  select jsonb_agg(jsonb_build_object('id',id,'name',name,'rank',rank) order by rank desc,id) into before_order from public.authz_roles where active;
  for i in 1..role_count loop
    update public.authz_roles set rank=role_count-i+1 where id=p_role_ids[i];
  end loop;
  select jsonb_agg(jsonb_build_object('id',id,'name',name,'rank',rank) order by rank desc,id) into after_order from public.authz_roles where active;
  perform public.log_audit_event('reorder_authz_roles','authz_roles',null,jsonb_build_object('before',before_order,'after',after_order));
end $$;
revoke all on function public.admin_reorder_authz_roles(uuid[]) from public,anon;
grant execute on function public.admin_reorder_authz_roles(uuid[]) to authenticated;

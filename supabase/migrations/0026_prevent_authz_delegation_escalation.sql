create or replace function public.admin_save_authz_role(p_role_id uuid,p_name text,p_rank integer,p_capability_ids text[])
returns public.authz_roles language plpgsql security definer set search_path=public
as $$
declare result public.authz_roles; actor_rank integer; old_role public.authz_roles;
begin
  if not public.has_admin_role('sysadmin') and not public.has_capability('authz:manage_roles') then raise exception 'Role management permission required'; end if;
  actor_rank := public.authz_effective_rank(auth.uid());
  if coalesce(trim(p_name),'')='' or p_rank<0 or p_rank>=actor_rank then raise exception 'Role rank must be below your highest role'; end if;
  if exists (select 1 from unnest(coalesce(p_capability_ids,'{}')) as supplied(capability_id) where not exists (select 1 from public.authz_capabilities c where c.id=supplied.capability_id)) then raise exception 'Unknown capability'; end if;
  if not public.has_admin_role('sysadmin') and exists (select 1 from unnest(coalesce(p_capability_ids,'{}')) as supplied(capability_id) where not public.has_capability(supplied.capability_id)) then raise exception 'You cannot delegate a capability you do not have'; end if;
  if p_role_id is null then
    insert into public.authz_roles(name,rank,is_preset) values(p_name,p_rank,false) returning * into result;
  else
    select * into old_role from public.authz_roles where id=p_role_id for update;
    if old_role.id is null then raise exception 'Role not found'; end if;
    if old_role.is_preset and not public.has_admin_role('sysadmin') then raise exception 'Only sysadmins can edit preset roles'; end if;
    if old_role.rank>=actor_rank then raise exception 'Cannot edit an equal or higher role'; end if;
    if not public.has_admin_role('sysadmin') and exists(select 1 from public.authz_user_roles where role_id=p_role_id and user_id=auth.uid()) then raise exception 'You cannot edit a role assigned to yourself'; end if;
    if exists (select 1 from public.authz_user_roles ur where ur.role_id=p_role_id and ur.user_id<>auth.uid() and public.authz_effective_rank(ur.user_id)>=actor_rank) then raise exception 'Role is assigned to an account you do not outrank'; end if;
    update public.authz_roles set name=p_name,rank=p_rank where id=p_role_id returning * into result;
  end if;
  delete from public.authz_role_capabilities where role_id=result.id;
  insert into public.authz_role_capabilities(role_id,capability_id) select result.id,c.id from public.authz_capabilities c where c.id=any(coalesce(p_capability_ids,'{}'));
  perform public.log_audit_event('save_authz_role','authz_role',result.id::text,jsonb_build_object('name',result.name,'rank',result.rank,'capabilities',p_capability_ids));
  return result;
end $$;

create or replace function public.admin_assign_authz_role(p_user_id uuid,p_role_id uuid)
returns void language plpgsql security definer set search_path=public
as $$
declare role_row public.authz_roles; actor_rank integer; target_rank integer;
begin
  if not public.has_admin_role('sysadmin') and not public.has_capability('authz:assign_roles') then raise exception 'Role assignment permission required'; end if;
  if auth.uid()=p_user_id then raise exception 'You cannot change your own access'; end if;
  select * into role_row from public.authz_roles where id=p_role_id and active;
  if role_row.id is null then raise exception 'Role not found'; end if;
  actor_rank:=public.authz_effective_rank(auth.uid()); target_rank:=public.authz_effective_rank(p_user_id);
  if actor_rank<=role_row.rank or actor_rank<=target_rank then raise exception 'You must strictly outrank the role and target account'; end if;
  if not public.has_admin_role('sysadmin') and exists (select 1 from public.authz_role_capabilities rc where rc.role_id=p_role_id and not public.has_capability(rc.capability_id)) then raise exception 'Role includes capabilities you cannot delegate'; end if;
  insert into public.authz_user_roles(user_id,role_id) values(p_user_id,p_role_id) on conflict do nothing;
  perform public.log_audit_event('assign_authz_role','profile',p_user_id::text,jsonb_build_object('role_id',p_role_id,'role_name',role_row.name));
end $$;

create or replace function public.admin_set_authz_exception(p_user_id uuid,p_capability_id text,p_effect text)
returns void language plpgsql security definer set search_path=public
as $$
declare actor_rank integer; previous_effect text;
begin
  if not public.has_admin_role('sysadmin') and not public.has_capability('authz:assign_roles') then raise exception 'Role assignment permission required'; end if;
  if auth.uid()=p_user_id then raise exception 'You cannot change your own access'; end if;
  if p_effect is not null and p_effect not in ('ALLOW','DENY') then raise exception 'Invalid effect'; end if;
  if not exists(select 1 from public.authz_capabilities where id=p_capability_id) then raise exception 'Unknown capability'; end if;
  actor_rank:=public.authz_effective_rank(auth.uid());
  if actor_rank<=public.authz_effective_rank(p_user_id) then raise exception 'You must strictly outrank the target account'; end if;
  select effect::text into previous_effect from public.authz_user_exceptions where user_id=p_user_id and capability_id=p_capability_id;
  if p_effect='ALLOW' and not public.has_admin_role('sysadmin') and not public.has_capability(p_capability_id) then raise exception 'You cannot grant a capability you do not have'; end if;
  if p_effect is null and not public.has_admin_role('sysadmin') and exists (
    select 1 from public.authz_user_roles ur join public.authz_role_capabilities rc on rc.role_id=ur.role_id
    where ur.user_id=p_user_id and rc.capability_id=p_capability_id
  ) and not public.has_capability(p_capability_id) then raise exception 'Cannot restore a capability you do not have'; end if;
  if p_effect is null then delete from public.authz_user_exceptions where user_id=p_user_id and capability_id=p_capability_id;
  else insert into public.authz_user_exceptions(user_id,capability_id,effect) values(p_user_id,p_capability_id,p_effect::public.authz_effect)
    on conflict(user_id,capability_id) do update set effect=excluded.effect;
  end if;
  perform public.log_audit_event('set_authz_exception','profile',p_user_id::text,jsonb_build_object('capability_id',p_capability_id,'before',previous_effect,'effect',p_effect));
end $$;

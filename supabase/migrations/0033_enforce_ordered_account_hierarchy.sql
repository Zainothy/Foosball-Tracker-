create or replace function public.admin_update_profile(p_user_id uuid,p_role text default null,p_active boolean default null,p_player_id text default null)
returns public.profiles language plpgsql security definer set search_path=public
as $$
declare actor public.profiles; target public.profiles; next_role text; role_type text; preset_name text; actor_rank integer; target_rank integer; next_rank integer; old_role text; old_active boolean; old_player_id text;
begin
  if not public.has_admin_role('sysadmin') and not public.has_capability('roster:manage_access') then raise exception 'Account management permission required'; end if;
  select * into actor from public.profiles where user_id=auth.uid() and active for update;
  select * into target from public.profiles where user_id=p_user_id for update;
  if actor.user_id is null or target.user_id is null then raise exception 'Account not found'; end if;
  old_role:=target.role::text; old_active:=target.active; old_player_id:=target.player_id;
  if actor.user_id=p_user_id then raise exception 'You cannot change your own access'; end if;
  actor_rank:=public.authz_effective_rank(auth.uid()); target_rank:=public.authz_effective_rank(p_user_id);
  if actor_rank<=target_rank then raise exception 'You must strictly outrank the target account'; end if;
  next_role:=coalesce(p_role,target.role::text);
  if p_role is not null then
    preset_name:=case next_role when 'sysadmin' then 'Admin' when 'gameadmin' then 'Game Admin' when 'referee' then 'Referee' when 'player' then 'Player' else null end;
    if next_role='sysadmin' then next_rank:=1000000;
    elsif preset_name is not null then select rank into next_rank from public.authz_roles where name=preset_name and active;
    else next_rank:=public.role_rank(next_role); end if;
    if next_rank is null or actor_rank<=next_rank then raise exception 'You cannot grant an equal or higher role'; end if;
  end if;
  select format_type(a.atttypid,a.atttypmod) into role_type from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname='profiles' and a.attname='role' and not a.attisdropped;
  execute format('update public.profiles set role=$1::%s,active=coalesce($2,active),player_id=coalesce($3,player_id) where user_id=$4 returning *',role_type)
    into target using next_role,p_active,p_player_id,p_user_id;
  if p_role is not null then
    delete from public.authz_user_roles ur using public.authz_roles r where ur.role_id=r.id and ur.user_id=p_user_id and r.is_preset and r.name in ('Admin','Game Admin','Referee','Player');
    if preset_name is not null then insert into public.authz_user_roles(user_id,role_id) select p_user_id,id from public.authz_roles where name=preset_name and active on conflict do nothing; end if;
  end if;
  perform public.log_audit_event('admin_update_profile','profile',p_user_id::text,jsonb_build_object('before_role',old_role,'role',target.role,'before_active',old_active,'active',target.active,'before_player_id',old_player_id,'player_id',target.player_id,'rank_before',target_rank,'rank_after',case when p_role is null then target_rank else next_rank end));
  return target;
end $$;
grant execute on function public.admin_update_profile(uuid,text,boolean,text) to authenticated;

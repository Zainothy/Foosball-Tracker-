create or replace function public.admin_update_profile(
  p_user_id uuid,
  p_role text default null,
  p_active boolean default null,
  p_player_id text default null
)
returns public.profiles language plpgsql security definer set search_path = public
as $$
declare actor public.profiles; target public.profiles; next_role text; role_type text; preset_name text;
begin
  select * into actor from public.profiles where user_id=auth.uid() and active for update;
  select * into target from public.profiles where user_id=p_user_id for update;
  if actor.user_id is null or target.user_id is null then raise exception 'Account not found'; end if;
  if actor.user_id=p_user_id then raise exception 'You cannot change your own access'; end if;
  if public.role_rank(actor.role::text)<=public.role_rank(target.role::text) then raise exception 'You must strictly outrank the target account'; end if;
  next_role := coalesce(p_role,target.role::text);
  if public.role_rank(actor.role::text)<=public.role_rank(next_role) then raise exception 'You cannot grant an equal or higher role'; end if;
  select format_type(a.atttypid,a.atttypmod) into role_type from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname='profiles' and a.attname='role' and not a.attisdropped;
  execute format('update public.profiles set role=$1::%s, active=coalesce($2,active), player_id=coalesce($3,player_id) where user_id=$4 returning *',role_type)
    into target using next_role,p_active,p_player_id,p_user_id;
  if p_role is not null then
    preset_name := case next_role when 'sysadmin' then 'Admin' when 'gameadmin' then 'Game Admin' when 'referee' then 'Referee' else null end;
    delete from public.authz_user_roles ur using public.authz_roles r where ur.role_id=r.id and ur.user_id=p_user_id and r.is_preset and r.name in ('Admin','Game Admin','Referee','Player');
    if preset_name is not null then
      insert into public.authz_user_roles(user_id,role_id) select p_user_id,id from public.authz_roles where name=preset_name and active on conflict do nothing;
    end if;
  end if;
  perform public.log_audit_event('admin_update_profile','profile',p_user_id::text,jsonb_build_object('role',next_role,'active',target.active,'player_id',target.player_id));
  return target;
end $$;

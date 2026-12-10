create or replace function public.update_state_versioned(expected_v integer,new_state jsonb)
returns boolean language plpgsql security definer set search_path=public
as $$
declare current_state jsonb; current_v integer; current_player_ids jsonb; new_player_ids jsonb; removed_count integer; detail jsonb; recovery_id bigint;
begin
  if not public.has_admin_role('referee') then raise exception 'Only an active admin can update app state'; end if;
  select state into current_state from public.app_state where id=1 for update;
  if current_state is not null and not public.has_admin_role('sysadmin') then
    select coalesce(jsonb_agg(elem->>'id'),'[]'::jsonb) into current_player_ids from jsonb_array_elements(coalesce(current_state->'players','[]'::jsonb)) elem;
    select coalesce(jsonb_agg(elem->>'id'),'[]'::jsonb) into new_player_ids from jsonb_array_elements(coalesce(new_state->'players','[]'::jsonb)) elem;
    select count(*) into removed_count from jsonb_array_elements_text(current_player_ids) cur(id)
      where not exists(select 1 from jsonb_array_elements_text(new_player_ids) nw(id) where nw.id=cur.id);
    if removed_count>0 then raise exception 'Referees and game admins cannot remove players from the roster'; end if;
  end if;
  if current_state is null then
    current_v:=0;
    if coalesce(expected_v,0)<>0 then return false; end if;
    insert into public.app_state(id,state) values(1,new_state);
  else
    current_v:=coalesce((current_state->>'_v')::integer,0);
    if current_v<>expected_v then return false; end if;
    insert into public.app_state_history(state) values(current_state) returning id into recovery_id;
    update public.app_state set state=new_state where id=1;
  end if;
  select jsonb_build_object(
    'expected_v',expected_v,'new_v',coalesce((new_state->>'_v')::integer,null),'recovery_id',recovery_id,
    'added_games',coalesce((select jsonb_agg(jsonb_build_object('id',g.value->'id','sideA',g.value->'sideA','sideB',g.value->'sideB','scoreA',g.value->'scoreA','scoreB',g.value->'scoreB','date',g.value->'date','roles',g.value->'roles','penalties',g.value->'penalties'))
      from jsonb_array_elements(coalesce(new_state->'games','[]'::jsonb)) g(value)
      where not exists(select 1 from jsonb_array_elements(coalesce(current_state->'games','[]'::jsonb)) old(value) where old.value->>'id'=g.value->>'id')),'[]'::jsonb),
    'removed_games',coalesce((select jsonb_agg(jsonb_build_object('id',g.value->'id','sideA',g.value->'sideA','sideB',g.value->'sideB','scoreA',g.value->'scoreA','scoreB',g.value->'scoreB','date',g.value->'date','roles',g.value->'roles','penalties',g.value->'penalties'))
      from jsonb_array_elements(coalesce(current_state->'games','[]'::jsonb)) g(value)
      where not exists(select 1 from jsonb_array_elements(coalesce(new_state->'games','[]'::jsonb)) nw(value) where nw.value->>'id'=g.value->>'id')),'[]'::jsonb),
    'changed_games',coalesce((select jsonb_agg(jsonb_build_object('before',jsonb_build_object('id',old.value->'id','sideA',old.value->'sideA','sideB',old.value->'sideB','scoreA',old.value->'scoreA','scoreB',old.value->'scoreB','date',old.value->'date','roles',old.value->'roles','penalties',old.value->'penalties'),
      'after',jsonb_build_object('id',nw.value->'id','sideA',nw.value->'sideA','sideB',nw.value->'sideB','scoreA',nw.value->'scoreA','scoreB',nw.value->'scoreB','date',nw.value->'date','roles',nw.value->'roles','penalties',nw.value->'penalties')))
      from jsonb_array_elements(coalesce(current_state->'games','[]'::jsonb)) old(value)
      join jsonb_array_elements(coalesce(new_state->'games','[]'::jsonb)) nw(value) on nw.value->>'id'=old.value->>'id'
      where (old.value->'sideA',old.value->'sideB',old.value->'scoreA',old.value->'scoreB',old.value->'date',old.value->'roles',old.value->'penalties') is distinct from (nw.value->'sideA',nw.value->'sideB',nw.value->'scoreA',nw.value->'scoreB',nw.value->'date',nw.value->'roles',nw.value->'penalties')),'[]'::jsonb)
  ) into detail;
  perform public.log_audit_event('update_state','app_state','1',detail);
  return true;
end $$;
grant execute on function public.update_state_versioned(integer,jsonb) to authenticated;

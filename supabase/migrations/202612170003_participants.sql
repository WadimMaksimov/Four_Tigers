-- Apply after 202612170002_accusations.sql, only to Four Tigers.
create or replace function public.start_meeting() returns public.meetings language plpgsql security definer set search_path=public as $$
declare m meetings;
begin
 if not exists(select 1 from profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 perform pg_advisory_xact_lock(48121);
 if exists(select 1 from meetings where status='active') then raise exception 'Вечер уже идет'; end if;
 insert into meetings(created_by) values(auth.uid()) returning * into m;
 insert into meeting_members(meeting_id,user_id) values(m.id,auth.uid());
 return m;
end $$;
create or replace function public.join_meeting(p_meeting uuid) returns void language plpgsql security definer set search_path=public as $$
begin
 if not exists(select 1 from profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 if not exists(select 1 from meetings where id=p_meeting and status='active') then raise exception 'Вечер недоступен'; end if;
 insert into meeting_members(meeting_id,user_id) values(p_meeting,auth.uid()) on conflict(meeting_id,user_id) do nothing;
end $$;
create or replace function public.active_mission_players(p_meeting uuid) returns table(user_id uuid) language sql security definer set search_path=public as $$
 select distinct s.user_id from secret_missions s where s.meeting_id=p_meeting and s.status='active' and public.is_meeting_member(p_meeting) and exists(select 1 from meetings m where m.id=p_meeting and m.status='active');
$$;
revoke execute on function public.join_meeting(uuid),public.active_mission_players(uuid),public.start_meeting() from public,anon;
grant execute on function public.join_meeting(uuid),public.active_mission_players(uuid),public.start_meeting() to authenticated;
-- Club members can discover active evenings before joining.
drop policy if exists "club discover active evenings" on public.meetings;
create policy "club discover active evenings" on public.meetings for select to authenticated using(status='active' and exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_member));
drop policy if exists "club see active participants" on public.meeting_members;
create policy "club see active participants" on public.meeting_members for select to authenticated using(exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_member) and exists(select 1 from public.meetings m where m.id=meeting_id and m.status='active'));

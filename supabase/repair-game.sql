-- LEGACY ONLY: do not run after 202612270004_mission_review.sql.
-- Run only on Four Tigers. Supersedes the two earlier unapplied game updates.
alter table public.accusations add column if not exists guess_text text;
alter table public.accusations add column if not exists meeting_id uuid references public.meetings(id) on delete cascade;
alter table public.accusations add column if not exists resolved_at timestamptz;
alter table public.meeting_members add column if not exists accusation_attempts integer not null default 3 check (accusation_attempts between 0 and 3);
update public.accusations a set meeting_id=s.meeting_id from public.secret_missions s where a.mission_id=s.id and a.meeting_id is null;
alter table public.accusations drop constraint if exists accusations_status_check;
alter table public.accusations add constraint accusations_status_check check(status in ('pending','accepted','rejected','cancelled'));
-- Legacy automatic guesses never had a description. Cancel without charging attempts.
update public.accusations set status='cancelled',resolved_at=now() where status='pending' and nullif(btrim(guess_text),'') is null;
-- Also unlock obsolete pending guesses against missions that are no longer active.
update public.accusations a set status='cancelled',resolved_at=now() from public.secret_missions s join public.meetings m on m.id=s.meeting_id where a.mission_id=s.id and a.status='pending' and (s.status<>'active' or m.status<>'active');

create or replace function public.is_meeting_member(mid uuid) returns boolean language sql security definer set search_path='' as $$
 select auth.uid() is not null and exists(select 1 from public.meeting_members mm join public.profiles p on p.id=mm.user_id where mm.meeting_id=mid and mm.user_id=auth.uid() and p.is_member);
$$;
create or replace function public.start_meeting() returns public.meetings language plpgsql security definer set search_path='' as $$
declare m public.meetings;
begin
 perform pg_advisory_xact_lock(48121);
 if not exists(select 1 from public.profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 if exists(select 1 from public.meetings where status='active') then raise exception 'Вечер уже идет'; end if;
 insert into public.meetings(created_by) values(auth.uid()) returning * into m;
 insert into public.meeting_members(meeting_id,user_id) values(m.id,auth.uid());
 return m;
end $$;
create or replace function public.join_meeting(p_meeting uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(48121);
 if not exists(select 1 from public.profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 if not exists(select 1 from public.meetings where id=p_meeting and status='active') then raise exception 'Вечер уже закончился'; end if;
 insert into public.meeting_members(meeting_id,user_id) values(p_meeting,auth.uid()) on conflict(meeting_id,user_id) do nothing;
end $$;
create or replace function public.active_mission_players(p_meeting uuid) returns table(user_id uuid) language sql security definer set search_path='' as $$
 select distinct s.user_id from public.secret_missions s join public.meeting_members mm on mm.meeting_id=s.meeting_id and mm.user_id=s.user_id
 where s.meeting_id=p_meeting and s.status='active' and public.is_meeting_member(p_meeting) and exists(select 1 from public.meetings m where m.id=p_meeting and m.status='active');
$$;
create or replace function public.deal_next_mission() returns public.secret_missions language plpgsql security definer set search_path='' as $$
declare mid uuid; slotno int; r public.missions; result public.secret_missions;
begin
 perform pg_advisory_xact_lock(48121);
 select id into mid from public.meetings where status='active' limit 1;
 if not public.is_meeting_member(mid) then raise exception 'Присоединитесь к вечеру'; end if;
 select * into result from public.secret_missions where meeting_id=mid and user_id=auth.uid() and status='active' limit 1;
 if found then return result; end if;
 select coalesce(max(slot),0)+1 into slotno from public.secret_missions where meeting_id=mid and user_id=auth.uid();
 if slotno>3 then raise exception 'Все три миссии использованы'; end if;
 select * into r from public.missions m where m.active and not exists(select 1 from public.secret_missions s where s.meeting_id=mid and s.user_id=auth.uid() and s.mission_id=m.id) order by random() limit 1;
 if not found then raise exception 'Нет новых миссий'; end if;
 insert into public.secret_missions(meeting_id,user_id,mission_id,mission_text,slot) values(mid,auth.uid(),r.id,r.body,slotno) returning * into result;
 return result;
end $$;
create or replace function public.complete_mission(p_mission_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare s public.secret_missions;
begin
 perform pg_advisory_xact_lock(48121);
 select * into s from public.secret_missions where id=p_mission_id and user_id=auth.uid() and status='active';
 if not found or not public.is_meeting_member(s.meeting_id) or not exists(select 1 from public.meetings where id=s.meeting_id and status='active') then raise exception 'Миссия уже закрыта или недоступна'; end if;
 if exists(select 1 from public.accusations where mission_id=s.id and status='pending') then raise exception 'Сначала ответьте на подозрение'; end if;
 update public.secret_missions set status='completed' where id=s.id;
 update public.meeting_members set points=points+1 where meeting_id=s.meeting_id and user_id=auth.uid();
 insert into public.points_ledger(meeting_id,user_id,reason,points) values(s.meeting_id,auth.uid(),'mission_completed',1);
end $$;
create or replace function public.replace_mission(p_mission_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare s public.secret_missions; r public.missions;
begin
 perform pg_advisory_xact_lock(48121);
 select * into s from public.secret_missions where id=p_mission_id and user_id=auth.uid() and status='active';
 if not found or not public.is_meeting_member(s.meeting_id) or not exists(select 1 from public.meetings where id=s.meeting_id and status='active') then raise exception 'Миссия недоступна'; end if;
 if exists(select 1 from public.accusations where mission_id=s.id and status='pending') then raise exception 'Сначала ответьте на подозрение'; end if;
 if exists(select 1 from public.secret_missions where meeting_id=s.meeting_id and user_id=auth.uid() and replacements>0) then raise exception 'Замена уже использована за этот вечер'; end if;
 select * into r from public.missions m where m.active and not exists(select 1 from public.secret_missions sm where sm.meeting_id=s.meeting_id and sm.user_id=s.user_id and sm.mission_id=m.id) order by random() limit 1;
 if not found then raise exception 'Нет новых миссий'; end if;
 update public.secret_missions set mission_id=r.id,mission_text=r.body,replacements=replacements+1 where id=s.id;
end $$;
create or replace function public.submit_accusation(p_target uuid,p_guess text) returns void language plpgsql security definer set search_path='' as $$
declare mid uuid; s public.secret_missions; attempts int;
begin
 perform pg_advisory_xact_lock(48121);
 select id into mid from public.meetings where status='active' limit 1;
 if not public.is_meeting_member(mid) or p_target is null or p_target=auth.uid() then raise exception 'Выберите другого участника вечера'; end if;
 if coalesce(length(btrim(p_guess)),0) not between 1 and 500 then raise exception 'Опишите предполагаемую миссию (до 500 символов)'; end if;
 select accusation_attempts into attempts from public.meeting_members where meeting_id=mid and user_id=auth.uid();
 if coalesce(attempts,0)=0 then raise exception 'Попытки закончились'; end if;
 if exists(select 1 from public.accusations where meeting_id=mid and accuser_id=auth.uid() and status='pending') then raise exception 'Дождитесь ответа на предыдущее подозрение'; end if;
 select sm.* into s from public.secret_missions sm join public.meeting_members mm on mm.meeting_id=sm.meeting_id and mm.user_id=sm.user_id where sm.meeting_id=mid and sm.user_id=p_target and sm.status='active' limit 1;
 if not found then raise exception 'У этого участника нет активной миссии'; end if;
 if exists(select 1 from public.accusations where mission_id=s.id and status='pending') then raise exception 'На эту миссию уже отправлено подозрение'; end if;
 insert into public.accusations(meeting_id,mission_id,accuser_id,target_id,guess_text) values(mid,s.id,auth.uid(),p_target,btrim(p_guess));
end $$;
create or replace function public.answer_accusation(p_id uuid,p_correct boolean) returns void language plpgsql security definer set search_path='' as $$
declare a public.accusations; s public.secret_missions; r public.missions;
begin
 perform pg_advisory_xact_lock(48121);
 select * into a from public.accusations where id=p_id and target_id=auth.uid() and status='pending';
 if not found or p_correct is null or not public.is_meeting_member(a.meeting_id) then raise exception 'Подозрение уже закрыто или недоступно'; end if;
 select * into s from public.secret_missions where id=a.mission_id and user_id=auth.uid() and status='active';
 if not found or not exists(select 1 from public.meetings where id=s.meeting_id and status='active') then raise exception 'Миссия недоступна'; end if;
 update public.accusations set status=case when p_correct then 'accepted' else 'rejected' end,resolved_at=now() where id=a.id;
 if p_correct then
  update public.meeting_members set points=points+1 where meeting_id=s.meeting_id and user_id=a.accuser_id;
  insert into public.points_ledger(meeting_id,user_id,reason,points) values(s.meeting_id,a.accuser_id,'accusation',1);
  update public.secret_missions set status='failed' where id=s.id;
  if s.slot<3 then
   select * into r from public.missions m where m.active and not exists(select 1 from public.secret_missions sm where sm.meeting_id=s.meeting_id and sm.user_id=s.user_id and sm.mission_id=m.id) order by random() limit 1;
   if found then insert into public.secret_missions(meeting_id,user_id,mission_id,mission_text,slot) values(s.meeting_id,s.user_id,r.id,r.body,s.slot+1); end if;
  end if;
 else
  update public.meeting_members set accusation_attempts=greatest(0,accusation_attempts-1) where meeting_id=s.meeting_id and user_id=a.accuser_id;
 end if;
end $$;
create or replace function public.end_meeting(p_meeting uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(48121);
 if not public.is_meeting_member(p_meeting) or not exists(select 1 from public.meetings where id=p_meeting and status='active') then raise exception 'Вечер уже завершён или недоступен'; end if;
 update public.accusations set status='cancelled',resolved_at=now() where meeting_id=p_meeting and status='pending';
 update public.secret_missions set status='failed' where meeting_id=p_meeting and status='active';
 update public.meeting_topics set ended_at=coalesce(ended_at,now()) where meeting_id=p_meeting;
 update public.meetings set status='ended',ended_at=now() where id=p_meeting;
end $$;
create or replace function public.accuse_random_member() returns jsonb language plpgsql security invoker set search_path='' as $$ begin raise exception 'Обновите приложение: теперь нужно выбрать участника и описать подозрение'; end $$;

-- Closed-club discovery before joining and archived scores for actual members.
drop policy if exists "club discover active evenings" on public.meetings;
create policy "club discover active evenings" on public.meetings for select to authenticated using(status='active' and exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_member));
drop policy if exists "club see active participants" on public.meeting_members;
create policy "club see active participants" on public.meeting_members for select to authenticated using(exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_member) and exists(select 1 from public.meetings m where m.id=meeting_members.meeting_id and m.status='active'));
-- Provide realtime close/start events to club members; the UI also polls as a fallback.
do $$ begin if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='meetings') then alter publication supabase_realtime add table public.meetings; end if; end $$;
revoke execute on function public.is_meeting_member(uuid),public.start_meeting(),public.join_meeting(uuid),public.active_mission_players(uuid),public.deal_next_mission(),public.complete_mission(uuid),public.replace_mission(uuid),public.submit_accusation(uuid,text),public.answer_accusation(uuid,boolean),public.end_meeting(uuid),public.accuse_random_member() from public,anon;
grant execute on function public.is_meeting_member(uuid),public.start_meeting(),public.join_meeting(uuid),public.active_mission_players(uuid),public.deal_next_mission(),public.complete_mission(uuid),public.replace_mission(uuid),public.submit_accusation(uuid,text),public.answer_accusation(uuid,boolean),public.end_meeting(uuid),public.accuse_random_member() to authenticated;
-- No user may edit attempts, points or other participants' data via direct table writes.
revoke insert,update,delete on public.meetings,public.meeting_members,public.secret_missions,public.accusations,public.points_ledger from anon,authenticated;
grant select on public.meetings,public.meeting_members,public.secret_missions,public.accusations,public.points_ledger to authenticated;
notify pgrst,'reload schema';

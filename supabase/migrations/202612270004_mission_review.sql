-- Four Tigers: apply once after the initial schema. Contains the earlier game repairs.
-- IMPORTANT: archive mission texts, guesses and votes are permanently removed;
-- old final points remain unchanged, with old statistics marked unavailable.
begin;
select pg_advisory_xact_lock(48121);
alter table public.meetings drop constraint if exists meetings_status_check;
alter table public.meetings add constraint meetings_status_check check(status in ('active','review','ended'));
alter table public.meeting_members add column if not exists confirmed_missions integer not null default 0;
alter table public.meeting_members add column if not exists failed_missions integer not null default 0;
alter table public.meeting_members add column if not exists exposed_missions integer not null default 0;
alter table public.meeting_members add column if not exists successful_accusations integer not null default 0;
alter table public.meeting_members add column if not exists review_stats_available boolean not null default false;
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
update public.accusations a set status='cancelled',resolved_at=now() from public.secret_missions s join public.meetings m on m.id=s.meeting_id where a.mission_id=s.id and a.status='pending' and (s.status<>'active' or m.status not in ('active','review'));

create or replace function public.is_meeting_member(mid uuid) returns boolean language sql security definer set search_path='' as $$
 select auth.uid() is not null and exists(select 1 from public.meeting_members mm join public.profiles p on p.id=mm.user_id where mm.meeting_id=mid and mm.user_id=auth.uid() and p.is_member);
$$;
create or replace function public.start_meeting() returns public.meetings language plpgsql security definer set search_path='' as $$
declare m public.meetings;
begin
 perform pg_advisory_xact_lock(48121);
 if not exists(select 1 from public.profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 if exists(select 1 from public.meetings where status in ('active','review')) then raise exception 'Вечер уже идет'; end if;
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
  update public.secret_missions set status='revealed' where id=s.id;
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
 raise exception 'Обновите приложение: сначала нужно начать подведение итогов';
end $$;
create or replace function public.accuse_random_member() returns jsonb language plpgsql security invoker set search_path='' as $$ begin raise exception 'Обновите приложение: теперь нужно выбрать участника и описать подозрение'; end $$;

-- Closed-club discovery before joining and archived scores for actual members.
drop policy if exists "club discover active evenings" on public.meetings;
create policy "club discover active evenings" on public.meetings for select to authenticated using(status in ('active','review','ended') and exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_member));
drop policy if exists "club see active participants" on public.meeting_members;
create policy "club see active participants" on public.meeting_members for select to authenticated using(exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_member) and exists(select 1 from public.meetings m where m.id=meeting_members.meeting_id and m.status in ('active','review','ended')));
-- Provide realtime close/start events to club members; the UI also polls as a fallback.
do $$ begin if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='meetings') then alter publication supabase_realtime add table public.meetings; end if; end $$;
revoke execute on function public.is_meeting_member(uuid),public.start_meeting(),public.join_meeting(uuid),public.active_mission_players(uuid),public.deal_next_mission(),public.complete_mission(uuid),public.replace_mission(uuid),public.submit_accusation(uuid,text),public.answer_accusation(uuid,boolean),public.end_meeting(uuid),public.accuse_random_member() from public,anon;
grant execute on function public.is_meeting_member(uuid),public.start_meeting(),public.join_meeting(uuid),public.active_mission_players(uuid),public.deal_next_mission(),public.complete_mission(uuid),public.replace_mission(uuid),public.submit_accusation(uuid,text),public.answer_accusation(uuid,boolean),public.end_meeting(uuid),public.accuse_random_member() to authenticated;
-- No user may edit attempts, points or other participants' data via direct table writes.
revoke insert,update,delete on public.meetings,public.meeting_members,public.secret_missions,public.accusations,public.points_ledger from anon,authenticated;
grant select on public.meetings,public.meeting_members,public.secret_missions,public.accusations,public.points_ledger to authenticated;
notify pgrst,'reload schema';

-- Existing accepted guesses used status failed in previous versions.
update public.secret_missions s set status='revealed'
where s.status='failed' and exists(select 1 from public.accusations a where a.mission_id=s.id and a.status='accepted')
and exists(select 1 from public.meetings m where m.id=s.meeting_id and m.status='active');
-- Recalculate all mission points for an in-progress evening under the new rules.
update public.meeting_members mm set points=0 where exists(select 1 from public.meetings m where m.id=mm.meeting_id and m.status='active');
delete from public.points_ledger l where exists(select 1 from public.meetings m where m.id=l.meeting_id and m.status in ('active','ended'));
delete from public.reveal_votes v using public.secret_missions s,public.meetings m where v.secret_mission_id=s.id and s.meeting_id=m.id and m.status='active';
-- Never invent confirmations for old evenings. Preserve their final points, delete sensitive details.
delete from public.secret_missions s where exists(select 1 from public.meetings m where m.id=s.meeting_id and m.status='ended');
-- Cascading FKs also remove guesses and ballots.

drop policy if exists "mission private to owner" on public.secret_missions;
create policy "mission private to owner" on public.secret_missions for select to authenticated
using(user_id=auth.uid() and public.is_meeting_member(meeting_id) and exists(select 1 from public.meetings m where m.id=meeting_id and m.status='active'));
drop policy if exists "accusation visible to parties" on public.accusations;
create policy "accusation visible to parties" on public.accusations for select to authenticated
using((accuser_id=auth.uid() or target_id=auth.uid()) and public.is_meeting_member(meeting_id) and exists(select 1 from public.meetings m where m.id=meeting_id and m.status='active'));
-- Votes are ONLY accessible through the review RPC; no direct writes or reads.
revoke all on public.reveal_votes from public,anon,authenticated;
-- A profile must not be able to grant itself club membership.
revoke update on public.profiles from anon,authenticated;
grant update(display_name) on public.profiles to authenticated;

create or replace function public.begin_mission_review(p_meeting uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(48121);
 if not public.is_meeting_member(p_meeting) or not exists(select 1 from public.meetings where id=p_meeting and status='active') then raise exception 'Вечер недоступен для подведения итогов'; end if;
 -- Joining and every mission mutation use the same lock and require active status.
 update public.accusations set status='cancelled',resolved_at=now() where meeting_id=p_meeting and status='pending';
 update public.secret_missions set status='failed' where meeting_id=p_meeting and status='active';
 update public.meeting_topics set ended_at=coalesce(ended_at,now()) where meeting_id=p_meeting;
 update public.meetings set status='review' where id=p_meeting;
end $$;

create or replace function public.get_mission_review(p_meeting uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not public.is_meeting_member(p_meeting) or not exists(select 1 from public.meetings where id=p_meeting and status='review') then raise exception 'Итоги пока недоступны или уже закрыты'; end if;
 select coalesce(jsonb_agg(to_jsonb(q) order by (q.status='revealed') desc,q.owner_name,q.slot),'[]'::jsonb) into result
 from (
  select s.id,s.user_id,s.slot,s.mission_text,s.status,p.display_name as owner_name,
   (select pr.display_name from public.accusations a join public.profiles pr on pr.id=a.accuser_id where a.mission_id=s.id and a.status='accepted' limit 1) as accuser_name,
   (select count(*) from public.meeting_members mm where mm.meeting_id=p_meeting and mm.user_id is not null and mm.user_id<>s.user_id) as required_votes,
   (select count(*) from public.reveal_votes v where v.secret_mission_id=s.id) as cast_votes,
   (select v.approved from public.reveal_votes v where v.secret_mission_id=s.id and v.voter_id=auth.uid()) as my_vote,
   case when (select count(*) from public.reveal_votes v where v.secret_mission_id=s.id) =
    (select count(*) from public.meeting_members mm where mm.meeting_id=p_meeting and mm.user_id is not null and mm.user_id<>s.user_id)
   then (select count(*) filter(where v.approved)>count(*) filter(where not v.approved) from public.reveal_votes v where v.secret_mission_id=s.id)
   else null end as majority
  from public.secret_missions s join public.profiles p on p.id=s.user_id
  where s.meeting_id=p_meeting and s.status in ('completed','revealed')
 ) q;
 return result;
end $$;

create or replace function public.finish_mission_review_internal(p_meeting uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(48121);
 if not exists(select 1 from public.meetings where id=p_meeting and status='review') then raise exception 'Итоги уже закрыты'; end if;
 if exists(select 1 from public.secret_missions s join public.meeting_members mm on mm.meeting_id=s.meeting_id and mm.user_id is not null and mm.user_id<>s.user_id
    where s.meeting_id=p_meeting and s.status='completed' and not exists(select 1 from public.reveal_votes v where v.secret_mission_id=s.id and v.voter_id=mm.user_id))
 then raise exception 'Не все участники проголосовали'; end if;
 update public.secret_missions s set reveal_ok=(select count(*) filter(where v.approved)>count(*) filter(where not v.approved) from public.reveal_votes v where v.secret_mission_id=s.id)
 where s.meeting_id=p_meeting and s.status='completed';
 with counts as (
 select mm.id,
  (select count(*) from public.secret_missions s where s.meeting_id=p_meeting and s.user_id=mm.user_id and s.status='completed' and s.reveal_ok) as confirmed,
  (select count(*) from public.secret_missions s where s.meeting_id=p_meeting and s.user_id=mm.user_id and (s.status='failed' or (s.status='completed' and not s.reveal_ok))) as failed,
  (select count(*) from public.secret_missions s where s.meeting_id=p_meeting and s.user_id=mm.user_id and s.status='revealed') as exposed,
  (select count(*) from public.accusations a where a.meeting_id=p_meeting and a.accuser_id=mm.user_id and a.status='accepted') as successful
 from public.meeting_members mm where mm.meeting_id=p_meeting
 )
 update public.meeting_members m set confirmed_missions=c.confirmed,failed_missions=c.failed,exposed_missions=c.exposed,successful_accusations=c.successful,
 points=3*c.confirmed+c.successful,review_stats_available=true from counts c where m.id=c.id;
 -- No mission content, guesses, individual ballots or mission IDs survive finalization.
 delete from public.secret_missions where meeting_id=p_meeting;
 delete from public.points_ledger where meeting_id=p_meeting;
 update public.meetings set status='ended',ended_at=now() where id=p_meeting;
end $$;

create or replace function public.vote_mission(p_mission uuid,p_approved boolean) returns boolean
language plpgsql security definer set search_path='' as $$
declare s public.secret_missions;
begin
 perform pg_advisory_xact_lock(48121);
 select * into s from public.secret_missions where id=p_mission and status='completed';
 if not found or p_approved is null or s.user_id=auth.uid() or not public.is_meeting_member(s.meeting_id) or
 not exists(select 1 from public.meetings where id=s.meeting_id and status='review') then raise exception 'Голосование недоступно'; end if;
 insert into public.reveal_votes(secret_mission_id,voter_id,approved) values(s.id,auth.uid(),p_approved)
 on conflict(secret_mission_id,voter_id) do nothing;
 if not found then raise exception 'Ваш голос уже принят'; end if;
 -- Final vote atomically closes the evening and scores it exactly once.
 if not exists(select 1 from public.secret_missions sm join public.meeting_members mm on mm.meeting_id=sm.meeting_id and mm.user_id is not null and mm.user_id<>sm.user_id
 where sm.meeting_id=s.meeting_id and sm.status='completed' and not exists(select 1 from public.reveal_votes v where v.secret_mission_id=sm.id and v.voter_id=mm.user_id)) then
  perform public.finish_mission_review_internal(s.meeting_id);
  return true;
 end if;
 return false;
end $$;

-- When there are no eligible ballots, allow the group to discuss revealed missions first.
create or replace function public.finish_mission_review(p_meeting uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(48121);
 if not public.is_meeting_member(p_meeting) then raise exception 'Нет доступа'; end if;
 perform public.finish_mission_review_internal(p_meeting);
end $$;

create or replace function public.get_club_ranking() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.points desc,q.display_name),'[]'::jsonb) into result
 from (
 select p.id,p.display_name,coalesce(sum(mm.points),0) as points,count(mm.id) as evenings,
 coalesce(sum(mm.confirmed_missions),0) as confirmed_missions,coalesce(sum(mm.failed_missions),0) as failed_missions,
 coalesce(sum(mm.exposed_missions),0) as exposed_missions,coalesce(sum(mm.successful_accusations),0) as successful_accusations,
 count(mm.id) filter(where not mm.review_stats_available) as legacy_evenings
 from public.profiles p left join (public.meeting_members mm join public.meetings m on m.id=mm.meeting_id and m.status='ended') on mm.user_id=p.id
 where p.is_member group by p.id,p.display_name
 ) q;
 return result;
end $$;

-- In the initial schema topic operations did not lock the phase transition.
create or replace function public.draw_topic(p_topic_id uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare mid uuid;
begin
 perform pg_advisory_xact_lock(48121);
 select id into mid from public.meetings where status='active' limit 1;
 if not public.is_meeting_member(mid) then raise exception 'Нет активного вечера'; end if;
 insert into public.meeting_topics(meeting_id,topic_id,started_by) values(mid,p_topic_id,auth.uid());
 return mid;
end $$;
create or replace function public.submit_topic_feedback(p_topic_id uuid,p_rating int,p_thought text) returns void language plpgsql security definer set search_path='' as $$
declare mt uuid;
begin
 perform pg_advisory_xact_lock(48121);
 select t.id into mt from public.meeting_topics t join public.meetings m on m.id=t.meeting_id where t.topic_id=p_topic_id and m.status='active' and public.is_meeting_member(m.id) limit 1;
 if mt is null then raise exception 'Тема недоступна'; end if;
 insert into public.topic_feedback(meeting_topic_id,user_id,rating,thought) values(mt,auth.uid(),p_rating,p_thought) on conflict(meeting_topic_id,user_id) do update set rating=excluded.rating,thought=excluded.thought;
 update public.meeting_topics set ended_at=coalesce(ended_at,now()) where id=mt;
end $$;

revoke execute on function public.finish_mission_review_internal(uuid) from public,anon,authenticated;
revoke execute on function public.begin_mission_review(uuid),public.get_mission_review(uuid),public.vote_mission(uuid,boolean),public.finish_mission_review(uuid),public.get_club_ranking(),public.draw_topic(uuid),public.submit_topic_feedback(uuid,int,text) from public,anon;
grant execute on function public.begin_mission_review(uuid),public.get_mission_review(uuid),public.vote_mission(uuid,boolean),public.finish_mission_review(uuid),public.get_club_ranking(),public.draw_topic(uuid),public.submit_topic_feedback(uuid,int,text) to authenticated;
-- Phase changes reach clients via meetings realtime; private votes are refreshed via RPC polling.
notify pgrst,'reload schema';
commit;

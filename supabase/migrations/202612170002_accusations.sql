alter table public.accusations add column if not exists guess_text text;
alter table public.meeting_members add column if not exists accusation_attempts integer not null default 3 check (accusation_attempts between 0 and 3);
create or replace function public.submit_accusation(p_target uuid,p_guess text) returns void language plpgsql security definer set search_path=public as $$
declare mid uuid; s secret_missions; attempts int;
begin
 perform pg_advisory_xact_lock(48122);
 select id into mid from meetings where status='active' limit 1;
 if auth.uid() is null or not is_meeting_member(mid) or p_target=auth.uid() or coalesce(length(trim(p_guess)),0) not between 1 and 500 then raise exception 'Недопустимое подозрение'; end if;
 select accusation_attempts into attempts from meeting_members where meeting_id=mid and user_id=auth.uid();
 if coalesce(attempts,0)=0 then raise exception 'Попытки закончились'; end if;
 if exists(select 1 from accusations a join secret_missions sm on sm.id=a.mission_id where sm.meeting_id=mid and a.accuser_id=auth.uid() and a.status='pending') then raise exception 'Дождитесь ответа'; end if;
 select * into s from secret_missions where meeting_id=mid and user_id=p_target and status='active' for update;
 if not found then raise exception 'Нет активной миссии'; end if;
 if exists(select 1 from accusations where mission_id=s.id and status='pending') then raise exception 'Миссия уже проверяется'; end if;
 insert into accusations(mission_id,accuser_id,target_id,guess_text) values(s.id,auth.uid(),p_target,trim(p_guess));
end $$;
create or replace function public.answer_accusation(p_id uuid,p_correct boolean) returns void language plpgsql security definer set search_path=public as $$
declare a accusations; s secret_missions; r missions;
begin
 perform pg_advisory_xact_lock(48122);
 select * into a from accusations where id=p_id and target_id=auth.uid() and status='pending' for update;
 if not found or p_correct is null then raise exception 'Ответ недоступен'; end if;
 select * into s from secret_missions where id=a.mission_id and status='active' for update;
 if not found or not exists(select 1 from meetings where id=s.meeting_id and status='active') then raise exception 'Миссия недоступна'; end if;
 update accusations set status=case when p_correct then 'accepted' else 'rejected' end where id=a.id;
 if p_correct then
 update meeting_members set points=points+1 where meeting_id=s.meeting_id and user_id=a.accuser_id;
 insert into points_ledger(meeting_id,user_id,reason,points) values(s.meeting_id,a.accuser_id,'accusation',1);
 update secret_missions set status='failed' where id=s.id;
 if s.slot<3 then
 select * into r from missions where active and id not in(select mission_id from secret_missions where meeting_id=s.meeting_id and user_id=s.user_id) order by random() limit 1;
 if not found then raise exception 'Нет новых миссий'; end if;
 insert into secret_missions(meeting_id,user_id,mission_id,mission_text,slot) values(s.meeting_id,s.user_id,r.id,r.body,s.slot+1);
 end if;
 else update meeting_members set accusation_attempts=greatest(0,accusation_attempts-1) where meeting_id=s.meeting_id and user_id=a.accuser_id;
 end if;
end $$;
revoke execute on function public.submit_accusation(uuid,text),public.answer_accusation(uuid,boolean) from public,anon;
grant execute on function public.submit_accusation(uuid,text),public.answer_accusation(uuid,boolean) to authenticated;
revoke execute on function public.accuse_random_member() from public,anon,authenticated;
create or replace function public.replace_mission(p_mission_id uuid) returns void language plpgsql security definer set search_path=public as $$ declare s secret_missions; r missions; begin select * into s from secret_missions where id=p_mission_id and user_id=auth.uid() for update; if not found or s.status<>'active' or s.replacements>=1 or exists(select 1 from accusations where mission_id=s.id and status='pending') then raise exception 'Замена недоступна'; end if; select * into r from missions where active and id<>s.mission_id order by random() limit 1; if r.id is null then raise exception 'Нет миссий'; end if; update secret_missions set mission_id=r.id,mission_text=r.body,replacements=replacements+1 where id=s.id; end $$;

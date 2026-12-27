-- Four Tigers: shared topic selection and private participant feedback.
-- Apply after mission_review. The transaction lock is shared with all meeting operations.
begin;
select pg_advisory_xact_lock(48121);
alter table public.meeting_topics add column if not exists cancelled_at timestamptz;
alter table public.meeting_topics add column if not exists feedback_revision integer not null default 0;

-- Legacy spins with no feedback were not explicit choices. Keep the records for
-- compatibility, mark them as cancelled, and make their topics available again.
update public.meeting_topics mt set cancelled_at=now(), ended_at=now()
where mt.ended_at is null and mt.cancelled_at is null
and exists(select 1 from public.meetings m where m.id=mt.meeting_id and m.status='active')
and not exists(select 1 from public.topic_feedback f where f.meeting_topic_id=mt.id);
-- Refuse to silently discard actual responses in an unexpected legacy state.
do $$ begin
 if exists(select 1 from public.meeting_topics where ended_at is null and cancelled_at is null group by meeting_id having count(*)>1)
 then raise exception 'Несколько незакрытых обсуждений с ответами; нужна ручная проверка'; end if;
end $$;
create unique index if not exists meeting_one_active_discussion on public.meeting_topics(meeting_id) where ended_at is null and cancelled_at is null;

-- All readers see the shared topic and participation progress, never others' feedback.
create or replace function public.get_discussion_state(p_meeting uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not public.is_meeting_member(p_meeting) then raise exception 'Присоединитесь к вечеру'; end if;
 select jsonb_build_object(
  'id',mt.id,'topic_id',t.id,'category',t.category,'body',t.body,'started_by',mt.started_by,
  'required', (select count(*) from public.meeting_members mm where mm.meeting_id=p_meeting and mm.user_id is not null),
  'submitted',(select count(*) from public.meeting_members mm where mm.meeting_id=p_meeting and mm.user_id is not null and exists(select 1 from public.topic_feedback f where f.meeting_topic_id=mt.id and f.user_id=mm.user_id)),
  'my_submitted',exists(select 1 from public.topic_feedback f where f.meeting_topic_id=mt.id and f.user_id=auth.uid()),
  'waiting_for',coalesce((select jsonb_agg(p.display_name order by p.display_name) from public.meeting_members mm join public.profiles p on p.id=mm.user_id where mm.meeting_id=p_meeting and not exists(select 1 from public.topic_feedback f where f.meeting_topic_id=mt.id and f.user_id=mm.user_id)),'[]'::jsonb)
 ) into result
 from public.meeting_topics mt join public.topics t on t.id=mt.topic_id join public.meetings m on m.id=mt.meeting_id
 where mt.meeting_id=p_meeting and m.status='active' and mt.ended_at is null and mt.cancelled_at is null;
 return result;
end $$;

-- A preview is entirely local. Only confirmation creates the shared topic.
-- A simultaneous loser receives the winner rather than creating another row.
create or replace function public.choose_discussion(p_meeting uuid,p_topic_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare current_topic jsonb;
begin
 perform pg_advisory_xact_lock(48121);
 if not public.is_meeting_member(p_meeting) or not exists(select 1 from public.meetings where id=p_meeting and status='active') then raise exception 'Нет активного вечера'; end if;
 current_topic:=public.get_discussion_state(p_meeting);
 if current_topic is not null then return current_topic; end if;
 if not exists(select 1 from public.topics where id=p_topic_id and active) then raise exception 'Тема недоступна'; end if;
 insert into public.meeting_topics(meeting_id,topic_id,started_by) values(p_meeting,p_topic_id,auth.uid())
 on conflict(meeting_id,topic_id) do update set started_by=auth.uid(),started_at=now(),ended_at=null,cancelled_at=null,feedback_revision=0
 where public.meeting_topics.cancelled_at is not null;
 if not found then raise exception 'Тема уже обсуждалась в этом вечере'; end if;
 return public.get_discussion_state(p_meeting);
end $$;

-- Only the exact current discussion can receive a response. One immutable answer
-- per participant. The last answer closes the topic in the same transaction.
create or replace function public.submit_discussion_feedback(p_meeting uuid,p_discussion uuid,p_rating int,p_thought text) returns boolean
language plpgsql security definer set search_path='' as $$
declare finished boolean;
begin
 perform pg_advisory_xact_lock(48121);
 if not public.is_meeting_member(p_meeting) or not exists(select 1 from public.meetings where id=p_meeting and status='active') then raise exception 'Нет активного вечера'; end if;
 if p_rating is null or p_rating not between 1 and 10 or coalesce(length(btrim(p_thought)),0) not between 1 and 3000 then raise exception 'Поставьте оценку от 1 до 10 и запишите мысль (до 3000 символов)'; end if;
 if not exists(select 1 from public.meeting_topics where id=p_discussion and meeting_id=p_meeting and ended_at is null and cancelled_at is null) then raise exception 'Обсуждение уже завершилось или недоступно'; end if;
 insert into public.topic_feedback(meeting_topic_id,user_id,rating,thought) values(p_discussion,auth.uid(),p_rating,btrim(p_thought))
 on conflict(meeting_topic_id,user_id) do nothing;
 if not found then raise exception 'Вы уже отправили ответ'; end if;
 finished:=not exists(select 1 from public.meeting_members mm where mm.meeting_id=p_meeting and mm.user_id is not null and not exists(select 1 from public.topic_feedback f where f.meeting_topic_id=p_discussion and f.user_id=mm.user_id));
 -- This revision triggers realtime progress events without exposing private feedback.
 update public.meeting_topics set feedback_revision=feedback_revision+1,ended_at=case when finished then now() else ended_at end where id=p_discussion;
 return finished;
end $$;

-- Compatibility endpoints used by the preceding frontend cannot bypass the lock.
create or replace function public.draw_topic(p_topic_id uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare mid uuid;
begin
 perform pg_advisory_xact_lock(48121);
 select id into mid from public.meetings where status='active' limit 1;
 perform public.choose_discussion(mid,p_topic_id);
 return mid;
end $$;
create or replace function public.submit_topic_feedback(p_topic_id uuid,p_rating int,p_thought text) returns void language plpgsql security definer set search_path='' as $$
declare mid uuid; discussion uuid;
begin
 perform pg_advisory_xact_lock(48121);
 select mt.meeting_id,mt.id into mid,discussion from public.meeting_topics mt join public.meetings m on m.id=mt.meeting_id where mt.topic_id=p_topic_id and m.status='active' and mt.ended_at is null and mt.cancelled_at is null;
 perform public.submit_discussion_feedback(mid,discussion,p_rating,p_thought);
end $$;

-- Discussion answers become visible to actual meeting members only in review/archive.
create or replace function public.get_discussion_results(p_meeting uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not public.is_meeting_member(p_meeting) or not exists(select 1 from public.meetings where id=p_meeting and status in ('review','ended')) then raise exception 'Результаты откроются при подведении итогов'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',mt.id,'body',t.body,'category',t.category,
  'answers',coalesce((select jsonb_agg(jsonb_build_object('name',p.display_name,'rating',f.rating,'thought',f.thought) order by p.display_name) from public.topic_feedback f join public.profiles p on p.id=f.user_id where f.meeting_topic_id=mt.id),'[]'::jsonb)) order by mt.started_at),'[]'::jsonb) into result
 from public.meeting_topics mt join public.topics t on t.id=mt.topic_id
 where mt.meeting_id=p_meeting and mt.ended_at is not null and mt.cancelled_at is null;
 return result;
end $$;

-- Prevent ending the evening before all discussion answers are submitted.
create or replace function public.begin_mission_review(p_meeting uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(48121);
 if not public.is_meeting_member(p_meeting) or not exists(select 1 from public.meetings where id=p_meeting and status='active') then raise exception 'Вечер недоступен для подведения итогов'; end if;
 if exists(select 1 from public.meeting_topics where meeting_id=p_meeting and ended_at is null and cancelled_at is null) then raise exception 'Сначала все участники должны завершить обсуждение'; end if;
 update public.accusations set status='cancelled',resolved_at=now() where meeting_id=p_meeting and status='pending';
 update public.secret_missions set status='failed' where meeting_id=p_meeting and status='active';
 update public.meeting_topics set ended_at=coalesce(ended_at,now()) where meeting_id=p_meeting;
 update public.meetings set status='review' where id=p_meeting;
end $$;

-- Only RPC can write these tables. Existing RLS retains participant-only read of
-- meeting_topics and own-only read of feedback, with results via checked RPC.
revoke insert,update,delete,truncate on public.meeting_topics,public.topic_feedback from public,anon,authenticated;
revoke execute on function public.get_discussion_state(uuid),public.choose_discussion(uuid,uuid),public.submit_discussion_feedback(uuid,uuid,int,text),public.get_discussion_results(uuid),public.draw_topic(uuid),public.submit_topic_feedback(uuid,int,text),public.begin_mission_review(uuid) from public,anon;
grant execute on function public.get_discussion_state(uuid),public.choose_discussion(uuid,uuid),public.submit_discussion_feedback(uuid,uuid,int,text),public.get_discussion_results(uuid),public.draw_topic(uuid),public.submit_topic_feedback(uuid,int,text),public.begin_mission_review(uuid) to authenticated;
do $$ begin if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='meeting_topics') then alter publication supabase_realtime add table public.meeting_topics; end if; end $$;
notify pgrst,'reload schema';
commit;

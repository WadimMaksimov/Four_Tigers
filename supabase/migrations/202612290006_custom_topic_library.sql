-- Shared club library: show user-authored topics only; keep historical discussions.
begin;
select pg_advisory_xact_lock(48121);

create or replace function public.list_custom_topics() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'body',t.body,'category',t.category,'author',p.display_name,'created_at',t.created_at) order by t.created_at desc,t.id),'[]'::jsonb) into result
 from public.topics t left join public.profiles p on p.id=t.created_by
 where t.active and t.custom;
 return result;
end $$;

create or replace function public.add_custom_topic(p_body text) returns uuid
language plpgsql security definer set search_path='' as $$
declare tid uuid; body_text text:=btrim(p_body);
begin
 perform pg_advisory_xact_lock(48121);
 if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 if coalesce(length(body_text),0) not between 3 and 1000 then raise exception 'Введите тему от 3 до 1000 символов'; end if;
 if exists(select 1 from public.topics t where t.active and lower(btrim(t.body))=lower(body_text)) then raise exception 'Такая тема уже есть в рулетке'; end if;
 insert into public.topics(category,body,created_by,custom,active) values('Авторская тема',body_text,auth.uid(),true,true) returning id into tid;
 return tid;
end $$;

create or replace function public.delete_custom_topic(p_topic uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform pg_advisory_xact_lock(48121);
 if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and is_member) then raise exception 'Нет доступа'; end if;
 if not exists(select 1 from public.topics where id=p_topic and custom and active) then raise exception 'Можно удалить только активную авторскую тему'; end if;
 -- Preserve referenced topics, including ongoing discussions and archival feedback.
 if exists(select 1 from public.meeting_topics where topic_id=p_topic) then
  update public.topics set active=false where id=p_topic and custom;
 else
  delete from public.topics where id=p_topic and custom;
 end if;
end $$;

-- Catalog management is restricted to the checked RPCs. The mission catalog is
-- not read by the UI and is only accessed by the existing checked dealing RPCs.
revoke insert,update,delete,truncate on public.topics from public,anon,authenticated;
revoke all on public.missions from public,anon,authenticated;
revoke execute on function public.list_custom_topics(),public.add_custom_topic(text),public.delete_custom_topic(uuid) from public,anon;
grant execute on function public.list_custom_topics(),public.add_custom_topic(text),public.delete_custom_topic(uuid) to authenticated;
notify pgrst,'reload schema';
commit;

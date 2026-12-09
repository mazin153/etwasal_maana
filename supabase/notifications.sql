-- سجل الإشعارات. شغّله مرة واحدة بعد phase2.sql
create table public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  message_id uuid not null references public.messages(id) on delete cascade,
  title text not null,
  body text not null,
  created_at timestamptz not null default now()
);
create index on public.notifications (user_id, created_at desc);
alter table public.notifications enable row level security;
create policy n_select on public.notifications for select to authenticated using (user_id = auth.uid());
create policy n_delete on public.notifications for delete to authenticated using (user_id = auth.uid());
revoke all on public.notifications from anon, authenticated;
grant select, delete on public.notifications to authenticated;

-- نحتفظ بآخر 200 إشعار لكل مستخدم
create function public.notifications_trim() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from public.notifications where user_id = new.user_id and id in (
    select id from public.notifications where user_id = new.user_id order by id desc offset 200);
  return null;
end $$;
create trigger notifications_trim after insert on public.notifications for each row execute function public.notifications_trim();

-- حذف الرسالة للجميع يحذف نصها من السجل أيضًا
create function public.notifications_on_delete() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from public.notifications where message_id = new.id;
  return null;
end $$;
create trigger notifications_on_delete after update of deleted_at on public.messages
  for each row when (new.deleted_at is not null) execute function public.notifications_on_delete();

revoke execute on all functions in schema public from public, anon;
grant execute on function public.media_allowed(text, boolean), public.register_device(text),
  public.unregister_device(text), public.drop_other_devices(text) to authenticated;

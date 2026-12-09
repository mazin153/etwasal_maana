-- المرحلة 2: الوسائط والإشعارات. شغّله مرة واحدة بعد schema.sql
alter table public.messages
  add column kind text not null default 'text' check (kind in ('text','image','video','audio','file')),
  add column media_path text,
  add column file_name text check (char_length(file_name) <= 200),
  add column notified_at timestamptz;
grant insert (kind, media_path, file_name) on public.messages to authenticated;

create or replace function public.message_guard() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.reply_to is not null and not exists(select 1 from public.messages
       where id = new.reply_to and conversation_id = new.conversation_id) then raise exception 'bad_reply'; end if;
    if new.kind = 'text' then
      if btrim(new.body) = '' or new.media_path is not null then raise exception 'empty_message'; end if;
    elsif new.media_path is null
       or not starts_with(new.media_path, new.conversation_id::text || '/' || new.sender_id::text || '/')
      then raise exception 'bad_media';
    end if;
    update public.conversations set last_message_at = new.created_at where id = new.conversation_id;
  else
    if old.deleted_at is not null and (new.body is distinct from old.body or new.deleted_at is distinct from old.deleted_at)
      then raise exception 'message_deleted'; end if;
    if new.deleted_at is not null and old.deleted_at is null then
      new.deleted_at := now(); new.body := ''; new.media_path := null; new.file_name := null;
    elsif new.body is distinct from old.body then
      if btrim(new.body) = '' then raise exception 'empty_message'; end if;
      new.edited_at := now();
    end if;
  end if;
  return new;
end $$;

create or replace function public.my_chats() returns table(
  id uuid, peer_id uuid, display_name text, username text, avatar_url text, pinned boolean,
  last_body text, last_deleted boolean, last_message_at timestamptz, unread bigint)
language sql stable security definer set search_path = '' as $$
  select c.id, p.id, p.display_name, p.username, p.avatar_url, me.pinned,
    l.preview, l.deleted_at is not null, c.last_message_at,
    (select count(*) from public.messages x where x.conversation_id = c.id and x.sender_id <> auth.uid()
       and x.created_at > me.last_read_at and x.deleted_at is null)
  from public.conversation_members me
  join public.conversations c on c.id = me.conversation_id and c.type = 'direct'
  join public.conversation_members o on o.conversation_id = c.id and o.user_id <> me.user_id
  join public.profiles p on p.id = o.user_id
  left join lateral (select deleted_at,
      case kind when 'image' then '📷' when 'video' then '🎥' when 'audio' then '🎤'
        when 'file' then '📎 ' || coalesce(file_name, '') else body end as preview
    from public.messages m where m.conversation_id = c.id order by m.created_at desc limit 1) l on true
  where me.user_id = auth.uid() and (l.preview is not null or c.created_by = auth.uid())
  order by me.pinned desc, c.last_message_at desc $$;

-- ملفات المحادثات: خاصة. المسار: conversation_id/sender_id/file
insert into storage.buckets (id, name, public, file_size_limit) values ('media', 'media', false, 26214400);
create function public.media_allowed(path text, writing boolean) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare c uuid;
begin
  if split_part(path, '/', 1) !~ '^[0-9a-f-]{36}$' then return false; end if;
  c := split_part(path, '/', 1)::uuid;
  if not public.is_member(c) then return false; end if;
  if writing then return split_part(path, '/', 2) = auth.uid()::text and not public.is_blocked_chat(c); end if;
  return true;
end $$;
create policy media_select on storage.objects for select to authenticated
  using (bucket_id = 'media' and public.media_allowed(name, false));
create policy media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'media' and public.media_allowed(name, true));
create policy media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'media' and split_part(name, '/', 2) = auth.uid()::text);

-- أجهزة الإشعارات (لا وصول مباشر للجدول)
create table public.device_tokens (
  token text primary key check (char_length(token) between 20 and 4096),
  user_id uuid not null references public.profiles(id) on delete cascade,
  updated_at timestamptz not null default now()
);
alter table public.device_tokens enable row level security;
revoke all on public.device_tokens from anon, authenticated;

create function public.register_device(t text) returns void language sql security definer set search_path = '' as
$$ insert into public.device_tokens(token, user_id) values (t, auth.uid())
   on conflict (token) do update set user_id = excluded.user_id, updated_at = now() $$;
create function public.unregister_device(t text) returns void language sql security definer set search_path = '' as
$$ delete from public.device_tokens where token = t and user_id = auth.uid() $$;
create function public.drop_other_devices(t text) returns void language sql security definer set search_path = '' as
$$ delete from public.device_tokens where user_id = auth.uid() and token is distinct from t $$;

revoke execute on all functions in schema public from public, anon;
grant execute on function public.media_allowed(text, boolean), public.register_device(text),
  public.unregister_device(text), public.drop_other_devices(text) to authenticated;

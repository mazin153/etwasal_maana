-- المرحلة 3: المجموعات والتصويت. شغّله مرة واحدة بعد notifications.sql
alter table public.messages drop constraint if exists messages_kind_check;
alter table public.messages add constraint messages_kind_check
  check (kind in ('text','image','video','audio','file','poll'));

-- إنشاء رسالة استطلاع يتم عبر الدالة فقط
drop policy m_insert on public.messages;
create policy m_insert on public.messages for insert to authenticated with check (
  sender_id = auth.uid() and kind <> 'poll' and public.is_member(conversation_id)
  and not public.is_blocked_chat(conversation_id));

create or replace function public.message_guard() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.reply_to is not null and not exists(select 1 from public.messages
       where id = new.reply_to and conversation_id = new.conversation_id) then raise exception 'bad_reply'; end if;
    if new.kind in ('text','poll') then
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
      if old.kind <> 'text' then raise exception 'not_editable'; end if;
      if btrim(new.body) = '' then raise exception 'empty_message'; end if;
      new.edited_at := now();
    end if;
  end if;
  return new;
end $$;

-- ===== الاستطلاعات =====
create table public.polls (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null unique references public.messages(id) on delete cascade,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  multiple boolean not null default false
);
create table public.poll_options (
  id uuid primary key default gen_random_uuid(),
  poll_id uuid not null references public.polls(id) on delete cascade,
  label text not null check (char_length(btrim(label)) between 1 and 100),
  position smallint not null
);
create table public.poll_votes (
  poll_id uuid not null references public.polls(id) on delete cascade,
  option_id uuid not null references public.poll_options(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  primary key (option_id, user_id)
);
create index on public.poll_options (poll_id);
create index on public.poll_votes (poll_id);
alter table public.polls enable row level security;
alter table public.poll_options enable row level security;
alter table public.poll_votes enable row level security;

create function public.poll_member(p uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select exists(select 1 from public.polls where id = p and public.is_member(conversation_id)) $$;
create policy po_select on public.polls for select to authenticated using (public.is_member(conversation_id));
create policy pop_select on public.poll_options for select to authenticated using (public.poll_member(poll_id));
create policy pv_select on public.poll_votes for select to authenticated using (public.poll_member(poll_id));
revoke all on public.polls, public.poll_options, public.poll_votes from anon, authenticated;
grant select on public.polls, public.poll_options, public.poll_votes to authenticated;
alter publication supabase_realtime add table public.poll_votes;

create function public.create_poll(c uuid, question text, options text[], multi boolean) returns uuid
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); m uuid; p uuid; i int; clean text[];
begin
  if me is null or not public.is_member(c)
     or (select type from public.conversations where id = c) <> 'group' then raise exception 'not_allowed'; end if;
  clean := array(select btrim(o) from unnest(options) o where btrim(o) <> '');
  if char_length(btrim(question)) not between 1 and 200 or coalesce(array_length(clean, 1), 0) not between 2 and 8
    then raise exception 'bad_poll'; end if;
  insert into public.messages(conversation_id, sender_id, body, kind) values (c, me, btrim(question), 'poll') returning id into m;
  insert into public.polls(message_id, conversation_id, multiple) values (m, c, multi) returning id into p;
  for i in 1 .. array_length(clean, 1) loop
    insert into public.poll_options(poll_id, label, position) values (p, clean[i], i);
  end loop;
  return m;
end $$;

create function public.vote_poll(p uuid, o uuid, on_ boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); multi boolean;
begin
  select multiple into multi from public.polls where id = p and public.is_member(conversation_id);
  if multi is null or not exists(select 1 from public.poll_options where id = o and poll_id = p)
    or exists(select 1 from public.polls x join public.messages m on m.id = x.message_id where x.id = p and m.deleted_at is not null)
    then raise exception 'not_allowed'; end if;
  if on_ then
    if not multi then delete from public.poll_votes where poll_id = p and user_id = me; end if;
    insert into public.poll_votes(poll_id, option_id, user_id) values (p, o, me) on conflict do nothing;
  else
    delete from public.poll_votes where option_id = o and user_id = me;
  end if;
end $$;

-- ===== المجموعات =====
-- يرجع '' لغير العضو حتى لا تصبح المقارنات NULL فتمر
create function public.group_role(c uuid) returns text language sql stable security definer set search_path = '' as
$$ select coalesce((select role from public.conversation_members where conversation_id = c and user_id = auth.uid()), '') $$;

create function public.create_group(title text, members uuid[]) returns uuid
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); c uuid; u uuid; ids uuid[];
begin
  if me is null or char_length(btrim(title)) not between 1 and 60 then raise exception 'bad_group'; end if;
  ids := array(select distinct x from unnest(members) x where x <> me and exists(select 1 from public.profiles where id = x));
  if coalesce(array_length(ids, 1), 0) > 255 then raise exception 'too_many'; end if;
  insert into public.conversations(type, title, created_by) values ('group', btrim(title), me) returning id into c;
  insert into public.conversation_members(conversation_id, user_id, role) values (c, me, 'owner');
  foreach u in array ids loop
    if not exists(select 1 from public.blocks where (blocker_id = u and blocked_id = me)) then
      insert into public.conversation_members(conversation_id, user_id) values (c, u);
    end if;
  end loop;
  return c;
end $$;

create function public.add_members(c uuid, users uuid[]) returns int
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); u uuid; n int := 0;
begin
  if public.group_role(c) not in ('owner','admin') or (select type from public.conversations where id = c) <> 'group'
    then raise exception 'not_allowed'; end if;
  if (select count(*) from public.conversation_members where conversation_id = c) + coalesce(array_length(users, 1), 0) > 256
    then raise exception 'too_many'; end if;
  foreach u in array coalesce(users, '{}') loop
    if exists(select 1 from public.profiles where id = u)
       and not exists(select 1 from public.blocks where blocker_id = u and blocked_id = me) then
      insert into public.conversation_members(conversation_id, user_id) values (c, u) on conflict do nothing;
      if found then n := n + 1; end if;
    end if;
  end loop;
  return n;
end $$;

create function public.remove_member(c uuid, u uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare mine text := public.group_role(c); theirs text;
begin
  select role into theirs from public.conversation_members where conversation_id = c and user_id = u;
  if theirs is null or u = auth.uid() or theirs = 'owner' or mine not in ('owner','admin')
     or (mine = 'admin' and theirs = 'admin') then raise exception 'not_allowed'; end if;
  delete from public.conversation_members where conversation_id = c and user_id = u;
end $$;

create function public.set_member_role(c uuid, u uuid, r text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if public.group_role(c) <> 'owner' or r not in ('admin','member') or u = auth.uid() then raise exception 'not_allowed'; end if;
  update public.conversation_members set role = r where conversation_id = c and user_id = u;
end $$;

create function public.update_group(c uuid, new_title text, new_description text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if public.group_role(c) not in ('owner','admin') or char_length(btrim(new_title)) not between 1 and 60
     or char_length(coalesce(new_description, '')) > 300 then raise exception 'not_allowed'; end if;
  update public.conversations set title = btrim(new_title), description = nullif(btrim(coalesce(new_description, '')), '')
    where id = c and type = 'group';
end $$;

create function public.leave_group(c uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); next_owner uuid;
begin
  if public.group_role(c) = '' or (select type from public.conversations where id = c) <> 'group' then raise exception 'not_allowed'; end if;
  if public.group_role(c) = 'owner' then
    select user_id into next_owner from public.conversation_members
      where conversation_id = c and user_id <> me order by (role = 'admin') desc, user_id limit 1;
    if next_owner is null then delete from public.conversations where id = c; return; end if;
    update public.conversation_members set role = 'owner' where conversation_id = c and user_id = next_owner;
  end if;
  delete from public.conversation_members where conversation_id = c and user_id = me;
end $$;

-- قائمة المحادثات: فردية + مجموعات
drop function public.my_chats();
create function public.my_chats() returns table(
  id uuid, type text, peer_id uuid, display_name text, username text, avatar_url text, pinned boolean,
  last_body text, last_deleted boolean, last_message_at timestamptz, unread bigint)
language sql stable security definer set search_path = '' as $$
  select c.id, c.type, p.id, coalesce(p.display_name, c.title), p.username, coalesce(p.avatar_url, c.avatar_url), me.pinned,
    l.preview, l.deleted_at is not null, c.last_message_at,
    (select count(*) from public.messages x where x.conversation_id = c.id and x.sender_id <> auth.uid()
       and x.created_at > me.last_read_at and x.deleted_at is null)
  from public.conversation_members me
  join public.conversations c on c.id = me.conversation_id
  left join public.conversation_members o on c.type = 'direct' and o.conversation_id = c.id and o.user_id <> me.user_id
  left join public.profiles p on p.id = o.user_id
  left join lateral (select deleted_at,
      case kind when 'image' then '📷' when 'video' then '🎥' when 'audio' then '🎤' when 'poll' then '📊 ' || body
        when 'file' then '📎 ' || coalesce(file_name, '') else body end as preview
    from public.messages m where m.conversation_id = c.id order by m.created_at desc limit 1) l on true
  where me.user_id = auth.uid() and (l.preview is not null or c.created_by = auth.uid())
  order by me.pinned desc, c.last_message_at desc $$;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
revoke execute on function public.message_guard(), public.notifications_trim(), public.notifications_on_delete() from authenticated;

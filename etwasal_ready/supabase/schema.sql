-- MAZEN CHAT: شغّل هذا الملف مرة واحدة في Supabase > SQL Editor
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null check (char_length(btrim(display_name)) between 1 and 50),
  username text not null unique check (username ~ '^[a-z0-9_]{3,24}$'),
  avatar_url text,
  created_at timestamptz not null default now()
);
create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('direct','group')),
  title text, description text, avatar_url text,
  direct_key text unique,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  last_message_at timestamptz not null default now()
);
create table public.conversation_members (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'member' check (role in ('owner','admin','member')),
  pinned boolean not null default false,
  last_read_at timestamptz not null default 'epoch',
  last_delivered_at timestamptz not null default 'epoch',
  primary key (conversation_id, user_id)
);
create index on public.conversation_members (user_id);
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) <= 4000),
  reply_to uuid references public.messages(id) on delete set null,
  forwarded boolean not null default false,
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz
);
create index on public.messages (conversation_id, created_at desc);
create table public.blocks (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create table public.admins (user_id uuid primary key references public.profiles(id) on delete cascade);
create table public.reports (
  id bigint generated always as identity primary key,
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  reported_id uuid not null references public.profiles(id) on delete cascade,
  reason text not null check (char_length(btrim(reason)) between 3 and 500),
  status text not null default 'open' check (status in ('open','resolved','rejected')),
  created_at timestamptz not null default now()
);

-- دوال مساعدة (security definer لتفادي تكرار RLS)
create function public.is_member(c uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select exists(select 1 from public.conversation_members where conversation_id = c and user_id = auth.uid()) $$;

create function public.shares_chat(u uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select exists(select 1 from public.conversation_members a join public.conversation_members b using (conversation_id)
   where a.user_id = auth.uid() and b.user_id = u) $$;

create function public.is_blocked_chat(c uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select exists(select 1 from public.conversations v
   join public.conversation_members m on m.conversation_id = v.id and m.user_id <> auth.uid()
   join public.blocks b on (b.blocker_id = m.user_id and b.blocked_id = auth.uid())
                        or (b.blocker_id = auth.uid() and b.blocked_id = m.user_id)
   where v.id = c and v.type = 'direct') $$;

create function public.is_admin() returns boolean language sql stable security definer set search_path = '' as
$$ select exists(select 1 from public.admins where user_id = auth.uid()) $$;

create function public.start_direct(other uuid) returns uuid language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); k text; c uuid;
begin
  if me is null or other = me then raise exception 'invalid_user'; end if;
  if not exists(select 1 from public.profiles where id = me) or not exists(select 1 from public.profiles where id = other)
    then raise exception 'invalid_user'; end if;
  k := least(me::text, other::text) || ':' || greatest(me::text, other::text);
  select id into c from public.conversations where direct_key = k;
  if c is not null then return c; end if;
  if exists(select 1 from public.blocks where (blocker_id = me and blocked_id = other) or (blocker_id = other and blocked_id = me))
    then raise exception 'blocked'; end if;
  insert into public.conversations(type, direct_key, created_by) values ('direct', k, me)
    on conflict (direct_key) do update set direct_key = excluded.direct_key returning id into c;
  insert into public.conversation_members(conversation_id, user_id) values (c, me), (c, other) on conflict do nothing;
  return c;
end $$;

-- البحث باسم المستخدم (بداية الاسم) أو بالبريد الكامل
create function public.find_users(q text) returns setof public.profiles language sql stable security definer set search_path = '' as $$
  select p.* from public.profiles p join auth.users u on u.id = p.id
  where auth.uid() is not null and p.id <> auth.uid() and char_length(btrim(q)) >= 3
    and (starts_with(p.username, lower(ltrim(btrim(q), '@')))
         or lower(u.email) = lower(btrim(q)))
    and not exists(select 1 from public.blocks b where b.blocker_id = p.id and b.blocked_id = auth.uid())
  order by p.username limit 20 $$;

create function public.my_chats() returns table(
  id uuid, peer_id uuid, display_name text, username text, avatar_url text, pinned boolean,
  last_body text, last_deleted boolean, last_message_at timestamptz, unread bigint)
language sql stable security definer set search_path = '' as $$
  select c.id, p.id, p.display_name, p.username, p.avatar_url, me.pinned,
    l.body, l.deleted_at is not null, c.last_message_at,
    (select count(*) from public.messages x where x.conversation_id = c.id and x.sender_id <> auth.uid()
       and x.created_at > me.last_read_at and x.deleted_at is null)
  from public.conversation_members me
  join public.conversations c on c.id = me.conversation_id and c.type = 'direct'
  join public.conversation_members o on o.conversation_id = c.id and o.user_id <> me.user_id
  join public.profiles p on p.id = o.user_id
  left join lateral (select body, deleted_at from public.messages m where m.conversation_id = c.id
    order by m.created_at desc limit 1) l on true
  where me.user_id = auth.uid() and (l.body is not null or c.created_by = auth.uid())
  order by me.pinned desc, c.last_message_at desc $$;

create function public.mark_delivered() returns void language sql security definer set search_path = '' as $$
  update public.conversation_members m set last_delivered_at = now() where m.user_id = auth.uid()
  and exists(select 1 from public.messages x where x.conversation_id = m.conversation_id
    and x.sender_id <> auth.uid() and x.created_at > m.last_delivered_at) $$;

create function public.mark_read(c uuid) returns void language sql security definer set search_path = '' as $$
  update public.conversation_members m set last_read_at = now(), last_delivered_at = now()
  where m.user_id = auth.uid() and m.conversation_id = c
  and exists(select 1 from public.messages x where x.conversation_id = c
    and x.sender_id <> auth.uid() and x.created_at > m.last_read_at) $$;

-- المشغلات
create function public.message_guard() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.reply_to is not null and not exists(select 1 from public.messages
       where id = new.reply_to and conversation_id = new.conversation_id) then raise exception 'bad_reply'; end if;
    if btrim(new.body) = '' then raise exception 'empty_message'; end if;
    update public.conversations set last_message_at = new.created_at where id = new.conversation_id;
  else
    if old.deleted_at is not null and (new.body is distinct from old.body or new.deleted_at is distinct from old.deleted_at)
      then raise exception 'message_deleted'; end if;
    if new.deleted_at is not null and old.deleted_at is null then new.deleted_at := now(); new.body := '';
    elsif new.body is distinct from old.body then
      if btrim(new.body) = '' then raise exception 'empty_message'; end if;
      new.edited_at := now();
    end if;
  end if;
  return new;
end $$;
create trigger message_guard before insert or update on public.messages for each row execute function public.message_guard();

-- RLS
alter table public.profiles enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.messages enable row level security;
alter table public.blocks enable row level security;
alter table public.admins enable row level security;
alter table public.reports enable row level security;

create policy p_select on public.profiles for select to authenticated using (
  id = auth.uid() or public.shares_chat(id) or public.is_admin()
  or exists(select 1 from public.blocks b where b.blocker_id = auth.uid() and b.blocked_id = profiles.id));
create policy p_insert on public.profiles for insert to authenticated with check (id = auth.uid());
create policy p_update on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
create policy c_select on public.conversations for select to authenticated using (public.is_member(id));
create policy cm_select on public.conversation_members for select to authenticated using (public.is_member(conversation_id));
create policy cm_update on public.conversation_members for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy m_select on public.messages for select to authenticated using (public.is_member(conversation_id));
create policy m_insert on public.messages for insert to authenticated with check (
  sender_id = auth.uid() and public.is_member(conversation_id) and not public.is_blocked_chat(conversation_id));
create policy m_update on public.messages for update to authenticated
  using (sender_id = auth.uid() and public.is_member(conversation_id))
  with check (sender_id = auth.uid() and (deleted_at is not null or not public.is_blocked_chat(conversation_id)));
create policy b_all on public.blocks for all to authenticated using (blocker_id = auth.uid()) with check (blocker_id = auth.uid());
create policy a_select on public.admins for select to authenticated using (user_id = auth.uid());
create policy r_insert on public.reports for insert to authenticated with check (reporter_id = auth.uid() and public.shares_chat(reported_id));
create policy r_select on public.reports for select to authenticated using (reporter_id = auth.uid() or public.is_admin());
create policy r_update on public.reports for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- صلاحيات على مستوى الأعمدة
revoke all on public.profiles, public.conversations, public.conversation_members, public.messages,
  public.blocks, public.admins, public.reports from anon, authenticated;
grant select on public.profiles, public.conversations, public.conversation_members, public.messages,
  public.blocks, public.admins, public.reports to authenticated;
grant insert (id, display_name, username, avatar_url), update (display_name, username, avatar_url) on public.profiles to authenticated;
grant update (pinned) on public.conversation_members to authenticated;
grant insert (conversation_id, sender_id, body, reply_to, forwarded), update (body, deleted_at) on public.messages to authenticated;
grant insert, delete on public.blocks to authenticated;
grant insert (reporter_id, reported_id, reason), update (status) on public.reports to authenticated;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;

-- التخزين: الصور الشخصية (عامة للقراءة، الكتابة في مجلد المستخدم فقط)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 2097152, array['image/jpeg','image/png','image/webp']);
create policy avatar_select on storage.objects for select to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy avatar_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy avatar_update on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

-- الفوري: تغييرات الجداول + قناة "يكتب الآن" الخاصة بأعضاء المحادثة فقط
alter publication supabase_realtime add table public.messages, public.conversation_members;
create policy typing_read on realtime.messages for select to authenticated using (
  case when realtime.topic() ~ '^typing:[0-9a-f-]{36}$' then public.is_member(substr(realtime.topic(), 8)::uuid) else false end);
create policy typing_write on realtime.messages for insert to authenticated with check (
  case when realtime.topic() ~ '^typing:[0-9a-f-]{36}$'
    then public.is_member(substr(realtime.topic(), 8)::uuid) and not public.is_blocked_chat(substr(realtime.topic(), 8)::uuid)
    else false end);

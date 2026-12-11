-- المرحلة 5: لوحة المطوّر + التحديثات. شغّله مرة واحدة بعد groups.sql
create table public.devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  install_id text not null check (char_length(install_id) between 8 and 64),
  manufacturer text, model text, os_version text, app_version text,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  unique (user_id, install_id)
);
create index on public.devices (last_seen desc);
alter table public.devices enable row level security;
revoke all on public.devices from anon, authenticated;

-- الموقع اختياري: يُقرّب إلى منزلتين عشريتين (نحو 1 كم) ويُحذف عند الإيقاف
create table public.user_locations (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  lat numeric(5,2) not null, lon numeric(5,2) not null,
  updated_at timestamptz not null default now()
);
alter table public.user_locations enable row level security;
revoke all on public.user_locations from anon, authenticated;

create table public.app_versions (
  id bigint generated always as identity primary key,
  version_code int not null unique check (version_code > 0),
  version_name text not null check (char_length(version_name) between 1 and 30),
  notes text not null default '' check (char_length(notes) <= 1000),
  download_url text not null check (download_url ~ '^https://'),
  mandatory boolean not null default false,
  created_at timestamptz not null default now(),
  announced_at timestamptz
);
alter table public.app_versions enable row level security;
revoke all on public.app_versions from anon, authenticated;

create function public.report_device(p_install text, p_maker text, p_model text, p_os text, p_app text) returns void
language sql security definer set search_path = '' as $$
  insert into public.devices(user_id, install_id, manufacturer, model, os_version, app_version)
  select auth.uid(), p_install, left(p_maker, 60), left(p_model, 80), left(p_os, 30), left(p_app, 30)
  where auth.uid() is not null and exists(select 1 from public.profiles where id = auth.uid())
  on conflict (user_id, install_id) do update set manufacturer = excluded.manufacturer, model = excluded.model,
    os_version = excluded.os_version, app_version = excluded.app_version, last_seen = now() $$;

create function public.share_location(p_lat double precision, p_lon double precision) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or p_lat not between -90 and 90 or p_lon not between -180 and 180 then raise exception 'bad_location'; end if;
  insert into public.user_locations(user_id, lat, lon) values (auth.uid(), round(p_lat::numeric, 2), round(p_lon::numeric, 2))
  on conflict (user_id) do update set lat = excluded.lat, lon = excluded.lon, updated_at = now();
end $$;

create function public.stop_sharing_location() returns void language sql security definer set search_path = '' as
$$ delete from public.user_locations where user_id = auth.uid() $$;

create function public.is_sharing_location() returns boolean language sql stable security definer set search_path = '' as
$$ select exists(select 1 from public.user_locations where user_id = auth.uid()) $$;

create function public.latest_version() returns table(version_code int, version_name text, notes text, download_url text, mandatory boolean)
language sql stable security definer set search_path = '' as $$
  select v.version_code, v.version_name, v.notes, v.download_url, v.mandatory
  from public.app_versions v order by v.version_code desc limit 1 $$;

-- ===== للمطوّر فقط =====
create function public.admin_check() returns void language plpgsql stable security definer set search_path = '' as $$
begin if not public.is_admin() then raise exception 'not_allowed'; end if; end $$;

create function public.admin_stats() returns json language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.admin_check();
  return json_build_object(
    'users', (select count(*) from public.profiles),
    'devices', (select count(*) from public.devices),
    'dau', (select count(distinct user_id) from public.devices where last_seen > now() - interval '1 day'),
    'wau', (select count(distinct user_id) from public.devices where last_seen > now() - interval '7 days'),
    'mau', (select count(distinct user_id) from public.devices where last_seen > now() - interval '30 days'),
    'groups', (select count(*) from public.conversations where type = 'group'),
    'messages_today', (select count(*) from public.messages where created_at > now() - interval '1 day'),
    'shared_locations', (select count(*) from public.user_locations),
    'open_reports', (select count(*) from public.reports where status = 'open'));
end $$;

create function public.admin_devices(q text default '', lim int default 100)
returns table(display_name text, username text, email text, manufacturer text, model text, os_version text, app_version text, first_seen timestamptz, last_seen timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.admin_check();
  return query select p.display_name, p.username, u.email::text, d.manufacturer, d.model, d.os_version, d.app_version, d.first_seen, d.last_seen
    from public.devices d join public.profiles p on p.id = d.user_id join auth.users u on u.id = d.user_id
    where btrim(q) = '' or concat_ws(' ', p.display_name, p.username, u.email, d.manufacturer, d.model) ilike '%' || btrim(q) || '%'
    order by d.last_seen desc limit least(greatest(lim, 1), 500);
end $$;

create function public.admin_users(q text default '', lim int default 100)
returns table(display_name text, username text, email text, created_at timestamptz, last_seen timestamptz, devices bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.admin_check();
  return query select p.display_name, p.username, u.email::text, p.created_at, max(d.last_seen), count(d.id)
    from public.profiles p join auth.users u on u.id = p.id left join public.devices d on d.user_id = p.id
    where btrim(q) = '' or concat_ws(' ', p.display_name, p.username, u.email) ilike '%' || btrim(q) || '%'
    group by p.id, p.display_name, p.username, u.email, p.created_at
    order by p.created_at desc limit least(greatest(lim, 1), 500);
end $$;

create function public.admin_locations() returns table(display_name text, lat numeric, lon numeric, updated_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.admin_check();
  return query select p.display_name, l.lat, l.lon, l.updated_at from public.user_locations l join public.profiles p on p.id = l.user_id;
end $$;

create function public.admin_versions() returns setof public.app_versions language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.admin_check();
  return query select * from public.app_versions order by version_code desc;
end $$;

create function public.admin_publish_version(p_code int, p_name text, p_notes text, p_url text, p_mandatory boolean) returns bigint
language plpgsql security definer set search_path = '' as $$
declare r bigint;
begin
  perform public.admin_check();
  insert into public.app_versions(version_code, version_name, notes, download_url, mandatory)
  values (p_code, btrim(p_name), coalesce(p_notes, ''), btrim(p_url), p_mandatory)
  on conflict (version_code) do update set version_name = excluded.version_name, notes = excluded.notes,
    download_url = excluded.download_url, mandatory = excluded.mandatory
  returning id into r;
  return r;
end $$;

create function public.admin_delete_version(p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
begin perform public.admin_check(); delete from public.app_versions where id = p_id; end $$;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
revoke execute on function public.message_guard(), public.notifications_trim(), public.notifications_on_delete() from authenticated;
-- الموقع العام يقرأ آخر إصدار بدون تسجيل دخول (نفس الدالة، بلا بيانات حساسة)
grant execute on function public.latest_version() to anon;

-- حضور "متصل الآن": كل مستخدم يبث حضوره هو فقط في قناة presence عامة واحدة،
-- لكن قراءة القناة (من يقرأ حالة الجميع) مقصورة على المطوّر فقط.
create policy online_write on realtime.messages for insert to authenticated with check (
  realtime.topic() = 'presence:online');
create policy online_read on realtime.messages for select to authenticated using (
  realtime.topic() = 'presence:online' and public.is_admin());

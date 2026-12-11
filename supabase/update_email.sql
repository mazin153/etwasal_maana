-- شغّله فقط إذا كنت شغّلت schema.sql القديم من قبل
create or replace function public.find_users(q text) returns setof public.profiles language sql stable security definer set search_path = '' as $$
  select p.* from public.profiles p join auth.users u on u.id = p.id
  where auth.uid() is not null and p.id <> auth.uid() and char_length(btrim(q)) >= 3
    and (starts_with(p.username, lower(ltrim(btrim(q), '@')))
         or lower(u.email) = lower(btrim(q)))
    and not exists(select 1 from public.blocks b where b.blocker_id = p.id and b.blocked_id = auth.uid())
  order by p.username limit 20 $$;

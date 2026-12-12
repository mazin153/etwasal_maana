-- محاكاة لأجزاء Supabase للاختبار المحلي فقط. لا تشغّله على Supabase.
create role anon; create role authenticated;
create schema auth; create schema storage; create schema realtime;
create table auth.users (id uuid primary key, email text unique);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (bucket_id text, name text);
alter table storage.objects enable row level security;
create function storage.foldername(n text) returns text[] language sql as $$ select string_to_array(n, '/') $$;
create table realtime.messages (id int);
alter table realtime.messages enable row level security;
create function realtime.topic() returns text language sql as $$ select current_setting('test.topic', true) $$;
create publication supabase_realtime;
grant usage on schema public, auth, storage, realtime to anon, authenticated;
grant select, insert on realtime.messages to anon, authenticated;
grant select, insert, update, delete on storage.objects to authenticated;
alter default privileges in schema public grant all on tables to anon, authenticated;

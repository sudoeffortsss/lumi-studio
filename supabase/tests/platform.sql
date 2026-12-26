-- What Supabase sets up before the first migration runs: three roles, the sign-in
-- table, and storage. Just enough of it for the migrations and the tests here.
set client_min_messages = warning; -- or every `drop if exists` prints a line

do $$
declare
  who text;
begin
  foreach who in array array['anon', 'authenticated', 'service_role'] loop
    if not exists (select from pg_roles where rolname = who) then
      execute format('create role %I nologin', who);
    end if;
  end loop;
  alter role service_role bypassrls;
end $$;

grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public
  grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public
  grant all on functions to anon, authenticated, service_role;

create schema auth;
grant usage on schema auth to public;
create table auth.users (id uuid primary key default gen_random_uuid(), email text);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

create schema storage;
create table storage.objects (
  id        uuid primary key default gen_random_uuid(),
  bucket_id text,
  name      text,
  unique (bucket_id, name)
);
alter table storage.objects enable row level security;
grant usage on schema storage to anon, authenticated;
grant all on storage.objects to anon, authenticated;
create function storage.foldername(name text) returns text[] language sql immutable as $$
  select string_to_array(name, '/')
$$;

-- 2026-05-24: optional social handles.
--
-- A user can leave their handles in Settings ("Are you a creator?") to
-- be contacted about working together. The app does not show them.
--
-- Plain nullable text columns on users — the data is 1:1 with a user
-- and is wiped automatically when the account/users row is deleted.

alter table public.users
  add column if not exists instagram_handle text,
  add column if not exists tiktok_handle    text;

-- Partial index over the creator subset, so "list every user who
-- self-identified as a creator" stays a cheap index scan as the user
-- base grows.
create index if not exists users_creator_handle_idx
  on public.users (id)
  where instagram_handle is not null or tiktok_handle is not null;

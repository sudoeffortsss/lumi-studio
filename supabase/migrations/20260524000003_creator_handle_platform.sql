-- 2026-05-24: creator handle capture — single platform + handle pair.
--
-- The first cut (migration 20260524000002) gave the user a fixed
-- Instagram field and a fixed TikTok field. Replaced 2026-05-24
-- with a platform picker + one handle field: the user selects which
-- platform they create on, then enters one handle. The schema follows
-- — one (platform, handle) pair per user instead of two
-- platform-specific columns.
--
-- social_platform is one of 'instagram' / 'tiktok' / 'youtube',
-- validated server-side (no DB CHECK, so adding a platform later needs
-- no migration). social_handle is the handle, stored without the
-- leading '@'.
--
-- Safe whether or not 20260524000002 was already applied: migrations
-- run in order, so the instagram/tiktok columns either exist (created
-- by 000002) or not — `if exists` covers both. The index must be
-- dropped before its referenced columns.

drop index if exists public.users_creator_handle_idx;

alter table public.users
  drop column if exists instagram_handle,
  drop column if exists tiktok_handle;

alter table public.users
  add column if not exists social_platform text,
  add column if not exists social_handle   text;

-- Partial index over the creator subset, so "list every user who
-- self-identified as a creator" stays a cheap index scan.
create index if not exists users_creator_handle_idx
  on public.users (id)
  where social_handle is not null;

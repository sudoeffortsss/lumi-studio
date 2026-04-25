-- base_schema.sql
-- beauty_persona core tables. Carries the reusable shape from lumistudio-dev
-- (users / templates / products / generations / referral_codes) without
-- the Lumi-specific reading_history / era tables.

-- ──────────────────────────────────────────────────────────
-- extensions
-- gen_random_uuid() ships with Supabase by default (pgcrypto);
-- no CREATE EXTENSION needed.
-- ──────────────────────────────────────────────────────────

-- ──────────────────────────────────────────────────────────
-- users — one row per Supabase auth user. Auto-created by
-- api/main.py::ensure_user_exists on first authenticated call.
-- ──────────────────────────────────────────────────────────
create table if not exists public.users (
  id                      uuid primary key references auth.users(id) on delete cascade,
  display_name            text,
  free_credits            integer not null default 3,
  is_subscribed           boolean not null default false,
  subscription_end_date   timestamptz,
  redeemed_code           text,
  redeemed_at             timestamptz,
  created_at              timestamptz not null default now()
);

alter table public.users enable row level security;

create policy "users read own" on public.users
  for select using (auth.uid() = id);
create policy "users update own" on public.users
  for update using (auth.uid() = id);
-- inserts happen through the service role (ensure_user_exists), not client.

-- ──────────────────────────────────────────────────────────
-- templates — the prompt and the display data for each look.
-- ──────────────────────────────────────────────────────────
create table if not exists public.templates (
  id              text primary key,
  ai_prompt       text not null,
  display_name    text,
  category        text,
  image_url       text,
  product_tags    text[] default '{}',
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

alter table public.templates enable row level security;
create policy "templates public read" on public.templates for select using (true);

-- ──────────────────────────────────────────────────────────
-- products — Sephora catalog synced daily via admin_tools/sync_sephora.py.
-- ──────────────────────────────────────────────────────────
create table if not exists public.products (
  id              text primary key,
  name            text not null,
  brand           text,
  image_url       text,
  purchase_link   text,
  category_tag    text,
  synced_at       timestamptz not null default now()
);

create index if not exists products_category_idx
  on public.products(category_tag);

alter table public.products enable row level security;
create policy "products public read" on public.products for select using (true);

-- ──────────────────────────────────────────────────────────
-- generations — after-makeup images. Both template_id and archetype_id
-- are kept: template_id is the actual prompt source, archetype_id is the
-- UI identity that survives prompt swaps.
-- ──────────────────────────────────────────────────────────
create table if not exists public.generations (
  id                       uuid primary key default gen_random_uuid(),
  user_id                  uuid not null references public.users(id) on delete cascade,
  template_id              text references public.templates(id) on delete set null,
  archetype_id             text,
  original_image_path      text,
  result_image_path        text not null,
  is_favorite              boolean not null default false,
  created_at               timestamptz not null default now()
);

create index if not exists generations_user_idx
  on public.generations(user_id, created_at desc);

alter table public.generations enable row level security;
create policy "generations own rows" on public.generations
  for all using (auth.uid() = user_id);

-- ──────────────────────────────────────────────────────────
-- referral_codes — 6-char user-generated codes. Atomic usage tracked via
-- increment_usage() RPC below.
-- ──────────────────────────────────────────────────────────
create table if not exists public.referral_codes (
  id            uuid primary key default gen_random_uuid(),
  code          text not null unique,
  owner_id      uuid not null references public.users(id) on delete cascade,
  usage_count   integer not null default 0,
  max_uses      integer not null default 3,
  is_active     boolean not null default true,
  created_at    timestamptz not null default now()
);

alter table public.referral_codes enable row level security;
create policy "codes public read" on public.referral_codes for select using (true);
create policy "codes insert own" on public.referral_codes
  for insert with check (auth.uid() = owner_id);

create or replace function public.increment_usage(code_input text)
returns table (usage_count integer, max_uses integer, owner_id uuid)
language plpgsql
security definer
as $$
declare
  r public.referral_codes;
begin
  update public.referral_codes
    set usage_count = usage_count + 1
    where code = code_input
      and is_active = true
      and usage_count < max_uses
    returning * into r;

  if r.id is null then
    return;
  end if;

  return query
    select r.usage_count, r.max_uses, r.owner_id;
end;
$$;

-- ──────────────────────────────────────────────────────────
-- storage buckets — created at runtime by Supabase Dashboard UI.
-- Expected bucket names:
--   user_uploads  (private, authenticated-only)
--   generations   (private, signed-url access)
-- ──────────────────────────────────────────────────────────

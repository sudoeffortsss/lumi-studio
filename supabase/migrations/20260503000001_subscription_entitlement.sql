-- 20260503000001_subscription_entitlement.sql
-- Add trial state machine + usage cap tracking to public.users to back the
-- V1 entitlement gate (RevenueCat-driven subscription + 7d/10gen trial +
-- 150/100 monthly cap).
--
-- Background: pre-2026-05-03 the users table had `is_subscribed` +
-- `subscription_end_date` (V1 stub) and `free_credits` (the now-shelved
-- referral system). The new model overlays:
--
--   trial_started_at       — null until the user's first /api/generate
--                            call. Once set, trial counts down 7 days.
--   trial_generations_used — incremented each successful /api/generate
--                            during trial. Capped at 10.
--   subscription_period    — 'monthly' | 'yearly' | NULL. Drives the
--                            usage cap (150 vs 100 gens/period).
--   period_started_at      — when the current usage-cap window opened.
--                            Resets monthly via lazy check in
--                            EntitlementManager.can_generate().
--   period_generations     — counter for the current usage-cap window.
--                            Resets to 0 alongside period_started_at.
--
-- All columns nullable + IF NOT EXISTS so the migration is idempotent
-- and rerun-safe. The legacy free_credits + is_subscribed columns are
-- LEFT IN PLACE in case the app goes back to a free tier after launch.

alter table public.users
  add column if not exists trial_started_at        timestamptz,
  add column if not exists trial_generations_used  integer not null default 0,
  add column if not exists subscription_period     text,
  add column if not exists period_started_at       timestamptz,
  add column if not exists period_generations      integer not null default 0;

-- Sanity constraint: subscription_period must be one of the known V1
-- product cadences (or NULL when no active subscription). DROP-IF-EXISTS
-- pattern keeps reruns idempotent.
do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'users_subscription_period_check'
  ) then
    alter table public.users
      add constraint users_subscription_period_check
      check (subscription_period is null
             or subscription_period in ('monthly', 'yearly'));
  end if;
end $$;

-- Index for the webhook + entitlement check paths (both filter by id
-- already-PK-indexed; this is an analytics convenience for "active
-- subscribers by period" queries).
create index if not exists users_subscription_period_idx
  on public.users(subscription_period)
  where subscription_period is not null;

-- Remove unused referral redemption stamps from public.users.
-- V1 entitlements use trial_generations_used + is_subscribed, not these columns.
-- Re-introduce later via a new migration if a referral product ships again.

alter table public.users
  drop column if exists redeemed_code;

alter table public.users
  drop column if exists redeemed_at;

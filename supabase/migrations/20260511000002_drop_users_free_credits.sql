-- Remove legacy free_credits; entitlements use trial_generations_used +
-- subscription fields only.

alter table public.users
  drop column if exists free_credits;

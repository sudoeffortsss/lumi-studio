-- user_profile.sql
-- Onboarding profile data: display name is already in the base schema;
-- add the selfie path so /api/generate can reuse the onboarding selfie
-- instead of re-picking on every quiz.

alter table public.users
  add column if not exists onboarding_selfie_path text;

-- Retry of the free_credits drop. The 20260511000002 migration was
-- registered in schema_migrations but its ALTER TABLE never executed
-- (the column still exists). Easier to ship a new migration than to
-- manipulate schema_migrations.schema_migrations directly.
--
-- Entitlements are driven by trial_generations_used + subscription
-- state; free_credits is dead column we keep accidentally re-creating
-- on fresh user inserts because the original base_schema.sql still
-- has it with default 3. Drop it idempotently.

alter table public.users
  drop column if exists free_credits;

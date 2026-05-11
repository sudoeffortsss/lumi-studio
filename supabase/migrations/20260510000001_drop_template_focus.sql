-- 20260510000001_drop_template_focus.sql
-- Retire templates.focus.
--
-- Background: focus (per-anatomy descriptor list — "Lips: Deep Velvet
-- Burgundy" etc.) and application_steps (per-anatomy how-to copy) both
-- shipped on look_bundles.json from 2026-04-27 onward. Once the
-- FullLookScreen "How to Wear It" section preferred application_steps
-- (with focus as a fallback), focus stopped rendering — every one of the
-- 10 seeded looks has both, and the fallback branch is dead.
--
-- This migration drops the column. Callers cleaned up in the same
-- commit: api/main.py (/api/templates), api/admin_tools/publish_template.py,
-- scripts/seed_supabase.py, and the Flutter LookBundle model.
--
-- archetype_bundles.focus is UNRELATED (archetype-level identity copy)
-- and intentionally left untouched.

alter table public.templates
  drop column if exists focus;

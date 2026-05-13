-- 20260512000003_drop_archetype_bundle_legacy.sql
-- Drop 5 dead columns from archetype_bundles after grep-confirmed
-- review of widget consumers (lib/app/) + API code (api/main.py):
--
--   schema_version  — ArchetypeBundle.schemaVersion in Dart is a
--                     static const literal; fromJson/toJson never
--                     serialized this column. API never returned
--                     it (the response envelope has its own
--                     schemaVersion at the top level).
--   focus           — Dart fromJson reads it into List<FocusRow>,
--                     but grep `bundle.focus` returns 0 hits in
--                     lib/app/ widget code. LookBundle has its own
--                     focus that DOES render (FullLookScreen
--                     "How to Wear It"). The archetype-level focus
--                     is an orphan.
--   picks           — Same as focus. LookBundle.picks renders;
--                     ArchetypeBundle.picks is the orphan.
--   template_id     — Legacy 1:1 mapping. primary_template_id
--                     replaces it (γ cardinality: 1-to-2 allowed).
--                     Migration 20260427000001_template_curation.sql
--                     already flagged this for cleanup: "later
--                     cleanup migration can drop template_id once
--                     no caller depends on it." This is that
--                     migration.
--   image_prompt    — Inline Gemini prompt fallback for when
--                     primary_template_id is null. With all 8
--                     archetypes carrying primary_template_id, this
--                     code path is unreachable in production.
--
-- Companion changes in the same commit:
--   - api/main.py: /api/archetype-bundles drops focus/picks/
--     imagePrompt/templateId from response. /api/generate's archetype
--     fallback simplifies to just primary_template_id.
--   - api/schemas/response.py: ArchetypeBundle trimmed; FocusRow +
--     Pick pydantic classes removed.
--   - lib/app/models/archetype_bundle.dart: trimmed to id/title/
--     subtitle/aboutYou only; FocusRow + Pick Dart classes removed.
--   - scripts/seed_supabase.py: load_bundles() emits only the
--     surviving columns.
--
-- assets/archetype_bundles.json + tools/archetypes/lib/export.py are
-- intentionally left untouched. The extra keys in the JSON asset are
-- silently ignored by the trimmed Dart fromJson; the exporter still
-- emits them but downstream consumers no longer read them. A future
-- tech-debt sprint can clean those if desired.

alter table public.archetype_bundles
  drop column if exists schema_version,
  drop column if exists focus,
  drop column if exists picks,
  drop column if exists template_id,
  drop column if exists image_prompt;

-- 20260512000002_archetype_template_i18n.sql
-- Add Spanish-localized text columns to archetype_bundles + templates
-- for the V1.1 LATAM bilingual launch.
--
-- Architecture (decided 2026-05-12 after Sephora Mexico practice review):
--   * EN columns remain source-of-truth — they always hold valid content.
--   * Every user-facing EN column gets a sibling `*_es` column.
--   * `*_es` is NULL by default. NULL is the explicit "not yet translated,
--     fall back to EN" signal. The API resolves the right version via
--     COALESCE(*_es, *) when Accept-Language requests es.
--   * `picks` (the Sephora product list) is intentionally NOT localized —
--     industry standard (Sephora Mexico, Glossier Mexico, Fenty Beauty MX
--     all do this): brand name + product line + shade name stay English
--     because they're trademarks the user already recognizes. Only the
--     surrounding marketing copy / type descriptors get translated, and
--     those live in archetype_bundles.subtitle / template.tagline / etc.
--     which DO get *_es columns.
--   * `image_prompt`, `ai_prompt`, `image_url` are NOT localized —
--     internal Gemini prompts / asset references, never shown to users.
--
-- JSONB localization shape:
--   focus_es / palette_es / application_steps_es each hold a COMPLETE
--   independent copy of the same array shape as their EN sibling, with
--   the user-facing strings translated. Editors should NOT try to merge
--   on sub-keys — just write the full Spanish array. Icon slugs
--   (focus.icon: "lips" / "brows" / etc) and hex codes (palette.hex)
--   stay identical; only label/detail/name fields differ between EN
--   and ES versions.
--
-- Idempotency: `ADD COLUMN IF NOT EXISTS` on every line so this
-- migration is rerun-safe.

-- ──────────────────────────────────────────────────────────
-- archetype_bundles — 3 ES columns mirroring title / subtitle /
-- about_you. focus / picks / image_prompt were dead columns and
-- get DROPPED in the companion migration
-- 20260512000003_drop_archetype_bundle_legacy.sql — no ES
-- counterpart needed for dead fields.
-- ──────────────────────────────────────────────────────────
alter table public.archetype_bundles
  add column if not exists title_es      text,
  add column if not exists subtitle_es   text,
  add column if not exists about_you_es  text;

comment on column public.archetype_bundles.title_es is
  'Spanish translation of title. NULL = fall back to EN via COALESCE.';
comment on column public.archetype_bundles.subtitle_es is
  'Spanish translation of subtitle. NULL = fall back to EN via COALESCE.';
comment on column public.archetype_bundles.about_you_es is
  'Spanish translation of about_you paragraph. NULL = fall back to EN.';

-- ──────────────────────────────────────────────────────────
-- templates — 4 ES columns mirroring title / tagline / palette /
-- application_steps. picks + ai_prompt + image_url intentionally
-- omitted.
-- ──────────────────────────────────────────────────────────
alter table public.templates
  add column if not exists title_es              text,
  add column if not exists tagline_es            text,
  add column if not exists palette_es            jsonb,
  add column if not exists application_steps_es  jsonb;

comment on column public.templates.title_es is
  'Spanish translation of curated title. NULL = fall back to EN.';
comment on column public.templates.tagline_es is
  'Spanish translation of one-line tagline. NULL = fall back to EN.';
comment on column public.templates.palette_es is
  'Spanish version of palette jsonb (list<{hex,name}>). Full array; hex codes stay identical, only the color `name` strings (e.g. "Velvet Rose" → "Rosa Terciopelo") are translated. NULL = fall back to EN.';
comment on column public.templates.application_steps_es is
  'Spanish version of application_steps jsonb. Full "How to Wear It" content translated. NULL = fall back to EN.';

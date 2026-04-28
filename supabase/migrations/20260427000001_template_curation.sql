-- 20260427000001_template_curation.sql
-- Move per-template curation onto the templates table; carve the γ
-- (archetype ↔ template) relationship into explicit FK columns.
--
-- Background: pre-2026-04-27 the schema looked like
--   templates           — ai_prompt, image_url, no curation
--   archetype_bundles   — title/subtitle/aboutYou + focus/picks +
--                         template_id (1:1, archetype → template)
-- and the curation (palette / focus / picks / title / tagline) for the
-- 10 V1 looks lived only client-side in `assets/look_bundles.json`.
-- That JSON also encoded the γ relationship (which 2 archetypes own
-- 2 templates each) via {archetype_id, is_primary} per look-row.
--
-- This migration moves curation to the canonical place (the templates
-- table — one row per renderable look) and surfaces γ as DB columns:
--
--   templates           ⊕ archetype_id  (which archetype this template
--                                        represents; nullable for future
--                                        floating wildcards)
--                       ⊕ title         (curated title; distinct from
--                                        display_name which was V1 export)
--                       ⊕ tagline       (one-line poetic subtitle)
--                       ⊕ palette       (jsonb list<{hex,name}>)
--                       ⊕ focus         (jsonb list<{icon,label,detail}>)
--                       ⊕ picks         (jsonb list<ProductPick>)
--
--   archetype_bundles   ⊕ primary_template_id (γ: when the archetype owns
--                                              2 templates, this is the
--                                              canonical one ResultScreen
--                                              jumps to; the secondary
--                                              shows up only via Gallery)
--
-- The legacy `archetype_bundles.template_id` column is left in place —
-- the seed script will populate primary_template_id with the same value
-- so backend code can switch reads when ready, and a later cleanup
-- migration can drop template_id once no caller depends on it.
--
-- All column adds are nullable + IF NOT EXISTS so the migration is
-- idempotent and rerun-safe.

-- ──────────────────────────────────────────────────────────
-- templates — add curation columns + archetype FK.
-- ──────────────────────────────────────────────────────────
alter table public.templates
  add column if not exists archetype_id text
    references public.archetype_bundles(id) on delete set null,
  add column if not exists title    text,
  add column if not exists tagline  text,
  add column if not exists palette  jsonb not null default '[]'::jsonb,
  add column if not exists focus    jsonb not null default '[]'::jsonb,
  add column if not exists picks    jsonb not null default '[]'::jsonb;

create index if not exists templates_archetype_idx
  on public.templates(archetype_id);

-- ──────────────────────────────────────────────────────────
-- archetype_bundles — add explicit primary_template_id for γ.
-- Pre-2026-04-27 archetype_bundles.template_id served the same purpose
-- under a misleading name (it WAS the primary in 1:1 mappings, but γ
-- now allows 1-to-many with one canonical pick). Keep both columns
-- during the transition.
-- ──────────────────────────────────────────────────────────
alter table public.archetype_bundles
  add column if not exists primary_template_id text
    references public.templates(id) on delete set null;

-- Backfill primary_template_id from the legacy template_id so existing
-- /api/generate calls keep resolving to a prompt while clients are
-- still updating. Idempotent: only writes when primary is null.
update public.archetype_bundles
   set primary_template_id = template_id
 where primary_template_id is null
   and template_id is not null;

create index if not exists archetype_bundles_primary_template_idx
  on public.archetype_bundles(primary_template_id);

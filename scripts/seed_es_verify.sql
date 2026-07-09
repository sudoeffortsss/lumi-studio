-- seed_es_verify.sql
-- Run AFTER any ES seed (seed_es_content.sql / seed_es_application_steps.sql /
-- seed_es_templates_batch2.sql) in Supabase Dashboard → SQL Editor.
-- Count-agnostic: verifies EVERY live row is fully translated, so it stays
-- valid as new templates are published (a new template must ship with its
-- ES fields or show up in the MISSING blocks here).
--
-- Expected output:
--   Block 1: all archetype rows (currently 8), all 3 _es columns non-null
--   Block 2: all template rows (currently 32), title/tagline/steps _es
--            non-null with exactly 4 steps
--   Block 3: MISSING counts — every metric must be 0.
--
-- If a MISSING block returns > 0, some rows lack Spanish: find them with
-- the Block 1/2 queries (drop the WHERE) and re-run the relevant seed.
--
-- NOT checked, by design (see seed_es_content.sql header):
--   templates.palette_es  — V1.2 backlog; anatomy slot names are translated
--                           at render time via ARB (_localizedAnatomyLabel)
--   picks (both tables)   — trademarks stay English (Sephora MX practice)


-- ===================================================================
-- Block 1 — archetype_bundles preview (all rows fully translated)
-- ===================================================================
SELECT
  id,
  title_es,
  subtitle_es,
  LEFT(about_you_es, 50) || '…' AS about_you_es_preview
FROM public.archetype_bundles
WHERE title_es IS NOT NULL
ORDER BY id;


-- ===================================================================
-- Block 2 — templates preview (all rows fully translated)
-- ===================================================================
SELECT
  id,
  title_es,
  tagline_es,
  jsonb_array_length(application_steps_es) AS steps_es_count
FROM public.templates
WHERE title_es IS NOT NULL
ORDER BY id;


-- ===================================================================
-- Block 3 — MISSING counts (every metric must be 0)
-- ===================================================================
SELECT 'archetypes_MISSING_es' AS metric,
       COUNT(*) AS value
  FROM public.archetype_bundles
 WHERE title_es IS NULL
    OR btrim(title_es) = ''
    OR subtitle_es IS NULL
    OR btrim(subtitle_es) = ''
    OR about_you_es IS NULL
    OR btrim(about_you_es) = ''

UNION ALL

SELECT 'templates_MISSING_text_es',
       COUNT(*)
  FROM public.templates
 WHERE title_es IS NULL
    OR btrim(title_es) = ''
    OR tagline_es IS NULL
    OR btrim(tagline_es) = ''

UNION ALL

SELECT 'templates_MISSING_steps_es',
       COUNT(*)
  FROM public.templates
 WHERE application_steps_es IS NULL
    OR jsonb_array_length(application_steps_es) <> 4

UNION ALL

-- label keys inside steps must stay English (code-side lookup keys);
-- a translated label would break icon mapping + palette anchors.
SELECT 'templates_steps_es_BAD_LABELS',
       COUNT(*)
  FROM public.templates
 WHERE application_steps_es IS NOT NULL
   AND (
     SELECT array_agg(s->>'label' ORDER BY ord)
       FROM jsonb_array_elements(application_steps_es)
            WITH ORDINALITY AS t(s, ord)
   ) <> ARRAY['Lips', 'Eyes', 'Cheeks', 'Brows'];

-- seed_es_verify.sql
-- Run AFTER seed_es_content.sql in Supabase Dashboard → SQL Editor.
-- Confirms all 8 archetype rows + 10 template rows have non-null _es fields.
--
-- Expected output:
--   Block 1: 8 rows, all 3 _es columns non-null, archetype IDs psr_*
--   Block 2: 10 rows, both _es columns non-null, template IDs prefixed
--            editorial_/effortless_/luxe_
--   Block 3: row counts (8 / 10 / 0 / 0) — last two are MISSING checks,
--            should both be 0.
--
-- If any block returns 0 rows where rows expected, or the MISSING blocks
-- return > 0 rows, the seed didn't fully apply. Re-run seed_es_content.sql.


-- ===================================================================
-- Block 1 — archetype_bundles preview (should return 8 rows)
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
-- Block 2 — templates preview (should return 10 rows)
-- ===================================================================
SELECT
  id,
  title_es,
  tagline_es
FROM public.templates
WHERE title_es IS NOT NULL
ORDER BY id;


-- ===================================================================
-- Block 3 — coverage counts (expect 8 / 10 / 0 / 0)
-- ===================================================================
SELECT 'archetypes_with_es' AS metric,
       COUNT(*) AS value
  FROM public.archetype_bundles
 WHERE title_es IS NOT NULL
   AND subtitle_es IS NOT NULL
   AND about_you_es IS NOT NULL

UNION ALL

SELECT 'templates_with_es',
       COUNT(*)
  FROM public.templates
 WHERE title_es IS NOT NULL
   AND tagline_es IS NOT NULL

UNION ALL

SELECT 'archetypes_MISSING_es',
       COUNT(*)
  FROM public.archetype_bundles
 WHERE title_es IS NULL
    OR subtitle_es IS NULL
    OR about_you_es IS NULL

UNION ALL

SELECT 'templates_MISSING_es',
       COUNT(*)
  FROM public.templates
 WHERE title_es IS NULL
    OR tagline_es IS NULL;

-- seed_es_content.sql
-- Spanish content for the 8 archetype_bundles + 10 templates.
-- Run via: psql or paste into Supabase Dashboard → SQL Editor.
-- Idempotent: UPDATE statements with explicit id matches.
--
-- Coverage (Channel B / C-4, 2026-05-12 first pass):
--   archetype_bundles:  title_es, subtitle_es, about_you_es        (24 strings)
--   templates:          title_es, tagline_es                       (20 strings)
--
-- DELIBERATELY NOT translated this pass:
--   templates.palette_es              — anatomy slots ("Brows"/"Eyes"/...)
--                                       stay English; doubling as code-side
--                                       anchor keys in full_look_screen.dart.
--                                       V1.2 backlog: render-time mapping
--                                       so palette.name can vary by locale.
--   templates.application_steps_es    — per-anatomy how-to copy. Higher-effort
--                                       (longer body text, 4 rows per template,
--                                       per-anatomy). V1.2 — manual translation
--                                       OR auto-generate via the
--                                       publish_template.py pipeline (C-5 stretch).
--   archetype_bundles.focus_es        — column was already dropped in cleanup
--                                       migration 20260512000003 (focus on
--                                       archetype_bundles was dead code).
--   picks (both tables)               — per Sephora MX practice: brand + product
--                                       line + shade name stay English (trademarks).
--                                       UI-side product type descriptors are
--                                       in ARB (Channel A).
--
-- Translation style: LATAM neutral Spanish, casual tú form, beauty-vernacular
-- loanwords kept where industry-standard (champagne, rouge, noir, glow, vibe).
-- First draft, native review for the longer about_you paragraphs
-- recommended before LATAM users see it in production.


-- ===================================================================
-- archetype_bundles — Spanish title / subtitle / about_you
-- ===================================================================

UPDATE public.archetype_bundles SET
  title_es     = 'Clásica Editorial',
  subtitle_es  = 'El statement preciso, los bordes pulidos',
  about_you_es = 'Lideras con una declaración clara, trazada con líneas nítidas y pulida hasta el acabado. Labios rojos clásicos fríos, ojos castaño taupe-rosa refinados, piel satinada esculpida. Cada elemento considerado, nada accidental.'
WHERE id = 'psr_hlh';

UPDATE public.archetype_bundles SET
  title_es     = 'Lujo Silencioso',
  subtitle_es  = 'Pulido contenido, intelecto agudo',
  about_you_es = 'Tu belleza susurra. Contenida, aguda y meticulosamente pulida. Labios nude esculpidos, ojos castaño taupe-bronce rosado, piel satinada pulida. Nada estridente, nada casual. Silenciosamente cara por diseño.'
WHERE id = 'psr_llh';

UPDATE public.archetype_bundles SET
  title_es     = 'Romántica Pulida',
  subtitle_es  = 'Enfoque suave, calladamente luminosa',
  about_you_es = 'Brillas en belleza con enfoque suave, fresca y deliberadamente pulida. Ojos rosa frío en capas, labios rosa-nude rosado, piel luminosa pulida. Romántica sin ser estridente, refinada sin ser severa.'
WHERE id = 'psr_lhh';

UPDATE public.archetype_bundles SET
  title_es     = 'Heredera Radiante',
  subtitle_es  = 'Glow dewy de personaje principal',
  about_you_es = 'Llevas el glow de personaje principal. Visible, suave y completamente pulido. Ojos con brillo champagne-dorado, labios nude cálidos brillantes, eyeliner elevado nítido, piel luminosa satín-glow. Toda la sala sabe que estás aquí.'
WHERE id = 'psr_hhh';

UPDATE public.archetype_bundles SET
  title_es     = 'Ingenua Suave',
  subtitle_es  = 'Difuminada, sin forzar, gentil',
  about_you_es = 'Eres más tú misma en belleza gentil, suave y sin forzar. Labios rosa rubor natural, cejas suaves orgánicas, ojos en tonos pétalo, piel satinada respirable. Nada afilado, nada actuado. Solo una facilidad romántica.'
WHERE id = 'psr_lhl';

UPDATE public.archetype_bundles SET
  title_es     = 'Purista Fría',
  subtitle_es  = 'Oxígeno limpio, neutros apenas presentes',
  about_you_es = 'Te inclinas hacia la belleza que se aparta del camino. Contenida, fría y deliberadamente sin alboroto. Piel satín-seda oxigenada, pestañas elevadas limpias, tonos neutros de té con leche. Mínima a propósito, no por defecto.'
WHERE id = 'psr_lll';

UPDATE public.archetype_bundles SET
  title_es     = 'Rebelde Gráfica',
  subtitle_es  = 'Audaz, afilada, rompe-reglas',
  about_you_es = 'Tu belleza es audaz, afilada y rompe-reglas. Una línea gráfica en el ojo, un labio saturado, un acento asimétrico. Prefieres verte impactante a verte pulida. Las reglas son un punto de partida.'
WHERE id = 'psr_hll';

UPDATE public.archetype_bundles SET
  title_es     = 'It-Girl Dorada',
  subtitle_es  = 'Calentita al sol, juguetona, casual',
  about_you_es = 'Irradias calidez juguetona. Visible, suave y casualmente despeinada. Piel satín-seda fresca, rubor melocotón-albaricoque calentado por el sol, pequeñas pecas, pestañas limpias elevadas. Suficientemente audaz para notarse, suficientemente gentil para sentirse sin pose.'
WHERE id = 'psr_hhl';


-- ===================================================================
-- templates — Spanish title / tagline
-- ===================================================================
-- Naming style:
--   Loanwords kept (Champagne, Rosé, Noir, Rouge) — already used as-is
--   in LATAM beauty vernacular and on Sephora Mexico product pages.
--   Spanish-friendly words translated (Burgundy → Borgoña, Petal → Pétalo).
--   "Gilda" is a proper noun reference (film/character), kept verbatim.

UPDATE public.templates SET
  title_es   = 'Borgoña',
  tagline_es = 'Borgoña terciopelo, humo estructurado.'
WHERE id = 'editorial_burgundy_v1';

UPDATE public.templates SET
  title_es   = 'Champagne',
  tagline_es = 'Brillo champagne, glow de personaje principal.'
WHERE id = 'editorial_champagne_v1';

UPDATE public.templates SET
  title_es   = 'Gilda',
  tagline_es = 'Oro fundido se encuentra con labio negro.'
WHERE id = 'editorial_gilda_v1';

UPDATE public.templates SET
  title_es   = 'Rosé',
  tagline_es = 'Rosado, fresco, rosa frío pulido.'
WHERE id = 'editorial_rose_v1';

UPDATE public.templates SET
  title_es   = 'Rubor',
  tagline_es = 'Melocotón calentado al sol, pecoso y fácil.'
WHERE id = 'effortless_flush_v1';

UPDATE public.templates SET
  title_es   = 'Pétalo',
  tagline_es = 'Suave como pétalo, sin forzar, romántico.'
WHERE id = 'effortless_petal_v1';

UPDATE public.templates SET
  title_es   = 'Pura',
  tagline_es = 'Piel oxigenada, mínimo té con leche.'
WHERE id = 'effortless_pure_v1';

UPDATE public.templates SET
  title_es   = 'Desnuda',
  tagline_es = 'Nude esculpido, silenciosamente cara.'
WHERE id = 'luxe_bare_v1';

UPDATE public.templates SET
  title_es   = 'Noir',
  tagline_es = 'Sirena ciruela-noir, afilada y sin remordimientos.'
WHERE id = 'luxe_noir_v1';

UPDATE public.templates SET
  title_es   = 'Rouge',
  tagline_es = 'Rojo frío, el statement atemporal.'
WHERE id = 'luxe_rouge_v1';


-- ===================================================================
-- Verification — run after the UPDATEs above to confirm coverage.
-- ===================================================================
-- Should return 8 archetype rows with all three *_es fields non-null:
--
--   SELECT id, title_es, subtitle_es, LEFT(about_you_es, 40) || '…' AS about_you_es_preview
--     FROM archetype_bundles
--    WHERE title_es IS NOT NULL
--    ORDER BY id;
--
-- Should return 10 template rows with title_es + tagline_es non-null:
--
--   SELECT id, title_es, tagline_es
--     FROM templates
--    WHERE title_es IS NOT NULL
--    ORDER BY id;
--
-- Any row in either table where *_es is still NULL means it wasn't covered
-- here — those will fall back to EN content (which is the contract).

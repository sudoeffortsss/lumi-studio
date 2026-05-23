-- seed_es_application_steps.sql
-- Spanish translation of the application_steps long-form how-to text
-- for all 10 templates (4 anatomy steps each = 40 instructions).
-- Run via: Supabase Dashboard → SQL Editor.
-- Idempotent: UPDATE statements with explicit id matches.
--
-- ARCHITECTURE NOTE (read before changing this file):
--   The `label` field is INTENTIONALLY kept in English ('Lips' /
--   'Eyes' / 'Cheeks' / 'Brows') even in the ES JSONB. Reasons:
--     1. _anatomyIcon() in full_look_screen.dart looks up by
--        lowercased English label. Translating label here would
--        orphan the icon mapping and fall back to a generic icon.
--     2. _anatomyAnchors map keys on the English form. Palette dot
--        taps look up sections by these keys.
--     3. _localizedAnatomyLabel(context, key) helper handles the
--        DISPLAY translation at render time. The English label
--        survives as the canonical lookup key end-to-end.
--   Only the `instruction` field is translated — that's the long
--   user-facing how-to text the user actually reads.
--
-- ICON FIELD: kept identical to the EN version per-template. Each
-- template hand-picks an icon that fits its specific instruction
-- (brush/palette/heart/architecture/drop/sparkle/sculpt/feather/
-- blur/line/sun) — these are decorative semantic glyphs, not user-
-- facing text, no translation needed.
--
-- TRANSLATION STYLE: LATAM neutral Spanish, casual tú form, beauty-
-- vernacular loanwords kept where industry-standard (champagne,
-- noir, taupe, glow, gloss, gel, statement).
--
-- First draft, native review by a LATAM Spanish speaker
-- (Fiverr/Upwork, ~$50-100) recommended before high-traffic launch.


-- ===================================================================
-- editorial_burgundy_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "brush", "label": "Lips", "instruction": "Delinea primero la forma natural, luego presiona el borgoña desde el centro hacia afuera y limpia el borde con un pincel pequeño."},
  {"icon": "palette", "label": "Eyes", "instruction": "Empaca sombra vino en el párpado móvil, profundiza solo el tercio externo y mantén el ahumado elevado en vez de redondeado."},
  {"icon": "heart", "label": "Cheeks", "instruction": "Aplica un rubor berry apagado en lo alto de los pómulos y difumina hacia las sienes para que acompañe al labio, no compita con él."},
  {"icon": "architecture", "label": "Brows", "instruction": "Rellena los huecos con trazos tipo pelo, luego define ligeramente la cola para equilibrar el labio fuerte y el ojo ahumado."}
]'::jsonb
WHERE id = 'editorial_burgundy_v1';


-- ===================================================================
-- editorial_champagne_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "drop", "label": "Lips", "instruction": "Usa un delineador nude cálido con suavidad, luego aplica gloss principalmente al centro para que la boca se vea voluminosa pero no pesada."},
  {"icon": "sparkle", "label": "Eyes", "instruction": "Da toques de brillo champagne en el párpado móvil con la yema del dedo, luego traza una línea negra fina como ala que atraviese el brillo."},
  {"icon": "heart", "label": "Cheeks", "instruction": "Coloca rubor melocotón alto y ligero, luego agrega iluminador satinado solo en la parte alta del pómulo para un glow limpio."},
  {"icon": "brush", "label": "Brows", "instruction": "Cepilla las cejas hacia arriba y define ligeramente la parte inferior para que el ojo brillante mantenga un marco pulido."}
]'::jsonb
WHERE id = 'editorial_champagne_v1';


-- ===================================================================
-- editorial_gilda_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "brush", "label": "Lips", "instruction": "Delinea con cuidado, rellena con el tono ennegrecido en capas finas y presiona el brillo metálico solo cuando la forma esté limpia."},
  {"icon": "sparkle", "label": "Eyes", "instruction": "Coloca el dorado primero en el centro del párpado, enmárcalo con delineador negro y ahumado externo, y mantén la esquina interna ajustada."},
  {"icon": "sculpt", "label": "Cheeks", "instruction": "Esculpe debajo del pómulo, luego da toques de iluminador dorado en la parte alta para que el rostro se vea esculpido y reflectante."},
  {"icon": "feather", "label": "Brows", "instruction": "Peina las cejas hacia arriba, rellena solo los huecos visibles y mantén el frente ligero para que el ojo negro-dorado se mantenga afilado."}
]'::jsonb
WHERE id = 'editorial_gilda_v1';


-- ===================================================================
-- editorial_rose_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "drop", "label": "Lips", "instruction": "Aplica un nude rosado en un velo fino, suaviza el contorno con la yema del dedo y luego agrega una segunda capa al centro."},
  {"icon": "palette", "label": "Eyes", "instruction": "Difumina un rosa frío bajo en el párpado, ilumina la esquina interna y reserva el rosa más profundo solo para el borde externo."},
  {"icon": "heart", "label": "Cheeks", "instruction": "Difumina rubor rosa frío sobre las mejillas y hacia arriba para que se vea fresco y de muñeca sin verse parchado."},
  {"icon": "feather", "label": "Brows", "instruction": "Usa trazos suaves en la cola y cepilla el frente con ligereza para que la ceja enmarque el rosa sin verse dura."}
]'::jsonb
WHERE id = 'editorial_rose_v1';


-- ===================================================================
-- effortless_flush_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "drop", "label": "Lips", "instruction": "Da toques de bálsamo melocotón en el centro de los labios y difumina hacia afuera para que el color se vea cálido, saludable y natural."},
  {"icon": "line", "label": "Eyes", "instruction": "Evita sombras pesadas. Riza bien las pestañas, delinea la raíz si lo necesitas y mantén la máscara separada y elevada."},
  {"icon": "sun", "label": "Cheeks", "instruction": "Difumina rubor albaricoque amplio en las mejillas y un toque sobre el puente nasal para un rubor calentado al sol creíble."},
  {"icon": "feather", "label": "Brows", "instruction": "Cepilla las cejas en su dirección natural y agrega solo trazos pequeños donde la forma se vea irregular."}
]'::jsonb
WHERE id = 'effortless_flush_v1';


-- ===================================================================
-- effortless_petal_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "blur", "label": "Lips", "instruction": "Presiona un tinte rosa frío sobre labios desnudos y luego difumina el borde para que se vea como color natural sonrojado."},
  {"icon": "palette", "label": "Eyes", "instruction": "Difumina un lavado pétalo cerca de la línea de pestañas y mantén el pliegue bajo, suave y apenas visible."},
  {"icon": "heart", "label": "Cheeks", "instruction": "Da toques de rubor primero en las mejillas y luego difumínalo hacia arriba hasta que se funda en un acabado satinado."},
  {"icon": "feather", "label": "Brows", "instruction": "Sigue el crecimiento real de la ceja con trazos finos y evita forzar todos los pelos hacia arriba."}
]'::jsonb
WHERE id = 'effortless_petal_v1';


-- ===================================================================
-- effortless_pure_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "drop", "label": "Lips", "instruction": "Aplica un tinte té con leche una sola vez, da unos toques con papel para quitar exceso y agrega un poco de bálsamo para que el labio se vea limpio en vez de maquillado."},
  {"icon": "line", "label": "Eyes", "instruction": "Riza las pestañas, aplica máscara desde la raíz hasta la punta y reserva cualquier sombra taupe como un pequeño levantamiento en la línea de pestañas externa."},
  {"icon": "heart", "label": "Cheeks", "instruction": "Usa un rubor nude translúcido alto en la mejilla y difumina hasta que el borde desaparezca en la base."},
  {"icon": "feather", "label": "Brows", "instruction": "Fija las cejas con gel transparente y rellena solo los puntos faltantes para que el acabado se mantenga limpio y oxigenado."}
]'::jsonb
WHERE id = 'effortless_pure_v1';


-- ===================================================================
-- luxe_bare_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "brush", "label": "Lips", "instruction": "Forma el labio con lápiz nude, rellena con color satinado y suaviza el borde para que se vea esculpido pero caro."},
  {"icon": "palette", "label": "Eyes", "instruction": "Aplica rosa-marrón en el párpado, profundiza el tercio externo y mantén el delineador ajustado para una estructura discreta."},
  {"icon": "heart", "label": "Cheeks", "instruction": "Coloca rubor rosa alto y hacia las sienes, luego agrega un pequeño iluminador satinado en el pómulo."},
  {"icon": "feather", "label": "Brows", "instruction": "Dibuja trazos finos en el arco y la cola, luego cepilla para que la ceja se vea pluma, no rellena."}
]'::jsonb
WHERE id = 'luxe_bare_v1';


-- ===================================================================
-- luxe_noir_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "brush", "label": "Lips", "instruction": "Mantén el labio apagado. Delinea con suavidad, rellena con nude-rosa y da un toque con papel para que el ojo siga siendo el foco."},
  {"icon": "line", "label": "Eyes", "instruction": "Construye ahumado ciruela en la línea de pestañas y la esquina externa, luego extiende la forma hacia afuera en un ala sirena elevada."},
  {"icon": "sculpt", "label": "Cheeks", "instruction": "Usa un tono escultor rosa frío debajo del pómulo y difumina hacia arriba para acompañar al ojo noir."},
  {"icon": "feather", "label": "Brows", "instruction": "Cepilla las cejas hacia arriba y afuera, luego refuerza la cola lo suficiente para sostener la forma de ojo más oscura."}
]'::jsonb
WHERE id = 'luxe_noir_v1';


-- ===================================================================
-- luxe_rouge_v1
-- ===================================================================
UPDATE public.templates SET application_steps_es = '[
  {"icon": "brush", "label": "Lips", "instruction": "Aplica el rojo con pincel, perfecciona el arco de Cupido y limpia el borde externo para que el labio se vuelva el statement."},
  {"icon": "palette", "label": "Eyes", "instruction": "Mantén el ojo refinado. Taupe en el párpado, marrón suave en el tercio externo y un delineador nítido y elevado."},
  {"icon": "heart", "label": "Cheeks", "instruction": "Aplica rosa-melocotón apagado en lo alto de los pómulos y mantén el color pulido para que no pelee con el labio rojo."},
  {"icon": "architecture", "label": "Brows", "instruction": "Define la cola y el borde inferior de la ceja con trazos pequeños, luego cepilla para un marco clásico limpio."}
]'::jsonb
WHERE id = 'luxe_rouge_v1';


-- ===================================================================
-- Verification — run after the UPDATEs above. Expect 10 rows, all
-- with application_steps_es non-null and exactly 4 steps each.
-- ===================================================================
-- SELECT id, jsonb_array_length(application_steps_es) AS step_count
--   FROM templates
--  WHERE application_steps_es IS NOT NULL
--  ORDER BY id;
--
-- Should return:
--   editorial_burgundy_v1   | 4
--   editorial_champagne_v1  | 4
--   editorial_gilda_v1      | 4
--   editorial_rose_v1       | 4
--   effortless_flush_v1     | 4
--   effortless_petal_v1     | 4
--   effortless_pure_v1      | 4
--   luxe_bare_v1            | 4
--   luxe_noir_v1            | 4
--   luxe_rouge_v1           | 4

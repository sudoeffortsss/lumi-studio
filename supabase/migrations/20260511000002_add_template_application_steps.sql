-- 20260511000002_add_template_application_steps.sql
-- Add application_steps to templates.
--
-- The "How to Wear It" section on FullLookScreen renders per-anatomy
-- how-to copy (Brows/Eyes/Cheeks/Lips, plus instruction text). Until
-- now this data lived only in assets/look_bundles.json — the V1
-- asset-only data source. /api/templates already reads
-- row.get("application_steps") (see api/main.py), so once a remote
-- overlay ships and the client prefers DB data, this column is what
-- the read resolves against.
--
-- Shape mirrors palette / picks: a single jsonb array on the templates
-- row, not a separate child table — application_steps is template
-- curation that always lives and dies with the template (no cross-
-- template sharing, never queried independently). Same default ('[]')
-- so existing rows stay valid until backfilled.

alter table public.templates
  add column if not exists application_steps jsonb not null default '[]'::jsonb;

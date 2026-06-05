-- generations.thumb_preview — a tiny base64-encoded WebP (~100 bytes)
-- used by the Flutter client as an instant LQIP placeholder behind each
-- Wardrobe thumbnail.
--
-- Why: iOS clears Flutter's decoded-image cache whenever the app is
-- backgrounded under memory pressure (e.g. opening the in-app Sephora
-- browser). On return every Wardrobe thumbnail must re-decode from the
-- on-disk cache and briefly shows a cream placeholder (the "white
-- flash"). Storing a ~32px preview inline lets the client paint a
-- blurred-up stand-in instantly instead of cream.
--
-- Nullable + idempotent: legacy rows stay null (client falls back to the
-- cream placeholder) until backfilled by scripts/backfill_thumb_preview.py.
alter table public.generations
  add column if not exists thumb_preview text;

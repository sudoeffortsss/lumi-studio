-- Country dimension for per-market analytics/pricing (2026-07-08).
--
-- Populated server-side from the Accept-Language header the client
-- already sends on every API call (e.g. "es-SV" → country 'SV').
-- No GPS, no location permission, no user-facing prompt. locale_raw
-- keeps the first language tag verbatim because iOS often reports
-- region-less or region-generic tags (e.g. "es-419" = Latin America)
-- that still carry signal even when no ISO country can be derived.
-- Buyer-side ground truth (App Store storefront via RevenueCat) can
-- overwrite `country` later; treat locale-derived values as a prior.
alter table public.users
  add column if not exists country text,
  add column if not exists locale_raw text;

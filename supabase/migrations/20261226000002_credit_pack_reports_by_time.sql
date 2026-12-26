-- A report no longer names a transaction. RevenueCat has two APIs, a key works with
-- only one of them, and they do not promise the same id for the same purchase. So a
-- purchase is recognized by its product and by when the app opened Apple's sheet.
alter table public.credit_pack_reports drop column rc_transaction_id;
alter table public.credit_pack_reports add column bought_after timestamptz not null default now();

comment on column public.credit_pack_purchases.rc_transaction_id is
  'The App Store''s transaction id, which both APIs return. Rows from before 2026-12-26 have RevenueCat''s own.';

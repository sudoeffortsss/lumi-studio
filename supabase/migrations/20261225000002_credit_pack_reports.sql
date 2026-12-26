-- What the app says was bought, kept apart from what was really bought.
--
-- credit_pack_purchases is the ledger. A row there has added credits, and only a
-- purchase RevenueCat lists gets one. A row here adds nothing. While it has no
-- match in the ledger, the purchase is unconfirmed, and the backend asks
-- RevenueCat again. See docs/findings.md F12.
--
-- One row per user and product. The app chooses the transaction id, so with the
-- id in the key one person could fill the table.
create table public.credit_pack_reports (
  user_id           uuid        not null references public.users(id) on delete cascade,
  product_id        text        not null,
  rc_transaction_id text        not null,  -- empty when RevenueCat's SDK returned none
  reported_at       timestamptz not null default now(),
  primary key (user_id, product_id)
);

-- No policy on purpose. Only the backend's service role can read or write this.
alter table public.credit_pack_reports enable row level security;

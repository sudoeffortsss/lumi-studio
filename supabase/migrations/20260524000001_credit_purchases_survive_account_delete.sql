-- 2026-05-24: account deletion (Apple Guideline 5.1.1(v)) must NOT
-- cascade-delete the credit_pack_purchases ledger.
--
-- Background: credit_pack_purchases.rc_transaction_id is UNIQUE, and
-- that constraint is the idempotency guard. grant_user_credits()
-- inserts ON CONFLICT (rc_transaction_id) DO NOTHING — so a
-- RevenueCat consumable webhook replay (or a double-POST to
-- /api/credits/purchase) that carries an already-seen transaction id
-- hits the conflict and grants nothing.
--
-- The exploit this prevents: if DELETE /api/account cascade-deleted
-- those rows, a later replay of the same rc_transaction_id would find
-- no conflicting row, the INSERT would succeed, and grant_user_credits
-- would re-grant the full original pack. "Delete account, replay the
-- webhook, get free credits" — repeatable.
--
-- Fix: keep the ledger rows after the user is gone, anonymized.
--   - user_id becomes nullable
--   - the FK switches ON DELETE CASCADE -> ON DELETE SET NULL
-- After an account delete the row survives with user_id = NULL: it is
-- no longer PII (not joinable to any person), it is hidden from every
-- client by the existing RLS SELECT policy (auth.uid() = user_id is
-- never true for a NULL user_id), and it still UNIQUE-guards its
-- rc_transaction_id.
--
-- Credit consequence (intended, not a bug): unused PAYG credits do
-- NOT survive account deletion. Consumables are not Apple-restorable,
-- and the balance lived on the now-deleted users row. The client
-- delete-account dialog warns the user of this before they confirm.
--
-- Subscriptions are unaffected: they are not stored here. A user who
-- deletes their account and re-onboards can tap Restore — RevenueCat
-- re-validates the subscription against the Apple ID and the backend
-- sync rebuilds entitlement state on the fresh users row.

-- ────────────────────────────────────────────────────────────────────
-- Swap the FK. The constraint created inline by the original
-- `create table` (migration 20260515000001) is auto-named
-- credit_pack_purchases_user_id_fkey by Postgres convention — but the
-- DO block drops it by *column*, not by name, so a stale CASCADE FK
-- can never silently survive (that would re-open the exploit above).
-- ────────────────────────────────────────────────────────────────────

do $$
declare
  con_name text;
  user_id_attnum smallint;
begin
  select attnum into user_id_attnum
  from pg_attribute
  where attrelid = 'public.credit_pack_purchases'::regclass
    and attname = 'user_id';

  for con_name in
    select con.conname
    from pg_constraint con
    where con.conrelid = 'public.credit_pack_purchases'::regclass
      and con.contype = 'f'
      and con.conkey = array[user_id_attnum]
  loop
    execute format(
      'alter table public.credit_pack_purchases drop constraint %I',
      con_name
    );
  end loop;
end $$;

alter table public.credit_pack_purchases
  alter column user_id drop not null;

alter table public.credit_pack_purchases
  add constraint credit_pack_purchases_user_id_fkey
  foreign key (user_id) references public.users(id) on delete set null;

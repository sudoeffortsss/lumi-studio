-- 2026-05-16: Remove credit expiration concept entirely.
--
-- Background: V1.0.1 initial migration (20260515000001_credit_packs.sql)
-- added expiration fields as forward-compat scaffolding for a possible
-- V1.2 sweeper. Policy decision 2026-05-16: PAYG credit packs
-- do NOT expire — user paid real money, brand commits to keeping access.
-- The expiration fields were set to 36500-day (100-year) sentinels and
-- never wired into any business logic.
--
-- Dropping the columns:
--   - removes dead state from the schema
--   - eliminates 2 fields from every users row read
--   - removes the p_expires_at param from grant_user_credits RPC,
--     keeping the function signature minimal
--
-- Reversibility: if expiration is ever re-added (V1.2+), restore via
-- a forward migration that adds the column + a default sentinel for
-- existing rows + amends the RPC to accept the param again.

-- ────────────────────────────────────────────────────────────────────
-- Drop the index that references expires_at, then the column itself.
-- ────────────────────────────────────────────────────────────────────

drop index if exists public.credit_pack_purchases_user_expires_idx;

alter table public.credit_pack_purchases
  drop column if exists expires_at;

-- Re-add a slimmer index on user_id alone for the per-user lookup
-- (e.g., "show me this user's purchase history"). The expires_at
-- composite is gone with the column.
create index if not exists credit_pack_purchases_user_idx
  on public.credit_pack_purchases (user_id);

-- ────────────────────────────────────────────────────────────────────
-- Drop the cached oldest-expiry pointer on users.
-- ────────────────────────────────────────────────────────────────────

alter table public.users
  drop column if exists credits_oldest_expires_at;

-- ────────────────────────────────────────────────────────────────────
-- Recreate grant_user_credits without the p_expires_at parameter.
-- Function body is identical to the original except for the missing
-- expires_at insert column AND the missing oldest-expiry update on
-- the users row.
-- ────────────────────────────────────────────────────────────────────

drop function if exists public.grant_user_credits(
  uuid, text, text, int, text, text, timestamptz, timestamptz
);

create or replace function public.grant_user_credits(
  p_user_id            uuid,
  p_rc_transaction_id  text,
  p_product_id         text,
  p_credits            int,
  p_price_paid_local   text,
  p_store              text,
  p_purchased_at       timestamptz
) returns int
language plpgsql
security definer
as $$
declare
  v_inserted_rows int;
  v_new_balance   int;
begin
  insert into public.credit_pack_purchases (
    user_id, rc_transaction_id, product_id, credits_granted,
    price_paid_local, store, purchased_at
  ) values (
    p_user_id, p_rc_transaction_id, p_product_id, p_credits,
    p_price_paid_local, p_store, p_purchased_at
  )
  on conflict (rc_transaction_id) do nothing;

  get diagnostics v_inserted_rows = row_count;

  if v_inserted_rows > 0 then
    update public.users
    set credit_balance = credit_balance + p_credits
    where id = p_user_id
    returning credit_balance into v_new_balance;
  else
    -- Replay path: read current balance for response.
    select credit_balance into v_new_balance
    from public.users
    where id = p_user_id;
  end if;

  return coalesce(v_new_balance, 0);
end;
$$;

grant execute on function public.grant_user_credits(
  uuid, text, text, int, text, text, timestamptz
) to authenticated, service_role;

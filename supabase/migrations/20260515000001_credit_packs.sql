-- 2026-05-15: PAYG (Pay-As-You-Go) credit pack system (V1.0.1).
--
-- Adds:
--   1. users.credit_balance — cached balance (sum of unexpired
--      unconsumed credits). Read by entitlement_manager.can_generate
--      as a fallback after subscription daily/period caps.
--   2. users.credits_oldest_expires_at — earliest expiration of
--      currently-held credits, for UI "expires in N days" hint.
--      Maintained by grant_user_credits().
--   3. credit_pack_purchases — purchase ledger. UNIQUE on
--      rc_transaction_id provides idempotency for webhook replays
--      and double-POST safety.
--   4. grant_user_credits(...) — atomic insert + balance increment
--      in a single transaction. Idempotent via UNIQUE constraint.
--   5. consume_user_credit(...) — atomic balance decrement (CAS).
--      Returns TRUE iff balance was sufficient AND decremented.
--
-- Trigger model: client POSTs /api/credits/purchase OR RC webhook
-- fires; both paths call grant_user_credits (idempotent).
-- record_generation calls consume_user_credit on successful gens
-- when entitlement_manager chose 'credit' as the consumption bucket.
--
-- SKU values live in api/services/credit_manager.CREDIT_PACK_PRODUCTS
-- (Python-side, not DB) so pricing tuning doesn't require migration.

-- ────────────────────────────────────────────────────────────────────
-- Columns on users
-- ────────────────────────────────────────────────────────────────────

alter table public.users
  add column if not exists credit_balance            integer     not null default 0,
  add column if not exists credits_oldest_expires_at timestamptz;

-- BI: "users with credits available" filter.
create index if not exists users_credit_balance_idx
  on public.users (credit_balance)
  where credit_balance > 0;

-- ────────────────────────────────────────────────────────────────────
-- Purchase ledger
-- ────────────────────────────────────────────────────────────────────

create table if not exists public.credit_pack_purchases (
  id                uuid          primary key default gen_random_uuid(),
  user_id           uuid          not null references public.users(id) on delete cascade,
  rc_transaction_id text          not null unique,
  product_id        text          not null,
  credits_granted   integer       not null check (credits_granted > 0),
  price_paid_local  text,
  store             text          not null default 'app_store',
  purchased_at      timestamptz   not null,
  expires_at        timestamptz   not null,
  created_at        timestamptz   not null default now()
);

create index if not exists credit_pack_purchases_user_expires_idx
  on public.credit_pack_purchases (user_id, expires_at);

alter table public.credit_pack_purchases enable row level security;

create policy "Users see own credit purchases"
  on public.credit_pack_purchases
  for select
  using (auth.uid() = user_id);

-- ────────────────────────────────────────────────────────────────────
-- Atomic grant function.
-- ────────────────────────────────────────────────────────────────────
-- Single transaction insert + balance increment + oldest-expiry
-- update. Idempotent via the UNIQUE rc_transaction_id constraint:
-- replays see ON CONFLICT DO NOTHING on the insert, then return the
-- existing balance without re-incrementing.
--
-- security definer because we want this callable by service_role and
-- by authenticated clients (via /api/credits/purchase). The function
-- only touches the user's own row by p_user_id — the caller (FastAPI)
-- is responsible for ensuring p_user_id == auth.uid() in the
-- authenticated path.
-- ────────────────────────────────────────────────────────────────────

create or replace function public.grant_user_credits(
  p_user_id            uuid,
  p_rc_transaction_id  text,
  p_product_id         text,
  p_credits            int,
  p_price_paid_local   text,
  p_store              text,
  p_purchased_at       timestamptz,
  p_expires_at         timestamptz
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
    price_paid_local, store, purchased_at, expires_at
  ) values (
    p_user_id, p_rc_transaction_id, p_product_id, p_credits,
    p_price_paid_local, p_store, p_purchased_at, p_expires_at
  )
  on conflict (rc_transaction_id) do nothing;

  get diagnostics v_inserted_rows = row_count;

  if v_inserted_rows > 0 then
    update public.users
    set
      credit_balance = credit_balance + p_credits,
      credits_oldest_expires_at = least(
        coalesce(credits_oldest_expires_at, p_expires_at),
        p_expires_at
      )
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
  uuid, text, text, int, text, text, timestamptz, timestamptz
) to authenticated, service_role;

-- ────────────────────────────────────────────────────────────────────
-- Atomic consume function (CAS decrement).
-- ────────────────────────────────────────────────────────────────────
-- Returns TRUE iff balance was >= p_count AND decrement happened.
-- WHERE credit_balance >= p_count clause is evaluated atomically with
-- the UPDATE — concurrent generate calls from the same user can't
-- drift the balance negative or double-consume.
-- ────────────────────────────────────────────────────────────────────

create or replace function public.consume_user_credit(
  p_user_id  uuid,
  p_count    int default 1
) returns boolean
language plpgsql
security definer
as $$
declare
  v_updated_rows int;
begin
  update public.users
  set credit_balance = credit_balance - p_count
  where id = p_user_id
    and credit_balance >= p_count;

  get diagnostics v_updated_rows = row_count;
  return v_updated_rows > 0;
end;
$$;

grant execute on function public.consume_user_credit(uuid, int)
  to authenticated, service_role;

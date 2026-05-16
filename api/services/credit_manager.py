"""Credit pack manager — V1.0.1 PAYG consumable IAP system.

Sibling to entitlement_manager. The two together gate every
/api/generate call:

    entitlement_manager.can_generate() returns `consumed_from`
    indicating which bucket (free / credit / trial) will fund this
    generation; record_generation routes the consumption to the right
    counter or to credit_manager.consume_credit().

State write paths (both idempotent):

    1. RevenueCat webhook → subscription_manager.sync_with_revenuecat
       iterates the subscriber's non_subscriptions and calls
       grant_credits() for each. Idempotent via the UNIQUE
       constraint on credit_pack_purchases.rc_transaction_id.

    2. Client → POST /api/credits/purchase → grant_credits().
       Same idempotency. Client-driven path exists so the UX can
       refresh balance immediately on purchase instead of waiting for
       the webhook (which may be 1-30 s delayed).

State read path:

    /api/generate → entitlement_manager.can_generate() reads
    users.credit_balance (cached column on users). If subscription
    daily/period caps are hit AND balance > 0, can_generate returns
    allowed=True with consumed_from='credit'. record_generation then
    calls consume_credit() (atomic CAS) to decrement.

Atomicity:
    Both grant and consume go through Postgres functions
    (grant_user_credits / consume_user_credit) so the multi-step
    state mutation is one transaction. Replays + concurrent generates
    can't drift the balance.

V1.0.1 SKUs:
    tm_credits_5_199   $1.99   5 gens   $0.40 / gen   (small)
    tm_credits_20_499   $4.99  20 gens   $0.25 / gen   (Best value)
    tm_credits_50_999   $9.99  50 gens   $0.20 / gen   (bulk)

Design invariant: the Large pack costs the same per generation ($0.20)
as a fully used Weekly plan, and the same $9.99 as the Monthly plan.

Expiration: 365 days from purchase, recorded per-row. V1.0.1 does
NOT enforce expiry on read — that's V1.2 sweeper work. The
users.credits_oldest_expires_at hint lets the UI surface expiry.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Optional

from api.core.database import supabase, supabase_admin


# ────────────────────────────────────────────────────────────────────
# V1.0.1 SKU table — grep-able for tuning. ANY price change here MUST
# be reflected in ASC product IDs + RC dashboard. Credit counts must
# stay aligned with the user-visible "X more" copy in the floating
# window (lib/app/ui/credit_pack_floating_window.dart).
# ────────────────────────────────────────────────────────────────────

# expires_days locked to 36500 (100 years) per policy decision
# 2026-05-15: PAYG credit packs DO NOT expire. Users paid real money,
# brand commits to keeping access. The sentinel value lets the existing
# expires_at column stay non-null without a schema change, and any
# future V1.2 sweeper using `where expires_at < now()` naturally never
# sweeps these rows. If you ever add limited-time promotional packs,
# set a real (shorter) expires_days on those specific SKUs only — don't
# touch these three.
CREDIT_PACK_PRODUCTS: dict[str, dict] = {
    "tm_credits_5_199":  {"credits": 5,  "expires_days": 36500},
    "tm_credits_20_499": {"credits": 20, "expires_days": 36500},
    "tm_credits_50_999": {"credits": 50, "expires_days": 36500},
}


def is_credit_pack_product(product_id: str) -> bool:
    """True iff product_id is a recognized credit pack SKU. Used by
    subscription_manager.sync_with_revenuecat to filter
    non_subscriptions transactions to just our packs (RC may surface
    other unrelated transactions on the same subscriber record).
    """
    return product_id in CREDIT_PACK_PRODUCTS


# ────────────────────────────────────────────────────────────────────
# Public API
# ────────────────────────────────────────────────────────────────────


def grant_credits(
    user_id: str,
    product_id: str,
    rc_transaction_id: str,
    purchased_at: Optional[datetime] = None,
    price_paid_local: Optional[str] = None,
    store: str = "app_store",
) -> int:
    """Idempotent grant via the grant_user_credits Postgres function.

    Returns the user's new credit_balance after the grant. On replay
    (same rc_transaction_id seen before) returns the current balance
    without re-incrementing.

    Raises ValueError on unknown product_id — callers MUST validate
    against CREDIT_PACK_PRODUCTS before invoking. This guards against
    RC surfacing an unrelated non-subscription transaction (e.g. a
    future tip-jar SKU) being mistakenly grant-treated.
    """
    spec = CREDIT_PACK_PRODUCTS.get(product_id)
    if spec is None:
        raise ValueError(f"Unknown credit pack product_id: {product_id}")

    now = purchased_at or datetime.now(timezone.utc)
    expires_at = now + timedelta(days=spec["expires_days"])

    try:
        resp = _db().rpc(
            "grant_user_credits",
            {
                "p_user_id": user_id,
                "p_rc_transaction_id": rc_transaction_id,
                "p_product_id": product_id,
                "p_credits": spec["credits"],
                "p_price_paid_local": price_paid_local,
                "p_store": store,
                "p_purchased_at": now.isoformat(),
                "p_expires_at": expires_at.isoformat(),
            },
        ).execute()
        # The Postgres function returns the new balance as a scalar.
        # supabase-py wraps RPC scalar returns as resp.data.
        return int(resp.data or 0)
    except Exception as e:
        print(
            f"CreditManager.grant_credits failed "
            f"user={user_id} tx={rc_transaction_id}: {e}"
        )
        # Fall back to a read so caller gets something sensible. The
        # ledger row may or may not exist depending on where the
        # failure happened; the next sync_with_revenuecat will
        # reconcile.
        return get_balance(user_id)


def consume_credit(user_id: str, count: int = 1) -> bool:
    """Atomic CAS decrement via the consume_user_credit Postgres
    function.

    Returns True iff balance was >= count AND decrement succeeded.
    False if balance was insufficient OR the DB call errored.

    Caller (record_generation) is responsible for not calling this
    when consumed_from != 'credit'. False return + non-credit caller
    would silently fail; True return + non-credit caller would
    double-decrement (one from credit, one from a counter).
    """
    try:
        resp = _db().rpc(
            "consume_user_credit",
            {"p_user_id": user_id, "p_count": count},
        ).execute()
        return bool(resp.data)
    except Exception as e:
        print(f"CreditManager.consume_credit failed user={user_id}: {e}")
        return False


def get_balance(user_id: str) -> int:
    """Read cached balance from users.credit_balance. Returns 0 on
    any error (most likely missing user row — treated as no-credits).
    """
    try:
        resp = (
            _db()
            .table("users")
            .select("credit_balance")
            .eq("id", user_id)
            .single()
            .execute()
        )
        return int((resp.data or {}).get("credit_balance") or 0)
    except Exception as e:
        print(f"CreditManager.get_balance failed for {user_id}: {e}")
        return 0


def get_oldest_expires(user_id: str) -> Optional[datetime]:
    """For UI 'expires in N days' hints. Returns None when the user
    has no credits or no recorded expiry. V1.0.1 surfaces this in
    the floating window subtitle when balance > 0; full enforcement
    (sweeper) lands in V1.2.
    """
    from api.services.entitlement_manager import _parse_ts
    try:
        resp = (
            _db()
            .table("users")
            .select("credits_oldest_expires_at")
            .eq("id", user_id)
            .single()
            .execute()
        )
        return _parse_ts((resp.data or {}).get("credits_oldest_expires_at"))
    except Exception as e:
        print(f"CreditManager.get_oldest_expires failed for {user_id}: {e}")
        return None


# ────────────────────────────────────────────────────────────────────
# Internals
# ────────────────────────────────────────────────────────────────────


def _db():
    return supabase_admin or supabase

"""Credit pack manager — V1.0.1 PAYG consumable IAP system.

Sibling to entitlement_manager. The two together gate every
/api/generate call:

    entitlement_manager.can_generate() returns `consumed_from`
    indicating which bucket (free / credit / trial) will fund this
    generation; record_generation routes the consumption to the right
    counter or to credit_manager.consume_credit().

Credits are added in one place: subscription_manager asks RevenueCat for
the user's purchases and calls grant_credits() for each pack it lists. The
UNIQUE constraint on credit_pack_purchases.rc_transaction_id (the App Store's
transaction id) makes that safe to repeat. It runs on every sync, and when:

    1. The app reports a purchase, POST /api/credits/purchase. The report is
       written down (report_purchase) and adds nothing by itself.
    2. The app reads /api/entitlement while a reported purchase is not in
       the ledger yet (unconfirmed_packs).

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

Expiration: none. Credits do not expire (since 2026-05-16).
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
#
# Shape is `product_id → credits_granted`. We dropped the original
# `expires_days` field on 2026-05-16 after locking the "credits don't
# expire" policy — having a sentinel-only field with no business
# logic behind it was just noise. If expiration is ever re-added
# (limited-time promotional packs etc.), reintroduce the dict shape
# AND restore the expires_at column + p_expires_at RPC param.
# ────────────────────────────────────────────────────────────────────

CREDIT_PACK_PRODUCTS: dict[str, int] = {
    "tm_credits_5_199":  5,
    "tm_credits_20_499": 20,
    "tm_credits_50_999": 50,
}


# How long the server keeps asking RevenueCat about a purchase it has not
# listed. It is usually there within seconds.
ASK_AGAIN_FOR = timedelta(days=3)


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
) -> bool:
    """Idempotent grant via the grant_user_credits Postgres function.

    Says whether the purchase is in the ledger now. A replay (same
    rc_transaction_id seen before) is, and adds nothing. For an account
    that is gone there is nothing left to do, so that is True as well.

    Raises ValueError on unknown product_id — callers MUST validate
    against CREDIT_PACK_PRODUCTS before invoking. This guards against
    RC surfacing an unrelated non-subscription transaction (e.g. a
    future tip-jar SKU) being mistakenly grant-treated.
    """
    credits = CREDIT_PACK_PRODUCTS.get(product_id)
    if credits is None:
        raise ValueError(f"Unknown credit pack product_id: {product_id}")

    now = purchased_at or datetime.now(timezone.utc)

    print(
        f"[grant_credits] user={user_id} product={product_id} "
        f"tx={rc_transaction_id} credits={credits}"
    )
    try:
        resp = _db().rpc(
            "grant_user_credits",
            {
                "p_user_id": user_id,
                "p_rc_transaction_id": rc_transaction_id,
                "p_product_id": product_id,
                "p_credits": credits,
                "p_price_paid_local": price_paid_local,
                "p_store": store,
                "p_purchased_at": now.isoformat(),
            },
        ).execute()
    except Exception as e:
        print(
            f"[grant_credits] RPC raised: user={user_id} "
            f"tx={rc_transaction_id} err={type(e).__name__}: {e}"
        )
        return getattr(e, "code", None) == "23503"  # no such user

    print(f"[grant_credits] OK user={user_id} tx={rc_transaction_id} answer={resp.data!r}")
    return True


def report_purchase(user_id: str, product_id: str, bought_after: datetime) -> None:
    """Write down that the app says this pack was bought. Adds no credits."""
    _db().table("credit_pack_reports").upsert(
        {
            "user_id": user_id,
            "product_id": product_id,
            "bought_after": bought_after.isoformat(),
            "reported_at": datetime.now(timezone.utc).isoformat(),
        },
        on_conflict="user_id,product_id",
    ).execute()


def unconfirmed_packs(user_id: str) -> set[str]:
    """Products the app reported and the ledger does not show, so RevenueCat
    has not listed them yet. "Waiting" is worked out from the two tables each
    time instead of being stored, so it cannot get out of step with them.
    """
    since = datetime.now(timezone.utc) - ASK_AGAIN_FOR
    reports = (
        _db()
        .table("credit_pack_reports")
        .select("product_id, bought_after")
        .eq("user_id", user_id)
        .gte("reported_at", since.isoformat())
        .execute()
    ).data or []
    return {r["product_id"] for r in reports if not _is_in_ledger(user_id, r)}


def _is_in_ledger(user_id: str, report: dict) -> bool:
    """A purchase of this pack from after Apple's sheet opened. An older one is
    another purchase of the same pack, and says nothing about this one."""
    found = (
        _db()
        .table("credit_pack_purchases")
        .select("id")
        .eq("user_id", user_id)
        .eq("product_id", report["product_id"])
        .gte("purchased_at", report["bought_after"])
        .limit(1)
        .execute()
    )
    return bool(found.data)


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
    """users.credit_balance. Raises when it cannot be read, because 0 would
    tell somebody who has just paid that nothing is there."""
    found = (
        _db()
        .table("users")
        .select("credit_balance")
        .eq("id", user_id)
        .maybe_single()
        .execute()
    )
    return int((found.data if found else {}).get("credit_balance") or 0)


# ────────────────────────────────────────────────────────────────────
# Internals
# ────────────────────────────────────────────────────────────────────


def _db():
    return supabase_admin or supabase

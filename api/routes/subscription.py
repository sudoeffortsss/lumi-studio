"""Subscription state, credits, and the RevenueCat webhook."""

from fastapi import APIRouter, Depends, HTTPException, Header

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.config import settings
from api.deps import ensure_user_exists
from api.schemas import request as req_models
from api.services import credit_manager, entitlement_manager
from api.services.subscription_manager import subscription_manager

router = APIRouter()


# ==================================================================
# Subscription.
# ==================================================================
@router.post("/api/subscription/sync", tags=["Subscription"])
def sync_subscription(user: UserPayload = Depends(ensure_user_exists)):
    result = subscription_manager.sync_with_revenuecat(user.id)
    if not result["success"]:
        raise HTTPException(status_code=500, detail=result["message"])
    return result


@router.get("/api/subscription/status", tags=["Subscription"])
def get_subscription_status(user: UserPayload = Depends(ensure_user_exists)):
    return {"is_subscribed": subscription_manager.check_status_local(user.id)}


# ==================================================================
# Entitlement — combined trial + subscription + usage-cap state.
# Single source of truth the Flutter EntitlementStore polls/refreshes
# after each generate, and on app foreground.
# ==================================================================
@router.get("/api/entitlement", tags=["Subscription"])
def get_entitlement_state(user: UserPayload = Depends(ensure_user_exists)):
    """Return the user's full gate state. Drives client-side UI:
    paywall trigger position, "X gens left in trial" badges, "fair
    use" copy when the usage cap is hit.

    Always 200; the `allowed` field tells the client whether a
    generate would currently succeed. Useful for pre-flight checks
    that don't burn a Gemini call.
    """
    return entitlement_manager.get_state(user.id)


# ==================================================================
# PAYG Credit Pack purchase (V1.0.1).
# Idempotent end-to-end via the UNIQUE rc_transaction_id constraint
# on credit_pack_purchases. Three converging write paths all hit the
# same idempotent insert+increment:
#   (a) Client POST here right after Purchases.purchaseStoreProduct
#   (b) RC webhook → sync_with_revenuecat → _reconcile_credits
#   (c) /api/subscription/sync (restore-purchases path) → same reconcile
# ==================================================================
@router.post("/api/credits/purchase", tags=["Subscription"])
def purchase_credit_pack(
    payload: req_models.PurchaseCreditPackRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    """Client-driven idempotent credit pack grant after a successful
    Apple consumable IAP via RevenueCat.

    Flow:
      1. Client purchases via Purchases.purchaseStoreProduct()
      2. Client receives transactionIdentifier
      3. Client POSTs {product_id, rc_transaction_id} here
      4. Server triggers sync_with_revenuecat which fetches RC's
         non_subscriptions and idempotently grants each pack tx
      5. Server VERIFIES the balance actually grew (catches silent
         grant failures — see 2026-05-16 silent-grant-fail bug).
      6. If reconcile didn't grant (RC eventual consistency lag), fall
         back to direct grant from client-supplied rc_transaction_id.
      7. Returns authoritative new balance.

    Anti-spoof:
      Primary path goes through sync_with_revenuecat, which only
      grants transactions RC has on record. Fallback path trusts
      the client's tx_id but only fires when the primary failed —
      this opens a small spoof window but bounded by the UNIQUE
      constraint on credit_pack_purchases.rc_transaction_id (a
      malicious client can't replay-grant since the second insert
      will be a no-op). The trade-off is intentional: silent failure
      after a real Apple charge is worse than tolerating bounded
      spoof risk in the fallback. Tighten by adding rate limit if
      abuse appears in production.

    Switched 2026-05-16 from verify_token to ensure_user_exists so
    first-purchase-before-first-generate users get their users row
    auto-created (the FK on credit_pack_purchases.user_id requires it).
    """
    if not credit_manager.is_credit_pack_product(payload.product_id):
        raise HTTPException(
            status_code=400,
            detail=f"Unknown credit pack product_id: {payload.product_id}",
        )

    # CREDIT_PACK_PRODUCTS is dict[str, int] after the 2026-05-16 cleanup
    # (was dict[str, dict] when expires_days lived in there). Direct
    # lookup returns the credit count.
    expected_credits = credit_manager.CREDIT_PACK_PRODUCTS.get(
        payload.product_id, 0
    )

    # Snapshot the balance BEFORE sync so we can verify the reconcile
    # actually granted the expected delta. If balance grew by
    # expected_credits, the primary anti-spoof path worked. If it
    # didn't grow (or grew less), fall back to a direct grant.
    before_balance = credit_manager.get_balance(user.id)

    sync_result = subscription_manager.sync_with_revenuecat(user.id)
    if not sync_result.get("success"):
        raise HTTPException(
            status_code=503,
            detail={
                "reason": "rc_sync_failed",
                "message": sync_result.get("message") or "RC sync failed",
            },
        )

    after_sync_balance = credit_manager.get_balance(user.id)
    delta = after_sync_balance - before_balance

    if delta < expected_credits:
        # Reconcile didn't grant the expected delta. Most common cause:
        # RC's REST API hasn't yet observed the consumable purchase
        # (eventual consistency window, typically 0-30s after StoreKit
        # callback). Direct grant from the client-supplied tx id to
        # close the window. The grant_user_credits Postgres function
        # is idempotent (UNIQUE on rc_transaction_id), so if the
        # webhook later fires for the same tx, it's a no-op.
        print(
            f"[Credits Purchase] reconcile delta={delta} < "
            f"expected={expected_credits} for user={user.id} "
            f"tx={payload.rc_transaction_id} — falling back to direct "
            f"grant from client payload"
        )
        try:
            after_direct_balance = credit_manager.grant_credits(
                user_id=user.id,
                product_id=payload.product_id,
                rc_transaction_id=payload.rc_transaction_id,
            )
            after_sync_balance = after_direct_balance
        except ValueError as e:
            raise HTTPException(status_code=400, detail=str(e))
        except Exception as e:
            # Surface grant failure to client. Better to show "purchase
            # is processing, try refreshing in a moment" than fake-
            # success that leaves user thinking credits aren't applied.
            print(
                f"[Credits Purchase] direct grant FAILED user={user.id} "
                f"tx={payload.rc_transaction_id}: {type(e).__name__}: {e}"
            )
            raise HTTPException(
                status_code=503,
                detail={
                    "reason": "grant_failed",
                    "message": (
                        "Purchase was processed by Apple but our "
                        "server couldn't verify it yet. Credits will "
                        "appear automatically within 1 minute."
                    ),
                },
            )

    print(
        f"[Credits Purchase] user={user.id} product={payload.product_id} "
        f"tx={payload.rc_transaction_id} before={before_balance} "
        f"after={after_sync_balance} delta={after_sync_balance - before_balance}"
    )
    return {
        "success": True,
        "credit_balance": after_sync_balance,
        "product_id": payload.product_id,
    }


@router.get("/api/credits/balance", tags=["Subscription"])
def get_credit_balance(user: UserPayload = Depends(verify_token)):
    """Returns the user's current credit balance. Used by the Flutter
    EntitlementStore on boot + post-purchase refreshes. Always 200,
    returns 0 for users with no credits. (Expiration removed 2026-05-16
    per "credits don't expire" policy.)"""
    return {
        "credit_balance": credit_manager.get_balance(user.id),
    }


@router.post("/api/webhooks/revenuecat", tags=["Subscription"])
# Plain `def`, NOT `async def`. The body is blocking — `sync_with_
# revenuecat` makes a sync REST call to RevenueCat plus sync Supabase
# writes. As an `async def` with no `await`, that ran on the event loop
# and blocked the worker for the whole sync. A plain `def` is threadpooled
# by FastAPI. Never add `async` here.
def revenuecat_webhook(
    payload: dict,
    authorization: str = Header(default=""),
):
    """Receives RevenueCat subscription events. Configure in RC
    Dashboard → Project Settings → Integrations → Webhook with:

      URL: https://<your-cloud-run-host>/api/webhooks/revenuecat
      Authorization header: <REVENUECAT_WEBHOOK_AUTH from api/.env>

    Event spec: https://www.revenuecat.com/docs/webhooks

    Canonical RC pattern (followed here): treat the webhook ONLY as a
    "this user's state changed" trigger. Don't parse the event body
    and apply diffs — instead fire a fresh `sync_with_revenuecat`,
    which calls RC's GET /v1/subscribers/{user_id} REST API and
    writes the complete normalized entitlement state back to
    Supabase. This is RC's official recommendation
    (https://community.revenuecat.com/sdks-51/should-i-rely-on-both-
    webhooks-and-the-api-for-latest-purchases-7051) — and gives us:

      1. Schema independence — we don't have to maintain a list of
         which RC event types are "grant" vs "revoke" (RC adds new
         event types over time); the REST response is the same shape
         regardless of which webhook triggered the pull.
      2. Natural idempotency — duplicate webhook deliveries (which
         RC retries up to 5 times with exponential backoff) all
         converge to the same final state from the REST GET.
      3. Self-correcting — if a prior webhook was dropped or 503'd,
         the next successful webhook full-syncs the user, picking up
         any missed state transitions in the same call.
      4. Path-B parity — client-triggered `/api/subscription/sync`
         (after PaywallScreen purchase/restore) walks the exact same
         code path. One set of behaviors to reason about, not two.

    Returns 200 even on unrecognized event types so RC stops
    retrying. RC's webhook retry policy:
      - up to 5 retries with delay 5/10/20/40/80 minutes
      - manual retry available in RC dashboard's Recent Deliveries

    Body shape we read (defensive minimum — anything else is ignored):
        {
          "event": {
            "type": "<any RC event type>",
            "app_user_id": "<supabase user uuid>"
          }
        }
    """
    expected_auth = settings.REVENUECAT_WEBHOOK_AUTH
    if not expected_auth:
        # Refusing to grant entitlements based on unauthenticated
        # webhook calls. Set REVENUECAT_WEBHOOK_AUTH in api/.env
        # before connecting the webhook in RC dashboard.
        raise HTTPException(
            status_code=503,
            detail="Webhook auth not configured (REVENUECAT_WEBHOOK_AUTH unset)",
        )
    if authorization != expected_auth:
        raise HTTPException(status_code=401, detail="Invalid webhook auth")

    event = payload.get("event") or {}
    event_type = event.get("type") or "<unknown>"
    user_id = event.get("app_user_id") or ""

    if not user_id:
        # Idempotent: malformed event swallowed, RC won't retry-storm.
        print(f"⚠️ RC webhook missing app_user_id: {event}")
        return {"status": "ignored", "reason": "missing app_user_id"}

    # TEST events from RC dashboard's "Send test event" use synthetic
    # user_ids that don't exist in our users table. sync_with_revenuecat
    # would 404 from RC and write nothing — harmless, but log clearly so
    # operators can tell test events apart from real ones.
    print(
        f"[RC webhook] user={user_id} event_type={event_type} → "
        f"firing sync_with_revenuecat (canonical pattern)"
    )
    result = subscription_manager.sync_with_revenuecat(user_id)
    print(
        f"[RC webhook] user={user_id} sync result: "
        f"success={result.get('success')} "
        f"is_subscribed={result.get('is_subscribed')} "
        f"period={result.get('subscription_period')} "
        f"end_date={result.get('subscription_end_date')}"
    )
    return {
        "status": "ok",
        "event_type": event_type,
        "user_id": user_id,
        "sync_result": result.get("success", False),
    }

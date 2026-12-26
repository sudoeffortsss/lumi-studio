# api/main.py
#
# beauty_persona backend — forked from lumistudio-dev, trimmed to drop
# Lumi-specific Reading/Era systems, rewired to the PSR octant model
# (archetype_id = psr_<P><S><R>).

from datetime import datetime, timezone
from typing import List, Optional

from fastapi import FastAPI, Depends, HTTPException, status, Header
from fastapi.middleware.cors import CORSMiddleware

from api.core.config import settings
from api.core.database import supabase, supabase_admin
from api.auth.security import get_current_user as verify_token, UserPayload
from api.schemas import request as req_models
from api.schemas import response as res_models
from api.services.ai_painter import ai_painter
from api.services.referral_manager import referral_manager
from api.services.subscription_manager import subscription_manager
from api.services.product_finder import product_finder
from api.services import entitlement_manager
from api.services import credit_manager


app = FastAPI(title="beauty_persona API", version="0.1.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


# ==================================================================
# i18n — locale negotiation + per-row fallback helpers for the
# content endpoints (/api/archetype-bundles, /api/templates).
#
# Architecture (decided 2026-05-12): EN columns are source-of-truth;
# *_es columns are optional. Client sends Accept-Language; server
# resolves to a single supported locale; per-row fallback returns
# the localized value when present and falls through to EN otherwise.
# ==================================================================
SUPPORTED_LOCALES = ("en", "es")
DEFAULT_LOCALE = "en"


def resolve_locale(accept_language: Optional[str] = Header(None)) -> str:
    """Pick the best supported locale from the Accept-Language header.

    Accepts standard HTTP format ("es-MX, es;q=0.9, en;q=0.7"). Walks
    the priority list left-to-right (ignoring q-values for simplicity
    — the Flutter client sends a single preference, not a priority
    list) and returns the first match in SUPPORTED_LOCALES. Primary-tag
    matching only: "es-MX" → "es". Defaults to DEFAULT_LOCALE when the
    header is missing or carries no supported language.
    """
    if not accept_language:
        return DEFAULT_LOCALE
    for part in accept_language.split(","):
        tag = part.split(";")[0].strip().lower()
        primary = tag.split("-")[0]
        if primary in SUPPORTED_LOCALES:
            return primary
    return DEFAULT_LOCALE


def _pick_text(row: dict, field: str, locale: str) -> str:
    """Localized text value with fallback to EN.

    Triggers fallback on both NULL and empty-string ES — empty in the
    DB is treated as "not yet translated" rather than "deliberately
    empty translation", which matches how a content-management UI
    typically saves an unchanged field.
    """
    if locale != "en":
        loc_val = row.get(f"{field}_{locale}")
        if loc_val:
            return loc_val
    return row.get(field) or ""


def _pick_jsonb(row: dict, field: str, locale: str, default=None):
    """Localized JSONB value with fallback to EN.

    Only NULL triggers fallback — deliberately-empty translations
    (`[]` or `{}`) are respected. This matters for content like
    palette_es, where swatch names can be left empty on purpose while the
    hex codes stay (still a valid translation, just empty).
    """
    if locale != "en":
        loc_val = row.get(f"{field}_{locale}")
        if loc_val is not None:
            return loc_val
    en_val = row.get(field)
    return en_val if en_val is not None else default


# ==================================================================
# Auth helper: auto-create a users row on first hit (anonymous signin).
# ==================================================================
def _locale_country(accept_language: Optional[str]) -> tuple[Optional[str], Optional[str]]:
    """(locale_raw, country) from an Accept-Language header.

    "es-SV,es;q=0.9" → ("es-SV", "SV"). Region-generic tags like
    "es-419" (Latin America) yield ("es-419", None) — keep the raw tag,
    derive no country. This is the zero-friction country source for
    per-market analytics (no GPS, no permission prompt); RevenueCat
    storefront can overwrite `country` for buyers later.
    """
    if not accept_language:
        return None, None
    raw = accept_language.split(",")[0].split(";")[0].strip()
    if not raw:
        return None, None
    for part in raw.replace("_", "-").split("-")[1:]:
        if len(part) == 2 and part.isalpha():
            return raw, part.upper()
    return raw, None


def ensure_user_exists(
    user: UserPayload = Depends(verify_token),
    accept_language: Optional[str] = Header(None),
) -> UserPayload:
    db = supabase_admin or supabase
    locale_raw, country = _locale_country(accept_language)
    res = db.table("users").select("id, country, locale_raw").eq("id", user.id).execute()
    if not res.data:
        try:
            # Trial counters (trial_started_at / trial_generations_used) are
            # set lazily on first /api/generate, not here.
            new_row = {"id": user.id}
            if locale_raw:
                new_row["locale_raw"] = locale_raw
            if country:
                new_row["country"] = country
            try:
                if supabase_admin:
                    auth_user = supabase_admin.auth.admin.get_user_by_id(user.id)
                    name = (auth_user.user.user_metadata or {}).get("display_name")
                    if name:
                        new_row["display_name"] = name
            except Exception:
                pass
            db.table("users").insert(new_row).execute()
            print(f"🆕 Auto-created user row for {user.id}")
        except Exception as e:
            if "duplicate" not in str(e).lower():
                raise
    else:
        # Backfill / refresh the locale-derived fields when they changed
        # (device region switch, or rows created before the column
        # existed). Never null-out a previously known value, and never
        # block the request on a failed side-write.
        row = res.data[0]
        updates = {}
        if locale_raw and locale_raw != row.get("locale_raw"):
            updates["locale_raw"] = locale_raw
        if country and country != row.get("country"):
            updates["country"] = country
        if updates:
            try:
                db.table("users").update(updates).eq("id", user.id).execute()
            except Exception as e:
                print(f"⚠️ locale/country backfill non-blocking: {e}")
    return user


# ==================================================================
# System
# ==================================================================
@app.get("/health", tags=["System"])
def health_check():
    return {"status": "ok", "message": "beauty_persona API is running."}


@app.post("/admin/sync-sephora", tags=["System"])
def admin_sync_sephora(x_cron_token: str = Header(default="")):
    """Cloud Scheduler trigger — daily Sephora product sync."""
    import os
    expected = os.environ.get("CRON_TOKEN", "")
    if not expected or x_cron_token != expected:
        raise HTTPException(status_code=403, detail="Invalid cron token")
    from api.admin_tools.sync_sephora import fetch_and_sync_products
    fetch_and_sync_products()
    return {"status": "ok"}


# ==================================================================
# Archetype bundles — 8 PSR octant bundles; Flutter's remote overlay.
# ==================================================================
@app.get("/api/archetype-bundles",
         response_model=res_models.ArchetypeBundlesResponse,
         tags=["Content"])
def get_archetype_bundles(
    user: UserPayload = Depends(verify_token),
    locale: str = Depends(resolve_locale),
):
    """Return all 8 archetype bundles in the user's locale (resolved
    from Accept-Language). Flutter's RemoteArchetypeSource consumes
    this; on failure the app falls back to the shipped seed (EN).
    """
    db = supabase_admin or supabase
    # Explicit column list (not SELECT *) so dropping legacy columns
    # (schema_version, focus, picks, template_id, image_prompt — see
    # migration 20260512000003) doesn't accidentally surface them.
    # ES columns added 2026-05-12 via migration 20260512000002;
    # _pick_text handles NULL → EN fallback per-row.
    rows = db.table("archetype_bundles").select(
        "id, title, subtitle, about_you, title_es, subtitle_es, about_you_es"
    ).execute().data or []
    bundles = [
        res_models.ArchetypeBundle(
            id=row["id"],
            title=_pick_text(row, "title", locale),
            subtitle=_pick_text(row, "subtitle", locale),
            aboutYou=_pick_text(row, "about_you", locale),
        )
        for row in rows
    ]
    return res_models.ArchetypeBundlesResponse(bundles=bundles)


# ==================================================================
# Generate — selfie → Gemini after-makeup image.
# ==================================================================
@app.post("/api/generate",
          response_model=res_models.GenerateResponse,
          tags=["Core"])
# Plain `def`, NOT `async def`. This handler does blocking work end to
# end: the Gemini call (10-30s) plus several sync Supabase reads/writes.
# FastAPI runs a plain `def` route in its threadpool, so the asyncio
# event loop stays free to serve every other request concurrently.
# Making this `async def` (its previous form) ran all that blocking
# work directly on the event loop and froze the whole worker for the
# entire generation — every other request to that instance hung until
# the generation finished. Never restore `async` to this handler.
def generate_image(
    payload: req_models.GenerateRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    user_id = user.id
    db = supabase_admin or supabase

    # Resolve template_id → ai_prompt + curated picks. Two paths:
    #   1. payload.template_id present (Gallery / post-2026-04-27
    #      clients): direct lookup. archetype_id is optional metadata.
    #   2. payload.template_id absent (legacy clients, only archetype_id
    #      sent): fall back to archetype_bundles.primary_template_id
    #      (the γ canonical look for that archetype). This keeps older
    #      app builds rendering correctly during rollout.
    template_id: str | None = payload.template_id

    if template_id:
        tpl_res = (
            db.table("templates")
            .select("id, picks, archetype_id")
            .eq("id", template_id)
            .maybe_single()
            .execute()
        )
        tpl = tpl_res.data if tpl_res else None
        if not tpl:
            raise HTTPException(
                status_code=404,
                detail=f"Unknown template_id: {template_id}",
            )
    else:
        if not payload.archetype_id:
            raise HTTPException(
                status_code=400,
                detail="Either template_id or archetype_id is required.",
            )
        bundle_res = (
            db.table("archetype_bundles")
            .select("id, primary_template_id")
            .eq("id", payload.archetype_id)
            .maybe_single()
            .execute()
        )
        bundle = bundle_res.data if bundle_res else None
        if not bundle:
            raise HTTPException(
                status_code=404,
                detail=f"Unknown archetype_id: {payload.archetype_id}",
            )
        # γ resolution: every archetype carries a primary_template_id
        # post-2026-04-27 curation. Legacy template_id + image_prompt
        # fallback paths were removed in the 2026-05-12 cleanup
        # (migration 20260512000003) — neither was reachable in prod.
        template_id = bundle.get("primary_template_id")
        if not template_id:
            raise HTTPException(
                status_code=500,
                detail=f"archetype {payload.archetype_id} has no template",
            )

    # Idempotency: if this client_request_id already produced a generation
    # for this user, return it WITHOUT re-generating or re-charging. Guards a
    # replayed POST (network retry / proxy / re-tap) from double-charging —
    # the client guards too; this is the server-side at-most-once guarantee.
    if payload.client_request_id:
        dup = (
            db.table("generations")
            .select("id, result_image_path, template_id, is_favorite")
            .eq("user_id", user_id)
            .eq("client_request_id", payload.client_request_id)
            .maybe_single()
            .execute()
        )
        dup_row = dup.data if dup else None
        if dup_row and dup_row.get("result_image_path"):
            print(
                f"[Generate] idempotent replay user={user_id} "
                f"client_request_id={payload.client_request_id} → "
                f"returning existing generation {dup_row['id']} (no charge)"
            )
            signed = db.storage.from_("generations").create_signed_urls(
                [dup_row["result_image_path"]], 60 * 60 * 24
            )
            recs = product_finder.get_products_for_template(
                dup_row.get("template_id") or template_id
            )
            return res_models.GenerateResponse(
                status="success",
                signed_url=signed[0]["signedURL"] if signed else "",
                storage_path=dup_row["result_image_path"],
                generation_id=dup_row["id"],
                is_favorite=dup_row.get("is_favorite", False),
                recommendations=[
                    res_models.ProductRecommendation(
                        id=p.get("id") or "",
                        name=p.get("name") or "",
                        brand=p.get("brand"),
                        image_url=p.get("image_url"),
                        purchase_link=p.get("purchase_link"),
                        category_tag=p.get("category_tag"),
                    )
                    for p in recs
                ],
            )

    # Entitlement gate: trial + subscribed + usage-cap + credit fallback.
    # BYPASS_CREDITS=true short-circuits ALL gating (dev/staging).
    # consumed_from captures which bucket will fund a successful gen;
    # passed to record_generation below so the right counter (or the
    # credit balance) gets debited. Default "free" applies in the
    # BYPASS path.
    consumed_from = "free"
    if not settings.BYPASS_CREDITS:
        check = entitlement_manager.can_generate(user_id)
        if not check.allowed:
            # 402 with machine-readable reason. V1.0.1 additions:
            # `can_buy_credits=True` signals to subscriber clients that
            # the PAYG floating window should open (instead of the
            # existing upgrade-ladder paywall). `credit_balance` lets
            # the client surface "X credits remaining" hints.
            raise HTTPException(
                status_code=status.HTTP_402_PAYMENT_REQUIRED,
                detail={
                    "reason": check.reason,
                    "trial_gens_remaining": check.trial_gens_remaining,
                    "period_gens_remaining": check.period_gens_remaining,
                    "credit_balance": check.credit_balance,
                    "can_buy_credits": check.can_buy_credits,
                },
            )
        consumed_from = check.consumed_from or "free"

    try:
        # Direct sync call — `generate_image` is a plain `def` running
        # in FastAPI's threadpool, and `ai_painter.generate` is a plain
        # blocking `def`. No `await`: there is no coroutine here.
        ai_result = ai_painter.generate(
            user_id=user_id,
            template_id=template_id,
            user_image_path=payload.user_image_path,
        )

        # Recommendations: pull real Sephora-synced rows from the
        # `products` table via product_finder (matched on the template's
        # `product_tags`). The previous path read `templates.picks` ←
        # `look_bundles.json`, but those curation entries only carry
        # name/brand (no image_url / purchase_link / id), which yielded
        # blank-white-tile cards on the client's RECENT PRODUCTS strip.
        # product_finder.get_products_for_template handles its own
        # fallback (random 3 from products table) when the template has
        # no product_tags or no matching rows.
        finder_rows = product_finder.get_products_for_template(template_id)
        recommendations = [
            res_models.ProductRecommendation(
                id=p.get("id") or "",
                name=p.get("name") or "",
                brand=p.get("brand"),
                image_url=p.get("image_url"),
                purchase_link=p.get("purchase_link"),
                category_tag=p.get("category_tag"),
            )
            for p in finder_rows
        ]

        # Backfill generations.archetype_id if the ai_painter only wrote
        # template_id. Resolution priority for archetype_id:
        #   1. payload.archetype_id (client sent it explicitly)
        #   2. templates.archetype_id (template's bound archetype, if any)
        # The same query also reads is_favorite back so the client can
        # hydrate the bookmark chip's filled/outline state without a
        # follow-up call.
        gen_id = ai_result.get("generation_id")
        is_favorite = False
        archetype_id_for_backfill = payload.archetype_id
        if gen_id:
            try:
                if archetype_id_for_backfill is None:
                    tpl_arch_res = (
                        db.table("templates")
                        .select("archetype_id")
                        .eq("id", template_id)
                        .maybe_single()
                        .execute()
                    )
                    archetype_id_for_backfill = (
                        (tpl_arch_res.data or {}).get("archetype_id")
                    )
                backfill: dict = {}
                if archetype_id_for_backfill:
                    backfill["archetype_id"] = archetype_id_for_backfill
                # Stamp the idempotency key on the row so a future replay of
                # the same client_request_id is deduped (above) without a
                # re-charge.
                if payload.client_request_id:
                    backfill["client_request_id"] = payload.client_request_id
                if backfill:
                    db.table("generations").update(backfill).eq(
                        "id", gen_id
                    ).execute()
                row = (
                    db.table("generations")
                    .select("is_favorite")
                    .eq("id", gen_id)
                    .maybe_single()
                    .execute()
                )
                is_favorite = bool((row.data or {}).get("is_favorite", False))
            except Exception:
                pass

        # Record the successful generation against the right bucket
        # (free counter / credit balance / trial counter) per the
        # consumed_from value captured at the entitlement check. Only
        # fires on success — failed generations do NOT burn quota.
        # BYPASS_CREDITS skips this for parity with the bypassed gate.
        if not settings.BYPASS_CREDITS:
            entitlement_manager.record_generation(
                user_id, consumed_from=consumed_from
            )

        return res_models.GenerateResponse(
            status="success",
            signed_url=ai_result["signed_url"],
            storage_path=ai_result["storage_path"],
            generation_id=gen_id,
            is_favorite=is_favorite,
            recommendations=recommendations,
        )
    except HTTPException:
        raise
    except Exception as e:
        print(f"🔥 Generation failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="AI generation failed. Please try again.",
        )


# ==================================================================
# Quiz results — persist PSR quiz history.
# ==================================================================
@app.post("/api/quiz-results",
          response_model=res_models.QuizResultItem,
          tags=["Quiz"])
def save_quiz_result(
    payload: req_models.SaveQuizResultRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    db = supabase_admin or supabase
    row = {
        "user_id": user.id,
        "archetype_id": payload.archetype_id,
        "presence": payload.presence,
        "softness": payload.softness,
        "refinement": payload.refinement,
        "taken_at": payload.taken_at
        or datetime.now(timezone.utc).isoformat(),
    }
    res = db.table("quiz_results").insert(row).execute()
    inserted = res.data[0] if res.data else None
    if not inserted:
        raise HTTPException(status_code=500, detail="Failed to save quiz result")
    return res_models.QuizResultItem(**inserted)


@app.get("/api/quiz-results",
         response_model=res_models.QuizResultsResponse,
         tags=["Quiz"])
def list_quiz_results(user: UserPayload = Depends(verify_token)):
    db = supabase_admin or supabase
    res = (
        db.table("quiz_results")
        .select("id, archetype_id, presence, softness, refinement, taken_at")
        .eq("user_id", user.id)
        .order("taken_at", desc=True)
        .limit(100)
        .execute()
    )
    items = [res_models.QuizResultItem(**row) for row in (res.data or [])]
    return res_models.QuizResultsResponse(results=items)


# ==================================================================
# Growth — referral codes.
# ==================================================================
@app.post("/api/redeem",
          response_model=res_models.RedeemResponse,
          tags=["Growth"])
def redeem_code(
    payload: req_models.RedeemRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    result = referral_manager.redeem_code(user.id, payload.code)
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result["message"])
    return result


@app.post("/api/referral/my-code", tags=["Growth"])
def get_my_referral_code(user: UserPayload = Depends(ensure_user_exists)):
    result = referral_manager.get_or_create_my_code(user.id)
    if not result["success"]:
        raise HTTPException(status_code=500, detail=result["message"])
    return result


# ==================================================================
# Subscription.
# ==================================================================
@app.post("/api/subscription/sync", tags=["Subscription"])
def sync_subscription(user: UserPayload = Depends(ensure_user_exists)):
    result = subscription_manager.sync_with_revenuecat(user.id)
    if not result["success"]:
        raise HTTPException(status_code=500, detail=result["message"])
    return result


@app.get("/api/subscription/status", tags=["Subscription"])
def get_subscription_status(user: UserPayload = Depends(ensure_user_exists)):
    return {"is_subscribed": subscription_manager.check_status_local(user.id)}


# ==================================================================
# Entitlement — combined trial + subscription + usage-cap state.
# Single source of truth the Flutter EntitlementStore polls/refreshes
# after each generate, and on app foreground.
# ==================================================================
@app.get("/api/entitlement", tags=["Subscription"])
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
@app.post("/api/credits/purchase", tags=["Subscription"])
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


@app.get("/api/credits/balance", tags=["Subscription"])
def get_credit_balance(user: UserPayload = Depends(verify_token)):
    """Returns the user's current credit balance. Used by the Flutter
    EntitlementStore on boot + post-purchase refreshes. Always 200,
    returns 0 for users with no credits. (Expiration removed 2026-05-16
    per "credits don't expire" policy.)"""
    return {
        "credit_balance": credit_manager.get_balance(user.id),
    }


@app.get("/api/feedback-survey", tags=["Feedback"])
def get_feedback_survey(user: UserPayload = Depends(verify_token)):
    """Active in-trial survey definition, returned VERBATIM.

    The row is the whole survey document in the same shape the client
    bundles at assets/feedback_survey.json (each string an {en, es}
    map), so survey copy can be edited without an app release and
    without a backend deploy — no response_model on purpose, adding a
    question or a locale must not require touching this file.

    The client treats its bundled asset as the fallback, so a 404 (not
    seeded yet) or any failure here degrades to the shipped survey
    rather than blocking the user. Seed/refresh with
    `python supabase/seed/seed_feedback_survey.py`.
    """
    db = supabase_admin or supabase
    try:
        rows = (
            db.table("feedback_surveys")
            .select("definition")
            .eq("is_active", True)
            .order("updated_at", desc=True)
            .limit(1)
            .execute()
            .data
            or []
        )
    except Exception as e:
        raise HTTPException(
            status_code=502, detail=f"Failed to load feedback survey: {e}"
        )
    if not rows:
        raise HTTPException(status_code=404, detail="No active feedback survey")
    return rows[0]["definition"]


@app.post(
    "/api/feedback",
    response_model=res_models.SubmitFeedbackResponse,
    tags=["Feedback"],
)
def submit_feedback(
    payload: req_models.SubmitFeedbackRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    """Record a FULL-survey submission and, the FIRST time only, grant
    +10 trial generations.

    Re-scoped 2026-07-21 to a single one-time grant (was a repeatable
    daily reward). The one-time gate lives inside the grant_feedback_bonus
    RPC under a row lock on users (feedback_submitted_at IS NULL), so
    concurrent or retried first submits can't double-grant.

    The RPC's `reason` is returned verbatim: granted | already_submitted
    | unknown_user. already_submitted and unknown_user both share
    granted == 0, and the client shows different copy for each. Every
    submission is stored for analytics regardless of whether it paid out.

    The bonus is additive to TRIAL_GEN_CAP, so the base trial cap is
    never mutated (migration 20260719000001 + entitlement_manager), and
    it lands in feedback_bonus_gens, never in credit_balance (which is
    paid PAYG currency reconciled against credit_pack_purchases).

    Uses ensure_user_exists so a feedback submit from a fresh user still
    has a users row for the FK.
    """
    try:
        granted, reason = entitlement_manager.grant_feedback_bonus(
            user.id, payload.answers, payload.message
        )
    except Exception as e:
        raise HTTPException(
            status_code=502, detail=f"Failed to record feedback: {e}"
        )

    # Fresh remaining so the client can update its "X free left" capsule
    # immediately (the +10 moves it upward) without a round-trip through
    # /api/generate.
    check = entitlement_manager.can_generate(user.id)
    return res_models.SubmitFeedbackResponse(
        granted_bonus_gens=granted,
        reason=reason,
        trial_gens_remaining=check.trial_gens_remaining,
    )


@app.post(
    "/api/feedback/quick",
    response_model=res_models.QuickFeedbackResponse,
    tags=["Feedback"],
)
def submit_quick_feedback(
    payload: req_models.QuickFeedbackRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    """Result-page quick feedback (the FullLookScreen thumbs/comment
    capsule). Pure product-feedback collection: inserts a lightweight
    feedback_submissions row with kind='quick' plus the look/generation
    context and thumbs sentiment.

    NEVER grants a bonus and NEVER sets feedback_submitted_at, so it is
    fully decoupled from the one-time survey grant and carries no
    entitlement in its response. The thumbs `sentiment` is its own
    record and is not conflated with generations.is_favorite (portfolio
    save stays separate).

    Best-effort: a storage failure is swallowed inside the manager so a
    lost quick-feedback row never blocks the user's result view.
    """
    entitlement_manager.record_quick_feedback(
        user.id,
        template_id=payload.template_id,
        generation_id=payload.generation_id,
        sentiment=payload.sentiment,
        message=payload.message,
    )
    return res_models.QuickFeedbackResponse(ok=True)


@app.post("/api/webhooks/revenuecat", tags=["Subscription"])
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


# ==================================================================
# Profile — onboarding identity (display name + persistent selfie).
# ==================================================================
@app.get("/api/profile",
         response_model=res_models.UserProfileResponse,
         tags=["Profile"])
def get_profile(user: UserPayload = Depends(ensure_user_exists)):
    """Fetch the two fields the onboarding flow sets. Both may be null if
    the user hasn't finished onboarding yet — splash routes accordingly."""
    db = supabase_admin or supabase
    res = (
        db.table("users")
        .select("display_name, onboarding_selfie_path")
        .eq("id", user.id)
        .maybe_single()
        .execute()
    )
    row = res.data if res else None
    return res_models.UserProfileResponse(
        display_name=(row or {}).get("display_name"),
        onboarding_selfie_path=(row or {}).get("onboarding_selfie_path"),
    )


@app.post("/api/profile",
          response_model=res_models.UserProfileResponse,
          tags=["Profile"])
def upsert_profile(
    payload: req_models.UpsertProfileRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    """Partial update — any non-null field is written. Onboarding calls
    this twice (once after name, once after selfie) so backend doesn't
    block on a half-filled profile."""
    updates: dict = {}
    if payload.display_name is not None:
        updates["display_name"] = payload.display_name
    if payload.onboarding_selfie_path is not None:
        updates["onboarding_selfie_path"] = payload.onboarding_selfie_path
    if not updates:
        raise HTTPException(status_code=400, detail="No fields to update")

    db = supabase_admin or supabase
    db.table("users").update(updates).eq("id", user.id).execute()

    # Return the current full profile so the client has a single source of truth.
    res = (
        db.table("users")
        .select("display_name, onboarding_selfie_path")
        .eq("id", user.id)
        .maybe_single()
        .execute()
    )
    row = (res.data if res else None) or {}
    return res_models.UserProfileResponse(
        display_name=row.get("display_name"),
        onboarding_selfie_path=row.get("onboarding_selfie_path"),
    )


@app.post("/api/profile/name", tags=["Profile"])
def update_display_name(
    payload: req_models.UpdateNameRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    """Legacy endpoint kept for backward compat — use POST /api/profile."""
    db = supabase_admin or supabase
    db.table("users").update({"display_name": payload.display_name}).eq(
        "id", user.id
    ).execute()
    return {"success": True, "display_name": payload.display_name}


# ==================================================================
# Creator handle..
# ==================================================================
def _norm_handle(value: Optional[str]) -> Optional[str]:
    """Normalize a self-reported social handle: trim whitespace, drop a
    leading '@', and collapse an empty result to None (so a cleared
    field stores NULL rather than '')."""
    if value is None:
        return None
    cleaned = value.strip().lstrip("@").strip()
    return cleaned or None


def _norm_platform(value: Optional[str]) -> Optional[str]:
    """Normalize a platform name to a lowercase slug. The client's
    picker sends 'tiktok' / 'instagram' / 'youtube' for the first-class
    options and a free-text name for "Other", so this is intentionally
    NOT whitelisted — any non-empty platform is accepted."""
    if value is None:
        return None
    cleaned = value.strip().lower()
    return cleaned or None


@app.get("/api/creator-handles", tags=["Profile"])
def get_creator_handles(user: UserPayload = Depends(verify_token)):
    """Return the caller's stored creator platform + handle so the
    Settings sheet can pre-fill. Either value may be null."""
    db = supabase_admin or supabase
    res = (
        db.table("users")
        .select("social_platform, social_handle")
        .eq("id", user.id)
        .maybe_single()
        .execute()
    )
    row = (res.data if res else None) or {}
    return {
        "social_platform": row.get("social_platform"),
        "social_handle": row.get("social_handle"),
    }


@app.post("/api/creator-handles", tags=["Profile"])
def update_creator_handles(
    payload: req_models.CreatorHandlesRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    """Store the caller's creator platform + handle.

    A creator leaves this in Settings to be contacted about working
    together. The app does not show it.

    The handle is normalized (trimmed, leading '@' stripped) and the
    platform lowercased (it may be a free-text "Other" platform). A
    cleared handle clears the platform too — a platform with no handle
    is meaningless.
    """
    handle = _norm_handle(payload.social_handle)
    platform = _norm_platform(payload.social_platform)
    if handle is None:
        platform = None
    db = supabase_admin or supabase
    db.table("users").update({
        "social_platform": platform,
        "social_handle": handle,
    }).eq("id", user.id).execute()
    return {"social_platform": platform, "social_handle": handle}


# ==================================================================
# Data — templates and products (admin / debug).
# ==================================================================
@app.get("/api/templates",
         response_model=res_models.LookBundlesResponse,
         tags=["Data"])
def get_templates(
    user: UserPayload = Depends(verify_token),
    locale: str = Depends(resolve_locale),
):
    """Return all renderable templates as LookBundles in the user's
    locale (resolved from Accept-Language), shaped for the Flutter
    client's LookBundle.fromJson contract.

    Derives `is_primary` from archetype_bundles.primary_template_id
    (γ cardinality: when an archetype owns >1 template, exactly one is
    marked primary — the canonical one ResultScreen jumps to).

    `image_asset` falls back to a derived local path
    (`assets/looks/<id>.png`) when the DB row has no image_url; this
    preserves the existing IPA-bundled image flow for the 10 V1 looks
    while letting newly DB-added templates ship their image_url for
    Image.network rendering on the client (see SmartLookImage helper).

    Localization: title/tagline use _pick_text (text fallback). palette
    + application_steps use _pick_jsonb (JSONB fallback that preserves
    deliberately-empty translations). `picks` intentionally NOT
    localized — industry standard (Sephora MX, Glossier MX, etc.)
    keeps brand + product line + shade name as English trademarks; only
    the surrounding marketing copy gets translated.
    """
    db = supabase_admin or supabase
    try:
        # SELECT * picks up the ES columns (title_es / tagline_es /
        # palette_es / application_steps_es) added in migration
        # 20260512000002 automatically — no column list maintenance.
        templates = (
            db.table("templates").select("*").execute().data or []
        )
        # Pull primary_template_id mapping in one query so we can derive
        # is_primary per template without per-row N+1.
        archetype_rows = (
            db.table("archetype_bundles")
            .select("id, primary_template_id")
            .execute()
            .data
            or []
        )
        primary_ids = {
            row["primary_template_id"]
            for row in archetype_rows
            if row.get("primary_template_id")
        }

        looks: list[res_models.LookBundleItem] = []
        for row in templates:
            tid = row["id"]
            # Prefer DB-stored image_url (post-pipeline new templates);
            # fall back to the V1 IPA-bundled local asset path.
            img = row.get("image_url") or f"assets/looks/{tid}.png"
            looks.append(
                res_models.LookBundleItem(
                    id=tid,
                    archetype_id=row.get("archetype_id"),
                    is_primary=tid in primary_ids,
                    # title: localized → display_name → "". The
                    # display_name fallback only fires for very old
                    # template rows that pre-date the curation layer.
                    title=_pick_text(row, "title", locale)
                          or row.get("display_name")
                          or "",
                    tagline=_pick_text(row, "tagline", locale),
                    image_asset=img,
                    palette=[
                        res_models.LookPaletteSwatch(**p)
                        for p in _pick_jsonb(row, "palette", locale, [])
                    ],
                    application_steps=[
                        res_models.LookApplicationStep(**s)
                        for s in _pick_jsonb(row, "application_steps", locale, [])
                    ],
                    # picks NOT localized — see docstring.
                    picks=[
                        res_models.LookProductPick(**pk)
                        for pk in (row.get("picks") or [])
                    ],
                    ai_prompt=row.get("ai_prompt") or "",
                )
            )
        return res_models.LookBundlesResponse(looks=looks)
    except Exception as e:
        print(f"Error fetching templates: {e}")
        return res_models.LookBundlesResponse(looks=[])


@app.get("/api/products", tags=["Data"])
def get_products(
    template_id: Optional[str] = None,
    user: UserPayload = Depends(verify_token),
):
    if template_id:
        return product_finder.get_products_for_template(template_id)
    return product_finder.get_all_products()


# ==================================================================
# Portfolio — user's saved generations.
# ==================================================================
@app.get("/api/generations",
         response_model=List[res_models.GenerationItem],
         tags=["Portfolio"])
def get_generations(user: UserPayload = Depends(verify_token)):
    db = supabase_admin or supabase
    try:
        response = (
            db.table("generations")
            .select(
                "id, result_image_path, original_image_path, is_favorite, created_at, template_id, archetype_id, thumb_preview"
            )
            .eq("user_id", user.id)
            .is_("deleted_at", "null")
            .order("created_at", desc=True)
            .execute()
        )
        rows = response.data or []
        if not rows:
            return []

        result_paths = [row["result_image_path"] for row in rows]
        result_signed = db.storage.from_("generations").create_signed_urls(
            result_paths, 60 * 60 * 24
        )

        original_paths = [row.get("original_image_path") for row in rows]
        has_originals = [p for p in original_paths if p]
        original_signed_map: dict[str, str] = {}
        if has_originals:
            original_signed = db.storage.from_("user_uploads").create_signed_urls(
                has_originals, 60 * 60 * 24
            )
            for path, signed in zip(has_originals, original_signed):
                original_signed_map[path] = signed.get("signedURL")

        items = []
        for row, result_s in zip(rows, result_signed):
            orig_path = row.get("original_image_path")
            items.append(
                res_models.GenerationItem(
                    id=row["id"],
                    image_url=result_s["signedURL"],
                    original_image_url=(
                        original_signed_map.get(orig_path) if orig_path else None
                    ),
                    is_favorite=row.get("is_favorite", False),
                    created_at=row["created_at"],
                    template_id=row.get("template_id"),
                    archetype_id=row.get("archetype_id"),
                    thumb_preview=row.get("thumb_preview"),
                )
            )
        return items
    except Exception as e:
        # Do NOT swallow the failure into an empty list. A transient
        # backend hiccup (Supabase HTTP/2 stale-connection, network
        # blip, signed-URL minting failure) used to land here and
        # `return []` — and the Flutter client treated 200 + [] as
        # "you have no generations", wiping the user's Wardrobe
        # display. Surface the error honestly instead: the client's
        # `loadHistory()` catches non-2xx and PRESERVES its cached
        # history, so the user sees stale-but-real thumbnails rather
        # than a phantom-empty grid.
        print(f"Error fetching generations: {type(e).__name__}: {e}")
        raise HTTPException(
            status_code=500,
            detail="Failed to fetch generations.",
        )


@app.post("/api/generations/{generation_id}/favorite", tags=["Portfolio"])
def toggle_favorite(generation_id: str, user: UserPayload = Depends(verify_token)):
    db = supabase_admin or supabase
    res = (
        db.table("generations")
        .select("is_favorite")
        .eq("id", generation_id)
        .eq("user_id", user.id)
        .is_("deleted_at", "null")
        .maybe_single()
        .execute()
    )
    if not res.data:
        raise HTTPException(status_code=404, detail="Generation not found")
    new_value = not res.data.get("is_favorite", False)
    db.table("generations").update({"is_favorite": new_value}).eq("id", generation_id).eq(
        "user_id", user.id
    ).execute()
    return {"success": True, "is_favorite": new_value}


@app.delete("/api/generations/{generation_id}", tags=["Portfolio"])
def delete_generation(generation_id: str, user: UserPayload = Depends(verify_token)):
    """Soft delete (2026-07-07): stamp deleted_at, keep the row and the
    result image. The list view filters on deleted_at, so the look
    disappears for the user, and which template and input made it stays
    on record. The row and the image go when the account is deleted
    (users FK cascade + _sweep_user_storage).
    """
    db = supabase_admin or supabase
    res = (
        db.table("generations")
        .select("id, deleted_at")
        .eq("id", generation_id)
        .eq("user_id", user.id)
        .maybe_single()
        .execute()
    )
    if not res.data or res.data.get("deleted_at"):
        return {"success": True, "message": "Already deleted"}
    deleted_at = datetime.now(timezone.utc).isoformat()
    db.table("generations").update({"deleted_at": deleted_at}).eq("id", generation_id).eq(
        "user_id", user.id
    ).execute()
    return {"success": True, "message": "Generation deleted"}


# ==================================================================
# Account — Apple App Store Guideline 5.1.1(v) account deletion.
# ==================================================================
def _sweep_user_storage(admin, bucket: str, user_id: str) -> int:
    """Best-effort delete of every object under <user_id>/ in `bucket`.

    Both the `generations` and `user_uploads` buckets key every object
    under a flat "<user_id>/<filename>" path (see ai_painter_gemini.py
    and the Flutter selfie_uploader), so listing that one folder
    catches everything — including try-on selfies that never produced
    a generations row. Paginates because storage list() caps a page at
    100. Returns the count removed; never raises (caller treats the
    sweep as non-blocking).
    """
    removed = 0
    try:
        store = admin.storage.from_(bucket)
        offset = 0
        page = 100
        while True:
            items = store.list(
                path=user_id,
                options={"limit": page, "offset": offset},
            ) or []
            paths = [
                f"{user_id}/{it['name']}"
                for it in items
                if it.get("name")
            ]
            if paths:
                store.remove(paths)
                removed += len(paths)
            if len(items) < page:
                break
            offset += page
    except Exception as e:
        print(f"⚠️ account-delete storage sweep ({bucket}) non-blocking: {e}")
    return removed


@app.delete("/api/account", tags=["Account"])
def delete_account(user: UserPayload = Depends(verify_token)):
    """Permanently delete the caller's account and all personal data.

    Apple App Store Guideline 5.1.1(v): an app that lets users create
    an account must let them delete it from within the app.

    Wipes:
      - every storage object under <user_id>/ in the `generations` and
        `user_uploads` buckets (result images + every selfie);
      - the auth.users identity. Deleting it cascades through the
        public.users FK (ON DELETE CASCADE) to public.users, and from
        there to generations, quiz_results, and referral_codes.

    Deliberately KEPT: credit_pack_purchases rows. They are the
    idempotency ledger for consumable IAP — UNIQUE(rc_transaction_id)
    is what stops a RevenueCat webhook replay from re-granting an
    already-funded pack. Migration 20260524000001 switched that FK to
    ON DELETE SET NULL, so the rows survive the users-row delete with
    user_id = NULL (anonymized — no longer joinable to a person, and
    hidden from every client by the RLS SELECT policy). Unused PAYG
    credits are therefore forfeited on deletion; the client warns the
    user before they confirm.

    The storage sweep is best-effort. The auth-user delete is the
    critical step — a failure there returns 500 so the client can let
    the user retry rather than reporting a delete that did not happen.
    """
    user_id = user.id
    admin = supabase_admin
    if admin is None:
        # Without the service-role client we can neither delete the
        # auth user nor bypass RLS for the storage sweep. Fail loud —
        # never report a delete as done when nothing was removed.
        raise HTTPException(
            status_code=500,
            detail="Account deletion is unavailable. Please try again later.",
        )

    # 1. Best-effort storage sweep (non-blocking).
    gen_removed = _sweep_user_storage(admin, "generations", user_id)
    sel_removed = _sweep_user_storage(admin, "user_uploads", user_id)

    # 2. Critical step: delete the auth identity. Cascades through
    #    public.users to generations / quiz_results / referral_codes;
    #    credit_pack_purchases.user_id is SET NULL (ledger preserved).
    try:
        admin.auth.admin.delete_user(user_id)
    except Exception as e:
        print(f"🔥 account-delete failed for {user_id}: {e}")
        raise HTTPException(
            status_code=500,
            detail="Could not delete account. Please try again.",
        )

    print(
        f"✅ account deleted: {user_id} "
        f"(storage removed: {gen_removed} generations, {sel_removed} uploads)"
    )
    return {"success": True}


# ==================================================================
# Local entry.
# ==================================================================
if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000)

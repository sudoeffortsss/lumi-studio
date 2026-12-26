"""One try-on: a selfie and a look in, a finished photo out."""

from fastapi import APIRouter, Depends, HTTPException, status

from api.auth.security import UserPayload
from api.core.config import settings
from api.core.database import supabase, supabase_admin
from api.deps import ensure_user_exists
from api.schemas import request as req_models
from api.schemas import response as res_models
from api.services import entitlement_manager
from api.services.ai_painter import ai_painter
from api.services.product_finder import product_finder

router = APIRouter()


# ==================================================================
# Generate — selfie → Gemini after-makeup image.
# ==================================================================
@router.post("/api/generate",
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

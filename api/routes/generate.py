"""One try-on: a selfie and a look in, a finished photo out."""

import re
from uuid import uuid4

from fastapi import APIRouter, Depends, HTTPException, status

from api.auth.security import UserPayload
from api.core.config import settings
from api.core.database import supabase, supabase_admin
from api.deps import ensure_user_exists
from api.schemas import request as req_models
from api.schemas import response as res_models
from api.services import entitlement_manager, generation_requests
from api.services.ai_painter import ai_painter
from api.services.product_finder import product_finder

router = APIRouter()


def _is_own_photo(user_id: str, path: str) -> bool:
    """The app uploads to "<user id>/<file name>". The backend reads with a key that
    opens every folder, so nobody else checks this. Only plain names pass, because the
    storage library reads "..%2F" as "../", which leads to somebody else's folder."""
    folder, _, name = path.partition("/")
    return folder == user_id and re.fullmatch(r"\w[\w.-]*", name, re.ASCII) is not None


def _recommendations(template_id: str) -> list[res_models.ProductRecommendation]:
    """Real Sephora-synced rows from the `products` table, matched on the
    template's `product_tags`. product_finder falls back to three products when
    the template has no tags. A tag with nothing in stock adds nothing.
    """
    return [
        res_models.ProductRecommendation(
            id=p.get("id") or "",
            name=p.get("name") or "",
            brand=p.get("brand"),
            image_url=p.get("image_url"),
            purchase_link=p.get("purchase_link"),
            category_tag=p.get("category_tag"),
        )
        for p in product_finder.get_products_for_template(template_id)
    ]


def _same_look_again(db, look: dict, template_id: str) -> res_models.GenerateResponse:
    """The answer to a request that already has its look. No charge."""
    [signed] = db.storage.from_("generations").create_signed_urls(
        [look["result_image_path"]], 60 * 60 * 24
    )
    if not signed.get("signedURL"):  # never a success without a photo to show
        raise HTTPException(status_code=500, detail="Could not open the photo. Please try again.")
    return res_models.GenerateResponse(
        status="success",
        signed_url=signed["signedURL"],
        storage_path=look["result_image_path"],
        generation_id=look["id"],
        is_favorite=look.get("is_favorite", False),
        recommendations=_recommendations(look.get("template_id") or template_id),
    )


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
    if not _is_own_photo(user_id, payload.user_image_path):
        raise HTTPException(status_code=403, detail="That photo is not yours.")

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

    # Versions of the app from before June sent no id. A made-up one cannot show that two
    # requests are copies, but the look counts as used while it is being made.
    payload.client_request_id = payload.client_request_id or str(uuid4())

    # One request id gets one look, however many copies of it arrive.
    try:
        with generation_requests.turn(db, user_id, payload.client_request_id) as look:
            if look:
                print(f"[Generate] user={user_id} → same look {look['id']}, no charge")
                return _same_look_again(db, look, template_id)
            return _make_look(db, user_id, template_id, payload)
    except generation_requests.StillRunning:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="This look is still being made. Please try again in a moment.",
        )


def _make_look(
    db, user_id: str, template_id: str, payload: req_models.GenerateRequest
) -> res_models.GenerateResponse:
    # Entitlement gate: trial + subscribed + usage-cap + credit fallback.
    # BYPASS_CREDITS=true short-circuits ALL gating (dev/staging).
    # consumed_from captures which bucket will fund a successful gen;
    # passed to record_generation below so the right counter (or the
    # credit balance) gets debited. Default "free" applies in the
    # BYPASS path.
    consumed_from = "free"
    if not settings.BYPASS_CREDITS:
        check = entitlement_manager.can_generate(
            user_id,
            being_made=generation_requests.others_being_made(
                db, user_id, payload.client_request_id
            ),
        )
        if not check.allowed:
            # 402 with machine-readable reason. `can_buy_credits=True`
            # tells the client to open the credit-pack window instead of
            # the subscription paywall: for a subscriber at a cap, and
            # for a free user whose trial is used up. `credit_balance`
            # lets the client surface "X credits remaining" hints.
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
            client_request_id=payload.client_request_id,
        )

        recommendations = _recommendations(template_id)

        # The ai_painter does not know the archetype: the client's, else the
        # template's own. Best-effort, the look is already made.
        gen_id = ai_result.get("generation_id")
        try:
            archetype_id = payload.archetype_id
            if archetype_id is None:
                template = (
                    db.table("templates")
                    .select("archetype_id")
                    .eq("id", template_id)
                    .maybe_single()
                    .execute()
                )
                archetype_id = template.data.get("archetype_id") if template else None
            if gen_id and archetype_id:
                db.table("generations").update({"archetype_id": archetype_id}).eq(
                    "id", gen_id
                ).execute()
        except Exception as e:
            print(f"[Generate] archetype not written on {gen_id}: {type(e).__name__}: {e}")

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
            is_favorite=False,
            recommendations=recommendations,
        )
    except HTTPException:
        raise
    except Exception as e:
        # Another copy of this request may have finished first. Then the
        # database refused this one, and its look is the answer.
        look = generation_requests.finished(db, user_id, payload.client_request_id)
        if look:
            return _same_look_again(db, look, template_id)
        print(f"🔥 Generation failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="AI generation failed. Please try again.",
        )

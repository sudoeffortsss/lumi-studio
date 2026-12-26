"""One try-on: a selfie and a look in, a finished photo out."""

from uuid import uuid4

from anyio import CapacityLimiter, to_thread
from fastapi import APIRouter, Depends, HTTPException, status

from api.auth.security import UserPayload
from api.core.config import settings
from api.core.database import supabase_admin
from api.deps import ensure_user_exists, is_own_photo
from api.schemas import request as req_models
from api.schemas import response as res_models
from api.services import entitlement_manager, generation_requests
from api.services.ai_painter import ai_painter
from api.services.product_finder import product_finder

router = APIRouter()

# A look keeps its thread for 10 to 30 seconds, and all other endpoints share 40. With
# threads of their own, looks cannot use those up, however many there are. 80 is how many
# requests Cloud Run sends to one server at a time (api/cloudbuild.yaml).
_threads_for_looks = CapacityLimiter(80)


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


def _same_look_again(
    db, user_id: str, look: dict, template_id: str
) -> res_models.GenerateResponse:
    """The answer to a request that already has its look. No charge."""
    signed = {}
    if is_own_photo(user_id, look["result_image_path"]):  # see get_generations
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
async def generate_image(
    payload: req_models.GenerateRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    # `async` only to choose the threads. All the work is in the plain `def` below.
    return await to_thread.run_sync(_generate, payload, user, limiter=_threads_for_looks)


# Plain `def`, NOT `async def`. This does blocking work end to end: the
# Gemini call (10-30s) plus several sync Supabase reads/writes. On a
# thread it leaves the asyncio event loop free to serve every other
# request. Once this was the route itself, and `async def`: all that
# blocking work ran directly on the event loop, and every other request
# to that instance hung until the look was finished. Never add `async`
# here.
def _generate(
    payload: req_models.GenerateRequest, user: UserPayload
) -> res_models.GenerateResponse:
    user_id = user.id
    db = supabase_admin
    if not is_own_photo(user_id, payload.user_image_path):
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

    # Versions of the app from before June 18 sent no id. A made-up one cannot show that two
    # requests are copies, but the look counts as used while it is being made.
    payload.client_request_id = payload.client_request_id or str(uuid4())

    # One request id gets one look, however many copies of it arrive.
    try:
        with generation_requests.turn(db, user_id, payload.client_request_id) as look:
            if look:
                print(f"[Generate] user={user_id} → same look {look['id']}, no charge")
                return _same_look_again(db, user_id, look, template_id)
            return _make_look(db, user_id, template_id, payload)
    except generation_requests.StillRunning:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="This look is still being made. Please try again in a moment.",
        )
    except generation_requests.LookDeleted:
        raise HTTPException(
            status_code=status.HTTP_410_GONE, detail="This look has been deleted."
        )


def _make_look(
    db, user_id: str, template_id: str, payload: req_models.GenerateRequest
) -> res_models.GenerateResponse:
    # Entitlement gate: trial + subscribed + usage-cap + credit fallback.
    # BYPASS_CREDITS=true short-circuits ALL gating (dev/staging).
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

    try:
        # A direct call: this already runs on a thread, and
        # `ai_painter.generate` is a plain blocking `def`. No `await`,
        # there is no coroutine here.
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

        # Count the look, or take a credit for it. Only fires on success,
        # failed generations do NOT burn quota. BYPASS_CREDITS skips this
        # for parity with the bypassed gate.
        if not settings.BYPASS_CREDITS:
            entitlement_manager.record_generation(user_id)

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
        # database refused this one, and its look is the answer. The same goes
        # for our own look, when it was saved and only its link failed. That
        # one is never counted, which is the user's gain.
        look = generation_requests.finished(db, user_id, payload.client_request_id)
        if look:
            return _same_look_again(db, user_id, look, template_id)
        print(f"🔥 Generation failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="AI generation failed. Please try again.",
        )

"""The survey, and quick feedback on a result."""

from fastapi import APIRouter, Depends, HTTPException

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase, supabase_admin
from api.deps import ensure_user_exists
from api.schemas import request as req_models
from api.schemas import response as res_models
from api.services import entitlement_manager

router = APIRouter()


@router.get("/api/feedback-survey", tags=["Feedback"])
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


@router.post(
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
    try:
        remaining = entitlement_manager.can_generate(user.id).trial_gens_remaining
    except Exception as e:
        # The survey and the bonus are saved. Only this number is missing.
        print(f"[Feedback] no fresh count for user={user.id}: {e}")
        remaining = None
    return res_models.SubmitFeedbackResponse(
        granted_bonus_gens=granted, reason=reason, trial_gens_remaining=remaining
    )


@router.post(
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

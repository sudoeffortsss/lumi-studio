"""Quiz results."""

from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase_admin
from api.deps import ensure_user_exists
from api.schemas import request as req_models
from api.schemas import response as res_models

router = APIRouter()

TEN_YEARS = 10 * 365 * 24 * 60 * 60


# ==================================================================
# Quiz results — persist PSR quiz history.
# ==================================================================
@router.post("/api/quiz-results",
          response_model=res_models.QuizResultItem,
          tags=["Quiz"])
def save_quiz_result(
    payload: req_models.SaveQuizResultRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    db = supabase_admin
    # A result can be sent later, so the phone says when it was taken. The newest one is
    # what the app shows, and a phone's clock can be ahead.
    now = datetime.now(timezone.utc)
    if payload.taken_seconds_ago is None:
        taken_at = min(payload.taken_at or now, now)
    else:
        taken_at = now - timedelta(seconds=min(payload.taken_seconds_ago, TEN_YEARS))
    row = {
        "user_id": user.id,
        "archetype_id": payload.archetype_id,
        "presence": payload.presence,
        "softness": payload.softness,
        "refinement": payload.refinement,
        "taken_at": taken_at.isoformat(),
    }
    res = db.table("quiz_results").insert(row).execute()
    inserted = res.data[0] if res.data else None
    if not inserted:
        raise HTTPException(status_code=500, detail="Failed to save quiz result")
    return res_models.QuizResultItem(**inserted)


@router.get("/api/quiz-results",
         response_model=res_models.QuizResultsResponse,
         tags=["Quiz"])
def list_quiz_results(user: UserPayload = Depends(verify_token)):
    db = supabase_admin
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

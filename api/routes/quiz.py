"""Quiz results."""

from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase, supabase_admin
from api.deps import ensure_user_exists
from api.schemas import request as req_models
from api.schemas import response as res_models

router = APIRouter()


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


@router.get("/api/quiz-results",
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

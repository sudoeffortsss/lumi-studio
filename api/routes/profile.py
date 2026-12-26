"""Name, selfie, and a creator's own social handle."""

from typing import Optional

from fastapi import APIRouter, Depends, HTTPException

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase, supabase_admin
from api.deps import ensure_user_exists
from api.schemas import request as req_models
from api.schemas import response as res_models

router = APIRouter()


# ==================================================================
# Profile — onboarding identity (display name + persistent selfie).
# ==================================================================
@router.get("/api/profile",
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


@router.post("/api/profile",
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


@router.post("/api/profile/name", tags=["Profile"])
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


@router.get("/api/creator-handles", tags=["Profile"])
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


@router.post("/api/creator-handles", tags=["Profile"])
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

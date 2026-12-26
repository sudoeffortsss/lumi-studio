"""A user's saved looks."""

from datetime import datetime, timezone
from typing import List
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase_admin
from api.deps import is_own_photo
from api.schemas import response as res_models

router = APIRouter()


# ==================================================================
# Portfolio — user's saved generations.
# ==================================================================
@router.get("/api/generations",
         response_model=List[res_models.GenerationItem],
         tags=["Portfolio"])
def get_generations(user: UserPayload = Depends(verify_token)):
    db = supabase_admin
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
        # Until 20261226000001 the app's own key could change the paths in a look.
        # One that names somebody else's photo would open it here.
        rows = [
            row
            for row in response.data or []
            if is_own_photo(user.id, row["result_image_path"])
        ]
        if not rows:
            return []

        result_paths = [row["result_image_path"] for row in rows]
        result_signed = db.storage.from_("generations").create_signed_urls(
            result_paths, 60 * 60 * 24
        )

        original_paths = [row.get("original_image_path") for row in rows]
        has_originals = [p for p in original_paths if p and is_own_photo(user.id, p)]
        original_signed_map: dict[str, str] = {}
        if has_originals:
            original_signed = db.storage.from_("user_uploads").create_signed_urls(
                has_originals, 60 * 60 * 24
            )
            for path, signed in zip(has_originals, original_signed):
                original_signed_map[path] = signed.get("signedURL")

        items = []
        for row, result_s in zip(rows, result_signed):
            if not result_s.get("signedURL"):
                # Storage has no such file. There is nothing to show for this
                # look, and the others must still be listed.
                print(f"[Generations] {row['id']} has no photo in storage")
                continue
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


@router.post("/api/generations/{generation_id}/favorite", tags=["Portfolio"])
def toggle_favorite(generation_id: UUID, user: UserPayload = Depends(verify_token)):
    look_id = str(generation_id)
    db = supabase_admin
    res = (
        db.table("generations")
        .select("is_favorite")
        .eq("id", look_id)
        .eq("user_id", user.id)
        .is_("deleted_at", "null")
        .maybe_single()
        .execute()
    )
    if not res:
        raise HTTPException(status_code=404, detail="Generation not found")
    new_value = not res.data.get("is_favorite", False)
    db.table("generations").update({"is_favorite": new_value}).eq("id", look_id).eq(
        "user_id", user.id
    ).execute()
    return {"success": True, "is_favorite": new_value}


@router.delete("/api/generations/{generation_id}", tags=["Portfolio"])
def delete_generation(generation_id: UUID, user: UserPayload = Depends(verify_token)):
    """Soft delete (2026-07-07): stamp deleted_at, keep the row and the
    result image. The list view filters on deleted_at, so the look
    disappears for the user, and which template and input made it stays
    on record. The row and the image go when the account is deleted
    (users FK cascade + _sweep in account.py).
    """
    look_id = str(generation_id)
    db = supabase_admin
    res = (
        db.table("generations")
        .select("id, deleted_at")
        .eq("id", look_id)
        .eq("user_id", user.id)
        .maybe_single()
        .execute()
    )
    if not res or res.data.get("deleted_at"):
        return {"success": True, "message": "Already deleted"}
    deleted_at = datetime.now(timezone.utc).isoformat()
    db.table("generations").update({"deleted_at": deleted_at}).eq("id", look_id).eq(
        "user_id", user.id
    ).execute()
    return {"success": True, "message": "Generation deleted"}

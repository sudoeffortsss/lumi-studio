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


def _selfie_is_still_used(db, user_id: str, look_id: str, path: str) -> bool:
    """The first look is made from the profile photo, and two looks can share
    one selfie."""
    profile = (
        db.table("users")
        .select("onboarding_selfie_path")
        .eq("id", user_id)
        .maybe_single()
        .execute()
    )
    if profile and profile.data["onboarding_selfie_path"] == path:
        return True
    others = (
        db.table("generations")
        .select("id")
        .eq("user_id", user_id)
        .eq("original_image_path", path)
        .neq("id", look_id)
        .is_("deleted_at", "null")
        .limit(1)
        .execute()
    )
    return bool(others.data)


@router.delete("/api/generations/{generation_id}", tags=["Portfolio"])
def delete_generation(generation_id: UUID, user: UserPayload = Depends(verify_token)):
    """Delete a look and its photos: the finished one, the tiny preview, and the
    selfie unless something else still shows it.

    The finished photo goes last, because the list shows every look that has one.
    So after a failure the look is still there to delete again, or nothing of it
    is left to see.

    The row stays without any photo, so it is still known which looks people
    throw away. It keeps its request id, so that a late copy of the request
    cannot make the look again, and charge for it again.
    """
    db = supabase_admin
    look = lambda query: query.eq("id", str(generation_id)).eq("user_id", user.id)
    found = look(
        db.table("generations").select("deleted_at, result_image_path, original_image_path")
    ).maybe_single().execute()
    # Until 2026-12-26 a look was only marked as deleted, and kept its photos.
    if not found or (found.data["deleted_at"] and not found.data["result_image_path"]):
        return {"success": True, "message": "Already deleted"}

    def remove(bucket: str, path: str | None):
        # A row from before 20261226000001 could name a file of somebody else.
        if path and is_own_photo(user.id, path):
            db.storage.from_(bucket).remove([path])

    selfie, photo = found.data["original_image_path"], found.data["result_image_path"]
    is_shared = lambda: _selfie_is_still_used(db, user.id, str(generation_id), selfie)
    try:
        if selfie and not is_shared():
            remove("user_uploads", selfie)
        blank = {"original_image_path": None, "thumb_preview": None}
        look(db.table("generations").update(blank)).execute()
        if selfie and not is_shared():
            # Another look was deleted at the same moment, and each saw the other.
            remove("user_uploads", selfie)
        remove("generations", photo)
        gone = {"result_image_path": None, "deleted_at": datetime.now(timezone.utc).isoformat()}
        look(db.table("generations").update(gone)).execute()
    except Exception as e:
        print(f"Error deleting {generation_id}: {type(e).__name__}: {e}")
        raise HTTPException(
            status_code=500, detail="Could not delete the photo. Please try again."
        )
    return {"success": True, "message": "Generation deleted"}

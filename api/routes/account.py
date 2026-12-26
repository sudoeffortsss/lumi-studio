"""Account deletion."""

from fastapi import APIRouter, Depends, HTTPException

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase_admin

router = APIRouter()


# ==================================================================
# Account — Apple App Store Guideline 5.1.1(v) account deletion.
# ==================================================================
def _sweep_user_storage(admin, bucket: str, user_id: str) -> int:
    """Delete every object under <user_id>/ in `bucket`, and say how many.

    Both the `generations` and `user_uploads` buckets key every object
    under a flat "<user_id>/<filename>" path (see ai_painter_gemini.py
    and the Flutter selfie_uploader), so listing that one folder
    catches everything — including try-on selfies that never produced
    a generations row. list() returns at most 100, and removing a page
    moves the rest up, so this lists from the start each time until
    nothing is left. Raises when files stay behind.
    """
    store = admin.storage.from_(bucket)
    removed = 0
    while files := store.list(path=user_id, options={"limit": 100}):
        gone = store.remove([f"{user_id}/{file['name']}" for file in files])
        if not gone:
            raise RuntimeError(f"{bucket}: none of {len(files)} files were removed")
        removed += len(gone)
    return removed


@router.delete("/api/account", tags=["Account"])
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
    user_id = NULL, and this database no longer says whose they were.
    RevenueCat's own record of the customer is not deleted here. Unused
    PAYG credits are therefore forfeited on deletion; the client warns
    the user before they confirm.

    The photos go first, because once the user is gone nobody can ask
    for them again. If one of them cannot be removed, or the identity
    cannot, the answer is a 500 and the app lets the user try again.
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

    try:
        photos = sum(
            _sweep_user_storage(admin, bucket, user_id)
            for bucket in ("generations", "user_uploads")
        )
        # Cascades through public.users to generations / quiz_results /
        # referral_codes; credit_pack_purchases.user_id is SET NULL
        # (ledger preserved).
        admin.auth.admin.delete_user(user_id)
    except Exception as e:
        print(f"🔥 account-delete failed for {user_id}: {type(e).__name__}: {e}")
        raise HTTPException(
            status_code=500,
            detail="Could not delete account. Please try again.",
        )

    print(f"✅ account deleted: {user_id} ({photos} photos removed)")
    return {"success": True}

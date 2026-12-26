"""Account deletion."""

from fastapi import APIRouter, Depends, HTTPException

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase_admin

router = APIRouter()


# ==================================================================
# Account — Apple App Store Guideline 5.1.1(v) account deletion.
# ==================================================================
def _sweep_user_storage(admin, bucket: str, user_id: str) -> int:
    """Best-effort delete of every object under <user_id>/ in `bucket`.

    Both the `generations` and `user_uploads` buckets key every object
    under a flat "<user_id>/<filename>" path (see ai_painter_gemini.py
    and the Flutter selfie_uploader), so listing that one folder
    catches everything — including try-on selfies that never produced
    a generations row. Paginates because storage list() caps a page at
    100. Returns the count removed; never raises (caller treats the
    sweep as non-blocking).
    """
    removed = 0
    try:
        store = admin.storage.from_(bucket)
        offset = 0
        page = 100
        while True:
            items = store.list(
                path=user_id,
                options={"limit": page, "offset": offset},
            ) or []
            paths = [
                f"{user_id}/{it['name']}"
                for it in items
                if it.get("name")
            ]
            if paths:
                store.remove(paths)
                removed += len(paths)
            if len(items) < page:
                break
            offset += page
    except Exception as e:
        print(f"⚠️ account-delete storage sweep ({bucket}) non-blocking: {e}")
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
    user_id = NULL (anonymized — no longer joinable to a person, and
    hidden from every client by the RLS SELECT policy). Unused PAYG
    credits are therefore forfeited on deletion; the client warns the
    user before they confirm.

    The storage sweep is best-effort. The auth-user delete is the
    critical step — a failure there returns 500 so the client can let
    the user retry rather than reporting a delete that did not happen.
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

    # 1. Best-effort storage sweep (non-blocking).
    gen_removed = _sweep_user_storage(admin, "generations", user_id)
    sel_removed = _sweep_user_storage(admin, "user_uploads", user_id)

    # 2. Critical step: delete the auth identity. Cascades through
    #    public.users to generations / quiz_results / referral_codes;
    #    credit_pack_purchases.user_id is SET NULL (ledger preserved).
    try:
        admin.auth.admin.delete_user(user_id)
    except Exception as e:
        print(f"🔥 account-delete failed for {user_id}: {e}")
        raise HTTPException(
            status_code=500,
            detail="Could not delete account. Please try again.",
        )

    print(
        f"✅ account deleted: {user_id} "
        f"(storage removed: {gen_removed} generations, {sel_removed} uploads)"
    )
    return {"success": True}

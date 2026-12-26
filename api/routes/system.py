"""Health check and the daily product sync."""

from fastapi import APIRouter, HTTPException, Header

router = APIRouter()


# ==================================================================
# System
# ==================================================================
@router.get("/health", tags=["System"])
def health_check():
    return {"status": "ok", "message": "beauty_persona API is running."}


@router.post("/admin/sync-sephora", tags=["System"])
def admin_sync_sephora(x_cron_token: str = Header(default="")):
    """Cloud Scheduler trigger — daily Sephora product sync."""
    import os
    expected = os.environ.get("CRON_TOKEN", "")
    if not expected or x_cron_token != expected:
        raise HTTPException(status_code=403, detail="Invalid cron token")
    from api.admin_tools.sync_sephora import fetch_and_sync_products
    fetch_and_sync_products()
    return {"status": "ok"}

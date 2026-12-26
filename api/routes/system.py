"""Health check and the daily product sync."""

from fastapi import APIRouter, HTTPException, Header

from api.core.config import settings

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
    if not settings.CRON_TOKEN or x_cron_token != settings.CRON_TOKEN:
        raise HTTPException(status_code=403, detail="Invalid cron token")
    from api.admin_tools.sync_sephora import fetch_and_sync_products
    fetch_and_sync_products()
    return {"status": "ok"}

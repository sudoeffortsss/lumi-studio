"""Referral codes."""

from fastapi import APIRouter, Depends, HTTPException

from api.auth.security import UserPayload
from api.deps import ensure_user_exists
from api.schemas import request as req_models
from api.schemas import response as res_models
from api.services.referral_manager import referral_manager

router = APIRouter()


# ==================================================================
# Growth — referral codes.
# ==================================================================
@router.post("/api/redeem",
          response_model=res_models.RedeemResponse,
          tags=["Growth"])
def redeem_code(
    payload: req_models.RedeemRequest,
    user: UserPayload = Depends(ensure_user_exists),
):
    result = referral_manager.redeem_code(user.id, payload.code)
    if not result["success"]:
        raise HTTPException(status_code=400, detail=result["message"])
    return result


@router.post("/api/referral/my-code", tags=["Growth"])
def get_my_referral_code(user: UserPayload = Depends(ensure_user_exists)):
    result = referral_manager.get_or_create_my_code(user.id)
    if not result["success"]:
        raise HTTPException(status_code=500, detail=result["message"])
    return result

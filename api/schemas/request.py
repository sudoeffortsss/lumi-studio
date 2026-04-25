# api/schemas/request.py
from pydantic import BaseModel, Field


# --- 1. Generate (core) ---
class GenerateRequest(BaseModel):
    """Selfie → after-makeup image.

    The PSR archetype (psr_hlh, psr_hhh, ...) drives which prompt Gemini uses.
    Backend resolves archetype_id → template_id → templates.ai_prompt.
    """
    user_image_path: str = Field(..., description="Path under user_uploads bucket, format: {user_id}/{filename}")
    archetype_id: str = Field(..., description="PSR octant ID, e.g. 'psr_hhh'")


# --- 2. Redeem referral code ---
class RedeemRequest(BaseModel):
    code: str = Field(..., min_length=3, description="User-entered referral code")


# --- 3. Update display name ---
class UpdateNameRequest(BaseModel):
    display_name: str = Field(..., min_length=1, max_length=50)


# --- 3a. Onboarding profile (name + selfie). Any field may be null for
#         partial updates (e.g. save name first, selfie later). ---
class UpsertProfileRequest(BaseModel):
    display_name: str | None = Field(None, min_length=1, max_length=50)
    onboarding_selfie_path: str | None = Field(None, max_length=500)


# --- 4. Save a quiz result ---
class SaveQuizResultRequest(BaseModel):
    """A completed PSR quiz. Matches lib/app/models/persona_result.dart shape."""
    archetype_id: str = Field(..., description="Resulting PSR octant, e.g. 'psr_hhh'")
    presence: float = Field(..., ge=0.0, le=1.0)
    softness: float = Field(..., ge=0.0, le=1.0)
    refinement: float = Field(..., ge=0.0, le=1.0)
    taken_at: str | None = Field(None, description="ISO-8601; server fills if absent")

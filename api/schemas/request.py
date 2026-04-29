# api/schemas/request.py
from pydantic import BaseModel, Field


# --- 1. Generate (core) ---
class GenerateRequest(BaseModel):
    """Selfie → after-makeup image.

    Resolution priority for the Gemini prompt:
      1. `template_id` (preferred) — direct lookup in templates.ai_prompt.
         Sent by Gallery's per-template try-on flow and by the
         post-2026-04-27 Result CTA / Today's Edit (which now sends
         the look's template id explicitly).
      2. `archetype_id` (fallback) — used only when template_id is
         absent. Resolved via archetype_bundles.primary_template_id
         (γ canonical) → templates.ai_prompt. Kept for backward-
         compatibility with older clients during rollout.

    `archetype_id` is also persisted on `generations.archetype_id` for
    analytics ("which persona did this user try"); it does NOT need
    to match the template's underlying archetype binding.
    """
    user_image_path: str = Field(..., description="Path under user_uploads bucket, format: {user_id}/{filename}")
    archetype_id: str | None = Field(
        None,
        description="PSR octant ID for analytics tracking (e.g. 'psr_hhh'). "
                    "Used as a fallback prompt source when template_id is absent.",
    )
    template_id: str | None = Field(
        None,
        description="Direct template id (e.g. 'editorial_burgundy_v1'). "
                    "Takes priority over archetype_id for prompt resolution.",
    )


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

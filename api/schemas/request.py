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
    client_request_id: str | None = Field(
        None,
        description="Client-generated idempotency key. If a generation for "
                    "this (user, client_request_id) already exists, the "
                    "backend returns it WITHOUT re-generating or re-charging "
                    "— guards a replayed POST from double-charging.",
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


# --- 3b. Submit in-trial feedback survey ---
class SubmitFeedbackRequest(BaseModel):
    """In-trial dissatisfaction survey submission. Completing it grants a
    one-time +2 trial generations (server-enforced, idempotent).

    `answers` is the structured MCQ payload keyed by question id
    (e.g. {"q1": ["result_not_me", "products"], "d1": [...]}); the
    client owns the id vocabulary. `message` is the single free-text
    "message to the makers" box. Kept schema-loose on purpose so adding
    a survey question never requires a backend deploy.
    """
    answers: dict = Field(
        default_factory=dict,
        description="Structured MCQ answers keyed by question id",
    )
    message: str | None = Field(
        None, max_length=4000, description="Free-text message to the makers (optional)"
    )


# --- 4. Save a quiz result ---
class SaveQuizResultRequest(BaseModel):
    """A completed PSR quiz. Matches lib/app/models/persona_result.dart shape."""
    archetype_id: str = Field(..., description="Resulting PSR octant, e.g. 'psr_hhh'")
    presence: float = Field(..., ge=0.0, le=1.0)
    softness: float = Field(..., ge=0.0, le=1.0)
    refinement: float = Field(..., ge=0.0, le=1.0)
    taken_at: str | None = Field(None, description="ISO-8601; server fills if absent")


# --- 5. PAYG credit pack purchase (V1.0.1) ---
class PurchaseCreditPackRequest(BaseModel):
    """Client confirms a successful Apple consumable IAP purchase via
    RevenueCat. Server validates the transaction by triggering an RC
    sync (which fetches non_subscriptions and idempotently grants).

    Both fields are informational; the actual grant is driven by RC's
    non_subscriptions list (anti-spoof). A malicious client posting a
    fabricated rc_transaction_id can't inflate balance because that
    transaction won't appear in RC's response.
    """
    product_id: str = Field(
        ...,
        description="Credit pack SKU. One of: tm_credits_5_199, "
                    "tm_credits_20_499, tm_credits_50_999",
    )
    rc_transaction_id: str = Field(
        ...,
        description="RevenueCat transaction identifier returned by "
                    "Purchases.purchaseStoreProduct "
                    "(StoreTransaction.transactionIdentifier).",
    )


# --- 6. Creator social handle ---
class CreatorHandlesRequest(BaseModel):
    """Self-reported creator identity — the one platform the user
    creates on plus their handle there. A filled handle flags a Lumi
    user as a content creator (see POST /api/creator-handles).

    Both fields optional; a null/empty handle clears the pair. The
    platform is a free-text slug ('tiktok' / 'instagram' / 'youtube'
    from the picker, or an "Other" platform the user typed) — the
    server lowercases it; the handle is normalized (trimmed, leading
    '@' stripped)."""
    social_platform: str | None = Field(None, max_length=30)
    social_handle: str | None = Field(None, max_length=60)

# api/schemas/response.py
from typing import Optional, List
from pydantic import BaseModel, Field
from datetime import datetime


# --- 1. Archetype bundle (what the Flutter client consumes) ---
# 2026-05-12: trimmed to id/title/subtitle/aboutYou. Pick + FocusRow
# classes removed entirely (were only used by ArchetypeBundle.picks/
# focus, which themselves were dead code — see
# supabase/migrations/20260512000003_drop_archetype_bundle_legacy.sql).
# The LookBundle equivalents (LookProductPick, LookApplicationStep) are
# the live ones at the template level.
class ArchetypeBundle(BaseModel):
    id: str = Field(..., description="PSR octant key, e.g. 'psr_hhh'")
    title: str
    subtitle: str
    aboutYou: str


class ArchetypeBundlesResponse(BaseModel):
    schemaVersion: int = 1
    bundles: List[ArchetypeBundle]


# --- 3b. Look bundle (the renderable template with curation) ---
# Mirrors the Flutter LookBundle.fromJson contract. Field names use
# snake_case to match the existing assets/look_bundles.json shape so the
# client parser is unchanged whether data comes from bundle or API.
class ShadeAlternative(BaseModel):
    """One shade-precise Sephora SKU surfaced under an anatomy in the
    Shop the Vibe section. Written by an offline step (see
    tools/shade_match.py): top-N matches per
    (template, anatomy) below the ΔE threshold, sorted by perceptual
    distance ascending."""
    brand: str = ""
    shade_name: str = ""
    purchase_link: str = ""
    image_url: Optional[str] = None
    swatch_hex: Optional[str] = None
    delta_e: float = 0.0


class LookPaletteSwatch(BaseModel):
    hex: str
    name: str = ""
    # Optional Sephora-shade attribution from the offline matching step
    # (tools/shade_match.py). Absent when the
    # CIEDE2000 nearest-shade match exceeded the perceptual threshold.
    brand: Optional[str] = None
    shade_name: Optional[str] = None
    purchase_link: Optional[str] = None
    # Top-N (currently top-2) shade-precise SKUs for this anatomy. The
    # client's Shop the Vibe section reads from here directly. Empty
    # when no shade passed the ΔE threshold.
    alternatives: List[ShadeAlternative] = []


class LookApplicationStep(BaseModel):
    icon: str = ""
    label: str
    instruction: str = ""


class LookProductPick(BaseModel):
    slot: str = ""
    brand: str = ""
    name: str = ""
    accent: str
    sephora_sku: Optional[str] = None


class LookBundleItem(BaseModel):
    id: str
    archetype_id: Optional[str] = None
    is_primary: bool = False
    title: str = ""
    tagline: str = ""
    image_asset: str = ""
    palette: List[LookPaletteSwatch] = []
    application_steps: List[LookApplicationStep] = []
    picks: List[LookProductPick] = []
    ai_prompt: str = ""


class LookBundlesResponse(BaseModel):
    schemaVersion: int = 1
    looks: List[LookBundleItem]


# --- 4. Generate response ---
class ProductRecommendation(BaseModel):
    id: str
    name: str
    brand: Optional[str] = None
    image_url: Optional[str] = None
    purchase_link: Optional[str] = None
    # Drives client-side anatomy bucketing in FullLookScreen's Shop the
    # Vibe section (post-2026-05-11 redesign). Values are the raw
    # category_tag strings synced from Sephora (e.g. "red_lipstick",
    # "brow_pencil"). Nullable for back-compat with legacy mock rows.
    category_tag: Optional[str] = None


class GenerateResponse(BaseModel):
    status: str = "success"
    signed_url: Optional[str] = Field(None, description="1-hr signed URL of after image")
    storage_path: Optional[str] = Field(None, description="Permanent Supabase Storage path")
    generation_id: Optional[str] = None
    is_favorite: bool = False
    recommendations: List[ProductRecommendation] = []
    error_message: Optional[str] = None


# --- 5. Redeem ---
class RedeemResponse(BaseModel):
    success: bool
    new_balance: int
    message: str


# --- 6. Portfolio item ---
class GenerationItem(BaseModel):
    id: str
    image_url: str
    original_image_url: Optional[str] = None
    is_favorite: bool = False
    created_at: datetime
    # template_id is the render key (post-2026-04-27 canonical) — needed
    # so the Flutter Wardrobe can reverse-lookup the LookBundle for this
    # generation and route taps into FullLookScreen with the matching
    # palette / steps / picks. archetype_id stays for analytics + a
    # graceful fallback when template_id is missing on legacy rows.
    template_id: Optional[str] = None
    archetype_id: Optional[str] = None
    # thumb_preview is a tiny base64 WebP (~100 bytes) the client paints
    # as an instant LQIP placeholder behind the thumbnail, so a re-decode
    # after an iOS image-cache clear shows a blurred stand-in, not cream.
    thumb_preview: Optional[str] = None


# --- 7a. User profile (onboarding state) ---
class UserProfileResponse(BaseModel):
    display_name: Optional[str] = None
    onboarding_selfie_path: Optional[str] = None


# --- 7b. Feedback submission result ---
class SubmitFeedbackResponse(BaseModel):
    """Outcome of one FULL-survey submission.

    Re-scoped 2026-07-21 to the one-time +10 model. `reason` is passed
    through from the grant_feedback_bonus RPC verbatim, never re-derived
    in Python: already_submitted and unknown_user both share
    granted_bonus_gens == 0 and the client shows different copy for each.
    """
    granted_bonus_gens: int
    # granted           — the +10 was just added (first-ever submission)
    # already_submitted — the survey was already completed once; nothing granted
    # unknown_user      — no users row for this id (internal error state)
    reason: str
    trial_gens_remaining: Optional[int] = None


# --- 7c. Quick (result-page) feedback ---
class QuickFeedbackResponse(BaseModel):
    """Ack for the result-page quick-feedback capsule. Never grants
    anything and never touches feedback_submitted_at, so there is no
    reward or entitlement field to return."""
    ok: bool = True


# --- 7. Quiz result (persisted) ---
class QuizResultItem(BaseModel):
    id: str
    archetype_id: str
    presence: float
    softness: float
    refinement: float
    taken_at: datetime


class QuizResultsResponse(BaseModel):
    results: List[QuizResultItem]

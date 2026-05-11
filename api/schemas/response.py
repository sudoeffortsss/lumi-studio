# api/schemas/response.py
from typing import Optional, List
from pydantic import BaseModel, Field
from datetime import datetime


# --- 1. Product pick (one of 4 per archetype) ---
class Pick(BaseModel):
    slot: str = Field(..., description="Lips / Eyes / Cheeks / Brows")
    productId: str
    name: str = ""
    brand: str = ""
    imageUrl: str = ""
    purchaseLink: str = ""
    shade: str
    hex: str


# --- 2. Focus row (one of 4 per archetype) ---
class FocusRow(BaseModel):
    icon: str
    label: str
    detail: str


# --- 3. Archetype bundle (what the Flutter client consumes) ---
class ArchetypeBundle(BaseModel):
    id: str = Field(..., description="PSR octant key, e.g. 'psr_hhh'")
    title: str
    subtitle: str
    aboutYou: str
    focus: List[FocusRow]
    picks: List[Pick]
    imagePrompt: str = Field("", description="Inline prompt; may be empty if templateId is set")
    templateId: Optional[str] = Field(None, description="FK into templates.id — prompt source")


class ArchetypeBundlesResponse(BaseModel):
    schemaVersion: int = 1
    bundles: List[ArchetypeBundle]


# --- 3b. Look bundle (the renderable template with curation) ---
# Mirrors the Flutter LookBundle.fromJson contract. Field names use
# snake_case to match the existing assets/look_bundles.json shape so the
# client parser is unchanged whether data comes from bundle or API.
class LookPaletteSwatch(BaseModel):
    hex: str
    name: str = ""
    # Optional Sephora-shade attribution populated by the palette_sample
    # pipeline (tools/archetypes/palette_sample.py). Absent when the
    # CIEDE2000 nearest-shade match exceeded the perceptual threshold.
    brand: Optional[str] = None
    shade_name: Optional[str] = None
    purchase_link: Optional[str] = None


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


# --- 7a. User profile (onboarding state) ---
class UserProfileResponse(BaseModel):
    display_name: Optional[str] = None
    onboarding_selfie_path: Optional[str] = None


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

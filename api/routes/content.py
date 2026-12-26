"""What the app shows: persona text, looks, and products."""

from typing import Optional

from fastapi import APIRouter, Depends

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase, supabase_admin
from api.deps import pick_jsonb, pick_text, resolve_locale
from api.schemas import response as res_models
from api.services.product_finder import product_finder

router = APIRouter()


# ==================================================================
# Archetype bundles — 8 PSR octant bundles; Flutter's remote overlay.
# ==================================================================
@router.get("/api/archetype-bundles",
         response_model=res_models.ArchetypeBundlesResponse,
         tags=["Content"])
def get_archetype_bundles(
    user: UserPayload = Depends(verify_token),
    locale: str = Depends(resolve_locale),
):
    """Return all 8 archetype bundles in the user's locale (resolved
    from Accept-Language). Flutter's RemoteArchetypeSource consumes
    this; on failure the app falls back to the shipped seed (EN).
    """
    db = supabase_admin or supabase
    # Explicit column list (not SELECT *) so dropping legacy columns
    # (schema_version, focus, picks, template_id, image_prompt — see
    # migration 20260512000003) doesn't accidentally surface them.
    # ES columns added 2026-05-12 via migration 20260512000002;
    # pick_text handles NULL → EN fallback per-row.
    rows = db.table("archetype_bundles").select(
        "id, title, subtitle, about_you, title_es, subtitle_es, about_you_es"
    ).execute().data or []
    bundles = [
        res_models.ArchetypeBundle(
            id=row["id"],
            title=pick_text(row, "title", locale),
            subtitle=pick_text(row, "subtitle", locale),
            aboutYou=pick_text(row, "about_you", locale),
        )
        for row in rows
    ]
    return res_models.ArchetypeBundlesResponse(bundles=bundles)


# ==================================================================
# Looks and products.
# ==================================================================
@router.get("/api/templates",
         response_model=res_models.LookBundlesResponse,
         tags=["Data"])
def get_templates(
    user: UserPayload = Depends(verify_token),
    locale: str = Depends(resolve_locale),
):
    """Return all renderable templates as LookBundles in the user's
    locale (resolved from Accept-Language), shaped for the Flutter
    client's LookBundle.fromJson contract.

    Derives `is_primary` from archetype_bundles.primary_template_id
    (γ cardinality: when an archetype owns >1 template, exactly one is
    marked primary — the canonical one ResultScreen jumps to).

    `image_asset` is the row's image_url. A row without one gets the old
    bundled path (`assets/looks/<id>.png`), which the app no longer
    ships, so SmartLookImage shows a plain cream tile.

    Localization: title/tagline use pick_text (text fallback). palette
    + application_steps use pick_jsonb (JSONB fallback that preserves
    deliberately-empty translations). `picks` intentionally NOT
    localized — industry standard (Sephora MX, Glossier MX, etc.)
    keeps brand + product line + shade name as English trademarks; only
    the surrounding marketing copy gets translated.
    """
    db = supabase_admin or supabase
    try:
        # Named columns, because the row also holds ai_prompt. That one is for
        # the model, and a copy of it used to go to every phone.
        templates = (
            db.table("templates")
            .select(
                "id, archetype_id, image_url, display_name, picks, "
                "title, tagline, palette, application_steps, "
                "title_es, tagline_es, palette_es, application_steps_es"
            )
            .execute()
            .data
            or []
        )
        # Pull primary_template_id mapping in one query so we can derive
        # is_primary per template without per-row N+1.
        archetype_rows = (
            db.table("archetype_bundles")
            .select("id, primary_template_id")
            .execute()
            .data
            or []
        )
        primary_ids = {
            row["primary_template_id"]
            for row in archetype_rows
            if row.get("primary_template_id")
        }

        looks: list[res_models.LookBundleItem] = []
        for row in templates:
            tid = row["id"]
            # See image_asset in the docstring.
            img = row.get("image_url") or f"assets/looks/{tid}.png"
            looks.append(
                res_models.LookBundleItem(
                    id=tid,
                    archetype_id=row.get("archetype_id"),
                    is_primary=tid in primary_ids,
                    # title: localized → display_name → "". The
                    # display_name fallback only fires for very old
                    # template rows that pre-date the curation layer.
                    title=pick_text(row, "title", locale)
                          or row.get("display_name")
                          or "",
                    tagline=pick_text(row, "tagline", locale),
                    image_asset=img,
                    palette=[
                        res_models.LookPaletteSwatch(**p)
                        for p in pick_jsonb(row, "palette", locale, [])
                    ],
                    application_steps=[
                        res_models.LookApplicationStep(**s)
                        for s in pick_jsonb(row, "application_steps", locale, [])
                    ],
                    # picks NOT localized — see docstring.
                    picks=[
                        res_models.LookProductPick(**pk)
                        for pk in (row.get("picks") or [])
                    ],
                )
            )
        return res_models.LookBundlesResponse(looks=looks)
    except Exception as e:
        print(f"Error fetching templates: {e}")
        return res_models.LookBundlesResponse(looks=[])


@router.get("/api/products", tags=["Data"])
def get_products(
    template_id: Optional[str] = None,
    user: UserPayload = Depends(verify_token),
):
    if template_id:
        return product_finder.get_products_for_template(template_id)
    return product_finder.get_all_products()

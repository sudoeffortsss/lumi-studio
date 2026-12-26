"""What several routes share: the caller's language, the user row behind a token, and whose
photo a path is."""

import re
from typing import Optional

from fastapi import Depends, Header

from api.auth.security import UserPayload, get_current_user as verify_token
from api.core.database import supabase_admin


# ==================================================================
# i18n — locale negotiation + per-row fallback helpers for the
# content endpoints (/api/archetype-bundles, /api/templates).
#
# Architecture (decided 2026-05-12): EN columns are source-of-truth;
# *_es columns are optional. Client sends Accept-Language; server
# resolves to a single supported locale; per-row fallback returns
# the localized value when present and falls through to EN otherwise.
# ==================================================================
SUPPORTED_LOCALES = ("en", "es")


DEFAULT_LOCALE = "en"


def resolve_locale(accept_language: Optional[str] = Header(None)) -> str:
    """Pick the best supported locale from the Accept-Language header.

    Accepts standard HTTP format ("es-MX, es;q=0.9, en;q=0.7"). Walks
    the priority list left-to-right (ignoring q-values for simplicity
    — the Flutter client sends a single preference, not a priority
    list) and returns the first match in SUPPORTED_LOCALES. Primary-tag
    matching only: "es-MX" → "es". Defaults to DEFAULT_LOCALE when the
    header is missing or carries no supported language.
    """
    if not accept_language:
        return DEFAULT_LOCALE
    for part in accept_language.split(","):
        tag = part.split(";")[0].strip().lower()
        primary = tag.split("-")[0]
        if primary in SUPPORTED_LOCALES:
            return primary
    return DEFAULT_LOCALE


def pick_text(row: dict, field: str, locale: str) -> str:
    """Localized text value with fallback to EN.

    Triggers fallback on both NULL and empty-string ES — empty in the
    DB is treated as "not yet translated" rather than "deliberately
    empty translation", which matches how a content-management UI
    typically saves an unchanged field.
    """
    if locale != "en":
        loc_val = row.get(f"{field}_{locale}")
        if loc_val:
            return loc_val
    return row.get(field) or ""


def pick_jsonb(row: dict, field: str, locale: str, default=None):
    """Localized JSONB value with fallback to EN.

    Only NULL triggers fallback — deliberately-empty translations
    (`[]` or `{}`) are respected. This matters for content like
    palette_es, where swatch names can be left empty on purpose while the
    hex codes stay (still a valid translation, just empty).
    """
    if locale != "en":
        loc_val = row.get(f"{field}_{locale}")
        if loc_val is not None:
            return loc_val
    en_val = row.get(field)
    return en_val if en_val is not None else default


# ==================================================================
# Auth helper: auto-create a users row on first hit (anonymous signin).
# ==================================================================
def _locale_country(accept_language: Optional[str]) -> tuple[Optional[str], Optional[str]]:
    """(locale_raw, country) from an Accept-Language header.

    "es-SV,es;q=0.9" → ("es-SV", "SV"). Region-generic tags like
    "es-419" (Latin America) yield ("es-419", None) — keep the raw tag,
    derive no country. This is the zero-friction country source for
    per-market analytics (no GPS, no permission prompt); RevenueCat
    storefront can overwrite `country` for buyers later.
    """
    if not accept_language:
        return None, None
    raw = accept_language.split(",")[0].split(";")[0].strip()
    if not raw:
        return None, None
    for part in raw.replace("_", "-").split("-")[1:]:
        if len(part) == 2 and part.isalpha():
            return raw, part.upper()
    return raw, None


def ensure_user_exists(
    user: UserPayload = Depends(verify_token),
    accept_language: Optional[str] = Header(None),
) -> UserPayload:
    db = supabase_admin
    locale_raw, country = _locale_country(accept_language)
    res = db.table("users").select("id, country, locale_raw").eq("id", user.id).execute()
    if not res.data:
        try:
            # The trial columns are left alone here. entitlement_manager sets
            # them.
            new_row = {"id": user.id}
            if locale_raw:
                new_row["locale_raw"] = locale_raw
            if country:
                new_row["country"] = country
            try:
                auth_user = supabase_admin.auth.admin.get_user_by_id(user.id)
                name = (auth_user.user.user_metadata or {}).get("display_name")
                if name:
                    new_row["display_name"] = name
            except Exception:
                pass
            db.table("users").insert(new_row).execute()
            print(f"🆕 Auto-created user row for {user.id}")
        except Exception as e:
            if "duplicate" not in str(e).lower():
                raise
    else:
        # Backfill / refresh the locale-derived fields when they changed
        # (device region switch, or rows created before the column
        # existed). Never null-out a previously known value, and never
        # block the request on a failed side-write.
        row = res.data[0]
        updates = {}
        if locale_raw and locale_raw != row.get("locale_raw"):
            updates["locale_raw"] = locale_raw
        if country and country != row.get("country"):
            updates["country"] = country
        if updates:
            try:
                db.table("users").update(updates).eq("id", user.id).execute()
            except Exception as e:
                print(f"⚠️ locale/country backfill non-blocking: {e}")
    return user


def is_own_photo(user_id: str, path: str) -> bool:
    """The app uploads to "<user id>/<file name>". The backend works with a key that
    opens every folder, so nobody else checks this. Only plain names pass, because the
    storage library reads "..%2F" as "../", which leads to somebody else's folder."""
    folder, _, name = path.partition("/")
    return folder == user_id and re.fullmatch(r"\w[\w.-]*", name, re.ASCII) is not None

"""Perceptual color matching — find the closest Sephora shade to a
sampled palette hex.

Uses CIEDE2000 (ΔE 2000), the modern perceptual color difference
formula. Lower ΔE = closer to identical *as a human eye perceives it*.
Rule-of-thumb thresholds:
    < 1.0   imperceptible
    < 2.3   "just noticeable difference" (JND)
    < 5     clearly perceptible but related
    > 5     visibly different colors
    > 10    different color families

We default to threshold 8: above that we surface "no good match"
upstream so the UI hides the brand/shade row rather than mislead.

Why ΔE 2000 (not simple Lab Euclidean / ΔE 76): blue–purple distances
under ΔE 76 over-report (humans actually perceive those colors as
closer than the math says). For lip shades (red–pink–burgundy axis)
the difference matters — ΔE 76 would let "Soft Pink" win over
"Burgundy Wine" when matching a #5B0F1A target, because the
mathematical distance happens to be similar despite the obvious
perceptual gulf.

Pure-numpy implementation — no scikit-image dependency.
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Optional

import numpy as np


# ---------- sRGB → Lab ----------

# sRGB → XYZ (D65) matrix.
_M_RGB_TO_XYZ = np.array([
    [0.4124564, 0.3575761, 0.1804375],
    [0.2126729, 0.7151522, 0.0721750],
    [0.0193339, 0.1191920, 0.9503041],
])
# D65 reference white in XYZ.
_D65 = np.array([0.95047, 1.00000, 1.08883])
_DELTA = 6 / 29


def _srgb_gamma_decode(c: np.ndarray) -> np.ndarray:
    """Undo sRGB's piecewise gamma so we have linear-light RGB."""
    return np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)


def _xyz_to_lab_f(t: np.ndarray) -> np.ndarray:
    """Lab's piecewise nonlinear stretch."""
    return np.where(
        t > _DELTA ** 3,
        np.cbrt(t),
        t / (3 * _DELTA ** 2) + 4 / 29,
    )


def hex_to_lab(hex_str: str) -> tuple[float, float, float]:
    """`#RRGGBB` -> CIE Lab (L, a, b) under D65/2°."""
    s = hex_str.lstrip("#")
    rgb = np.array([int(s[i:i + 2], 16) / 255.0 for i in (0, 2, 4)])
    rgb_lin = _srgb_gamma_decode(rgb)
    xyz = _M_RGB_TO_XYZ @ rgb_lin
    f = _xyz_to_lab_f(xyz / _D65)
    L = 116 * f[1] - 16
    a = 500 * (f[0] - f[1])
    b = 200 * (f[1] - f[2])
    return float(L), float(a), float(b)


# ---------- CIEDE2000 ----------

def delta_e_2000(hex1: str, hex2: str) -> float:
    """CIEDE2000 distance between two `#RRGGBB` colors. Returns >= 0."""
    L1, a1, b1 = hex_to_lab(hex1)
    L2, a2, b2 = hex_to_lab(hex2)

    C1 = math.hypot(a1, b1)
    C2 = math.hypot(a2, b2)
    C_avg = (C1 + C2) / 2

    G = 0.5 * (1 - math.sqrt(C_avg ** 7 / (C_avg ** 7 + 25 ** 7)))
    a1p = (1 + G) * a1
    a2p = (1 + G) * a2

    C1p = math.hypot(a1p, b1)
    C2p = math.hypot(a2p, b2)

    h1p = math.degrees(math.atan2(b1, a1p)) % 360
    h2p = math.degrees(math.atan2(b2, a2p)) % 360

    dLp = L2 - L1
    dCp = C2p - C1p

    dhp = h2p - h1p
    if C1p * C2p == 0:
        dhp = 0
    elif dhp > 180:
        dhp -= 360
    elif dhp < -180:
        dhp += 360
    dHp = 2 * math.sqrt(C1p * C2p) * math.sin(math.radians(dhp / 2))

    L_avg = (L1 + L2) / 2
    Cp_avg = (C1p + C2p) / 2

    if C1p * C2p == 0:
        hp_avg = h1p + h2p
    elif abs(h1p - h2p) <= 180:
        hp_avg = (h1p + h2p) / 2
    elif h1p + h2p < 360:
        hp_avg = (h1p + h2p + 360) / 2
    else:
        hp_avg = (h1p + h2p - 360) / 2

    T = (1
         - 0.17 * math.cos(math.radians(hp_avg - 30))
         + 0.24 * math.cos(math.radians(2 * hp_avg))
         + 0.32 * math.cos(math.radians(3 * hp_avg + 6))
         - 0.20 * math.cos(math.radians(4 * hp_avg - 63)))

    SL = 1 + (0.015 * (L_avg - 50) ** 2) / math.sqrt(20 + (L_avg - 50) ** 2)
    SC = 1 + 0.045 * Cp_avg
    SH = 1 + 0.015 * Cp_avg * T

    delta_theta = 30 * math.exp(-(((hp_avg - 275) / 25) ** 2))
    RC = 2 * math.sqrt(Cp_avg ** 7 / (Cp_avg ** 7 + 25 ** 7))
    RT = -math.sin(math.radians(2 * delta_theta)) * RC

    return math.sqrt(
        (dLp / SL) ** 2
        + (dCp / SC) ** 2
        + (dHp / SH) ** 2
        + RT * (dCp / SC) * (dHp / SH)
    )


# ---------- Nearest-shade matching ----------

@dataclass
class Match:
    """The best-matching Sephora shade for a target hex.

    `score` is the CIEDE2000 distance (lower = better). Caller checks
    `score` against a perceptual threshold to decide whether to surface
    or hide the match.
    """
    target_hex: str
    shade: "Shade"   # any object with .swatch_hex and .shade_name
    product: dict    # the source `products` table row (brand/name/etc.)
    score: float


# Above this ΔE 2000 the match is too perceptually distant to surface —
# the swatch on screen would visibly disagree with the brand/shade label.
DEFAULT_DELTA_E_THRESHOLD = 8.0


def find_closest_shade(
    target_hex: str,
    candidates: list[tuple[dict, list]],
) -> Optional[Match]:
    """Find the single Sephora shade nearest (in CIEDE2000) to `target_hex`.

    Thin wrapper over `find_closest_shades` that returns just the top-1
    (or None). Kept for callers that only need the spotlight pick.
    """
    top = find_closest_shades(target_hex, candidates, top_n=1)
    return top[0] if top else None


def find_closest_shades(
    target_hex: str,
    candidates: list[tuple[dict, list]],
    top_n: int = 2,
) -> list[Match]:
    """Find the top-N nearest (in CIEDE2000) Sephora shades to `target_hex`.

    `candidates` is a list of (product_row, shades) pairs, where:
      - product_row is a Supabase `products` row dict (brand/name/etc.)
      - shades     is the [Shade] list returned by
                   the product catalogue

    Returns up to `top_n` Match instances sorted by score ascending
    (best first). Empty list if no candidate has a usable swatch_hex.
    No threshold is applied here — caller filters by `score` against
    `DEFAULT_DELTA_E_THRESHOLD` (or its own).

    Dedupes within the same product+shade name so two SKU rows pointing
    at the same physical shade don't both occupy alternative slots.
    """
    matches: list[Match] = []
    for product, shades in candidates:
        for shade in shades:
            if not shade.swatch_hex:
                continue
            score = delta_e_2000(target_hex, shade.swatch_hex)
            matches.append(Match(
                target_hex=target_hex,
                shade=shade,
                product=product,
                score=score,
            ))
    matches.sort(key=lambda m: m.score)
    # Dedupe by (product_id, shade_name) — same physical product+shade
    # appearing twice (e.g. listed under two category_tags) shouldn't
    # consume two alternative slots.
    seen: set[tuple[str, str]] = set()
    deduped: list[Match] = []
    for m in matches:
        key = (m.product.get("id", ""), m.shade.shade_name)
        if key in seen:
            continue
        seen.add(key)
        deduped.append(m)
        if len(deduped) >= top_n:
            break
    return deduped

"""Seed a fresh beauty_persona Supabase project.

Reads:
  - tools/pipeline/cache/lumi_templates.json  (10 Lumi templates)
  - tools/pipeline/cache/*_v1.txt             (custom overrides)
  - assets/archetype_bundles.json             (8 archetype bundles)

Writes:
  - templates      (13 rows: 10 Lumi + 3 custom)
  - archetype_bundles (8 rows, each with template_id FK)

Usage:
  export SUPABASE_URL=https://<ref>.supabase.co
  export SUPABASE_SERVICE_ROLE_KEY=<service-role-key>
  python scripts/seed_supabase.py
"""
from __future__ import annotations

import json
import os
import sys
from pathlib import Path

try:
    from supabase import create_client
except ImportError:
    sys.exit("pip install supabase  — then re-run")


ROOT = Path(__file__).resolve().parent.parent

# archetype_id → template_id (same as tools/archetypes/archetype_pipeline.py::TEMPLATE_MAP)
TEMPLATE_MAP = {
    "psr_hlh": "luxe_rouge_v1",
    "psr_llh": "luxe_bare_v1",
    "psr_lhh": "editorial_rose_v1",
    "psr_hhh": "radiant_heiress_v1",
    "psr_lhl": "soft_ingenue_v1",
    "psr_lll": "effortless_pure_v1",
    "psr_hll": "graphic_rebel_v1",
    "psr_hhl": "effortless_flush_v1",
}


def load_all_templates() -> list[dict]:
    """Collect every Gemini prompt: Lumi cache JSON + custom *_v1.txt overrides."""
    out: list[dict] = []

    # 1. Lumi pack (10 templates).
    lumi_json = ROOT / "tools" / "pipeline" / "cache" / "lumi_templates.json"
    if lumi_json.exists():
        for t in json.loads(lumi_json.read_text()):
            out.append({
                "id": t["id"],
                "ai_prompt": t["ai_prompt"],
                "display_name": t.get("display_name"),
                "category": t.get("category"),
                "image_url": t.get("image_url"),
                "product_tags": t.get("product_tags") or [],
            })

    # 2. Custom overrides (graphic_rebel_v1 / radiant_heiress_v1 / soft_ingenue_v1 etc).
    cache_dir = ROOT / "tools" / "pipeline" / "cache"
    existing_ids = {t["id"] for t in out}
    for txt in sorted(cache_dir.glob("*_v1.txt")):
        tid = txt.stem  # e.g. 'graphic_rebel_v1'
        if tid in existing_ids:
            continue  # Lumi version already covers it
        out.append({
            "id": tid,
            "ai_prompt": txt.read_text(),
            "display_name": tid.replace("_v1", "").replace("_", " ").title(),
            "category": "Custom",
            "image_url": None,
            "product_tags": [],
        })

    return out


def load_bundles() -> list[dict]:
    """Load assets/archetype_bundles.json and attach template_id via TEMPLATE_MAP."""
    doc = json.loads((ROOT / "assets" / "archetype_bundles.json").read_text())
    rows = []
    for b in doc["bundles"]:
        aid = b["id"]
        rows.append({
            "id": aid,
            "schema_version": doc.get("schemaVersion", 1),
            "title": b["title"],
            "subtitle": b["subtitle"],
            "about_you": b["aboutYou"],
            "focus": b.get("focus", []),
            "picks": b.get("picks", []),
            "template_id": TEMPLATE_MAP.get(aid),
            "image_prompt": b.get("imagePrompt", ""),
        })
    return rows


def main():
    url = os.environ.get("SUPABASE_URL")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not url or not key:
        sys.exit("Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY env vars.")

    client = create_client(url, key)

    templates = load_all_templates()
    print(f"→ seeding {len(templates)} templates…")
    client.table("templates").upsert(templates, on_conflict="id").execute()
    print(f"  ok ({len(templates)} rows)")

    bundles = load_bundles()
    print(f"→ seeding {len(bundles)} archetype_bundles…")
    client.table("archetype_bundles").upsert(bundles, on_conflict="id").execute()
    print(f"  ok ({len(bundles)} rows)")

    # Sanity check: every archetype bundle should reference a template that exists.
    template_ids = {t["id"] for t in templates}
    orphans = [b["id"] for b in bundles if b["template_id"] not in template_ids]
    if orphans:
        print(f"⚠️  orphan bundles (template_id not in templates table): {orphans}")
    else:
        print("✓ every bundle.template_id resolves to a templates row")

    print("\ndone. Confirm in Supabase Dashboard → Table Editor.")


if __name__ == "__main__":
    main()

"""Seed a fresh beauty_persona Supabase project.

Reads:
  - tools/pipeline/cache/lumi_templates.json  (10 Lumi templates)
  - tools/pipeline/cache/*_v1.txt             (custom overrides)
  - assets/archetype_bundles.json             (8 archetype bundles)
  - assets/look_bundles.json                  (10 curated looks —
                                               source of truth for
                                               per-template curation
                                               and γ binding)

Writes:
  - templates           — Gemini prompts + curation (title, tagline,
                          palette, focus, picks) + archetype_id FK.
                          Curation columns expect the migration
                          20260427000001_template_curation.sql to be
                          applied; older schemas silently no-op those
                          fields.
  - archetype_bundles   — 8 PSR identities. primary_template_id is
                          set from look_bundles.json's `is_primary`
                          marker (the canonical look for that
                          archetype, used by ResultScreen).
  - generations.archetype_id FK is preserved.

Run order:
  1. supabase db push (apply migrations including
     20260427000001_template_curation.sql)
  2. python scripts/seed_supabase.py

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


def load_look_curation() -> dict[str, dict]:
    """Index assets/look_bundles.json by id (== template id).

    Each entry carries the template-level curation (title, tagline,
    palette, focus, picks) plus the γ binding (archetype_id,
    is_primary). Returns dict id → row so the templates loader can
    overlay curation on top of the V1 prompt-only data.
    """
    path = ROOT / "assets" / "look_bundles.json"
    if not path.exists():
        return {}
    doc = json.loads(path.read_text())
    return {row["id"]: row for row in doc}


def load_all_templates() -> list[dict]:
    """Collect every Gemini prompt + per-template curation overlay.

    Source priority for prompt: Lumi cache JSON (10 V1 prompts) →
    custom *_v1.txt overrides. Source priority for curation:
    look_bundles.json (the JSON that the Flutter client and the
    pipeline both treat as canonical for title / tagline / palette /
    focus / picks / γ binding).

    Output rows match the templates table shape after migration
    20260427000001_template_curation.sql: legacy columns
    (display_name, category, image_url, product_tags) plus curation
    columns (archetype_id, title, tagline, palette, focus, picks).
    """
    out: list[dict] = []
    look_curation = load_look_curation()

    # 1. Lumi pack (10 templates).
    lumi_json = ROOT / "tools" / "archetypes" / "cache" / "lumi_templates.json"
    if lumi_json.exists():
        for t in json.loads(lumi_json.read_text()):
            tid = t["id"]
            cur = look_curation.get(tid, {})
            out.append({
                "id": tid,
                "ai_prompt": t["ai_prompt"],
                "display_name": t.get("display_name"),
                "category": t.get("category"),
                "image_url": t.get("image_url"),
                "product_tags": t.get("product_tags") or [],
                # Curation overlay from look_bundles.json. Empty
                # defaults are safe — the templates table columns have
                # NOT NULL DEFAULT '[]' for the jsonb fields.
                "archetype_id": cur.get("archetype_id"),
                "title": cur.get("title"),
                "tagline": cur.get("tagline"),
                "palette": cur.get("palette") or [],
                "focus": cur.get("focus") or [],
                "picks": cur.get("picks") or [],
            })

    # 2. Custom overrides (graphic_rebel_v1 / radiant_heiress_v1 /
    #    soft_ingenue_v1 etc) — covers archetypes whose Gemini prompt
    #    isn't in the Lumi pack. No look_bundles entry expected
    #    (these are archetype-prompt-only); leave curation empty.
    cache_dir = ROOT / "tools" / "archetypes" / "cache"
    existing_ids = {t["id"] for t in out}
    for txt in sorted(cache_dir.glob("*_v1.txt")):
        tid = txt.stem
        if tid in existing_ids:
            continue
        cur = look_curation.get(tid, {})
        out.append({
            "id": tid,
            "ai_prompt": txt.read_text(),
            "display_name": tid.replace("_v1", "").replace("_", " ").title(),
            "category": "Custom",
            "image_url": None,
            "product_tags": [],
            "archetype_id": cur.get("archetype_id"),
            "title": cur.get("title"),
            "tagline": cur.get("tagline"),
            "palette": cur.get("palette") or [],
            "focus": cur.get("focus") or [],
            "picks": cur.get("picks") or [],
        })

    return out


def load_bundles() -> list[dict]:
    """Load assets/archetype_bundles.json + attach γ FKs.

    Sets two template FKs per archetype row:
      - template_id          — legacy 1:1 mapping via TEMPLATE_MAP.
                               Kept until backend reads exclusively
                               from primary_template_id.
      - primary_template_id  — the canonical look for ResultScreen,
                               sourced from look_bundles.json by
                               finding the row whose archetype_id
                               matches AND is_primary is true.
                               Falls back to TEMPLATE_MAP if no
                               look_bundles row is marked primary
                               (defensive — should not happen post
                               2026-04-27 curation).
    """
    doc = json.loads((ROOT / "assets" / "archetype_bundles.json").read_text())
    look_curation = load_look_curation()

    # Build archetype_id → primary template id index from look_bundles.
    primary_by_archetype: dict[str, str] = {}
    for tid, row in look_curation.items():
        if row.get("is_primary") and row.get("archetype_id"):
            primary_by_archetype[row["archetype_id"]] = tid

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
            "primary_template_id": primary_by_archetype.get(aid)
                                   or TEMPLATE_MAP.get(aid),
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
    bundles = load_bundles()

    # ── Step 1: upsert templates with archetype_id stripped. ────────
    # templates.archetype_id has a FK to archetype_bundles.id, and
    # archetype_bundles.{template_id, primary_template_id} have FKs
    # back to templates.id — circular. Default Postgres FK checks
    # are IMMEDIATE, so first-time inserts must satisfy whichever FK
    # already has rows. We break the cycle by:
    #   (a) seed templates with archetype_id = null first
    #   (b) seed archetype_bundles (template FKs now resolve)
    #   (c) update templates with the real archetype_id
    # On reruns this is harmless — step (c) just rewrites the same
    # value.
    templates_first_pass = [
        {**row, "archetype_id": None} for row in templates
    ]
    print(f"→ seeding {len(templates_first_pass)} templates "
          f"(pass 1/2, archetype_id deferred)…")
    client.table("templates").upsert(
        templates_first_pass, on_conflict="id").execute()
    print(f"  ok ({len(templates_first_pass)} rows)")

    # ── Step 2: archetype_bundles (now templates rows exist). ───────
    print(f"→ seeding {len(bundles)} archetype_bundles…")
    client.table("archetype_bundles").upsert(
        bundles, on_conflict="id").execute()
    print(f"  ok ({len(bundles)} rows)")

    # ── Step 3: backfill templates.archetype_id. ────────────────────
    archetype_links = [
        {"id": t["id"], "archetype_id": t["archetype_id"]}
        for t in templates if t.get("archetype_id")
    ]
    if archetype_links:
        print(f"→ linking {len(archetype_links)} templates to archetypes "
              f"(pass 2/2)…")
        for link in archetype_links:
            client.table("templates").update(
                {"archetype_id": link["archetype_id"]}
            ).eq("id", link["id"]).execute()
        print(f"  ok ({len(archetype_links)} rows)")

    # ── Sanity checks ───────────────────────────────────────────────
    template_ids = {t["id"] for t in templates}
    orphans = [
        b["id"] for b in bundles
        if b.get("template_id") and b["template_id"] not in template_ids
    ]
    if orphans:
        print(f"⚠️  orphan bundles (template_id not in templates): {orphans}")
    else:
        print("✓ every archetype.template_id resolves")

    primary_orphans = [
        b["id"] for b in bundles
        if b.get("primary_template_id")
        and b["primary_template_id"] not in template_ids
    ]
    if primary_orphans:
        print(f"⚠️  primary_template_id orphans: {primary_orphans}")
    else:
        print("✓ every archetype.primary_template_id resolves")

    archetype_ids = {b["id"] for b in bundles}
    template_arch_orphans = [
        t["id"] for t in templates
        if t.get("archetype_id") and t["archetype_id"] not in archetype_ids
    ]
    if template_arch_orphans:
        print(f"⚠️  templates.archetype_id orphans: {template_arch_orphans}")
    else:
        print("✓ every template.archetype_id resolves")

    print("\ndone. Confirm in Supabase Dashboard → Table Editor.")


if __name__ == "__main__":
    main()

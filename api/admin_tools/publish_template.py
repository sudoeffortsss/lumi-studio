"""Publish a new template (or update an existing one) end-to-end.

Encodes the live-update contract: every templates row must carry a
real https `image_url` or the Flutter client silently drops it (see
LookBundleRepository.refresh, the `_isRemoteImage` skip). This tool
guarantees that contract by uploading the image first, taking the
public URL the bucket returns, and only then writing the row.

Usage:

  .venv/bin/python -m api.admin_tools.publish_template \\
    --id editorial_cinder_v1 \\
    --image ~/Desktop/cinder.png \\
    --archetype psr_hhh \\
    --title "Cinder" \\
    --tagline "Smoked rose, after the embers." \\
    --title-es "Ceniza" \\
    --tagline-es "Rosa ahumada, después de las brasas." \\
    --prompt-file ~/prompts/cinder.txt \\
    --curation ~/curation/cinder.json \\
    --primary

`--curation` JSON shape (all keys optional, missing arrays default to
empty so the row is renderable but visually plain):

  {
    "palette":            [{"hex": "#5E1A26", "name": "Velvet Burgundy"}, ...],
    "application_steps":  [{"icon": "brush", "label": "Lips",
                            "instruction": "Line the natural shape ..."}, ...],
    "application_steps_es": [{"icon": "brush", "label": "Lips",
                              "instruction": "Delinea la forma natural ..."}, ...],
    "picks":              [{"product_id": "...", "shade": "..."}, ...]
  }

Spanish (`*_es`) content: the server falls back to EN per-row when an
ES field is NULL (api/main.py `_pick_text` / `_pick_jsonb`), so ES
fields are optional — but publishing without them means Spanish users
see English for this look until it is seeded later (that is exactly
how the 22-template gap of 2026-07 happened; catch-up seed:
scripts/seed_es_templates_batch2.sql). The tool warns loudly when ES
is missing, and on --update it never overwrites existing ES columns
with NULL — omitted ES fields are left untouched in the row.

`application_steps_es` rules (enforced): the `label` values must stay
English and mirror the EN steps exactly, in the same order — they are
code-side lookup keys (icon mapping + palette anchors in
full_look_screen.dart; display is translated at render time via ARB).
Only `instruction` should be Spanish. `icon` mirrors the EN step.

Refuses to overwrite an existing template id unless `--update` is
passed; this prevents an accidental id-collision wiping a published
look's curation. With `--primary`, also flips
archetype_bundles.primary_template_id so ResultScreen jumps to the
new template as the archetype's canonical look.
"""

from __future__ import annotations

import argparse
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

from api.core.database import supabase_admin


BUCKET = "templates"
CONTENT_TYPES = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".webp": "image/webp",
}


def _die(msg: str, code: int = 1) -> None:
    print(f"❌ {msg}", file=sys.stderr)
    sys.exit(code)


def _load_curation(path: Path | None) -> dict:
    if path is None:
        return {"palette": [], "application_steps": [], "picks": [],
                "application_steps_es": None}
    if not path.exists():
        _die(f"curation file not found: {path}")
    data = json.loads(path.read_text())
    return {
        "palette": data.get("palette") or [],
        "application_steps": data.get("application_steps") or [],
        "picks": data.get("picks") or [],
        # None (not []) when absent: the row write skips the column so an
        # --update never wipes previously-seeded Spanish steps.
        "application_steps_es": data.get("application_steps_es"),
    }


def _check_steps_es(curation: dict) -> None:
    """Enforce the application_steps_es invariants (see module doc)."""
    steps_es = curation["application_steps_es"]
    if steps_es is None:
        return
    steps_en = curation["application_steps"]
    en_labels = [s.get("label") for s in steps_en]
    es_labels = [s.get("label") for s in steps_es]
    if es_labels != en_labels:
        _die("application_steps_es labels must mirror the EN steps "
             f"exactly (labels are English code-side lookup keys): "
             f"EN {en_labels} != ES {es_labels}")
    for i, s in enumerate(steps_es):
        if not (s.get("instruction") or "").strip():
            _die(f"application_steps_es[{i}] has an empty instruction")
        if s.get("icon") != steps_en[i].get("icon"):
            _die(f"application_steps_es[{i}].icon {s.get('icon')!r} != "
                 f"EN icon {steps_en[i].get('icon')!r} (icons mirror EN)")


def _load_prompt(prompt: str | None, prompt_file: Path | None) -> str:
    if prompt and prompt_file:
        _die("pass exactly one of --prompt / --prompt-file")
    if prompt_file is not None:
        if not prompt_file.exists():
            _die(f"prompt file not found: {prompt_file}")
        return prompt_file.read_text().strip()
    if prompt:
        return prompt.strip()
    _die("must provide --prompt or --prompt-file")
    return ""  # unreachable


def _verify_url(url: str) -> tuple[int, int]:
    req = urllib.request.Request(url, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            body = resp.read()
            return resp.status, len(body)
    except urllib.error.HTTPError as e:
        return e.code, 0
    except Exception:
        return 0, 0


def publish(
    template_id: str,
    image: Path,
    archetype_id: str,
    title: str,
    tagline: str,
    ai_prompt: str,
    curation: dict,
    *,
    title_es: str | None,
    tagline_es: str | None,
    is_primary: bool,
    update: bool,
) -> None:
    db = supabase_admin
    if db is None:
        _die("SUPABASE_SERVICE_ROLE_KEY not configured (api/.env)")

    _check_steps_es(curation)
    missing_es = [name for name, val in (
        ("--title-es", title_es),
        ("--tagline-es", tagline_es),
        ("application_steps_es (curation JSON)",
         curation["application_steps_es"]),
    ) if not val]
    if missing_es:
        print("⚠️" * 10)
        print("⚠️  PUBLISHING WITHOUT SPANISH:", ", ".join(missing_es))
        print("⚠️  Spanish users will see English for this look until the")
        print("⚠️  _es columns are seeded (pattern: scripts/"
              "seed_es_templates_batch2.sql).")
        print("⚠️  Verify coverage anytime with scripts/seed_es_verify.sql.")
        print("⚠️" * 10)

    if not image.exists():
        _die(f"image file not found: {image}")
    suffix = image.suffix.lower()
    content_type = CONTENT_TYPES.get(suffix)
    if content_type is None:
        _die(f"unsupported image suffix {suffix!r} "
             f"(want one of {sorted(CONTENT_TYPES)})")

    # FK precondition for the row.
    arch = (
        db.table("archetype_bundles")
        .select("id, primary_template_id")
        .eq("id", archetype_id)
        .execute()
        .data
    )
    if not arch:
        _die(f"archetype not found: {archetype_id}")

    existing = (
        db.table("templates").select("id").eq("id", template_id).execute().data
    )
    if existing and not update:
        _die(f"template id already exists: {template_id} "
             f"(pass --update to overwrite)")

    # 1) Upload image bytes; upsert so re-publishes just replace.
    storage_path = f"{template_id}{suffix}"
    print(f"⬆️  uploading {image.name} → {BUCKET}/{storage_path} ...")
    db.storage.from_(BUCKET).upload(
        storage_path,
        image.read_bytes(),
        {"content-type": content_type, "upsert": "true"},
    )
    public_url = db.storage.from_(BUCKET).get_public_url(storage_path)
    public_url = public_url.rstrip("?")
    print(f"🔗 {public_url}")

    # 2) Verify the URL is actually live before committing the DB row.
    # An unreachable URL would mean the row publishes "ready" but the
    # client will render a cream tile — better to fail loud here.
    status, size = _verify_url(public_url)
    if status != 200 or size == 0:
        _die(f"uploaded URL did not respond 200 (HTTP {status}, "
             f"{size} bytes) — DB row NOT written")
    print(f"✓ verified HTTP {status}, {size // 1024} KB")

    # 3) Upsert the templates row. ES fields are written only when
    # provided: on --update an omitted ES field leaves the column as-is
    # (upsert merges by column), so a re-publish can't wipe seeded
    # Spanish back to NULL.
    row = {
        "id": template_id,
        "ai_prompt": ai_prompt,
        "display_name": title,
        "category": "Custom",
        "image_url": public_url,
        "product_tags": [],
        "archetype_id": archetype_id,
        "title": title,
        "tagline": tagline,
        "palette": curation["palette"],
        "application_steps": curation["application_steps"],
        "picks": curation["picks"],
    }
    if title_es:
        row["title_es"] = title_es
    if tagline_es:
        row["tagline_es"] = tagline_es
    if curation["application_steps_es"] is not None:
        row["application_steps_es"] = curation["application_steps_es"]
    db.table("templates").upsert(row, on_conflict="id").execute()
    print(f"✓ upserted templates row {template_id}")

    # 4) Optionally promote to canonical for the archetype.
    if is_primary:
        db.table("archetype_bundles").update(
            {"primary_template_id": template_id}
        ).eq("id", archetype_id).execute()
        print(f"✓ archetype_bundles.{archetype_id}.primary_template_id "
              f"= {template_id}")

    print()
    print(f"published {template_id} → {archetype_id}"
          f"{' (primary)' if is_primary else ''}")


def _parse_args(argv: list[str]) -> argparse.Namespace:
    p = argparse.ArgumentParser(
        description="Publish a new template end-to-end "
                    "(image upload + DB row + URL verify).",
    )
    p.add_argument("--id", dest="template_id", required=True,
                   help="template id, e.g. editorial_cinder_v1")
    p.add_argument("--image", required=True, type=Path,
                   help="local image file (.png / .jpg / .jpeg / .webp)")
    p.add_argument("--archetype", required=True,
                   help="archetype_bundles.id this template belongs to")
    p.add_argument("--title", required=True, help="display title")
    p.add_argument("--tagline", default="", help="short tagline copy")
    p.add_argument("--title-es", default=None,
                   help="Spanish display title (omit = EN fallback + warning)")
    p.add_argument("--tagline-es", default=None,
                   help="Spanish tagline (omit = EN fallback + warning)")
    p.add_argument("--prompt", help="Gemini prompt as an inline string")
    p.add_argument("--prompt-file", type=Path,
                   help="Gemini prompt as a path to a .txt file")
    p.add_argument("--curation", type=Path,
                   help="path to JSON with palette/application_steps/picks "
                        "(optional; defaults to empty arrays)")
    p.add_argument("--primary", action="store_true",
                   help="set as archetype's canonical template "
                        "(updates archetype_bundles.primary_template_id)")
    p.add_argument("--update", action="store_true",
                   help="allow overwriting an existing template id")
    return p.parse_args(argv)


def main(argv: list[str] | None = None) -> None:
    args = _parse_args(sys.argv[1:] if argv is None else argv)
    publish(
        template_id=args.template_id,
        image=args.image.expanduser(),
        archetype_id=args.archetype,
        title=args.title,
        tagline=args.tagline,
        ai_prompt=_load_prompt(args.prompt,
                               args.prompt_file.expanduser()
                               if args.prompt_file else None),
        curation=_load_curation(args.curation.expanduser()
                                if args.curation else None),
        title_es=args.title_es,
        tagline_es=args.tagline_es,
        is_primary=args.primary,
        update=args.update,
    )


if __name__ == "__main__":
    main()

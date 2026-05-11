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
    --prompt-file ~/prompts/cinder.txt \\
    --curation ~/curation/cinder.json \\
    --primary

`--curation` JSON shape (all keys optional, missing arrays default to
empty so the row is renderable but visually plain):

  {
    "palette":            [{"hex": "#5E1A26", "name": "Velvet Burgundy"}, ...],
    "application_steps":  [{"icon": "brush", "label": "Lips",
                            "instruction": "Line the natural shape ..."}, ...],
    "picks":              [{"product_id": "...", "shade": "..."}, ...]
  }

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
        return {"palette": [], "application_steps": [], "picks": []}
    if not path.exists():
        _die(f"curation file not found: {path}")
    data = json.loads(path.read_text())
    return {
        "palette": data.get("palette") or [],
        "application_steps": data.get("application_steps") or [],
        "picks": data.get("picks") or [],
    }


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
    is_primary: bool,
    update: bool,
) -> None:
    db = supabase_admin
    if db is None:
        _die("SUPABASE_SERVICE_ROLE_KEY not configured (api/.env)")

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

    # 3) Upsert the templates row.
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
        is_primary=args.primary,
        update=args.update,
    )


if __name__ == "__main__":
    main()

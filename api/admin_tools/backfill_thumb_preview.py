"""Backfill generations.thumb_preview for rows created before the
column existed.

For every generations row whose thumb_preview is null, download the
result image from the `generations` storage bucket, shrink it to a
~32px WebP, and store the base64 inline. This is what the Flutter
client paints as an instant LQIP placeholder behind each Wardrobe
thumbnail, so a re-decode after an iOS image-cache clear (e.g. on
return from the in-app Sephora browser) shows a blurred stand-in
instead of the cream "white flash".

Idempotent: only touches rows where thumb_preview is null, so it is
safe to re-run (e.g. after the next batch of generations lands before
the backend redeploy propagates).

Prereq:
  1. supabase db push   (applies 20260531000001_generations_thumb_preview.sql)

Usage:
  export SUPABASE_URL=https://<ref>.supabase.co
  export SUPABASE_SERVICE_ROLE_KEY=<service-role-key>
  python api/admin_tools/backfill_thumb_preview.py
"""
from __future__ import annotations

import base64
import os
import sys
from io import BytesIO

try:
    from PIL import Image
except ImportError:
    sys.exit("pip install Pillow  — then re-run")

try:
    from supabase import create_client
except ImportError:
    sys.exit("pip install supabase  — then re-run")

PAGE = 500


def thumb_preview_b64(image_bytes: bytes) -> str | None:
    """Same shape as api/services/ai_painter_gemini.py::_thumb_preview_b64.
    Kept inline so this script doesn't import the Gemini client (which
    needs GOOGLE_API_KEY in the env)."""
    try:
        im = Image.open(BytesIO(image_bytes)).convert("RGB")
        im.thumbnail((32, 48))
        buf = BytesIO()
        im.save(buf, "WEBP", quality=60, method=6)
        return base64.b64encode(buf.getvalue()).decode("ascii")
    except Exception as e:  # noqa: BLE001
        print(f"  ⚠️  compute failed: {e}")
        return None


def main() -> None:
    url = os.environ.get("SUPABASE_URL")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not url or not key:
        sys.exit("Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in the env first.")

    sb = create_client(url, key)

    # Fetch every null row up front (paginated). We can't re-query
    # "is null" in a loop while filling them — the result set shifts
    # under us — so snapshot the ids first, then process.
    rows: list[dict] = []
    page = 0
    while True:
        resp = (
            sb.table("generations")
            .select("id, result_image_path")
            .is_("thumb_preview", "null")
            .order("created_at", desc=False)
            .range(page * PAGE, page * PAGE + PAGE - 1)
            .execute()
        )
        batch = resp.data or []
        rows.extend(batch)
        if len(batch) < PAGE:
            break
        page += 1

    if not rows:
        print("Nothing to backfill — every generation already has a thumb_preview.")
        return

    print(f"Backfilling {len(rows)} generation(s)…")
    ok = skipped = 0
    for i, row in enumerate(rows, 1):
        gen_id = row["id"]
        path = row.get("result_image_path")
        if not path:
            print(f"[{i}/{len(rows)}] {gen_id}: no result_image_path — skip")
            skipped += 1
            continue
        try:
            data = sb.storage.from_("generations").download(path)
        except Exception as e:  # noqa: BLE001
            print(f"[{i}/{len(rows)}] {gen_id}: download failed ({e}) — skip")
            skipped += 1
            continue

        preview = thumb_preview_b64(data)
        if preview is None:
            skipped += 1
            continue

        try:
            sb.table("generations").update({"thumb_preview": preview}).eq(
                "id", gen_id
            ).execute()
            ok += 1
            print(f"[{i}/{len(rows)}] {gen_id}: ok ({len(preview)} b64 chars)")
        except Exception as e:  # noqa: BLE001
            print(f"[{i}/{len(rows)}] {gen_id}: update failed ({e}) — skip")
            skipped += 1

    print(f"\nDone. filled={ok}, skipped={skipped}, total={len(rows)}")


if __name__ == "__main__":
    main()

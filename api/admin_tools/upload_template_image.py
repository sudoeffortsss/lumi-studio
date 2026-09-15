"""
Upload a template preview image to Supabase Storage and write the URL back
to the templates row.
Usage: python -m api.admin_tools.upload_template_image <image_path> <template_id>
"""

import sys
from pathlib import Path

from api.core.database import supabase_admin as supabase


BUCKET = "templates"


def upload_template_image(image_path: str, template_id: str):
    """Upload to the templates bucket, then update the row that points at it."""
    path = Path(image_path)
    if not path.exists():
        print(f"file not found: {image_path}")
        return

    # The row has to exist before we upload anything for it.
    result = supabase.table("templates").select("id, display_name").eq("id", template_id).execute()
    if not result.data:
        print(f"no such template: {template_id}")
        return

    template = result.data[0]
    print(f"template: {template['display_name']} ({template_id})")

    # Read the file
    with open(path, "rb") as f:
        file_bytes = f.read()

    suffix = path.suffix.lower() or ".jpg"
    content_type = {
        ".jpg": "image/jpeg",
        ".jpeg": "image/jpeg",
        ".png": "image/png",
        ".webp": "image/webp",
    }.get(suffix, "image/jpeg")

    storage_path = f"{template_id}{suffix}"
    print(f"uploading {path.name} to {BUCKET}/{storage_path}")

    # upsert, so re-running replaces rather than erroring
    supabase.storage.from_(BUCKET).upload(
        storage_path,
        file_bytes,
        {"content-type": content_type, "upsert": "true"},
    )

    # Public URL
    public_url = supabase.storage.from_(BUCKET).get_public_url(storage_path)
    print(f"🔗 URL: {public_url}")

    # Point the row at it
    supabase.table("templates").update(
        {"image_url": public_url}
    ).eq("id", template_id).execute()
    print(f"templates row updated")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print("Usage: python -m api.admin_tools.upload_template_image <image_path> <template_id>")
        sys.exit(1)

    upload_template_image(sys.argv[1], sys.argv[2])

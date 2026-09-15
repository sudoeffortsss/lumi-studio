"""
Empties the templates bucket in Supabase Storage.
Usage: CONFIRM_CLEAR_ALL=1 python api/admin_tools/clear_templates_bucket.py
"""

import os
from api.core.database import supabase_admin as supabase


BUCKET = "templates"


def _require_env_guard():
    """Requires CONFIRM_CLEAR_ALL=1 in the environment.

    The gate is here because this script deletes everything in a bucket and it
    can be run by name without anyone noticing what that means. An env
    var is something a caller has to set deliberately; a filename is not.
    """
    if os.environ.get("CONFIRM_CLEAR_ALL") != "1":
        raise RuntimeError(
            "Refusing to run: set CONFIRM_CLEAR_ALL=1 to delete every file in the bucket."
            "\nUsage: CONFIRM_CLEAR_ALL=1 python api/admin_tools/clear_templates_bucket.py"
        )


def clear_bucket(prefix=""):
    """Delete every file in the bucket, walking into subfolders."""
    if not prefix:
        _require_env_guard()
    items = supabase.storage.from_(BUCKET).list(path=prefix)

    if not items:
        print(f"  bucket '{BUCKET}' is already empty" if not prefix else f"  folder '{prefix}' is empty")
        return 0

    # Split files from folders.
    files = []
    folders = []
    for item in items:
        full_path = f"{prefix}/{item['name']}" if prefix else item["name"]
        if item.get("id") is None:
            # An entry with no id is a folder.
            folders.append(full_path)
        else:
            files.append(full_path)

    # Recurse first, so a folder is empty by the time we get back to it.
    for folder in folders:
        clear_bucket(prefix=folder)

    # Delete this level.
    deleted = 0
    if files:
        supabase.storage.from_(BUCKET).remove(files)
        deleted = len(files)
        for f in files:
            print(f"  deleted: {f}")

    return deleted


def count_files(prefix=""):
    """Count files in the bucket."""
    items = supabase.storage.from_(BUCKET).list(path=prefix)
    total = 0
    for item in items or []:
        full_path = f"{prefix}/{item['name']}" if prefix else item["name"]
        if item.get("id") is None:
            total += count_files(prefix=full_path)
        else:
            total += 1
    return total


if __name__ == "__main__":
    file_count = count_files()
    print(f"About to delete {file_count} files from the '{BUCKET}' bucket")
    confirm = input("Type YES to proceed: ")
    if confirm != "YES":
        print("Cancelled.")
        exit()

    total = clear_bucket()
    print(f"\nDone. Deleted {total} files.")

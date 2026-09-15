"""
Empties the templates table.

Generations are deleted first, because they reference templates and the
foreign key will not let the parent rows go otherwise.
Usage: CONFIRM_CLEAR_ALL=1 python api/admin_tools/clear_templates_table.py
"""

import os
from api.core.database import supabase_admin as supabase


DUMMY_ID = "00000000-0000-0000-0000-000000000000"


def _require_env_guard():
    """Requires CONFIRM_CLEAR_ALL=1 in the environment.

    The gate is here because this script deletes every row in two tables and it
    can be run by name without anyone noticing what that means. An env
    var has to be set deliberately; a filename does not.
    """
    if os.environ.get("CONFIRM_CLEAR_ALL") != "1":
        raise RuntimeError(
            "Refusing to run: set CONFIRM_CLEAR_ALL=1 to delete every row in both tables."
            "\nUsage: CONFIRM_CLEAR_ALL=1 python api/admin_tools/clear_templates_table.py"
        )


def clear_generations():
    """Clear generations first; templates cannot go while these reference them."""
    _require_env_guard()
    result = supabase.table("generations").select("id", count="exact").execute()
    total = result.count or 0

    if total == 0:
        print(f"  generations is already empty")
        return 0

    print(f"  deleting {total} generations rows")
    supabase.table("generations").delete().neq("id", DUMMY_ID).execute()
    print(f"  deleted {total} generations rows")
    return total


def clear_templates():
    """Clear templates."""
    _require_env_guard()
    result = supabase.table("templates").select("id", count="exact").execute()
    total = result.count or 0

    if total == 0:
        print(f"  templates is already empty")
        return 0

    print(f"  deleting {total} templates rows")
    supabase.table("templates").delete().neq("id", DUMMY_ID).execute()
    print(f"  deleted {total} templates rows")
    return total


if __name__ == "__main__":
    # Count first, so the number in the prompt is the real one.
    gen_count = supabase.table("generations").select("id", count="exact").execute().count or 0
    tpl_count = supabase.table("templates").select("id", count="exact").execute().count or 0

    print(f"About to delete {gen_count} generations rows and {tpl_count} templates rows")
    confirm = input("Type YES to proceed: ")
    if confirm != "YES":
        print("Cancelled.")
        exit()

    print("\nStep 1: clearing generations")
    gen_total = clear_generations()

    print("\nStep 2: clearing templates")
    tpl_total = clear_templates()

    print(f"\nDone. Deleted {gen_total} generations rows and {tpl_total} templates rows.")
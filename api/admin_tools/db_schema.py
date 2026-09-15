# api/admin_tools/db_schema.py
"""
Dumps the current table structure straight from the database, so a question
about the schema gets answered by the schema rather than by a document.
Usage: python -m api.admin_tools.db_schema
"""

import requests
from api.core.config import settings


def get_all_table_definitions() -> dict:
    """
    Read every table definition through the Supabase REST API.
    Returns {table: {column: definition}}.
    """
    url = f"{settings.SUPABASE_URL}/rest/v1/"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Accept": "application/openapi+json"
    }

    response = requests.get(url, headers=headers)

    if response.status_code != 200:
        raise Exception(f"Failed to fetch schema: {response.status_code} - {response.text}")

    spec = response.json()
    return spec.get("definitions", {})


def print_schema():
    """Print the schema in readable form."""
    definitions = get_all_table_definitions()

    print("=" * 60)
    print("Supabase table structure")
    print("=" * 60)

    for table_name, schema in definitions.items():
        print(f"\ntable: {table_name}")
        print("-" * 40)

        properties = schema.get("properties", {})
        required = schema.get("required", [])

        for col_name, col_def in properties.items():
            # type
            col_type = col_def.get("format", col_def.get("type", "unknown"))

            # nullability
            nullable = "NOT NULL" if col_name in required else "NULL"

            # default
            default = col_def.get("default", "")
            default_str = f" DEFAULT {default}" if default else ""

            # description, which carries the PK and FK markers
            desc = col_def.get("description", "")

            # parse those markers
            extra = ""
            if "<pk/>" in desc:
                extra = " [PK]"
            if "<fk " in desc:
                # pull the foreign key target out
                import re
                fk_match = re.search(r"<fk table='(\w+)' column='(\w+)'/>", desc)
                if fk_match:
                    extra = f" [FK -> {fk_match.group(1)}.{fk_match.group(2)}]"

            print(f"  {col_name}: {col_type} {nullable}{default_str}{extra}")


def get_schema_as_dict() -> dict:
    """
    Simplified schema, for callers that want to work with it rather than read it.
    Shape: {
        "table_name": {
            "columns": {
                "col_name": {
                    "type": "uuid",
                    "nullable": False,
                    "default": "gen_random_uuid()",
                    "is_pk": True,
                    "fk": {"table": "users", "column": "id"} | None
                }
            }
        }
    }
    """
    import re
    definitions = get_all_table_definitions()
    result = {}

    for table_name, schema in definitions.items():
        properties = schema.get("properties", {})
        required = schema.get("required", [])

        columns = {}
        for col_name, col_def in properties.items():
            desc = col_def.get("description", "")

            # foreign key
            fk = None
            fk_match = re.search(r"<fk table='(\w+)' column='(\w+)'/>", desc)
            if fk_match:
                fk = {"table": fk_match.group(1), "column": fk_match.group(2)}

            columns[col_name] = {
                "type": col_def.get("format", col_def.get("type", "unknown")),
                "nullable": col_name not in required,
                "default": col_def.get("default"),
                "is_pk": "<pk/>" in desc,
                "fk": fk
            }

        result[table_name] = {"columns": columns}

    return result


if __name__ == "__main__":
    print_schema()

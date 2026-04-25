# api/admin_tools/db_schema.py
"""
数据库 Schema 查询工具，返回当前数据库所有表结构
用法: python -m api.admin_tools.db_schema
"""

import requests
from api.core.config import settings


def get_all_table_definitions() -> dict:
    """
    通过 Supabase REST API 获取所有表的定义
    返回: {表名: {字段名: 字段定义}}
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
    """打印格式化的数据库 Schema"""
    definitions = get_all_table_definitions()

    print("=" * 60)
    print("📊 Supabase 数据库表结构")
    print("=" * 60)

    for table_name, schema in definitions.items():
        print(f"\n🗂️  表: {table_name}")
        print("-" * 40)

        properties = schema.get("properties", {})
        required = schema.get("required", [])

        for col_name, col_def in properties.items():
            # 类型
            col_type = col_def.get("format", col_def.get("type", "unknown"))

            # 是否可空
            nullable = "NOT NULL" if col_name in required else "NULL"

            # 默认值
            default = col_def.get("default", "")
            default_str = f" DEFAULT {default}" if default else ""

            # 描述 (包含 PK/FK 信息)
            desc = col_def.get("description", "")

            # 解析 PK/FK 标记
            extra = ""
            if "<pk/>" in desc:
                extra = " [PK]"
            if "<fk " in desc:
                # 提取外键信息
                import re
                fk_match = re.search(r"<fk table='(\w+)' column='(\w+)'/>", desc)
                if fk_match:
                    extra = f" [FK -> {fk_match.group(1)}.{fk_match.group(2)}]"

            print(f"  {col_name}: {col_type} {nullable}{default_str}{extra}")


def get_schema_as_dict() -> dict:
    """
    返回简化的 Schema 字典，便于程序使用
    格式: {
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

            # 解析外键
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

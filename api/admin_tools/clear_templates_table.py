"""
清空 Supabase 数据库中 templates 表的所有条目。
会先清除 generations 表中的关联记录（外键约束）。
用法: CONFIRM_CLEAR_ALL=1 python api/admin_tools/clear_templates_table.py
"""

import os
from api.core.database import supabase_admin as supabase


DUMMY_ID = "00000000-0000-0000-0000-000000000000"


def _require_env_guard():
    """必须设置 CONFIRM_CLEAR_ALL=1 才能执行全量删除，防止误调用"""
    if os.environ.get("CONFIRM_CLEAR_ALL") != "1":
        raise RuntimeError(
            "⛔ 安全锁: 需要设置环境变量 CONFIRM_CLEAR_ALL=1 才能执行全量删除。"
            "\n用法: CONFIRM_CLEAR_ALL=1 python api/admin_tools/clear_templates_table.py"
        )


def clear_generations():
    """先删除 generations 表中所有记录（解除外键约束）"""
    _require_env_guard()
    result = supabase.table("generations").select("id", count="exact").execute()
    total = result.count or 0

    if total == 0:
        print(f"  表 'generations' 为空，无需清理。")
        return 0

    print(f"  发现 {total} 条 generations 记录，正在删除...")
    supabase.table("generations").delete().neq("id", DUMMY_ID).execute()
    print(f"  ✓ 已删除 {total} 条 generations 记录。")
    return total


def clear_templates():
    """删除 templates 表中所有记录"""
    _require_env_guard()
    result = supabase.table("templates").select("id", count="exact").execute()
    total = result.count or 0

    if total == 0:
        print(f"  表 'templates' 为空，无需清理。")
        return 0

    print(f"  发现 {total} 条 templates 记录，正在删除...")
    supabase.table("templates").delete().neq("id", DUMMY_ID).execute()
    print(f"  ✓ 已删除 {total} 条 templates 记录。")
    return total


if __name__ == "__main__":
    # 先统计数量，让操作者确认
    gen_count = supabase.table("generations").select("id", count="exact").execute().count or 0
    tpl_count = supabase.table("templates").select("id", count="exact").execute().count or 0

    print(f"⚠️  即将删除: {gen_count} 条 generations + {tpl_count} 条 templates")
    confirm = input("输入 YES 确认执行: ")
    if confirm != "YES":
        print("已取消。")
        exit()

    print("\n步骤 1: 清空 generations 表")
    gen_total = clear_generations()

    print("\n步骤 2: 清空 templates 表")
    tpl_total = clear_templates()

    print(f"\n完成！共删除 {gen_total} 条 generations 记录，{tpl_total} 条 templates 记录。")
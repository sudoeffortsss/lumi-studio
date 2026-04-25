"""
清空 Supabase Storage 中 templates 桶的所有文件。
用法: CONFIRM_CLEAR_ALL=1 python api/admin_tools/clear_templates_bucket.py
"""

import os
from api.core.database import supabase_admin as supabase


BUCKET = "templates"


def _require_env_guard():
    """必须设置 CONFIRM_CLEAR_ALL=1 才能执行全量删除，防止误调用"""
    if os.environ.get("CONFIRM_CLEAR_ALL") != "1":
        raise RuntimeError(
            "⛔ 安全锁: 需要设置环境变量 CONFIRM_CLEAR_ALL=1 才能执行全量删除。"
            "\n用法: CONFIRM_CLEAR_ALL=1 python api/admin_tools/clear_templates_bucket.py"
        )


def clear_bucket(prefix=""):
    """递归删除桶内所有文件（包括子文件夹）"""
    if not prefix:
        _require_env_guard()
    items = supabase.storage.from_(BUCKET).list(path=prefix)

    if not items:
        print(f"  桶 '{BUCKET}' 为空，无需清理。" if not prefix else f"  文件夹 '{prefix}' 为空。")
        return 0

    # 分离文件和文件夹
    files = []
    folders = []
    for item in items:
        full_path = f"{prefix}/{item['name']}" if prefix else item["name"]
        if item.get("id") is None:
            # 没有 id 的是文件夹
            folders.append(full_path)
        else:
            files.append(full_path)

    # 递归处理子文件夹
    for folder in folders:
        clear_bucket(prefix=folder)

    # 批量删除文件
    deleted = 0
    if files:
        supabase.storage.from_(BUCKET).remove(files)
        deleted = len(files)
        for f in files:
            print(f"  ✓ 已删除: {f}")

    return deleted


def count_files(prefix=""):
    """统计桶内文件总数"""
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
    print(f"⚠️  即将删除 Storage 桶 '{BUCKET}' 中的 {file_count} 个文件")
    confirm = input("输入 YES 确认执行: ")
    if confirm != "YES":
        print("已取消。")
        exit()

    total = clear_bucket()
    print(f"\n完成！共删除 {total} 个文件。")

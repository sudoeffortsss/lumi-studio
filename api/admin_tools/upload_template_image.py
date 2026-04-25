"""
上传模板预览图到 Supabase Storage 并更新 templates 表。
用法: python -m api.admin_tools.upload_template_image <图片路径> <template_id>
"""

import sys
from pathlib import Path

from api.core.database import supabase_admin as supabase


BUCKET = "templates"


def upload_template_image(image_path: str, template_id: str):
    """上传图片到 templates 桶，更新数据库 URL"""
    path = Path(image_path)
    if not path.exists():
        print(f"❌ 文件不存在: {image_path}")
        return

    # 确认模板存在
    result = supabase.table("templates").select("id, display_name").eq("id", template_id).execute()
    if not result.data:
        print(f"❌ 模板不存在: {template_id}")
        return

    template = result.data[0]
    print(f"📦 模板: {template['display_name']} ({template_id})")

    # 读取文件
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
    print(f"⬆️  上传 {path.name} → {BUCKET}/{storage_path} ...")

    # 上传（upsert 覆盖已有文件）
    supabase.storage.from_(BUCKET).upload(
        storage_path,
        file_bytes,
        {"content-type": content_type, "upsert": "true"},
    )

    # 获取公开 URL
    public_url = supabase.storage.from_(BUCKET).get_public_url(storage_path)
    print(f"🔗 URL: {public_url}")

    # 更新数据库
    supabase.table("templates").update(
        {"image_url": public_url}
    ).eq("id", template_id).execute()
    print(f"✅ 已更新 templates 表")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print("用法: python -m api.admin_tools.upload_template_image <图片路径> <template_id>")
        sys.exit(1)

    upload_template_image(sys.argv[1], sys.argv[2])

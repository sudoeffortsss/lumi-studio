# api/services/ai_painter_gemini.py
import base64
import uuid
from io import BytesIO
from PIL import Image

from google import genai
from google.genai import types

from api.core.database import supabase_admin as supabase
from api.core.config import settings

# 初始化 Google AI Client
client = genai.Client(api_key=settings.GOOGLE_API_KEY)


def _thumb_preview_b64(image_bytes: bytes) -> str | None:
    """Tiny base64-encoded WebP (~100 bytes) for the client's instant
    LQIP placeholder behind each Wardrobe thumbnail.

    Why: iOS clears Flutter's decoded-image cache whenever the app is
    backgrounded under memory pressure (e.g. opening the in-app Sephora
    browser). On return every Wardrobe thumbnail re-decodes from disk and
    briefly shows a cream placeholder (the "white flash"). A ~32px preview
    stored inline lets the client paint a blurred-up stand-in instantly
    instead of cream. Best-effort: any failure returns None and the client
    falls back to the cream placeholder, so this never blocks a generation.
    """
    try:
        im = Image.open(BytesIO(image_bytes)).convert("RGB")
        im.thumbnail((32, 48))  # fit within 32x48, preserves portrait aspect
        buf = BytesIO()
        im.save(buf, "WEBP", quality=60, method=6)
        return base64.b64encode(buf.getvalue()).decode("ascii")
    except Exception as e:
        print(f"⚠️ thumb_preview compute failed (non-fatal): {e}")
        return None


class AIPainter:
    # Plain `def`, NOT `async def`. The whole body is blocking work:
    # the Gemini call (10-30s), sync Supabase storage download/upload,
    # a sync DB insert. An `async def` whose body never `await`s yields
    # nothing back to the event loop — it runs straight through and
    # freezes the entire FastAPI worker for the whole generation, so
    # no other request (the same user's or anyone else's) can be
    # served until it finishes. Keeping this a plain `def` lets the
    # caller hand it to FastAPI's threadpool. Never add `async` here.
    def generate(
        self,
        user_id: str,
        template_id: str,
        user_image_path: str,
        prompt_override: str = None
    ) -> dict:
        """
        核心逻辑：
        1. 查 Prompt
        2. 下载用户自拍 (Bytes)
        3. 喂给 Gemini (Prompt + UserBytes)
        4. 上传结果
        """

        # --- Mock 模式：测试阶段跳过 Gemini ---
        if settings.MOCK_AI:
            print("🧪 MOCK_AI 模式：跳过 Gemini，返回原图")
            try:
                user_image_bytes = supabase.storage.from_("user_uploads").download(user_image_path)
            except Exception as e:
                raise ValueError(f"无法下载用户自拍: {e}")
            ai_result_bytes = user_image_bytes
        else:
            # --- A. 获取 Prompt ---
            if prompt_override:
                final_prompt = prompt_override
            else:
                from api.services.template_manager import template_manager
                final_prompt = template_manager.get_prompt_by_id(template_id)

            # --- B. 下载用户自拍 ---
            try:
                user_image_bytes = supabase.storage.from_("user_uploads").download(user_image_path)
            except Exception as e:
                raise ValueError(f"无法下载用户自拍: {e}")

            # 检查文件大小限制 (10MB)
            MAX_IMAGE_BYTES = 10 * 1024 * 1024
            if len(user_image_bytes) > MAX_IMAGE_BYTES:
                raise ValueError(f"图片大小 ({len(user_image_bytes) / 1024 / 1024:.1f}MB) 超过 10MB 限制")

            # 打印原图尺寸用于调试
            try:
                orig_img = Image.open(BytesIO(user_image_bytes))
                print(f"📐 原图尺寸: {orig_img.size}, mode={orig_img.mode}")
            except Exception:
                print("⚠️ 原图无法被 PIL 解码，但仍尝试发送给 Gemini")

            # --- C. 呼叫 Google Gemini ---
            try:
                response = client.models.generate_content(
                    model="gemini-2.5-flash-image",
                    contents=[
                        final_prompt,
                        types.Part.from_bytes(data=user_image_bytes, mime_type="image/jpeg")
                    ],
                    config=types.GenerateContentConfig(
                        response_modalities=["IMAGE", "TEXT"]
                    )
                )

                # 从响应中提取生成的图片
                if not response.candidates or not response.candidates[0].content.parts:
                    raise ValueError("AI 未返回图片")

                ai_result_bytes = None
                for part in response.candidates[0].content.parts:
                    if part.inline_data and part.inline_data.mime_type.startswith("image/"):
                        ai_result_bytes = part.inline_data.data
                        break

                if not ai_result_bytes:
                    raise ValueError("AI 响应中未找到图片")

            except Exception as e:
                import traceback
                print(f"Gemini API Error: {type(e).__name__}: {e}")
                traceback.print_exc()
                raise ValueError("AI 生成失败，请重试")

            # 打印输出尺寸
            try:
                result_img = Image.open(BytesIO(ai_result_bytes))
                print(f"📐 Gemini 输出尺寸: {result_img.size}, format={result_img.format}")
            except Exception:
                print("⚠️ Gemini 输出无法被 PIL 解码（极少见），仍继续上传")

        # --- D. 上传结果到 Generations 桶 ---
        filename = f"{uuid.uuid4()}.png"
        result_path = f"{user_id}/{filename}"

        try:
            supabase.storage.from_("generations").upload(
                path=result_path,
                file=ai_result_bytes,
                file_options={"content-type": "image/png"}
            )
        except Exception as e:
            raise ValueError(f"上传生成图失败: {e}")

        # --- E. 写入数据库记录 ---
        # archetype_id is backfilled by the /api/generate router (it knows both).
        try:
            insert_result = supabase.table("generations").insert({
                "user_id": user_id,
                "template_id": template_id,
                "original_image_path": user_image_path,
                "result_image_path": result_path,
                "thumb_preview": _thumb_preview_b64(ai_result_bytes),
            }).execute()
            generation_id = insert_result.data[0]["id"] if insert_result.data else None
        except Exception as e:
            raise ValueError(f"写入 generations 表失败: {e}")

        # --- F. 返回结果（signed url）---
        try:
            signed_url_response = supabase.storage.from_("generations").create_signed_url(result_path, 3600)
            signed_url = signed_url_response.get("signedURL") or signed_url_response.get("signedUrl")
            if not signed_url:
                raise ValueError(f"create_signed_url 返回异常: {signed_url_response}")
        except Exception as e:
            raise ValueError(f"生成 signed url 失败: {e}")

        return {
            "status": "success",
            "signed_url": signed_url,
            "storage_path": result_path,
            "generation_id": str(generation_id) if generation_id else None
        }


ai_painter = AIPainter()

# api/services/ai_painter_gemini.py
import base64
import uuid
from io import BytesIO
from PIL import Image

from google import genai
from google.genai import types

from api.core.database import supabase_admin as supabase
from api.core.config import settings

# Google AI client. A look takes 10 to 30 seconds. A call that hangs would keep one of
# the server's threads for good, so it ends after 100 seconds (given in milliseconds).
client = None if settings.MOCK_AI else genai.Client(
    api_key=settings.GOOGLE_API_KEY, http_options=types.HttpOptions(timeout=100_000)
)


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


def _row_of(result_path: str) -> str | None:
    """The id of the look saved with this photo, if there is one."""
    found = (
        supabase.table("generations")
        .select("id")
        .eq("result_image_path", result_path)
        .maybe_single()
        .execute()
    )
    return found.data["id"] if found else None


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
        client_request_id: str | None = None,
        prompt_override: str = None
    ) -> dict:
        """
        Resolve the prompt, fetch the selfie, send both to the model, store
        what comes back.

        The request id is written together with the look. The pair (user_id,
        client_request_id) is unique, so a second look for the same request
        is refused here, before anybody is charged for it.
        """

        # Dev bypass. Must never be true in a deploy config: it returns the
        # user their own photo and the request still answers 200 (FINDINGS F1).
        if settings.MOCK_AI:
            print("[Gemini] MOCK_AI is on: returning the input image unchanged")
            try:
                user_image_bytes = supabase.storage.from_("user_uploads").download(user_image_path)
            except Exception as e:
                raise ValueError(f"could not download the selfie: {e}")
            ai_result_bytes = user_image_bytes
        else:
            # Prompt
            if prompt_override:
                final_prompt = prompt_override
            else:
                from api.services.template_manager import template_manager
                final_prompt = template_manager.get_prompt_by_id(template_id)

            # Selfie
            try:
                user_image_bytes = supabase.storage.from_("user_uploads").download(user_image_path)
            except Exception as e:
                raise ValueError(f"could not download the selfie: {e}")

            # 10MB ceiling.
            MAX_IMAGE_BYTES = 10 * 1024 * 1024
            if len(user_image_bytes) > MAX_IMAGE_BYTES:
                raise ValueError(f"selfie is {len(user_image_bytes) / 1024 / 1024:.1f}MB, over the 10MB limit")

            # Dimensions are logged because a wrong aspect ratio is easier to
            try:
                orig_img = Image.open(BytesIO(user_image_bytes))
                print(f"[Gemini] input {orig_img.size}, mode={orig_img.mode}")
            except Exception:
                print("[Gemini] PIL could not decode the input; sending it anyway")

            # Model call
            try:
                response = client.models.generate_content(
                    model="gemini-3.1-flash-image",
                    contents=[
                        final_prompt,
                        types.Part.from_bytes(data=user_image_bytes, mime_type="image/jpeg")
                    ],
                    config=types.GenerateContentConfig(
                        response_modalities=["IMAGE", "TEXT"]
                    )
                )

                # Pull the image out of the response.
                if not response.candidates or not response.candidates[0].content.parts:
                    raise ValueError("model returned no image")

                ai_result_bytes = None
                for part in response.candidates[0].content.parts:
                    if part.inline_data and part.inline_data.mime_type.startswith("image/"):
                        ai_result_bytes = part.inline_data.data
                        break

                if not ai_result_bytes:
                    raise ValueError("no image found in the model response")

            except Exception as e:
                import traceback
                print(f"Gemini API Error: {type(e).__name__}: {e}")
                traceback.print_exc()
                raise ValueError("generation failed, please try again")

            # Log the output dimensions too: a wrong aspect ratio is easier to spot
            try:
                result_img = Image.open(BytesIO(ai_result_bytes))
                print(f"[Gemini] output {result_img.size}, format={result_img.format}")
            except Exception:
                print("[Gemini] PIL could not decode the output (rare); uploading anyway")

        # Upload to the generations bucket
        filename = f"{uuid.uuid4()}.png"
        result_path = f"{user_id}/{filename}"

        try:
            supabase.storage.from_("generations").upload(
                path=result_path,
                file=ai_result_bytes,
                file_options={"content-type": "image/png"}
            )
        except Exception as e:
            raise ValueError(f"could not upload the generated image: {e}")

        # Record the row
        # archetype_id is backfilled by the /api/generate router (it knows both).
        try:
            insert_result = supabase.table("generations").insert({
                "user_id": user_id,
                "template_id": template_id,
                "original_image_path": user_image_path,
                "result_image_path": result_path,
                "thumb_preview": _thumb_preview_b64(ai_result_bytes),
                "client_request_id": client_request_id,
            }).execute()
            generation_id = insert_result.data[0]["id"] if insert_result.data else None
        except Exception as e:
            # Refused, or saved with only the answer lost. Look before deleting. If
            # that fails too, the photo stays, because the row may be there.
            generation_id = _row_of(result_path)
            if generation_id is None:
                # Nobody will ever see this photo, so it must not stay behind.
                supabase.storage.from_("generations").remove([result_path])
                raise ValueError(f"could not write the generations row: {e}")

        # Signed URL back to the client
        try:
            signed_url_response = supabase.storage.from_("generations").create_signed_url(result_path, 3600)
            signed_url = signed_url_response.get("signedURL") or signed_url_response.get("signedUrl")
            if not signed_url:
                raise ValueError(f"unexpected create_signed_url response: {signed_url_response}")
        except Exception as e:
            raise ValueError(f"could not sign the result URL: {e}")

        return {
            "status": "success",
            "signed_url": signed_url,
            "storage_path": result_path,
            "generation_id": str(generation_id) if generation_id else None
        }


ai_painter = AIPainter()

# api/services/ai_painter.py
#
# === 切换 AI 模型：注释/取消注释下面两行之一 ===
#
# from api.services.ai_painter_openai import ai_painter  # ← OpenAI
from api.services.ai_painter_gemini import ai_painter    # ← Gemini

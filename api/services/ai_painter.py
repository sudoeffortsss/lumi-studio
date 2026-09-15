# api/services/ai_painter.py
#
# Model switch: comment out one of the two lines below.
#
# from api.services.ai_painter_openai import ai_painter  # ← OpenAI
from api.services.ai_painter_gemini import ai_painter    # ← Gemini

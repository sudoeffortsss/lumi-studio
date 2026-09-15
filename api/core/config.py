'''
Loads api/.env into typed settings at import time and fails fast on a
missing key, so nothing downstream has to read the file or guess.
'''
from pathlib import Path
from pydantic_settings import BaseSettings

# Resolve api/.env relative to this file, so the working directory the
# process was started from does not matter.
ENV_FILE = Path(__file__).parent.parent / ".env"

class Settings(BaseSettings):
    SUPABASE_URL: str
    SUPABASE_KEY: str  # anon key, RLS-enforced request paths
    SUPABASE_SERVICE_ROLE_KEY: str | None = None  # service role key, bypasses RLS

    # Google Gemini (AI image generation)
    GOOGLE_API_KEY: str | None = None

    # OpenAI (GPT Image generation)
    OPENAI_API_KEY: str | None = None

    # RapidAPI (Sephora product sync)
    RAPID_API_KEY: str | None = None
    RAPID_API_HOST: str | None = None

    # RevenueCat (subscription verification)
    REVENUECAT_SECRET_KEY: str | None = None
    REVENUECAT_PROJECT_ID: str | None = None
    # Webhook auth header value — set in RevenueCat Dashboard
    # → Project Settings → Integrations → Webhook → "Authorization
    # header value". The webhook receiver compares the incoming
    # Authorization header against this exact string. Empty disables
    # the webhook endpoint (returns 503), to prevent accidental
    # entitlement grants from spoofed requests in dev.
    REVENUECAT_WEBHOOK_AUTH: str | None = None

    # Dev bypass: skip the model and return the input image.
    # Must never be true in a deploy config. See FINDINGS F1.
    MOCK_AI: bool = False

    # Dev/staging: skip entitlement_manager gate on /api/generate (all allowed).
    BYPASS_CREDITS: bool = False

    class Config:
        env_file = ENV_FILE
        extra = "ignore"

settings = Settings()
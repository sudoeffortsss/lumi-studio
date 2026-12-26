'''
Loads api/.env into typed settings at import time. Without the two
Supabase keys, and a Gemini key unless MOCK_AI is on, the server does not
start. Any other missing key turns off what needs it.
'''
import os
from pathlib import Path

from pydantic import model_validator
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

    # For development: skip the model and return the input image.
    MOCK_AI: bool = False

    # For development: every look is allowed and nothing is counted.
    BYPASS_CREDITS: bool = False

    @model_validator(mode="after")
    def no_dev_flags_in_production(self):
        """Every answer would still be a 200, so nobody would notice (docs/findings.md
        F1). Cloud Run sets K_SERVICE, and it sends no traffic to a revision that does
        not start, so the one before it stays up."""
        if os.environ.get("K_SERVICE") and (self.MOCK_AI or self.BYPASS_CREDITS):
            raise ValueError("MOCK_AI and BYPASS_CREDITS must be off on Cloud Run")
        return self

    class Config:
        env_file = ENV_FILE
        extra = "ignore"
        hide_input_in_errors = True  # the input is the keys


settings = Settings()

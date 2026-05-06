'''
它是全自动的配置搬运工：在程序启动时把 .env 里的密钥读进内存并检查有没有少填，
让其他代码能安全、方便地直接调用，而不用每次都去读文件。
'''
from pathlib import Path
from pydantic_settings import BaseSettings

# 定位到 api/.env 文件 (无论从哪里运行脚本)
ENV_FILE = Path(__file__).parent.parent / ".env"

class Settings(BaseSettings):
    SUPABASE_URL: str
    SUPABASE_KEY: str  # anon key, 用于普通读写
    SUPABASE_SERVICE_ROLE_KEY: str | None = None  # service role key, 绕过 RLS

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

    # 测试模式：跳过 Gemini 生图，返回假图
    MOCK_AI: bool = False

    # 暂时关掉 free_credits / VIP 计费门：所有 /api/generate 请求都放行，
    # 不扣 credit、不需要 VIP。在定价策略最终化之前先走这条路。
    BYPASS_CREDITS: bool = False

    class Config:
        env_file = ENV_FILE
        extra = "ignore"

settings = Settings()
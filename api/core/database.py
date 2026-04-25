'''
这是为了确保全店上下（所有的 Service）都使用同一个 Supabase 连接通道，
而不是每个人都去开一个新连接（那样会把数据库挤爆）。
'''
from supabase import create_client, Client
from api.core.config import settings

# 普通客户端 (anon key) - 用于 API 请求，受 RLS 策略约束
supabase: Client = create_client(settings.SUPABASE_URL, settings.SUPABASE_KEY)

# 管理员客户端 (service role key) - 用于后台任务如 sync_sephora，绕过 RLS
supabase_admin: Client | None = None
if settings.SUPABASE_SERVICE_ROLE_KEY:
    supabase_admin = create_client(settings.SUPABASE_URL, settings.SUPABASE_SERVICE_ROLE_KEY)
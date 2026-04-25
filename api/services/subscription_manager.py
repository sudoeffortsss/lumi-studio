import requests
from datetime import datetime, timezone
from api.core.database import supabase_admin as supabase
from api.core.config import settings

class SubscriptionManager:
    """
    [会员管家] RevenueCat 的后端代理人。
    
    职责：
    1. check_status_local: 极速查本地数据库 (用于生图阻断)。
    2. sync_with_revenuecat: 去 RevenueCat 查最新收据并同步回本地 (用于 App 启动或恢复购买)。
    """

    def check_status_local(self, user_id: str) -> bool:
        """
        [被动查验] main.py 生图时调用。
        只查数据库，速度快。包含 'Lazy Update' 机制处理过期状态。
        """
        try:
            # 1. 查 users 表
            response = supabase.table("users")\
                .select("is_subscribed, subscription_end_date")\
                .eq("id", user_id)\
                .single()\
                .execute()
            
            if not response.data:
                return False

            user_data = response.data
            is_sub = user_data.get("is_subscribed", False)
            end_date_str = user_data.get("subscription_end_date")

            # 2. 如果标记已经是 False，直接拒
            if not is_sub:
                return False

            # 3. 如果标记是 True，再检查一下日期 (双重保险)
            if end_date_str:
                try:
                    # 解析时间字符串 (兼容 Z 结尾的 UTC 格式)
                    vip_end = datetime.fromisoformat(end_date_str.replace('Z', '+00:00'))
                    
                    # 检查是否过期
                    if vip_end < datetime.now(timezone.utc):
                        print(f"User {user_id} VIP expired locally. Updating DB.")
                        # 过期了，顺手更新一下 DB (Lazy Update)
                        self._update_local_db(user_id, False, None)
                        return False
                except ValueError:
                    # 如果时间格式烂了，为了安全起见，先放行或拒绝（这里选择放行，依靠下一次 sync 修正）
                    pass

            return True

        except Exception as e:
            print(f"⚠️ Local VIP check failed: {e}")
            # 数据库连不上时，为了止损，通常默认为 False
            return False

    def sync_with_revenuecat(self, user_id: str) -> dict:
        """
        [主动同步] 对应流程图步骤 8-11
        前端调用 /api/sync-subscription 时执行。
        去 RevenueCat 查这个 User 到底有没有特权，并更新本地数据库。
        """
        rc_key = settings.REVENUECAT_SECRET_KEY
        rc_project = settings.REVENUECAT_PROJECT_ID
        if not rc_key or not rc_project:
            print("❌ Missing REVENUECAT_SECRET_KEY or REVENUECAT_PROJECT_ID in settings")
            return {"success": False, "message": "Server configuration error"}

        try:
            # 1. 询问 RevenueCat (V2 API)
            url = f"https://api.revenuecat.com/v2/projects/{rc_project}/customers/{user_id}/active_entitlements"
            headers = {
                "Authorization": f"Bearer {rc_key}",
                "Content-Type": "application/json"
            }

            response = requests.get(url, headers=headers)

            if response.status_code != 200:
                print(f"RC Error: {response.text}")
                return {"success": False, "message": "Failed to verify with RevenueCat"}

            data = response.json()
            items = data.get("items", [])

            # 2. 解析权益状态：有 active_entitlements 就是 VIP
            is_active = len(items) > 0
            latest_expiration = None

            if is_active:
                # 从 active entitlements 中提取最晚的过期时间
                now = datetime.now(timezone.utc)
                for item in items:
                    expires_str = item.get("expires_date")
                    if expires_str:
                        try:
                            if latest_expiration is None or expires_str > latest_expiration:
                                latest_expiration = expires_str
                        except ValueError:
                            print(f"Date parse error from RC: {expires_str}")
                            continue

            # 3. 更新 Supabase
            self._update_local_db(user_id, is_active, latest_expiration)

            return {
                "success": True, 
                "is_subscribed": is_active, 
                "message": "Synced successfully"
            }

        except Exception as e:
            print(f"❌ Sync Error: {e}")
            return {"success": False, "message": str(e)}

    def _update_local_db(self, user_id: str, is_active: bool, end_date: str | None):
        """
        写库辅助函数
        """
        try:
            payload = {
                "is_subscribed": is_active,
                "subscription_end_date": end_date
            }
            supabase.table("users").update(payload).eq("id", user_id).execute()
            print(f"✅ Local DB updated for {user_id}: VIP={is_active}")
        except Exception as e:
            print(f"❌ Failed to update local DB: {e}")

# 单例导出
subscription_manager = SubscriptionManager()
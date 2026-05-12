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
        [主动同步] Front-end calls /api/subscription/sync immediately
        after a successful RC purchase/restore to close the webhook
        latency race — without this, the next /api/generate fires
        before the RC webhook lands at /api/webhooks/revenuecat and
        the backend still sees is_subscribed=false.

        Calls RC's V1 subscribers endpoint with the project's secret
        key (sk_...). V1 is the right surface for sk_-style keys —
        the older V2 attempt against the same key was returning 401
        and silently leaving the DB untouched. Logs every step so
        Cloud Run logs make any future failure diagnosable.
        """
        rc_key = settings.REVENUECAT_SECRET_KEY
        if not rc_key:
            print(f"[Sync] ❌ user={user_id} — missing REVENUECAT_SECRET_KEY")
            return {"success": False, "message": "Server configuration error"}

        try:
            url = f"https://api.revenuecat.com/v1/subscribers/{user_id}"
            headers = {
                "Authorization": f"Bearer {rc_key}",
                "X-Platform": "ios",
                "Accept": "application/json",
            }
            print(f"[Sync] user={user_id} → GET {url}")
            response = requests.get(url, headers=headers, timeout=10)
            print(f"[Sync] RC HTTP {response.status_code}")

            if response.status_code != 200:
                print(f"[Sync] ❌ RC body[:500]: {response.text[:500]}")
                return {
                    "success": False,
                    "message": f"RC returned HTTP {response.status_code}",
                }

            subscriber = response.json().get("subscriber", {})
            entitlements = subscriber.get("entitlements") or {}
            subscriptions = subscriber.get("subscriptions") or {}
            print(
                f"[Sync] entitlements={list(entitlements.keys())} "
                f"subscriptions={list(subscriptions.keys())}"
            )

            # "vip" matches the entitlement ID in RC project YOUR_REVENUECAT_PROJECT
            # (same RC project the prior lumistudio app uses; the new
            # Flutter SubscriptionManager.proEntitlement constant is
            # also "vip"). Earlier code checked "pro" against an
            # entitlement that never existed on the dashboard, so
            # every sync silently wrote is_subscribed=false even on
            # a valid paid customer.
            vip = entitlements.get("vip") or {}
            expires_str = vip.get("expires_date")
            is_active = False
            now = datetime.now(timezone.utc)
            if expires_str:
                try:
                    expires_dt = datetime.fromisoformat(
                        expires_str.replace("Z", "+00:00")
                    )
                    is_active = expires_dt > now
                    print(
                        f"[Sync] vip.expires_date={expires_str} "
                        f"→ is_active={is_active} (now={now.isoformat()})"
                    )
                except ValueError as e:
                    print(f"[Sync] ❌ expires_date parse failed: {e}")

            # Detect cadence from active subscription product ID so
            # entitlement_manager can apply the right daily/period
            # cap. Falls back to None (entitlement_manager defaults
            # to monthly caps when subscription_period is null).
            period = None
            if is_active:
                for product_id, sub in subscriptions.items():
                    sub_expires = sub.get("expires_date")
                    if not sub_expires:
                        continue
                    try:
                        sub_expires_dt = datetime.fromisoformat(
                            sub_expires.replace("Z", "+00:00")
                        )
                        if sub_expires_dt <= now:
                            continue
                    except ValueError:
                        continue
                    pid_lower = product_id.lower()
                    if "week" in pid_lower or "wk" in pid_lower:
                        period = "weekly"
                    elif "year" in pid_lower or "annual" in pid_lower or "yr" in pid_lower:
                        period = "yearly"
                    elif "month" in pid_lower or "mo" in pid_lower:
                        period = "monthly"
                    if period:
                        print(
                            f"[Sync] detected period={period} from "
                            f"product_id={product_id}"
                        )
                        break

            self._update_local_db(user_id, is_active, expires_str, period)

            return {
                "success": True,
                "is_subscribed": is_active,
                "subscription_end_date": expires_str,
                "subscription_period": period,
                "message": "Synced successfully",
            }

        except Exception as e:
            print(f"[Sync] ❌ Exception for user={user_id}: {e}")
            import traceback
            traceback.print_exc()
            return {"success": False, "message": str(e)}

    def _update_local_db(
        self,
        user_id: str,
        is_active: bool,
        end_date: str | None,
        period: str | None = None,
    ):
        """Write through the synced state to public.users. Logs the
        affected row count so a silent zero-row update (user_id miss,
        RLS rejection, etc.) shows up in Cloud Run logs.
        """
        try:
            payload: dict = {
                "is_subscribed": is_active,
                "subscription_end_date": end_date,
            }
            if period is not None:
                payload["subscription_period"] = period
            result = (
                supabase.table("users").update(payload).eq("id", user_id).execute()
            )
            affected = len(result.data) if result.data else 0
            print(
                f"[Sync] DB write user={user_id} "
                f"is_subscribed={is_active} end_date={end_date} "
                f"period={period} affected_rows={affected}"
            )
        except Exception as e:
            print(f"[Sync] ❌ DB update failed for user={user_id}: {e}")

# 单例导出
subscription_manager = SubscriptionManager()
import random
import string
import time
from datetime import datetime, timezone
from api.core.database import supabase_admin as supabase

class ReferralManager:
    """
    [财务总监] Referral Manager
    负责：积分扣减、新用户兑换码校验、老用户裂变任务管理。
    核心安全机制：使用 Database RPC 处理高并发扣库存，杜绝超卖。
    """
    
    # 核心设定：每次奖励固定 1 分
    FIXED_REWARD = 1 
    # 裂变任务目标：拉 3 个人
    MISSION_GOAL = 3

    # ==================================================================
    # 💰 基础业务：扣费 (Spending)
    # ==================================================================
    def deduct_credit(self, user_id: str, amount: int = 1) -> bool:
        try:
            print(f"🕵️‍♂️ 正在查询用户: {user_id}")
            
            # 1. 查余额
            res = supabase.table("users").select("free_credits").eq("id", user_id).single().execute()
            
            # 打印数据库到底返回了什么
            print(f"📦 数据库返回: {res.data}")

            if not res.data:
                print("❌ 失败原因：数据库里没找到这个 User ID (或者被 RLS 挡住了)")
                return False
            
            current = res.data.get("free_credits", 0)
            print(f"💰 当前余额: {current}")

            # 2. 余额不足
            if current < amount:
                print("❌ 失败原因：余额不足")
                return False


            # 3. 执行扣款
            # 注意：对于单用户的扣款，并发概率极低，直接 Update 即可
            supabase.table("users").update({
                "free_credits": current - amount
            }).eq("id", user_id).execute()
            
            return True
        except Exception as e:
            print(f"❌ Deduct failed for {user_id}: {e}")
            return False

    def refund_credit(self, user_id: str, amount: int = 1) -> bool:
        """
        [退款] AI 生成失败时调用，将已扣积分退还给用户。
        """
        try:
            # 1. 查当前余额
            res = supabase.table("users").select("free_credits").eq("id", user_id).single().execute()
            if not res.data:
                print(f"❌ Refund failed: User {user_id} not found")
                return False

            current = res.data.get("free_credits", 0)

            # 2. 执行退款
            supabase.table("users").update({
                "free_credits": current + amount
            }).eq("id", user_id).execute()

            print(f"✅ Refund success: User {user_id} +{amount} credit (new balance: {current + amount})")
            return True
        except Exception as e:
            print(f"❌ Refund failed for {user_id}: {e}")
            return False

    # ==================================================================
    # 🎁 核心业务 A：输入码 (Input Side / Consumer)
    # ==================================================================
    def redeem_code(self, user_id: str, code: str) -> dict:
        """
        [新人兑换] 用户输入兑换码。
        逻辑：RPC原子扣减库存 -> 新人得利 -> (如果任务达成) 邀请人得利。
        """
        code = code.strip()
        
        # --- 1. 查人 (Check User Status) ---
        # 必须确保 users 表已有 redeemed_code, redeemed_at 字段
        user_res = supabase.table("users")\
            .select("free_credits, redeemed_code")\
            .eq("id", user_id)\
            .single()\
            .execute()
        
        if not user_res.data:
            return {"success": False, "message": "User not found."}
        
        user_data = user_res.data

        # 🛑 全局锁：一号一次 (One Time Only)
        if user_data.get("redeemed_code") is not None:
             return {
                 "success": False, 
                 "message": "You have already redeemed a code. Only one redemption per account allowed!"
             }

        # --- 2. 查码 (Verify Code - Pre-check) ---
        # 先简单查一下，给用户友好的报错（虽然 RPC 也会拦截，但那是最后的防线）
        code_res = supabase.table("referral_codes")\
            .select("owner_id, is_active")\
            .eq("code", code)\
            .maybe_single()\
            .execute()
        
        if not code_res.data:
            return {"success": False, "message": "Invalid redemption code."}
        
        # 🛡️ 防自产自销
        if code_res.data.get("owner_id") == user_id:
            return {"success": False, "message": "You cannot redeem your own code."}
        
        # 🛡️ 查是否被禁用
        if code_res.data.get("is_active") is False:
             return {"success": False, "message": "This code is no longer active."}

        # --- 3. RPC 原子操作 (Atomic Transaction) ---
        try:
            # 调用我们在数据库定义的 increment_usage 函数
            # 这个函数在 SQL 层面执行：UPDATE ... WHERE usage_count < max_uses
            rpc_res = supabase.rpc("increment_usage", {"code_input": code}).execute()
            
            # RPC 返回结构: {'success': True, 'usage_count': 3, 'max_uses': 3, 'owner_id': '...'}
            result_data = rpc_res.data 

            # 🛑 失败判定：如果数据库返回 False，说明刚才那一瞬间库存被抢光了
            if not result_data or not result_data.get("success"):
                return {"success": False, "message": "This code has reached its usage limit."}
            
            # ✅ 成功拿到名额
            current_usage = result_data.get("usage_count")
            max_uses = result_data.get("max_uses")
            owner_id = result_data.get("owner_id")

            # 🛡️ 防御性检查：确保 RPC 返回值完整
            # 必须确保这三个核心字段都有值，且不为 None (0 是允许的，但 None 不行)
            if current_usage is None or max_uses is None or owner_id is None:
                print(f"⚠️ Critical: RPC returned incomplete data: {result_data}")
                return {"success": False, "message": "System error (Data Integrity). Please try again."}

            # --- 4. 给当前用户发奖 (Consumer Reward) ---
            now_ts = datetime.now(timezone.utc).isoformat()
            new_credits = user_data["free_credits"] + self.FIXED_REWARD

            supabase.table("users").update({
                "free_credits": new_credits,
                "redeemed_code": code,    # 永久印记
                "redeemed_at": now_ts     # 记录时间
            }).eq("id", user_id).execute()

            # --- 5. 触发裂变任务判定 (Mission Check) ---
            # 只有当 current_usage 刚好等于 max_uses (例如 3) 时，才发奖
            # 因为 RPC 保证了原子递增，所以不会出现两个请求同时返回 usage_count=3 的情况
            if owner_id and current_usage == max_uses:
                self._reward_mission_owner(owner_id, code)

            return {
                "success": True, 
                "message": f"Code redeemed! You got {self.FIXED_REWARD} free trial.", 
                "new_balance": new_credits
            }

        except Exception as e:
            print(f"Redeem Error: {e}")
            return {"success": False, "message": "System busy. Please try again."}

    # ==================================================================
    # 核心业务 B：生成分享码 (Output Side / Producer)
    # ==================================================================
    def get_or_create_my_code(self, user_id: str) -> dict:
        """
        [懒加载] 获取用户的专属邀请码。
        逻辑：One User = One Code (Lifetime).
        如果库里有，返回旧的；如果没有，生成新的并锁定目标为 3。
        """
        try:
            # 1. 先查库：这个用户有没有码？
            existing = supabase.table("referral_codes")\
                .select("*")\
                .eq("owner_id", user_id)\
                .execute()

            if existing.data and len(existing.data) > 0:
                row = existing.data[0]
                # 判定任务是否已完成
                is_completed = row["usage_count"] >= row["max_uses"]
                return {
                    "success": True,
                    "code": row["code"],
                    "usage_count": row["usage_count"],
                    "max_uses": row["max_uses"],
                    "is_completed": is_completed 
                }

            # 2. 如果没有，生成一个新码
            # 循环几次以防止生成的随机码刚好和别人的撞车 (虽然概率极低)
            new_code = None
            for _ in range(3):
                temp_code = self._generate_random_code()
                # 简单查重
                check = supabase.table("referral_codes").select("code").eq("code", temp_code).execute()
                if not check.data:
                    new_code = temp_code
                    break
            
            if not new_code:
                return {"success": False, "message": "Failed to generate unique code, please try again."}
            
            # 3. 存入库 (设定目标为 3)
            data = {
                "code": new_code,
                "owner_id": user_id,
                "max_uses": self.MISSION_GOAL, # 目标锁死为 3
                "usage_count": 0,
                "is_active": True
                # created_at 由 DB 默认值处理
            }
            
            supabase.table("referral_codes").insert(data).execute()
            
            return {
                "success": True,
                "code": new_code,
                "usage_count": 0,
                "max_uses": self.MISSION_GOAL,
                "is_completed": False
            }

        except Exception as e:
            # 捕获唯一约束冲突 (Unique Constraint)
            # 场景：极短时间内用户点了两次，第一次刚插入，第二次又来了
            if "unique constraint" in str(e) or "duplicate key" in str(e):
                # 递归重试一次，这次肯定能查到了
                return self.get_or_create_my_code(user_id)
                
            print(f"Create Code Error: {e}")
            return {"success": False, "message": "Failed to generate code."}

    # ==================================================================
    # 🔧 内部工具 (Helpers)
    # ==================================================================
    def _reward_mission_owner(self, owner_id: str, code: str):
        """
        [任务奖励] 当 usage_count 达到 3 时调用。给主人加分。
        """
        try:
            # 1. 查主人当前积分
            user_res = supabase.table("users").select("free_credits").eq("id", owner_id).single().execute()
            if user_res.data:
                curr = user_res.data.get("free_credits", 0)
                
                # 2. 加分
                supabase.table("users").update({
                    "free_credits": curr + self.FIXED_REWARD
                }).eq("id", owner_id).execute()
                
            # 3. 将码设为非激活 (逻辑上任务结束)
            # 虽然 max_uses 挡住了，但设为 false 语义更清晰
            supabase.table("referral_codes").update({
                "is_active": False
            }).eq("code", code).execute()
            
            print(f"🎉 Mission Complete! User {owner_id} rewarded via code {code}.")
            
        except Exception as e:
            # 即使发奖失败，只要积分没加错，可以容忍。
            # 生产环境建议这里加日志监控报警
            print(f"Failed to reward owner {owner_id}: {e}")
    
    def _generate_random_code(self, length=6):
        """
        生成 6 位防混淆邀请码。
        去除: 0, O, 1, I (避免用户输错)
        空间: 32^6 ≈ 10亿组合 (足够 TikTok 爆发使用，且极难被猜中)
        """
        # 候选字符集 (32个)
        # 0和O去掉，1和I去掉
        candidates = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
        
        return ''.join(random.choice(candidates) for _ in range(length))

# 单例导出
referral_manager = ReferralManager()
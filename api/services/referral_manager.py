import random
from api.core.database import supabase_admin as supabase


class ReferralManager:
    """
    Growth scaffolding: referral code rows in `referral_codes` + my-code API.
    Credit-based redeem/reward paths removed with `users.free_credits`.
    """

    MISSION_GOAL = 3

    def redeem_code(self, user_id: str, code: str) -> dict:
        """
        Disabled in V1. Endpoint kept for stability; re-enable when product
        defines rewards without `free_credits`.
        """
        _ = (user_id, code)
        return {
            "success": False,
            "message": "Referral redemption is not available.",
        }

    def get_or_create_my_code(self, user_id: str) -> dict:
        """
        Lazy-create one referral_codes row per user (lifetime).
        """
        try:
            existing = (
                supabase.table("referral_codes")
                .select("*")
                .eq("owner_id", user_id)
                .execute()
            )

            if existing.data and len(existing.data) > 0:
                row = existing.data[0]
                is_completed = row["usage_count"] >= row["max_uses"]
                return {
                    "success": True,
                    "code": row["code"],
                    "usage_count": row["usage_count"],
                    "max_uses": row["max_uses"],
                    "is_completed": is_completed,
                }

            new_code = None
            for _ in range(3):
                temp_code = self._generate_random_code()
                check = (
                    supabase.table("referral_codes")
                    .select("code")
                    .eq("code", temp_code)
                    .execute()
                )
                if not check.data:
                    new_code = temp_code
                    break

            if not new_code:
                return {
                    "success": False,
                    "message": "Failed to generate unique code, please try again.",
                }

            data = {
                "code": new_code,
                "owner_id": user_id,
                "max_uses": self.MISSION_GOAL,
                "usage_count": 0,
                "is_active": True,
            }

            supabase.table("referral_codes").insert(data).execute()

            return {
                "success": True,
                "code": new_code,
                "usage_count": 0,
                "max_uses": self.MISSION_GOAL,
                "is_completed": False,
            }

        except Exception as e:
            if "unique constraint" in str(e) or "duplicate key" in str(e):
                return self.get_or_create_my_code(user_id)

            print(f"Create Code Error: {e}")
            return {"success": False, "message": "Failed to generate code."}

    def _generate_random_code(self, length=6):
        candidates = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
        return "".join(random.choice(candidates) for _ in range(length))


referral_manager = ReferralManager()

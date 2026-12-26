import requests
from datetime import datetime, timezone
from typing import Optional

from api.core.database import supabase_admin as supabase
from api.core.config import settings

class SubscriptionManager:
    """
    Backend proxy for RevenueCat.

    sync_with_revenuecat asks RevenueCat and writes the answer to our own
    database. It runs when the app's copy changes, after a purchase or a
    restore, and on every RevenueCat webhook. A generation is gated by
    entitlement_manager, which reads only that database.
    """

    def check_status_local(self, user_id: str) -> bool:
        """
        Answers GET /api/subscription/status.
        Database only, no network. Expiry is handled lazily: a row that has
        passed its date is corrected here rather than by a sweep.
        """
        try:
            # Read the users row.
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

            # Already marked inactive: done.
            if not is_sub:
                return False

            # Marked active. Check the date too, because the flag can be
            # stale if a RevenueCat expiry webhook was dropped.
            if end_date_str:
                try:
                    # Accepts the Z-suffixed UTC form RevenueCat sends.
                    vip_end = datetime.fromisoformat(end_date_str.replace('Z', '+00:00'))
                    

                    if vip_end < datetime.now(timezone.utc):
                        print(f"User {user_id} VIP expired locally. Updating DB.")
                        # Expired. Correct the row on the way past.
                        self._update_local_db(user_id, False, None)
                        return False
                except ValueError:
                    # Unparseable date: fail OPEN, let the user through and
                    # let the next sync correct it. A paying user locked out
                    # by our own parse bug is worse than one free generation.
                    pass

            return True

        except Exception as e:
            print(f"⚠️ Local VIP check failed: {e}")
            # Database unreachable: fail CLOSED. Unlike the parse case above,
            # here we know nothing at all, so we do not hand out access.
            return False

    def sync_with_revenuecat(self, user_id: str) -> dict:
        """Force-sync this user's entitlement state from RevenueCat
        to public.users. Called by the Flutter client immediately
        after a successful RC purchase/restore so the next
        /api/generate doesn't fall into the webhook latency race.

        Tries V1 `/v1/subscribers/{id}` first, falls back to V2
        `/v2/projects/{proj}/customers/{id}/active_entitlements` on
        non-200. Both endpoints accept the legacy sk_ secret key in
        principle, but specific RC projects + key permission scopes
        sometimes only authorize one or the other. Logging captures
        both attempts so a 403 on one path is diagnosable from a
        single Cloud Run read.
        """
        rc_key = settings.REVENUECAT_SECRET_KEY
        rc_project = settings.REVENUECAT_PROJECT_ID
        if not rc_key:
            print(f"[Sync] ❌ user={user_id} — missing REVENUECAT_SECRET_KEY")
            return {"success": False, "message": "Server configuration error"}

        try:
            # --- Attempt 1: V1 subscribers endpoint ---
            v1_result = self._try_v1(user_id, rc_key)
            if v1_result is not None:
                is_active, expires_str, period = v1_result
                self._update_local_db(user_id, is_active, expires_str, period)
                # V1.0.1 PAYG: also idempotently grant any new credit
                # pack transactions RC knows about. Uses the same V1
                # endpoint (one extra GET — could be merged into a
                # single fetch later if perf matters).
                self._reconcile_credits(user_id, rc_key)
                return {
                    "success": True,
                    "is_subscribed": is_active,
                    "subscription_end_date": expires_str,
                    "subscription_period": period,
                    "via": "v1",
                    "message": "Synced successfully",
                }

            # --- Attempt 2: V2 active_entitlements endpoint ---
            if not rc_project:
                print(
                    f"[Sync] ❌ V1 failed AND REVENUECAT_PROJECT_ID missing — "
                    f"cannot try V2 fallback"
                )
                return {"success": False, "message": "Both RC endpoints unavailable"}

            v2_result = self._try_v2(user_id, rc_key, rc_project)
            if v2_result is not None:
                is_active, expires_str, period = v2_result
                self._update_local_db(user_id, is_active, expires_str, period)
                # V1.0.1 PAYG: V2 /active_entitlements doesn't expose
                # non_subscriptions, so we still hit the V1 subscriber
                # endpoint for credit reconciliation. If V1 is fully
                # deprecated by RC later, swap to V2's
                # /customers/{id}/transactions endpoint.
                self._reconcile_credits(user_id, rc_key)
                return {
                    "success": True,
                    "is_subscribed": is_active,
                    "subscription_end_date": expires_str,
                    "subscription_period": period,
                    "via": "v2",
                    "message": "Synced successfully",
                }

            return {
                "success": False,
                "message": "Both V1 and V2 RC calls failed — see Cloud Run logs",
            }

        except Exception as e:
            print(f"[Sync] ❌ Exception for user={user_id}: {e}")
            import traceback
            traceback.print_exc()
            return {"success": False, "message": str(e)}

    def _try_v1(self, user_id: str, rc_key: str):
        """Hit V1 /subscribers/{id}. Returns (is_active, expires, period)
        on 200, None on any other status (caller falls back to V2)."""
        url = f"https://api.revenuecat.com/v1/subscribers/{user_id}"
        headers = {
            "Authorization": f"Bearer {rc_key}",
            "X-Platform": "ios",
            "Accept": "application/json",
        }
        print(f"[Sync][V1] user={user_id} → GET {url}")
        try:
            response = requests.get(url, headers=headers, timeout=10)
        except requests.RequestException as e:
            print(f"[Sync][V1] ❌ request error: {e}")
            return None
        print(f"[Sync][V1] RC HTTP {response.status_code}")
        if response.status_code != 200:
            print(f"[Sync][V1] body[:500]: {response.text[:500]}")
            return None

        subscriber = response.json().get("subscriber", {})
        entitlements = subscriber.get("entitlements") or {}
        subscriptions = subscriber.get("subscriptions") or {}
        print(
            f"[Sync][V1] entitlements={list(entitlements.keys())} "
            f"subscriptions={list(subscriptions.keys())}"
        )

        pro = entitlements.get("pro") or {}
        expires_str = pro.get("expires_date")
        is_active = self._is_expires_active(expires_str, "[Sync][V1] pro")
        period = self._detect_period_from_subs(subscriptions) if is_active else None
        return is_active, expires_str, period

    def _try_v2(self, user_id: str, rc_key: str, rc_project: str):
        """Hit V2 /projects/{proj}/customers/{id}/active_entitlements.
        Returns (is_active, latest_expires, period) on 200, None on
        any other status."""
        url = (
            f"https://api.revenuecat.com/v2/projects/{rc_project}"
            f"/customers/{user_id}/active_entitlements"
        )
        headers = {
            "Authorization": f"Bearer {rc_key}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        }
        print(f"[Sync][V2] user={user_id} → GET {url}")
        try:
            response = requests.get(url, headers=headers, timeout=10)
        except requests.RequestException as e:
            print(f"[Sync][V2] ❌ request error: {e}")
            return None
        print(f"[Sync][V2] RC HTTP {response.status_code}")
        if response.status_code != 200:
            print(f"[Sync][V2] body[:500]: {response.text[:500]}")
            return None

        import json
        data = response.json()
        items = data.get("items", [])
        print(f"[Sync][V2] active_entitlement_count={len(items)}")
        # Log raw items so any future RC schema drift surfaces in
        # one read. Earlier guess at field names (lookup_key /
        # expires_date / product_identifier) returned None for every
        # field — V2's actual shape used different keys.
        for i, it in enumerate(items):
            print(f"[Sync][V2] item[{i}] raw: {json.dumps(it)[:500]}")

        # Pick the active entitlement. RC V2's /active_entitlements
        # schema (verified live 2026-05-13) returns:
        #   {"entitlement_id": "entl...", "expires_at": <epoch_ms>,
        #    "object": "customer.active_entitlement"}
        # NO lookup_key (so a "pro" string match always misses) and
        # NO product_identifier (so period must be inferred from
        # duration). Strategy: this app declares a single entitlement,
        # so any active item IS our pro entitlement — take the first.
        # The named-lookup branch is preserved for forward-compat in
        # case RC ever returns lookup_key on this endpoint.
        def _ent_key(it: dict) -> str:
            return (
                it.get("lookup_key")
                or it.get("entitlement_identifier")
                or it.get("identifier")
                or it.get("key")
                or ""
            )

        def _ent_expires_iso(it: dict) -> Optional[str]:
            """Normalize expires to ISO 8601. V2 currently returns
            epoch-ms numbers under `expires_at`; older docs / V1
            returns ISO strings under `expires_date`. Handle both."""
            raw = (
                it.get("expires_date")
                or it.get("expires_at")
                or it.get("expiration_at")
                or it.get("expiration_date")
            )
            if raw is None:
                return None
            if isinstance(raw, (int, float)):
                return datetime.fromtimestamp(
                    raw / 1000, tz=timezone.utc
                ).isoformat()
            return str(raw)

        def _ent_product(it: dict) -> str:
            return (
                it.get("product_identifier")
                or it.get("product_id")
                or it.get("store_product_identifier")
                or (it.get("product") or {}).get("identifier")
                or (it.get("product") or {}).get("id")
                or ""
            )

        named_match = next(
            (it for it in items if _ent_key(it).lower() == "pro"),
            None,
        )
        active_item = named_match or (items[0] if items else None)
        if active_item is None:
            return False, None, None
        if named_match is None and items:
            # The count is also on the active_entitlement_count line above,
            # but it is repeated here on purpose: this is the line somebody
            # greps for when a subscription looks wrong, and on its own the
            # old version could not distinguish "one active item, the pick
            # was forced" from "several, the pick was arbitrary".
            print(
                f"[Sync][V2] no 'pro' lookup_key match; using item[0] of "
                f"{len(items)} active as the pro entitlement (entitlement_id="
                f"{active_item.get('entitlement_id')})"
                + (
                    "; MORE THAN ONE ACTIVE ITEM, this pick is "
                    "response-order dependent"
                    if len(items) > 1
                    else ""
                )
            )

        expires_str = _ent_expires_iso(active_item)
        is_active = self._is_expires_active(expires_str, "[Sync][V2] pro")

        period = None
        if is_active:
            pid = _ent_product(active_item).lower()
            if pid:
                if "week" in pid or "wk" in pid:
                    period = "weekly"
                elif "year" in pid or "annual" in pid or "yr" in pid:
                    period = "yearly"
                elif "month" in pid or "mo" in pid:
                    period = "monthly"
                print(f"[Sync][V2] detected period={period} from product_id={pid}")
            if period is None:
                period = self._infer_period_from_expires(expires_str)
                print(
                    f"[Sync][V2] no product_id in V2 response; inferred "
                    f"period={period} from expires={expires_str}"
                )

        return is_active, expires_str, period

    def _infer_period_from_expires(
        self, expires_str: Optional[str]
    ) -> Optional[str]:
        """Infer subscription cadence from time-to-expiry. Used when
        RC V2 /active_entitlements doesn't return product_id.

        Bucket strategy handles both Apple sandbox (compressed time:
        weekly→3min, monthly→5min, yearly→1hr) and production
        durations (weekly→7d, monthly→30d, yearly→365d) by switching
        bucket scale based on whether remaining < 1 day.
        """
        if not expires_str:
            return None
        try:
            expires_dt = datetime.fromisoformat(
                expires_str.replace("Z", "+00:00")
            )
        except ValueError:
            return None
        remaining = (expires_dt - datetime.now(timezone.utc)).total_seconds()
        if remaining <= 0:
            return None
        if remaining < 86400:
            # Sandbox bucket. Sandbox times: 180s/300s/3600s for
            # weekly/monthly/yearly.
            if remaining < 240:
                return "weekly"
            if remaining < 1800:
                return "monthly"
            return "yearly"
        # Production bucket.
        days = remaining / 86400.0
        if days < 14:
            return "weekly"
        if days < 200:
            return "monthly"
        return "yearly"

    def _is_expires_active(self, expires_str, tag: str) -> bool:
        """Parse an RC expires_date string. Returns True iff it's in
        the future. `tag` is just a log prefix."""
        if not expires_str:
            return False
        try:
            expires_dt = datetime.fromisoformat(
                expires_str.replace("Z", "+00:00")
            )
            now = datetime.now(timezone.utc)
            active = expires_dt > now
            print(
                f"{tag}.expires_date={expires_str} → is_active={active} "
                f"(now={now.isoformat()})"
            )
            return active
        except ValueError as e:
            print(f"{tag} ❌ expires_date parse failed: {e}")
            return False

    def _detect_period_from_subs(self, subscriptions: dict):
        """V1 subscriber response carries subscriptions keyed by
        product_id. Pick the first active one and infer cadence from
        the product identifier string."""
        now = datetime.now(timezone.utc)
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
                print(f"[Sync] period=weekly from product_id={product_id}")
                return "weekly"
            if "year" in pid_lower or "annual" in pid_lower or "yr" in pid_lower:
                print(f"[Sync] period=yearly from product_id={product_id}")
                return "yearly"
            if "month" in pid_lower or "mo" in pid_lower:
                print(f"[Sync] period=monthly from product_id={product_id}")
                return "monthly"
        return None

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

        Mirrors apply_subscription_event (webhook path): when a user
        transitions from non-subscribed → subscribed, open a fresh
        usage-cap period (period_started_at = now, period_generations
        = 0). Without this, the daily-cap check sees pre-subscription
        trial generations as "today's usage" and locks the user out
        of their first paid generation. Existing subscribers renewing
        keep their period — don't penalize the calendar boundary.
        """
        try:
            payload: dict = {
                "is_subscribed": is_active,
                "subscription_end_date": end_date,
            }
            if period is not None:
                payload["subscription_period"] = period

            if is_active:
                existing = (
                    supabase.table("users")
                    .select(
                        "is_subscribed, subscription_end_date, period_started_at"
                    )
                    .eq("id", user_id)
                    .single()
                    .execute()
                ).data or {}
                was_active = self._row_is_active(existing)
                missing_period = existing.get("period_started_at") is None
                # Period reset triggers (rolling-window window for cap):
                #   1. non-sub → sub transition (matches webhook path)
                #   2. already-sub but period_started_at is NULL — a
                #      self-heal for users who subscribed before
                #      this codepath set period_started_at (otherwise
                #      they'd be stuck with prior-trial gens counting
                #      against today's daily cap indefinitely)
                if not was_active or missing_period:
                    payload["period_started_at"] = datetime.now(
                        timezone.utc
                    ).isoformat()
                    payload["period_generations"] = 0
                    print(
                        f"[Sync] user={user_id} resetting period_started_at "
                        f"(was_active={was_active}, missing_period={missing_period})"
                    )
                # Daily counter reset triggers (separate from period):
                # ONLY on true non-sub → sub transition. Same-day
                # re-subscribe after expiry (sandbox: 3 min; prod:
                # billing-issue then payment-fixed, or cancel→resub
                # within one UTC day) otherwise inherits the prior
                # subscription's `daily_generations` value, immediately
                # tripping the daily cap on the first paid generation
                # post-resubscribe (caught 2026-05-13 in a sandbox
                # test — user paid for new weekly and got daily_cap_hit
                # 402 on the very next /api/generate call).
                #
                # NOT triggered on missing_period self-heal because the
                # user was already active in that branch; their
                # `daily_generations` value reflects today's actual
                # usage, not a stale prior subscription's count.
                #
                # `last_generation_at` is intentionally NOT cleared —
                # it drives DAU/WAU analytics and would briefly orphan
                # the user from "recently active" rollups. Daily reset
                # works correctly without touching it: can_generate
                # reads `daily_generations` cached value (now 0), and
                # record_generation will increment from 0 → 1 on the
                # next gen via its UTC-date-equality branch.
                if not was_active:
                    payload["daily_generations"] = 0
                    print(
                        f"[Sync] user={user_id} resetting daily_generations=0 "
                        f"(was_active=False, true reactivation)"
                    )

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

    def _row_is_active(self, row: dict) -> bool:
        """Local copy of entitlement_manager._is_subscription_active —
        kept here to avoid a circular import. is_subscribed=true with
        a missing end_date is treated as active (matches the rest of
        the system)."""
        if not row.get("is_subscribed"):
            return False
        end = row.get("subscription_end_date")
        if not end:
            return True
        try:
            end_dt = datetime.fromisoformat(end.replace("Z", "+00:00"))
            return end_dt > datetime.now(timezone.utc)
        except ValueError:
            return False

    def look_for_credit_packs(self, user_id: str) -> None:
        """Ask RevenueCat what this user bought and add the packs we do not
        have. The only way credits are ever added."""
        rc_key = settings.REVENUECAT_SECRET_KEY
        if not rc_key:
            print(f"[Credits Sync] user={user_id} missing REVENUECAT_SECRET_KEY")
            return
        self._reconcile_credits(user_id, rc_key)

    def _reconcile_credits(self, user_id: str, rc_key: str) -> None:
        """V1.0.1 PAYG: idempotently grant credit pack transactions
        RC has on record but our DB hasn't seen yet.

        Strategy: GET /v1/subscribers/{id}, walk
        subscriber.non_subscriptions (a dict keyed by product_id with
        per-product transaction history), call
        credit_manager.grant_credits for each transaction. The UNIQUE
        constraint on credit_pack_purchases.rc_transaction_id absorbs
        replays — first call grants, subsequent calls no-op.

        Also called from sync_with_revenuecat, which catches:
            (a) client crashing between Apple charge and the
                /api/credits/purchase POST
            (b) webhook arriving before the client's POST (race)
            (c) restore-purchases on a new device (RC has tx, our
                DB doesn't yet)

        Best-effort: any failure is logged but not raised. A pack that
        was not added stays out of the ledger, so the purchase stays
        unconfirmed and the next look tries again.
        """
        from api.services import credit_manager

        url = f"https://api.revenuecat.com/v1/subscribers/{user_id}"
        headers = {
            "Authorization": f"Bearer {rc_key}",
            "X-Platform": "ios",
            "Accept": "application/json",
        }
        try:
            response = requests.get(url, headers=headers, timeout=10)
        except requests.RequestException as e:
            print(f"[Credits Sync] user={user_id} request error: {e}")
            return
        if response.status_code != 200:
            print(
                f"[Credits Sync] user={user_id} RC HTTP "
                f"{response.status_code}, body[:200]: {response.text[:200]}"
            )
            return

        non_subs = (
            response.json().get("subscriber", {}).get("non_subscriptions")
            or {}
        )
        print(
            f"[Credits Sync] user={user_id} RC returned "
            f"non_subscriptions.product_ids={list(non_subs.keys())} "
            f"(total_keys={len(non_subs)})"
        )
        processed = 0
        for product_id, transactions in non_subs.items():
            if not credit_manager.is_credit_pack_product(product_id):
                print(
                    f"[Credits Sync] user={user_id} skip unknown "
                    f"product_id={product_id}"
                )
                continue
            if not isinstance(transactions, list):
                print(
                    f"[Credits Sync] user={user_id} unexpected non-list "
                    f"transactions for product={product_id}: "
                    f"type={type(transactions).__name__}"
                )
                continue
            print(
                f"[Credits Sync] user={user_id} product={product_id} "
                f"has {len(transactions)} tx(s)"
            )
            for tx in transactions:
                if not isinstance(tx, dict):
                    continue
                tx_id = (
                    tx.get("id")
                    or tx.get("store_transaction_identifier")
                    or tx.get("transaction_identifier")
                )
                if not tx_id:
                    print(
                        f"[Credits Sync] user={user_id} skipping tx "
                        f"with no id field (keys={list(tx.keys())})"
                    )
                    continue
                purchase_dt = None
                purchase_dt_str = tx.get("purchase_date")
                if purchase_dt_str:
                    try:
                        purchase_dt = datetime.fromisoformat(
                            purchase_dt_str.replace("Z", "+00:00")
                        )
                    except ValueError:
                        pass
                try:
                    new_balance = credit_manager.grant_credits(
                        user_id=user_id,
                        product_id=product_id,
                        rc_transaction_id=str(tx_id),
                        purchased_at=purchase_dt,
                        price_paid_local=None,
                        store="app_store",
                    )
                    processed += 1
                    print(
                        f"[Credits Sync] user={user_id} granted "
                        f"product={product_id} tx={tx_id} "
                        f"new_balance={new_balance} (idempotent if replay)"
                    )
                except Exception as e:
                    print(
                        f"[Credits Sync] grant FAILED user={user_id} "
                        f"product={product_id} tx={tx_id}: "
                        f"{type(e).__name__}: {e}"
                    )
        if processed:
            print(
                f"[Credits Sync] user={user_id} processed {processed} "
                f"non_subscription tx(s)"
            )
        else:
            print(
                f"[Credits Sync] user={user_id} processed 0 credit "
                f"transactions — either RC has none yet (sandbox "
                f"propagation lag, can be 0-30s) or all were already "
                f"granted on a prior sync"
            )

# Module-level singleton.
subscription_manager = SubscriptionManager()
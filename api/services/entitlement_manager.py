"""Entitlement manager — V1 subscription + trial + hybrid daily/period cap gate.

Runs server-side because client trust isn't enough: a user can
sideload, mod, or sniff the app and bypass any client-only check.
RevenueCat's webhook + this manager together are the source of truth
for "is this /api/generate call allowed?".

State sources:
    1. RevenueCat webhook → users.is_subscribed +
       subscription_period + subscription_end_date
       (apply_subscription_event below)
    2. /api/generate first call → users.trial_started_at
       (start_trial_if_needed below, called from can_generate)
    3. Each successful /api/generate → counter increments
       (record_generation below)

V1 rules (trial cap reverted to 10 on 2026-05-07 after 5 was tried for
half a day and judged too tight):
    Trial:    10 generations, lifetime (no calendar window — gen-count
              is the only ceiling). trial_started_at is still recorded
              for analytics but never gates.
    Weekly:   $6.99/wk + 10 gens/day cap + 35 gens/week cap
    Monthly:  $9.99/mo + 7 gens/day cap + 80 gens/month cap
    Yearly:   $59.99/yr + 5 gens/day cap + 60 gens/month cap

Why hybrid (daily + period) not just period:
    AI photo apps have right-skewed usage — users do 5-10 gens on
    day 1-2 (binge), then taper. A period-only cap (e.g. 80/month)
    means a binge user burns through a chunk on day 1-2 and may hit
    the cap mid-month with no warning, writing 1-star reviews.
    The daily cap smooths the burn rate and gives users a friendly
    "Lumi resets tomorrow" message daily, while the period cap
    controls aggregate cost. Whichever hits first.

Upgrade-ladder behavior (v1):
    weekly user hits cap → frontend shows PaywallScreen filtered to
        monthly + yearly only (Yearly highlighted as best value)
    monthly user hits cap → frontend shows PaywallScreen filtered to
        yearly only ("Save $60/year" badge)
    yearly user hits cap → frontend shows friendly snackbar
        ("Resets in X days") — no upgrade in V1
        (V1.1 will add Credit Pack consumable IAP)

The manager exposes:
    can_generate(user_id) -> EntitlementCheck
        Single decision point. Backend's /api/generate calls this
        before invoking the AI painter; rejects with 402 + a
        machine-readable `reason` so the client can route to paywall
        OR show a "fair use" message.
    record_generation(user_id) -> None
        Increment counters. Call AFTER a successful generation —
        failed generations don't burn quota.
    apply_subscription_event(user_id, event_type, product_id) -> None
        Webhook entrypoint. Idempotent.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Literal, Optional

from api.core.database import supabase_admin, supabase

# ─────────────────────────────────────────────────────────────────────
# V1 policy constants — grep-able for any future tuning.
# ─────────────────────────────────────────────────────────────────────

# V1 trial cap (re-locked 2026-05-07):
#   - 10 generations, lifetime (no day window). The gen-count is the
#     only gate. trial_started_at is still recorded on the first
#     generate call for analytics but never feeds the can_generate
#     decision.
#   - Earlier same day we tried 5; reverted because 5 leaves no room
#     for the user to bounce around different looks before paywall,
#     which is exactly the binge behavior trial is supposed to enable.
#   - The "X free tries left" reminder fires when the user is about to
#     consume one of the last two generations (trial_gens_remaining
#     in {1, 2}). Banner copy varies by count. Surfaced on
#     TryOnSelfieScreen, not onboarding (no paywall talk until the
#     user has tried the product).
TRIAL_GEN_CAP = 10

# Daily cap — smooths the burn rate so binge users don't hit period
# cap mid-week. Resets at UTC midnight via SQL on `generations.created_at`.
DAILY_CAP_BY_PERIOD = {
    "weekly":  10,
    "monthly":  7,
    "yearly":   5,
}

# Period cap — controls aggregate cost. Window length per subscription
# cadence (weekly subs = 7-day window, monthly + yearly use 30-day
# window even though yearly subs are paid annually — the cap resets
# monthly to keep heavy yearly users from blowing 12-month budget).
PERIOD_CAP_BY_PERIOD = {
    "weekly":  35,
    "monthly": 80,
    "yearly":  60,
}

PERIOD_DAYS_BY_PERIOD = {
    "weekly":   7,
    "monthly": 30,
    "yearly":  30,
}

# RevenueCat event types we care about. The webhook handler maps each
# to either a "grant" or "revoke" of the subscription state.
RC_GRANT_EVENTS = {
    "INITIAL_PURCHASE",
    "RENEWAL",
    "PRODUCT_CHANGE",
    "UNCANCELLATION",
}
RC_REVOKE_EVENTS = {
    "EXPIRATION",
    "CANCELLATION",  # cancellation = won't renew, but stays active until expiry
    "BILLING_ISSUE",
    "SUBSCRIBER_ALIAS",  # rare; treat conservatively as revoke until next event
}


# ─────────────────────────────────────────────────────────────────────
# Decision envelope returned by can_generate().
# ─────────────────────────────────────────────────────────────────────

EntitlementReason = Literal[
    "subscribed",       # active paid subscription, under both caps
    "trial",            # in trial window, under trial gen cap
    "needs_paywall",    # no subscription, no trial open → push paywall
    "daily_cap_hit",    # subscribed but hit today's daily cap → "Resets tomorrow"
    "period_cap_hit",   # subscribed but hit period cap → upgrade ladder
    "trial_exhausted",  # trial used up but no subscription → paywall
]


@dataclass(frozen=True)
class EntitlementCheck:
    allowed: bool
    reason: EntitlementReason
    # Helpful context for client UI (paywall messaging, "X gens left")
    trial_gens_remaining: Optional[int] = None
    daily_gens_remaining: Optional[int] = None
    period_gens_remaining: Optional[int] = None
    # The user's current subscription cadence ('weekly' | 'monthly' |
    # 'yearly' | None for non-subscribers). Drives the upgrade-ladder
    # routing on the client (e.g. weekly cap-hit → push paywall
    # filtered to monthly+yearly).
    subscription_period: Optional[str] = None


# ─────────────────────────────────────────────────────────────────────
# Public API
# ─────────────────────────────────────────────────────────────────────


def can_generate(user_id: str) -> EntitlementCheck:
    """Single decision point for /api/generate. Reads users row, applies
    V1 policy, returns a typed envelope.
    """
    user = _load_user(user_id)
    if user is None:
        # No row at all (shouldn't happen post-ensure_user_exists, but
        # treat as needs-paywall rather than crashing).
        return EntitlementCheck(allowed=False, reason="needs_paywall")

    # 1. Active subscription path — daily cap then period cap.
    if _is_subscription_active(user):
        period = user.get("subscription_period") or "monthly"
        daily_cap = DAILY_CAP_BY_PERIOD.get(period, DAILY_CAP_BY_PERIOD["monthly"])
        period_cap = PERIOD_CAP_BY_PERIOD.get(period, PERIOD_CAP_BY_PERIOD["monthly"])

        # Resolve (and lazily heal) the current usage period FIRST.
        # If period_started_at is NULL — which happens when the user
        # transitioned trial → sub via the sync path before that
        # path knew to seed period state — _resolve_current_period
        # writes back (now, 0) and returns it. We need this before
        # the daily-cap check, because the daily count is floored at
        # period_started_at to exclude pre-subscription trial gens.
        period_started, period_used = _resolve_current_period(
            user_id, user, period
        )

        # Daily cap first (more user-facing — friendlier reset).
        # Floor at period_started_at so trial-era generations made
        # earlier today don't count against a brand-new subscription's
        # daily cap (the trial→sub same-day transition).
        daily_used = _count_today_generations(user_id, period_started)
        daily_remaining = max(0, daily_cap - daily_used)
        if daily_used >= daily_cap:
            return EntitlementCheck(
                allowed=False,
                reason="daily_cap_hit",
                daily_gens_remaining=0,
                subscription_period=period,
            )

        # Period cap second (the cost-defense ceiling — already
        # resolved above so we just apply the ceiling here).
        period_remaining = max(0, period_cap - period_used)
        if period_used >= period_cap:
            return EntitlementCheck(
                allowed=False,
                reason="period_cap_hit",
                daily_gens_remaining=daily_remaining,
                period_gens_remaining=0,
                subscription_period=period,
            )

        return EntitlementCheck(
            allowed=True,
            reason="subscribed",
            daily_gens_remaining=daily_remaining,
            period_gens_remaining=period_remaining,
            subscription_period=period,
        )

    # 2. Trial path — lifetime 10 gens, no day window.
    trial_started = _parse_ts(user.get("trial_started_at"))
    trial_used = int(user.get("trial_generations_used") or 0)

    if trial_started is None:
        # First-ever generate call — stamp trial_started_at for
        # analytics. The counter is bumped by record_generation
        # after the AI call succeeds.
        _start_trial(user_id)
        return EntitlementCheck(
            allowed=True,
            reason="trial",
            trial_gens_remaining=TRIAL_GEN_CAP,
        )

    gens_remaining = max(0, TRIAL_GEN_CAP - trial_used)

    if gens_remaining > 0:
        return EntitlementCheck(
            allowed=True,
            reason="trial",
            trial_gens_remaining=gens_remaining,
        )

    # 3. Trial exhausted, no subscription → paywall.
    return EntitlementCheck(
        allowed=False,
        reason="trial_exhausted",
        trial_gens_remaining=0,
    )


def record_generation(user_id: str) -> None:
    """Increment counters after a successful generation.

    Cap-enforcement counters:
      - period_generations: bumped on subscribed users (vs cycle cap).
        Cap-enforcement reads this on next can_generate.
      - trial_generations_used: bumped on trial users (vs TRIAL_GEN_CAP).
      - daily count for cap enforcement is NOT stored here; it's
        head-counted from `generations` on each can_generate call
        (race-free, atomic per row).

    Analytics counters (added 2026-05-13 migration
    20260513000002):
      - total_generations: lifetime cumulative. Bumps every gen
        (trial + subscription).
      - last_generation_at: timestamp of this gen. Drives DAU/WAU,
        last-active dashboards. Bumps every gen.
      - daily_generations: subscription-only daily counter. Mirrors
        period_generations' scope — only bumps when the user is
        currently subscribed. Stays at 0 during trial (during trial
        the meaningful per-day question is "how much trial credit
        left", which is `TRIAL_GEN_CAP - trial_generations_used`,
        not a daily metric). Lazily reset to 1 on UTC date
        rollover within an active subscription.

    Idempotent-on-failure: a DB write error is logged but doesn't
    raise; counter drift is preferable to losing the user's image.
    """
    db = _db()
    try:
        user = _load_user(user_id)
        if user is None:
            return

        now = datetime.now(timezone.utc)
        new_total = int(user.get("total_generations") or 0) + 1

        if _is_subscription_active(user):
            period = user.get("subscription_period") or "monthly"
            period_started, period_used = _resolve_current_period(
                user_id, user, period
            )

            # Lazy reset of daily_generations on UTC date rollover.
            # If last_generation_at is None (first ever sub gen) OR
            # falls on an earlier UTC date, reset to 1; otherwise
            # increment the cached daily count.
            last_gen = _parse_ts(user.get("last_generation_at"))
            if last_gen is not None and last_gen.date() == now.date():
                new_daily = int(user.get("daily_generations") or 0) + 1
            else:
                new_daily = 1

            db.table("users").update({
                "period_started_at": period_started.isoformat(),
                "period_generations": period_used + 1,
                "daily_generations": new_daily,
                "total_generations": new_total,
                "last_generation_at": now.isoformat(),
            }).eq("id", user_id).execute()
        else:
            # Trial branch: only the trial counter + lifetime/activity
            # analytics fields. daily_generations is intentionally
            # NOT touched here — by design it tracks subscription-day
            # usage only, mirroring period_generations' scope.
            db.table("users").update({
                "trial_generations_used": int(user.get("trial_generations_used") or 0) + 1,
                "total_generations": new_total,
                "last_generation_at": now.isoformat(),
            }).eq("id", user_id).execute()
    except Exception as e:
        print(f"EntitlementManager.record_generation failed: {e}")


def apply_subscription_event(
    user_id: str,
    event_type: str,
    product_id: Optional[str] = None,
    expiration_at_ms: Optional[int] = None,
) -> None:
    """Webhook entrypoint. Maps a RevenueCat event onto users row.

    Idempotent: replays of the same event leave state correct (the
    event's expiration_at is authoritative — we don't accumulate).
    """
    db = _db()
    payload: dict = {}

    if event_type in RC_GRANT_EVENTS:
        payload["is_subscribed"] = True
        if product_id:
            payload["subscription_period"] = _period_from_product_id(product_id)
        if expiration_at_ms is not None:
            payload["subscription_end_date"] = _ms_to_iso(expiration_at_ms)
        # New subscription opens a fresh usage-cap period at grant
        # time. Existing subscribers renewing keep their period
        # (don't penalize the calendar boundary).
        existing = _load_user(user_id)
        if existing and not _is_subscription_active(existing):
            payload["period_started_at"] = datetime.now(timezone.utc).isoformat()
            payload["period_generations"] = 0
    elif event_type in RC_REVOKE_EVENTS:
        # CANCELLATION ≠ EXPIRATION in RC's model: cancellation just
        # sets won't-renew, the user stays subscribed until
        # subscription_end_date. EXPIRATION is the actual cutoff.
        if event_type == "EXPIRATION":
            payload["is_subscribed"] = False
            payload["subscription_period"] = None
        elif expiration_at_ms is not None:
            # CANCELLATION: keep is_subscribed=true but record the
            # confirmed end date so a subsequent EXPIRATION webhook
            # is consistent.
            payload["subscription_end_date"] = _ms_to_iso(expiration_at_ms)
    else:
        print(f"EntitlementManager: ignoring unknown RC event '{event_type}'")
        return

    if not payload:
        return

    try:
        db.table("users").update(payload).eq("id", user_id).execute()
    except Exception as e:
        print(f"EntitlementManager.apply_subscription_event failed: {e}")


def get_state(user_id: str) -> dict:
    """Public read used by /api/entitlement to populate client UI
    (paywall messaging, "X gens left" badges, upgrade-ladder
    routing). Never raises.
    """
    check = can_generate(user_id)
    return {
        "allowed": check.allowed,
        "reason": check.reason,
        "trial_gens_remaining": check.trial_gens_remaining,
        "daily_gens_remaining": check.daily_gens_remaining,
        "period_gens_remaining": check.period_gens_remaining,
        "subscription_period": check.subscription_period,
    }


# ─────────────────────────────────────────────────────────────────────
# Internals
# ─────────────────────────────────────────────────────────────────────


def _db():
    return supabase_admin or supabase


def _load_user(user_id: str) -> Optional[dict]:
    """Pull the fields can_generate + record_generation operate on.

    Explicit column list keeps the read narrow (no PII / image
    paths) and lets us evolve the table without breaking these
    callers. **Add any new column here BEFORE record_generation
    references it via `user.get(...)`** — otherwise the field
    comes back as None and increment logic silently writes 0+1=1
    on every generation, clobbering the prior value. (Caught 2026-
    05-13 when daily/total counters added without a select update.)
    """
    try:
        resp = (
            _db()
            .table("users")
            .select(
                "id, is_subscribed, subscription_period, subscription_end_date, "
                "trial_started_at, trial_generations_used, "
                "period_started_at, period_generations, "
                "daily_generations, total_generations, last_generation_at"
            )
            .eq("id", user_id)
            .single()
            .execute()
        )
        return resp.data
    except Exception as e:
        print(f"EntitlementManager._load_user failed for {user_id}: {e}")
        return None


def _is_subscription_active(user: dict) -> bool:
    if not user.get("is_subscribed"):
        return False
    end = _parse_ts(user.get("subscription_end_date"))
    if end is None:
        # is_subscribed=true but no end date — treat as active. RC
        # webhooks will eventually correct this if it's wrong.
        return True
    return end > datetime.now(timezone.utc)


def _count_today_generations(
    user_id: str, period_started_at: Optional[datetime] = None
) -> int:
    """Count this user's successful generations toward today's daily cap.

    Lower bound is `max(today_utc_midnight, period_started_at)` —
    the period_started_at floor ensures trial-era generations made
    earlier in the same UTC day don't count against a brand-new
    subscription's daily cap. Without it, a user who burns 10 trial
    gens then subscribes to weekly (also 10/day cap) gets locked out
    of their first paid generation until UTC midnight.

    Implementation: head-count over the `generations` table filtered
    by user_id + created_at >= since. Cheap (~1ms) given the
    usual user-day row count is < 20.

    Why not a stored counter on users? Because a daily counter would
    need a cron job to reset at midnight, OR a "last reset day"
    column that complicates the rollover logic. Counting from the
    canonical `generations` table avoids both — the data is already
    there, the query is fast, and it's always accurate.
    """
    try:
        today_start = datetime.now(timezone.utc).replace(
            hour=0, minute=0, second=0, microsecond=0
        )
        since = today_start
        if period_started_at is not None and period_started_at > today_start:
            since = period_started_at
        resp = (
            _db()
            .table("generations")
            .select("id", count="exact")
            .eq("user_id", user_id)
            .gte("created_at", since.isoformat())
            .execute()
        )
        return int(getattr(resp, "count", 0) or 0)
    except Exception as e:
        print(f"EntitlementManager._count_today_generations failed: {e}")
        # Fail-open: if we can't count, allow the generation. Better
        # to over-serve once than block a paying user on a DB blip.
        return 0


def _resolve_current_period(
    user_id: str, user: dict, period: str
) -> tuple[datetime, int]:
    """Return (period_started_at, period_generations) for the CURRENT
    rolling window. Window length depends on subscription cadence
    (weekly = 7 days; monthly + yearly = 30 days each — yearly's cap
    resets monthly even though billing is annual).

    Rolls over lazily — if the stored period is older than the
    cadence-specific window, this returns (now, 0) and writes that
    back to the DB.

    Why lazy: avoids a cron job. The first generate call after
    rollover pays a single extra DB write, which is invisible to the
    user.
    """
    started = _parse_ts(user.get("period_started_at"))
    used = int(user.get("period_generations") or 0)
    now = datetime.now(timezone.utc)
    window_days = PERIOD_DAYS_BY_PERIOD.get(period, 30)

    if started is None or (now - started).days >= window_days:
        # Rollover (or first time).
        try:
            _db().table("users").update({
                "period_started_at": now.isoformat(),
                "period_generations": 0,
            }).eq("id", user_id).execute()
        except Exception as e:
            print(f"EntitlementManager._resolve_current_period rollover failed: {e}")
        return (now, 0)

    return (started, used)


def _start_trial(user_id: str) -> None:
    try:
        _db().table("users").update({
            "trial_started_at": datetime.now(timezone.utc).isoformat(),
        }).eq("id", user_id).execute()
    except Exception as e:
        print(f"EntitlementManager._start_trial failed: {e}")


def _parse_ts(val) -> Optional[datetime]:
    if val is None:
        return None
    if isinstance(val, datetime):
        return val if val.tzinfo else val.replace(tzinfo=timezone.utc)
    if isinstance(val, str):
        try:
            # Postgres returns ISO 8601 with 'Z' or +00:00; both work.
            s = val.replace("Z", "+00:00")
            dt = datetime.fromisoformat(s)
            return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        except Exception:
            return None
    return None


def _ms_to_iso(ms: int) -> str:
    return datetime.fromtimestamp(ms / 1000, tz=timezone.utc).isoformat()


def _period_from_product_id(product_id: str) -> str:
    """Heuristic mapping product_id → 'weekly' | 'monthly' | 'yearly'.
    Substring match keeps it resilient to the exact App Store product
    naming (e.g. 'lumi_pro_monthly', 'lumi_pro_yearly_5999',
    'lumi_pro_weekly_699'). Defaults to 'monthly' on ambiguity (the
    safest middle cap).
    """
    pid = product_id.lower()
    if "year" in pid or "annual" in pid or "yr" in pid:
        return "yearly"
    if "week" in pid or "wk" in pid:
        return "weekly"
    return "monthly"

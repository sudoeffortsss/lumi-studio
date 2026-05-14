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
        # writes back (now, 0) and returns it.
        _, period_used = _resolve_current_period(user_id, user, period)

        # Daily cap — read from cached users.daily_generations + apply
        # lazy UTC-date reset (same rule record_generation uses on the
        # write side, kept symmetric). Two-way benefits:
        #   1. Immune to manual deletion of generations rows — the
        #      counter only moves on a successful /api/generate, so a
        #      user can't restore their daily quota by deleting photos.
        #   2. Trial → sub transition is naturally clean — trial gens
        #      never bump daily_generations (by design in record_gen),
        #      so a brand-new subscription always starts the day at 0
        #      without needing a period_started_at floor.
        # Known limitation (Fixed-Window-Counter algorithm trait):
        # generations done in the last few minutes before UTC midnight
        # don't count against the next day's cap, allowing up to 2x
        # cap inside a tight window straddling 00:00 UTC. Industry-
        # standard tradeoff for this algorithm class — accepted.
        now = datetime.now(timezone.utc)
        last_gen = _parse_ts(user.get("last_generation_at"))
        if last_gen is not None and last_gen.date() == now.date():
            daily_used = int(user.get("daily_generations") or 0)
        else:
            daily_used = 0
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

    All counters are cached on users (one row per user) and bumped
    in a single UPDATE per successful gen. can_generate reads them
    directly — no head-count fallback against the generations table,
    which means manual deletion of generation rows by the user does
    NOT restore quota.

    Cap-enforcement counters (all read by can_generate vs constants):
      - daily_generations: per-UTC-day count for the daily cap.
        Lazily reset to 1 on the first gen of a new UTC date (see
        last_gen.date() check below). Subscription-scope only —
        stays at 0 throughout trial because the trial gate uses
        trial_generations_used, not a daily metric.
      - period_generations: per-subscription-cycle count for the
        period cap. Lazy-reset by _resolve_current_period.
      - trial_generations_used: lifetime trial-gen count vs
        TRIAL_GEN_CAP. Never reset.

    Analytics counters:
      - total_generations: lifetime cumulative. Bumps every gen
        (trial + subscription).
      - last_generation_at: timestamp of this gen. Drives DAU/WAU,
        last-active dashboards, AND the daily_generations cross-day
        reset decision in both this function and can_generate.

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
    """**DEPRECATED 2026-05-14.** Kept for reference / rollback.

    The webhook handler at `/api/webhooks/revenuecat` now follows
    RC's canonical pattern: webhook as trigger → call
    `subscription_manager.sync_with_revenuecat(user_id)` → write
    full normalized state from RC REST API. This event-payload-
    diff function is no longer called anywhere in production code.

    Why we moved off this function:
      - Each RC event type has different payload shape; this code
        only handled a hardcoded subset (GRANT/REVOKE sets), so any
        new RC event type would silently no-op
      - Diff-based state mutation drifts on dropped events; full-
        snapshot pull is naturally self-correcting
      - sync_with_revenuecat already existed for the client-triggered
        `/api/subscription/sync` path, so unifying on it removes
        two-codepath divergence risk

    Original docstring follows:

    Webhook entrypoint. Maps a RevenueCat event onto users row.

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
        #
        # Same-day-re-subscribe symmetry with subscription_manager.py:
        # also reset `daily_generations` on a true non-sub → sub
        # transition. Without this a user who expires + resubscribes
        # within the same UTC day inherits the prior subscription's
        # daily counter and gets daily_cap_hit on the very next
        # generation. last_generation_at intentionally left alone to
        # preserve DAU/WAU analytics — daily_generations=0 plus the
        # existing UTC-date-equality branch in record_generation is
        # sufficient to make the next gen increment from 0 → 1.
        existing = _load_user(user_id)
        if existing and not _is_subscription_active(existing):
            payload["period_started_at"] = datetime.now(timezone.utc).isoformat()
            payload["period_generations"] = 0
            payload["daily_generations"] = 0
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
    """Single decision: is this user's subscription currently active?

    Reads BOTH `is_subscribed` AND `subscription_end_date`. The
    end_date check is the final defense — even if `is_subscribed`
    is stale-true (e.g. because RC EXPIRATION webhook never reached
    us), an end_date in the past correctly returns False.

    Stale-state self-heal (added 2026-05-14): when this function
    detects is_subscribed=true with end_date in the past, fire a
    write-back to flip is_subscribed=false. Without this, the
    `users.is_subscribed` column drifts permanently true for any
    user whose EXPIRATION webhook was dropped (which was every user
    until the RC dashboard webhook was provisioned), corrupting
    every BI query that filters on `where is_subscribed=true`.
    Functional gating already worked via this very check; the
    write-back is purely data-hygiene. Mirrors the same pattern in
    subscription_manager.check_status_local.
    """
    if not user.get("is_subscribed"):
        return False
    end = _parse_ts(user.get("subscription_end_date"))
    if end is None:
        # is_subscribed=true but no end date — treat as active. RC
        # webhooks will eventually correct this if it's wrong.
        return True
    if end > datetime.now(timezone.utc):
        return True
    # is_subscribed=true but end_date passed → stale state, heal it.
    user_id = user.get("id")
    if user_id:
        try:
            _db().table("users").update({
                "is_subscribed": False,
                "subscription_period": None,
            }).eq("id", user_id).execute()
            print(
                f"[EntitlementManager] self-heal user={user_id} "
                f"is_subscribed: True → False "
                f"(end_date {end.isoformat()} is past)"
            )
        except Exception as e:
            # Non-fatal: failing to update the cached flag doesn't
            # affect this call's correctness (we still return False).
            print(
                f"[EntitlementManager] self-heal write failed "
                f"user={user_id}: {e}"
            )
    return False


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

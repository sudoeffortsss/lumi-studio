"""Entitlement manager — V1 subscription + trial + hybrid daily/period cap gate.

Runs server-side because client trust isn't enough: a user can
sideload, mod, or sniff the app and bypass any client-only check.
RevenueCat's webhook + this manager together are the source of truth
for "is this /api/generate call allowed?".

State sources:
    1. RevenueCat → users.is_subscribed +
       subscription_period + subscription_end_date
       (subscription_manager.sync_with_revenuecat)
    2. The first check, usually when the app opens →
       users.trial_started_at (_start_trial below)
    3. Each successful /api/generate → counter increments
       (record_generation below)

V1 rules (trial cap tightened to 4 on 2026-06-30; was 10):
    Trial:    4 generations, lifetime (no calendar window — gen-count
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

Cap-hit routing (V1.0.1, post-2026-05-15):
    Subscriber + cap hit (daily OR period) + credit_balance > 0:
        ALLOW — funded by credit. consumed_from='credit'.
        record_generation routes to credit_manager.consume_credit().
    Subscriber + cap hit + credit_balance == 0:
        BLOCK with daily_cap_hit / period_cap_hit reason +
        can_buy_credits=True. Frontend opens the PAYG floating window
        (3 SKUs: $1.99/5, $4.99/20, $9.99/50). The "Adjust plan →"
        link inside the window still routes to the upgrade-ladder
        paywall (Weekly→{M,Y}, Monthly→{Y}).
    Trial exhausted: the credit-pack window, with a link to the
        subscription plans.

    The "friendly snackbar on daily cap" + "upgrade-ladder paywall
    on period cap" behaviors documented in earlier versions of this
    file are SUPERSEDED. The orange capsule (lib/app/ui/
    lumi_top_banner.dart LumiNotifications) is no longer fired on
    cap-hit — it's reserved for non-paywall notifications.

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
        Not called. The webhook triggers a full sync instead.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Literal, Optional

from api.core.database import supabase_admin, supabase

# ─────────────────────────────────────────────────────────────────────
# V1 policy constants — grep-able for any future tuning.
# ─────────────────────────────────────────────────────────────────────

# V1 trial cap (tightened to 4 on 2026-06-30):
#   - 4 generations, lifetime (no day window). The gen-count is the
#     only gate. trial_started_at is still recorded on the first
#     generate call for analytics but never feeds the can_generate
#     decision.
#   - History: 5 (2026-05-07 AM) → 10 (2026-05-07, judged 5 too tight)
#     → 4 (2026-06-30). Only
#     this constant changes; everything downstream derives from it.
#   - The "X free tries left" reminder fires when the user is about to
#     consume one of the last two generations (trial_gens_remaining
#     in {1, 2}). That threshold is cap-independent (hardcoded ≤2 in
#     lumi_top_banner.dart), so the orange capsule still lands on the
#     final two gens — gen 3 and gen 4 under this cap. Banner copy
#     varies by count. Surfaced on TryOnSelfieScreen, not onboarding
#     (no paywall talk until the user has tried the product).
TRIAL_GEN_CAP = 4

# Bonus granted for completing the full feedback survey. ADDITIVE to
# TRIAL_GEN_CAP (see can_generate + migration 20260719000001):
# TRIAL_GEN_CAP is never mutated by the grant.
#
# Re-scoped 2026-07-21: a SINGLE one-time grant of +10, gated on
# users.feedback_submitted_at IS NULL inside the grant_feedback_bonus
# row lock. The earlier repeatable once-per-UTC-day model (with a
# substantive-message test and a lifetime reward-day cap) is removed.
FEEDBACK_BONUS_GENS = 10

# Daily cap — smooths the burn rate so binge users don't hit period
# cap mid-week. Resets at UTC midnight: the cached count is ignored once
# last_generation_at falls on an earlier date.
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

# RevenueCat event types, read only by apply_subscription_event below,
# which is not called any more.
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
    "credit_only",      # subscription expired but credit_balance > 0 →
                        # allowed to generate, but NOT a Lumi Queen.
                        # Client uses this to drive `allowed=true` without
                        # lighting the crown / Queen badge UI.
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
    # V1.0.1 PAYG (credit pack) additions:
    #   credit_balance — current users.credit_balance. Informational
    #     for client UI ("X credits remaining" hints).
    #   consumed_from — which bucket WILL fund this gen if allowed.
    #     record_generation routes consumption accordingly:
    #       "free"   → daily + period counters (subscription happy path)
    #       "credit" → decrement credit_balance via consume_user_credit RPC
    #       "trial"  → trial_generations_used counter
    #     None when allowed=False.
    #   can_buy_credits — True iff allowed=False AND a credit pack would
    #     unblock the user: a subscriber at a cap, or a free user whose
    #     trial is used up. Frontend opens the PAYG floating window when
    #     this is True instead of the subscription paywall.
    credit_balance: int = 0
    consumed_from: Optional[str] = None
    can_buy_credits: bool = False


# ─────────────────────────────────────────────────────────────────────
# Public API
# ─────────────────────────────────────────────────────────────────────


def can_generate(user_id: str, being_made: int = 0) -> EntitlementCheck:
    """Single decision point for /api/generate. Reads users row, applies
    V1 policy, returns a typed envelope.

    `being_made` is how many other looks this user has started and not
    finished. The counters do not have them yet, so they count as used
    here. Otherwise somebody with one try left could start ten at once.
    """
    user = _load_user(user_id)
    if user is None:
        # No row at all (shouldn't happen post-ensure_user_exists, but
        # treat as needs-paywall rather than crashing).
        return EntitlementCheck(allowed=False, reason="needs_paywall")

    # Read credit_balance early — needed by BOTH the active-subscription
    # cap-fallback branch AND the post-expiry credit-only branch below.
    # Credits are bought outright, independent of subscription state.
    credit_balance = int(user.get("credit_balance") or 0)

    # 1. Active subscription path — daily cap then period cap, then
    #    credit-pack fallback before blocking. V1.0.1 4-way gate:
    #      (a) subscriber + under both caps          → free
    #      (b) subscriber + cap hit + credits        → credit
    #      (c) subscriber + cap hit + no credits     → block (PAYG window)
    #      (d) [below this if-block] trial path or trial_exhausted
    if _is_subscription_active(user):
        period = user.get("subscription_period") or "monthly"
        daily_cap = DAILY_CAP_BY_PERIOD.get(period, DAILY_CAP_BY_PERIOD["monthly"])
        period_cap = PERIOD_CAP_BY_PERIOD.get(period, PERIOD_CAP_BY_PERIOD["monthly"])
        # credit_balance already read at function top (used both here and
        # in the post-expiry credit-only branch).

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
        period_remaining = max(0, period_cap - period_used)

        # (a) Happy path — under both caps, fund from free subscription quota.
        free_left = min(daily_remaining, period_remaining)
        if being_made < free_left:
            return EntitlementCheck(
                allowed=True,
                reason="subscribed",
                daily_gens_remaining=daily_remaining,
                period_gens_remaining=period_remaining,
                subscription_period=period,
                credit_balance=credit_balance,
                consumed_from="free",
            )

        # (b) At least one cap is hit. Try credit-pack fallback BEFORE
        #     blocking — PAYG credits are bought to bypass exactly this
        #     moment. record_generation will see consumed_from='credit'
        #     and route to credit_manager.consume_credit() (atomic CAS)
        #     instead of bumping daily/period counters. The looks being
        #     made take what is free first, and credits after that.
        if credit_balance > being_made - free_left:
            return EntitlementCheck(
                allowed=True,
                reason="subscribed",
                daily_gens_remaining=daily_remaining,
                period_gens_remaining=period_remaining,
                subscription_period=period,
                credit_balance=credit_balance,
                consumed_from="credit",
            )

        # (c) No credit fallback — return granular cap reason so the
        #     client opens the PAYG floating window with the right copy
        #     ("today's quota" vs "this period's quota").
        if daily_used + being_made >= daily_cap:
            return EntitlementCheck(
                allowed=False,
                reason="daily_cap_hit",
                daily_gens_remaining=0,
                period_gens_remaining=period_remaining,
                subscription_period=period,
                credit_balance=0,
                can_buy_credits=True,
            )
        # The period cap, then.
        return EntitlementCheck(
            allowed=False,
            reason="period_cap_hit",
            daily_gens_remaining=daily_remaining,
            period_gens_remaining=0,
            subscription_period=period,
            credit_balance=0,
            can_buy_credits=True,
        )

    # 1.5 Credit-only path: not actively subscribed but has remaining
    #     credits from a prior purchase. Critical edge case (caught
    #     2026-05-15): Weekly user buys 50-pack on the last
    #     day → subscription expires next day → those 50 credits MUST
    #     stay usable until consumed. Credits were bought outright with
    #     real money; they don't evaporate when subscription does.
    #     Mirror principle to "you keep your iCloud photos after you
    #     stop paying" rather than "lose everything on cancellation".
    #
    #     reason='credit_only' (2026-05-23): distinct from 'subscribed'
    #     so the client can light `allowed=true` without flipping the
    #     Lumi Queen crown / badge. Earlier code reused 'subscribed'
    #     for "the cleanest signal to generate freely", but that
    #     conflated paid-access with active-subscriber, causing
    #     ex-subscribers with leftover credits to keep showing the
    #     crown after expiry. consumed_from='credit' still routes
    #     record_generation to consume_user_credit RPC (not any
    #     subscription counter, which doesn't exist anymore once
    #     _is_subscription_active flipped to False).
    #
    #     Once balance hits 0, this branch falls through and we land in
    #     the trial path. If trial is already exhausted (the most likely
    #     case for ex-subscribers — they almost certainly used trial
    #     before subscribing), the user gets trial_exhausted → client
    #     routes to the existing subscription paywall to re-subscribe.
    if credit_balance > being_made:
        return EntitlementCheck(
            allowed=True,
            reason="credit_only",
            credit_balance=credit_balance,
            consumed_from="credit",
        )

    # 2. Trial path — lifetime TRIAL_GEN_CAP gens, no day window.
    #    feedback_bonus_gens is the one-time +10 earned by completing the
    #    feedback survey; it is ADDITIVE to the base cap so TRIAL_GEN_CAP
    #    stays the single source of truth (see migration 20260719000001).
    #    Effective allowance = base cap + bonus.
    trial_started = _parse_ts(user.get("trial_started_at"))
    trial_used = int(user.get("trial_generations_used") or 0)
    feedback_bonus = int(user.get("feedback_bonus_gens") or 0)
    effective_cap = TRIAL_GEN_CAP + feedback_bonus

    if trial_started is None:
        # First check for this user — stamp trial_started_at for
        # analytics. The counter is bumped by record_generation
        # after the AI call succeeds.
        _start_trial(user_id)
        return EntitlementCheck(
            allowed=True,
            reason="trial",
            trial_gens_remaining=effective_cap,
        )

    gens_remaining = max(0, effective_cap - trial_used - being_made)

    if gens_remaining > 0:
        return EntitlementCheck(
            allowed=True,
            reason="trial",
            trial_gens_remaining=gens_remaining,
        )

    # 3. Trial exhausted, no subscription → blocked. can_buy_credits is
    #    truthful here: branch 1.5 above funds generations from
    #    credit_balance before ever reaching the trial path, so a PAYG
    #    pack un-blocks this user without a subscription. The client's
    #    trial wall leads with the credit-pack window on this signal
    #    (PAYG-first experiment, 2026-07-08).
    return EntitlementCheck(
        allowed=False,
        reason="trial_exhausted",
        trial_gens_remaining=0,
        can_buy_credits=True,
    )


def record_generation(user_id: str, consumed_from: str = "free") -> None:
    """Increment counters (or decrement credit balance) after a
    successful generation.

    consumed_from determines which bucket gets debited (V1.0.1):
      "free"   → daily + period counters (subscription happy path)
      "credit" → atomic decrement of users.credit_balance via the
                 consume_user_credit Postgres function (PAYG path)
      "trial"  → trial_generations_used counter

    Caller (api/routes/generate.py) MUST pass the consumed_from
    value returned by can_generate(). The default "free" is for
    legacy safety; new callers should always pass explicit value.

    All paths bump total_generations + last_generation_at so DAU/WAU
    dashboards stay accurate regardless of which bucket funded the gen.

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
      - credit_balance: PAYG balance, decremented atomically via the
        consume_user_credit RPC when consumed_from='credit'.

    Analytics counters:
      - total_generations: lifetime cumulative. Bumps every gen
        (trial + subscription + credit-funded).
      - last_generation_at: timestamp of this gen. Drives DAU/WAU,
        last-active dashboards, AND the daily_generations cross-day
        reset decision in both this function and can_generate.

    Idempotent-on-failure: a DB write error is logged but doesn't
    raise; counter drift is preferable to losing the user's image.
    """
    try:
        # Credit-funded: the balance goes down in one atomic step
        # (consume_user_credit), and the daily/period counters stay out
        # of it. The CAS there never goes below zero.
        if consumed_from == "credit":
            from api.services import credit_manager
            if not credit_manager.consume_credit(user_id):
                # Race: balance dropped to 0 between can_generate and
                # here. Generation already happened — under-charging
                # is the lesser evil than reversing it. Next
                # can_generate will correctly block this user.
                print(
                    f"[EntitlementManager] credit consume returned "
                    f"false for user={user_id} — race with cap eviction?"
                )
        _raise_counters(user_id, consumed_from)
    except Exception as e:
        print(f"EntitlementManager.record_generation failed: {e}")


def _raise_counters(user_id: str, consumed_from: str) -> None:
    """Read the counters, work out the new ones, and write them only if nobody
    wrote in between. Two looks that finish together would otherwise read the
    same number and count as one. total_generations goes up with every look,
    so it tells whether somebody was faster.
    """
    for _ in range(20):
        user = _load_user(user_id)
        if user is None:
            return
        seen = int(user.get("total_generations") or 0)
        written = (
            _db()
            .table("users")
            .update({
                **_counters_after(user, consumed_from),
                "total_generations": seen + 1,
                "last_generation_at": datetime.now(timezone.utc).isoformat(),
            })
            .eq("id", user_id)
            .eq("total_generations", seen)
            .execute()
        )
        if written.data:
            return
    print(f"[EntitlementManager] a look of user={user_id} was not counted")


def _counters_after(user: dict, consumed_from: str) -> dict:
    """What one more look does to the counters that limit this user."""
    if consumed_from == "credit":
        return {}
    if _is_subscription_active(user):
        period = user.get("subscription_period") or "monthly"
        period_started, period_used = _resolve_current_period(
            user["id"], user, period
        )
        # Lazy reset of daily_generations on UTC date rollover.
        # If last_generation_at is None (first ever sub gen) OR
        # falls on an earlier UTC date, reset to 1; otherwise
        # increment the cached daily count.
        last_gen = _parse_ts(user.get("last_generation_at"))
        same_day = last_gen is not None and last_gen.date() == datetime.now(timezone.utc).date()
        return {
            "period_started_at": period_started.isoformat(),
            "period_generations": period_used + 1,
            "daily_generations": int(user.get("daily_generations") or 0) + 1 if same_day else 1,
        }
    # Trial: only the trial counter. daily_generations is intentionally
    # NOT touched here — by design it tracks subscription-day usage only,
    # mirroring period_generations' scope.
    return {"trial_generations_used": int(user.get("trial_generations_used") or 0) + 1}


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
    # Second read on purpose: can_generate owns its own _load_user and
    # may have written back (trial start / period rollover / self-heal),
    # so re-reading gets post-write state for the feedback signal.
    prompt = _should_prompt_feedback(_load_user(user_id))
    return {
        "allowed": check.allowed,
        "reason": check.reason,
        "trial_gens_remaining": check.trial_gens_remaining,
        "daily_gens_remaining": check.daily_gens_remaining,
        "period_gens_remaining": check.period_gens_remaining,
        "subscription_period": check.subscription_period,
        # V1.0.1 PAYG fields. consumed_from is intentionally NOT
        # surfaced: it's internal routing for record_generation only.
        "credit_balance": check.credit_balance,
        "can_buy_credits": check.can_buy_credits,
        # Feedback survey signal (re-scoped 2026-07-21). Computed
        # server-side; the client just renders the first-survey nudge.
        # feedback_reward_available_today is gone with the daily model.
        "should_prompt_feedback": prompt,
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
                "daily_generations, total_generations, last_generation_at, "
                "credit_balance, feedback_bonus_gens, feedback_submitted_at"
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


def _should_prompt_feedback(user: Optional[dict]) -> bool:
    """The user has generated at least once (after the first generation)
    and has never submitted the full survey. Drives the one-time
    first-survey nudge (the Home full-screen wall / the Home suggestion
    entry). Once feedback_submitted_at is set, the survey is still
    discoverable but no longer pushed.

    Deliberately does NOT count rows in feedback_submissions. State
    derived from a user-deletable table was the 2026-05-13 bug that let
    users game quota by deleting rows: feedback_submitted_at on the
    users row is the only source of truth.
    """
    if not user:
        return False
    return (
        int(user.get("total_generations") or 0) >= 1
        and user.get("feedback_submitted_at") is None
    )


def grant_feedback_bonus(
    user_id: str,
    answers: dict,
    message: Optional[str],
    bonus: int = FEEDBACK_BONUS_GENS,
) -> tuple[int, str]:
    """Record a full-survey submission and, the FIRST time only, grant
    `bonus` extra trial generations (added to feedback_bonus_gens, which
    can_generate treats as additive to TRIAL_GEN_CAP).

    Returns (granted, reason). `reason` is passed through from the RPC
    verbatim, one of granted | already_submitted | unknown_user.
    **Never re-derive it from `granted`**: already_submitted and
    unknown_user both share granted == 0 and the client shows different
    copy for each.

    The one-time gate lives inside the Postgres function under a row
    lock on users (feedback_submitted_at IS NULL). That lock also makes
    ApiClient's central retry safe: a duplicate POST of the same first
    submission lands as already_submitted, not a second grant.

    Raises on RPC failure so the endpoint surfaces the error rather than
    telling the user they earned gens they did not get.
    """
    resp = _db().rpc(
        "grant_feedback_bonus",
        {
            "p_user_id": user_id,
            "p_answers": answers or {},
            "p_message": message,
            "p_bonus": bonus,
        },
    ).execute()
    # The function returns a single (granted integer, reason text) row.
    # PostgREST surfaces a set-returning function as a list of dicts, but
    # a single-row result may arrive unwrapped: handle both.
    data = resp.data
    if isinstance(data, list):
        data = data[0] if data else {}
    if not isinstance(data, dict):
        # Unexpected shape (e.g. a bare scalar from a stale function
        # signature). Trust the number, infer the reason conservatively.
        return (int(data or 0), "granted" if data else "already_submitted")
    granted = int(data.get("granted") or 0)
    reason = data.get("reason") or ("granted" if granted else "already_submitted")
    return (granted, str(reason))


def record_quick_feedback(
    user_id: str,
    template_id: Optional[str] = None,
    generation_id: Optional[str] = None,
    sentiment: Optional[str] = None,
    message: Optional[str] = None,
) -> None:
    """Insert a lightweight result-page quick-feedback row (kind='quick').

    NEVER grants and NEVER touches feedback_submitted_at: this is pure
    product-feedback collection, distinct from the one-time survey grant.
    The thumbs `sentiment` is recorded here and must NOT be conflated
    with generations.is_favorite (portfolio save stays separate).

    Best-effort: a DB write error is logged, not raised, so a failed
    insert never blocks the user's result view.
    """
    try:
        _db().table("feedback_submissions").insert(
            {
                "user_id": user_id,
                "kind": "quick",
                "template_id": template_id,
                "generation_id": generation_id,
                "sentiment": sentiment,
                "message": message,
                "granted_bonus": False,
            }
        ).execute()
    except Exception as e:
        print(f"EntitlementManager.record_quick_feedback failed: {e}")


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

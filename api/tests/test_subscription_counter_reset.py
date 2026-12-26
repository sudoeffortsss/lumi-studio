"""Characterization tests for the two counter resets in _update_local_db.

These pin what the sync writes today. A failure here does not mean a bug: it
means the write changed, and somebody has to decide on purpose whether that
change was wanted.

Why this path. A same-day re-subscribe after expiry used to inherit the prior
subscription's `daily_generations`, so a user who had just paid got a
daily_cap_hit 402 on their very next generation (caught 2026-05-13 in a sandbox
test). The
fix was one line. Nothing in this repository proved it stays one line.

There are TWO resets in that function and they do not fire together:

    period_generations   resets when (not was_active) OR another plan OR missing_period
    daily_generations    resets ONLY when (not was_active) OR another plan

The second is narrower on purpose, and the reason is written in the source at
the daily branch: on a missing_period self-heal the user was already active, so
their daily count reflects today's real usage, not a stale prior subscription's.
Widening the daily reset to match the period reset would hand every
self-healing subscriber a fresh daily allowance, which is the opposite defect
and would not show up as an error anywhere. test_self_heal_resets_the_period_
but_not_the_day is the test that separates them, and it is the one to read if
only one of these gets read.
"""

from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

import api.services.subscription_manager as sm

USER_ID = "11111111-2222-3333-4444-555555555555"

NOW = datetime.now(timezone.utc)
FUTURE = (NOW + timedelta(days=7)).isoformat()
PAST = (NOW - timedelta(days=1)).isoformat()
SOME_PERIOD_START = (NOW - timedelta(days=2)).isoformat()


class FakeUsersTable:
    """Answers the pre-update SELECT, then records the UPDATE payload.

    `_update_local_db` touches Postgres exactly twice: one SELECT of the
    current row, then one UPDATE. supabase-py builders return self from every
    method until .execute(), so __getattr__ forwarding covers select/eq/single
    without naming them. `update` and `execute` are defined explicitly, so they
    win over the forwarder.
    """

    def __init__(self, existing_row: dict):
        self._existing = existing_row
        self.update_payload: dict | None = None
        self._pending_update = False

    def update(self, payload: dict):
        # Copy, because the caller keeps mutating its own dict afterwards.
        self.update_payload = dict(payload)
        self._pending_update = True
        return self

    def __getattr__(self, name):
        def chain(*args, **kwargs):
            return self

        return chain

    def execute(self):
        if self._pending_update:
            self._pending_update = False
            # The real client returns the affected rows; the function only
            # takes len() of this for its log line.
            return SimpleNamespace(data=[{"id": USER_ID}])
        return SimpleNamespace(data=self._existing)


class FakeDB:
    def __init__(self, existing_row: dict):
        self.users = FakeUsersTable(existing_row)

    def table(self, name: str):
        assert name == "users", f"unexpected table {name!r}"
        return self.users


def _sync(monkeypatch, existing_row, *, is_active=True, end_date=FUTURE, period="weekly"):
    """Run one _update_local_db against a canned current row, return the payload.

    Patches the module-level `supabase` name inside subscription_manager rather
    than api.core.database, because the module bound it at import time with
    `from ... import supabase_admin as supabase`. Patching the source module
    after that import would not be seen here.
    """
    db = FakeDB(existing_row)
    monkeypatch.setattr(sm, "supabase", db)
    sm.subscription_manager._update_local_db(USER_ID, is_active, end_date, period)
    assert db.users.update_payload is not None, "no UPDATE was issued"
    return db.users.update_payload


def test_true_reactivation_resets_the_daily_counter(monkeypatch):
    """Expired subscription comes back: the day starts over.

    This is the 2026-05-13 defect. The row still says is_subscribed=True
    because nothing had swept it yet, but its end_date has passed, so
    _row_is_active reports False and this counts as a true reactivation.
    """
    payload = _sync(
        monkeypatch,
        {
            "is_subscribed": True,
            "subscription_end_date": PAST,
            "period_started_at": SOME_PERIOD_START,
        },
    )

    assert payload["daily_generations"] == 0, (
        "a user who re-subscribed after expiry kept the previous "
        "subscription's daily count, which is the defect this branch exists "
        "to prevent"
    )
    # The period resets too on this path, for the same transition.
    assert payload["period_generations"] == 0
    assert "period_started_at" in payload


def test_ordinary_refresh_preserves_both_counters(monkeypatch):
    """An already-active subscriber syncing again must not get free allowance.

    This is the direction that is easy to break while fixing the other one.
    sync_with_revenuecat runs on every app start, so a reset here would mean
    the daily cap never applies to anybody.
    """
    payload = _sync(
        monkeypatch,
        {
            "is_subscribed": True,
            "subscription_end_date": FUTURE,
            "period_started_at": SOME_PERIOD_START,
        },
    )

    assert "daily_generations" not in payload, (
        "an ordinary sync reset the daily counter; every app start would hand "
        "the user a fresh daily allowance"
    )
    assert "period_generations" not in payload
    assert "period_started_at" not in payload


def test_self_heal_resets_the_period_but_not_the_day(monkeypatch):
    """The case that separates the two resets. Read this one.

    An active subscriber whose `period_started_at` was never written gets a
    period opened for them. Their `daily_generations` is NOT touched, because
    they were already active: that number is today's real usage, not a stale
    prior subscription's.
    """
    payload = _sync(
        monkeypatch,
        {
            "is_subscribed": True,
            "subscription_end_date": FUTURE,
            "period_started_at": None,
        },
    )

    assert payload["period_generations"] == 0
    assert "period_started_at" in payload
    assert "daily_generations" not in payload, (
        "the missing-period self-heal also cleared the daily counter; an "
        "active subscriber would get a fresh daily allowance for free"
    )


def test_deactivation_touches_no_counter(monkeypatch):
    """Writing is_active=False skips the whole reset block.

    Included so the matrix is complete: the expiry path must not silently
    zero a counter on its way out.
    """
    payload = _sync(
        monkeypatch,
        {
            "is_subscribed": True,
            "subscription_end_date": FUTURE,
            "period_started_at": SOME_PERIOD_START,
        },
        is_active=False,
        end_date=None,
        period=None,
    )

    assert payload["is_subscribed"] is False
    assert "daily_generations" not in payload
    assert "period_generations" not in payload


@pytest.mark.parametrize(
    "stored_end, plan",
    [(FUTURE.replace("+00:00", "Z"), "monthly"), (PAST, "weekly")],
    ids=["the same term", "a new term"],
)
def test_the_plan_is_only_guessed_for_a_new_term(monkeypatch, stored_end, plan):
    """The sync says "weekly", which is a guess from the seven days that are left."""
    row = {"is_subscribed": True, "subscription_end_date": stored_end, "subscription_period": "monthly"}
    assert {**row, **_sync(monkeypatch, row)}["subscription_period"] == plan


def test_another_plan_starts_with_nothing_used(monkeypatch):
    """At the cap of the week the app offers the month. The daily count stayed, so what
    somebody had just paid for was refused until the next day."""
    row = {
        "is_subscribed": True,
        "subscription_end_date": FUTURE,
        "subscription_period": "weekly",
        "period_started_at": SOME_PERIOD_START,
    }
    in_a_month = (NOW + timedelta(days=30)).isoformat()
    payload = _sync(monkeypatch, row, end_date=in_a_month, period="monthly")
    assert (payload["daily_generations"], payload["period_generations"]) == (0, 0)
    assert payload["period_started_at"] > SOME_PERIOD_START

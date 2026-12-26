"""RevenueCat sends an event again when the answer is not a 2xx. So it must only hear
"ok" when what it told us was really saved.
"""

import pytest

import api.services.credit_manager as credit_manager
import api.services.subscription_manager as subscription_manager
from api.tests.conftest import TEST_USER_ID
from api.tests.test_credit_purchase import Database, revenuecat  # noqa: F401  (a fixture)


@pytest.fixture
def db(monkeypatch):
    database = Database(
        users=[{"id": TEST_USER_ID, "is_subscribed": True, "credit_balance": 0}],
        credit_pack_purchases=[],
    )
    monkeypatch.setattr(subscription_manager, "supabase", database)
    monkeypatch.setattr(credit_manager, "supabase_admin", database)
    monkeypatch.setattr(subscription_manager.settings, "REVENUECAT_WEBHOOK_AUTH", "a secret")
    return database


def send(client, event_type="EXPIRATION"):
    return client.post(
        "/api/webhooks/revenuecat",
        headers={"Authorization": "a secret"},
        json={"event": {"type": event_type, "app_user_id": TEST_USER_ID}},
    ).status_code


def test_saved_is_ok(client, db, revenuecat):  # noqa: F811
    assert send(client) == 200
    assert db.tables["users"][0]["is_subscribed"] is False
    revenuecat.subscribed = True
    assert send(client, "RENEWAL") == 200
    assert db.tables["users"][0]["is_subscribed"] is True


def test_not_saved_is_not_ok(client, db, revenuecat):  # noqa: F811
    def refuse(do):
        raise ConnectionError("the database did not answer")

    db.once("update", "users", refuse)
    assert send(client) == 503
    assert send(client) == 200, "and the next delivery repairs it"


def test_no_answer_from_revenuecat_is_not_ok(client, db, revenuecat):  # noqa: F811
    revenuecat.is_down = True
    assert send(client) == 503


def test_a_credit_pack_that_was_not_added_is_not_ok(client, db, revenuecat):  # noqa: F811
    """The app may have died after Apple's sheet, and then nobody else tells us."""
    revenuecat.buy("apple-1")
    db.refuses_grants = True
    assert send(client, "NON_RENEWING_PURCHASE") == 503
    db.refuses_grants = False
    assert send(client, "NON_RENEWING_PURCHASE") == 200
    assert db.tables["users"][0]["credit_balance"] == 20


def test_an_account_that_is_gone_here_is_ok(client, db, revenuecat):  # noqa: F811
    """There is nothing to save, and sending it again would not change that."""
    db.tables["users"].clear()
    revenuecat.subscribed = True
    revenuecat.buy("apple-1")
    assert send(client, "RENEWAL") == 200


def test_the_dashboards_test_event_is_ok(client, db, revenuecat):  # noqa: F811
    revenuecat.is_down = True
    assert send(client, "TEST") == 200

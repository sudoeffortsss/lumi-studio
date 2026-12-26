"""Credits are added only for a purchase RevenueCat lists, and once for each.

The app reports a purchase with a transaction id. The endpoint used to add the credits
on the app's word when RevenueCat had not listed the purchase yet, so an invented id
paid out (docs/findings.md F12). These tests run the real route, sync and credit code
against a small in-memory database and a stand-in for RevenueCat.
"""

from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

import api.services.credit_manager as credit_manager
import api.services.entitlement_manager as entitlement_manager
import api.services.subscription_manager as subscription_manager
from api.tests.conftest import TEST_USER_ID

PACK = "tm_credits_20_499"


class Query:
    """The few query steps this path uses, on a list of rows."""

    def __init__(self, rows):
        self.rows, self.tests, self.one, self.values = rows, [], False, None

    def select(self, *columns):
        return self

    def limit(self, count):
        return self

    def eq(self, column, value):
        self.tests.append(lambda row: row.get(column) == value)
        return self

    def gte(self, column, value):
        at = datetime.fromisoformat
        self.tests.append(lambda row: at(row[column]) >= at(value))
        return self

    def single(self):
        self.one = True
        return self

    def update(self, values):
        self.values = values
        return self

    def upsert(self, row, on_conflict):
        key = on_conflict.split(",")
        self.rows[:] = [r for r in self.rows if any(r[k] != row[k] for k in key)] + [dict(row)]
        return self

    def execute(self):
        found = [row for row in self.rows if all(test(row) for test in self.tests)]
        if self.values is not None:
            for row in found:
                row.update(self.values)
        return SimpleNamespace(data=(found or [None])[0] if self.one else found)


class Database:
    def __init__(self):
        self.tables = {
            "users": [{"id": TEST_USER_ID, "credit_balance": 0}],
            "credit_pack_purchases": [],
            "credit_pack_reports": [],
        }
        self.refuses_grants = False

    def table(self, name):
        return Query(self.tables[name])

    def rpc(self, name, args):
        """grant_user_credits(): one ledger row for each transaction id, then the balance."""
        assert name == "grant_user_credits"

        def execute():
            if self.refuses_grants:
                raise RuntimeError("the database is down")
            [user] = [u for u in self.tables["users"] if u["id"] == args["p_user_id"]]
            ledger = self.tables["credit_pack_purchases"]
            if args["p_rc_transaction_id"] not in [row["rc_transaction_id"] for row in ledger]:
                ledger.append({
                    "id": len(ledger) + 1,
                    "user_id": args["p_user_id"],
                    "product_id": args["p_product_id"],
                    "rc_transaction_id": args["p_rc_transaction_id"],
                    "purchased_at": args["p_purchased_at"],
                })
                user["credit_balance"] += args["p_credits"]
            return SimpleNamespace(data=user["credit_balance"])

        return SimpleNamespace(execute=execute)


class RevenueCat:
    """Lists whatever has been bought, once the test lets it."""

    def __init__(self):
        self.bought, self.asked, self.is_down = [], 0, False

    def buy(self, transaction_id, at=None):
        at = at or datetime.now(timezone.utc)
        self.bought.append({"id": transaction_id, "purchase_date": at.strftime("%Y-%m-%dT%H:%M:%SZ")})

    def get(self, url, **kwargs):
        self.asked += 1
        if self.is_down:
            raise subscription_manager.requests.ConnectionError("no answer")
        subscriber = {"non_subscriptions": {PACK: list(self.bought)}}
        return SimpleNamespace(status_code=200, text="", json=lambda: {"subscriber": subscriber})


@pytest.fixture
def db(monkeypatch):
    database = Database()
    for module in (credit_manager, entitlement_manager):
        monkeypatch.setattr(module, "supabase_admin", database)
    monkeypatch.setattr(subscription_manager, "supabase", database)
    return database


@pytest.fixture
def revenuecat(monkeypatch):
    stand_in = RevenueCat()
    monkeypatch.setattr(subscription_manager.requests, "get", stand_in.get)
    monkeypatch.setattr(subscription_manager.settings, "REVENUECAT_SECRET_KEY", "test-key")
    return stand_in


def report(client, transaction_id):
    answer = client.post(
        "/api/credits/purchase",
        json={"product_id": PACK, "rc_transaction_id": transaction_id},
    )
    return answer.status_code, answer.json().get("status"), answer.json().get("credit_balance")


def balance(client):
    return client.get("/api/entitlement").json()["credit_balance"]


def test_an_invented_transaction_id_adds_nothing(client, db, revenuecat):
    answers = [report(client, f"made-up-{n}") for n in range(3)]
    assert balance(client) == 0
    assert answers == [(202, "pending", 0)] * 3


def test_somebody_elses_transaction_id_adds_nothing(client, db, revenuecat):
    db.tables["credit_pack_purchases"].append(
        {"id": 1, "user_id": "someone else", "product_id": PACK, "rc_transaction_id": "theirs"}
    )
    assert report(client, "theirs") == (202, "pending", 0)


def test_a_listed_purchase_is_added_once(client, db, revenuecat):
    revenuecat.buy("tx-1")
    assert report(client, "tx-1") == (200, "added", 20)
    assert report(client, "tx-1") == (200, "added", 20)


def test_a_late_purchase_arrives_on_a_later_read(client, db, revenuecat):
    assert report(client, "tx-1") == (202, "pending", 0)
    assert balance(client) == 0
    revenuecat.buy("tx-1")
    assert balance(client) == 20
    asked = revenuecat.asked
    assert balance(client) == 20
    assert revenuecat.asked == asked, "nothing is waiting any more, so there is nothing to ask"


def test_a_purchase_without_an_id_is_added_once(client, db, revenuecat):
    """The SDK can finish a purchase without giving the app an id. The app sends an empty one."""
    revenuecat.buy("last-week", datetime.now(timezone.utc) - timedelta(days=7))
    client.post("/api/subscription/sync")
    assert report(client, "") == (202, "pending", 20)
    revenuecat.buy("tx-1")
    assert balance(client) == 40
    client.post("/api/subscription/sync")
    assert balance(client) == 40


def test_nothing_is_lost_while_revenuecat_is_down(client, db, revenuecat):
    revenuecat.buy("tx-1")
    revenuecat.is_down = True
    assert report(client, "tx-1") == (202, "pending", 0)
    revenuecat.is_down = False
    assert balance(client) == 20


def test_a_grant_the_database_refused_is_not_called_added(client, db, revenuecat):
    revenuecat.buy("tx-1")
    db.refuses_grants = True
    assert report(client, "tx-1") == (202, "pending", 0)
    db.refuses_grants = False
    assert balance(client) == 20

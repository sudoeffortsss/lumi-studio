"""Credits are added only for a purchase RevenueCat has, and once for each.

The app reports a purchase. The endpoint used to add the credits on the app's word when
RevenueCat had not listed the purchase yet, so an invented one paid out
(docs/findings.md F12). These tests run the real route, sync and credit code against an
in-memory database and a stand-in for RevenueCat, once for a key that works with
version 1 of its API and once for one that works with version 2.
"""

from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

import api.services.credit_manager as credit_manager
import api.services.entitlement_manager as entitlement_manager
import api.services.subscription_manager as subscription_manager
from api.tests.conftest import TEST_USER_ID
from api.tests.memory_db import MemoryDB

PACK = "tm_credits_20_499"
OTHER_USER = "somebody-else"


class Database(MemoryDB):
    refuses_grants = False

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
    """Both versions of the API. The answers have the fields its documentation gives."""

    def __init__(self, key_works_with):
        self.key_works_with = key_works_with
        self.bought, self.asked = [], []
        self.subscribed = self.is_down = False

    def buy(self, transaction_id, at=None, user=TEST_USER_ID, status="owned"):
        at = at or datetime.now(timezone.utc)
        self.bought.append((user, transaction_id, at.replace(microsecond=0), status))

    def get(self, url, headers, timeout):
        path = url.removeprefix("https://api.revenuecat.com")
        self.asked.append(path)
        if self.is_down:
            raise subscription_manager.requests.ConnectionError("no answer")
        if not path.startswith(f"/{self.key_works_with}/"):
            return self.answer(403, {"message": "this key is for the other version"})
        mine = [b for b in self.bought if f"/{b[0]}" in path]
        if path.startswith("/v1/subscribers/"):
            pro = {"pro": {"expires_date": "2099-01-01T00:00:00Z"}} if self.subscribed else {}
            return self.answer(200, {"subscriber": {"entitlements": pro, "non_subscriptions": {PACK: [
                {
                    "id": f"rc-{transaction}",
                    "store_transaction_id": transaction,
                    "purchase_date": at.strftime("%Y-%m-%dT%H:%M:%SZ"),
                    "is_sandbox": False,
                    "store": "app_store",
                }
                for _, transaction, at, _ in mine
            ]}}})
        if "/purchases" in path:
            return self.answer(200, {"object": "list", "next_page": None, "items": [
                {
                    "id": f"purch-{transaction}",
                    "product_id": "prod-1",
                    "store_purchase_identifier": transaction,
                    "purchased_at": int(at.timestamp() * 1000),
                    "status": status,
                    "environment": "production",
                }
                for _, transaction, at, status in mine
            ]})
        if path.endswith("/products/prod-1"):
            return self.answer(200, {"id": "prod-1", "store_identifier": PACK})
        assert path.endswith("/active_entitlements"), path
        pro = {"entitlement_id": "entl-1", "expires_at": 4070908800000}  # 2099 again
        return self.answer(200, {"items": [pro] if self.subscribed else []})

    @staticmethod
    def answer(status, body):
        def raise_for_status():
            if status >= 400:
                raise subscription_manager.requests.HTTPError(str(status))

        return SimpleNamespace(
            status_code=status, text=str(body), json=lambda: body, raise_for_status=raise_for_status
        )


@pytest.fixture
def db(monkeypatch):
    database = Database(
        users=[{"id": TEST_USER_ID, "credit_balance": 0}],
        credit_pack_purchases=[],
        credit_pack_reports=[],
    )
    for module in (credit_manager, entitlement_manager):
        monkeypatch.setattr(module, "supabase_admin", database)
    monkeypatch.setattr(subscription_manager, "supabase", database)
    return database


@pytest.fixture(params=["v1", "v2"])
def revenuecat(request, monkeypatch):
    stand_in = RevenueCat(key_works_with=request.param)
    monkeypatch.setattr(subscription_manager.requests, "get", stand_in.get)
    monkeypatch.setattr(subscription_manager.settings, "REVENUECAT_SECRET_KEY", "test-key")
    monkeypatch.setattr(subscription_manager.settings, "REVENUECAT_PROJECT_ID", "test-project")
    manager = subscription_manager.subscription_manager
    monkeypatch.setattr(manager, "_v1_refused", False)
    monkeypatch.setattr(manager, "_store_products", {})
    return stand_in


def report(client, opened_seconds_ago=20):
    answer = client.post(
        "/api/credits/purchase",
        json={"product_id": PACK, "opened_seconds_ago": opened_seconds_ago},
    )
    return answer.status_code, answer.json().get("status"), answer.json().get("credit_balance")


def balance(client):
    return client.get("/api/entitlement").json()["credit_balance"]


def ago(**time):
    return datetime.now(timezone.utc) - timedelta(**time)


def test_an_invented_purchase_adds_nothing(client, db, revenuecat):
    assert [report(client) for _ in range(3)] == [(202, "pending", 0)] * 3
    assert balance(client) == 0


def test_a_real_purchase_is_added_once(client, db, revenuecat):
    revenuecat.buy("tx-1")
    assert report(client) == (200, "added", 20)
    assert report(client) == (200, "added", 20)
    assert balance(client) == 20


def test_a_late_purchase_arrives_on_a_later_read(client, db, revenuecat):
    assert report(client) == (202, "pending", 0)
    assert balance(client) == 0
    revenuecat.buy("tx-1")
    assert balance(client) == 20
    asked = len(revenuecat.asked)
    assert balance(client) == 20
    assert len(revenuecat.asked) == asked, "nothing is waiting any more, so there is nothing to ask"


def test_the_same_pack_again_is_not_called_added_before_it_is(client, db, revenuecat):
    """The first one is in the ledger. It must not stand in for the second."""
    revenuecat.buy("tx-1", ago(minutes=2))
    client.post("/api/subscription/sync")
    assert report(client) == (202, "pending", 20)
    revenuecat.buy("tx-2")
    assert balance(client) == 40


def test_nothing_is_lost_while_revenuecat_is_down(client, db, revenuecat):
    revenuecat.buy("tx-1")
    revenuecat.is_down = True
    assert report(client) == (202, "pending", 0)
    revenuecat.is_down = False
    assert balance(client) == 20


def test_a_grant_the_database_refused_is_not_called_added(client, db, revenuecat):
    revenuecat.buy("tx-1")
    db.refuses_grants = True
    assert report(client) == (202, "pending", 0)
    db.refuses_grants = False
    assert balance(client) == 20


def test_somebody_elses_purchase_adds_nothing(client, db, revenuecat):
    revenuecat.buy("theirs", user=OTHER_USER)
    assert report(client) == (202, "pending", 0)


def test_a_new_key_for_the_other_version_adds_nothing_twice(client, db, revenuecat, monkeypatch):
    revenuecat.buy("tx-1")
    client.post("/api/subscription/sync")
    revenuecat.key_works_with = "v2" if revenuecat.key_works_with == "v1" else "v1"
    monkeypatch.setattr(subscription_manager.subscription_manager, "_v1_refused", False)
    client.post("/api/subscription/sync")
    assert balance(client) == 20
    assert {path[:4] for path in revenuecat.asked} == {"/v1/", "/v2/"}


def test_what_the_old_ids_already_paid_for_is_not_added_again(client, db, revenuecat):
    revenuecat.buy("tx-0", datetime(2026, 7, 8, tzinfo=timezone.utc))
    client.post("/api/subscription/sync")
    assert balance(client) == 0


@pytest.mark.parametrize("revenuecat", ["v2"], indirect=True)  # only this one says it
def test_a_refunded_purchase_adds_nothing(client, db, revenuecat):
    revenuecat.buy("tx-1", status="refunded")
    client.post("/api/subscription/sync")
    assert balance(client) == 0

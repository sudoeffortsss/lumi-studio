"""Credits are added only for a purchase RevenueCat has, and once for each.

The app reports a purchase. The endpoint used to add the credits on the app's word when
RevenueCat had not listed the purchase yet, so an invented one paid out
(docs/findings.md F12). These tests run the real route, sync and credit code against an
in-memory database and a stand-in for RevenueCat.
"""

import json
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest
from postgrest.exceptions import APIError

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
            user = next((u for u in self.tables["users"] if u["id"] == args["p_user_id"]), None)
            if user is None:
                raise APIError({"code": "23503", "message": "no such user"})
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
    """Version 2 of the API, with the fields its documentation gives and one purchase on
    each page. Questions to version 1 are refused, as they were with the real key."""

    def __init__(self):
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
        if path.startswith("/v1/"):
            return self.answer(403, {"message": "this key is for the other version"})
        mine = [b for b in self.bought if f"/{b[0]}" in path]
        if "/purchases" in path:
            first, _, seen = path.partition("&starting_after=")
            more = [f"{first}&starting_after={n}" for n in range(1, len(mine))]
            page = int(seen or 0)
            return self.answer(200, {"object": "list", "next_page": (more[page:] or [None])[0], "items": [
                {
                    "id": f"purch-{transaction}",
                    "product_id": "prod-1",
                    "store_purchase_identifier": transaction,
                    "purchased_at": int(at.timestamp() * 1000),
                    "status": status,
                    "environment": "production",
                }
                for _, transaction, at, status in mine[page : page + 1]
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


@pytest.fixture
def revenuecat(monkeypatch):
    stand_in = RevenueCat()
    monkeypatch.setattr(subscription_manager.requests, "get", stand_in.get)
    monkeypatch.setattr(subscription_manager.settings, "REVENUECAT_SECRET_KEY", "test-key")
    monkeypatch.setattr(subscription_manager.settings, "REVENUECAT_PROJECT_ID", "test-project")
    monkeypatch.setattr(subscription_manager.subscription_manager, "_store_products", {})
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
    assert [row["rc_transaction_id"] for row in db.tables["credit_pack_purchases"]] == ["tx-1"]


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


def test_a_second_report_is_not_answered_with_the_first_purchase(client, db, revenuecat):
    revenuecat.buy("tx-1", ago(minutes=10))
    assert report(client, opened_seconds_ago=900) == (200, "added", 20)
    assert report(client) == (202, "pending", 20)


def test_a_report_is_kept_when_the_server_dies_while_it_asks(client, db, revenuecat, monkeypatch):
    def dies(user_id):
        raise RuntimeError("the server is gone")

    with monkeypatch.context() as during:
        during.setattr(subscription_manager.subscription_manager, "look_for_credit_packs", dies)
        with pytest.raises(RuntimeError):
            report(client)
    revenuecat.buy("tx-1")
    assert balance(client) == 20


def test_nothing_is_lost_while_revenuecat_is_down(client, db, revenuecat):
    revenuecat.buy("tx-1")
    revenuecat.is_down = True
    assert report(client) == (202, "pending", 0)
    revenuecat.is_down = False
    assert balance(client) == 20


def test_an_answer_with_other_field_names_does_not_look_like_no_answer(
    client, db, revenuecat, monkeypatch, capsys
):
    revenuecat.buy("apple-1")

    def renamed(*args, **kwargs):
        answer = revenuecat.get(*args, **kwargs)
        body = json.loads(json.dumps(answer.json()).replace('"store_', '"shop_'))
        return SimpleNamespace(**{**vars(answer), "json": lambda: body})

    monkeypatch.setattr(subscription_manager.requests, "get", renamed)
    assert report(client) == (202, "pending", 0)
    assert "RevenueCat's answer cannot be used" in capsys.readouterr().out


def test_a_grant_the_database_refused_is_not_called_added(client, db, revenuecat):
    revenuecat.buy("tx-1")
    db.refuses_grants = True
    assert report(client) == (202, "pending", 0)
    db.refuses_grants = False
    assert balance(client) == 20


def test_a_purchase_without_the_stores_id_is_not_called_added(client, db, revenuecat):
    """It became the id "None", so the first one was added and every later one was not."""
    revenuecat.buy(None)
    assert report(client) == (202, "pending", 0)
    revenuecat.buy("tx-2")
    assert balance(client) == 20
    assert [row["rc_transaction_id"] for row in db.tables["credit_pack_purchases"]] == ["tx-2"]


def test_somebody_elses_purchase_adds_nothing(client, db, revenuecat):
    revenuecat.buy("theirs", user=OTHER_USER)
    assert report(client) == (202, "pending", 0)

    theirs = {"user_id": OTHER_USER, "product_id": PACK, "purchased_at": ago(seconds=1).isoformat()}
    db.tables["credit_pack_purchases"].append(theirs)
    assert report(client) == (202, "pending", 0), "and theirs does not confirm ours"


def test_what_the_old_ids_already_paid_for_is_not_added_again(client, db, revenuecat):
    revenuecat.buy("tx-0", datetime(2026, 7, 8, tzinfo=timezone.utc))
    client.post("/api/subscription/sync")
    assert balance(client) == 0


def test_a_refunded_purchase_adds_nothing(client, db, revenuecat):
    revenuecat.buy("tx-1", status="refunded")
    client.post("/api/subscription/sync")
    assert balance(client) == 0

"""Every look counts once, and nobody gets more than they have, also with several at once.

The counters were read, raised in Python and written back. Two looks that finished at the
same moment both read the same number and wrote the same number. And a user with one try
left could start two looks, because neither had been counted yet when the other was let in.
"""

import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone

import pytest

import api.services.credit_manager as credit_manager
import api.services.entitlement_manager as entitlement_manager
from api.tests.conftest import LOOK, SELFIE, TEST_USER_ID

CAP = entitlement_manager.TRIAL_GEN_CAP


@pytest.fixture
def user(generate_db):
    return generate_db.tables["users"][0]


def ask(client, request_id):
    return client.post(
        "/api/generate",
        json={"user_image_path": SELFIE, "template_id": LOOK, "client_request_id": request_id},
    )


@pytest.fixture
def four_at_the_same_moment(monkeypatch):
    load = entitlement_manager._load_user

    def slow_load(user_id):
        row = load(user_id)
        time.sleep(0.02)  # long enough for the others to read the same number
        return row

    def finish():
        with ThreadPoolExecutor(4) as looks:
            list(looks.map(lambda _: entitlement_manager.record_generation(TEST_USER_ID), range(4)))

    monkeypatch.setattr(entitlement_manager, "_load_user", slow_load)
    return finish


def test_looks_that_finish_at_the_same_moment_all_count(user, four_at_the_same_moment):
    four_at_the_same_moment()
    assert (user["trial_generations_used"], user["total_generations"]) == (4, 4)


def test_looks_that_finish_together_take_one_credit_each(user, four_at_the_same_moment, monkeypatch):
    """The slower ones start over, and must not pay again."""
    paid = []
    monkeypatch.setattr(credit_manager, "consume_credit", lambda user_id: paid.append(1) or True)
    user.update(trial_generations_used=CAP, credit_balance=9)
    four_at_the_same_moment()
    assert (len(paid), user["total_generations"]) == (4, 4)


def test_only_one_of_several_gets_the_last_free_look(user, four_at_the_same_moment, monkeypatch):
    paid = []
    monkeypatch.setattr(credit_manager, "consume_credit", lambda user_id: paid.append(1) or True)
    now = subscribe(user, period_generations=9, daily_generations=9, credit_balance=9)
    user["last_generation_at"] = now.isoformat()
    four_at_the_same_moment()
    assert (user["daily_generations"], len(paid)) == (10, 3)


@pytest.mark.parametrize("ids", [("first", "second"), (None, None)], ids=["new app", "old app"])
def test_the_last_try_starts_one_look_and_not_two(client, user, model, ids):
    """Versions of the app from before June 18 sent no id."""
    user["trial_generations_used"] = CAP - 1
    model.holds = True
    with ThreadPoolExecutor(1) as phone:
        first = phone.submit(ask, client, ids[0])
        call = model.next_call()
        second = ask(client, ids[1])
        assert (second.status_code, second.json()["detail"]["reason"]) == (402, "trial_exhausted")
        call.go_on.set()
        assert first.result().status_code == 200
    assert user["trial_generations_used"] == CAP


def test_a_claim_written_late_does_not_get_past_a_look_already_let_in(client, user, generate_db):
    """Ours is a second older on paper. The other one was checked before ours was there."""
    user["trial_generations_used"] = CAP - 1
    other = {
        "user_id": TEST_USER_ID,
        "client_request_id": "other",
        "started_at": (datetime.now(timezone.utc) + timedelta(seconds=1)).isoformat(),
    }
    generate_db.tables["generation_requests"].append(other)
    assert ask(client, "ours").status_code == 402


def test_a_look_that_died_with_its_server_does_not_keep_the_last_try(client, user, generate_db):
    user["trial_generations_used"] = CAP - 1
    generate_db.tables["generation_requests"].append({
        "user_id": TEST_USER_ID,
        "client_request_id": "died",
        "started_at": (datetime.now(timezone.utc) - timedelta(minutes=3)).isoformat(),
    })
    assert ask(client, "ours").status_code == 200


@pytest.mark.parametrize("being_made, allowed", [(0, True), (CAP - 1, True), (CAP, False)])
def test_a_new_user_gets_the_free_looks_and_no_more(user, being_made, allowed):
    user["trial_started_at"] = None
    assert entitlement_manager.can_generate(TEST_USER_ID, being_made).allowed == allowed


def test_a_look_that_fails_gives_its_try_back(client, user, model):
    user["trial_generations_used"] = CAP - 1
    model.holds = True
    with ThreadPoolExecutor(1) as phone:
        first = phone.submit(ask, client, "first")
        call = model.next_call()
        call.fails = True
        call.go_on.set()
        assert first.result().status_code == 500
    model.holds = False
    assert ask(client, "second").status_code == 200


def subscribe(user, **more):
    """A weekly plan with a week to go: 10 looks a day and 35 a week."""
    now = datetime.now(timezone.utc)
    user.update(
        is_subscribed=True,
        subscription_period="weekly",
        subscription_end_date=(now + timedelta(days=7)).isoformat(),
        period_started_at=now.isoformat(),
        **more,
    )
    return now


def test_a_look_paid_with_a_credit_does_not_bring_back_yesterdays_count(user, monkeypatch):
    monkeypatch.setattr(credit_manager, "consume_credit", lambda user_id: True)
    now = subscribe(user, period_generations=35, daily_generations=10, credit_balance=1)
    user["last_generation_at"] = (now - timedelta(days=1)).isoformat()
    entitlement_manager.record_generation(TEST_USER_ID)
    user["period_started_at"] = (now - timedelta(days=8)).isoformat()  # a new week begins
    assert entitlement_manager.can_generate(TEST_USER_ID).daily_gens_remaining == 10


def test_a_new_day_starts_with_nothing_used(user):
    now = subscribe(user, period_generations=10, daily_generations=10)
    user["last_generation_at"] = (now - timedelta(days=1)).isoformat()
    entitlement_manager.record_generation(TEST_USER_ID)
    assert (user["daily_generations"], user["period_generations"]) == (1, 11)


def test_a_late_read_does_not_undo_a_renewal(user):
    now = subscribe(user)
    before = {**user, "subscription_end_date": (now - timedelta(minutes=1)).isoformat()}
    assert not entitlement_manager._is_subscription_active(before)
    assert (user["is_subscribed"], user["subscription_period"]) == (True, "weekly")


def test_a_subscriber_at_the_cap_goes_on_with_credits(user):
    """Nine of ten used today, one more being made, one credit in the account."""
    now = subscribe(user, period_generations=9, daily_generations=9, credit_balance=1)
    user["last_generation_at"] = now.isoformat()

    def funded_by(being_made):
        return entitlement_manager.can_generate(TEST_USER_ID, being_made).consumed_from

    assert [funded_by(n) for n in range(3)] == ["free", "credit", None]


def test_a_free_look_that_failed_is_free_for_the_next_one(client, user, model, monkeypatch):
    """The same account. The second look was let in on the credit, and then the first
    one failed. Asked for on purpose, that gave a credit's worth of looks again and again."""
    spent = []
    monkeypatch.setattr(credit_manager, "consume_credit", lambda user_id: spent.append(1) or True)
    now = subscribe(user, period_generations=9, daily_generations=9, credit_balance=1)
    user["last_generation_at"] = now.isoformat()
    model.holds = True
    with ThreadPoolExecutor(2) as phone:
        first = phone.submit(ask, client, "first")
        fails = model.next_call()
        second = phone.submit(ask, client, "second")
        works = model.next_call()
        fails.fails = True
        fails.go_on.set()
        assert first.result().status_code == 500
        works.go_on.set()
        assert second.result().status_code == 200
    assert (spent, user["daily_generations"]) == ([], 10)


def test_a_credit_taken_without_an_answer_pays_for_the_look(user, monkeypatch):
    class Lost:
        def rpc(self, *question):
            return self

        def execute(self):
            user["credit_balance"] -= 1
            raise ConnectionError("no answer")

    monkeypatch.setattr(credit_manager, "_db", Lost)
    user.update(trial_generations_used=2, credit_balance=3)
    entitlement_manager.record_generation(TEST_USER_ID)
    assert (user["credit_balance"], user["trial_generations_used"]) == (2, 2)


def test_a_look_that_ends_during_an_upgrade_does_not_undo_it(user, generate_db):
    now = subscribe(user, period_generations=34, daily_generations=9)
    user["last_generation_at"] = now.isoformat()

    def upgrade_first(write):
        user.update(subscription_period="monthly", period_generations=0, daily_generations=0)
        return write()

    generate_db.once("update", "users", upgrade_first)
    entitlement_manager.record_generation(TEST_USER_ID)
    assert (user["period_generations"], user["daily_generations"]) == (1, 1)


def test_without_a_plan_credits_and_tries_add_up(user):
    user.update(trial_generations_used=CAP - 1, credit_balance=1)
    allowed = [entitlement_manager.can_generate(TEST_USER_ID, n).allowed for n in range(3)]
    assert allowed == [True, True, False]

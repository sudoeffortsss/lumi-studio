"""One request id makes one look and costs one try, however its copies arrive.

/api/generate is the only call that spends a user's tries, and it needed five guards
(docs/findings.md F7). These tests run the real route, painter and counters. The
database, the storage and the model are stand-ins.
"""

import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone

import pytest

import api.services.entitlement_manager as entitlement_manager
import api.services.generation_requests as generation_requests
from api.tests.conftest import LOOK, SELFIE, TEST_USER_ID


@pytest.fixture
def db(generate_db):
    return generate_db


def ask(client, request_id="request-1"):
    return client.post(
        "/api/generate",
        json={"user_image_path": SELFIE, "template_id": LOOK, "client_request_id": request_id},
    )


def looks(db):
    return [row["id"] for row in db.tables["generations"]]


def spent(db):
    return db.tables["users"][0].get("trial_generations_used", 0)


def test_the_same_request_again_returns_the_same_look(client, db):
    first, again = ask(client).json(), ask(client).json()
    assert again["generation_id"] == first["generation_id"]
    assert again["signed_url"], "a new link, because the first one expires"
    assert (len(looks(db)), spent(db)) == (1, 1)


def test_two_copies_at_the_same_time_make_one_look(client, db, model):
    model.holds = True
    with ThreadPoolExecutor(2) as phones:
        first = phones.submit(ask, client)
        call = model.next_call()
        second = phones.submit(ask, client)
        time.sleep(0.1)
        assert not second.done(), "the second copy waits for the first"
        call.go_on.set()
        assert first.result().json()["generation_id"] == second.result().json()["generation_id"]
    assert len(model.calls) == 1
    assert (len(looks(db)), spent(db)) == (1, 1)


def test_the_second_copy_takes_over_when_the_first_one_fails(client, db, model):
    model.holds = True
    with ThreadPoolExecutor(2) as phones:
        first = phones.submit(ask, client)
        call = model.next_call()
        second = phones.submit(ask, client)
        call.fails = True
        call.go_on.set()
        model.next_call().go_on.set()
        assert first.result().status_code == 500
        assert second.result().status_code == 200
    assert (len(looks(db)), spent(db)) == (1, 1)


def test_a_request_left_by_a_dead_server_is_taken_over(client, db):
    long_ago = datetime.now(timezone.utc) - timedelta(minutes=3)
    db.tables["generation_requests"].append({
        "user_id": TEST_USER_ID,
        "client_request_id": "request-1",
        "started_at": long_ago.isoformat(),
    })
    assert ask(client).status_code == 200
    assert (len(looks(db)), spent(db)) == (1, 1)
    assert db.tables["generation_requests"] == []


def test_one_is_kept_and_charged_even_when_both_are_made(client, db, model):
    """The first copy is slow enough to be given up on, and then finishes after all."""
    model.holds = True
    with ThreadPoolExecutor(2) as phones:
        first = phones.submit(ask, client)
        slow = model.next_call()
        [claim] = db.tables["generation_requests"]
        claim["started_at"] = "2026-05-12T00:00:00+00:00"
        second = phones.submit(ask, client)
        model.next_call().go_on.set()
        look = second.result().json()["generation_id"]
        slow.go_on.set()
        assert first.result().json()["generation_id"] == look
    assert (looks(db), spent(db)) == ([look], 1)
    assert len(db.storage.buckets["generations"]) == 1, "the photo nobody sees is gone too"


def test_waiting_ends_with_a_plain_answer(client, db, model, monkeypatch):
    monkeypatch.setattr(generation_requests, "MOST_LOOKS", 2)
    model.holds = True
    with ThreadPoolExecutor(1) as phone:
        first = phone.submit(ask, client)
        call = model.next_call()
        assert ask(client).status_code == 409
        call.go_on.set()
        assert first.result().status_code == 200


def test_a_refused_request_can_be_sent_again(client, db):
    """Out of tries, then the user buys more. The same request has to work now."""
    user = db.tables["users"][0]
    user["trial_generations_used"] = entitlement_manager.TRIAL_GEN_CAP
    assert ask(client).status_code == 402
    user["feedback_bonus_gens"] = 10
    assert ask(client).status_code == 200


def test_a_request_without_an_id_is_not_protected(client, db):
    """Pinned on purpose. Older versions of the app sent no id."""
    ask(client, None)
    ask(client, None)
    assert (len(looks(db)), spent(db)) == (2, 2)

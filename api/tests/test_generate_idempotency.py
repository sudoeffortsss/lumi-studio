"""One request id makes one look and costs one try, however its copies arrive.

/api/generate is the only call that spends a user's tries, and it needed five guards
(docs/findings.md F7). These tests run the real route, painter and counters. The
database, the storage and the model are stand-ins.
"""

import threading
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
    return db.tables["users"][0]["trial_generations_used"]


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
    monkeypatch.setattr(generation_requests, "LONGEST_WAIT", 0.05)
    model.holds = True
    with ThreadPoolExecutor(1) as phone:
        first = phone.submit(ask, client)
        call = model.next_call()
        assert ask(client).status_code == 409
        call.go_on.set()
        assert first.result().status_code == 200


def test_only_a_few_copies_wait_and_the_rest_hear_so_at_once(client, db, model, monkeypatch):
    """Each one that waits holds a thread that somebody else could use."""
    monkeypatch.setattr(generation_requests, "_places_to_wait", threading.BoundedSemaphore(3))
    model.holds = True
    with ThreadPoolExecutor(12) as phones:
        first = phones.submit(ask, client)
        call = model.next_call()
        copies = [phones.submit(ask, client) for _ in range(11)]
        while sum(c.done() for c in copies) < 8:
            time.sleep(0.01)
        call.go_on.set()
        answers = sorted(c.result().status_code for c in [first, *copies])
    assert answers == [200] * 4 + [409] * 8
    assert generation_requests._places_to_wait._value == 3, "and the places are free again"


def test_a_copy_that_was_given_up_on_leaves_the_new_claim_alone(client, db, model):
    model.holds = True
    with ThreadPoolExecutor(2) as phones:
        first = phones.submit(ask, client)
        slow = model.next_call()
        db.tables["generation_requests"][0]["started_at"] = "2026-05-12T00:00:00+00:00"
        second = phones.submit(ask, client)
        working = model.next_call()
        slow.fails = True
        slow.go_on.set()
        assert first.result().status_code == 500
        assert len(db.tables["generation_requests"]) == 1, "the second copy is still at work"
        working.go_on.set()
        assert second.result().status_code == 200
    assert db.tables["generation_requests"] == []


def no_answer(do):
    raise TimeoutError("the database did not answer")


def answer_lost(do):
    do()
    raise ConnectionError("the connection dropped")


def test_a_failed_lookup_does_not_block_the_next_try(client, db):
    db.once("select", "generations", no_answer)
    with pytest.raises(TimeoutError):
        ask(client)
    assert db.tables["generation_requests"] == []
    assert ask(client).status_code == 200


def test_a_claim_written_with_the_answer_lost_does_not_block_the_next_try(client, db):
    db.once("upsert", "generation_requests", answer_lost)
    with pytest.raises(ConnectionError):
        ask(client)
    assert db.tables["generation_requests"] == []
    assert ask(client).status_code == 200


def test_a_look_saved_with_the_answer_lost_keeps_its_photo_and_counts(client, db):
    db.once("insert", "generations", answer_lost)
    made = ask(client)
    assert made.status_code == 200
    assert made.json()["storage_path"] in db.storage.buckets["generations"]
    assert ask(client).json()["generation_id"] == made.json()["generation_id"]
    assert (len(looks(db)), spent(db)) == (1, 1)


def test_a_look_that_was_not_saved_leaves_no_photo_and_costs_nothing(client, db):
    db.once("insert", "generations", no_answer)
    assert ask(client).status_code == 500
    assert (looks(db), spent(db), db.storage.buckets["generations"]) == ([], 0, {})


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

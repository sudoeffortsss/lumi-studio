"""One request id makes one look and costs one try, however its copies arrive.

/api/generate is the only call that spends a user's tries, and it needed five guards
(docs/findings.md F7). These tests run the real route, painter and counters. The
database, the storage and the model are stand-ins.
"""

import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timedelta, timezone
from itertools import islice

import pytest

import api.services.entitlement_manager as entitlement_manager
import api.services.generation_requests as generation_requests
from api.tests.conftest import LOOK, SELFIE, TEST_USER_ID
from api.tests.memory_db import Query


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


def test_a_look_finished_between_two_steps_of_the_second_copy_is_not_missed(client, db, model):
    model.holds = True
    with ThreadPoolExecutor(2) as phones:
        first = phones.submit(ask, client)
        call = model.next_call()

        def nothing_yet_and_then_it_is_finished(look_for_it):
            nothing = look_for_it()
            call.go_on.set()
            first.result(timeout=5)
            return nothing

        db.once("select", "generations", nothing_yet_and_then_it_is_finished)
        assert ask(client).json()["generation_id"] == first.result().json()["generation_id"]
    assert len(model.calls) == 1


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


def left_by_a_dead_server(db, ago):
    db.tables["generation_requests"].append({
        "user_id": TEST_USER_ID,
        "client_request_id": "request-1",
        "started_at": (datetime.now(timezone.utc) - ago).isoformat(),
    })


def test_a_request_left_by_a_dead_server_is_taken_over(client, db):
    left_by_a_dead_server(db, timedelta(minutes=3))
    assert ask(client).status_code == 200
    assert (len(looks(db)), spent(db)) == (1, 1)
    assert db.tables["generation_requests"] == []


def test_a_server_that_counts_as_dead_only_after_a_while_is_noticed(client, db, monkeypatch):
    monkeypatch.setattr(generation_requests, "LONGEST_WAIT", 2)
    left_by_a_dead_server(db, generation_requests.ABANDONED_AFTER - timedelta(seconds=0.2))
    assert ask(client).status_code == 200


def test_only_one_of_several_copies_takes_over_from_a_dead_server(client, db, model, monkeypatch):
    left_by_a_dead_server(db, timedelta(minutes=3))
    run = Query.execute

    def slowly(query):
        time.sleep(0.01)  # long enough for the others to see the same row
        return run(query)

    monkeypatch.setattr(Query, "execute", slowly)
    with ThreadPoolExecutor(4) as phones:
        answers = list(phones.map(lambda _: ask(client).json()["generation_id"], range(4)))
    assert (len(set(answers)), len(model.calls)) == (1, 1)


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
        try:
            at_once = [c.result().status_code for c in islice(as_completed(copies, timeout=2), 8)]
        finally:
            call.go_on.set()
        answers = sorted(c.result().status_code for c in [first, *copies])
    assert at_once == [409] * 8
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


def test_the_photo_stays_when_nobody_can_say_whether_its_look_was_saved(client, db):
    """The row may be there, and then its photo has to be there too."""

    def saved_and_then_silent(save):
        save()
        db.once("select", "generations", no_answer)
        raise ConnectionError("the connection dropped")

    db.once("insert", "generations", saved_and_then_silent)
    assert ask(client).json()["storage_path"] in db.storage.buckets["generations"]


def test_a_photo_that_was_not_stored_leaves_no_look_and_costs_nothing(client, db):
    db.storage.is_down = True
    assert ask(client).status_code == 500
    assert (looks(db), spent(db)) == ([], 0)


def test_a_look_that_was_not_saved_leaves_no_photo_and_costs_nothing(client, db):
    db.once("insert", "generations", no_answer)
    assert ask(client).status_code == 500
    assert (looks(db), spent(db), db.storage.buckets["generations"]) == ([], 0, {})


def test_the_last_look_can_be_asked_for_again(client, db):
    """It was made, and the phone never heard. That must not end with "please pay"."""
    db.tables["users"][0]["trial_generations_used"] = entitlement_manager.TRIAL_GEN_CAP - 1
    made = ask(client).json()
    assert ask(client).json()["generation_id"] == made["generation_id"]


def test_a_look_without_a_link_is_not_a_success(client, db, monkeypatch):
    open_bucket = db.storage.from_

    def without_links(name):
        bucket = open_bucket(name)
        bucket.create_signed_url = lambda path, seconds: {}
        bucket.create_signed_urls = lambda paths, seconds: [{} for _ in paths]
        return bucket

    with monkeypatch.context() as during:
        during.setattr(db.storage, "from_", without_links)
        assert ask(client).status_code == 500
    assert ask(client).json()["generation_id"] == looks(db)[0]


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

"""One request id makes one look and costs one try, however its copies arrive.

/api/generate is the only call that spends a user's tries, and it needed five guards
(docs/findings.md F7). These tests run the real route, painter and counters. The
database, the storage and the model are stand-ins.
"""

import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace as Box

import pytest

import api.routes.generate as generate
import api.services.ai_painter_gemini as painter
import api.services.entitlement_manager as entitlement_manager
import api.services.generation_requests as generation_requests
from api.services.template_manager import template_manager
from api.tests.conftest import TEST_USER_ID
from api.tests.memory_db import MemoryDB, MemoryStorage

LOOK = "champagne"
SELFIE = f"{TEST_USER_ID}/selfie.jpg"


class Model:
    """Answers at once, or holds each call until the test lets it go on."""

    def __init__(self):
        self.holds, self.calls, self.arrived = False, [], threading.Semaphore(0)

    def generate_content(self, **request):
        call = Box(go_on=threading.Event(), fails=False)
        self.calls.append(call)
        self.arrived.release()
        assert not self.holds or call.go_on.wait(5)
        if call.fails:
            raise RuntimeError("the model gave up")
        photo = Box(mime_type="image/png", data=b"a finished look")
        return Box(candidates=[Box(content=Box(parts=[Box(inline_data=photo)]))])

    def next_call(self):
        assert self.arrived.acquire(timeout=5)
        return self.calls[-1]


@pytest.fixture
def model(monkeypatch):
    stand_in = Model()
    monkeypatch.setattr(painter, "client", Box(models=stand_in))
    monkeypatch.setattr(painter.settings, "MOCK_AI", False)
    monkeypatch.setattr(template_manager, "get_prompt_by_id", lambda template_id: "a prompt")
    return stand_in


@pytest.fixture
def db(monkeypatch, fake_products, model):
    database = MemoryDB(
        users=[{"id": TEST_USER_ID, "trial_started_at": "2026-05-12T00:00:00+00:00"}],
        templates=[{"id": LOOK, "archetype_id": "psr_hlh"}],
        generations=[],
        generation_requests=[],
    )
    database.storage = MemoryStorage(user_uploads={SELFIE: b"a selfie"}, generations={})
    monkeypatch.setattr(generate, "supabase_admin", database)
    monkeypatch.setattr(entitlement_manager, "supabase_admin", database)
    monkeypatch.setattr(painter, "supabase", database)
    monkeypatch.setattr(generation_requests, "PAUSE", 0.01)
    return database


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

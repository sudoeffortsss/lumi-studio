"""Deleting a look removes its photos, not only its place in the list.

It used to be a soft delete: the look left the list, and the finished photo and the
selfie stayed in storage until the whole account was deleted.
"""

import threading
from concurrent.futures import ThreadPoolExecutor

import pytest

import api.routes.portfolio as portfolio
from api.auth.security import UserPayload
from api.main import app
from api.tests.conftest import LOOK, SELFIE, TEST_USER_ID
from api.tests.memory_db import MemoryDB, MemoryStorage

PROFILE_PHOTO = f"{TEST_USER_ID}/onboarding-1.jpg"
SHARED = f"{TEST_USER_ID}/2.jpg"
OWN = f"{TEST_USER_ID}/3.jpg"
OTHER_USER = "somebody-else"

# One look from the profile photo, two from the same selfie, one from its own selfie,
# and one that belongs to somebody else.
FIRST, SECOND, THIRD, FOURTH, THEIRS = (
    f"aaaaaaaa-0000-4000-8000-00000000000{n}" for n in range(1, 6)
)


def look(look_id, selfie, user=TEST_USER_ID, **more):
    return {
        "id": look_id,
        "user_id": user,
        "template_id": "champagne",
        "original_image_path": selfie,
        "result_image_path": f"{user}/{look_id}.png",
        "thumb_preview": "a tiny copy of the photo",
        "client_request_id": f"request-{look_id}",
        "is_favorite": False,
        "created_at": "2026-07-01T00:00:00+00:00",
        "deleted_at": None,
        **more,
    }


@pytest.fixture
def db(monkeypatch):
    database = MemoryDB(
        users=[{"id": TEST_USER_ID, "onboarding_selfie_path": PROFILE_PHOTO}],
        generations=[
            look(FIRST, PROFILE_PHOTO),
            look(SECOND, SHARED),
            look(THIRD, SHARED),
            look(FOURTH, OWN),
            look(THEIRS, f"{OTHER_USER}/1.jpg", user=OTHER_USER),
        ],
    )
    rows = database.tables["generations"]
    database.storage = MemoryStorage(
        generations={row["result_image_path"]: b"a look" for row in rows},
        user_uploads={row["original_image_path"]: b"a selfie" for row in rows},
    )
    monkeypatch.setattr(portfolio, "supabase_admin", database)
    me = UserPayload(id=TEST_USER_ID, email="test@example.com")
    monkeypatch.setitem(app.dependency_overrides, portfolio.verify_token, lambda: me)
    return database


def files(db):
    return {*db.storage.buckets["generations"], *db.storage.buckets["user_uploads"]}


def row_of(db, look_id):
    [row] = [row for row in db.tables["generations"] if row["id"] == look_id]
    return row


def in_the_list(client):
    return [item["id"] for item in client.get("/api/generations").json()]


def delete(client, look_id):
    answer = client.delete(f"/api/generations/{look_id}")
    return answer.status_code


def test_the_photos_are_gone(client, db):
    assert delete(client, FOURTH) == 200
    assert not files(db) & {OWN, f"{TEST_USER_ID}/{FOURTH}.png"}
    assert in_the_list(client) == [FIRST, SECOND, THIRD]
    # What is left says which look it was and when, and nothing else.
    row = row_of(db, FOURTH)
    assert row["template_id"] == "champagne" and row["deleted_at"]
    assert row["result_image_path"] is row["original_image_path"] is row["thumb_preview"] is None


def test_a_selfie_goes_with_the_last_look_made_from_it(client, db):
    delete(client, SECOND)
    assert SHARED in files(db)
    delete(client, THIRD)
    assert SHARED not in files(db)


def test_also_when_both_are_deleted_at_the_same_moment(client, db, monkeypatch):
    both_have_looked = threading.Barrier(2)
    ask, asked = portfolio._selfie_is_still_used, threading.local()

    def ask_together(*question):
        answer = ask(*question)
        if not hasattr(asked, "once"):
            asked.once = True
            both_have_looked.wait(5)
        return answer

    monkeypatch.setattr(portfolio, "_selfie_is_still_used", ask_together)
    me = UserPayload(id=TEST_USER_ID, email="test@example.com")
    with ThreadPoolExecutor(2) as phones:
        list(phones.map(lambda look_id: portfolio.delete_generation(look_id, me), [SECOND, THIRD]))
    assert SHARED not in files(db)


def test_the_profile_photo_stays(client, db):
    """The first look is made from it."""
    delete(client, FIRST)
    assert PROFILE_PHOTO in files(db)


def no_answer(do):
    raise ConnectionError("the database did not answer")


@pytest.mark.parametrize("step", ["is it shared", "the selfie", "the finished photo", "the row"])
def test_a_delete_that_fails_halfway_can_be_done_again(client, db, step):
    if step == "is it shared":
        db.once("select", "users", no_answer)
    elif step == "the row":
        db.once("update", "generations", no_answer)
    else:
        db.storage.is_down = {"the selfie": "user_uploads", "the finished photo": "generations"}[step]

    assert delete(client, FOURTH) == 500
    mine = {OWN, f"{TEST_USER_ID}/{FOURTH}.png"}
    assert FOURTH in in_the_list(client) or not files(db) & mine

    db.storage.is_down = False
    assert delete(client, FOURTH) == 200
    assert not files(db) & mine
    assert row_of(db, FOURTH)["result_image_path"] is None


def test_a_look_deleted_the_old_way_loses_its_photos_too(client, db):
    row_of(db, FOURTH)["deleted_at"] = "2026-08-01T00:00:00+00:00"
    assert delete(client, FOURTH) == 200
    assert not files(db) & {OWN, f"{TEST_USER_ID}/{FOURTH}.png"}


def test_a_row_that_names_somebody_elses_photo_does_not_delete_it(client, db):
    """The app's own key could write such a row until 20261226000001."""
    row_of(db, FOURTH).update(
        original_image_path=f"{OTHER_USER}/1.jpg", result_image_path=f"{OTHER_USER}/theirs.png"
    )
    before = {f for f in files(db) if f.startswith(OTHER_USER)}
    assert delete(client, FOURTH) == 200
    assert before <= files(db)


def test_somebody_elses_look_is_left_alone(client, db):
    before = files(db)
    delete(client, THEIRS)
    assert files(db) == before
    assert row_of(db, THEIRS)["deleted_at"] is None


def test_a_late_copy_of_the_request_does_not_make_it_again(client, db, generate_db, model, monkeypatch):
    """The first copy was given up on, the second one made the look, and the user deleted
    it before the first one finished. That one was saved and charged as a second look."""
    monkeypatch.setattr(portfolio, "supabase_admin", generate_db)

    def ask():
        body = {"user_image_path": SELFIE, "template_id": LOOK, "client_request_id": "once"}
        return client.post("/api/generate", json=body)

    model.holds = True
    with ThreadPoolExecutor(2) as phones:
        first = phones.submit(ask)
        slow = model.next_call()
        generate_db.tables["generation_requests"][0]["started_at"] = "2026-05-12T00:00:00+00:00"
        second = phones.submit(ask)
        model.next_call().go_on.set()
        assert delete(client, second.result().json()["generation_id"]) == 200
        slow.go_on.set()
        assert first.result().status_code == 410
    model.holds = False
    assert ask().status_code == 410
    assert generate_db.tables["users"][0]["trial_generations_used"] == 1
    assert files(generate_db) == set()

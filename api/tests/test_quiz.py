"""When a quiz was taken. The phone says so, and the newest result is the one the app shows."""

from datetime import datetime, timedelta, timezone

import pytest

import api.routes.quiz as quiz
from api.tests.memory_db import MemoryDB

RESULT = {"archetype_id": "psr_hhh", "presence": 0.9, "softness": 0.8, "refinement": 0.7}


@pytest.fixture
def db(monkeypatch):
    database = MemoryDB(quiz_results=[])
    monkeypatch.setattr(quiz, "supabase_admin", database)
    return database


def saved_time(client, db, taken_at, **more):
    answer = client.post("/api/quiz-results", json=RESULT | {"taken_at": taken_at} | more)
    assert answer.status_code == 200
    return datetime.fromisoformat(db.tables["quiz_results"][-1]["taken_at"])


def test_a_result_sent_later_keeps_its_time(client, db):
    yesterday = datetime.now(timezone.utc) - timedelta(days=1)
    assert saved_time(client, db, yesterday.isoformat()) == yesterday


def test_no_result_comes_from_the_future(client, db):
    """A phone whose clock was a day ahead kept its old result on top of every new one."""
    tomorrow = datetime.now(timezone.utc) + timedelta(days=1)
    first = saved_time(client, db, tomorrow.isoformat())
    assert first < saved_time(client, db, None) < tomorrow


def test_a_result_that_waited_does_not_pass_a_newer_one(client, db):
    """The clock is a day ahead. The first result did not get through and is sent last."""
    tomorrow = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
    newer = saved_time(client, db, tomorrow, taken_seconds_ago=0)
    assert saved_time(client, db, tomorrow, taken_seconds_ago=60) < newer
    assert saved_time(client, db, tomorrow, taken_seconds_ago=1e300) < newer


@pytest.mark.parametrize("taken_at", ["not a time", "2026-12-26T10:00:00"])
def test_a_time_that_cannot_be_read_is_refused(client, db, taken_at):
    """Postgres refused the first with an error, and took the second, without a zone, for UTC."""
    answer = client.post("/api/quiz-results", json=RESULT | {"taken_at": taken_at})
    assert answer.status_code == 422
    assert db.tables["quiz_results"] == []

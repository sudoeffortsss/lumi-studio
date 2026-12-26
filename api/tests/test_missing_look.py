"""A look that does not exist, or is somebody else's, is a 404 and not a crash.

When a query finds no row, supabase-py returns None instead of an empty result, and
reading `.data` from that raised an error.
"""

import pytest

import api.routes.portfolio as portfolio
from api.auth.security import UserPayload
from api.main import app
from api.tests.conftest import TEST_USER_ID
from api.tests.memory_db import MemoryDB


@pytest.fixture
def db(monkeypatch):
    database = MemoryDB(
        generations=[
            {"id": "theirs", "user_id": "somebody-else", "is_favorite": False, "deleted_at": None}
        ]
    )
    monkeypatch.setattr(portfolio, "supabase_admin", database)
    app.dependency_overrides[portfolio.verify_token] = lambda: UserPayload(
        id=TEST_USER_ID, email="test@example.com"
    )
    yield database
    app.dependency_overrides.pop(portfolio.verify_token)


@pytest.mark.parametrize("look", ["theirs", "never-was"])
def test_it_is_a_404_and_nothing_changes(client, db, look):
    before = [dict(row) for row in db.tables["generations"]]
    assert client.post(f"/api/generations/{look}/favorite").status_code == 404
    assert client.delete(f"/api/generations/{look}").json()["message"] == "Already deleted"
    assert db.tables["generations"] == before

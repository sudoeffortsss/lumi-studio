"""A look that does not exist, or is somebody else's, is not a crash and does not change.

When a query finds no row, supabase-py returns None instead of an empty result, and
reading `.data` from that raised an error.
"""

import pytest

import api.routes.portfolio as portfolio
from api.auth.security import UserPayload
from api.main import app
from api.tests.conftest import TEST_USER_ID
from api.tests.memory_db import MemoryDB

THEIRS = "aaaaaaaa-0000-4000-8000-000000000001"
NEVER_WAS = "aaaaaaaa-0000-4000-8000-000000000002"


@pytest.fixture
def db(monkeypatch):
    database = MemoryDB(
        generations=[
            {"id": THEIRS, "user_id": "somebody-else", "is_favorite": False, "deleted_at": None}
        ]
    )
    monkeypatch.setattr(portfolio, "supabase_admin", database)
    app.dependency_overrides[portfolio.verify_token] = lambda: UserPayload(
        id=TEST_USER_ID, email="test@example.com"
    )
    yield database
    app.dependency_overrides.pop(portfolio.verify_token)


@pytest.mark.parametrize("look", [THEIRS, NEVER_WAS])
def test_nothing_changes(client, db, look):
    before = [dict(row) for row in db.tables["generations"]]
    assert client.post(f"/api/generations/{look}/favorite").status_code == 404
    assert client.delete(f"/api/generations/{look}").json()["message"] == "Already deleted"
    assert db.tables["generations"] == before


def test_an_id_that_is_no_id_never_reaches_the_database(client, db):
    """Postgres refuses to compare a uuid with this, which was a 500."""
    db.once("select", "generations", lambda do: pytest.fail("asked the database"))
    assert client.delete("/api/generations/not-an-id").status_code == 422
    assert client.post("/api/generations/not-an-id/favorite").status_code == 422

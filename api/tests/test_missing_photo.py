"""A look whose photo is missing must not take the rest of the list down with it.

Storage gives no link for a file that is not there. That one empty link failed the
response check, and the user's whole list answered 500.
"""

import api.routes.portfolio as portfolio
from api.auth.security import UserPayload
from api.main import app
from api.tests.conftest import SELFIE, TEST_USER_ID
from api.tests.memory_db import MemoryDB, MemoryStorage


def look(name, **changes):
    return {
        "id": name,
        "user_id": TEST_USER_ID,
        "result_image_path": f"{TEST_USER_ID}/{name}.png",
        "original_image_path": SELFIE,
        "is_favorite": False,
        "created_at": "2026-07-01T00:00:00+00:00",
        "deleted_at": None,
        **changes,
    }


def test_the_other_looks_are_still_listed(client, monkeypatch):
    database = MemoryDB(generations=[look("here"), look("gone"), look("too")])
    database.storage = MemoryStorage(
        generations={f"{TEST_USER_ID}/here.png": b"", f"{TEST_USER_ID}/too.png": b""},
        user_uploads={SELFIE: b""},
    )
    monkeypatch.setattr(portfolio, "supabase_admin", database)
    user = UserPayload(id=TEST_USER_ID, email="test@example.com")
    monkeypatch.setitem(app.dependency_overrides, portfolio.verify_token, lambda: user)
    listed = client.get("/api/generations")
    assert listed.status_code == 200
    assert [item["id"] for item in listed.json()] == ["here", "too"]

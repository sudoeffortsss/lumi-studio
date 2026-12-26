"""Nobody gets to another user's photo.

A request or a row names a file, and the backend opens it with a key that opens every
folder. So the backend has to check whose file it is. It used to take any path.
"""

import pytest

import api.routes.portfolio as portfolio
from api.auth.security import UserPayload
from api.main import app
from api.tests.conftest import LOOK, TEST_USER_ID
from api.tests.memory_db import MemoryDB, MemoryStorage

THEIRS = "somebody-else/selfie.jpg"


@pytest.mark.parametrize(
    "path",
    [
        THEIRS,
        f"{TEST_USER_ID}/../{THEIRS}",
        f"{TEST_USER_ID}/..%2F{THEIRS.replace('/', '%2F')}",  # the storage library decodes it
        f"{TEST_USER_ID}/deeper/selfie.jpg",
        f"{TEST_USER_ID}-2/selfie.jpg",
        f"{TEST_USER_ID}/",
        "selfie.jpg",
        "",
    ],
)
def test_no_look_from_a_file_outside_the_callers_folder(client, generate_db, model, path):
    db = generate_db
    db.storage.buckets["user_uploads"][path] = b"not yours"
    answer = client.post("/api/generate", json={"user_image_path": path, "template_id": LOOK})
    assert answer.status_code == 403
    assert model.calls == [] and db.tables["generations"] == []


def test_a_row_that_names_somebody_elses_photos_opens_none(client, monkeypatch):
    """The rows that were changed while the app's own key could do that are still there."""
    photos = {"mine": f"{TEST_USER_ID}/look.png", "planted": "somebody-else/look.png"}
    database = MemoryDB(generations=[
        {
            "id": name,
            "user_id": TEST_USER_ID,
            "result_image_path": photo,
            "original_image_path": THEIRS,
            "created_at": "2026-07-01T00:00:00+00:00",
            "is_favorite": False,
            "deleted_at": None,
        }
        for name, photo in photos.items()
    ])
    database.storage = MemoryStorage(
        generations={photo: b"" for photo in photos.values()}, user_uploads={THEIRS: b""}
    )
    monkeypatch.setattr(portfolio, "supabase_admin", database)
    user = UserPayload(id=TEST_USER_ID, email="test@example.com")
    monkeypatch.setitem(app.dependency_overrides, portfolio.verify_token, lambda: user)
    [look] = client.get("/api/generations").json()
    assert (look["id"], look["original_image_url"]) == ("mine", None)

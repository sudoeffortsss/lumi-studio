"""The prompts stay on the server."""

import api.routes.content as content
from api.auth.security import UserPayload
from api.main import app
from api.tests.conftest import LOOK, TEST_USER_ID
from api.tests.memory_db import MemoryDB


def test_a_look_reaches_the_app_without_its_prompt(client, monkeypatch):
    look = {"id": LOOK, "title": "Champagne", "ai_prompt": "how it is made"}
    database = MemoryDB(templates=[look], archetype_bundles=[])
    monkeypatch.setattr(content, "supabase_admin", database)
    me = UserPayload(id=TEST_USER_ID, email="test@example.com")
    monkeypatch.setitem(app.dependency_overrides, content.verify_token, lambda: me)

    answer = client.get("/api/templates")
    assert answer.json()["looks"][0]["title"] == "Champagne"
    assert "how it is made" not in answer.text

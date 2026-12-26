"""Test bootstrap for the FastAPI backend.

Import order matters here. api.core.database builds its Supabase clients at
module load, and api.auth.security builds a PyJWKClient from SUPABASE_URL at
module load too. Both read api/core/config.py, which reads api/.env. So the
fake environment has to be in place before anything under `api.` is imported,
which is why these os.environ writes sit above the imports rather than inside
a fixture.

None of these values reach a network. create_client and PyJWKClient both
construct lazily; the tests replace the client objects outright.

Python version note: production runs 3.11-slim (see api/Dockerfile), and so does
CI. `make test-api` uses 3.11 when it is installed and the nearest version when it
is not, so a local result can come from a different version than the container's.
"""

import os

os.environ.setdefault("SUPABASE_URL", "https://test.supabase.co")
os.environ.setdefault("SUPABASE_KEY", "test-anon-key")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-service-key")
os.environ.setdefault("GEMINI_API_KEY", "test-gemini-key")
os.environ.setdefault("MOCK_AI", "true")

import threading  # noqa: E402
from types import SimpleNamespace as Box  # noqa: E402

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

import api.main as main  # noqa: E402
import api.routes.generate as generate  # noqa: E402
import api.services.ai_painter_gemini as painter  # noqa: E402
import api.services.entitlement_manager as entitlement_manager  # noqa: E402
import api.services.generation_requests as generation_requests  # noqa: E402
from api.auth.security import UserPayload  # noqa: E402
from api.deps import ensure_user_exists  # noqa: E402
from api.services.template_manager import template_manager  # noqa: E402
from api.tests.memory_db import MemoryDB, MemoryStorage  # noqa: E402

# ensure_user_exists is itself a Depends wrapper around get_current_user;
# overriding the outer one is enough, and it is the dependency the handler
# actually declares.

TEST_USER_ID = "11111111-2222-3333-4444-555555555555"
LOOK = "champagne"
SELFIE = f"{TEST_USER_ID}/selfie.jpg"


class FakeProductFinder:
    def __init__(self):
        self.calls = []

    def get_products_for_template(self, template_id):
        self.calls.append(template_id)
        return []


@pytest.fixture
def client():
    """TestClient with authentication replaced by a fixed user.

    generate_image takes `user: UserPayload = Depends(ensure_user_exists)`, so
    the dependency can be overridden outright. No JWT is minted anywhere in
    these tests.
    """
    main.app.dependency_overrides[ensure_user_exists] = lambda: UserPayload(
        id=TEST_USER_ID, email="test@example.com"
    )
    with TestClient(main.app) as c:
        yield c
    main.app.dependency_overrides.clear()


@pytest.fixture
def fake_products(monkeypatch):
    pf = FakeProductFinder()
    monkeypatch.setattr(generate, "product_finder", pf)
    return pf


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
def generate_db(monkeypatch, fake_products, model):
    """Everything /api/generate touches: one user, one look, one selfie."""
    database = MemoryDB(
        users=[{
            "id": TEST_USER_ID,
            "trial_started_at": "2026-05-12T00:00:00+00:00",
            "trial_generations_used": 0,
            "total_generations": 0,
        }],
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

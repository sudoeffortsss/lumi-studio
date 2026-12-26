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

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

import api.main as main  # noqa: E402
import api.routes.generate as generate  # noqa: E402
from api.auth.security import UserPayload  # noqa: E402
from api.deps import ensure_user_exists  # noqa: E402

# ensure_user_exists is itself a Depends wrapper around get_current_user;
# overriding the outer one is enough, and it is the dependency the handler
# actually declares.

TEST_USER_ID = "11111111-2222-3333-4444-555555555555"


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

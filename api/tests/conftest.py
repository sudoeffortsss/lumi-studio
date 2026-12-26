"""Test bootstrap for the FastAPI backend.

Import order matters here. api.core.database builds its Supabase clients at
module load, and api.auth.security builds a PyJWKClient from SUPABASE_URL at
module load too. Both read api/core/config.py, which reads api/.env. So the
fake environment has to be in place before anything under `api.` is imported,
which is why these os.environ writes sit above the imports rather than inside
a fixture.

None of these values reach a network. create_client and PyJWKClient both
construct lazily; the tests replace the client objects outright.

Python version note: production runs 3.11-slim (see Dockerfile). This venv is
3.12, the closest version available on the dev machine. The gap has not caused
a difference in these tests, but it is a real gap and worth knowing before
trusting a result here over a result in the container.
"""

import os

os.environ.setdefault("SUPABASE_URL", "https://test.supabase.co")
os.environ.setdefault("SUPABASE_KEY", "test-anon-key")
os.environ.setdefault("SUPABASE_SERVICE_ROLE_KEY", "test-service-key")
os.environ.setdefault("GEMINI_API_KEY", "test-gemini-key")
os.environ.setdefault("MOCK_AI", "true")

from types import SimpleNamespace  # noqa: E402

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


class FakeQuery:
    """Records the postgrest builder chain and returns a canned result.

    supabase-py builders return self from every method until .execute(), so
    __getattr__ forwarding covers select/eq/maybe_single/limit/order without
    naming them. Every call is recorded so a test can assert on the shape of
    the query, not just on the response.
    """

    def __init__(self, table: str, result, log: list):
        self.table = table
        self._result = result
        self._log = log

    def __getattr__(self, name):
        def chain(*args, **kwargs):
            self._log.append((self.table, name, args))
            return self

        return chain

    def execute(self):
        self._log.append((self.table, "execute", ()))
        return SimpleNamespace(data=self._result)


class FakeStorageBucket:
    def __init__(self, log: list):
        self._log = log

    def create_signed_urls(self, paths, expires_in):
        self._log.append(("storage", "create_signed_urls", (tuple(paths), expires_in)))
        # A freshly signed URL, distinguishable from anything cached.
        return [{"signedURL": f"https://signed.test/{p}?fresh=1"} for p in paths]


class FakeStorage:
    def __init__(self, log: list):
        self._log = log

    def from_(self, bucket):
        self._log.append(("storage", "from_", (bucket,)))
        return FakeStorageBucket(self._log)


class FakeDB:
    """Dispatches by table name. Each table gets one canned result.

    The generate handler touches at most two tables before the idempotency
    branch: `templates` (when template_id is supplied) or `archetype_bundles`
    (when it is not), then `generations` for the duplicate lookup.
    """

    def __init__(self, tables: dict):
        self._tables = tables
        self.log: list = []
        self.storage = FakeStorage(self.log)

    def table(self, name):
        return FakeQuery(name, self._tables.get(name), self.log)

    def calls_on(self, table: str) -> list:
        return [c for c in self.log if c[0] == table]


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
def fake_db(monkeypatch):
    """Factory. Call it with the canned rows this test needs.

    `db = supabase_admin or supabase` inside the handler, so patching
    supabase_admin is enough, but both are patched so a future change to that
    line cannot silently reach a real client.
    """

    def _install(**tables):
        db = FakeDB(tables)
        monkeypatch.setattr(generate, "supabase_admin", db)
        monkeypatch.setattr(generate, "supabase", db)
        return db

    return _install


@pytest.fixture
def fake_products(monkeypatch):
    pf = FakeProductFinder()
    monkeypatch.setattr(generate, "product_finder", pf)
    return pf

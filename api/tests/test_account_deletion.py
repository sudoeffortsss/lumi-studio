"""Deleting an account has to remove every photo, however many there are.

The sweep used to move its offset forward after each delete. Deleting a page
moves the rest up, so the next offset skipped a page: 250 photos left 100.
"""

from types import SimpleNamespace

import pytest

import api.routes.account as account
from api.auth.security import UserPayload
from api.main import app
from api.tests.conftest import TEST_USER_ID


class FakeBucket:
    """list() returns at most 100 names, and remove() returns what it removed."""

    def __init__(self, count):
        self.names = [f"{i}.jpg" for i in range(count)]
        self.refuses = False

    def list(self, path, options):
        start = options.get("offset", 0)
        return [{"name": n} for n in self.names[start:start + min(options["limit"], 100)]]

    def remove(self, paths):
        if self.refuses:
            return []
        gone = {p.split("/", 1)[1] for p in paths}
        self.names = [n for n in self.names if n not in gone]
        return [{"name": p} for p in paths]


@pytest.mark.parametrize("count", [0, 1, 100, 250])
def test_every_photo_is_removed(count):
    bucket = FakeBucket(count)
    admin = SimpleNamespace(storage=SimpleNamespace(from_=lambda name: bucket))
    assert account._sweep_user_storage(admin, "generations", "user-1") == count
    assert bucket.names == []


def test_an_account_is_not_called_deleted_while_photos_are_left(client, monkeypatch):
    buckets = {"generations": FakeBucket(3), "user_uploads": FakeBucket(2)}
    deleted = []
    monkeypatch.setattr(account, "supabase_admin", SimpleNamespace(
        storage=SimpleNamespace(from_=buckets.get),
        auth=SimpleNamespace(admin=SimpleNamespace(delete_user=deleted.append)),
    ))
    me = UserPayload(id=TEST_USER_ID, email="test@example.com")
    monkeypatch.setitem(app.dependency_overrides, account.verify_token, lambda: me)

    buckets["user_uploads"].refuses = True
    assert client.delete("/api/account").status_code == 500
    assert deleted == []

    buckets["user_uploads"].refuses = False
    assert client.delete("/api/account").json() == {"success": True}
    assert deleted == [TEST_USER_ID]
    assert [bucket.names for bucket in buckets.values()] == [[], []]

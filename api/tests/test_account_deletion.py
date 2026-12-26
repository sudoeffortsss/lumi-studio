"""Deleting an account has to remove every photo, however many there are.

The sweep used to move its offset forward after each delete. Deleting a page
moves the rest up, so the next offset skipped a page: 250 photos left 100.
"""

from types import SimpleNamespace

import pytest
from supabase_auth.errors import AuthApiError

import api.routes.account as account
from api.auth.security import UserPayload
from api.main import app
from api.tests.conftest import TEST_USER_ID


class Bucket:
    """list() gives at most 100 entries of one folder, and a folder has no id. remove()
    returns what it removed. A folder is gone with its last file."""

    def __init__(self, *paths):
        self.files = list(paths)
        self.refuses = False

    def list(self, path, options):
        inside = [f.removeprefix(f"{path}/") for f in self.files if f.startswith(f"{path}/")]
        entries = [{"name": name.split("/")[0], "id": None if "/" in name else name} for name in inside]
        start = options.get("offset", 0)
        return list({e["name"]: e for e in entries}.values())[start:][: min(options["limit"], 100)]

    def remove(self, paths):
        gone = [] if self.refuses else [f for f in self.files if f in paths]
        self.files = [f for f in self.files if f not in gone]
        return gone


@pytest.mark.parametrize("count", [0, 1, 100, 250])
def test_every_photo_is_removed(count):
    bucket = Bucket(*(f"me/{n}.jpg" for n in range(count)), "me-too/1.jpg")
    assert account._sweep(bucket, "me") == count
    assert bucket.files == ["me-too/1.jpg"]


def test_a_folder_in_the_folder_goes_too():
    bucket = Bucket("me/1.jpg", "me/deeper/2.jpg", "me/deeper/still/3.jpg")
    assert account._sweep(bucket, "me") == 3


class Supabase:
    """The two buckets and the sign-in, as the service role sees them."""

    def __init__(self):
        self.buckets = {
            "generations": Bucket(f"{TEST_USER_ID}/look.png"),
            "user_uploads": Bucket(f"{TEST_USER_ID}/selfie.jpg"),
        }
        self.users = {TEST_USER_ID}
        self.before_the_answer = lambda: None
        self.storage = SimpleNamespace(from_=self.buckets.get)
        self.auth = SimpleNamespace(admin=self)

    def delete_user(self, user_id):
        if user_id not in self.users:
            raise AuthApiError("User not found", 404, "user_not_found")
        self.users.remove(user_id)
        self.before_the_answer()

    @property
    def files(self):
        return [file for bucket in self.buckets.values() for file in bucket.files]


@pytest.fixture
def supabase(client, monkeypatch):
    server = Supabase()
    monkeypatch.setattr(account, "supabase_admin", server)
    me = UserPayload(id=TEST_USER_ID, email="test@example.com")
    monkeypatch.setitem(app.dependency_overrides, account.verify_token, lambda: me)
    return server


def test_an_account_is_not_called_deleted_while_photos_are_left(client, supabase):
    supabase.buckets["user_uploads"].refuses = True
    assert client.delete("/api/account").status_code == 500
    assert supabase.users == {TEST_USER_ID}

    supabase.buckets["user_uploads"].refuses = False
    assert client.delete("/api/account").json() == {"success": True}
    assert (supabase.users, supabase.files) == (set(), [])


def test_an_account_is_not_called_deleted_while_the_user_is_left(client, supabase, monkeypatch):
    def refuse(user_id):
        raise AuthApiError("Database error deleting user", 500, "unexpected_failure")

    monkeypatch.setattr(supabase, "delete_user", refuse)
    assert client.delete("/api/account").status_code == 500


def test_a_second_try_works_when_only_the_answer_got_lost(client, supabase):
    def lost():
        raise ConnectionError("the connection dropped")

    supabase.before_the_answer = lost
    assert client.delete("/api/account").status_code == 500
    assert client.delete("/api/account").json() == {"success": True}


def test_a_look_that_finishes_meanwhile_leaves_no_photo(client, supabase):
    supabase.before_the_answer = lambda: supabase.buckets["generations"].files.append(
        f"{TEST_USER_ID}/late.png"
    )
    assert client.delete("/api/account").json() == {"success": True}
    assert supabase.files == []

"""Deleting an account has to remove every photo, however many there are.

The sweep used to move its offset forward after each delete. Deleting a page
moves the rest up, so the next offset skipped a page: 250 photos left 100.
"""

from types import SimpleNamespace

import pytest

from api.routes.account import _sweep_user_storage


class FakeBucket:
    """list() returns at most 100 names, and remove() returns what it removed."""

    def __init__(self, count, refuses=False):
        self.names = [f"{i}.jpg" for i in range(count)]
        self.refuses = refuses

    def list(self, path, options):
        start = options.get("offset", 0)
        return [{"name": n} for n in self.names[start:start + min(options["limit"], 100)]]

    def remove(self, paths):
        if self.refuses:
            return []
        gone = {p.split("/", 1)[1] for p in paths}
        self.names = [n for n in self.names if n not in gone]
        return [{"name": p} for p in paths]


def sweep(bucket):
    admin = SimpleNamespace(storage=SimpleNamespace(from_=lambda name: bucket))
    return _sweep_user_storage(admin, "generations", "user-1")


@pytest.mark.parametrize("count", [0, 1, 100, 250])
def test_every_photo_is_removed(count):
    bucket = FakeBucket(count)
    assert sweep(bucket) == count
    assert bucket.names == []


def test_it_stops_when_storage_removes_nothing():
    bucket = FakeBucket(3, refuses=True)
    assert sweep(bucket) == 0

"""An in-memory stand-in for the Supabase client: the few calls the tests need.

Every call runs under one lock and rows are copied out, so two requests at the same
time see each other the way they would in Postgres.
"""

import threading
import uuid
from datetime import datetime
from types import SimpleNamespace

_at = datetime.fromisoformat


class Query:
    """A PostgREST query. Nothing happens until execute()."""

    def __init__(self, db, name):
        self.db, self.name, self.verb = db, name, "select"
        self.tests, self.one, self.change, self.columns = [], "", None, None

    def select(self, columns):
        self.columns = None if columns == "*" else [c.strip() for c in columns.split(",")]
        return self

    def order(self, column, desc=False):
        return self

    def limit(self, count):
        return self

    def eq(self, column, value):
        self.tests.append(lambda row: row.get(column) == value)
        return self

    def neq(self, column, value):
        self.tests.append(lambda row: row.get(column) != value)
        return self

    def is_(self, column, value):
        assert value == "null"
        return self.eq(column, None)

    def gte(self, column, value):
        self.tests.append(lambda row: _at(row[column]) >= _at(value))
        return self

    def lt(self, column, value):
        self.tests.append(lambda row: _at(row[column]) < _at(value))
        return self

    def single(self):
        self.one = "exactly one"
        return self

    def maybe_single(self):
        self.one = "at most one"
        return self

    def insert(self, row):
        self.verb = "insert"
        self.change = lambda rows, found: self._insert(rows, row)
        return self

    def upsert(self, row, on_conflict, ignore_duplicates=False):
        key = on_conflict.split(",")
        self.verb = "upsert"

        def change(rows, found):
            same = [r for r in rows if all(r[k] == row[k] for k in key)]
            if same and ignore_duplicates:
                return []
            for r in same:
                rows.remove(r)
            return self._insert(rows, row)

        self.change = change
        return self

    def update(self, values):
        self.verb = "update"

        def change(rows, found):
            for row in found:
                row.update(values)
            return found

        self.change = change
        return self

    def delete(self):
        self.verb = "delete"

        def change(rows, found):
            for row in found:
                rows.remove(row)
            return found

        self.change = change
        return self

    def _insert(self, rows, row):
        key = self.db.unique.get(self.name)
        if key and None not in [row.get(k) for k in key]:
            if any(all(r.get(k) == row[k] for k in key) for r in rows):
                raise RuntimeError(f"duplicate key value in {self.name}")
        rows.append({"id": str(uuid.uuid4()), **self.db.defaults.get(self.name, {}), **row})
        return rows[-1:]

    def execute(self):
        for accident in self.db.accidents:
            if accident[:2] == (self.verb, self.name):
                self.db.accidents.remove(accident)
                return accident[2](self._execute)
        return self._execute()

    def _execute(self):
        with self.db.lock:
            rows = self.db.tables[self.name]
            found = [row for row in rows if all(test(row) for test in self.tests)]
            if self.change:
                found = self.change(rows, found)
            found = [{c: row.get(c) for c in self.columns or row} for row in found]
        if not self.one:
            return SimpleNamespace(data=found)
        if found:
            return SimpleNamespace(data=found[0])
        if self.one == "exactly one":
            raise LookupError("no rows")
        return None  # not an empty result: this is what the real client does


class MemoryDB:
    unique: dict[str, tuple[str, ...]] = {
        "generations": ("user_id", "client_request_id"),
    }
    defaults: dict[str, dict] = {
        "generations": {"is_favorite": False},
    }

    def __init__(self, **tables):
        self.tables, self.lock = tables, threading.Lock()
        self.accidents = []

    def table(self, name):
        return Query(self, name)

    def once(self, verb, table, accident):
        """The next time `verb` runs on `table`, `accident(do)` runs instead. It can call
        do() first, for a change that went through with only the answer lost."""
        self.accidents.append((verb, table, accident))


class MemoryStorage:
    """Buckets of files. Set `is_down` to make every change fail, or to the name of a
    bucket to make only the changes there fail."""

    def __init__(self, **buckets):
        self.buckets, self.is_down = buckets, False

    def from_(self, name):
        files = self.buckets[name]

        def change(do):
            if self.is_down in (True, name):
                raise RuntimeError("storage did not answer")
            do()

        return SimpleNamespace(
            download=lambda path: files[path],
            upload=lambda path, file, file_options=None: change(lambda: files.update({path: file})),
            remove=lambda paths: change(lambda: [files.pop(p, None) for p in paths]),
            create_signed_url=lambda path, seconds: {"signedURL": f"https://signed.test/{path}"},
            # A file that is not there gets no link, and no error is raised.
            create_signed_urls=lambda paths, seconds: [
                {"signedURL": f"https://signed.test/{p}" if p in files else None} for p in paths
            ],
        )

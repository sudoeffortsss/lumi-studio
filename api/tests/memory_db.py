"""An in-memory stand-in for the Supabase client: the few calls the tests need."""

from datetime import datetime
from types import SimpleNamespace


class Query:
    """A PostgREST query on a list of rows."""

    def __init__(self, rows):
        self.rows, self.tests, self.one, self.values = rows, [], "", None

    def select(self, *columns):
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
        at = datetime.fromisoformat
        self.tests.append(lambda row: at(row[column]) >= at(value))
        return self

    def single(self):
        self.one = "exactly one"
        return self

    def maybe_single(self):
        self.one = "at most one"
        return self

    def update(self, values):
        self.values = values
        return self

    def upsert(self, row, on_conflict):
        key = on_conflict.split(",")
        self.rows[:] = [r for r in self.rows if any(r[k] != row[k] for k in key)] + [dict(row)]
        return self

    def execute(self):
        found = [row for row in self.rows if all(test(row) for test in self.tests)]
        if self.values is not None:
            for row in found:
                row.update(self.values)
        found = [dict(row) for row in found]
        if not self.one:
            return SimpleNamespace(data=found)
        if found:
            return SimpleNamespace(data=found[0])
        if self.one == "exactly one":
            raise LookupError("no rows")
        return None  # not an empty result: this is what the real client does


class MemoryDB:
    def __init__(self, **tables):
        self.tables = tables

    def table(self, name):
        return Query(self.tables[name])

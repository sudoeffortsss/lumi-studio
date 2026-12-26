"""One look for one request id, also when two copies of the request overlap.

The app can send the same request twice: the connection drops after the request
arrived, and the phone sends it again. Two things keep that from costing two looks:

    1. A row in generation_requests says "this one is being made". The second copy
       finds it, waits, and gets the same look. This saves the model call.
    2. The finished look is written with the request id in it, that pair is unique
       in the database, and the user is charged only after the write. This saves
       the user's money, even when the first part goes wrong.
"""

import threading
import time
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone

# A look takes 10 to 30 seconds. After this long the first copy's server is gone
# or stuck, and the next copy makes the look itself.
ABANDONED_AFTER = timedelta(minutes=2)

# A waiting copy looks once a second. The app stops listening after 90 seconds.
PAUSE = 1.0
MOST_LOOKS = 75

# A waiting copy holds one of the 40 threads that answer every request here, so only
# a few may wait at a time. The rest hear "still running" at once.
_places_to_wait = threading.BoundedSemaphore(10)


class StillRunning(Exception):
    """The first copy is still at work, and this one cannot wait any longer."""


@contextmanager
def turn(db, user_id: str, request_id: str | None) -> Iterator[dict | None]:
    """Gives the look if this request already has one, or None if it is ours to make.
    Our claim ends with the `with` block, whatever happens inside it.

    Claim first, look second. The other way round, the first copy could finish in
    between: its look would be missed and a second one made.
    """
    if not request_id:  # versions of the app from before June sent none
        yield None
        return
    claim, waiting = None, False
    try:
        for _ in range(MOST_LOOKS):
            claim = _claim(db, user_id, request_id)
            look = finished(db, user_id, request_id)
            if look or claim:
                break
            waiting = waiting or _places_to_wait.acquire(blocking=False)
            if not waiting:
                raise StillRunning
            time.sleep(PAUSE)
        else:
            raise StillRunning
        if waiting:
            _places_to_wait.release()
            waiting = False
        yield look
    finally:
        if waiting:
            _places_to_wait.release()
        if claim:
            _let_go(db, user_id, request_id, claim)


def finished(db, user_id: str, request_id: str) -> dict | None:
    found = (
        db.table("generations")
        .select("id, result_image_path, template_id, is_favorite")
        .eq("user_id", user_id)
        .eq("client_request_id", request_id)
        .maybe_single()
        .execute()
    )
    return found.data if found and found.data.get("result_image_path") else None


def others_being_made(db, user_id: str, request_id: str | None) -> int:
    """How many other looks this user has started before this one and not finished."""
    cutoff = datetime.now(timezone.utc) - ABANDONED_AFTER
    rows = (
        db.table("generation_requests")
        .select("client_request_id, started_at")
        .eq("user_id", user_id)
        .gte("started_at", cutoff.isoformat())
        .execute()
    ).data or []
    started = {r["client_request_id"]: datetime.fromisoformat(r["started_at"]) for r in rows}
    ours = started.pop(request_id, None)
    # Of two that start together, one has to go first. The id decides a tie.
    return sum(ours is None or (at, other) < (ours, request_id) for other, at in started.items())


def _claim(db, user_id: str, request_id: str) -> str | None:
    """Our mark on the row if the claim is ours, None if somebody else has it."""
    now = datetime.now(timezone.utc)
    mark = now.isoformat()
    new = (
        db.table("generation_requests")
        .upsert(
            {
                "user_id": user_id,
                "client_request_id": request_id,
                "started_at": mark,
            },
            on_conflict="user_id,client_request_id",
            ignore_duplicates=True,
        )
        .execute()
    )
    if new.data:
        return mark
    abandoned = (
        db.table("generation_requests")
        .update({"started_at": mark})
        .eq("user_id", user_id)
        .eq("client_request_id", request_id)
        .lt("started_at", (now - ABANDONED_AFTER).isoformat())
        .execute()
    )
    return mark if abandoned.data else None


def _let_go(db, user_id: str, request_id: str, mark: str) -> None:
    """Only our own claim. If we were given up on, the row is somebody else's now."""
    try:
        db.table("generation_requests").delete().eq("user_id", user_id).eq(
            "client_request_id", request_id
        ).eq("started_at", mark).execute()
    except Exception as e:
        # The answer is already decided. The row stops counting on its own.
        print(f"[Generate] could not let go of {request_id}: {type(e).__name__}: {e}")

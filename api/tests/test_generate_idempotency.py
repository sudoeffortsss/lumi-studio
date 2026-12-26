"""Characterization tests for at-most-once on POST /api/generate, SEQUENTIAL only.

These pin what the handler does today. They are not a claim that the behavior
is correct, and a failure here does not mean a bug: it means the behavior
changed, and somebody has to decide on purpose whether that change was wanted.

Read the scope in the first line literally. The guarantee these tests cover is
at-most-once for a replay that arrives AFTER the first request has finished.
They do not cover two requests that overlap in time, and that case is not
covered anywhere, because it is not held anywhere: the key is stamped on the
row after the generation returns, the dedup read takes no lock, and the bare
except around the stamp swallows the unique-index violation. The window is as
wide as a Gemini call and it is open today. FINDINGS F7 has the mechanism.

This header said "the at-most-once guarantee" and "the server-side key is the
one that actually holds" until 2026-09-18, with no qualifier on either. FINDINGS
F7 was corrected on 2026-09-16 and this file was not, so for two days the
repository made the same claim at two different strengths. That is the defect
class this project keeps hitting: a claim written somewhere with no mechanism
forcing it to stay true.

Why this path and not another: it is the only quota-consuming POST in the API,
and getting it right took four attempts (FINDINGS F7). Three client-side guards
each looked sufficient and each covered a narrower case than the last.

Production carried 784 of these keys with zero duplicates, plus 7 older rows
with a null key. That is from a direct query against the production database on
2026-09-13, not from anything in this repository, so it is evidence about the
past rather than a check that keeps holding. These tests are the part that keeps
holding.
"""

import api.routes.generate as generate
from api.services.entitlement_manager import EntitlementCheck
from api.tests.conftest import TEST_USER_ID

TEMPLATE_ID = "editorial_burgundy_v1"
REQUEST_KEY = "req-abc-123"

EXISTING_GENERATION = {
    "id": "gen-already-here",
    "result_image_path": f"{TEST_USER_ID}/after/gen-already-here.png",
    "template_id": TEMPLATE_ID,
    "is_favorite": True,
}

TEMPLATE_ROW = {"id": TEMPLATE_ID, "picks": [], "archetype_id": "psr_hlh"}


def _body(**overrides):
    body = {
        "user_image_path": f"{TEST_USER_ID}/selfie.jpg",
        "template_id": TEMPLATE_ID,
        "client_request_id": REQUEST_KEY,
    }
    body.update(overrides)
    return body


def test_replayed_request_key_returns_the_existing_generation(
    client, fake_db, fake_products, monkeypatch
):
    """A second POST with a seen client_request_id returns the first result."""
    db = fake_db(templates=TEMPLATE_ROW, generations=EXISTING_GENERATION)

    # If the handler reaches the entitlement gate, it did not take the
    # idempotent path, and something would have been charged. Blow up loudly
    # rather than let the test pass for the wrong reason.
    def _must_not_run(*args, **kwargs):
        raise AssertionError(
            "entitlement gate was reached on a replayed request, "
            "which means the request would have been charged"
        )

    monkeypatch.setattr(generate.entitlement_manager, "can_generate", _must_not_run)

    r = client.post("/api/generate", json=_body())

    assert r.status_code == 200, r.text
    got = r.json()

    # The reply is the original generation, not a new one.
    assert got["generation_id"] == EXISTING_GENERATION["id"]
    assert got["storage_path"] == EXISTING_GENERATION["result_image_path"]
    assert got["is_favorite"] is True

    # The signed URL is minted fresh rather than replayed from the first call.
    # That matters: signed URLs expire, so returning the cached one would hand
    # back a link that may already be dead.
    assert "fresh=1" in got["signed_url"]

    # The duplicate lookup is scoped by BOTH user and key. Scoped by key alone
    # it would leak one user's generation to another who happened to send the
    # same client-generated id.
    eq_args = [c[2] for c in db.calls_on("generations") if c[1] == "eq"]
    assert ("user_id", TEST_USER_ID) in eq_args
    assert ("client_request_id", REQUEST_KEY) in eq_args


def test_a_request_without_a_key_is_not_deduplicated(
    client, fake_db, fake_products, monkeypatch
):
    """Pins the uncomfortable half of the guarantee, on purpose.

    `if payload.client_request_id:` means a request that omits the key skips
    the duplicate lookup entirely and goes straight to the entitlement gate.
    There is no server-side protection at all in that case; the guarantee is
    at-most-once *per key*, not per request.

    That is not a hypothetical. Production has 7 generation rows carrying a
    null key, from clients that predate the field. This test exists so that if
    someone later decides to reject keyless requests, or to synthesize a key
    server-side, the change registers here instead of arriving silently.
    """
    db = fake_db(templates=TEMPLATE_ROW, generations=EXISTING_GENERATION)

    reached = []

    # Build the real EntitlementCheck rather than a stand-in. A hand-rolled
    # stub only carries the fields the handler happens to read today, so it
    # breaks the moment the handler reads one more, and the failure looks like
    # a bug in the code under test instead of a stale test double.
    def _gate(user_id):
        reached.append(user_id)
        return EntitlementCheck(allowed=False, reason="needs_paywall")

    monkeypatch.setattr(generate.entitlement_manager, "can_generate", _gate)

    r = client.post("/api/generate", json=_body(client_request_id=None))

    # The duplicate lookup never happened: no query touched `generations`.
    assert db.calls_on("generations") == [], (
        "a keyless request queried the dedup table; the guard is supposed to "
        "be skipped entirely when there is no key"
    )
    # And it went on to the charging path rather than returning the existing
    # generation, which is exactly what makes a keyless retry double-charge.
    assert reached == [TEST_USER_ID]
    assert r.status_code != 200

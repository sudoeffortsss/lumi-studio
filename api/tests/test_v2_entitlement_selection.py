"""Characterization tests for which entitlement _try_v2 picks.

These pin what the code does today, including the part that is uncomfortable.
A failure here does not mean a bug: it means the selection rule changed, and
somebody has to decide on purpose whether that change was wanted.

The rule today, from the comment above the selection in the source: this app
declares a single entitlement, so any active item IS the pro entitlement, take
the first. That is fail-OPEN. If RevenueCat ever returns two active items and
neither carries a "pro" lookup_key, response order decides which expiry and
which billing period this backend writes into `users`.

test_multiple_active_items_picks_the_first_one is the test that pins that. It
is not a claim that the behavior is right. It exists so that changing the rule
to fail-closed, which is the intended direction, registers here as a failure
and is made deliberately rather than arriving silently.

Why pin it now rather than just fix it: this is the live payments path on a
shipped app, and switching to fail-closed would lock out any real user who is
currently getting access through this fallback. That is a product decision with
a blast radius, not a refactor. The test makes the decision safe to take later.
"""

import json
from types import SimpleNamespace

import api.services.subscription_manager as sm

USER_ID = "11111111-2222-3333-4444-555555555555"
RC_KEY = "test-rc-key"
RC_PROJECT = "test-project"

# Far future, so _is_expires_active reports active without depending on today.
FIRST_EXPIRES_MS = 4102444800000   # 2100-01-01
SECOND_EXPIRES_MS = 4133980800000  # 2101-01-01


def _item(entitlement_id: str, expires_ms: int, **extra) -> dict:
    """One active_entitlements item in the shape RC V2 actually returns.

    Deliberately carries no lookup_key and no product_identifier, because the
    live response verified on 2026-05-13 carries neither. That absence is what
    makes the named-match branch miss and the fallback fire.
    """
    item = {
        "entitlement_id": entitlement_id,
        "expires_at": expires_ms,
        "object": "customer.active_entitlement",
    }
    item.update(extra)
    return item


def _install_response(monkeypatch, items: list, status: int = 200):
    """Replace requests.get inside the module with a canned V2 response."""
    body = {"items": items}

    class FakeResponse:
        status_code = status
        text = json.dumps(body)

        def json(self):
            return body

    def fake_get(url, headers=None, timeout=None):
        return FakeResponse()

    monkeypatch.setattr(sm.requests, "get", fake_get)


def test_multiple_active_items_picks_the_first_one(monkeypatch, capsys):
    """Pins the fail-open rule, on purpose.

    Two active entitlements, neither named "pro". The code takes items[0].
    Nothing raises, nothing returns an unresolved state, and the expiry that
    gets written to `users` is whichever one RevenueCat happened to list first.
    """
    _install_response(
        monkeypatch,
        [
            _item("entl_first", FIRST_EXPIRES_MS),
            _item("entl_second", SECOND_EXPIRES_MS),
        ],
    )

    is_active, expires_str, _period = sm.subscription_manager._try_v2(
        USER_ID, RC_KEY, RC_PROJECT
    )

    assert is_active is True
    # 2100, not 2101: it took the first item, not the latest expiry.
    assert expires_str.startswith("2100-"), (
        "selection no longer takes items[0]; if this was deliberate, update "
        "this test and the comment above the selection in the source"
    )

    # The warning line must be self-sufficient. Somebody grepping for it
    # during an incident has to be able to tell an ambiguous pick from a
    # forced one without correlating a second log line.
    out = capsys.readouterr().out
    assert "using item[0] of 2 active" in out
    assert "MORE THAN ONE ACTIVE ITEM" in out


def test_single_active_item_does_not_warn_about_ambiguity(monkeypatch, capsys):
    """The common case. One item, the pick is forced, so no ambiguity note."""
    _install_response(monkeypatch, [_item("entl_only", FIRST_EXPIRES_MS)])

    is_active, expires_str, _period = sm.subscription_manager._try_v2(
        USER_ID, RC_KEY, RC_PROJECT
    )

    assert is_active is True
    assert expires_str.startswith("2100-")

    out = capsys.readouterr().out
    assert "using item[0] of 1 active" in out
    assert "MORE THAN ONE ACTIVE ITEM" not in out


def test_a_named_pro_match_wins_over_order(monkeypatch, capsys):
    """The forward-compat branch. If RC ever returns lookup_key, it is used.

    Here the "pro" item is second in the list. It must still win, and the
    fallback warning must not fire at all.
    """
    _install_response(
        monkeypatch,
        [
            _item("entl_other", FIRST_EXPIRES_MS),
            _item("entl_pro", SECOND_EXPIRES_MS, lookup_key="pro"),
        ],
    )

    is_active, expires_str, _period = sm.subscription_manager._try_v2(
        USER_ID, RC_KEY, RC_PROJECT
    )

    assert is_active is True
    # 2101: the named match, which is second in the list.
    assert expires_str.startswith("2101-")

    out = capsys.readouterr().out
    assert "no 'pro' lookup_key match" not in out


def test_no_items_reports_not_active(monkeypatch):
    """An empty active_entitlements list is not subscribed, not an error."""
    _install_response(monkeypatch, [])

    assert sm.subscription_manager._try_v2(USER_ID, RC_KEY, RC_PROJECT) == (
        False,
        None,
        None,
    )

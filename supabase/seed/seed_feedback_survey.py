"""Push the bundled feedback survey into Supabase as the remote override.

The client bundles `app/assets/feedback_survey.json` as an offline/first-launch
fallback; the `feedback_surveys` row is authoritative once present (see
migration 20260718000002 and GET /api/feedback-survey). This script keeps
the two in sync in the bundled -> DB direction.

Usage:
    python supabase/seed/seed_feedback_survey.py            # push bundled JSON
    python supabase/seed/seed_feedback_survey.py --check    # diff only, no write

Idempotent: upserts a single row (id='v1'). Safe to re-run. After this,
survey copy can be edited directly in the DB `definition` column and goes
live on the next survey open, with NO app release.
"""

from __future__ import annotations

import argparse
import json
import sys
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
ASSET = REPO / "app" / "assets" / "feedback_survey.json"
SURVEY_ID = "v1"

EXPECTED_LABELS_KEYS = {"en", "es"}


def _env() -> tuple[str, str]:
    env: dict[str, str] = {}
    for line in (REPO / "api" / ".env").read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip().strip('"').strip("'")
    url = env["SUPABASE_URL"]
    key = (
        env.get("SUPABASE_SERVICE_ROLE_KEY")
        or env.get("SUPABASE_SERVICE_KEY")
        or env.get("SUPABASE_KEY")
    )
    if not key:
        sys.exit("No Supabase service key in api/.env")
    return url, key


def _validate(doc: dict) -> None:
    """Fail loudly before writing — a malformed survey would ship to every
    client on the next open (the remote row wins over the bundled asset)."""
    questions = doc.get("questions")
    if not isinstance(questions, list) or not questions:
        sys.exit("survey has no questions[]")
    ids = [q.get("id") for q in questions]
    if len(set(ids)) != len(ids):
        sys.exit(f"duplicate question ids: {ids}")
    opens: set[str] = set()
    for q in questions:
        for key in ("prompt",):
            if not EXPECTED_LABELS_KEYS <= set((q.get(key) or {}).keys()):
                sys.exit(f"{q.get('id')}.{key} missing en/es")
        for o in q.get("options") or []:
            if not EXPECTED_LABELS_KEYS <= set((o.get("label") or {}).keys()):
                sys.exit(f"{q.get('id')}.{o.get('id')} label missing en/es")
            if "opens" in o:
                opens.add(o["opens"])
        for trigger in (q.get("showIf") or {}):
            if trigger not in ids:
                sys.exit(f"{q.get('id')}.showIf references unknown '{trigger}'")
    missing = sorted(opens - set(ids))
    if missing:
        sys.exit(f"options open unknown questions: {missing}")
    unreachable = sorted(
        q["id"] for q in questions if q.get("showIf") and q["id"] not in opens
    )
    if unreachable:
        sys.exit(f"deep-dives unreachable from any option: {unreachable}")
    print(f"✓ validated {len(questions)} questions, branching intact")


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--check", action="store_true", help="validate + diff only")
    args = p.parse_args()

    doc = json.loads(ASSET.read_text())
    _validate(doc)

    url, key = _env()
    headers = {
        "apikey": key,
        "Authorization": f"Bearer {key}",
        "Content-Type": "application/json",
        "Prefer": "resolution=merge-duplicates,return=representation",
    }

    req = urllib.request.Request(
        f"{url}/rest/v1/feedback_surveys?id=eq.{SURVEY_ID}&select=definition",
        headers={"apikey": key, "Authorization": f"Bearer {key}"},
    )
    try:
        current = json.load(urllib.request.urlopen(req))
    except Exception as e:
        current = []
        print(f"(could not read existing row: {e})")

    if current and current[0].get("definition") == doc:
        print("remote already matches the bundled survey, nothing to do")
        return
    if current:
        print("remote DIFFERS from bundled survey"
              + (" (pushing bundled over it)" if not args.check else ""))
    else:
        print("no remote row yet" + ("" if args.check else " (creating)"))

    if args.check:
        return

    body = json.dumps(
        [{"id": SURVEY_ID, "definition": doc, "is_active": True}]
    ).encode()
    req = urllib.request.Request(
        f"{url}/rest/v1/feedback_surveys", data=body, method="POST", headers=headers
    )
    with urllib.request.urlopen(req) as resp:
        rows = json.load(resp)
    print(f"✓ upserted feedback_surveys[{SURVEY_ID}] ({len(rows)} row)")
    print("Survey copy can now be edited in the DB; live on next open, no release.")


if __name__ == "__main__":
    main()

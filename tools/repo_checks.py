#!/usr/bin/env python3
"""Static repository checks, one per class of defect.

All but `secrets` exist because something in that class already went wrong here, and
each names the incident. Checks that would need a running database, a network call or a
real device are deliberately out of scope: this file must stay fast enough that
`make check` is run without thinking about it.

Standard library only. No dependency may be added to make a check possible; if a check
needs one, it belongs in a test instead.

Usage:  python3 tools/repo_checks.py [all|assets|fonts|i18n|migrations|grants|secrets|deploy]
"""

from __future__ import annotations

import base64
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"

GREEN, RED, DIM, OFF = "\033[32m", "\033[31m", "\033[2m", "\033[0m"


class Result:
    def __init__(self, name: str, why: str) -> None:
        self.name, self.why, self.problems = name, why, []

    def fail(self, msg: str) -> None:
        self.problems.append(msg)

    def report(self) -> bool:
        if self.problems:
            print(f"{RED}FAIL{OFF} {self.name}  {DIM}({self.why}){OFF}")
            for p in self.problems:
                print(f"       {p}")
            return False
        print(f"{GREEN}ok{OFF}   {self.name}  {DIM}({self.why}){OFF}")
        return True


# ----------------------------------------------------------------------------- assets

def _registered_assets(text: str) -> list[str] | None:
    """Every `- ` entry under `  assets:`, skipping comments and blank lines.

    This used to be a regex over consecutive `    - ` lines. That stops at the first
    comment inside the block, so one documenting comment silently reduced what this
    gate covered (four entries to one, measured) while it still printed ok. A check
    that reports green while covering less is F9, so the block is walked by
    indentation instead.
    """
    lines = text.splitlines()
    start = next((i for i, l in enumerate(lines) if l == "  assets:"), None)
    if start is None:
        return None
    out: list[str] = []
    for l in lines[start + 1:]:
        if not l.strip() or l.lstrip().startswith("#"):
            continue
        if not l.startswith("    "):
            break
        stripped = l.strip()
        if stripped.startswith("- "):
            out.append(stripped[2:].strip())
    return out


def check_assets() -> Result:
    """Registered asset paths must exist.

    Prevents: a registered asset that is missing or ships empty. look_bundles.json was
    registered in pubspec.yaml and shipped empty, so every CTA that resolved a look was
    dead, with no error anywhere.
    """
    r = Result("assets", "prevents a registered asset that is missing or parses empty")
    entries = _registered_assets((APP / "pubspec.yaml").read_text())
    if entries is None:
        r.fail("no assets: block found in pubspec.yaml")
        return r
    if not entries:
        r.fail("assets: block is present but registers nothing")
        return r
    for rel in entries:
        p = APP / rel
        if rel.endswith("/"):
            if not p.is_dir():
                r.fail(f"{rel} registered but directory does not exist")
            elif not any(p.iterdir()):
                r.fail(f"{rel} registered but directory is empty")
        elif not p.is_file():
            r.fail(f"{rel} registered but file does not exist")
        elif p.suffix == ".json":
            try:
                data = json.loads(p.read_text())
            except json.JSONDecodeError as e:
                r.fail(f"{rel} is not valid JSON: {e}")
            else:
                if not data:
                    r.fail(f"{rel} is registered but parses to empty")
    return r


# ------------------------------------------------------------------------------ fonts

def check_fonts() -> Result:
    """Every registered font file must exist, and every family must declare weights.

    Prevents: FINDINGS F5. Three font-delivery architectures in one month, all of them
    failing only on a real device. A missing .ttf does not raise; the platform silently
    substitutes, and the simulator hides it.
    """
    r = Result("fonts", "prevents F5, silent font substitution on device")
    text = (APP / "pubspec.yaml").read_text()
    assets = re.findall(r"^\s+- asset: (assets/fonts/\S+)$", text, re.M)
    if not assets:
        r.fail("no font assets registered")
        return r
    for rel in assets:
        if not (APP / rel).is_file():
            r.fail(f"{rel} registered but file does not exist")
    # Every static instance must carry an explicit weight, or CoreText picks the
    # file's default instance on device. That is the F5 failure mode exactly.
    for block in re.findall(r"^\s+- asset: assets/fonts/\S+\n(?:\s+\w+: .*\n)*", text, re.M):
        if "weight:" not in block:
            name = re.search(r"assets/fonts/(\S+)", block).group(1)
            r.fail(f"{name} has no explicit weight:, device will use the default instance")
    return r


# ------------------------------------------------------------------------------- i18n

def check_i18n() -> Result:
    """Translation keys must be aligned, and the generated file must not lag the ARBs.

    Prevents: generated localizations drifting from their source. AppLocalizations drifted from the ARB
    files, so a key that existed in the source of truth was absent at runtime.
    """
    r = Result("i18n", "prevents generated localizations drifting from the ARBs")
    l10n = APP / "lib" / "l10n"
    arbs = sorted(l10n.glob("app_*.arb"))
    if len(arbs) < 2:
        r.fail(f"expected at least two .arb files, found {len(arbs)}")
        return r

    def keys(p: Path) -> set[str]:
        return {k for k in json.loads(p.read_text()) if not k.startswith("@")}

    template = l10n / "app_en.arb"
    base = keys(template)
    for arb in arbs:
        if arb == template:
            continue
        missing = base - keys(arb)
        if missing:
            sample = ", ".join(sorted(missing)[:5])
            more = f" and {len(missing) - 5} more" if len(missing) > 5 else ""
            r.fail(f"{arb.name} is missing {len(missing)} keys: {sample}{more}")

    generated = l10n / "app_localizations.dart"
    if not generated.is_file():
        r.fail("app_localizations.dart is absent, run flutter gen-l10n")
    else:
        # Compare keys, not file times: git does not keep times, so a fresh clone
        # could fail or pass here by the order its files happened to be written.
        text = generated.read_text()
        declared = set(re.findall(r"^  String (?:get )?(\w+)(?=;|\()", text, re.M))
        for gap, where in ((base - declared, "missing from"), (declared - base, "stale in")):
            if gap:
                r.fail(f"{', '.join(sorted(gap)[:5])} {where} app_localizations.dart, run flutter gen-l10n")
    return r


# ------------------------------------------------------------------------- migrations

def check_migrations() -> Result:
    """Migration filenames must carry a 14-digit stamp, and no two may share one.

    Related to: FINDINGS F2, where one commit added two files stamped 20260511000002
    and only one of the two ALTERs ran, because Supabase keys schema_migrations by the
    stamp and not by filename. This check cannot see the database, so it cannot catch
    F2 itself; what it refuses is the collision that made F2 possible.

    It deliberately does NOT claim to check ordering. Filename order is what Supabase
    applies, and the names are sorted here before being walked, so a "sorts before its
    predecessor" test can never fire and used to sit in this function pretending to.
    The real uncovered case is filename order diverging from authoring order, which F2's
    own retry file does: named 20260512, committed on 05-11.
    """
    r = Result("migrations", "stamp present and unique; cannot see applied state or authoring order")
    d = ROOT / "supabase" / "migrations"
    names = sorted(p.name for p in d.glob("*.sql"))
    if not names:
        r.fail("no migrations found")
        return r
    seen: dict[str, str] = {}
    for n in names:
        m = re.match(r"^(\d{14})_", n)
        if not m:
            r.fail(f"{n} does not start with a 14-digit timestamp")
            continue
        stamp = m.group(1)
        if stamp in seen:
            r.fail(f"{n} shares its timestamp with {seen[stamp]}")
        seen[stamp] = n
    return r


# ----------------------------------------------------------------------------- grants

APP_ROLES = {"public", "anon", "authenticated"}
GRANT_STEPS = re.compile(
    r"create (?:or replace )?function public\.(?P<made>\w+)\(.*?\bas \$\$"
    r"|drop function (?:if exists )?public\.(?P<dropped>\w+)"
    r"|(?P<verb>grant|revoke) execute on function public\.(?P<name>\w+)\s*\([^)]*\)"
    r"\s*(?:to|from) (?P<roles>[\w, \n]+);",
    re.S,
)
POLICY_STEPS = re.compile(
    r"(?P<verb>create|drop) policy (?:if exists )?(?P<name>\"[^\"]+\"|\w+)\s+on public\.(?P<table>\w+)"
)


def check_grants() -> Result:
    """Nothing in the database is open to the key that ships in the app.

    Prevents: FINDINGS F12. Postgres lets everyone call a new function, so one that runs
    with its owner's rights is open until a migration revokes it. A policy opens a table
    the same way. This reads the migrations in order and refuses whatever is still open
    at the end.
    """
    r = Result("grants", "prevents F12, a function or a table that the app's own key can reach")
    still_open: dict[str, str] = {}
    policies: dict[tuple[str, str], str] = {}
    for p in sorted((ROOT / "supabase" / "migrations").glob("*.sql")):
        sql = re.sub(r"--[^\n]*", "", p.read_text()).lower()
        for m in GRANT_STEPS.finditer(sql):
            if m["made"]:
                still_open.pop(m["made"], None)
                if "security definer" in m[0]:
                    still_open[m["made"]] = p.name
            elif m["dropped"]:
                still_open.pop(m["dropped"], None)
            else:
                roles = {role.strip() for role in m["roles"].split(",")}
                if m["verb"] == "grant" and roles & APP_ROLES:
                    still_open[m["name"]] = p.name
                elif m["verb"] == "revoke" and APP_ROLES <= roles:
                    still_open.pop(m["name"], None)
        for m in POLICY_STEPS.finditer(sql):
            if m["verb"] == "create":
                policies[m["table"], m["name"]] = p.name
            else:
                policies.pop((m["table"], m["name"]), None)
    for name, where in still_open.items():
        r.fail(f"{name}() can be called by any user of the app, last opened in {where}")
    for (table, name), where in policies.items():
        r.fail(f"policy {name} opens the table {table} to the app's key, added in {where}")
    return r


# ---------------------------------------------------------------------------- secrets

# Only credentials that must NEVER reach a client build. Deliberately not listed:
# the Supabase anon key and the RevenueCat public SDK key (appl_...). Both are
# designed to ship inside the app, the anon key is guarded by RLS rather than by
# secrecy, and flagging them would make this check noisy. A check with false
# positives gets learned-around within two weeks, which is F9 in another costume.
#
# Also not listed: the bare string "service_role". It is a Postgres role name and
# appears legitimately in RLS policies, in setup docs, and in this file. What is
# actually dangerous is a JWT whose role claim is service_role, and that is caught
# by decoding the token below rather than by matching a word.
SECRET_PATTERNS = [
    (r"\bsk-[A-Za-z0-9]{20,}", "an sk- API key"),
    (r"\bsk_[A-Za-z0-9]{20,}", "a RevenueCat secret key"),
    (r"\bAIza[0-9A-Za-z_-]{30,}", "a Google API key"),
    (r"\bsbp_[0-9a-f]{40,}", "a Supabase personal access token"),
]

SCAN_SUFFIXES = {".dart", ".py", ".yaml", ".yml", ".json", ".sql", ".sh", ".md"}
SKIP_DIRS = {".git", "build", ".dart_tool", "node_modules", ".venv", "Pods"}


def check_secrets() -> Result:
    """No credential-shaped literal may sit in a tracked source file.

    Preventive. It is here because a leak is the one failure in this project that
    cannot be undone. A push reverts, a deploy rolls back, a key that has been read
    cannot be un-read.

    .env files are skipped: that is where credentials are supposed to live, and
    .gitignore keeps them out of the repository.
    """
    r = Result("secrets", "preventive, a leaked credential is the only irreversible failure")
    for p in ROOT.rglob("*"):
        if not p.is_file() or p.suffix not in SCAN_SUFFIXES:
            continue
        if any(part in SKIP_DIRS for part in p.parts):
            continue
        if p.name.startswith(".env"):
            continue
        try:
            text = p.read_text(errors="ignore")
        except OSError:
            continue
        rel = p.relative_to(ROOT)
        for pattern, label in SECRET_PATTERNS:
            m = re.search(pattern, text)
            if m:
                line = text[: m.start()].count("\n") + 1
                r.fail(f"{rel}:{line} looks like {label}")
        # A Supabase JWT is only a problem when its role is not anon. Decode the
        # payload and read the role rather than matching the token shape.
        for m in re.finditer(r"eyJ[A-Za-z0-9_-]{10,}\.([A-Za-z0-9_-]{10,})", text):
            payload = m.group(1)
            payload += "=" * (-len(payload) % 4)
            try:
                role = json.loads(base64.urlsafe_b64decode(payload)).get("role")
            except Exception:
                continue
            if role and role != "anon":
                line = text[: m.start()].count("\n") + 1
                r.fail(f"{rel}:{line} is a JWT with role={role!r}, that must not ship")
    return r


# ----------------------------------------------------------------------------- deploy

def check_deploy() -> Result:
    """No development bypass flag may be set to true in a deploy configuration.

    Prevents: the April 2026 shape of FINDINGS F1. MOCK_AI=true shipped to Cloud Run
    and stayed live. Every request returned 200, latency looked better than usual
    because no model was being called, and every generation handed the user back their
    own selfie. There is no log line for returning the wrong thing successfully.

    What it cannot prevent: the May shape. cloudbuild.yaml now carries no value for
    MOCK_AI on purpose, so that a flag toggled by hand on the running service survives
    the next deploy. This function greps a file in the repository; the value that
    matters lives in the Cloud Run service. A repository check cannot verify state that
    is not in the repository, and closing that needs a deploy-time or startup-time
    assertion, which does not exist yet.
    """
    r = Result("deploy", "prevents the April shape of F1, a bypass flag true in cloudbuild.yaml")
    cb = ROOT / "api" / "cloudbuild.yaml"
    if not cb.is_file():
        r.fail("api/cloudbuild.yaml is absent")
        return r
    for i, line in enumerate(cb.read_text().splitlines(), 1):
        code = line.split("#", 1)[0]
        for flag in ("MOCK_AI", "BYPASS_CREDITS", "SKIP_AUTH", "DEBUG"):
            if re.search(rf"\b{flag}\s*=\s*(true|1|True)\b", code):
                r.fail(f"api/cloudbuild.yaml:{i} sets {flag} to a truthy value")
    return r


# ------------------------------------------------------------------------------- main

CHECKS = {
    "assets": check_assets,
    "fonts": check_fonts,
    "i18n": check_i18n,
    "migrations": check_migrations,
    "grants": check_grants,
    "secrets": check_secrets,
    "deploy": check_deploy,
}


def main(argv: list[str]) -> int:
    which = argv[1] if len(argv) > 1 else "all"
    if which == "all":
        selected = list(CHECKS.values())
    elif which in CHECKS:
        selected = [CHECKS[which]]
    else:
        print(f"unknown check: {which}", file=sys.stderr)
        print(f"available: all, {', '.join(CHECKS)}", file=sys.stderr)
        return 2
    ok = all([c().report() for c in selected])
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))

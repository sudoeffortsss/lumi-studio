# Lumi Studio - one command that answers "did you verify it?"
#
# Why this file exists (2026-09-15):
#   This repo had three test files and no way to run them as one gate.
#   splash_preview_test.dart stopped compiling at 590444d (2026-05-24) and
#   stayed red for 114 days, because nothing ever ran it. See docs/findings.md F9.
#
#   A check that is never observed to fail is decoration. Every gate below was
#   deliberately broken once and observed to fail before being committed.

.PHONY: help demo demo-build check analyze test test-api test-db static baseline preview lint-debt lock

# Counted, not typed. The figure written here on 2026-09-15 was exact that day and
# 8 lines stale the next. A number with nothing forcing it to keep up is a number
# that will be wrong on the screen it is read from.
API_PY_LINES := $(shell git ls-files 'api/*.py' | grep -v '^api/tests/' | xargs wc -l \
	| awk 'END {n=$$1; s=""; while (n>999) {s=sprintf(",%03d",n%1000) s; n=int(n/1000)}; print n s}')


help:  ## show this list
	@printf "\n  \033[1mmake <target>\033[0m\n\n"
	@grep -E '^[a-z][a-z-]*:.*?##' $(MAKEFILE_LIST) \
		| sed 's/:.*##/|/' \
		| awk -F'|' '{printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'
	@printf "\n  \033[2mRun one repository check on its own:\033[0m\n"
	@printf "  \033[2m  python3 tools/repo_checks.py [assets|fonts|i18n|migrations|grants|secrets|deploy]\033[0m\n\n"

# The browser demo. The three defines point every request at paths the demo
# answers itself, so it needs no accounts and makes no outside requests. The rm
# drops renderer files this build does not use, about half its size.
DEMO_BASE ?= /
DEMO_OUT := app/build/web

demo-build:
	@cd app && flutter build web --release --no-wasm-dry-run --no-web-resources-cdn \
		-t lib/main_demo.dart --base-href $(DEMO_BASE) \
		--dart-define=SUPABASE_URL=demo --dart-define=SUPABASE_ANON_KEY=demo --dart-define=API_BASE_URL=demo
	@rm -f $(DEMO_OUT)/canvaskit/skwasm* $(DEMO_OUT)/canvaskit/wimp* \
		$(DEMO_OUT)/canvaskit/*.symbols $(DEMO_OUT)/canvaskit/chromium/*.symbols

demo: demo-build  ## run the app in your browser on sample data, at http://localhost:8080
	@printf "\n\033[32mOpen http://localhost:8080\033[0m  (Ctrl-C stops it)\n"
	@python3 -m http.server 8080 --bind 127.0.0.1 --directory $(DEMO_OUT) >/dev/null 2>&1

check: static analyze test test-api  ## the gate. run this before saying you verified something
	@printf "\n\033[32mOK\033[0m  all gates passed\n"
	@printf "\033[33m!\033[0m   Coverage is narrow and you should know its shape.\n"
	@printf "    Covered: the PSR scoring logic; copies of a /api/generate request, one\n"
	@printf "    after another and at the same time (F7); the two counter resets in the\n"
	@printf "    subscription sync; which entitlement the V2 parser selects; credit\n"
	@printf "    purchases, on both sides (F12); the photo sweep behind account\n"
	@printf "    deletion; and the demo backend.\n"
	@printf "    These tests imitate the database. \`make test-db\` tries the real rules.\n"
	@printf "    Not covered: every other path through $(API_PY_LINES) lines of Python.\n\n"

static:  ## repository checks: assets, fonts, translations, migrations, grants, secrets, deploy
	@printf "\033[1m--- repository checks ---\033[0m\n"
	@python3 tools/repo_checks.py all

# --no-fatal-infos, not because infos do not matter, but so that a green light
# means something precise: zero errors and zero warnings. Infos here are mostly
# style (null-aware syntax, underscore count) and would train everyone to ignore
# a permanently red gate, which is F9 in another costume. The infos that are NOT
# style are surfaced by `make lint-debt`, which is where they stay visible.
analyze:  ## flutter analyze. fatal on errors and warnings, infos go to lint-debt
	@printf "\n\033[1m--- flutter analyze ---\033[0m\n"
	@cd app && flutter analyze --no-fatal-infos

test:  ## flutter test
	@printf "\n\033[1m--- flutter test ---\033[0m\n"
	@cd app && flutter test

# .venv is a real directory, so it is NOT in .PHONY. make runs this rule when it is
# not there or older than the lock file, so the first `make test-api` provisions the
# environment and later ones skip it. The versions are the locked ones, which are the
# ones that ship.
#
# Python note: production is 3.11-slim (api/Dockerfile), so 3.11 is tried first.
# Set PYTHON to pin one.
# See api/tests/conftest.py.
#
# Until 2026-09-25 this recipe hardcoded /opt/anaconda3/bin/python3.12, an absolute
# path that exists on exactly one laptop. So `make check` passing had never been
# observed anywhere else. A gate that can only run in one place has not been
# observed to fail; it has only been observed to be unavailable.
PYTHON ?= $(or $(shell command -v python3.11),$(shell command -v python3.12),$(shell command -v python3.13),python3)

.venv: api/requirements.lock.txt
	@printf "\033[2mprovisioning .venv with $(PYTHON) (first run, or the lock has changed)\033[0m\n"
	@$(PYTHON) -m venv --clear .venv
	@.venv/bin/pip install --quiet --upgrade pip
	@.venv/bin/pip install --quiet -r api/requirements.lock.txt pytest
	@touch .venv

# Mostly characterization tests, not correctness tests. They pin what the backend
# does today, including the parts that are uncomfortable, so that a change in
# behavior registers as a failure and somebody decides on purpose whether it
# was wanted.
test-api: .venv  ## backend tests: generate, credit purchases, subscription sync, account deletion
	@printf "\n\033[1m--- api tests ---\033[0m\n"
	@.venv/bin/python -m pytest api/tests -q --no-header -p no:warnings

# Not part of `make check`, because it needs a Postgres to try the rules on. psql finds
# it through PGHOST, PGUSER and PGPASSWORD; CI starts one. It builds two databases from
# nothing each time, lumi_rules and lumi_at_once. The last step takes the locks away and
# wants the test to fail.
test-db:  ## the rules that live in the database, on a real Postgres: who may do what, and what holds with many at once
	@psql -X -q -d postgres -c 'set client_min_messages = warning' \
		-c 'drop database if exists lumi_rules' -c 'create database lumi_rules'
	@cat supabase/tests/platform.sql supabase/migrations/*.sql supabase/tests/rules.sql \
		| psql -X -q -o /dev/null -v ON_ERROR_STOP=1 -d lumi_rules
	@supabase/tests/at_once.sh
	@supabase/tests/at_once.sh careless >/dev/null; [ $$? = 1 ] \
		|| { echo "at_once.sh does not notice when the locks are gone"; exit 1; }

baseline:  ## what every gate reports today, without failing
	@-python3 tools/repo_checks.py all
	@-cd app && flutter analyze 2>&1 | tail -3
	@-cd app && flutter test 2>&1 | tail -3
	@-.venv/bin/python -m pytest api/tests -q --no-header -p no:warnings 2>&1 | tail -2

# Regenerates api/requirements.lock.txt inside the image the backend actually
# ships in, rather than in whatever Python happens to be on this laptop. The
# resolver reads python_requires, so the interpreter doing the resolving has to
# be the one that will run the result. Requires a container runtime.
#
# Checked on 2026-09-15: 3.11 and 3.12 resolved an identical set, 54 packages
# with identical versions. That is a result, not a guarantee, and it is exactly
# the kind of thing that stops being true without announcing itself.
lock:  ## regenerate api/requirements.lock.txt inside python:3.11-slim
	@printf "\n\033[1m--- resolving dependencies in python:3.11-slim (linux/amd64) ---\033[0m\n"
	@docker run --rm --platform linux/amd64 -v "$$PWD/api:/w" -w /w python:3.11-slim \
		sh -c "pip install --quiet pip-tools && pip-compile requirements.txt \
		       -o requirements.lock.txt --strip-extras --quiet"
	@printf "wrote api/requirements.lock.txt\n"

lint-debt:  ## infos analyze does not fail on, with the ones that are real bugs marked
	@printf "\n\033[1m--- analyzer infos, not gating ---\033[0m\n"
	@cd app && flutter analyze 2>&1 | grep "info •" | sed 's/.*• //' | sort | uniq -c | sort -rn || true
	@printf "\n\033[33m!\033[0m   use_build_context_synchronously is \033[1mnot a style rule\033[0m.\n"
	@printf "    Each one is a BuildContext used after an async gap, which crashes if\n"
	@printf "    the widget was disposed while the await was in flight. Those are real\n"
	@printf "    and unfixed. The rest of this list is formatting.\n\n"

# Screenshot tool, NOT part of `check`. It lives in app/tool/ because it
# asserts nothing, so it gets no vote on whether the build is green. It runs through
# the test runner only because it needs a WidgetTester. Output is gitignored.
preview:  ## regenerate app/preview/splash.png
	@cd app && flutter test tool/splash_preview.dart
	@printf "wrote app/preview/splash.png\n"

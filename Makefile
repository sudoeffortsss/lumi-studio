# Lumi Studio - one command that answers "did you verify it?"
#
# Why this file exists (2026-09-15):
#   This repo had three test files and no way to run them as one gate.
#   test/splash_preview_test.dart stopped compiling at 590444d (2026-05-24) and
#   stayed red for 114 days, because nothing ever ran it. See FINDINGS F9.
#
#   A check that is never observed to fail is decoration. Every gate below was
#   deliberately broken once and observed to fail before being committed.

.PHONY: help check analyze test static check-api baseline preview lint-debt

help:  ## show this list
	@printf "\n  \033[1mmake <target>\033[0m\n\n"
	@grep -E '^[a-z][a-z-]*:.*?##' $(MAKEFILE_LIST) \
		| sed 's/:.*##/|/' \
		| awk -F'|' '{printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'
	@printf "\n  \033[2mRun one repository check on its own:\033[0m\n"
	@printf "  \033[2m  python3 tools/checks/repo_checks.py [assets|fonts|i18n|migrations|secrets|deploy]\033[0m\n\n"

check: static analyze test  ## the gate. run this before saying you verified something
	@printf "\n\033[32mOK\033[0m  all wired gates passed\n"
	@printf "\033[33m!\033[0m   api/ has 5,073 lines of Python and \033[1mzero tests\033[0m.\n"
	@printf "    The two money-path invariants (FINDINGS F4, F7) are uncovered.\n"
	@printf "    'make check' cannot see a regression in either. Wire pytest to close this.\n\n"

static:  ## repository checks, one per class of defect already shipped here
	@printf "\033[1m--- repository checks ---\033[0m\n"
	@python3 tools/checks/repo_checks.py all

# --no-fatal-infos, not because infos do not matter, but so that a green light
# means something precise: zero errors and zero warnings. Infos here are mostly
# style (null-aware syntax, underscore count) and would train everyone to ignore
# a permanently red gate, which is F9 in another costume. The infos that are NOT
# style are surfaced by `make lint-debt`, which is where they stay visible.
analyze:  ## flutter analyze. fatal on errors and warnings, infos go to lint-debt
	@printf "\n\033[1m--- flutter analyze ---\033[0m\n"
	@flutter analyze --no-fatal-infos

test:  ## flutter test
	@printf "\n\033[1m--- flutter test ---\033[0m\n"
	@flutter test

# Not part of `check` yet, and it fails on purpose until pytest exists.
# It used to be inside `check`, which made the whole gate permanently red; a gate
# that is always red gets ignored within two weeks, which is F9 wearing a different
# hat. `check` now reports the gap in words every single run instead of blocking on
# it, so the hole stays visible without training anyone to skip the light.
check-api:  ## backend tests. FAILS ON PURPOSE until pytest is wired
	@printf "\n\033[1m--- api tests ---\033[0m\n"
	@printf "\033[31mNOT WIRED\033[0m  api/ is 5,073 lines of Python with 0 tests.\n"
	@printf "          First test to write: the same client_request_id posted twice\n"
	@printf "          debits once (FINDINGS F7). Production has 784 such keys and\n"
	@printf "          zero duplicates, and nothing in this repo proves it stays that way.\n"
	@exit 1

baseline:  ## what every gate reports today, without failing
	@-python3 tools/checks/repo_checks.py all
	@-flutter analyze 2>&1 | tail -3
	@-flutter test 2>&1 | tail -3

lint-debt:  ## infos analyze does not fail on, with the ones that are real bugs marked
	@printf "\n\033[1m--- analyzer infos, not gating ---\033[0m\n"
	@flutter analyze 2>&1 | grep "info •" | sed 's/.*• //' | sort | uniq -c | sort -rn || true
	@printf "\n\033[33m!\033[0m   use_build_context_synchronously is \033[1mnot a style rule\033[0m.\n"
	@printf "    Each one is a BuildContext used after an async gap, which crashes if\n"
	@printf "    the widget was disposed while the await was in flight. Those are real\n"
	@printf "    and unfixed. The rest of this list is formatting.\n\n"

# Screenshot tool, NOT part of `check`. It lives in tools/ui_preview/ because it
# asserts nothing, so it gets no vote on whether the build is green. It runs through
# the test runner only because it needs a WidgetTester. Output is gitignored.
preview:  ## regenerate preview/splash.png
	@flutter test tools/ui_preview/splash_preview.dart
	@printf "wrote preview/splash.png\n"

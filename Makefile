# Lumi Studio - one command that answers "did you verify it?"
#
# Why this file exists (2026-09-15):
#   This repo had 3 test files and zero ways to run them as one gate.
#   test/splash_preview_test.dart stopped compiling at 590444d (2026-05-24)
#   when SplashScreen gained a required `bootstrap` param, and it stayed red
#   for 114 days because nothing ever ran it.
#
#   A check that is never observed to fail is decoration.

.PHONY: check analyze test check-api baseline preview

check: analyze test check-api
	@echo ""
	@echo "OK  all gates passed"

analyze:
	@echo "--- flutter analyze ---"
	flutter analyze

test:
	@echo "--- flutter test ---"
	flutter test

# Deliberately fails until pytest is wired (step 2).
# Rationale: `make check` must not report success while 5,073 lines of
# Python carry zero tests. A green light over an unverified half is worse
# than a red light, because it gets believed.
check-api:
	@echo "--- api checks ---"
	@echo "NOT WIRED. api/ is 5,073 lines of Python with 0 tests."
	@echo "This target fails on purpose so 'make check' cannot go green"
	@echo "while half the codebase is unverified. Wiring it is step 2."
	@exit 1

# Prints what each gate reports today, without failing the build.
baseline:
	-@flutter analyze 2>&1 | tail -3
	-@flutter test 2>&1 | tail -3

# Screenshot tool, NOT part of `check`. Lives in tools/ui_preview/
# because it asserts nothing, so it gets no vote on whether the build
# is green. It runs through the test runner only because it needs a
# WidgetTester to pump a frame. Output: preview/splash.png (gitignored).
preview:
	@echo "--- splash preview ---"
	flutter test tools/ui_preview/splash_preview.dart
	@echo "wrote preview/splash.png"

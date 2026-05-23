#!/usr/bin/env bash
#
# Sequential UI sweep across every distinct iPhone screen size.
# Boots one sim, runs flutter, waits for `q`, then shuts down and moves on.
# Ends on the real iPhone 13 (sim→device boundary triggers `flutter clean`
# per the project's known codesign-race workflow).
#
# Usage:
#   bash scripts/test_all_devices.sh                 # full sweep, 8 sims + 1 real device
#   bash scripts/test_all_devices.sh --skip-real     # skip the real iPhone 13
#   bash scripts/test_all_devices.sh --only "16 Pro" # filter by substring (sims only)
#   bash scripts/test_all_devices.sh --from "15 Pro" # start at first match, continue to end
#
# Covers 9 unique logical pt sizes:
#   375x667  SE / 8 home-button
#   375x812  mini + X/XS/11 Pro notch
#   390x844  iPhone 13/14 standard (covered by real device)
#   393x852  iPhone 14 Pro / 15 / 16 Dynamic Island
#   402x874  iPhone 16 Pro / 17 / 17 Pro
#   414x896  iPhone XR / 11 / XS Max / 11 Pro Max
#   428x926  iPhone 12/13 Pro Max / 14 Plus
#   430x932  iPhone 15 Plus / 15 Pro Max / 16 Plus
#   440x956  iPhone 16 Pro Max / 17 Pro Max
# Not covered: 420x912 (iPhone Air, iOS-26-only, blocked by MLKit);
#              414x736 (home-button Plus, ancient, ~1% share);
#              320x568 (SE 1 / iPhone 5, below iOS 15.5 deployment target).

set -u

DEVICES=(
  "iPhone SE (3rd generation)|375x667  SE 2/3, iPhone 8 — home-button 4.7"
  "iPhone 13 mini|375x812  mini line + iPhone X/XS/11 Pro — narrow notch"
  "iPhone 15 Pro|393x852  iPhone 14 Pro / 15 / 15 Pro / 16 — Dynamic Island standard"
  "iPhone 16 Pro|402x874  iPhone 16 Pro / 17 / 17 Pro — Dynamic Island 6.3"
  "iPhone 11|414x896  iPhone XR / 11 / XS Max / 11 Pro Max — older notch large"
  "iPhone 14 Plus|428x926  iPhone 12 Pro Max / 13 Pro Max / 14 Plus — older Plus"
  "iPhone 15 Pro Max|430x932  iPhone 15 Plus / 15 Pro Max / 16 Plus — current Plus"
  "iPhone 16 Pro Max|440x956  iPhone 16 Pro Max / 17 Pro Max — biggest screen"
)

REAL_DEVICE_NAME="My iPhone"
REAL_DEVICE_DESC="390x844  iPhone 13 — true touch + speed sanity check"

ONLY=""
FROM=""
SKIP_REAL=false
while [ $# -gt 0 ]; do
  case "$1" in
    --only)      ONLY="$2"; shift 2 ;;
    --from)      FROM="$2"; shift 2 ;;
    --skip-real) SKIP_REAL=true; shift ;;
    -h|--help)
      sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 1 ;;
  esac
done

section() {
  echo ""
  echo "=============================================================="
  echo "▶ $1"
  echo "  $2"
  echo "  press 'q' in flutter to advance; Ctrl-C aborts the whole sweep"
  echo "=============================================================="
}

run_sim() {
  local name="$1" desc="$2"
  section "$name" "$desc"
  xcrun simctl boot "$name" 2>/dev/null
  open -a Simulator
  flutter run -d "$name"
  xcrun simctl shutdown "$name" 2>/dev/null
}

run_real() {
  section "$REAL_DEVICE_NAME" "$REAL_DEVICE_DESC"
  echo "  switching sim→device — running flutter clean to avoid codesign race"
  flutter clean > /dev/null
  flutter pub get > /dev/null
  flutter run -d "$REAL_DEVICE_NAME"
}

started=false
for entry in "${DEVICES[@]}"; do
  name="${entry%%|*}"
  desc="${entry##*|}"
  if [ -n "$ONLY" ] && [[ "$name" != *"$ONLY"* ]]; then continue; fi
  if [ -n "$FROM" ] && [ "$started" = false ]; then
    if [[ "$name" == *"$FROM"* ]]; then started=true; else continue; fi
  fi
  run_sim "$name" "$desc"
done

if [ -z "$ONLY" ] && [ "$SKIP_REAL" = false ]; then
  run_real
fi

echo ""
echo "✓ sweep complete"

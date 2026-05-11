#!/bin/bash
# Re-sign nested frameworks that Flutter's native-assets pipeline
# brought in with ad-hoc signatures, then re-sign the .app outer so
# installd accepts the bundle on real devices.
#
# Why this exists:
#   Flutter 3.19+ introduced a "native assets" pipeline that
#   bypasses CocoaPods and Xcode's Embed Frameworks build phase.
#   Frameworks shipped through it (e.g. package:objective_c) land in
#   .app/Frameworks/ already signed ad-hoc (`Signature=adhoc`,
#   identifier `io.flutter.flutter.native-assets.*`). Xcode's regular
#   codesign step doesn't re-sign them with the dev-team identity, so
#   the .app outer ends up signed with a real cert while a nested
#   framework's interior is still ad-hoc. installd on iOS rejects
#   that as `0xe8008014` ("invalid signature").
#
#   `codesign --deep` won't fix this — Apple stopped letting it
#   descend into nested bundles in recent macOS releases. We have to
#   walk each .framework ourselves, re-sign with the same identity
#   Xcode used, then re-sign the .app outer (preserving entitlements
#   from the embedded provisioning profile so the install-time
#   application-identifier check passes).
#
# Wiring:
#   Added as the final Run Script Build Phase on the Runner target.
#   Runs AFTER Xcode's own codesign so we can safely re-sign without
#   conflicting with it. Idempotent: skips frameworks that are
#   already non-adhoc, and exits cleanly on simulator / no-codesign
#   builds.

set -eo pipefail

# Skip on simulator — no codesign needed there.
if [ "${PLATFORM_NAME}" != "iphoneos" ]; then
  echo "codesign_native_assets: skipping ($PLATFORM_NAME)"
  exit 0
fi

# Skip if user explicitly disabled codesign (e.g. CI building IPA-less).
if [ "${CODE_SIGNING_REQUIRED:-YES}" = "NO" ]; then
  echo "codesign_native_assets: skipping (CODE_SIGNING_REQUIRED=NO)"
  exit 0
fi

# EXPANDED_CODE_SIGN_IDENTITY is Xcode's resolved SHA hash for the
# identity that signed the .app outer. Using the same hash for
# nested frameworks keeps every signature inside the bundle homogeneous.
IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY}"
if [ -z "$IDENTITY" ]; then
  echo "codesign_native_assets: warning — no EXPANDED_CODE_SIGN_IDENTITY, skipping"
  exit 0
fi

APP="${BUILT_PRODUCTS_DIR}/${EXECUTABLE_NAME}.app"
if [ ! -d "$APP" ]; then
  echo "codesign_native_assets: warning — $APP not found, skipping"
  exit 0
fi

FRAMEWORKS_DIR="$APP/Frameworks"
if [ ! -d "$FRAMEWORKS_DIR" ]; then
  echo "codesign_native_assets: no Frameworks/ dir, nothing to do"
  exit 0
fi

# Walk each .framework — re-sign only the ones still ad-hoc.
# (Properly-signed pods stay untouched so this stays a no-op on the
# common path and only fires for the native-asset offenders.)
RESIGNED=0
for fw in "$FRAMEWORKS_DIR"/*.framework; do
  [ -e "$fw" ] || continue
  if codesign -dv "$fw" 2>&1 | grep -q "Signature=adhoc"; then
    name=$(basename "$fw")
    echo "codesign_native_assets: re-signing $name (was ad-hoc)"
    codesign --force --sign "$IDENTITY" "$fw"
    RESIGNED=$((RESIGNED + 1))
  fi
done

if [ "$RESIGNED" -eq 0 ]; then
  echo "codesign_native_assets: nothing to re-sign"
  exit 0
fi

# Touching nested frameworks invalidates the .app outer's CodeResources
# hashes — re-sign the outer with the same identity. Preserve the
# entitlements that the original (Xcode-driven) sign baked in, by
# pulling them out of the embedded provisioning profile (which is
# what installd checks against).
PROFILE="$APP/embedded.mobileprovision"
if [ ! -f "$PROFILE" ]; then
  echo "codesign_native_assets: ERROR — no embedded.mobileprovision; can't re-sign outer"
  exit 1
fi
ENT_TMP="$(mktemp -t codesign_native_assets).plist"
trap 'rm -f "$ENT_TMP"' EXIT
security cms -D -i "$PROFILE" \
  | /usr/libexec/PlistBuddy -x -c "Print :Entitlements" /dev/stdin \
  > "$ENT_TMP" 2>/dev/null \
  || /usr/libexec/PlistBuddy -x -c "Print :Entitlements" \
       <(security cms -D -i "$PROFILE") > "$ENT_TMP"

echo "codesign_native_assets: re-signing $APP outer with entitlements from provisioning profile"
codesign --force --sign "$IDENTITY" --entitlements "$ENT_TMP" "$APP"

echo "codesign_native_assets: re-signed $RESIGNED framework(s)"

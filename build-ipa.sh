#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if ! command -v xcodebuild >/dev/null; then
    echo "This requires macOS with Xcode and an iOS SDK." >&2; exit 1
fi
BUILD_DIR="$PWD/build"
ARGS=( -project v0idPlay.xcodeproj -scheme v0idPlay -configuration Debug -sdk iphoneos
       -destination 'generic/platform=iOS' -derivedDataPath "$BUILD_DIR/DerivedData" )
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
    ARGS+=( "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" -allowProvisioningUpdates )
else
    ARGS+=( CODE_SIGNING_ALLOWED=NO )
fi
xcodebuild "${ARGS[@]}" build
APP="$BUILD_DIR/DerivedData/Build/Products/Debug-iphoneos/v0idPlay.app"
test -x "$APP/v0idPlay"
mkdir -p "$BUILD_DIR"
STAGE="$(mktemp -d "$BUILD_DIR/ipa.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
mkdir "$STAGE/Payload"
ditto "$APP" "$STAGE/Payload/v0idPlay.app"
OUT="$BUILD_DIR/v0idPlay-0.3.0.ipa"
rm -f "$OUT"
(cd "$STAGE" && /usr/bin/zip -qry "$OUT" Payload)
echo "IPA: $OUT"
if [[ -z "${DEVELOPMENT_TEAM:-}" ]]; then
    echo "Unsigned; development-sign before installing. Verify memory entitlements after signing."
fi

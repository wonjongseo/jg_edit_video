#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${FRAME_UPLOAD_KEYSTORE:?Set the absolute path to your existing upload keystore}"
: "${FRAME_UPLOAD_STORE_PASSWORD:?Set the upload store password}"
: "${FRAME_UPLOAD_KEY_ALIAS:?Set the upload key alias}"
: "${FRAME_UPLOAD_KEY_PASSWORD:?Set the upload key password}"
: "${FRAME_VERSION_CODE:?Set the next unused Play version code}"
: "${FRAME_VERSION_NAME:?Set the release version name}"
test -f "$FRAME_UPLOAD_KEYSTORE"
if [[ -x ./gradlew ]]; then GRADLE=./gradlew; else GRADLE=gradle; fi
"$GRADLE" --no-daemon -PframeVersionCode="$FRAME_VERSION_CODE" -PframeVersionName="$FRAME_VERSION_NAME" :app:testDebugUnitTest :app:bundleRelease
AAB=app/build/outputs/bundle/release/app-release.aab
python3 scripts/verify_release_bundle.py "$AAB"
# jarsigner may return success for unsigned archives, so require an actual verified signature.
LANG=C LC_ALL=C jarsigner -verify "$AAB" | tee /dev/stderr | grep -q 'jar verified.'
printf 'Signed candidate: %s/%s\n' "$PWD" "$AAB"

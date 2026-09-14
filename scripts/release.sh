#!/usr/bin/env bash
# Max release — build, sign, notarize, appcast, publish. MUST run with the
# login keychain UNLOCKED (interactive Terminal on the mini, or after
# `security unlock-keychain`). Keychain-gated steps: Developer ID codesign,
# notarytool (max-notary profile), Sparkle EdDSA appcast key export.
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
cd "$(dirname "$0")/.."

VERSION="0.1.4"; BUILD="5"; TAG="v${VERSION}"
BIN=".build/artifacts/sparkle/Sparkle/bin"
WORK="/tmp/max-release-${VERSION}"

echo "== [1/7] Bump Info.plist -> ${VERSION} (build ${BUILD}) =="
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" Resources/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD}" Resources/Info.plist

echo "== [2/7] Fetch GlitchTip DSN from Secrets Manager =="
MAX_SENTRY_DSN="$(aws secretsmanager get-secret-value --secret-id flayr-observability/glitchtip-dsns --query SecretString --output text --region us-east-1 | python3 -c "import sys,json;print(json.load(sys.stdin)[\"max\"])")"
[ -n "$MAX_SENTRY_DSN" ] || { echo "ERROR: empty DSN"; exit 1; }

echo "== [3/7] Build + sign + notarize (keychain) =="
NOTARY_PROFILE=max-notary MAX_SENTRY_DSN="$MAX_SENTRY_DSN" ./scripts/build-app.sh

echo "== [4/7] Zip =="
rm -rf "$WORK"; mkdir -p "$WORK"
ditto -c -k --keepParent dist/Max.app "$WORK/Max-macos.zip"

echo "== [5/7] Appcast (export EdDSA key to dodge keychain hang) =="
trap "rm -f /tmp/max-ed-key" EXIT
"$BIN/generate_keys" -x /tmp/max-ed-key
"$BIN/generate_appcast" --ed-key-file /tmp/max-ed-key \
  --download-url-prefix "https://github.com/FlayrLabs/max/releases/download/${TAG}/" "$WORK/"
rm -f /tmp/max-ed-key

echo "== [6/7] Commit + push =="
git add Resources/Info.plist
git commit -m "Release ${VERSION}" || echo "(nothing to commit)"
git push origin HEAD

echo "== [7/7] GitHub release =="
gh release create "${TAG}" --repo FlayrLabs/max --title "Max ${VERSION}" \
  --notes "Opt-out crash reporting via self-hosted GlitchTip for official builds. Auto-updates from 0.1.2+ (arm64)." \
  "$WORK/Max-macos.zip" "$WORK/appcast.xml"

echo "OK Shipped Max ${VERSION} -> trymax.io serves it automatically."

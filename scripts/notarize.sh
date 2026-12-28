#!/bin/bash
# Explicit distribution workflow. Running this script submits a signed copy to Apple.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--help" ]]; then
    echo 'Usage: DEVELOPER_ID_APPLICATION="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE="keychain-profile" ./scripts/notarize.sh --submit'
    echo 'Requires a valid Developer ID Application signing identity and existing notarytool Keychain profile.'
    exit 0
fi
if [[ "${1:-}" != "--submit" ]]; then
    echo "Pass --submit explicitly to sign and upload a release copy to Apple." >&2
    exit 2
fi
: "${DEVELOPER_ID_APPLICATION:?Set the Developer ID Application certificate identity}"
: "${NOTARY_PROFILE:?Set the existing notarytool Keychain profile name}"
if ! identities="$(security find-identity -v -p codesigning)" ||
   [[ "$DEVELOPER_ID_APPLICATION" != "Developer ID Application: "* ||
      "$identities" != *"\"$DEVELOPER_ID_APPLICATION\""* ]]; then
    echo "The requested Developer ID Application identity is unavailable in this Mac's Keychain." >&2
    exit 2
fi
mkdir -p "$PWD/dist"
if [[ -L "$PWD/dist" ]]; then
    echo "Refusing a release directory outside the workspace." >&2
    exit 2
fi
release="$(mktemp -d "$PWD/dist/notarized-XXXXXX")"
app="$release/Blueprint.app"
./scripts/build.sh --release-directory "$release"
codesign --verify --deep --strict "$app"
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$app/Contents/Resources/blueprint-engine"
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$app/Contents/Resources/blueprint-build-install"
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$app"
codesign --verify --deep --strict "$app"
archive="$release/Blueprint.zip"
ditto -c -k --keepParent "$app" "$archive"
xcrun notarytool submit "$archive" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$release/notary-result.json"
python3 - "$release/notary-result.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    result = json.load(f)
if result.get("status") != "Accepted":
    raise SystemExit("Notarization was not accepted; inspect notary-result.json")
PY
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"
ditto -c -k --keepParent "$app" "$release/Blueprint-notarized.zip"
echo "$release/Blueprint-notarized.zip"

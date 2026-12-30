#!/bin/bash
# Package a verified native Blueprint build as a drag-to-Applications disk image.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -ne 2 || ! "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Usage: $0 v<major>.<minor>.<patch> <output-directory>" >&2
    exit 2
fi

version="${1#v}"
architecture="$(uname -m)"
case "$architecture" in
    arm64|x86_64) ;;
    *) echo "Unsupported macOS architecture: $architecture" >&2; exit 1 ;;
esac

source_app="$PWD/dist/Blueprint.app"
[[ -d "$source_app" && ! -L "$source_app" ]] || { echo "Build Blueprint first with ./scripts/build.sh." >&2; exit 1; }

mkdir -p "$2"
output_directory="$(cd "$2" && pwd -P)"
filename="Blueprint-$version-$architecture.dmg"
output="$output_directory/$filename"
[[ ! -e "$output" && ! -L "$output" ]] || { echo "Disk image already exists: $output" >&2; exit 1; }

staging="$(mktemp -d "${TMPDIR:-/tmp}/blueprint-dmg.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
mkdir "$staging/contents"
app="$staging/contents/Blueprint.app"
/usr/bin/lockf -k -t 30 "$PWD/dist/.blueprint-publish.lock" /usr/bin/ditto "$source_app" "$app"

codesign --verify --deep --strict "$app"
actual_version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
identifier="$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
[[ "$identifier" == local.blueprint.desktop ]] || { echo "Unexpected app identifier: $identifier" >&2; exit 1; }
[[ "$actual_version" == "$version" ]] || { echo "Tag version $version does not match app version $actual_version." >&2; exit 1; }
for executable in Contents/MacOS/Blueprint Contents/Resources/blueprint-engine Contents/Resources/blueprint-build-install; do
    lipo "$app/$executable" -verify_arch "$architecture"
done
ln -s /Applications "$staging/contents/Applications"

hdiutil create -volname Blueprint -srcfolder "$staging/contents" -format UDZO "$staging/$filename"
hdiutil verify "$staging/$filename"
mv "$staging/$filename" "$output"
echo "Packaged $output"

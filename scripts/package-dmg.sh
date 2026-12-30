#!/bin/bash
# Package a verified native Blueprint build as a disk image, with a ZIP fallback.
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
basename="Blueprint-$version-$architecture"
for extension in dmg zip; do
    output="$output_directory/$basename.$extension"
    [[ ! -e "$output" && ! -L "$output" ]] || { echo "Release package already exists: $output" >&2; exit 1; }
done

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

# Hosted macOS runners can briefly hold a newly created image open. Retry only
# the transient resource errors, keeping other packaging failures fatal.
retry_hdiutil() {
    local attempt details status
    for attempt in 1 2 3 4 5; do
        if details="$(hdiutil "$@" 2>&1)"; then
            printf '%s\n' "$details"
            return 0
        else
            status=$?
        fi
        printf '%s\n' "$details" >&2
        if [[ "$details" != *"Resource busy"* && "$details" != *"Resource temporarily unavailable"* ]]; then
            return "$status"
        fi
        if [[ "$attempt" == 5 ]]; then return 75; fi
        sleep "$((attempt * 5))"
    done
}

image="$staging/$basename.dmg"
if retry_hdiutil create -ov -volname Blueprint -srcfolder "$staging/contents" -fs HFS+ -format UDZO "$image" &&
   retry_hdiutil verify "$image"; then
    mv "$image" "$output_directory/$basename.dmg"
    echo "Packaged $output_directory/$basename.dmg"
else
    status=$?
    [[ "$status" == 75 ]] || exit "$status"
    echo "Disk image resources remain busy; packaging the verified app as a ZIP instead." >&2
    archive="$staging/$basename.zip"
    /usr/bin/ditto -c -k --keepParent "$app" "$archive"
    mkdir "$staging/extracted"
    /usr/bin/ditto -x -k "$archive" "$staging/extracted"
    codesign --verify --deep --strict "$staging/extracted/Blueprint.app"
    mv "$archive" "$output_directory/$basename.zip"
    echo "Packaged $output_directory/$basename.zip"
fi

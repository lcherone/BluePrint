#!/bin/bash
# Install the verified local build only after the running app has quit.
set -euo pipefail
script_path="$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")"
cd "$(dirname "$script_path")/.."

if [[ "${1:-}" == "--help" ]]; then
    echo 'Usage: ./scripts/install.sh [--source /absolute/dist/Blueprint.app] [path/to/Blueprint.app]'
    echo 'Installs the current verified dist/Blueprint.app (default /Applications/Blueprint.app). Quit Blueprint first.'
    exit 0
fi
source_app="$PWD/dist/Blueprint.app"
if [[ "${1:-}" == --source ]]; then
    [[ $# -ge 2 && "$2" == /*/Blueprint.app ]] || { echo 'An absolute Blueprint.app source path is required.' >&2; exit 2; }
    source_app="$2"
    shift 2
fi
if [[ $# -gt 1 ]]; then
    echo 'Specify at most one destination application path.' >&2
    exit 2
fi

source_parent="$(cd "$(dirname "$source_app")" && pwd -P)"
source_app="$source_parent/$(basename "$source_app")"
[[ -d "$source_app" && ! -L "$source_app" ]] || { echo 'The source bundle is unavailable.' >&2; exit 2; }
requested="${1:-/Applications/Blueprint.app}"
if [[ "$requested" != *.app || ! -d "$(dirname "$requested")" ]]; then
    echo 'Choose an application bundle path in an existing directory.' >&2
    exit 2
fi
parent="$(cd "$(dirname "$requested")" && pwd -P)"
destination="$parent/$(basename "$requested")"
if [[ "$destination" == "$source_app" || -L "$destination" || ( -e "$destination" && ! -d "$destination" ) ]]; then
    echo "Refusing to replace an unexpected application destination: $destination" >&2
    exit 2
fi

# Serialize installation transactions from this checkout. The publication lock
# below is shorter and only covers copying the verified build output.
if [[ "${BLUEPRINT_INSTALL_LOCKED_DESTINATION:-}" != "$destination" ]]; then
    exec /usr/bin/lockf -k -t 30 "$source_parent/.blueprint-install.lock" \
        env BLUEPRINT_INSTALL_LOCKED_DESTINATION="$destination" /bin/bash "$script_path" --source "$source_app" "$destination"
fi

# Use the build's publication lock to take a stable copy of the signed output.
staging="$(mktemp -d "$parent/.blueprint-install.XXXXXX")"
app="$staging/Blueprint.app"
publisher="$staging/blueprint-build-install"
preserve_staging=false
cleanup() {
    if [[ "$preserve_staging" == true && -d "$app" ]]; then
        echo "Recovery bundle retained at $app"
    else
        rm -rf -- "$staging"
    fi
}
trap cleanup EXIT

/usr/bin/lockf -k -t 30 "$source_parent/.blueprint-publish.lock" ditto "$source_app" "$app"
if [[ -n "${BLUEPRINT_INSTALL_EXPECTED_CDHASH:-}" ]]; then
    actual_hash="$(/usr/bin/codesign -d --verbose=4 "$app" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p')"
    [[ "$actual_hash" == "$BLUEPRINT_INSTALL_EXPECTED_CDHASH" ]] || { echo 'The reviewed update changed. Check for the update again.' >&2; exit 1; }
fi
codesign --verify --deep --strict "$app"
identifier="$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
[[ "$identifier" == "local.blueprint.desktop" ]] || { echo "Unexpected bundle identifier: $identifier" >&2; exit 1; }
lipo "$app/Contents/MacOS/Blueprint" -verify_arch "$(uname -m)"
lipo "$app/Contents/Resources/blueprint-engine" -verify_arch "$(uname -m)"

publication=new
if [[ -d "$destination" ]]; then
    existing_id="$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist")"
    [[ "$existing_id" == "$identifier" ]] || { echo 'The destination belongs to another application.' >&2; exit 1; }
    publication=replace
fi
cp "$app/Contents/Resources/blueprint-build-install" "$publisher"

# Match the executable vnode rather than a process's potentially aliased argv path.
require_idle_bundle() {
    local executable="$1/Contents/MacOS/Blueprint"
    local diagnostics status
    [[ -f "$executable" ]] || return 0
    if diagnostics="$(/usr/sbin/lsof -t -a -d txt -- "$executable" 2>&1 >/dev/null)"; then
        echo 'Blueprint is running. Wait for development to finish, quit the app, and run the installer again.' >&2
        return 75
    else
        status=$?
    fi
    if [[ "$status" == 1 && -z "$diagnostics" ]]; then
        return 0
    fi
    if [[ -n "$diagnostics" ]]; then
        printf '%s\n' "$diagnostics" >&2
    fi
    echo "Cannot verify that Blueprint is idle at $executable (lsof status $status). Resolve the inspection error and retry." >&2
    return 1
}
require_idle_bundle "$destination"
require_idle_bundle "$source_app"

preserve_staging=true
"$publisher" --publish-bundle "$publication" "$app" "$destination"
if ! codesign --verify --deep --strict "$destination"; then
    if [[ "$publication" == replace ]]; then
        "$publisher" --publish-bundle replace "$app" "$destination"
    else
        "$publisher" --publish-bundle new "$destination" "$app"
    fi
    preserve_staging=false
    exit 1
fi

if [[ "$publication" == replace ]]; then
    # Keep rollback on the same volume so interruption cannot split the copy.
    rm -f -- "$publisher"
    echo "Previous application retained at $app"
    trap - EXIT
fi
version="$(plutil -extract CFBundleShortVersionString raw "$destination/Contents/Info.plist")"
build="$(plutil -extract CFBundleVersion raw "$destination/Contents/Info.plist")"
echo "Installed Blueprint $version build $build at $destination"
if build_date="$(plutil -extract BlueprintBuildDate raw "$destination/Contents/Info.plist" 2>/dev/null)"; then
    echo "Built $build_date"
fi

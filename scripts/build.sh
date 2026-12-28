#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:$PATH"

dist="$PWD/dist"
release_directory=""
if [[ $# -ne 0 ]]; then
    if [[ $# -ne 2 || "$1" != "--release-directory" ]]; then
        echo "Usage: $0 [--release-directory <prepared dist/notarized-XXXXXX directory>]" >&2
        exit 2
    fi
    release_directory="$2"
    # Notarization prepares a fresh directory inside this workspace. Never
    # publish into an arbitrary path or replace an existing release bundle.
    if [[ "$(dirname "$release_directory")" != "$dist" ||
          "$(basename "$release_directory")" != notarized-?????? ||
          -L "$dist" ||
          ! -d "$release_directory" || -L "$release_directory" ||
          -e "$release_directory/Blueprint.app" || -L "$release_directory/Blueprint.app" ]]; then
        echo "Release directory must be a fresh dist/notarized-XXXXXX directory in this workspace." >&2
        exit 2
    fi
fi

# A source build may run while the installed application is active, but the
# development bundle itself must remain stable when it is being executed.
if [[ -z "$release_directory" && -f "$dist/Blueprint.app/Contents/MacOS/Blueprint" ]] &&
    /usr/sbin/lsof -t -a -d txt -- "$dist/Blueprint.app/Contents/MacOS/Blueprint" >/dev/null 2>&1; then
    echo 'The development bundle dist/Blueprint.app is running. Quit that copy before rebuilding.' >&2
    exit 1
fi

architecture="$(uname -m)"
case "$architecture" in
    arm64) rust_target="aarch64-apple-darwin" ;;
    x86_64) rust_target="x86_64-apple-darwin" ;;
    *) echo "Unsupported macOS build architecture: $architecture" >&2; exit 1 ;;
esac
target_dir="$PWD/engine/target"
# Explicit output and host target prevent ambient Cargo settings from leaving
# an older helper at the default path while compiling a different executable.
cargo build --manifest-path engine/Cargo.toml --release --locked \
    --target "$rust_target" --target-dir "$target_dir"

# Compile each build into its own fresh staged bundle. Only the compiler module
# cache is shared, so removed resources cannot survive a subsequent build.
cache="$PWD/.build/blueprint-cache"
mkdir -p "$cache/modules" "$dist"
staging="$(mktemp -d "$dist/.blueprint-build.XXXXXX")"
app="$staging/Blueprint.app"
destination="$dist/Blueprint.app"
previous="$staging/previous.app"
published=false
verified=false

cleanup() {
    # If publication could not restore the old verified bundle, retain its
    # staging directory for recovery rather than deleting the last good copy.
    if [[ "$published" != true && -e "$previous" ]]; then
        echo "Previous bundle preserved at $previous" >&2
        return
    fi
    if [[ "$published" != true && "$verified" == true && -d "$app" ]]; then
        echo "Verified candidate retained at $app" >&2
        return
    fi
    rm -rf -- "$staging"
}
trap cleanup EXIT

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Skills"
export CLANG_MODULE_CACHE_PATH="$cache/modules"
swiftc -O -whole-module-optimization -parse-as-library -swift-version 5 -module-name Blueprint \
    -target "$architecture-apple-macosx15.0" -module-cache-path "$cache/modules" \
    Sources/Blueprint/*.swift -o "$app/Contents/MacOS/Blueprint"
swiftc -O -parse-as-library -swift-version 5 -D BLUEPRINT_INSTALL_HELPER \
    -target "$architecture-apple-macosx15.0" -module-cache-path "$cache/modules" \
    Sources/Blueprint/BuildAndInstall.swift scripts/build-install-main.swift \
    -o "$app/Contents/Resources/blueprint-build-install"
helper="$target_dir/$rust_target/release/blueprint-engine"
cp "$helper" "$app/Contents/Resources/blueprint-engine"
cp Resources/Blueprint.icns "$app/Contents/Resources/Blueprint.icns"
cp Resources/BlueprintMark.png "$app/Contents/Resources/BlueprintMark.png"
cp Resources/ProductImprovement.md "$app/Contents/Resources/ProductImprovement.md"
cp scripts/install.sh scripts/restart-update.sh "$app/Contents/Resources/"
cp -R Resources/Skills/. "$app/Contents/Resources/Skills/"
# Check the actual copied inputs before signing, including any current resource
# changes made while a build was in progress.
cmp "$helper" "$app/Contents/Resources/blueprint-engine"
cmp Resources/Blueprint.icns "$app/Contents/Resources/Blueprint.icns"
cmp Resources/BlueprintMark.png "$app/Contents/Resources/BlueprintMark.png"
cmp Resources/ProductImprovement.md "$app/Contents/Resources/ProductImprovement.md"
cmp scripts/install.sh "$app/Contents/Resources/install.sh"
cmp scripts/restart-update.sh "$app/Contents/Resources/restart-update.sh"
diff -qr Resources/Skills "$app/Contents/Resources/Skills"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Blueprint</string>
<key>CFBundleDisplayName</key><string>Blueprint</string>
<key>CFBundleIdentifier</key><string>local.blueprint.desktop</string>
<key>CFBundleIconFile</key><string>Blueprint.icns</string>
<key>CFBundleExecutable</key><string>Blueprint</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.5.5</string>
<key>CFBundleVersion</key><string>10</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

plutil -insert BlueprintBuildDate -string "$(date -u +'%Y-%m-%d %H:%M:%S UTC')" "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
lipo "$app/Contents/MacOS/Blueprint" -verify_arch "$architecture"
lipo "$app/Contents/Resources/blueprint-engine" -verify_arch "$architecture"
lipo "$app/Contents/Resources/blueprint-build-install" -verify_arch "$architecture"
codesign --force --sign - "$app/Contents/Resources/blueprint-engine"
codesign --force --sign - "$app/Contents/Resources/blueprint-build-install"
codesign --force --sign - "$app"
codesign --verify --strict "$app/Contents/Resources/blueprint-engine"
codesign --verify --strict "$app/Contents/Resources/blueprint-build-install"
codesign --verify --deep --strict "$app"
verified=true

# A distribution build owns its destination from the outset. Do not publish
# to the shared development bundle and then risk copying another build.
if [[ -n "$release_directory" ]]; then
    destination="$release_directory/Blueprint.app"
    if [[ -L "$dist" || ! -d "$release_directory" || -L "$release_directory" ||
          -e "$destination" || -L "$destination" ]]; then
        echo "Release destination changed during the build: $destination" >&2
        exit 1
    fi
    mv "$app" "$destination"
    published=true
    echo "$destination"
    exit 0
fi

# Keep publication separate from compilation and signing. A short exclusive
# lock prevents simultaneous builds nesting one bundle inside another.
/usr/bin/lockf -k -t 30 "$dist/.blueprint-publish.lock" /bin/bash -c '
    set -euo pipefail
    staged="$1"; destination="$2"; previous="$3"
    if [[ -L "$destination" || ( -e "$destination" && ! -d "$destination" ) ]]; then
        echo "Refusing to replace an unexpected destination: $destination" >&2
        exit 1
    fi
    if [[ -f "$destination/Contents/MacOS/Blueprint" ]] &&
        /usr/sbin/lsof -t -a -d txt -- "$destination/Contents/MacOS/Blueprint" >/dev/null 2>&1; then
        echo "The development bundle became active during the build. Quit it before publishing a replacement." >&2
        exit 1
    fi
    restore_previous() {
        if [[ -d "$previous" && ! -e "$destination" && ! -L "$destination" ]]; then
            mv "$previous" "$destination" || echo "Previous bundle remains at $previous" >&2
        fi
    }
    trap restore_previous EXIT
    if [[ -d "$destination" ]]; then mv "$destination" "$previous"; fi
    mv "$staged" "$destination"
    trap - EXIT
' publish "$app" "$destination" "$previous"

published=true
echo "$destination"

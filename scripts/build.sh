#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:$PATH"

dist="$PWD/dist"
release_directory=""
source_fingerprint=""
if [[ $# -eq 0 ]]; then
    exec python3 -I scripts/build-snapshot.py "$PWD"
elif [[ $# -eq 4 && "$1" == "--snapshot-worker" ]]; then
    app="$2"
    build_directory="$3"
    source_fingerprint="$4"
elif [[ $# -eq 2 && "$1" == "--release-directory" ]]; then
    release_directory="$2"
    # Notarization prepares a fresh directory inside this workspace.
    if [[ "$(dirname "$release_directory")" != "$dist" ||
          "$(basename "$release_directory")" != notarized-?????? ||
          -L "$dist" || ! -d "$release_directory" || -L "$release_directory" ||
          -e "$release_directory/Blueprint.app" || -L "$release_directory/Blueprint.app" ]]; then
        echo "Release directory must be a fresh dist/notarized-XXXXXX directory in this workspace." >&2
        exit 2
    fi
    build_directory="$PWD/.build/blueprint-cache"
    staging="$(mktemp -d "$dist/.blueprint-build.XXXXXX")"
    trap 'rm -rf -- "$staging"' EXIT
    app="$staging/Blueprint.app"
else
    echo "Usage: $0 [--release-directory <prepared dist/notarized-XXXXXX directory>]" >&2
    exit 2
fi

architecture="$(uname -m)"
case "$architecture" in
    arm64) rust_target="aarch64-apple-darwin" ;;
    x86_64) rust_target="x86_64-apple-darwin" ;;
    *) echo "Unsupported macOS build architecture: $architecture" >&2; exit 1 ;;
esac
if [[ -n "$release_directory" ]]; then
    target_dir="$PWD/engine/target"
else
    target_dir="$build_directory/target"
fi
# Explicit output and host target prevent ambient Cargo settings from leaving
# an older helper at the default path while compiling a different executable.
cargo build --manifest-path engine/Cargo.toml --release --locked \
    --target "$rust_target" --target-dir "$target_dir"

mkdir -p "$build_directory/modules" "$app/Contents/MacOS" "$app/Contents/Resources/Skills"
export CLANG_MODULE_CACHE_PATH="$build_directory/modules"
swiftc -O -whole-module-optimization -parse-as-library -swift-version 5 -module-name Blueprint \
    -target "$architecture-apple-macosx15.0" -module-cache-path "$build_directory/modules" \
    Sources/Blueprint/*.swift -o "$app/Contents/MacOS/Blueprint"
swiftc -O -parse-as-library -swift-version 5 -D BLUEPRINT_INSTALL_HELPER \
    -target "$architecture-apple-macosx15.0" -module-cache-path "$build_directory/modules" \
    Sources/Blueprint/BuildAndInstall.swift scripts/build-install-main.swift \
    -o "$app/Contents/Resources/blueprint-build-install"
helper="$target_dir/$rust_target/release/blueprint-engine"
cp "$helper" "$app/Contents/Resources/blueprint-engine"
cp Resources/Blueprint.icns "$app/Contents/Resources/Blueprint.icns"
cp Resources/BlueprintMark.png "$app/Contents/Resources/BlueprintMark.png"
cp Resources/ProductImprovement.md "$app/Contents/Resources/ProductImprovement.md"
cp scripts/install.sh scripts/restart-update.sh "$app/Contents/Resources/"
cp -R Resources/Skills/. "$app/Contents/Resources/Skills/"
# Check the bundled copies before signing.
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
<key>CFBundleShortVersionString</key><string>0.5.10</string>
<key>CFBundleVersion</key><string>16</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

plutil -insert BlueprintBuildDate -string "$(date -u +'%Y-%m-%d %H:%M:%S UTC')" "$app/Contents/Info.plist"
if [[ -n "$source_fingerprint" ]]; then
    plutil -insert BlueprintSourceFingerprint -string "$source_fingerprint" "$app/Contents/Info.plist"
fi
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

# The release flow retains its private, previously empty destination.
if [[ -n "$release_directory" ]]; then
    destination="$release_directory/Blueprint.app"
    if [[ -L "$dist" || ! -d "$release_directory" || -L "$release_directory" ||
          -e "$destination" || -L "$destination" ]]; then
        echo "Release destination changed during the build: $destination" >&2
        exit 1
    fi
    mv "$app" "$destination"
    echo "$destination"
fi

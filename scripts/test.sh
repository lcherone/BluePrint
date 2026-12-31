#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:$PATH"

usage() {
    cat <<'EOF'
Usage: ./scripts/test.sh [suite ...]
  all (default)    Run the complete regression suite
  cache            Swift compiler cache integrity
  rust             Rust filesystem and artifact boundary tests
  transport        Mocked Rust relay and callback transport
  model            Swift model, persistence and prompt checks
  relay            Swift relay responsiveness
  view             Swift native view and Markdown checks
  inspector        Pure inspector and image/capture checks
  build-install    Build & Install target and disposable installation checks
  temporary-storage Project scratch allocation and safe cleanup checks
  workspace        Full Workspace lifecycle and integration checks
  workspace-build-install, workspace-queue, workspace-recommendations,
  workspace-proposals, workspace-delivery, workspace-recovery, workspace-activity,
  workspace-workbook, workspace-product-test, workspace-routine-duration
                   Focused existing Workspace scenarios
  webkit           Native rendering and network isolation (--webkit-only alias)
  --help           Show available suites
EOF
}

if [[ $# -eq 0 || ( $# -eq 1 && "$1" == all ) ]]; then
    set -- cache rust transport model relay view inspector build-install temporary-storage workspace workspace-workbook workspace-product-test webkit
fi
for suite in "$@"; do
    case "$suite" in
        cache|rust|transport|model|relay|view|inspector|build-install|temporary-storage|workspace|workspace-build-install|workspace-queue|workspace-recommendations|workspace-proposals|workspace-delivery|workspace-recovery|workspace-activity|workspace-workbook|workspace-product-test|workspace-routine-duration|webkit|--webkit-only) ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

architecture="$(uname -m)"
case "$architecture" in
    arm64) rust_target="aarch64-apple-darwin" ;;
    x86_64) rust_target="x86_64-apple-darwin" ;;
    *) echo "Unsupported macOS test architecture" >&2; exit 1 ;;
esac
checkdir="$(mktemp -d)"
trap 'rm -rf "$checkdir"' EXIT
cache="$PWD/.build/blueprint-cache"
mkdir -p "$cache/modules"
export CLANG_MODULE_CACHE_PATH="$cache/modules"
swift_target="$architecture-apple-macosx15.0"
helper="$PWD/engine/target/$rust_target/debug/blueprint-engine"
helper_ready=false

# Reuse compile outputs across test invocations; each test receives an isolated executable copy.
compile_fixture() {
    local name="$1"
    shift
    python3 scripts/test-compile.py --cache "$cache/tests/$name" --modules "$cache/modules" \
        --output "$checkdir/$name" --target "$swift_target" "$@"
}

ensure_helper() {
    if [[ "$helper_ready" == false ]]; then
        cargo build --manifest-path engine/Cargo.toml --locked --target "$rust_target" --target-dir "$PWD/engine/target"
        helper_ready=true
    fi
}

compile_inspector() {
    if [[ ! -x "$checkdir/inspector-checks" ]]; then
        compile_fixture inspector-checks --library Sources/Blueprint/{Models,ProductTesting,MarkdownBlocks,TeamPrompt,Protocol,DesignPreview,DesignSelection,BuildActivity,BuildAndInstall,FormDesign,CaptureAnnotation}.swift Tests/BlueprintInspectorTests/main.swift
    fi
}

run_suite() {
    local suite="$1" start=$SECONDS
    echo "Running $suite checks…"
    case "$suite" in
        cache)
            python3 Tests/BlueprintCompilerCacheTests/main.py "$swift_target" "$cache/modules" ;;
        rust)
            cargo test --manifest-path engine/Cargo.toml --locked --target "$rust_target" --target-dir "$PWD/engine/target" ;;
        transport)
            ensure_helper
            BLUEPRINT_TEST_HELPER="$helper" python3 scripts/test-relay.py ;;
        model)
            compile_fixture persistence-checks Sources/Blueprint/{Models,ProductTesting,MarkdownBlocks,TeamPrompt,BuildAndInstall}.swift Tests/BlueprintTests/main.swift
            mkdir -p "$checkdir/Skills"
            cp -R Resources/Skills/. "$checkdir/Skills/"
            cp Resources/ProductImprovement.md "$checkdir/ProductImprovement.md"
            cp Tests/BlueprintTests/PreviousProductImprovement.md "$checkdir/PreviousProductImprovement.md"
            cp Tests/BlueprintTests/PreviousProductImprovementV02.md "$checkdir/PreviousProductImprovementV02.md"
            cp Tests/BlueprintTests/PreviousProductImprovementV03.md "$checkdir/PreviousProductImprovementV03.md"
            "$checkdir/persistence-checks" ;;
        relay)
            compile_fixture relay-responsiveness --library Sources/Blueprint/{Models,ProductTesting,MarkdownBlocks,TeamPrompt,Protocol,BuildAndInstall}.swift Tests/BlueprintRelayTests/main.swift
            "$checkdir/relay-responsiveness" ;;
        view)
            compile_fixture view-checks --library Sources/Blueprint/{FormDesign,MarkdownBlocks}.swift Tests/BlueprintViewTests/main.swift
            "$checkdir/view-checks" ;;
        inspector)
            compile_inspector
            "$checkdir/inspector-checks" --pure ;;
        build-install)
            compile_fixture build-install-checks --library --define BLUEPRINT_INSTALL_HELPER Sources/Blueprint/BuildAndInstall.swift Tests/BlueprintBuildInstallTests/main.swift
            "$checkdir/build-install-checks" "$PWD" ;;
        temporary-storage)
            compile_fixture temporary-storage-checks --define BLUEPRINT_TEMPORARY_STORAGE_TEST Sources/Blueprint/TemporaryStorage.swift Tests/BlueprintTemporaryStorageTests/main.swift
            BLUEPRINT_TEST_SCRATCH_ROOT="$(cd "$checkdir" && pwd -P)/storage-scratch" "$checkdir/temporary-storage-checks" ;;
        workspace)
            ensure_helper
            compile_fixture workspace-checks --library Sources/Blueprint/{Models,ProductTesting,MarkdownBlocks,TeamPrompt,Protocol,BuildActivity,BuildAndInstall,TemporaryStorage,Workspace}.swift Tests/BlueprintWorkspaceTests/main.swift
            "$checkdir/workspace-checks" "$helper" "$PWD/Tests/BlueprintWorkspaceTests/mock_codex.py" ;;
        workspace-build-install|workspace-queue|workspace-recommendations|workspace-proposals|workspace-delivery|workspace-recovery|workspace-activity|workspace-workbook|workspace-product-test|workspace-routine-duration)
            ensure_helper
            if [[ ! -x "$checkdir/workspace-focused-checks" ]]; then
                compile_fixture workspace-focused-checks --library --define BLUEPRINT_WORKSPACE_FOCUSED Sources/Blueprint/{Models,ProductTesting,MarkdownBlocks,TeamPrompt,Protocol,BuildActivity,BuildAndInstall,TemporaryStorage,Workspace}.swift Tests/BlueprintWorkspaceTests/main.swift
            fi
            mkdir -p "$checkdir/workspace-scratch"
            TMPDIR="$checkdir" BLUEPRINT_TEST_SCRATCH_ROOT="$(cd "$checkdir/workspace-scratch" && pwd -P)" \
                "$checkdir/workspace-focused-checks" "$helper" "$PWD/Tests/BlueprintWorkspaceTests/mock_codex.py" "${suite#workspace-}" ;;
        webkit|--webkit-only)
            compile_inspector
            if "$checkdir/inspector-checks" --webkit; then
                echo "Native WebKit checks passed"
            else
                local result=$?
                echo "Native WebKit checks failed (exit $result); rendering and isolation were not verified." >&2
                echo "To rerun only native verification in an authorized local macOS session: ./scripts/test.sh --webkit-only" >&2
                return "$result"
            fi ;;
    esac
    echo "$suite checks passed in $((SECONDS - start))s"
}

# Preserve the full regression order, including native WebKit after independent local checks.
for suite in "$@"; do
    run_suite "$suite"
done

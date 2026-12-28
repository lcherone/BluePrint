# Blueprint

Start with `.blueprint/index.md`, then read the relevant sections of `.blueprint/product.md` and any applicable workbook documents. The original brief is retained in `.idea`.

Build with `./scripts/build.sh`. During development, use `./scripts/test.sh --help` to select the narrowest relevant test suite or Workspace scenario. Use targeted checks to finish isolated changes. Run `./scripts/test.sh` for cross-cutting changes, release candidates or an explicitly requested full regression gate, once the changes and fixtures have settled. Finish source edits before compiling and fix a failing case with its focused selection before rerunning broader checks. Live integration checks are in `scripts/spike.py` and `scripts/smoke.py` and use the existing managed ChatGPT session and temporary workspaces. Keep all inference subscription-backed and preserve planning isolation.

SwiftUI sources are in `Sources/Blueprint`; the bundled Rust helper is in `engine`. Preserve private application state outside the project.

Reserve `.build` for build-system outputs and compiler caches. Use temporary directories for ad hoc fixtures, source snapshots, screenshots, profiling captures and test logs, and clean up those temporary files after verification.

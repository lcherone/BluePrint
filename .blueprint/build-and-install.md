# Build & Install toolbar action

Keep the existing Build controls unchanged. The separate native **Build & Install** action beside **Open in Editor** uses a circled hammer. Use “Build & Install” for the tooltip and accessibility label.

Show the action only after read-only detection resolves one supported local app target and build/install workflow for the selected project. The action is absent while eligibility is unknown or ambiguous and for unsupported projects. Selection changes invalidate the previous result immediately. Background refresh picks up configuration changes without running scripts, builds or agent calls. Approval and dispatch revalidate the reviewed target.

The action opens the existing **Run task** or **Queue task** review card with the app and install destination visible in compact review. The full brief includes the build script and candidate. The card has no automatic improvement routines. Approval uses the existing fresh development session and queue lifecycle. The development agent checks applicable project instructions, runs the required validation and follows any established signing and version or build increment convention. Projects without versioning keep version metadata absent. If the target, install method or version policy is unclear, the agent asks before changing anything. The helper verifies the reviewed target again at execution. If verified instances fail to quit gracefully, the task stops and requires separate confirmation before any force-quit.

## Supported workflows

Blueprint's source checkout is recognized from its package and established build and update scripts. Its task builds and verifies `dist/Blueprint.app` and reports the version and build. After the development task finishes, **Check for local Blueprint update…** runs the existing review, quit, installation and relaunch flow. A link to the selected project's exact candidate opens that same review, including when macOS standardizes the project path differently from the written link.

The local build captures the working Swift and Rust sources, manifests, lockfile, resources and build scripts, including uncommitted inputs. It hashes paths, file contents and permission modes and rejects links and other inputs it cannot isolate. Generated build output and caches are outside the manifest. Compilation and signing use the verified copy and private build outputs.

Before publication, the build verifies the signed bundle and compares the staged and live source fingerprints under the publisher lock. A mismatch requires a fresh build and preserves the last candidate. Drift diagnostics list up to eight changed paths when the compared manifests differ. The replacement is atomic, and cooperating publishers cannot replace a newer verified candidate with an older build. The lock coordinates publishers. Editors can still write to the checkout. The signed bundle records its source fingerprint alongside its release version, build number and build date.

Candidate publication stops if the destination executable is running or process inspection cannot confirm it is idle. Both destination checks treat a process inspection diagnostic as a failure and preserve the existing bundle. [Verification](state.md#candidate-publication-and-workbook-review--revision-c86740dab4ee).

Blueprint's packaging assigns the next numeric `CFBundleVersion` under the publisher lock, immediately before signing and publication. Local candidates and the checkout's notarized release builds share the high-water mark in `.blueprint-build-number` at the checkout root. Keep that file across clean rebuilds, including when removing `dist` and compiler outputs. Migration uses build 16 as the historical floor and also accounts for higher numbers in the current candidate, retained release bundles and default installed copy. The release version in `CFBundleShortVersionString` remains controlled in `scripts/build.sh`. Packaging publishes the signed bundle's version and build in its report.

Local update review compares numeric build numbers, verifies the candidate signature and shows the release version, build number and date for both bundles. Inspection, installation and relaunch do not allocate build numbers. See [candidate verification](state.md#persistent-candidate-build-numbers--30-december-2026).

The local installer verifies the reviewed signature and bundle identity before publishing. It stops if process inspection reports a running app or cannot confirm an idle executable. It atomically swaps an existing bundle with the verified copy staged beside it, so the install path stays populated if publication is interrupted. The installer reports the previous bundle's rollback path and restores it if verification after publication fails. The in-app update uses the installer bundled with the running version, so this change takes effect for later in-app updates once the new version is running.

Other local macOS app projects can declare one existing build-only workflow in `.blueprint/build-and-install.json`. The declaration is a single object, for example:

```json
{
  "bundleIdentifier": "com.example.fieldnote",
  "buildScript": "scripts/build.sh",
  "artifact": "dist/Fieldnote.app",
  "destination": "/Applications/Fieldnote.app"
}
```

The script must already be executable and produce a fresh app bundle for the declared identifier inside the project. It must leave installation and application lifecycle to the helper. The absolute install path must be outside the project in an existing directory and must be absent or occupied by the declared app. Blueprint verifies bundle identity, native architecture and signature, then stages and verifies the copy beside the destination. It requests a graceful quit only for the identified installed copy and stops if that copy remains active. It publishes the staged bundle atomically and reports the installed version, build and path. A failed build or pre-install verification leaves the installed copy and its running instances untouched.

## Local update candidate · 31 December 2026

The approved Build & Install helper ran once and verified Blueprint 1.0.0 build 54 at `dist/Blueprint.app`. The bundle identifier is `local.blueprint.desktop`. The candidate was built at 22:52:03 UTC from source fingerprint `915ac72163a5c476bad20b520e77379a6cc8205373f13d975a4972f5789c62b3`. Packaging allocated the build number automatically.

The focused `./scripts/test.sh build-install` suite, strict recursive `codesign` verification and `git diff --check` passed. The installed bundle metadata still reported build 52. Build 54 is ready for user review, installation and relaunch through **Check for local Blueprint update…**.

## GitHub distribution

Version tags of the form `vMAJOR.MINOR.PATCH` trigger the GitHub release workflow. Ordinary commits to the default branch do not build releases. The workflow runs the full regression suite on Apple silicon and focused compatibility checks on Intel, including native WebKit checks. It builds both native applications, packages the verified ad-hoc signed bundles as disk images or ZIP fallback archives, and publishes both downloads with SHA-256 checksums after both builds and packaging succeed. The tag must match the version embedded by `scripts/build.sh`. Downloaded apps may require the documented first-launch approval under macOS Privacy & Security. See [release and installation instructions](../docs/getting-started.md#publish-a-github-release).

On 31 December 2026, source inspection confirmed that both guides match the architecture-specific gates in the release workflow, the per-architecture disk image or ZIP selection, and the published SHA-256 manifest. The packaging script verifies the extracted bundle signature before accepting a ZIP fallback. This confirms the existing documentation fix recorded in the [managed Test finding](test-findings.md#release-guides-overstate-the-intel-gate-and-omit-zip-delivery).

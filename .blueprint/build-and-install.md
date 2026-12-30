# Build & Install toolbar action

Keep the existing Build hammer unchanged. The separate **Build & Install** action beside **Open in Editor** uses an install/package icon, not another hammer. A package with a downward arrow is the preferred visual direction; the exact native symbol is flexible. Use “Build & Install” for the tooltip and accessibility label.

Show the action only when Blueprint detects a supported app target with a known local build and install workflow. Keep it hidden for unsupported or ambiguous projects. Detection reads local metadata without running project scripts.

The action opens the existing **Run task** or **Queue task** review card with the app, build script, candidate and install destination. The card has no automatic improvement routines. Approval uses the existing fresh development session and queue lifecycle. The development agent checks applicable project instructions and follows any established version or build increment convention. The helper verifies the reviewed target again at execution.

## Supported workflows

Blueprint's source checkout is recognized from its package and established build and update scripts. Its task builds and verifies `dist/Blueprint.app` and reports the version and build. After the development task finishes, **Check for local Blueprint update…** runs the existing review, quit, installation and relaunch flow. A link to the selected project's exact candidate opens that same review, including when macOS standardizes the project path differently from the written link.

The local build captures the working Swift and Rust sources, manifests, lockfile, resources and build scripts, including uncommitted inputs. It hashes paths, file contents and permission modes and rejects links and other inputs it cannot isolate. Generated build output and caches are outside the manifest. Compilation and signing use the verified copy and private build outputs.

Before publication, the build verifies the signed bundle and compares the staged and live source fingerprints under the publisher lock. A mismatch requires a fresh build and preserves the last candidate. The replacement is atomic, and cooperating publishers cannot replace a newer verified candidate with an older build. The lock coordinates publishers. Editors can still write to the checkout. The signed bundle records its source fingerprint alongside its existing version, build and date.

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

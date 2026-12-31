# Product and engineering audit, 30 December 2026

## Scope and result

Blueprint's existing planning, design and development workflows are functional in the exercised cases. The audit identified ten concrete follow-up opportunities, including a failing full regression assertion. Prioritise the defects and release checks below before introducing additional product features. Each item is a proposed, independently reviewable development task.

The installed Blueprint 0.5.7, build 12 (10:09:40 UTC) was observed during an active managed improvement run. Specification, Designs and Build rendered, and the mobile viewport switched successfully. The active run was left in progress. Subsequent interactive tests used a separate native Blueprint 0.5.7 fixture compiled from a disposable copy of the source, with its own bundle identifier, private project store, preferences, projects, and deterministic [mock Codex server](../Tests/BlueprintWorkspaceTests/mock_codex.py). The fixture executable SHA-256 was `134157f931e187a1c979e5f96ca8b16a7a4a5b5d610210d7d659240171768434`. Its Rust helper matched the installed and candidate helper observed during the audit. The regression suite compiled the Rust helper from the copied source.

The source inventory and review covered all 16 Swift files (22,438 lines), the Rust helper, build and installation scripts, local and managed integration clients, test suites, bundled resources, the README, user guide and workbook. The source and documentation snapshot manifest covered 53 textual files and had the SHA-256 `c9950797a517dc746d165dc99e68c2e2db6e931c10682ab6f112e23ab5b89e36`. This captures the source at audit start. The concurrent Blueprint improvement run changed source and workbook files during the audit, so later candidates require their own verification. The fixture contained only synthetic project content.

## Follow-up on 31 December 2026

The [current completion audit](completion-audit-2026-12-31.md) supersedes the 30 December status table below wherever it records newer evidence. It includes source changes, the complete earlier coverage mapping, the additional implementation and verification round, and the remaining native/managed acceptance and product decisions. The original audit findings and criteria remain available for provenance.

The later evidence closes the warning consistency check (AUD-03), the native routine editor checks (AUD-06), and the pane restoration check (AUD-07). The completion audit records the warning in all three surfaces, the compact and regular routine editor with keyboard navigation, and measured split restoration through pane visibility, resize and relaunch. Its delivery criterion CA-11 records rendered documentation, native screenshots and reviewed installation. The installed build 52 operator record also confirms recommendation focus fallback. See the [current acceptance backlog](completion-audit-2026-12-31.md#remaining-acceptance-backlog) for checks that still require new evidence.

## Current follow-up status (30 December 2026)

The findings and acceptance criteria below retain the original audit evidence. Use this status and the linked verification records when selecting outstanding work. A reported implementation with remaining acceptance checks is still partial; keep those checks active until exercised.

| Item | Current status and remaining work |
| --- | --- |
| AUD-01 | Verified fix. Retention assertion repaired, two isolated combined regression runs passed, and subsequent focused checks passed. [Evidence](state.md#workbook-lifecycle-and-optimisation-30-december-2026) |
| AUD-02 | Verified fix. Relative workbook links and section routing passed focused checks, and native clicks reached both same-document and nested document heading targets. [Evidence](state.md#workbook-lifecycle-and-optimisation-30-december-2026) |
| AUD-03 | Saved delivery warnings implemented and focused recovery checks passed. Native comparison of the warning surfaces remains open. [Evidence](state.md#saved-delivery-warnings-30-december-2026) |
| AUD-04 | Implemented and verified with the shared classifier, inspector and Workspace recovery fixtures. Live application interaction was outside the recorded verification. [Evidence](state.md#verification-command-evidence) |
| AUD-05 | Atomic local installer publication and candidate process-inspection safeguards have disposable checks. Reviewed local update from build 40 to 47 passed, including observed rollback and automatic relaunch. [Build 47 acceptance](state.md#reviewed-local-installation-and-build-47-workflow). [Installer evidence](state.md#local-installer-publication) · [Candidate evidence](state.md#candidate-publication-and-workbook-review--revision-c86740dab4ee) |
| AUD-06 | Empty routine setup implemented and focused checks passed. Complete the native appearance, compact-height and keyboard acceptance scenarios. [Evidence](state.md#build-reading-geometry-and-routine-setup) |
| AUD-07 | Compact Build token presentation improved. Pane-proportion stability and the full native acceptance remain outstanding. [Evidence](state.md#build-inspector-layout-and-live-tail) |
| AUD-08 | Proposed reference-image ownership and cleanup workflow. Ownership and discard policy require a product decision. |
| AUD-09 | Verified improvement. Measured repeated text and raster history, implemented reviewed older-history cleanup, passed focused retention and recovery tests, and verified native previews from Workbook and Storage. [Evidence](state.md#workbook-revision-history-storage) |
| AUD-10 | Partial documentation refresh. README and the user guide describe workbook lifecycle, recommendation approvals and batching, the shared private store and the local update menu. The README quick start now checks Swift, Cargo and Python and distinguishes candidate compilation from manual installation. A local file-target scan passed. Current native screenshots and rendered light, dark and narrow layout checks remain open. |

The [confirmed workbook lifecycle](product.md#workbook-lifecycle-and-optimisation) is now a core product requirement. Its implementation and actual managed/native verification are tracked in [current state](state.md#workbook-lifecycle-and-optimisation-30-december-2026).

## Prioritised implementation backlog

### AUD-01 · Repair the retention-sensitive full regression gate

**P0 · Release gate. Confirmed test failure.**

The full `./scripts/test.sh` run exited with status 133 in [Workspace tests](../Tests/BlueprintWorkspaceTests/main.swift) at line 1133, after successfully recovering the terminal status and summary of a quiet development turn. The assertion checks a slice formed by dropping the prior event count. The fixture's saved state contained 500 retained events and 20 discarded events. The three expected records were present exactly once at the positions shown below.

| Event | Zero-based index in saved activity |
| --- | ---: |
| Command containing `silent fixture verification` | 497 |
| `Recovered terminal development status from saved history · completed` | 498 |
| `Silent completion recovered from durable history.` | 499 |

The evidence points to the test's positional slicing across retention rollover. [BuildHistory](../Sources/Blueprint/Models.swift) explicitly removes records from the front and tracks the discarded count. The expected recovery evidence is present in the stored fixture. Audit the other `events.count`/ `dropFirst(offset)` assertions in the full Workspace test for the same assumption.

**Acceptance criteria**

Use durable activity coordinates or turn-specific evidence when asserting new records. Add a targeted retention-boundary case that verifies exactly one recovered command, summary, terminal marker and submission. Keep the configured 500-record limit. Run the full regression once the fix and concurrent changes settle, including native WebKit, and report the actual gate result.

### AUD-02 · Make workbook links navigate to the exact document and heading

**P1 · Reproduced in the native app, additional source-confirmed routing gaps.**

In the fixture, a plain link from `index.md` to `product.md` opened the correct document. After saving a long specification containing `[Jump to Design](#design)`, clicking that visible link produced **Blueprint cannot open this link destination.** The reader remained at the top. The Outline menu successfully reached the Design heading, and the design link itself opened Designs.

[Inspector.documentReader](../Sources/Blueprint/Inspector.swift) passes links to [Workspace.openArtifactLink](../Sources/Blueprint/Workspace.swift) without the originating document path. [ArtifactLinkDestination](../Sources/Blueprint/Models.swift) treats relative paths as workbook-root paths, rejects empty paths and does not use the fragment when selecting a document. The index already contains section links such as `interface.md#interface`, and other workbook files link to parents and nested evidence. These routes need exact document-relative resolution.

**Acceptance criteria**

Reuse the reader's outline targets for same-document and cross-document heading links. Resolve relative destinations from the originating workbook file, including nested documents, encoded filenames and valid parent-relative paths within the selected project. Support the workbook's links to in-project source and user-guide files through the existing editor route. Handle missing targets and duplicate or non-ASCII heading slugs explicitly. Keep the existing project boundary, symlink checks, web link behavior and candidate-update review. Verify a real click on the heading link and an index-to-nested-document-to-heading sequence, plus focused link-resolution and boundary tests.

### AUD-03 · Make delivery warnings consistent across the conversation and sidebar

**P1 · Reproduced in native mock development.**

The completed `Reviewed first` task reported completion but the fixture also returned one failed Computer Use activity. The Build header and Completion report showed an amber warning with the recorded failure, while the project sidebar and dated conversation report showed a green completion indicator. In chat, the failure context disappears from the historical card after a later successful build. A user following chat alone may miss the reason to inspect the evidence.

[BlueprintApp.projectRowStatusColor](../Sources/Blueprint/BlueprintApp.swift) maps the agent's completion declaration to green. [BuildInspector.statusIcon](../Sources/Blueprint/BuildInspector.swift) also considers recorded failures. The saved report model should carry the appropriate review-needed presentation when relevant.

**Acceptance criteria**

Preserve the agent's reported outcome, terminal status and exact scope. Make the review-needed indication consistent across the latest sidebar entry, chat card, full report and Build summary. Persist the applicable per-run warning so later builds or activity trimming cannot silently erase it from the report. Distinguish unconfirmed, blocked, incomplete, failed and confirmed completion with warnings from ordinary completion. Verify native ordinary success, failed interaction followed by a successful recovery, reported success with unresolved recorded failures, relaunch and later builds. Preserve the existing queue delivery policy unless separately reviewed.

### AUD-04 · Improve accuracy of recognized verification evidence

**P1 · Reproduced against the production classifier.**

The Build counters use [VerificationCommandKind.recognize](../Sources/Blueprint/Models.swift), shared by the retained activity and routine evidence. A standalone probe of that exact Swift enum produced the results below.

| Recorded command | Current classification |
| --- | --- |
| `./scripts/test.sh workspace` | Run tests |
| `/bin/zsh -lc 'cd /tmp/project && ./scripts/test.sh workspace'` | Unrecognized |
| `git diff --check` | Unrecognized |
| `./scripts/test.sh workspace \|\| true` | Run tests |
| `/bin/zsh -lc 'export TMPDIR=/tmp/fixture; ./scripts/test.sh model'` | Unrecognized |
| `python3 -I scripts/test-relay.py` | Unrecognized |

Common verified command forms used by Blueprint's own agents therefore disappear from the recognized check count, while a failed check masked by a shell fallback can look like a successful check if the aggregate exit status is zero.

**Acceptance criteria**

Recognize ordinary shell wrappers, environment setup, known safe command sequences and Python options for the existing supported checks. Use available command and exit-status evidence conservatively for composites, distinguishing recognized commands from confirmed successful checks. Avoid false positives from strings, comments, help/version flags, or masked failure paths. Keep the exact original command accessible. Verify the same representative forms in Build activity, routine evidence and recovered history, including a nonzero check and a successful aggregate shell command with an uncertain subcommand.

### AUD-05 · Strengthen the reviewed local installation transaction

**P1 · Source-reviewed reliability risk.**

The standalone [installer](../scripts/install.sh) uses `bundle_running` as a Boolean check. It collapses a nonzero `lsof` result, including an unexpected inspection failure, into the same condition as a verified idle executable. The Swift [Build & Install helper](../Sources/Blueprint/BuildAndInstall.swift) requires precisely exit status 1 before treating its executable as idle. The standalone installer also moves the existing bundle aside before moving the verified replacement into place, leaving a gap if its process terminates abruptly between those operations. Its normal exit trap restores the previous bundle on ordinary failures.

**Acceptance criteria**

Differentiate a verified idle executable from an inspection error, surface an actionable failure, and preserve the previous application. Review transactional publication using the existing atomic replacement approach where valid and retain a usable rollback bundle. Exercise failure injection in disposable destinations for an inspection error, publication interruption, changed candidate and running app. The reviewed local update must retain its candidate signature and application identity checks, preserve private state, and surface the actual result. The Blueprint source build remains a candidate preparation workflow with user-reviewed installation.

**Reviewed update acceptance, 31 December 2026.** The operator observed rollback after premature reopen, approved the same update again and observed automatic relaunch into build 47 with the selected project and paused approved queue restored. The installed and candidate bundles passed independent strict recursive signature checks and match the current production source inventory. [Verification record](state.md#reviewed-local-installation-and-build-47-workflow).

### AUD-06 · Make the empty improvement-routines editor useful

**P2 · Reproduced in native UI.**

Opening Configure with zero saved routines displayed a 690 × 730-point sheet. Its split content occupied only the bottom portion, leaving roughly 380 points of empty space between the introductory text and the empty-state controls. The Add default, Import and Add actions were at the bottom, while New team prompt was at the top. Adding the default populated the same sheet with a well-positioned policy editor. The likely layout owner is [ImprovementRoutinesView](../Sources/Blueprint/Inspector.swift), where the empty split has a minimum height and receives the sheet's ideal size.

**Acceptance criteria**

Make the empty state and creation entrypoints readily discoverable at first opening. Fit the empty content purposefully to the available space, and preserve the populated editor's layout, execution policy, import and team-generator paths. Compare zero, one and multiple routines in light and dark appearance and at standard and compact window heights. Check keyboard focus and cancel without creating a routine.

### AUD-07 · Refine compact Build metadata and preserve pane proportions

**P2 · Reproduced in native UI.**

At a native 845 × 562-point dark workspace with both side panels visible, the Build Tokens label hyphenated into two lines (“To-” and “kens”) even for mock values of 12k input, 300 output and 12k context. [BuildTokenUsage](../Sources/Blueprint/Inspector.swift) places the label, three metrics and the disclosure arrow in one fixed horizontal group. The expanded token detail remains available.

Separately, presenting the workbook-link error at a fixed 1,260 × 820-point window caused the central conversation split to shrink from approximately 618.5 to 419.5 points. Dismissing the error kept the new split. Switching to dark appearance then reduced the split to 360 points at the same overall window size. This extends the existing theme-reflow limitation recorded in [the earlier improvement work queue](../docs/improvement-work-queue.md).

**Acceptance criteria**

Give token metadata a deliberate compact arrangement, keep complete accessible labels/values and avoid broken words for ordinary and large counts. Preserve the user's pane proportions through error presentation/dismissal and appearance changes where the window can accommodate them. Test 840-point minimum and regular widths and both appearances with before/after screenshots. Confirm notices, composer, Latest message, Summary and token disclosure remain reachable. Coordinate with the existing live Build responsiveness work.

### AUD-08 · Clarify reference-image ownership and discard of unsent attachments

**P2 · Reproduced behavior, proposed product improvement.**

Attaching the audit's mobile design snapshot created a separate normalized project asset, displayed its thumbnail and changed the observed handoff revision. Removing the attachment cleared the composer chip but the newly imported 165,138-byte asset remained in `.blueprint/assets` and Build continued to report **Project artifacts changed since last handoff**. [Workspace.beginAttachmentImport](../Sources/Blueprint/Workspace.swift) writes the image before it is submitted, and [ArtifactRevision.queueScope](../Sources/Blueprint/Models.swift) includes imported assets.

Retaining a deliberately imported library reference can be useful. The current UI provides little explanation of the persistence consequence when an unsent attachment is removed, and repeated abandoned imports can grow the portable workbook or require unrelated queued scopes to be reviewed.

**Acceptance criteria**

Distinguish an unsent attachment from a deliberately retained library reference in the existing attachment and Designs experience. Explain the effect on project storage and handoff revisions. Provide an explicit scoped cleanup or discard action for app-owned, never-used imported assets where their absence from saved messages, drafts, approved tasks and document/design references can be established. Recheck identity, preserve saved references and user-provided files, and keep approval-time fingerprint safeguards. Exercise attachment, removal, repeated import, relaunch, library retention and an approved queue entry referencing the same bytes.

### AUD-09 · Measure and reduce private artifact-history storage overhead

**P2 · Source-based improvement requiring measurement.**

[Workspace.recordChange](../Sources/Blueprint/Workspace.swift) appends every app-applied revision to `Project.artifactChanges`. [ArtifactChange](../Sources/Blueprint/Models.swift) retains the entire prior text or previous image encoded as Base64. [ProjectStore.save](../Sources/Blueprint/Models.swift) encodes the full project array on each coalesced write. Activity records have an adjustable retention limit, while artifact revision payloads accumulate with no equivalent storage visibility. The native fixture saved document edits, desktop/mobile snapshots and images successfully. It was too small to establish a slowdown.

**Acceptance criteria**

Measure persisted size, save duration, restart and peak memory using realistic repeated large document edits and raster snapshot replacements in a disposable project. If the evidence warrants it, store revision payloads more efficiently or expose a deliberate Storage control for reviewed history retention. Preserve exact comparison/undo behavior, existing private data migration and recovery, current drafts, completion reports and Codex session references. Provide a clear size and deletion consequence before any cleanup. Keep the overall persistence approach lightweight.

### AUD-10 · Refresh README and first-use documentation against the current product

**P2 · Confirmed documentation gaps.**

The [README](../README.md) has a coherent product story, branded light/dark hero assets, representative native screenshots and useful workflow links. All 41 checked Markdown targets and both HTML hero asset references resolved locally or were recognized external links, and 12 screenshot references were present. The local Markdown anchor check found no unresolved anchors across the reviewed README, guide, resource and workbook pages (candidate and retained evidence paths were checked against the live repository). External sites and GitHub's actual rendered view have not been exercised in this audit.

The quick-start requirements omit Python 3 even though the normal [build script](../scripts/build.sh) delegates to `python3 -I scripts/build-snapshot.py`. The [getting started guide](../docs/getting-started.md) describes Python as optional for development and integration checks, despite its use during the first build. Both recommend opening the candidate directly without clearly explaining the shared private-state instance lease. The README's recommendation section describes Discuss, Add to checklist, Prepare task and Dismiss but omits the implemented and natively observed **Approve** and **Approve all** routes for automatic planning and serial implementation. The screenshot chronology also predates those controls, recent queue dragging, and the currently displayed interruption guidance.

**Acceptance criteria**

Document Python 3 as a build prerequisite, add its version/discovery check, and verify quick-start prerequisites and supported architecture claims. Explain closing the existing app before exercising another bundle that uses the same private store, and refresh the recommended candidate update path. Document automatic recommendation approval and how it differs from reviewing an explicit prepared task, including queue pause/re-review and user approval boundaries. Refresh only the screenshots needed to demonstrate the current workflows using verified native captures, keeping historical evidence labeled. Inspect the light/dark and narrow rendered README, check all local links and images, and keep supported feature and live-verification claims aligned with the corresponding evidence.

## Functional walkthrough and verification

| Surface | Evidence from the audit |
| --- | --- |
| Installed active Build and planning | Observed actual managed-account status, live progress, retained activity, Specification document and Desktop/Mobile design switching. Active development continued independently. |
| Idea Studio | New private idea, import editor, Keep as draft, Resume import, mock project proposal, destination picker and creation inside the audit folder. Exact import and portable workbook were saved. |
| Conversation and specification | Mock Plan turn, rich Markdown and table, conversation search, editor save, visible Saved acknowledgement, Outline navigation, document/design links and heading-link failure. |
| Designs and images | Two existing concepts, Desktop/Mobile comparison, full preview, both viewport PNGs saved, design-link navigation, attachment picker, reference thumbnail and removal. Mock referenced image generation saved three portable images. |
| Build and recovery | Explicit scoped Build task, separate prepared task proposals, completion report and evidence, activity search with both returned matches, Latest message, Summary, paused writer Stop with exact reason and earlier reports. |
| Serial queue | Two prepared tasks queued during a held writer and completed in order. A separate held writer retained Alpha and Beta as waiting tasks. Two pointer-drag attempts did not change their order; Move task up successfully placed Beta first. Pausing and stopping preserved that order, Run next only executed Beta and left Alpha paused, then Resume queue executed Alpha. |
| Recommendations and checklist | Two mock suggestions with separate review categories and reasons, source/report controls, Prepare task opened the exact full draft in the queue, linked recommendation completed after delivery, and a manually added high-priority checklist item persisted. |
| Routines and team | Empty and populated routine editor, default automatic two-pass configuration, team generator allocation and Exact prompt, cancel handling. |
| Settings and storage | Account and allowance, development model/reasoning/context controls, project approvals, remembered decisions, default project parent, 500-record retention, dark appearance and Creative partner instructions. Temporary files empty state and saved-session browser were reachable. |
| Relaunch and layout | Native quit and relaunch restored both fixture projects, queue results, image references and checklist. The mock server correctly reported unavailable prior server history after restart while saved local reports remained. Regular light and compact dark workspace inspected. |
| Code and delivery | Repository-wide symbol/boundary and error handling review, syntax checks, installed and candidate helper identity, isolated regression and fixture build. No product source edit or installation was made by this audit. |

### Automated checks

| Suite | Result |
| --- | --- |
| cache | Passed, 16s |
| rust | 15 tests passed, suite 4s |
| transport | Passed, 11s |
| model | Passed, 18s |
| relay | Passed, 11s |
| view | Passed, 4s |
| inspector | Passed, 8s |
| build-install | Passed, 5s (disposable installation and Blueprint candidate-only scenarios) |
| temporary-storage | Passed, 2s |
| workspace | Full suite stopped at line 1133 after passing prior queue, attachment, recommendation, approval and recovery scenarios. See AUD-01. Later scenarios in that invocation did not execute. |
| webkit | Independently passed, 1s. Verified 1,024 and 390-pixel rendering, snapshots, script and network isolation, and stalled renderer recovery. |

All Python and shell entrypoints passed syntax parsing. The native fixture compiled successfully. The full regression remains open until AUD-01 is resolved against the settled source.

### Existing acceptance gaps

- Continue the existing native queue-drag verification task. The two synthetic drags were inconclusive. Accessible movement and serial execution were confirmed above.
- Retain the current [Build reentry and responsiveness evidence](state.md#build-reentry-phase-trace-30-december-2026). First presented frame, managed-development contention and physical trackpad latency remain unverified. The separate ongoing improvement work owns that area.
- Complete the remaining live managed-account acceptance paths when they are explicitly in scope, including fresh sign-in and expiry, actual allowance exhaustion, managed image generation and separate native screen-region capture/annotation, actual approval interaction, and an uninterrupted one-hour active-time routine. The audit used mock inference to cover safely repeatable workflows and existing tests cover annotation geometry, approval parsing and timing. Native accessibility tree and keyboard interactions were exercised, but a complete assistive-technology pass remains outstanding.
- A released candidate needs its own build, signature, isolated regression and reviewed installation evidence. The automated installer fixture tested disposable targets. The audit did not alter the running installation.

The proposed work above follows the product's existing creative conversation, portable workbook, subscription-backed inference and serial delivery model. Implement each task with its relevant focused checks and record its actual result in the workbook.

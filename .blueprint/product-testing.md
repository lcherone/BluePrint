# Test workspace

**Status:** Confirmed product direction and implemented core workflow, 30 December 2026. This extends Blueprint's existing specialist and recommendation workflows. See the implementation evidence and remaining acceptance below.

## Purpose

Give every project a dedicated **Test** tab where a team of specialist agents investigates the actual product from a user's perspective, tests its engineering quality and checks it against the specification. The team discovers defects, incomplete features and worthwhile improvements, from a two-point spacing inconsistency to a broken core workflow. Blueprint captures actionable findings in the portable workbook as they are confirmed, so they can be discussed, built and subsequently retested.

The intended product cycle is Specification → Designs → Build → Test → Specification. The user can run Test at any stage of an existing project's development, including imported projects.

## Experience

Add Test alongside Specification, Designs and Build in the existing contextual inspector. Keep the central planning conversation available and apply the existing native appearance, accessibility, compact layout and expandable inspector conventions.

- **Run test** defaults to a full product review. Discover how the project runs, identify the artifact to exercise and show any essential setup or test-data requirements. Reuse saved project-specific launch instructions where available.
- **Full product review** covers every applicable discipline and discovered product area. **Focused review** lets the user select a screen, workflow or discipline. **Retest** exercises previous findings and their affected workflows. Full is the default for a new project review.
- A configuration disclosure lets the user set additional instructions, available test environments, the maximum concurrent specialists and an optional time budget. Start with a coordinated team of up to ten specialists, with the existing team configuration range available for more demanding projects. Capacity is subject to the actual runtime and subscription allowance.
- During the run, present a plain-English checklist of what is being tested, the active specialist assignments, completed checks, findings and blockers. Show **Stop** and relevant approval requests immediately. Keep detailed commands, output and technical diagnostics in expandable activity details, reusing Build's existing presentation where practical.
- At completion, show a concise summary of coverage, findings by impact, blocked checks and what remains. The findings list remains usable while further agents work. Each finding opens its evidence and suggested change, with actions to Discuss, review the corresponding specification entry, approve for development or dismiss. Offer a filter for unresolved findings and a comparison with the previous run.
- Previous runs show a dated, read-only historical report with its own coverage, tested environment and technical activity. The latest run uses **Latest report**. **Findings to review** appears before report evidence and identifies the scope of current approvals while history is open. It shows how many findings are ready for the development queue, supports individual and batch approval, and offers a retest preparation action for completed work. Closed findings can be included explicitly.
- Support interrupted and partial runs, reopening the last result and deliberately continuing remaining checks. Navigation between tabs or projects preserves the run and its recorded results. Retain the existing protection against duplicate writers and uncertain submissions.

An abbreviated view of the proposed inspector:

```text
Specification   Designs   Build   Test

Full product review              Run test
Target: current local candidate

Coverage                          18 / 32 checked
✓ Onboarding and navigation
• Visual design and responsive layout
• Accessibility and keyboard use
  Performance and recovery       Waiting

Findings                           4 open
High    Settings changes disappear on restart
Normal  Inconsistent spacing in account screens
Normal  Empty search results need a recovery action
Low     Inconsistent product terminology

Review findings                   View report
```

The values above illustrate a run. Actual progress comes from completed identifiable checks and real agent activity.

## Specialist team

Use a lead testing agent to discover the product, divide responsibilities, coordinate shared resources and reconcile results. Specialists should exercise the real application independently wherever their tools and assignments allow. The lead allocates further work as agents finish and combines overlapping findings. Reuse the existing discipline catalogue and coordination guidance with review-specific instructions and permissions. Roles may be combined for small projects or split across product areas for large ones.

| Specialist | Review responsibilities |
| --- | --- |
| Product and feature completeness | Compare the implemented product against confirmed requirements, chosen designs and typical user goals. Find missing paths, incomplete integrations and useful missing features. |
| User experience and usability | Use the product as a new and returning user. Test discoverability, onboarding, navigation, forms, settings, understandable feedback, friction, terminology and recovery. |
| Visual design and layout | Inspect every applicable screen at representative window and device sizes and appearances. Look for inconsistent padding, alignment, sizing, hierarchy, typography, colors, icons, overflow and component consistency. Compare real screenshots against the selected design and visual conventions. |
| Branding and content | Review identity, app icons, logos, imagery, tone of voice, product copy, naming and consistency across application, onboarding and product presentation. |
| Accessibility and inclusion | Test keyboard navigation, focus order, labels, screen-reader behavior where supported, contrast, scaling, reduced motion and interaction alternatives. |
| Functionality and reliability | Exercise main and secondary workflows, empty and error states, invalid inputs, persistence, permissions, concurrent changes, interruption and relaunch. Reproduce crashes and data loss using disposable fixtures. |
| Performance and efficiency | Measure meaningful startup, navigation, typing, scrolling, rendering, memory and response latency under realistic data volumes and longer sessions. Record conditions and repeat measurements when needed to substantiate findings. |
| Security and privacy | Review local trust boundaries, authorization, data handling, secrets, input validation and dependency risks. Use authorized local fixtures for defensive verification. |
| Engineering and regression | Inspect implementation quality, unsafe assumptions and relevant automated checks. Run documented test and build commands when authorized, identify missing regression coverage and distinguish failures from environmental blockers. |
| Documentation and delivery | Follow actual setup and usage instructions, verify packaging and supported installation workflows, and check whether the documentation and screenshots accurately represent the current product. |

## Coverage and execution

1. **Discover the project.** Read project instructions, the entire relevant workbook inventory, existing findings, selected designs and source entry points. Discover the technology, screens or routes, user roles, workflows, integrations, test commands, supported devices and important state variants. For libraries and command-line tools, inventory their public interfaces, representative consumers or commands instead of screens.
2. **Establish the baseline.** Record the project, workbook revision, source or working-tree identity and actual running artifact, environment and fixtures used. Use the project's documented build and launch procedures where appropriate. Record the distinction between inspected source, a built artifact and the runtime actually exercised. Reuse existing valid test results for matching baselines.
3. **Make a coverage checklist.** Assign concrete checks from the discovered inventory to specialists, including cross-feature journeys. Cover relevant normal, empty, loading, long-content, invalid-input, failure, offline and recovery states, role and permission variations, window widths, light/dark appearances and accessibility settings. Include all applicable confirmed requirements and important non-visual capabilities. Explain items that are inapplicable, excluded or blocked.
4. **Exercise and investigate.** Use browser or native application interaction, representative sanitized data, screenshots, accessibility inspection, existing automated tests and targeted source inspection. Run independent read-only investigations concurrently. Give shared desktop input, mutable fixtures and build/test resources one owner at a time, or use independently isolated instances. Specialists can share captures and test outcomes and reassign unresolved work rather than repeat it.
5. **Validate and consolidate.** Reproduce defects where practical, distinguish confirmed behavior from hypotheses, and check proposed polish or features against the actual design and product goals. Merge duplicate reports using stable finding identities, attach evidence, and record coverage as checks finish. The lead reviews conflicting results and assigns remaining checks until the requested scope is covered, the chosen budget expires or an actual blocker arises.
6. **Report and persist.** End with checked, passed, issue found, blocked, inapplicable and outstanding coverage identified by item. Separate real-user interaction, automated tests, source inspection and agent observations. A full review is complete only when every applicable discovered check has a recorded result; any skipped or blocked check makes coverage partial. Expand the inventory when a specialist discovers another feature. An absence of findings is valid when supported by the recorded coverage.

For example, the Visual design specialist may record that the account form uses 12-point insets while equivalent forms use the approved 16-point inset. Evidence includes the screen, window size, screenshot and relevant design reference. The proposed change names the affected components and how to verify consistent spacing. The Product specialist may independently discover a missing account-deletion journey; that finding needs product review and a defined acceptance criterion.

## Findings and the living specification

**Status:** Confirmed requirements

Use the existing [recommendation lifecycle](next-steps.md) and [workbook lifecycle](product.md#workbook-lifecycle-and-optimisation). Provide durable, human-readable findings in the tested project's workbook, discoverable from Specification and the next planning handoff. Keep one indexed Test findings document by default, with separate supporting files only where necessary. Existing requirements and chosen designs provide the authority for classification.

Each actionable finding records a stable identifier, title, discipline, affected screen or requirement, category (defect, incomplete requirement, improvement, or new feature), impact and priority, observed behavior, expected behavior, reproduction steps or rationale, evidence references, tested revision, proposed change and a concrete acceptance check. Store its lifecycle and link to any corresponding recommendation, task or requirement. Findings about the same underlying issue share one record; preserve previous evidence and user decisions when they recur.

Automatic updates and retests use the exact stable key within the tested project. Revising a display title preserves that identity. Independent issues retain separate records even when their titles match. Consolidating records with different keys requires an explicit same-issue decision that identifies both records. The current workflow keeps those keys separate and has no consolidation action.

- As the lead confirms findings, automatically append or update them in the Test findings document using the existing scoped, revision-checked workbook writer. Verified defects and missing behavior against confirmed requirements become outstanding work against those requirements. Suggestions and new features appear as proposed improvements awaiting product approval. An unconfirmed observation remains clearly marked for investigation.
- The Test tab links directly to each finding's entry. The user can approve a proposed improvement into the appropriate requirements or interface document. Reuse the existing explicit approval and serial development queue for implementing a specific finding or the reviewed set. General Build picks up outstanding confirmed specification work under its existing authorization. Dismissal, scope changes and conflicting product decisions remain visible and durable. The approval view identifies exactly which items it will authorize.
- After implementation, retain the linked finding and development evidence. A retest on the changed artifact compares the recorded steps and acceptance check against the current result. Mark verified fixes resolved, keep failed or blocked retests open, and reopen previously resolved findings when evidence establishes a regression. The next general review can also rediscover them.
- Reconcile findings with workbook optimisation so resolved entries can leave active outstanding work while enduring requirements and necessary verification remain traceable. Consolidate repeated audits without creating a growing collection of nearly identical plans. If another writer or an external edit changes the findings document, preserve confirmed results privately until the checked workbook merge can be completed and show the pending write in Test.

A confirmed citation identifies the exact workbook-relative Markdown path, the complete heading ancestry, and a verbatim quote within the cited section. Active authority comes from a requirements or approved design decisions heading, an explicit active or confirmed section status, or the exact current `Selected design:` decision. Historical, superseded, deferred, exploratory and proposed sections override inherited active status. Missing or ambiguous citations retain their evidence and follow the existing approval path.

This makes the loop useful without requiring the user to copy and paste reports: **Run test → findings appear in Specification → review or Build confirmed work → Retest**.

## Integration and isolation

Use the existing managed Codex session and reported specialist events. An explicit Test action authorizes investigation of the selected project and scoped recording of findings. Implement reviewer-specific task instructions and enforced boundaries distinct from the implementation mission. Build and launch in reusable safe test fixtures or disposable copies when writes are required for setup; use the project's authorized local test environment. Protect user files, installed applications, private state and credentials. Existing command, application-use and network approvals continue to apply. A test run cannot edit project source, install over a running application, change confirmed product decisions, deploy, or start an implementation task on its own.

Start with one coordinated Test run per project. Coordinate admission with the existing serial development writer: wait for a stable completed build or exercise a genuinely isolated recorded snapshot if a build is active. Retain bounded coverage results, findings, evidence references, the run identity and current lifecycle in private project state. Use the existing Codex history for detailed agent activity and bounded diagnostics. Keep evidence local and concise, sanitise portable evidence, and reuse configurable Storage retention for older run details. Persist enough information to recover stopped or uncertain runs without duplicating or automatically resubmitting them.

New Test screenshots stay in the private review snapshot. Expand the finding and choose **Review screenshot…** to inspect the normalized pixels at full size. **Keep private** leaves the pending capture available, **Discard capture** removes it from the review queue, and **Publish reviewed screenshot** clears only the displayed image for the portable workbook. If the pixels change after preview, review them again. For sensitive content, discard the capture and collect a sanitized fixture image. Existing portable screenshots remain available while a new capture is pending. If workbook edits block publication, the approval stays private and **Retry** resumes the write after the conflict is resolved.

Respect real model, delegation, application-use and included-usage capability. If fewer specialists are available, schedule the same review disciplines sequentially and report actual participation. If the application cannot be launched or controlled, identify the runtime coverage gap and complete useful source and automated checks that remain possible. Report allowance exhaustion, errors and interruption with the outstanding coverage preserved. Resume only through a deliberate user action.

### Snapshot exclusions

In **Test → Configure review**, enter one literal project-relative path per line for project-specific credentials and private state. A folder path covers its descendants. Blueprint saves these paths in private per-project configuration and applies them alongside mandatory exclusions. Matching is case-insensitive. Unlisted custom secrets can still be copied. Use a project tree with synthetic data and list each private path before review.

All review modes prepare a fresh snapshot. Continuing uses the current project exclusions and reuses prior check results only if the workbook revision and snapshot fingerprint still match. Before reviewer access, Blueprint compares the staged directories, filenames and file contents with the permitted source inventory. Invalid paths, unreadable entries, unexpected staged content and included symbolic links, multiply linked files, mounted volumes or special files block review. Add the affected project-relative entry to the exclusion list or prepare a readable synthetic fixture and retry.

## Proposed delivery sequence

| Phase | Deliverable and validation |
| --- | --- |
| 1. Test run and isolation | Add the Test inspector, Full product review action and review-specific session lifecycle. Verify with a disposable project that an actual managed review can run, report activity and stop, with source and private user state preserved. |
| 2. Specialist coverage and native/runtime checks | Reuse agent coordination, provide discovery and check assignments, support actual browser/native interaction and capture coverage for a multi-screen example. Handle shared input and reduced capability. Add focused review and useful run progress. |
| 3. Findings into Specification | Validate structured reports, implement stable finding identity and revision-checked workbook updates, and link findings to existing recommendations. Verify new findings, duplicate merging, user dismissal, classification and external-edit recovery. |
| 4. Build and retest | Integrate explicit development approval and the existing queue, verify that confirmed outstanding work is handed off, then retest a real fixed issue and one deliberately unresolved issue against a new artifact. Show comparative coverage and previous findings. |
| 5. Full native acceptance | Exercise a complete project review in the actual Blueprint interface and a representative target app. Verify compact and expanded layouts, light and dark appearance, switching projects, persisted runs, partial coverage, approval, allowance exhaustion, Stop and uncertain recovery. Run the relevant focused suites, the full regression gate and build a signed candidate for reviewed local update. |

Implementation should follow the current product audit and regression priorities. A later enhancement could offer an explicitly enabled post-Build Test run, with the same review and approval boundaries.


## Implementation and verification, 30 December 2026

The native Test inspector, separate managed review thread, persisted configuration, full/focused/retest modes, coverage records and specialist activity, finding classification and stable recommendation links are implemented. The review copies current project files into a disposable workspace with a source content fingerprint, omits common dependency and build caches and external symbolic links, requires the server to confirm a restricted writable root and excludes general temporary-directory writes. Findings use the existing scoped artifact writer and history to create `.blueprint/test-findings.md` and index it. Explicit approval uses the existing serial recommendation planner and development writer. Development completion leaves the Test finding ready for a separate retest.

- Actual managed subscription-backed review of a disposable three-file command-line project delegated to two separately reported specialists. Both investigated the real script and confirmed the required guest greeting was absent. The lead reported six of seven checks covered, one runtime finding linked to its exact confirmed requirement, and a concrete baseline (Darwin arm64, actual script and snapshot fingerprint). The portable findings document was created; the original script was byte-identical. Overall coverage was partial and reported as such.
- A second real managed review used two specialists against a disposable two-screen SwiftUI target. It confirmed the Settings card uses 4-point padding against the 16-point confirmed requirement through source inspection, and recorded four of nine checks covered. The delegated native specialist could locate the running application but Computer Use denied its access; native coverage and screenshots were correctly marked blocked. A separate real managed lead-agent probe obtained application-specific approval on the confirmed root thread and navigated Home and Settings in a synthetic target. The review mission therefore gives the lead ownership of shared native input by default when specialists cannot obtain application-use approval, while retaining explicit approval and reporting actual limitations.
- A subsequent managed Test run used the lead-owned application interaction flow and two separately reported specialists against another signed disposable two-screen SwiftUI application. Six actual app-specific approval requests were handled for the exact synthetic target. Home → Settings → Home navigation and selected accessibility labels were verified. The lead measured 32 screenshot pixels for the Home card (16 logical points) and 8 for Settings (4 logical points), confirmed the defect against the workbook requirement, and created the portable findings document. Coverage was seven of eleven; compact layouts, keyboard traversal, extended checks and running-executable hash verification remained outstanding or blocked. This is actual native target interaction using the Test session, distinct from the deterministic Blueprint interface fixture.
- An isolated native Blueprint fixture with its own project store, bundle identifier and mock server exercised the Test tab, Run test, coverage and findings, opening the generated Specification document, approving a reported defect into the existing planning/development flow, and selecting Retest. The retest recorded the defect resolved and a separate feature blocked; persisted private records reflected both results. These native interactions demonstrate the interface and lifecycle against synthetic agent/test results.
- Focused Workspace fixtures exercised replay and duplicate finding identity, snapshot/source isolation, the restricted sandbox rejection, external workbook-edit conflict recovery, partial review, retest and Stop. The final complete `./scripts/test.sh` regression passed, including the full Workspace lifecycle, dedicated product-test and workbook cases, and native WebKit rendering/network isolation. The signed `dist/Blueprint.app` candidate is 0.5.10 build 16, dated 15:16:03 UTC, with the exact source fingerprint `f386b0eb7fde9e7374edb5b82bc1a191d66c798476df645ca2beb17de66ee696`. The live managed boundary probe separately confirmed the exact test snapshot, no network, and exclusion of general temporary-directory writable roots.

The live Blueprint Test findings identified same-title identity collisions, a retest without a corresponding verified acceptance check, historic requirement citations and insufficient snapshot exclusions. The follow-up implementation uses stable finding keys, stages retest results until the terminal report has a matching passed acceptance check and identified snapshot baseline, excludes historical/proposed section citations, retains requirement fingerprints for safe recovery, and supports project-relative local-only file exclusions alongside common credential-file defaults. The focused regression verified independent same-title identities, an unverified retest remaining open, confirmed and historical citation handling, and exclusion of synthetic sensitive files. Existing Test findings remain available for the user's retest rather than being marked complete from implementation alone.

### Finding identity and retest matching

The scoped review confirmed that the current ingestion and retest paths already compare exact stable keys. Reviewer instructions now explain when to reuse a key, how to report a suspected duplicate involving two existing keys, and how to keep the key when a title changes. The focused `./scripts/test.sh workspace-product-test` fixture recorded a user priority on one finding before submitting a different finding with the same title. Reloading private state preserved distinct record identifiers and isolated evidence and decisions. Resubmitting the original key with a revised title and new evidence preserved its identifier, evidence history and priority. Separate baseline-backed retests updated only their respective keys. The managed finding remains available for a live retest.

### Retest artifact evidence

Blueprint records a product content fingerprint from the preflighted and verified Test snapshot. The fingerprint covers staged product files outside the workbook. The full snapshot fingerprint still verifies the reviewer handoff, including workbook files. Baselines are comparable under the same project exclusions.

A resolved report must identify that run's verified product fingerprint and pair with a fresh passed check for the exact stable key, using the same runtime or automated method and fingerprint. The check quotes the finding's recorded acceptance criterion and describes the reproduction steps, tested target and observed result. Reviewers exercising a runtime build record its provenance from the staged files. Missing current or conflicting identities and missing, failed or mismatched checks leave the finding and its decisions intact. A finding with an identified original artifact requires a comparable changed artifact. Historical findings saved without an original identity can resolve when the exact recorded acceptance criterion passes on a verified current artifact; the evidence explicitly records that the original artifact identity is unavailable. A failed or blocked historical acceptance check leaves the finding open. This allows a retest of repaired historical findings without claiming to have reproduced the earlier defect.

Product artifact identities use canonical 64-character hexadecimal SHA-256 digests. The importer also recognizes the exact historical CryptoKit display prefix when comparing saved or reported digests. Invalid, absent or genuinely different digests retain the existing resolution safeguards. If a completed partial review's verified resolution records were rejected during import, **Reapply saved retests** reads the exact completed managed turn and revalidates only those rejected records. It does not submit another review, establish a new artifact identity, or change unrelated findings.

The original managed finding remains available for a live retest. See [current implementation and evidence](state.md#retest-artifact-evidence-30-december-2026) for fixture results and candidate delivery.

The focused Workspace fixture uses the test runner's isolated scratch root for its mock project, review snapshots, and private evidence. Reviewers can set `TMPDIR` inside their writable snapshot before running `./scripts/test.sh workspace-product-test`. The production application continues to allocate its managed storage at the existing private temporary location.

The managed findings document is generated by Blueprint. Development agents record implementation evidence in the relevant product or status document. If external edits conflict with pending findings, **Preserve edits and retry** saves the exact edited document in a content-addressed historical workbook file, links it from the index, and performs the revision-checked findings write. Historical copies cannot establish confirmed requirements. A regular retry continues to protect unreviewed external edits.


Restoring title fallback in a disposable source copy caused the same fixture to fail at the assertion that each key retains its own same-title record.

The snapshot exclusion follow-up passed `./scripts/test.sh workspace-product-test` using disposable projects and the mock reviewer boundary. The first reviewer thread request verified that synthetic credential and private-state markers were absent and that source, workbook and literal-name controls survived. Full, focused, retest and continued runs exercised the shared handoff. Defaults applied independently in a second project, where the same custom filename remained available as a safe fixture. The configured paths survived a project switch and a reload from private storage. Invalid paths, file and directory symlinks, a hard-link alias and an injected unexpected staged file all left the reviewer-thread request count unchanged. The injected stage was removed and the original synthetic credential and private-state bytes were preserved. This verification used the Workspace workflow without opening the native inspector or starting a managed reviewer.

### Active review across projects

Once snapshot preparation releases the selected project, the same review can continue while another project is selected. Review events, requests, findings and completion remain associated with the originating project and run. Returning to the originating project restores its current progress, evidence and controls. Findings persist in private project state while away, and pending workbook writes resume when the originating project is selected with its project-bound helper. The existing serialized workbook write and single active review safeguards still apply.

The two-project Workspace fixture exercised switching during a held review, background progress and findings, restoring its pending request and controls, and completion while the other project remained selected. It checked single submission, project-specific control routing and one saved report. Native navigation during a live review remains an acceptance check for the reviewed candidate.

The implementation currently admits Test when the selected project and development queue are idle or paused. Continuing a review copies a fresh snapshot and resets prior check results if the content fingerprint or workbook revision differs. The optional post-Build Test trigger remains a later enhancement. Real managed lead-agent native interaction and runtime evidence were demonstrated through the Test session. Browser target interaction, full multi-screen coverage and the compact/dark/accessibility interaction matrix remain acceptance checks. Unavailable runtime capabilities are reported as partial coverage.

### Interrupted finding classification

Before submitting a Test review, Blueprint checkpoints the tested revision and up to 512 KiB of encoded citation evidence in private run state. It retains the workbook path, full heading ancestry, literal blocks from uniquely identified active sections, and eligible selected design decisions. Inactive, ambiguous and over-budget sections supply no authority. Live and recovered reports use the same saved evidence even if the workbook changes or the disposable snapshot is gone.

For older runs with staged requirement fingerprints, recovery may rebuild citation evidence after a fresh scan matches the tested workbook revision and each source fingerprint. Missing or unmatched evidence leaves unconfirmed findings on the existing approval path. This implements the [approved recovery finding](test-findings.md#recovered-findings-can-lose-their-confirmed-requirement-status) and preserves its original report.

The disposable Workspace fixture matched uninterrupted and restarted classification for two findings against one active requirement. It saved the first finding, observed the workbook revision change, reloaded private state, removed the snapshot, and recovered after the live requirement text changed. The recovered findings retained the original tested revision. Repeating recovery preserved finding identities, evidence and user priority. A proposed citation remained unconfirmed. A legacy run decoded without the new evidence field, confirmed a citation with matching workbook and source fingerprints, and left the late citation unconfirmed after revision drift. An oversized section was omitted within the encoded storage limit. This check used synthetic reports and private fixture state.

## Historical report and current finding scope

The Test inspector identifies the selected run by its start date and presents its coverage, report text, tested environment and technical activity together. Previous runs use **Historical report**. **Current project findings** remains tied to the project, and the historical view explains that approval acts on those current findings. Run records retain saved evidence without synthesizing historical finding snapshots.

The view suite and focused Workspace product-test suite passed. An isolated fixture switched between two dated runs with disjoint finding identifiers and distinct report text and coverage. Approving the newer current finding queued only that record, preserved the older finding and both run records, and selection of the latest run restored its heading and evidence. Compact wrapping and accessibility labels were inspected in source. Native compact rendering, keyboard traversal and VoiceOver remain unverified.

### Coverage breakdown

The selected report shows counts for passed, with issues, blocked, outstanding and inapplicable checks. Passed, with issues and inapplicable continue to count as covered.

`./scripts/test.sh inspector view` passed. The inspector fixture verified the exact text supplied to the overview for a historical report with one of each status (three of five covered, five counts summing to five) and a latest report with zero inapplicable checks (two of four covered). Native rendering of these reports remains unverified.

The Blueprint 0.5.10 build 16 candidate at `dist/Blueprint.app` was built on 30 December 2026 at 17:08:51 UTC and passed strict recursive signature verification.

### Retest comparability feedback · 31 December 2026

A live review obtained passing automated checks against the current source but the configured snapshot exclusions differed from the original findings. Blueprint correctly preserved the findings; the generic rejection gave no actionable cause. Retest configuration now displays the count of unresolved findings with different known original exclusions, and the review prompt identifies comparability for each known finding. Resolution validation retains the existing verified-artifact and exact-acceptance contract while reporting the specific failed condition. The changed-exclusion Workspace regression verified that a passing check under a different exclusion policy cannot resolve the original finding and explains the mismatch. A comparable retest may use the original reviewed exclusion policy; additional exclusions remain available for private data. Reapplying saved reports is offered only for unresolved findings whose verified saved artifact can still meet the original identity and exclusion requirements. An incompatible or unchanged artifact requires a fresh comparable review.

### Compact review configuration · 31 December 2026

Review setup shares the inspector's scrollable report surface. Run test, Check status and Stop remain pinned above it, along with the bounded live activity description. The history footer remains reachable. In a native 842 × 562-point dark fixture, expanding Configure review previously clipped the project navigation and conversation composer. The revised fixture kept both visible and allowed scrolling to every configuration field and the report. A changed-exclusion Retest preserved the open findings and explained why a new comparable review is required. A separate comparable managed current-source Retest subsequently applied the Index, adaptive contrast and Temporary Files resolutions using directly observed native operator evidence. Spoken VoiceOver remains outstanding for the duplicate-design finding.

<!-- Blueprint managed test findings SHA256 digest: c34057303ed89a8050681a52275384e16f8491a56209285147ccd2b5ed30d8f3 -->
# Test findings

Recorded product-review evidence. Outstanding confirmed work is eligible for the usual specification build. Proposed improvements and features require explicit approval; observations need investigation. Resolved and dismissed records are historical. All test results are attributed to the reviewing agents.

## Independent findings merge when they share a title

- ID: `9F706401-A8CE-4BCC-A967-B706FCEAA3D8` · Key: `test-findings-merge-by-shared-title` · Defect · Normal
- Status: Development reported complete; retest outstanding
- Area: Test findings and retests · Functionality and reliability
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/product-testing.md · Findings about the same underlying issue share one record; preserve previous evidence and user decisions when they recur.
- Observed: A report with a different stable key but the same display title can update the existing finding and inherit its recorded decisions. A retest using the incoming key then has no separate record to match.
- Expected: Independent findings keep their stable identities, evidence and decisions.
- Evidence: Sources/Blueprint/Workspace.swift:6225 and the key-only retest lookup around line 6258.
- Proposed change: Use stable keys for automatic updates and require an explicit same-issue decision for merges.
- Acceptance check: Submit two same-title findings with distinct keys and retest each. Resubmitting one key updates only its record.

## Retest can resolve a finding without an artifact baseline

- ID: `20E8A6B7-2844-403F-B587-25A0968609A8` · Key: `test-retest-accepts-unchanged-snapshot` · Defect · Normal
- Status: Development reported complete; retest outstanding
- Area: Test retest lifecycle · Functionality and reliability
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/product-testing.md · A retest on the changed artifact compares the recorded steps and acceptance check against the current result.
- Observed: A different run identifier plus a runtime or automated method qualifies a resolved retest without proving which artifact was exercised.
- Expected: A verified acceptance check on the changed artifact is required to resolve the finding.
- Evidence: Sources/Blueprint/Workspace.swift:6258–6264 and Tests/BlueprintWorkspaceTests/main.swift:1708–1714.
- Proposed change: Require artifact identity and matching acceptance evidence before changing the finding state.
- Acceptance check: Missing or unchanged artifact evidence leaves the finding open. A passing acceptance check on an identified changed artifact resolves it.

## Historical workbook text can qualify as a confirmed requirement

- ID: `B3E2F01F-2931-4C57-9316-741E29704646` · Key: `test-historical-text-confirmed-requirement` · Defect · Normal
- Status: Outstanding confirmed work
- Area: Test findings classification · Product completeness
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/product-testing.md · Existing requirements and chosen designs provide the authority for classification.
- Observed: Historical and proposed Markdown can satisfy the quote validation used to classify defects against confirmed requirements.
- Expected: Confirmed classification requires an active requirement or approved design decision.
- Evidence: Workspace.swift:5905 and 6230–6235. The superseded implementation history in product.md is among the collected Markdown.
- Proposed change: Validate the provenance and active status of cited requirements.
- Acceptance check: A quote from a historical or proposed section remains unconfirmed. An exact quote from an active requirement qualifies.
- Implementation evidence: The Workspace fixture now validates section provenance and rejects the historical citation even when the same words appear in an active section. The original managed finding awaits a live retest. See [requirement citation provenance](state.md#test-requirement-citation-provenance-30-december-2026).

## Review snapshots can include project-specific credential files

- ID: `DF0D6123-6668-4D58-840F-F9C588AFB2D1` · Key: `test-snapshot-sensitive-files` · Incomplete requirement · High
- Status: Development reported complete; retest outstanding
- Area: Test snapshot preparation · Security and privacy
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/product-testing.md · Protect user files, installed applications, private state and credentials.
- Observed: Snapshot creation copies project files that fall outside a fixed exclusion list. Secret-name exclusions cover .env and .env.* only.
- Expected: Review fixture preparation protects credential material and private state regardless of project naming conventions.
- Evidence: Sources/Blueprint/Workspace.swift:5980–5996. This review inspected the copy rules using source only.
- Proposed change: Support an explicit synthetic fixture tree or project-defined exclusions and verify them before reviewer access.
- Acceptance check: A fixture project with synthetic credentials and private artifacts outside the default environment-file patterns excludes them before snapshot access.

## Portable screenshot import relies on reviewer sanitization

- ID: `0A6AD7EA-15B1-4365-8EAB-087A09B76016` · Key: `test-screenshot-sanitization` · Needs investigation · Normal
- Status: Development reported complete; native retest outstanding
- Area: Test evidence import · Security and privacy
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/product-testing.md · Keep evidence local and concise, sanitise portable evidence, and reuse configurable Storage retention for older run details.
- Observed: A valid fixture PNG is automatically imported after scope, type and size checks. The import flow does not establish that the visual content is sanitized.
- Expected: Portable evidence should be sanitized before it is persisted.
- Evidence: Sources/Blueprint/Workspace.swift:6412–6439. No screenshot disclosure was observed.
- Proposed change: Add a review or redaction path when capture provenance is uncertain.
- Acceptance check: A synthetic image marked by the reviewer as containing private content is withheld from portable evidence until sanitized.
- Implementation evidence: New captures require private user review. The focused Workspace test withheld a synthetic private marker, rejected approval after replacement pixels changed, retained the new approval through an external workbook edit, then published exactly the approved sanitized bytes on retry. A discarded replacement preserved earlier portable evidence. The managed finding awaits a live retest. See [private screenshot review](state.md#private-test-screenshot-review-30-december-2026).

## Recovered findings can lose their confirmed requirement status

- ID: `E2694DC6-DF00-4647-98E8-B983F75DEDB5` · Key: `test-recovery-loses-requirement-provenance` · Defect · Normal
- Status: Proposed; requires product approval
- Area: Test recovery after workbook writes · Functionality and reliability
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Recovery checks the current workbook revision before reconstructing requirement text. Earlier findings writes can change that revision, leaving late findings without the original requirement context.
- Expected: Recovered findings are classified against the tested requirements.
- Evidence: Sources/Blueprint/Workspace.swift:5905,6082,6094,6230–6235 and Models.swift:2510–2512.
- Proposed change: Preserve bounded requirement provenance with the run and use it during recovery.
- Acceptance check: After a synthetic review saves one finding and is interrupted before a second, recovery classifies both against the original active requirement.

## Historical reviews show current project findings and approval actions

- ID: `C19CE721-1241-455D-95BE-28E2DF11980B` · Key: `test-history-mixes-run-and-project-findings` · Improvement · Normal
- Status: Proposed; requires product approval
- Area: Test inspector previous runs · User experience
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Older runs switch coverage and report text, but findings and approval actions remain project-wide. The report heading remains Latest report.
- Expected: The selected run and current actionable findings have distinct context.
- Evidence: Sources/Blueprint/ProductTestInspector.swift:17–24,54–66,222–233,279–293.
- Proposed change: Identify the selected run and distinguish historical evidence from actionable current findings.
- Acceptance check: With two runs that have disjoint findings, the older report is labeled and newer approval actions are clearly scoped.

## Coverage summary omits inapplicable checks

- ID: `331C6ABB-837B-4540-9C83-0722969C640E` · Key: `test-coverage-summary-omits-inapplicable` · Improvement · Low
- Status: Proposed; requires product approval
- Area: Test inspector coverage · User experience
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: The overview includes inapplicable checks in the total without showing their count.
- Expected: The breakdown reconciles the total and every result state.
- Evidence: Sources/Blueprint/ProductTestInspector.swift:169–176 and ProductTesting.swift:152–154.
- Proposed change: Show the number of inapplicable checks.
- Acceptance check: A run with one item of each status reports three of five covered and identifies all five statuses.

## Active Test review prevents switching projects

- ID: `3790ABC3-BA62-483D-9593-2FEFDE699924` · Key: `test-active-run-blocks-project-switch` · Incomplete requirement · Normal
- Status: Outstanding confirmed work
- Area: Test workspace project navigation · Product completeness
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/product-testing.md · Navigation between tabs or projects preserves the run and its recorded results.
- Observed: The documented implementation permits project switches after a review terminates and applies a single-active-project restriction while it runs.
- Expected: A review continues and retains results while the user navigates between projects.
- Evidence: .blueprint/product-testing.md:18–23 and 117. Native interaction remains outstanding.
- Proposed change: Preserve run identity and routing when the user selects another project.
- Acceptance check: Start a review in project A, switch to B, then return to A. Its running state, progress and results remain available and attributed to A.

## README omits Python 3 from source-build prerequisites

- ID: `8A183038-1905-4AF1-8BFF-FAB4EF5D33B1` · Key: `readme-build-python-prerequisite` · Defect · Normal
- Status: Outstanding confirmed work
- Area: README Get started · Documentation and delivery
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: The README lists Swift, Apple development tools, Rust and Cargo for a source build.
- Expected: The prerequisites include Python 3 because the default build invokes it.
- Evidence: README.md:156, scripts/build.sh:10 and docs/getting-started.md:15.
- Proposed change: Add Python 3 to the README prerequisites.
- Acceptance check: The README lists Python 3 before the default build command and agrees with the getting-started guide.

## Queue guide incorrectly requires reapproval after workbook edits

- ID: `09B59604-1428-4C6C-8FD0-2226D31E560A` · Key: `guide-queue-workbook-drift` · Defect · Normal
- Status: Outstanding confirmed work
- Area: Getting started development queue · Documentation and delivery
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/task-queue.md · Workbook changes, including design and progress updates, do not invalidate an explicitly approved task brief.
- Observed: The guide says the queue pauses when specifications change and prompts approval of changed specification or design HTML.
- Expected: Workbook changes preserve the reviewed brief. Approved image and installation target checks still apply.
- Evidence: docs/getting-started.md:200,204 and .blueprint/task-queue.md:13,17.
- Proposed change: Update the queue and troubleshooting instructions to match dispatch policy.
- Acceptance check: The guide describes workbook edits, changed approved images and invalid reviewed installation targets distinctly.

## Swift event backlog has no aggregate limit

- ID: `15A0F1BD-FA9D-4BFD-ACCD-AC30B358D72F` · Key: `relay-no-aggregate-inbound-backlog-limit` · Needs investigation · Normal
- Status: Needs investigation
- Area: Relay and Build activity · Performance and reliability
- Tested workbook revision: `059b945ac377`
- Verification method: Source (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Incoming decoded events accumulate asynchronously while delivery is deliberately drained in small batches. Peak memory under prolonged production is unmeasured.
- Expected: Sustained event delivery has a measured resource envelope and preserves critical event order.
- Evidence: Sources/Blueprint/Protocol.swift:116–130,212–223,300–341. Existing load fixtures are finite.
- Proposed change: Measure prolonged synthetic events and evaluate backpressure or bounded coalescing if needed.
- Acceptance check: Report peak resident memory and terminal-event latency during prolonged production, with approval, reply and terminal events delivered once in order.

## Workbook commits have a gap after the final conflict check

- ID: `755D818A-4A68-405E-9D52-CEE9AE5E099D` · Key: `workbook-concurrent-edit-commit-gap` · Verified in Rust fixtures · Normal
- Status: Implemented and verified in disposable Rust fixtures
- Area: Specification save and undo · Functionality and reliability
- Tested workbook revision: `059b945ac377`
- Verification method: Synchronized Rust fixtures, before and after the repair
- Requirement: [Safe application preserves user work and rejects stale edits](product.md#workbook-lifecycle-and-optimisation).
- Original source observation: Existing-file replacement checks the fingerprint before rename, and undo removal checks it before unlink. These are separate operations. No lost edit was reproduced.
- Expected: A concurrent external edit remains recoverable or is reported as a conflict.
- Reproduced: A writer acknowledged its edit after the last pathname validation and before the commit syscall. The old save reported success and left replacement bytes. The old undo reported success and left the file absent.
- Implemented: The helper moves the live entry to an exclusive same-directory recovery name and validates that captured revision through the pinned directory. Save publishes exclusively. On conflict, the helper restores exclusively or reports the recovery path if an editor already occupies the original name. Parent identity and no-follow checks still apply. A process interruption can leave a sibling recovery file and a temporarily absent original path.
- Verification: All 20 Rust tests passed. Both synchronized fixtures now return a conflict, retain the exact external bytes at the original path and leave no staging files. Additional fixtures verified recovery when the original name is recreated and restoration of a late symlink without following it. Existing revision, undo, parent identity and hard-link checks passed. Fixtures never used live workbook files.
- Coverage boundary: This verifies pathname commits and edits completed before capture. It does not establish coordination with external processes that continue writing through already-open descriptors after capture.
- Candidate: Blueprint 0.5.10 build 16 published at 16:21:13 UTC in `dist/Blueprint.app`. Strict recursive signature verification passed. Source fingerprint `9ad64be597965826c0e5fcdbc3fde4040a9c58ce208242cf3a3ac176b3af572e`.

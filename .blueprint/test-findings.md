<!-- Blueprint managed test findings SHA256 digest: 57ea22460969c45456eea77da218fdcd1cac8e2bc48f99c527966a97478348cc -->
# Test findings

Recorded product-review evidence. Outstanding confirmed work is eligible for the usual specification build. Proposed improvements and features require explicit approval; observations need investigation. Resolved and dismissed records are historical. All test results are attributed to the reviewing agents.

## Independent findings merge when they share a title

- ID: `9F706401-A8CE-4BCC-A967-B706FCEAA3D8` · Key: `test-findings-merge-by-shared-title` · Defect · Normal
- Status: Resolved by reported retest
- Area: Test findings and retests · Functionality and reliability
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product-testing.md · Findings about the same underlying issue share one record; preserve previous evidence and user decisions when they recur.
- Observed: A report with a different stable key but the same display title can update the existing finding and inherit its recorded decisions. A retest using the incoming key then has no separate record to match.
- Expected: Independent findings keep their stable identities, evidence and decisions.
- Evidence: Both stable keys retained independent identity, evidence and retest state in the Workspace fixture. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Use stable keys for automatic updates and require an explicit same-issue decision for merges.
- Acceptance check: Submit two same-title findings with distinct keys and retest each. Resubmitting one key updates only its record.

## Retest can resolve a finding without an artifact baseline

- ID: `20E8A6B7-2844-403F-B587-25A0968609A8` · Key: `test-retest-accepts-unchanged-snapshot` · Defect · Normal
- Status: Resolved by reported retest
- Area: Test retest lifecycle · Functionality and reliability
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product-testing.md · A retest on the changed artifact compares the recorded steps and acceptance check against the current result.
- Observed: A different run identifier plus a runtime or automated method qualifies a resolved retest without proving which artifact was exercised.
- Expected: A verified acceptance check on the changed artifact is required to resolve the finding.
- Evidence: The running Workspace fixture accepted changed identified source with passing evidence and rejected missing or unchanged evidence. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Require artifact identity and matching acceptance evidence before changing the finding state.
- Acceptance check: Missing or unchanged artifact evidence leaves the finding open. A passing acceptance check on an identified changed artifact resolves it.

## Historical workbook text can qualify as a confirmed requirement

- ID: `B3E2F01F-2931-4C57-9316-741E29704646` · Key: `test-historical-text-confirmed-requirement` · Defect · Normal
- Status: Resolved by reported retest
- Area: Test findings classification · Product completeness
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product-testing.md · Existing requirements and chosen designs provide the authority for classification.
- Observed: Historical and proposed Markdown can satisfy the quote validation used to classify defects against confirmed requirements.
- Expected: Confirmed classification requires an active requirement or approved design decision.
- Evidence: The Workspace ingestion and workbook publication assertions passed. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Validate the provenance and active status of cited requirements.
- Acceptance check: A quote from a historical or proposed section remains unconfirmed. An exact quote from an active requirement qualifies.

## Review snapshots can include project-specific credential files

- ID: `DF0D6123-6668-4D58-840F-F9C588AFB2D1` · Key: `test-snapshot-sensitive-files` · Incomplete requirement · High
- Status: Resolved by reported retest
- Area: Test snapshot preparation · Security and privacy
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product-testing.md · Protect user files, installed applications, private state and credentials.
- Observed: Snapshot creation copies project files that fall outside a fixed exclusion list. Secret-name exclusions cover .env and .env.* only.
- Expected: Review fixture preparation protects credential material and private state regardless of project naming conventions.
- Evidence: Configured custom private paths were excluded in the synthetic Workspace handoff. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Support an explicit synthetic fixture tree or project-defined exclusions and verify them before reviewer access.
- Acceptance check: A fixture project with synthetic credentials and private artifacts outside the default environment-file patterns excludes them before snapshot access.

## Portable screenshot import relies on reviewer sanitization

- ID: `0A6AD7EA-15B1-4365-8EAB-087A09B76016` · Key: `test-screenshot-sanitization` · Needs investigation · Normal
- Status: Resolved by reported retest
- Area: Test evidence import · Security and privacy
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product-testing.md · Keep evidence local and concise, sanitise portable evidence, and reuse configurable Storage retention for older run details.
- Observed: A valid fixture PNG is automatically imported after scope, type and size checks. The import flow does not establish that the visual content is sanitized.
- Expected: Portable evidence should be sanitized before it is persisted.
- Evidence: The Workspace fixture verified withholding and exact-pixel approval and publication. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Add a review or redaction path when capture provenance is uncertain.
- Acceptance check: A synthetic image marked by the reviewer as containing private content is withheld from portable evidence until sanitized.

## Recovered findings can lose their confirmed requirement status

- ID: `E2694DC6-DF00-4647-98E8-B983F75DEDB5` · Key: `test-recovery-loses-requirement-provenance` · Defect · Normal
- Status: Resolved by reported retest
- Area: Test recovery after workbook writes · Functionality and reliability
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Recovery checks the current workbook revision before reconstructing requirement text. Earlier findings writes can change that revision, leaving late findings without the original requirement context.
- Expected: Recovered findings are classified against the tested requirements.
- Evidence: Recovered classifications matched uninterrupted classifications for the two findings. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Preserve bounded requirement provenance with the run and use it during recovery.
- Acceptance check: After a synthetic review saves one finding and is interrupted before a second, recovery classifies both against the original active requirement.

## Historical reviews show current project findings and approval actions

- ID: `C19CE721-1241-455D-95BE-28E2DF11980B` · Key: `test-history-mixes-run-and-project-findings` · Improvement · Normal
- Status: Resolved by reported retest
- Area: Test inspector previous runs · User experience
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Older runs switch coverage and report text, but findings and approval actions remain project-wide. The report heading remains Latest report.
- Expected: The selected run and current actionable findings have distinct context.
- Evidence: Report selection headings and approval target isolation passed in Workspace. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Identify the selected run and distinguish historical evidence from actionable current findings.
- Acceptance check: With two runs that have disjoint findings, the older report is labeled and newer approval actions are clearly scoped.

## Coverage summary omits inapplicable checks

- ID: `331C6ABB-837B-4540-9C83-0722969C640E` · Key: `test-coverage-summary-omits-inapplicable` · Improvement · Low
- Status: Resolved by reported retest
- Area: Test inspector coverage · User experience
- Tested workbook revision: `2e1243d5c68c`
- Verification method: Automated (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: The overview includes inapplicable checks in the total without showing their count.
- Expected: The breakdown reconciles the total and every result state.
- Evidence: The staged inspector fixture passed the full five-status acceptance criterion. The original artifact identity is unavailable. Native presentation was not exercised. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Show the number of inapplicable checks.
- Acceptance check: A run with one item of each status reports three of five covered and identifies all five statuses.

## Active Test review prevents switching projects

- ID: `3790ABC3-BA62-483D-9593-2FEFDE699924` · Key: `test-active-run-blocks-project-switch` · Incomplete requirement · Normal
- Status: Resolved by reported retest
- Area: Test workspace project navigation · Product completeness
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product-testing.md · Navigation between tabs or projects preserves the run and its recorded results.
- Observed: The documented implementation permits project switches after a review terminates and applies a single-active-project restriction while it runs.
- Expected: A review continues and retains results while the user navigates between projects.
- Evidence: The two-project Workspace navigation and background result assertions passed. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Preserve run identity and routing when the user selects another project.
- Acceptance check: Start a review in project A, switch to B, then return to A. Its running state, progress and results remain available and attributed to A.

## README omits Python 3 from source-build prerequisites

- ID: `8A183038-1905-4AF1-8BFF-FAB4EF5D33B1` · Key: `readme-build-python-prerequisite` · Defect · Normal
- Status: Resolved by reported retest
- Area: README Get started · Documentation and delivery
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: The README lists Swift, Apple development tools, Rust and Cargo for a source build.
- Expected: The prerequisites include Python 3 because the default build invokes it.
- Evidence: The staged README and getting-started guide passed the prerequisite and ordering assertions. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Add Python 3 to the README prerequisites.
- Acceptance check: The README lists Python 3 before the default build command and agrees with the getting-started guide.

## Queue guide incorrectly requires reapproval after workbook edits

- ID: `09B59604-1428-4C6C-8FD0-2226D31E560A` · Key: `guide-queue-workbook-drift` · Defect · Normal
- Status: Resolved by reported retest
- Area: Getting started development queue · Documentation and delivery
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/task-queue.md · Workbook changes, including design and progress updates, do not invalidate an explicitly approved task brief.
- Observed: The guide says the queue pauses when specifications change and prompts approval of changed specification or design HTML.
- Expected: Workbook changes preserve the reviewed brief. Approved image and installation target checks still apply.
- Evidence: The staged queue guide passed all three distinct case assertions. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Update the queue and troubleshooting instructions to match dispatch policy.
- Acceptance check: The guide describes workbook edits, changed approved images and invalid reviewed installation targets distinctly.

## Swift event backlog has no aggregate limit

- ID: `15A0F1BD-FA9D-4BFD-ACCD-AC30B358D72F` · Key: `relay-no-aggregate-inbound-backlog-limit` · Needs investigation · Normal
- Status: Resolved by reported retest
- Area: Relay and Build activity · Performance and reliability
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Incoming decoded events accumulate asynchronously while delivery is deliberately drained in small batches. Peak memory under prolonged production is unmeasured.
- Expected: Sustained event delivery has a measured resource envelope and preserves critical event order.
- Evidence: The sustained staged relay fixture passed with 11,075,584 bytes peak Swift-process resident memory and 7.7 ms terminal latency. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Measure prolonged synthetic events and evaluate backpressure or bounded coalescing if needed.
- Acceptance check: Report peak resident memory and terminal-event latency during prolonged production, with approval, reply and terminal events delivered once in order.

## Workbook commits have a gap after the final conflict check

- ID: `755D818A-4A68-405E-9D52-CEE9AE5E099D` · Key: `workbook-concurrent-edit-commit-gap` · Needs investigation · Normal
- Status: Resolved by reported retest
- Area: Specification save and undo · Functionality and reliability
- Tested workbook revision: `3fde8d6e6f11`
- Verification method: Automated (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Existing-file replacement checks the fingerprint before rename, and undo removal checks it before unlink. These are separate operations. No lost edit was reproduced.
- Expected: A concurrent external edit remains recoverable or is reported as a conflict.
- Evidence: Both staged Rust commit-window tests passed with conflict reporting and preserved concurrent edits. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Evaluate recoverable preservation of changes made during commit.
- Acceptance check: A synchronized disposable regression verifies concurrent save and undo edits survive or surface a conflict.

## Integration guide describes the unreadable-workbook policy as undecided

- ID: `F8E54D88-9AA9-4662-93FD-4351DEA255E3` · Key: `integration-guide-unreadable-workbook-policy` · Defect · Low
- Status: Resolved by reported retest
- Area: General Build and workbook warnings · Documentation
- Tested workbook revision: `2e1243d5c68c`
- Verification method: Automated (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: The integration guide says it remains open whether unreadable specification files should block development.
- Expected: Readers can tell when unreadable workbook files block a general build and how scoped work differs.
- Evidence: Staged integration guide passed the full wording check. Original artifact identity is unavailable. The original artifact identity is unavailable; the recorded acceptance check passed on the verified current artifact.
- Proposed change: Update the integration guide to describe the current general-build rule and label the earlier open discussion as historical.
- Acceptance check: The integration guide states that unreadable workbook files block general builds and distinguishes the policy for scoped work.

## An unverified open retest can reopen a resolved finding

- ID: `6C5E202E-BEFB-44B6-A353-149B20FB5527` · Key: `test-open-retest-lacks-evidence-validation` · Defect · Normal
- Status: Resolved by reported retest
- Area: Test retest handling · Security and privacy
- Tested workbook revision: `637f0bad269d`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product-testing.md · Test workspace → Findings and the living specification · Mark verified fixes resolved, keep failed or blocked retests open, and reopen previously resolved findings when evidence establishes a regression.
- Observed: The open branch clears the resolution and can return completed work to pending even when the record has no verified artifact or failing acceptance check.
- Expected: Reopen a resolved finding when evidence establishes a regression.
- Evidence: The staged Workspace Product Test regression passed all six open-retest evidence scenarios, stable-key identity checks and persisted lifecycle assertions on the comparable changed artifact.
- Proposed change: Require matching regression evidence before reopening a resolved finding.
- Acceptance check: An observation-only or mismatched-artifact open retest preserves the resolved state. A failing acceptance check on an identified artifact reopens exactly the corresponding finding.

## Workbook Index link misses the private screenshot review section

- ID: `27799DEA-A920-43B0-9D1E-C264CD32D7E7` · Key: `workbook-private-screenshot-anchor-stale` · Defect · Low
- Status: Resolved by reported retest
- Area: Workbook Index navigation · Documentation and delivery
- Tested workbook revision: `6ebd8c805f97`
- Verification method: Runtime (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: The current link has a single hyphen before the date. The staged resolver returns no heading for that fragment.
- Expected: The link resolves to the private screenshot review heading.
- Evidence: Earlier native click and scroll evidence is attributed to the build 29-derived fixture. The current workbook bytes and build identity differ.
- Proposed change: Correct the current Index fragment to match the portable heading resolver.
- Acceptance check: The current Index link opens state.md and scrolls to the private Test screenshot review heading.

## Release guides overstate the Intel gate and omit ZIP delivery

- ID: `61FE0B1C-BD63-4C1C-A757-FC4FEF6A2171` · Key: `release-guide-overstates-intel-regression-gate` · Defect · Low
- Status: Resolved by reported retest
- Area: GitHub release instructions · Documentation and delivery
- Tested workbook revision: `637f0bad269d`
- Verification method: Automated (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Getting started and Build & Install describe full regression on both architectures and disk images. The workflow runs the full suite on Apple silicon, selects a subset on Intel and accepts a ZIP fallback.
- Expected: The guides match the test gates and package variants in the workflow.
- Evidence: Both original guides passed the exact release-documentation acceptance assertions against the staged workflow. Independent hashing confirmed a comparable changed artifact with the original empty custom exclusion policy.
- Proposed change: Update the two guides to describe actual architecture-specific gates and alternate archive delivery.
- Acceptance check: Both guides state the full Apple silicon gate, focused Intel coverage, disk image or ZIP delivery, and checksums.

## Design picker gives distinct concepts identical labels

- ID: `F40B2B37-2736-48C9-8B0D-AEC8D6DB11ED` · Key: `design-picker-duplicate-concept-names` · Defect · Normal
- Status: Outstanding confirmed work
- Area: Viewing design picker · User experience
- Tested workbook revision: `a039bcee1902`
- Verification method: Observation (agent-reported)
- Requirement: .blueprint/ui-polish.md · Blueprint interface polish — implementation specification → P1 — Daily workspace → 13. Designs as a visual review workspace · Use design source filename/path in secondary details to disambiguate duplicates.
- Observed: Two nested designs with the same immediate folder name use the same picker title. Relative paths appear on cards and rows but are hidden tags in the picker.
- Expected: Each duplicate concept is distinguishable in the picker.
- Evidence: Spoken VoiceOver remains unverified. Passing pure inspector checks do not satisfy the native acceptance criterion.
- Proposed change: Use relative paths to disambiguate duplicate picker labels and accessibility names.
- Acceptance check: With two same-named nested concepts, both paths are identifiable visually and with VoiceOver, and either preview can be opened without changing selected design.

## Workbook pending-review text uses fixed cobalt in both appearances

- ID: `4CC9286D-047A-4E0B-B193-2B315F6B7AC0` · Key: `workbook-review-status-fixed-cobalt` · Improvement · Normal
- Status: Resolved by reported retest
- Area: Workbook review status · Accessibility
- Tested workbook revision: `6ebd8c805f97`
- Verification method: Runtime (agent-reported)
- Requirement: .blueprint/branding.md · Blueprint brand identity → Reference colour palette · Use the appearance-specific accents above.
- Observed: The Workbook pending-review text uses a fixed accent. The design defines separate light and dark accents. Native text contrast has not been measured.
- Expected: Status text remains readable in each supported appearance and follows the adaptive palette.
- Evidence: Both recorded contrast measurements passed on the earlier operator fixture. No rendered measurement establishes the criterion for the staged artifact.
- Proposed change: Use an adaptive foreground for the pending-review status.
- Acceptance check: A pending-review fixture shows an appearance-appropriate foreground with at least 4.5:1 contrast on its actual light and dark backgrounds.

## Temporary Files reports zero usage when enumeration fails

- ID: `8A08C0F6-9223-4AA3-95DE-CA887378BA65` · Key: `temporary-files-scan-failure-shows-empty` · Defect · Normal
- Status: Resolved by reported retest
- Area: Temporary Files inventory · Functionality and reliability
- Tested workbook revision: `6ebd8c805f97`
- Verification method: Runtime (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: A directory enumeration error becomes an empty inventory and the view presents an empty-state message and zero measured usage.
- Expected: A failed scan exposes that usage is unavailable and allows recovery.
- Evidence: All three native states were observed by the operator on the earlier fixture. Build 32 Refresh behavior remains unverified.
- Proposed change: Carry a failed scan state through to the view and retain the Refresh action.
- Acceptance check: An unavailable fixture scratch root displays a scan error and unavailable usage. Refresh after recovery shows the measured inventory, and a successfully scanned empty root still shows the empty state.

## Build shortcut presents historical workbook totals as current

- ID: `4217F967-625F-4A79-9A12-0E00BBBADC6A` · Key: `workbook-build-shortcut-undated-coverage` · Defect · Normal
- Status: Development reported complete; retest outstanding
- Area: Build · Workbook shortcut · Product testing
- Tested workbook revision: `a039bcee1902`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/product.md · Build Blueprint — a creative AI planning and development workspace → 5. Living specification on the filesystem → Workbook lifecycle and optimisation · Distinguish historical coverage and later document edits from current defects.
- Observed: The Build shortcut shows 25/25 reported and 13 to review without dating the counts. The Workbook overview identifies them as last-general-build totals.
- Expected: The shortcut identifies the source of the counts and scoped follow-up results remain separately attributable.
- Evidence: BuildInspector.swift:629–638 renders the stored totals. Inspector.swift:1534–1552 already explains their historical scope. Models.swift:1465 gates coverage recording by general-build turn identity.
- Proposed change: Label the shortcut as coverage from the last general build and show scoped follow-up state separately where relevant.
- Acceptance check: Seed 25 reported, 13 outstanding documents and 20 open checks. Run one scoped follow-up. The shortcut still identifies the original totals as last-general-build coverage, and the Workbook overview retains the original report and shows the scoped result separately.

## Workbook follow-up loses its blocker and reuses the old brief

- ID: `5744C2DE-80E0-47B7-B8C2-439891050463` · Key: `workbook-scoped-follow-up-retry-forgets-blocker` · Defect · High
- Status: Development reported complete; retest outstanding
- Area: Workbook · Work to review · Product testing
- Tested workbook revision: `a039bcee1902`
- Verification method: Source (agent-reported)
- Requirement: .blueprint/product.md · Build Blueprint — a creative AI planning and development workspace → 5. Living specification on the filesystem → Workbook lifecycle and optimisation · During development, record verified completed work, partial results, blockers and outstanding checks in the relevant documents.
- Observed: A blocked scoped attempt re-exposes Add to queue. The approved brief can repeat the same evidence and manual blocker. A completed follow-up label also disappears once another task replaces the latest run.
- Expected: Each scoped attempt remains visible against its original report and document, with the blocker and evidence available before approving a retry.
- Evidence: Workspace.swift:3527–3549 checks only queued items and the latest run and recognizes terminal success only. Workspace.swift:4033 replaces that run. Models.swift:1574 preserves a conversation report but the workbook row does not read it. Operator reported a repeated inspector pass and unchanged spoken VoiceOver blocker.
- Proposed change: Show attributed scoped attempt history on the workbook row and include the previous outcome and remaining evidence prerequisites in the explicit retry review.
- Acceptance check: Block a scoped follow-up after a passing automated check and an unavailable spoken check. After another scoped task and relaunch, the original row still shows its attempt, passing evidence and manual blocker. A deliberate retry carries that context, requires approval and preserves the historical totals and existing queue order.

## Workbook gives manual-only and actionable follow-ups the same queue action

- ID: `EA07E8B8-7426-40DC-99E7-E1ADAD2B4E47` · Key: `workbook-follow-up-actionability-undifferentiated` · Improvement · Normal
- Status: Development reported complete; retest outstanding
- Area: Workbook · Work to review · Product testing
- Tested workbook revision: `a039bcee1902`
- Verification method: Source (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Every unresolved document without a recognized current attempt offers Add to queue. A spoken-only requirement is presented like a confirmed implementation gap.
- Expected: The overview makes actionable development and operator-dependent evidence distinguishable before approval.
- Evidence: Inspector.swift:1577–1616 filters only on needsFollowUp and renders the same action. Models.swift:2349–2351 has no separate manual state. The saved workbook lists spoken VoiceOver across interface, Test and audit entries.
- Proposed change: Label manual prerequisites and give actionable work prominence in the overview while preserving explicit approval and the existing queue order.
- Acceptance check: With a manual-only blocker and a confirmed fixable gap, the overview labels both prerequisites, surfaces the fixable gap and preserves the manual check as outstanding. Existing queued tasks retain order and Run next only dispatches the first approved entry.

## Verification counter drops an explicitly propagated test exit status

- ID: `D46873C3-4088-4A73-8DDF-66BDF2DCFA65` · Key: `verification-loses-propagated-exit-status` · Defect · High
- Status: Development reported complete; retest outstanding
- Area: Build · Verification evidence · Engineering
- Tested workbook revision: `a039bcee1902`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product.md · Build Blueprint — a creative AI planning and development workspace → 7. Building from the specification → Monitoring · Count success only when a completed command reports zero and its shell structure requires the check to have run successfully.
- Observed: The classifier excludes a test that saves its exit status and exits with that value even when the completed command carries exit zero.
- Expected: A narrowly attributable wrapper is counted and confirmed when its recorded exit is zero.
- Evidence: The extracted production classifier from Models.swift:1815–2035 returned recognized=false for ./scripts/test.sh inspector; result=$?; exit "$result" with recorded exits 0 and 1. A masked failure control remained unconfirmed.
- Proposed change: Recognize only attributable status propagation and preserve recorded exit evidence through the Build and routine projections.
- Acceptance check: Replay that exact wrapper with exit 0, exit 1 and absent status through live and recovered activity. Count all as recognized, confirm only completed exit 0, and keep masked failures unconfirmed.

## Strict signature verification disappears when the target is a quoted variable

- ID: `426350F7-DCEF-4CB0-813D-0A425CAA02F0` · Key: `verification-omits-runtime-path-arguments` · Defect · Normal
- Status: Development reported complete; retest outstanding
- Area: Build · Verification evidence · Engineering
- Tested workbook revision: `a039bcee1902`
- Verification method: Automated (agent-reported)
- Requirement: .blueprint/product.md · Build Blueprint — a creative AI planning and development workspace → 7. Building from the specification → Monitoring · In Build activity and routine evidence, recognize verification by executable and action, including supported shell wrappers and setup.
- Observed: Strict codesign verification with a quoted variable target is omitted even though the executable and action are literal.
- Expected: A quoted target argument preserves recognition of the literal verification action.
- Evidence: Production-classifier probe with /usr/bin/codesign --verify --deep --strict "$candidate" and exit 0 gave false/false. The same command with literal Candidate.app gave true/true. Models.swift:1886–1930 rejects dollar expansion during tokenization.
- Proposed change: Support a simple quoted target variable in an argument position while retaining conservative classification for dynamic executables and flags.
- Acceptance check: Replay literal and quoted variable targets with exit 0, exit 1 and absent status. Both forms produce the same recognition and confirmation results. Dynamic executable and masked-failure cases remain unconfirmed.

## Build verification totals change with inspector width

- ID: `FCDA4669-133E-4C2D-B163-BA5882FEE9D2` · Key: `verification-count-varies-with-inspector-width` · Defect · Normal
- Status: Development reported complete; retest outstanding
- Area: Build · Compact and expanded evidence summary · Product testing
- Tested workbook revision: `a039bcee1902`
- Verification method: Source (agent-reported)
- Requirement: No confirmed requirement cited
- Observed: Compact mode can show 0 of 1 for a failed-only check while expanded mode hides it. A completed inspection-only command can show 0 of 0 only in expanded mode.
- Expected: The same activity produces equivalent verification totals at both widths.
- Evidence: BuildInspector.swift:1283–1290 uses completedCommands to show the totals. BuildInspector.swift:1320–1332 uses recognizedChecks in compact mode.
- Proposed change: Use the same recognized-check condition in both layouts and retain independent recorded failure counts.
- Acceptance check: Switch between compact and expanded widths using a failed-only check, a successful inspection-only command and a mixed run. Both widths show identical meaningful verification totals and preserve access to the raw failure rows.

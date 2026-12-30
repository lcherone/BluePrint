# Test workspace

**Status:** Proposed product plan, 30 December 2026. Review alongside the existing [product requirements](product.md) and [product and engineering audit](product-audit-2026-12-30.md) before implementing. This extends Blueprint's existing specialist and recommendation workflows.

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

Use the existing [recommendation lifecycle](next-steps.md) and [workbook lifecycle](product.md#workbook-lifecycle-and-optimisation). Provide durable, human-readable findings in the tested project's workbook, discoverable from Specification and the next planning handoff. Keep one indexed Test findings document by default, with separate supporting files only where necessary. Existing requirements and chosen designs provide the authority for classification.

Each actionable finding records a stable identifier, title, discipline, affected screen or requirement, category (defect, incomplete requirement, improvement, or new feature), impact and priority, observed behavior, expected behavior, reproduction steps or rationale, evidence references, tested revision, proposed change and a concrete acceptance check. Store its lifecycle and link to any corresponding recommendation, task or requirement. Findings about the same underlying issue share one record; preserve previous evidence and user decisions when they recur.

- As the lead confirms findings, automatically append or update them in the Test findings document using the existing scoped, revision-checked workbook writer. Verified defects and missing behavior against confirmed requirements become outstanding work against those requirements. Suggestions and new features appear as proposed improvements awaiting product approval. An unconfirmed observation remains clearly marked for investigation.
- The Test tab links directly to each finding's entry. The user can approve a proposed improvement into the appropriate requirements or interface document. Reuse the existing explicit approval and serial development queue for implementing a specific finding or the reviewed set. General Build picks up outstanding confirmed specification work under its existing authorization. Dismissal, scope changes and conflicting product decisions remain visible and durable. The approval view identifies exactly which items it will authorize.
- After implementation, retain the linked finding and development evidence. A retest on the changed artifact compares the recorded steps and acceptance check against the current result. Mark verified fixes resolved, keep failed or blocked retests open, and reopen previously resolved findings when evidence establishes a regression. The next general review can also rediscover them.
- Reconcile findings with workbook optimisation so resolved entries can leave active outstanding work while enduring requirements and necessary verification remain traceable. Consolidate repeated audits without creating a growing collection of nearly identical plans. If another writer or an external edit changes the findings document, preserve confirmed results privately until the checked workbook merge can be completed and show the pending write in Test.

This makes the loop useful without requiring the user to copy and paste reports: **Run test → findings appear in Specification → review or Build confirmed work → Retest**.

## Integration and isolation

Use the existing managed Codex session and reported specialist events. An explicit Test action authorizes investigation of the selected project and scoped recording of findings. Implement reviewer-specific task instructions and enforced boundaries distinct from the implementation mission. Build and launch in reusable safe test fixtures or disposable copies when writes are required for setup; use the project's authorized local test environment. Protect user files, installed applications, private state and credentials. Existing command, application-use and network approvals continue to apply. A test run cannot edit project source, install over a running application, change confirmed product decisions, deploy, or start an implementation task on its own.

Start with one coordinated Test run per project. Coordinate admission with the existing serial development writer: wait for a stable completed build or exercise a genuinely isolated recorded snapshot if a build is active. Retain bounded coverage results, findings, evidence references, the run identity and current lifecycle in private project state. Use the existing Codex history for detailed agent activity and bounded diagnostics. Keep evidence local and concise, sanitise portable evidence, and reuse configurable Storage retention for older run details. Persist enough information to recover stopped or uncertain runs without duplicating or automatically resubmitting them.

Respect real model, delegation, application-use and included-usage capability. If fewer specialists are available, schedule the same review disciplines sequentially and report actual participation. If the application cannot be launched or controlled, identify the runtime coverage gap and complete useful source and automated checks that remain possible. Report allowance exhaustion, errors and interruption with the outstanding coverage preserved. Resume only through a deliberate user action.

## Proposed delivery sequence

| Phase | Deliverable and validation |
| --- | --- |
| 1. Test run and isolation | Add the Test inspector, Full product review action and review-specific session lifecycle. Verify with a disposable project that an actual managed review can run, report activity and stop, with source and private user state preserved. |
| 2. Specialist coverage and native/runtime checks | Reuse agent coordination, provide discovery and check assignments, support actual browser/native interaction and capture coverage for a multi-screen example. Handle shared input and reduced capability. Add focused review and useful run progress. |
| 3. Findings into Specification | Validate structured reports, implement stable finding identity and revision-checked workbook updates, and link findings to existing recommendations. Verify new findings, duplicate merging, user dismissal, classification and external-edit recovery. |
| 4. Build and retest | Integrate explicit development approval and the existing queue, verify that confirmed outstanding work is handed off, then retest a real fixed issue and one deliberately unresolved issue against a new artifact. Show comparative coverage and previous findings. |
| 5. Full native acceptance | Exercise a complete project review in the actual Blueprint interface and a representative target app. Verify compact and expanded layouts, light and dark appearance, switching projects, persisted runs, partial coverage, approval, allowance exhaustion, Stop and uncertain recovery. Run the relevant focused suites, the full regression gate and build a signed candidate for reviewed local update. |

Implementation should follow the current product audit and regression priorities. Keep this plan in the workbook for review until the product direction is confirmed. A later enhancement could offer an explicitly enabled post-Build Test run, with the same review and approval boundaries.

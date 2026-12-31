# Build Blueprint — a creative AI planning and development workspace

## Mission

Build a polished, native macOS application called **Blueprint**, using Swift and Rust.

Blueprint is a conversational application builder for a developer who currently explores ideas in ChatGPT, asks ChatGPT to produce a comprehensive implementation prompt, and then manually transfers that prompt into Codex in VS Code.

Replace that disconnected process with a single application.

The user should be able to discuss an idea naturally, in exactly the way they would discuss it with a creative product partner. While the conversation develops, Blueprint maintains a real, readable, continuously evolving project specification in a user-selected local directory. The user can explore visual designs, change their mind, edit the specification, and eventually ask Blueprint to build the project using Codex. Development progress is then visible in Blueprint, while the original planning conversation remains available.

The defining promise is:

**Discuss it. Design it. Build it.**

The portable workbook in `.blueprint` is the driving specification of the application. Planning, implementation and verification must continuously keep it useful and current. Reliable discovery, build coverage and reconciliation of completed work are core product requirements. See [Workbook lifecycle and optimisation](#workbook-lifecycle-and-optimisation).

The [31 December 2026 completion audit](completion-audit-2026-12-31.md) records the confirmed corrective work, current candidate, verification and remaining acceptance across workbook navigation, delivery clarity, native experience, local installation, storage and documentation. The [30 December product and engineering audit](product-audit-2026-12-30.md) retains the original findings and criteria. Prioritise the remaining evidenced workflow defects and acceptance checks before elective feature expansion.

Do not turn this into a project management product, workflow automation engine, issue tracker, complex multi-agent platform, or replacement IDE. The primary experience must be a delightful, genuinely creative conversation that happens to produce useful project files and can hand them to a coding agent.

## Historical implementation snapshot (20 December 2026)

Superseded as a current-state inventory by [state.md](state.md). The table below retains the recorded historical evidence; present requirements and open decisions remain applicable unless explicitly revised.

The requirements below remain the product intent. This reconciliation describes the current Swift/Rust source and recorded evidence through the sustained 0.5.2 development queue round. **Live** means a real managed-account or native-app exercise; **fixture** means a deterministic server or isolated test. This review includes focused inspector, WebKit and routine-persistence tests. See [integration findings](../docs/integration.md) for the recorded runs and limitations.

| Workflow | Exists today and evidence | Partial / remaining intent |
| --- | --- | --- |
| Account and planning | Managed Codex authentication, model catalog, allowance checks, isolated ephemeral read-only planner, scoped artifact tools and locally persisted messages. Live spike and smoke tests saved planning artifacts while preserving source; alternatives without edits were exercised. [Workspace](../Sources/Blueprint/Workspace.swift), [session boundaries](../Sources/Blueprint/Models.swift), [smoke](../scripts/smoke.py). | Planning continuity after relaunch is reconstructed from bounded saved context rather than resuming a durable planner thread. During active development the conversation uses bounded recent-message previews and local saved-message search to keep concurrent planning responsive; the full rich reader returns when development ends. Creative quality across all examples in §4 remains an evaluation goal. Fresh official interactive sign-in passed in an isolated profile. Separate plan-usage client entitlement remains unverified. Actual expiry and allowance exhaustion remain event-gated. [Managed evidence](improvement-duration.md#31-december-live-managed-transport-interruption). |
| Workspace and specification | Project picker, recent projects, rename/close, restored chats and private drafts, Markdown editor, conflict review, explicit restoration of deleted documents from drafts, latest-change comparison and fingerprint-checked undo. Rust pins the selected root and provides scoped atomic writes and conditional listing; creates a handoff for an initially empty project without overwriting AGENTS.md. Live edit/relaunch evidence and [Rust boundary tests](../engine/src/main.rs), [Workspace fixtures](../Tests/BlueprintWorkspaceTests/main.swift). | §5 calls for filesystem watching/debounce. Current implementation polls every two seconds with conditional revisions/backoff and forced refresh before handoff; no native watcher. History comparison/undo covers recorded app writes, not a complete external-edit history. |
| Designs and image generation | Offline HTML/CSS preview, responsive comparison, viewport widths, stable per-concept PNG snapshots, explicit selection in interface.md, references and imported/generated raster assets. Live native design and generation evidence; [inspector tests](../Tests/BlueprintInspectorTests/main.swift). | Preview disables JavaScript and local files, including relative image assets; inline CSS/data images are supported. §6 retains the intent for safe optional interactions and authorized local design assets; neither is implemented in preview. Native image generation is available only through verified managed Codex tooling, subject to entitlement. See [interface](interface.md). |
| Planning-to-build handoff | Build button, recognized explicit phrases and `build:`/`implement:` prefixes trigger separate development. A fresh scan captures an aggregate artifact revision and a concise prompt listing Markdown documents; scoped briefs may run without a spec. A prepared fingerprint is stored separately until the server confirms the distinct build turn. Each independently approved development run starts a fresh durable workspace-write thread under verified root/network/reviewer constraints; only the authorized passes of that run share its thread. Historical live native builds used a shared thread; [Workspace](../Sources/Blueprint/Workspace.swift), [lifecycle fixtures](../Tests/BlueprintWorkspaceTests/main.swift). | Free-form implementation wording outside the recognized triggers remains planning. The revision identifies the scanned artifacts, but the prompt references live files rather than an immutable snapshot. Partial artifact warnings do not block handoff if a Markdown artifact remains or the request is explicitly scoped. A project-scoped persistent serial queue and explicit Stop, Pause, Resume and Run next only exist. Live steering remains open. Section 7's immutable revision semantics remain open. |
| Monitoring, approvals and Stop | Real activity, terminal results, searchable specialist lifecycle and move records, structured command/file-change/permission/question queue, user decisions, Stop during preparation or active turn, saved history and quiet-terminal recovery. The last confirmed handoff remains distinct from an unconfirmed build submission. Real native command approval and interruption; live standalone permission/question callbacks with experimental flags, native UI queue and stop fixtures. [Build inspector](../Sources/Blueprint/BuildInspector.swift), [Workspace fixtures](../Tests/BlueprintWorkspaceTests/main.swift). | Ordinary native permission/question callbacks depend on installed runtime configuration; their native presentation is fixture-tested. Live file-change approval UI remains unverified. During concurrent planning or image generation the Build timeline temporarily pauses rendering while activity recording and saved-history search continue. Closing Build activity search restores the previous visible row and its viewport offset when that row is still retained in the same feed. Latest continues following for readers who were already at the live tail and serves as the fallback when the anchor is unavailable. Recovery is best effort; uncertain submission blocks another writer until history is confirmed or the user explicitly resets the mapping after checking the old turn stopped. No automatic replay or continuation after reconnect. |
| Improvement routines and teams | Persisted named prompts, automatic/manual passes, minimum duration, serial continuations, local editable team/preset generator, optional Continuous swarm operating model, bundled branding and README skills. Live automatic/manual routine and specialist runs; default migration and deterministic scheduler/approval-wait tests. [Duration specification](improvement-duration.md), [routine tests](../Tests/BlueprintTests/main.swift). | Active-time policy is implemented. Native one-minute manual routine, active counter, post-minimum verification and subsequent queued handoff are recorded in state; longer active-time scheduling is covered by deterministic tests. Specialist priorities and operating roles guide the prompt within configured session capacity. Actual allocation and parallelism depend on runtime support. |
| Editor interoperability and release | Native editor launch for folder/file, copied handoff, saved history from other Codex sessions, local signed build. Recorded live editor and handoff verification; [build script](../scripts/build.sh). | Independent editor sessions are visible through supported saved records only; no live subscription/control or companion extension. Local ad-hoc signing and installation are verified; public notarization awaits distribution credentials if distribution is desired. |

**Decisions to resolve:** whether the handoff must freeze a specific revision or may continue to reference live files, and whether unreadable specification files should block it; whether live steering should be supported; whether polling satisfies the watcher intent; whether safe interactive or project-relative-asset previews remain in scope; and which concept should be the explicit current workspace design (see [interface](interface.md)). The subscription-only boundary, explicit authorization to build, portable specification and stated non-goals remain settled.

## 1. Critical constraints

- Native macOS desktop application; SwiftUI for the interface, Rust for the local backend.
- Local-first. No required hosted database, application server, remote project synchronization, or external service other than the chosen official AI integration.
- Use the user's existing ChatGPT subscription for eligible AI inference. **No separately billed API requests, paid API keys, automatic credit purchases, or paid fallback providers.**
- Distinguish included subscription usage from unlimited usage. Respect the account's actual allowance. Stop or wait when limits are reached; never switch billing modes automatically.
- Use official documented authentication and App Server interfaces. Do not scrape chatgpt.com, extract browser cookies or intercept another client's credentials, reverse-engineer hidden endpoints, or depend on unofficial injection into the VS Code extension.
- Do not recreate the ChatGPT or VS Code UI exactly. Develop a restrained, ownable Blueprint visual identity.
- The user chooses when implementation starts. A conversation about an idea is not permission to modify application code.
- Avoid unnecessary complexity, excessive documentation, approval gates and speculative infrastructure. Support explicitly configured product-improvement routines after implementation.

## 2. First: establish a working technical foundation

Before attempting the full product, inspect the repository, its AGENTS.md, installed tools, macOS environment, Swift toolchain, Rust toolchain, Codex installation, and relevant existing configuration. Do not remove or change the user's existing Codex authentication or configuration.

Read current official documentation, particularly:

- https://learn.chatgpt.com/docs/app-server
- https://developers.openai.com/siwc/quickstart
- https://developers.openai.com/siwc/token-sharing-open-source
- https://developers.openai.com/siwc/token-sharing-open-source/codex-app-server
- https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
- https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan

Verify the supported authentication path for a **local personal application**. Investigate ChatGPT-managed Codex App Server authentication where supported, and the official Sign in with ChatGPT plan-usage flow for eligible local/open-source clients. Use the supported route appropriate to the application and current account eligibility. Prefer the documented Sign in with ChatGPT flow where practical and eligible; keep the initial integration small. Do not assume an ordinary ChatGPT sign-in grants inference access, or that a new private client is automatically eligible. Never treat a listed model as proof of entitlement.

Build a minimal real integration spike demonstrating:

1. Start and communicate with a local Codex App Server over its documented transport.
2. Establish subscription-backed authentication via the documented flow, or reuse a supported existing authenticated session without copying credentials. If authentication requires interaction, present the official login flow.
3. Prove a real inference turn succeeds on the user's plan without an API key.
4. Discover supported models and reasoning options from the actual installed/server version. Select an appropriate general-purpose conversational model, if available.
5. Create, resume and distinguish separate planning and implementation sessions.
6. Stream conversational output and progress in real time.
7. Interrupt a turn and recover from a server restart without losing the selected project or session identifiers.
8. Demonstrate that a planning turn cannot modify project source code while it can propose and update an authorized specification.
9. Verify a development turn can work in an explicitly selected workspace, present required approvals, and stream file changes and command activity.

Use the current documented RPC schema or schemas generated by the installed App Server, rather than guessing RPC fields. The usual lifecycle includes initialize, initialized, thread creation/resumption, turn start, streamed notifications and terminal turn status; confirm the actual methods and payloads. A completed transport request is not necessarily a successful agent turn.

The proof must be real; mocked transport tests are useful but not proof of authentication, entitlement or live integration. If blocked by login, platform limitations, unavailable capabilities, or account eligibility, clearly report the specific blocker and build the remaining application honestly. Do not circumvent it or silently introduce metered billing.

Continue into implementation after the spike unless a material blocker requires the user's decision. Keep a short, factual integration findings note for future maintainers, not an extensive investigation report.

## 3. Product experience

### Start a project

On initial launch, show a welcoming, minimal workspace with an obvious action to start a conversation. Support both:

- New project: open Idea Studio and begin a private, resumable conversation without choosing a directory or project name. Explore alternatives, refine an idea, draft designs, or paste a complete specification. The creative partner prepares a proposed name and structured specification when the user settles on a direction. The user reviews the proposal, chosen parent and safe suggested folder name before explicitly creating a project. Preserve the conversation and original imported specification, and create the portable workbook only at commitment. Original imported versions are individually reviewable in the idea workbook; only a confirmed user action may mark one historical or restore active requirements. Changing status invalidates the proposal until it is reviewed again. See [Idea Studio](idea-studio.md).
- Existing project: choose a directory, open a previous Blueprint project or start planning changes to an existing repository.

Example root: /Users/lawrence/Projects/Verifact. This is illustrative only: always use a definable location selected through the macOS folder picker. Do not hardcode the username or project root.

The user should be able to start with something as simple as "I have an idea for a desktop testing app." Do not force a questionnaire or require architecture choices, a project scaffold, Git initialization, or a list of features before the conversation begins.

Restore saved ideas and existing projects, grouped separately in the sidebar, and reopen the last active conversation. Support closing, renaming and switching conversations without deleting files. Archive unfinished ideas from the sidebar and restore their private conversation and proposal when needed. Allow permanent removal of archived idea records after confirmation. Removing a project from the workspace hides it from the sidebar and preserves its local files and private history. Opening the same folder restores the project and conversation. Once an idea is committed, its persistent planning conversation becomes the project's conversation. Implementation starts only through an explicit development request.

### The primary workspace

Design a single logical workspace with:

- A narrow, collapsible project/sidebar area with recent projects and new project action.
- A generous central conversation area for planning, with properly rendered Markdown, code, tables, lists, images and design previews.
- A compact, collapsible contextual panel with **Specification**, **Designs**, **Build** and **Test** tabs. Do not display all metadata simultaneously.
- A simple top toolbar containing project title, connection or build status where useful, an Open in VS Code action, and appropriate build controls.

The chat is the most important element. Allocate space accordingly. Allow the contextual panel to expand for editing documents or reviewing visual designs, and collapse it entirely for focused discussion.

Support a multiline composer, appropriate keyboard shortcuts, streaming responses, interruption, attachment of screenshots and reference images, contextual answers, and copying relevant content. Pending and failed turns must be understandable, retryable and never masquerade as successful.

Make the main conversation feel comparable in quality to a modern general-purpose AI chat: readable, warm, responsive and spacious without wasting space. Avoid excessive borders, pill badges, cards, repeated section titles, decorative labels, long unstructured lists, and empty dashboard metrics.

### Agent-suggested next steps

While a development agent works, let it identify concrete opportunities and explain what would be useful to do next. Surface recommendations from the current project in the main conversation, with a reason, priority and source evidence. The user can discuss, queue, or review a specific task, or approve a recommendation for automatic planning and serial implementation. Approve all processes the open suggestions in priority order. Relevant queued items can flow into authorized continuous improvement; broader proposals need explicit review. Keep the existing project checklist and workbook aligned with actual results. See [agent-suggested next steps](next-steps.md).

### Test workspace

Provide a fourth inspector tab, **Test**, where a coordinated team of specialist agents exercises the actual project, checks all discovered product areas, investigates defects and identifies improvements across functionality, visual design, branding, user experience, accessibility, engineering and delivery. Automatically record consolidated findings in the living specification, distinguish outstanding confirmed requirements from proposals, and connect reviewed work to the existing development queue and retesting workflow. See the [Test workspace plan and implementation evidence](product-testing.md) for scope, coverage, interaction, isolation and delivery phases.

## 4. The planning intelligence: the most important feature

The user perceives that a normal ChatGPT conversation produces richer, more inventive product thinking than Codex, which tends to treat requests as engineering assignments.

Address this explicitly. Do not simply reuse a standard coding prompt with the word "planning" added. Model, instructions, context, tools, project awareness and agent harness all influence behaviour.

Separate planning and implementation as independent persistent conversations. For planning, prefer a general-purpose model available through verified subscription-backed access and suitable reasoning configuration. If the only viable provider is App Server, configure it deliberately as a planner and test the practical result. Explore an official directly authorized plan-usage inference route only if it materially improves the planning experience and is supported; it must not require separately billed API usage.

Implement a small configurable planning instruction file, with a good default equivalent to:

> You are Blueprint's creative product partner, designer and software architect. Explore the user's idea collaboratively and naturally. Do not treat every message as an engineering assignment or rush into code. Offer imaginative but practical alternatives when they help; challenge assumptions constructively; understand what makes a product distinctive; consider who uses it, why, and what the experience should feel like. Think visually about information hierarchy, layout, interactions, typography and branding. Match the user's level of detail and tone, and be direct when an idea is simple.
>
> Distinguish brainstorming, recommendations, settled requirements and deferred ideas. Do not silently promote suggestions to requirements. Maintain a concise living specification capturing the user's actual intent and confirmed or reasonably clear decisions. When a decision is still uncertain, note it as open rather than inventing an answer. If you change the specification, record only what changed and preserve decisions that remain valid.
>
> Prefer elegance, simplicity and a coherent user experience over architecture for its own sake. Do not make trivial ideas into complex systems, introduce features the user did not ask for, or force a structured discovery process. Use visual concepts, examples and sketches when useful. Ask focused questions only when they unlock a meaningful decision. Be comfortable exploring several directions without choosing one prematurely.
>
> Never modify application source code during a planning session. Do not run a development task or investigate unrelated local files. When the user explicitly asks to build, hand the current specification to the separate implementation session. Before then, discuss the idea freely, update planning artifacts and create design references where appropriate.

Do not show this internal instruction verbatim in each chat response. Make it editable under a discreet settings area. Allow lightweight project-specific additional instructions and user preferences, without requiring a full skill manager or agent management system.

The planning model must be able to read the project specification, read permitted reference assets, propose specification changes and create design mockups. Scope those capabilities to the selected project. Prefer narrow validated tool actions or structured operations over unrestricted shell access.

Enforce planner restrictions using actual application/backend boundaries, not just natural-language instructions. If the installed Codex planning mode or sandbox cannot guarantee which directories are writable, use an isolated planning workspace/read-only agent plus an app-controlled, schema-validated write mechanism. A model must never be able to bypass the boundary by hiding a command inside a document or generated preview.

Treat current development outcomes as authoritative project context when returning to planning. Store dated reports for regular development tasks and improvement passes, deduplicated by server turn; recover missing terminal outcomes when reconciling saved history. Separate historical planning discussion from current project state, including recent development results, current checklist, timing and actual build status. Refresh the isolated planner context after development advances so earlier questions do not dominate current discussion. Offer a scoped read-only development-history lookup for older reports and checklist entries. Current user intent always guides the conversation; an old requested fix may already be resolved, superseded or still genuinely open. Avoid automatic extra inference turns to summarize history.

Use one normal planning turn to discuss and return appropriate specification operations when feasible. Do not automatically create a separate billable/allowance-consuming review or summarization turn after every message. Preserve conversation continuity and relevant context using the documented session mechanism; use concise, current project context and avoid loading entire unrelated repositories or repeatedly sending all design assets.

If a chat response does not introduce any meaningful change, do not rewrite files merely to create activity.

Test planning behaviour with realistic examples:

- A vague one-sentence product idea: the AI should explore it, not scaffold code.
- A simple project: do not invent architectural complexity.
- Five competing ideas: present alternatives without committing them all.
- A request to change a settled decision: update relevant documents and retain unrelated decisions.
- A request for creative designs: offer genuinely different visual directions.
- A question about the project: respond conversationally.
- An explicit build instruction: switch to the separate development action.

Assess the quality through actual conversations, not merely checking that an instruction string exists.

## 5. Living specification on the filesystem

The specification is not one huge prompt. It is a coherent set of human-readable files in the selected project directory, accessible to Codex and any other coding agent.

A possible structure:

    project-root/
      .blueprint/
        product.md
        requirements.md
        architecture.md
        interface.md
        implementation.md
        designs/
          dashboard-a/
            preview.html
            screenshot.png
            notes.md
        assets/
      AGENTS.md
      ...existing or newly implemented application files...

This is an example, not a compulsory document hierarchy. Generate only the documents that materially help the project. For a tiny app, a single specification and concise handoff may be sufficient. Do not create empty templates or a pile of generic boilerplate.

The files should describe:

- The product's purpose, user goals and boundaries.
- Confirmed requirements and important non-goals.
- UX and visual decisions, with references to saved designs.
- Architecture and implementation decisions, when relevant.
- An actionable implementation brief, including a definition of completion appropriate to the actual project.
- Open questions and exploratory ideas, clearly separated from settled requirements.

Do not make discussing an alternative equivalent to adopting it. The user can say "I prefer option two" or "remove account registration" and the spec should change accordingly. Maintain consistent terminology and decisions across relevant files. Do not replace whole documents indiscriminately on every turn.

Write changes atomically. Validate relative paths, reject traversal and symlink escapes, protect inaccessible paths, and handle concurrent external edits without silently overwriting the user's work. Use an appropriate file watcher/debounce mechanism so manual changes in VS Code update Blueprint. Track lightweight revision information or file hashes to distinguish the current planned spec from the version handed to the developer.

Keep paginated planning reads consistent with the observed document revision. If an external edit changes the document between pages, require a fresh read from the beginning before merging changes. A rejected continuation must preserve the prior save fingerprint so a stale replacement still fails the compare-before-write check.

Provide a clean Markdown preview/editor and access to the real file. The user should see a brief status such as "Updated requirements and interface" beside the relevant conversation, not an intrusive dialog. A detailed diff can be opened on demand. Allow undo/revert for app-applied specification changes while protecting external edits.

If an existing AGENTS.md is present, do not overwrite it. Offer or safely merge a small clearly identified Blueprint reference only when appropriate and within the user's authorization. For new projects, create a concise agent instruction/handoff that directs implementation agents to the relevant specification. Do not publish secrets, local credentials or private planning-chat transcripts into Git. Keep local metadata and conversation storage separate from portable specification files.

The generated spec and handoff must be usable by another agent without Blueprint running. Provide a Copy build prompt action that generates a concise, spec-aware handoff for manual use in VS Code as a fallback.

### Workbook lifecycle and optimisation

The workbook is the durable source of confirmed product intent and outstanding implementation work. Every agent must be able to find the current requirements, relevant decisions, chosen designs, acceptance criteria and implementation status through the portable files. Chat history and recent activity supplement this context. Keep the workbook readable and useful to humans and independent coding agents.

**Discovery and coverage.** Refresh the inventory of the entire `.blueprint` directory before a general build, including Markdown files added or edited outside Blueprint and files omitted from the index or compact prompt catalogue. Inventory supporting designs and assets and retain their references. Identify active requirements and implementation plans, proposed or deferred ideas, current decisions and historical evidence, including mixed-status sections within a document. Bring newly discovered active plans into the index and build handoff. Surface ambiguous or unreadable potentially active plans for resolution. A general build must account for every active requirement or outstanding plan at its submitted revision. Agents may read exact contents on demand to keep context efficient, but must report coverage and explain any omitted, blocked or unfinished work. A complete directory scan or a successful source build alone does not establish requirement coverage.

**Planning and approval.** Update the relevant existing documents as the user confirms or revises ideas. Keep proposed, deferred and superseded work distinguishable from confirmed requirements. An externally added plan must be visible to the user and discoverable by agents without requiring manual index changes. Resolve uncertain intent before implementing it. General Build authorises implementation of the confirmed specification. Scoped Build tasks and routines retain their approved scope and may use the wider workbook for context. Workbook maintenance must never silently expand that scope or queue proposals for implementation.

**Development and reconciliation.** Before implementation, inspect the current requirements and relevant plans alongside existing code. Keep the original requirement and acceptance criteria traceable through implementation and verification. During development, record verified completed work, partial results, blockers and outstanding checks in the relevant documents. At the end of the authorised run, including its routine sequence, reconcile delivery evidence with the workbook before advancing to the next general build. Recheck affected requirements for changes made externally or during the run. Maintain a visible outstanding-work summary. A terminal success reported by an agent, a source edit or a test declaration without supporting evidence cannot by itself mark every requirement complete. Preserve unfinished work for subsequent builds and distinguish reported results from verified ones.

Coverage requires one valid declaration per submitted document. Multiple declarations for the same path leave the document unreported, including when one declaration has an invalid status or missing detail. [Regression evidence](state.md#general-build-reconciliation--30-december-2026).

On terminal completion, scan the actual workbook again and include newly discovered documents in the attributed coverage. A changed or newly added document can be reported verified or reference only with its matching final content fingerprint. Removed documents and an unavailable final inventory require review. Preserve the submitted revision and separately record the final observed revision.

For active requirements in mixed documents, record individual acceptance results with specific evidence. Use stable IDs for named open Markdown task rows in explicitly confirmed requirements sections, for example `- [ ] **REQ-01: Title**`. An originally outstanding named criterion requires its own attributed result even if the agent checks the row during the build. Missing, conflicting or unfinished criteria keep the document outstanding. The portable status and workbook overview expose individual results.

Show the open reports and individual acceptance checks at the top of the Workbook overview. Include the current requirement title and reported evidence. Put entries with confirmed development gaps first, preserving report order within each group. Label development gaps and operator prerequisites independently so mixed entries retain both. Manual-only entries show the operator step and remain outstanding. Uncertain entries offer review and require clarification before implementation. Explicit approval appends a document-scoped follow-up to the existing serial queue. Idle queues wait for the user to start them. Distinguish historical coverage and later document edits from current defects. Test shows current findings and queue readiness before historical run evidence, with individual and batch approval actions.

Retain each document-scoped attempt on its original general-build report row. Show the outcome and saved evidence, including passed checks, blockers and outstanding manual or access prerequisites. Preserve the original coverage and totals. A deliberate retry opens a fresh review with the previous result and remaining evidence before approval adds one item to the existing queue.

The Build shortcut labels saved totals as **Last general build** in visible and accessible text. Show scoped follow-up status separately, using only follow-ups associated with that report and document. The Workbook overview retains the original totals and the individual attempt evidence. The shortcut and overview count distinct outstanding documents with confirmed actionable development, manual evidence and review or uncertainty. Categories can overlap. For an incomplete general build with a current attributed report, outstanding documents and zero confirmed development gaps, lead with **Review remaining evidence** and open the existing Workbook overview. Keep a deliberate general build available through the existing build and queue checks. Explain that a manual prerequisite needs operator-provided evidence or access before it can be rechecked. Opening the overview leaves report status, history and queue state intact.

The portable outstanding-work list includes every unresolved submission counted in the summary, including the managed coverage record when its own declaration is unresolved. [Regression evidence](state.md#general-specification-build--revision-bc1032c9d7c8).

**Optimise workbook.** Provide a manual action in the Specification pane and an optional automatic post-build reconciliation. The manual action reviews all workbook documents, identifies duplication, contradictions, outdated status, unindexed plans and broken internal references, and proposes a coherent structure with a concise index and current outstanding implementation work. Consolidate durable requirements and decisions into the appropriate current documents. Once a temporary plan is fully verified and its enduring decisions and a concise record of results are retained, it can be removed from the active workbook. Preserve any incomplete sections, historical evidence still needed, chosen designs and referenced assets. Completed product requirements must remain available for future development and regression checks. A completed audit must cease appearing as outstanding work. Optimisation should be idempotent when nothing material has changed.

**Safe application.** Show the files and sections affected, including proposed deletions, the reason for each change and unresolved conflicts. Apply semantic restructures and removal after review; routine scoped status updates can be recorded automatically under the existing build authorisation. Use the existing scoped artifact operations, compare current fingerprints with the reviewed revision, preserve recovery and undo, and reject stale edits without losing user work. Serialise changes with active development and planning writes. Workbook-only optimisation must not start a source-writing session or change source code. Keep inference subscription-backed and avoid a separate inference turn after every ordinary chat message. A stopped, failed or uncertain build cannot retire work or trigger an automatic new development run.

#### Acceptance and implementation priority

Treat workbook lifecycle as core workflow reliability work, ahead of elective feature expansion. Implement the discovery and general-build coverage contract first, then evidence-backed reconciliation and the optimisation action. Complete the following acceptance scenarios through the real application entry points:

- Add an unindexed `.blueprint/product-audit.md` externally containing multiple confirmed requirements, a deferred proposal and a partially completed task. Verify its discovery and classification before Build, with all confirmed outstanding work accounted for in the development handoff. Repeat with a nested document and a catalogue too large for the compact prompt.
- Exercise an initially empty workbook and an existing large workbook with incomplete indexing, outdated status, repeated requirements and contradictory decisions. Verify that optimisation preserves intent, exposes the conflicts and produces usable navigation and an actionable outstanding-work summary. Confirm that a general build with an unreadable potentially active plan cannot silently report full coverage.
- Implement and verify some requirements from the audit, leave another incomplete and report an unverified result. Verify that only evidenced completion is recorded, the outstanding work remains visible and the next general build accounts for it. Once the final requirement is verified, consolidate enduring requirements and results and remove the redundant temporary plan through the reviewed optimisation flow. Confirm that subsequent general builds retain those product requirements without treating completed tasks as pending.
- Verify that scoped tasks, recommendations and routine passes cannot acquire unrelated scope through workbook discovery or optimisation. Verify that external edits during review, stopped builds, failures, allowance exhaustion and relaunch preserve unfinished work and do not create competing writers, silent deletions or unexpected development turns.
- Exercise the native Optimise workbook action, its proposed change review, cancellation, application, undo and optional post-build behaviour. Check that the workbook remains portable and that relative links and chosen design references resolve after a restructure. Repeat optimisation on unchanged files and confirm it produces no unnecessary edits.

Use deterministic lifecycle and boundary tests for coverage, reconciliation and recovery, native application checks for the user-visible workflow, and a managed subscription-backed development exercise with a disposable project to demonstrate that an agent actually reads, implements and updates externally added requirements. Distinguish these results in the verification record. See [current implementation and verification](state.md#workbook-lifecycle-and-optimisation-30-december-2026) for delivered behavior, live and fixture evidence, and remaining verification cases.

## 6. Creative visual exploration without extra API charges

Mockups are first-class artifacts, not an afterthought.

If the user asks for five designs, provide distinct concepts rather than five minor colour variants. If they ask to combine elements from two concepts, generate a refined concept and update the design specification once the user decides.

Do not call a separately billed image generation API. Do not rely on image generation being available in the ChatGPT plan-usage interface. Instead use AI-authored, self-contained **HTML/CSS visual prototypes**, with small, safe JavaScript interactions only when useful. These can demonstrate genuine layouts, navigation, components, responsive behaviour, chart mockups and visual states.

Render them with a dedicated WKWebView preview, scaled to fit, with a way to open a full preview, compare alternatives, change viewport size as reasonable, snapshot the rendered view to PNG and attach a selected concept to the project spec. Store design source and any user-supplied reference assets in the project.

Treat generated HTML as untrusted: isolate the preview, disable unnecessary script/native bridges, file access and external network requests, prevent unauthorized navigation/popups/downloads, and restrict loading to the specific authorized design assets. Never execute native commands from a mockup. Validate the preview pipeline and display errors gracefully. Clearly mark simulated content in concept mockups as illustrative rather than actual app data.

Allow the user to import reference screenshots, inspect them alongside the conversation, and pass relevant image inputs to supported models only when the user has selected them. Support true AI-generated images only if an official subscription-backed capability is verified and enabled without separate cost. Otherwise communicate this limitation honestly; do not fabricate image-generation behaviour.

Avoid building a full Figma clone, visual canvas editor or component marketplace. The core flow is conversational generation, comparison, refinement, selection and specification integration.

## 7. Building from the specification

The user may click Build, type "build this project", or ask to implement the latest specification. Treat an explicit request for implementation as the trigger. Do not require a sequence of tedious approval screens beyond essential actions and the underlying agent's genuine security/approval requirements.

Choose the selected project root as the development agent's workspace. Capture the current specification revision, relevant file references, chosen design references and a short implementation brief. Prompt the development agent to inspect existing code, obey applicable AGENTS.md, preserve unrelated changes, and implement the user-approved intent. Do not send a massive duplicative conversation transcript.

Every general specification build must follow the [workbook lifecycle and optimisation](#workbook-lifecycle-and-optimisation) coverage and reconciliation requirements. Consult the full current inventory and account for outstanding confirmed requirements, including unindexed plans. Record what was implemented and verified, what remains and what requires a decision. These requirements also apply to the portable copied build handoff.

Create or resume a dedicated implementation thread with appropriate model, permissions and sandbox policy. Keep the planner conversation separate and usable. Respect current user-approved tool policies and surface actual Codex approval requests. Do not silently escalate sandbox privileges, approve on the user's behalf or hide failures. Never start another writing agent in the same workspace automatically while one is running.

Development should be spec-driven but practical: implement working software, run relevant checks, and report limitations or blockers. Support configurable, bounded improvement passes that actively test, use and improve the project, with separate specialist agents when available.

If the user subsequently changes the spec, show that the current build revision is out of date. Allow them to queue the changes for the next turn, cancel and restart deliberately, or steer the running agent only where the documented protocol supports it. Avoid conflicting simultaneous writes. Do not automatically interrupt an active build or generate a new implementation turn for every chat message.

### Improvement routines

Provide a compact configuration area in Build where the user can add, edit, remove and save named Markdown prompts for the selected project. Bundle the supplied continuous product-improvement mission as the default enabled routine with two passes. Each routine can be automatic or manual with one to five passes. After a successful implementation turn or an evidenced incomplete general specification turn, execute enabled routines on the same workspace-writing development thread; also allow a selected routine to run directly on an existing codebase. Scope automatic passes to the original implementation request. Keep build and pass progress visible, preserve the existing approval policy and check subscription allowance before every pass. A stop, failure, disconnect or unavailable allowance prevents further automatic turns. Do not silently restart unfinished sequences after reopening.

When the user asks naturally in planning chat for a concrete diagnosis, fix or implementation, the isolated planner prepares a scoped development proposal with the current context and verification criteria. Display it in the conversation with a Run task action, an optional per-task automatic routine choice, and dismissal. Preserve the original user request and image references, and start the same user-approved workspace-writing development flow only when the user runs the proposal. No copy/paste to another editor is required. Multiple proposals may wait while an existing build continues. The user can approve a prepared task with Queue task, or submit explicit Build task requests directly to the project’s persistent serial queue. Waiting tasks have separate editable titles and full scopes, support drag and accessible move controls, and are reviewable, editable and removable. Run next only executes one entry while Resume queue authorizes progression through the existing approved order. The next approved task starts after confirmed successful delivery and authorized routines. Scoped tasks run before general specification builds, with order preserved within each group. Workbook changes leave approved scopes valid; general builds use the latest specification at dispatch. Stop, failure, uncertainty, changed approved reference images and invalid reviewed installation targets pause the queue for review. Relaunch restores the queue paused. See [development task queue](task-queue.md). A failure to start preserves the request for retry.

For Blueprint's own source project, expose a local update action in the app menu. Review a newer verified signed candidate from the selected project's dist folder, show the running and candidate build identity, and allow the user to install and restart after private state is saved and the current app exits. Use the running bundle's trusted installer, retain rollback and report installation failures. The development agent must not overwrite a running app.

Provide a separate explicit **Build task** composer mode for a scoped development request, including where no specification exists. Its one-time default is task-only execution, with an optional visible **Include automatic routines** choice and the configured pass/duration implications. Preserve saved routines and the existing general Build behavior. The selected mode and its write boundary must be clear. Recognized legacy typed development commands retain their established automatic routine behavior and expose it before submission; the planning-specific model selectors are available for planning requests. An unsuccessful preflight preserves the text and temporary routine choice. The completion report identifies whether automatic routines were skipped. This addresses focused work without surprising included-usage expenditure.

The improvement mission should prioritize tangible product fixes and verified engineering outcomes. Reuse prior findings and specialists as appropriate; avoid repeated audits, failed-tool retries without new evidence and delegation overhead for isolated tasks. Report the actual source, build artifact, installed and running states when relevant. A local build must not be presented as an installed update.

The default mission calls for active product design, user experience, engineering, branding and documentation work. Its default team gives user experience and visual design the highest priority (5), functionality and branding priority 3, most other disciplines priority 2, and accessibility priority 1. It requests up to ten concurrent specialists, subject to actual runtime capacity. It requires real application interaction and before/after screenshots for visual changes where available, targeted tests, implementation of findings and honest evidence of limitations. The installed Codex runtime provides delegation and application-use tools where supported. Parallel specialists must coordinate changes and respect existing user edits, repository instructions and external-action authorization. Updating the bundled mission may refresh a fingerprint-matched copy of the previous default. Preserve customized prompts and priorities, as well as saved execution modes, pass counts and duration settings.

A configured minimum active working time requires continuous discovery, implementation and verification across serial turns. A report of exhaustion or repeated no progress prompts a different investigative approach and selection of another unresolved in-scope task until the minimum is reached. End early only for explicit Stop or actual execution blockers such as failure, disconnection, unrecovered history or unavailable subscription allowance. Preserve the existing safeguards and finish the current unit safely after reaching the target.

Maintain a persistent improvement checklist per project, visible in Build during and after runs. Agents record concrete findings, pending work, active work, blockers and reported verified completions. User-added priorities enter subsequent passes within the original scope. Reuse findings across turns and future runs. Post each pass report in the main conversation and give the isolated planner the current checklist and recent development reports so the user can discuss results and follow-up work. Keep current activity, the latest completed agent update, checklist progress and elapsed time visible directly above the conversation while work continues, including when the Build inspector is hidden. Open the checklist from chat, filter pending, blocked and completed findings, adjust priority and discuss individual findings using an editable chat draft. Accept explicit chat requests to add, prioritize or reopen findings and retain user follow-up notes separately from agent evidence. Queue changes take effect on the next authorized improvement turn; they do not start development or expand its scope.

### Team prompt generator

Offer a structured prompt generator inside Improvement routines. The user can pick a preset or assign individual priorities from zero (disabled) to five (highest) to specialist disciplines covering engineering, defects, performance, security, functionality, automated tests, user experience, visual design, accessibility, branding, documentation and Git/release workflows. Display normalized relative effort shares, allow one to 24 concurrent specialist agents and accept additional project-specific instructions. The lead orchestrator coordinates assignments, ownership, verification and integration throughout. An optional Continuous swarm operating model provides explicit concurrent discovery, implementation, review and integration roles, with a prioritized shared work queue and verified completion criteria. The selected model is persisted with the team configuration and remains prompt guidance to the available runtime. Generate a complete editable Markdown prompt locally, preview it, copy it or save it as a routine. Persist each generated routine's team configuration independently so the user can revise its priorities later. Enabled routines run through the existing manual and automatic development sequence. Zero-priority disciplines receive no elective work; relevant correctness, verification, documentation and integration remain essential. Codex runtime capacity and account entitlement govern actual agent execution. Include a dedicated README and GitHub showcase discipline and preset backed by a bundled comprehensive README skill. When enabled, the generator includes the complete specialist instructions for product-led copy, cohesive original graphics, real application screenshots, demonstrations where supported, GitHub-compatible rendering, accurate installation and linked supporting documentation. This skill can run independently or alongside other enabled disciplines; coordinate ownership with branding and documentation. Include a bundled brand identity skill in the branding discipline and Branding only preset. The specialist creates actual original logos, editable brand assets, platform-appropriate application icons, generated imagery when the managed image tool is available, promotional graphics, and concise brand guidelines. Verify and integrate authorized brand assets using the actual project’s resource pipeline, coordinating shared artwork with the README discipline.

### Monitoring

Show actual App Server activity, streamed assistant output, relevant tool calls, command/output summaries, file changes, approvals, turn status, elapsed time and final result. Use a simple Build tab with a current activity summary, readable timeline or event feed, optional expandable raw command details, and clear actions to stop, resume or start a new build when applicable.

Keep expanded command details readable while their records survive activity retention. Distinguish repeated commands by occurrence, discard disclosures for evicted records and keep disclosure state scoped to the displayed project history.

In Build activity and routine evidence, recognize verification by executable and action, including supported shell wrappers and setup. Count success only when a completed command reports zero and its shell structure requires the check to have run successfully. Keep the original recorded command accessible subject to existing redaction and retention limits, and preserve explicit exit status through history recovery. Legacy activity without an explicit exit code can identify a check but cannot confirm its success.

Recognize a whole double-quoted simple variable such as `"$candidate"` as the final target of a literal `codesign --verify` invocation. The recorded executable and verification options establish the action, and the existing exit-status rules apply. Parsing leaves the variable unevaluated.

Distinguish a server's completed turn from delivery of the authorized development request. Require an explicit final agent task result of complete, incomplete or blocked, alongside a readable account of delivered work, evidence and outstanding requirements. Missing or conflicting declarations leave the outcome unconfirmed. A completion declaration without any successful command, tool or change activity for the primary turn also requires review. Display the reported result separately from the actual lifecycle status and recorded evidence. Surface recorded activity failures in the Build summary, project sidebar and saved conversation report, including its full reader. Retain the warning with the report as later activity is recorded and trimmed. The warning leaves the reported delivery outcome and existing queue policy intact. Read-only investigations can complete without file edits when inspection activity is recorded. A successful action supports the report but cannot independently verify every requirement. For a general specification build with approved automatic routines, a completed primary turn that reports incomplete delivery and records successful work proceeds to those routines, keeping the primary delivery report incomplete. A successfully confirmed routine sequence can release the next queued task. Incomplete scoped tasks, incomplete general builds without successful work or approved routines, blocked and unconfirmed delivery, and failed or interrupted sequences pause queued work for review. Retain the original full scoped request, task title, reference paths and approval-time fingerprints, and approved routine definitions privately for an explicit retry through the existing approval and allowance flow. Require [attachment review](task-queue.md#primary-task-retry-attachments) before retry can submit changed or unverifiable references. Clearly identify terminal results with no successful activity and no reported blocker. Start every independently approved development run in a fresh session to prevent accumulated tool output from earlier tasks entering the model context. Allow the user to select a development model and supported reasoning effort independently of planning in Settings. Automatic selection uses medium reasoning where supported by the server-selected model and prefers high on recovery. Apply development context controls through the managed runtime, make the runtime default available, and display observed cached and uncached input, output, reasoning and latest request size without treating token counts as allowance units. Preserve exact planning document reads and use bounded inspection to reduce needless tool output. See [token efficiency](token-efficiency.md). Retain a single thread for the authorized passes within one run. Explicit retries preserve the approved scope. No automatic retry. Older reports without a declaration require review; retry an older scoped request only when the original scope can be recovered from retained activity.

Keep Blueprint’s local build activity lightweight. Codex owns the development conversation and its agent context. Blueprint retains a configurable recent activity window (500 records per project by default), concise diagnostic previews, the latest build summary and the identities needed for recovery. Optimise storage, memory and responsiveness as histories grow, preserving the ability to see current progress and outcomes.

Each development run uses a private, uniquely identified scratch directory in `/private/tmp`, owned by the project and run. Direct development agents to place disposable copies, test builds, fixtures, screenshots and logs there, preserve requested outputs in the project, stop temporary processes and clean disposable artifacts after verification. Only confirmed successful delivery triggers automatic cleanup of that run’s managed directory. Retain failed, interrupted or uncertain runs for review. In the project’s Build inspector, provide Temporary files with measured allocated size, available disk capacity, per-item paths and modification times, Finder inspection, explicit selection and confirmed cleanup. List historical project-name matches as reviewable candidates because ownership cannot be established from a filename. Exclude unrelated and internal planning/image directories; refuse cleanup while development is active or unconfirmed, and skip paths that are open in another process or have changed identity.

If directory enumeration fails, Temporary files shows a scan error and marks usage as unavailable. Refresh retries the scan and replaces the error with the measured inventory on success. A successful empty scan shows zero usage and the empty message.

No invented percentages, artificial progress bars or simulated successful commands in the live interface. A failing/interrupted turn is not complete. Keep its termination reason with the dated development report when a later run replaces the current Build summary. Restore or reconcile real state on reconnect; if events are missing, say so.

The planner may read a concise build-status summary when asked. It can help the user interpret issues or refine the spec. Only the user-started development workflow may execute configured improvement routines. If a build fails, explain the failure and let the user decide the next step.

## 8. VS Code integration

Provide Open in VS Code using a supported editor/OS launch interface. Open the selected directory, and optionally a selected changed file. Do not require VS Code to be installed for planning or development to work. Detect missing installation and give a useful, non-blocking message.

Blueprint is responsible for the App Server sessions it initiates, and should monitor those sessions reliably. Do not assume the official VS Code Codex extension exposes a stable interface for real-time observation or remote control of arbitrary independent sessions.

As part of the integration spike, investigate whether the current documented protocol or a minimal companion VS Code extension can provide additional supported workspace/session awareness. If feasible and genuinely useful, add a small, optional extension or adapter only for the required operations. Otherwise clearly explain that externally initiated sessions are not live-monitored and support the spec files, manual handoff and workspace change observation instead. Do not scrape IDE internals or pretend unrelated editor activity is verified agent execution.

Avoid creating another chat tab inside VS Code unless it solves a concrete need. The main product remains Blueprint.

## 9. Native engineering architecture

Use a sensible, minimal division of responsibility:

- SwiftUI: macOS window layout, navigation, chat rendering and interaction, project picker, settings, specification editor, WKWebView design previews, accessible user interaction.
- Rust: App Server process supervision and protocol handling, robust asynchronous event streaming, session state, permission-scoped file operations, spec revisions, and local persistence as appropriate.

Choose a pragmatic Swift/Rust bridge after inspecting the project. Options include a packaged Rust helper with a versioned typed local protocol over stdio, or a small typed FFI boundary. Prefer the simplest reliable approach; do not introduce a local HTTP server or complex IPC framework without a clear need. Keep only a single coherent source of truth for process/session state and avoid duplicating it across Swift and Rust.

Keep work off the main actor where appropriate, use structured cancellation, batch high-frequency UI updates, avoid re-rendering an entire chat or log for every token, and make long conversation/log views scalable. Design for process exits, interrupted streams, app shutdown/reopen, malformed or unknown protocol events, missing dependencies and authentication expiry. Avoid uncontrolled background processes. Do not kill unrelated Codex sessions.

Store local app metadata and conversation/session mappings under the appropriate Application Support directory, using the simplest reliable persistence approach (SQLite if it provides meaningful value, otherwise a small structured store). Use macOS Keychain for secrets owned by Blueprint, or the official integration's secure credential store when it manages authentication. Redact all tokens/credentials from logs, and never persist them in project files. Use official refresh, revocation and account-state mechanisms as appropriate.

Package and document a reproducible local application build. Include any necessary Rust helper bundle configuration and installation/discovery paths. Do not hardcode a developer-specific path or silently install global dependencies. Use existing project conventions where applicable.

## 10. Visual identity and UX quality

Build a recognisable native macOS product, not a bland generic developer dashboard.

Aim for:
- Thoughtful typography, restrained colour, excellent whitespace and sensible density.
- A neutral macOS-compatible palette with a subtle blueprint-inspired blue accent, unless a stronger coherent identity emerges during design exploration.
- System-supported dark and light appearances with accessible contrast.
- Native toolbar, split views, menus, shortcuts, status feedback and resizing.
- Chat as the dominant surface, not an enormous logo, decorative metrics or repeated headings.
- Clear action affordances, contextual disclosure and purposeful empty states.
- A well-crafted icon and subtle branding; avoid unnecessary decorative copy.

Use native system symbols where appropriate. Build a coherent set of reusable UI components, not a component for every isolated label. Prioritize actual information hierarchy, content structure and practical interaction quality.

Launch the real application and inspect it at practical Mac window sizes in light and dark modes. Use available computer-use tools to interact with the actual application and capture screenshots where available. Check how the UI feels as a human: chat readability, composer behaviour, responsive splits, file updates, mockup comparison and build activity. Improve obvious visual or interaction problems in the current implementation, then stop rather than initiating endless subjective refinements.

Do not claim visual verification if the environment cannot run the native app. In that case, record what was built/tested and give precise local launch steps.

## 11. MVP scope and definition of done

Prioritise a vertical slice over building every optional integration:

1. Start a local project and establish real subscription-backed chat.
2. Stream a creative planning conversation and persist it across launches.
3. Update readable specification files during that conversation.
4. Generate and safely display at least one genuinely useful HTML/CSS design mockup, save it, and associate a selected design with the specification.
5. Start a real, separate Codex implementation session using the current spec in an explicitly selected test project directory.
6. Monitor actual build events, approvals and final status.
7. Change the specification after a build and hand the new revision to Codex deliberately.
8. Open the project/files in VS Code and copy a concise external-agent handoff.
9. Recover gracefully from common connection, authentication, runtime and filesystem errors.

Exclude: Kanban, team collaboration, accounts beyond necessary AI login, automatic ticket creation, general-purpose workflow builder, background scheduling, elaborate plugin systems, project scoring, speculative multi-agent orchestration, full code editor, or a large custom component framework.

Write focused tests for consequential boundaries: RPC lifecycle and event parsing, planning write scope, path traversal and symlink protection, external edit conflict handling, revision tracking, persistence, and failure/reconnect states. Mock tests must be labelled as such. Perform a real end-to-end smoke run with a temporary, authorized sample project when possible; demonstrate that planning changes documents but not source, and that an explicit build implements a small feature and reports real results.

Avoid excessive tests for trivial styling or unnecessary formal gates. Resolve genuine bugs encountered in the smoke run. Repeat improvement passes within the user-configured routine and authorized scope. Do not invent new acceptance criteria to keep the task open.

## 12. Execution and delivery

Proceed with the implementation in the existing repository (or initialise the appropriate native project if empty), after respecting repository rules and inspecting available tools.

Work in practical milestones. Build the technical spike and then a functioning thin vertical slice, refine the creative planning experience, integrate visual concepts and development monitoring, and polish the actual application. Keep scope focused throughout. If optional features threaten the core experience, defer them explicitly.

Use the full implementation rather than stopping at a plan, UI prototype or simulated responses. Do not add fake connected states to make a demo appear finished. A working mock mode may exist only for isolated development/testing and must be unmistakably labelled.

Maintain an engaging, concise README with Blueprint branding, screenshots of the real application where available, what it does, prerequisites, how to launch it, the subscription-only requirement and any real integration limitations. Document the important architecture and security decisions briefly; omit verbose boilerplate.

At completion, provide:
- What actually works, including the verified authentication/model path.
- The application build/run commands and where the built application is located.
- The key source and configuration locations.
- The evidence from tests and actual smoke testing.
- Any genuine blockers, unverified behaviours, platform constraints or deferred optional features.

Above all: make Blueprint feel like a creative partner that happens to build software, not a coding terminal with a chat box attached.


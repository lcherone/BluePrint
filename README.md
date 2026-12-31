# Blueprint

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/branding/readme-hero-dark.png">
    <img alt="Blueprint. Discuss it. Design it. Build it. A creative workspace for macOS." src="docs/assets/branding/readme-hero.png">
  </picture>
</p>

Blueprint is a native macOS workspace for shaping ideas and building software with Codex through your eligible ChatGPT subscription. Plan, compare designs and approve development tasks in one conversation, with your specifications and references alongside.

**[Download for macOS](https://github.com/lcherone/BluePrint/releases/latest)** · [Build and install](#get-started) · [Workflow](#from-the-first-idea-to-a-real-project) · [Task queue](#keep-planning-while-development-runs) · [Improvement](#continuous-improvement) · [Workbook](#a-living-project-workbook) · [User guide](docs/getting-started.md)

## From the first idea to a real project

### Start wherever your thinking is

A good idea rarely arrives as a finished brief. Choose **New** to explore possibilities, develop an idea or paste a specification privately. Already have a codebase? Open its folder directly. [Start in Idea Studio](docs/getting-started.md#start-from-an-idea).

Review your idea before creating a local project. Your conversation, original imports and design references follow it into development. Editable Markdown specifications evolve alongside decisions, with drafts and reports saved for your next session.

![Fieldnote Studio planning reply with two independently reviewable named task cards, the queue draft count and the project workbook](docs/screenshots/fieldnote-workspace-planning-20261223.jpg)

*Review two separately scoped development proposals beside the project workbook.*

### Give the idea a visual direction

Describe the experience you want, create and compare design concepts, attach your own references or generate original artwork. Capture a screen region and annotate it with highlights or arrows to show exactly what you want to change. Preview web-based concepts at desktop and mobile widths inside Blueprint, save a snapshot, and select a design as a reference for the specification. Start with the look and feel that makes sense for your idea, then refine it before implementation.

![Forest Journal and Trail Ledger displayed side by side in Designs, with Forest Journal selected and Trail Ledger retained as a reference](docs/screenshots/fieldnote-workspace-designs-final-20261223.jpg)

*Compare two responsive Fieldnote design directions in the current interface. This isolated demonstration uses genuine Fieldnote design files and a representative planning conversation. See the [earlier live design comparison](docs/screenshots/fieldnote-workspace-designs-20261223.jpg) from the managed-account workflow.*

### Move from design to development

When the brief is ready, choose how to begin development:

- **Build** implements the specification with your configured automatic routines.
- In **Plan**, ask for a fix or feature and review the named task proposal before approving it.
- **Build task** runs an explicitly scoped request, with automatic routines optional.

Follow edits, checks, approvals and specialist activity in Build. Review the resulting development report in chat, inspect changed files or return to Plan as your idea evolves.

![Fieldnote conversation showing two scoped development outcomes beside the Build completion report for a finished task](docs/screenshots/development-queue-completed.jpg)

*Review the recorded outcome alongside the conversation. This live run retained the interrupted task and the completed follow-up in chronological order.*

### Keep planning while development runs

Approve another change with **Queue task** while development is active or work is already waiting. Blueprint saves approved requests and runs them in order, including the routines selected for each task. Keep planning, comparing designs and preparing new proposals in the meantime.

Open **Queue** to see the running task, approved waiting requests and proposals awaiting approval. Reorder, revise or remove waiting tasks before execution. Pause to rethink the next step, then choose **Run next only** or **Resume queue** when ready. The next approved task begins after confirmed successful delivery, subject to applicable approvals and available included usage.

The queue belongs to the selected project and survives restart. Interruption, unconfirmed delivery, changed approved artifacts or unavailable usage may pause it for review. Resume deliberately after resolving the reported reason or reopening Blueprint.

![Development queue with scoped tasks followed by a general specification build, drag handles, reorder controls, Run next only and Resume queue](docs/screenshots/development-queue-20261231.jpg)

*Current native queue in a disposable fixture. Review waiting tasks in order and choose whether to run just the next change or resume the queue. [See a real task awaiting approval with its follow-up waiting](docs/screenshots/development-queue-active.jpg).*

[Manage the development queue](docs/getting-started.md#manage-the-development-queue) · [Verified serial execution](docs/integration.md#development-queue-verification-23-december)

<details>
<summary>Watch the Fieldnote workflow tour</summary>

![Animated sequence of actual Blueprint planning, design and completed build screens](docs/assets/demos/fieldnote-tour.gif)

Three captured application states from the earlier real Fieldnote workflow, shown as a short animated tour.

</details>

## Continuous improvement

A build can be the beginning of another improvement cycle. Define reusable prompts for your project, run them on demand, or let enabled routines follow successful implementation turns automatically. Set a pass count and an optional minimum working time, such as an hour, then let the agent find, implement and verify improvements across successive turns.

### Keep track of the work

- **Live progress** above the conversation shows active work, the current pass, remaining time and the latest recorded update.
- **Shared improvement checklist** persists discovered issues, completed fixes, verification details and pending or blocked work.
- **Priorities and follow-ups** let you add findings, mark high-priority work and discuss an item in chat. Your notes feed into the next authorized pass.
- **Development reports** appear in Planning and inform subsequent conversations, keeping the main chat current as the project evolves.

![A native improvement checklist with prioritised findings, verification details and completed work](docs/screenshots/current-checklist.jpg)

*Review and prioritise findings directly from the conversation. [View completed checklist items](docs/screenshots/current-checklist-completed.jpg).*

### Let development suggest what comes next

Review concrete opportunities reported by a development or improvement pass, with their priority, reason and proposed action. Recommendations stay in the main chat, linked to the originating report, and remain available after restart.

- **Discuss** continues the idea in the planning conversation.
- **Add to checklist** saves an actionable recommendation to the shared improvement checklist for relevant authorised improvement routines. Add a follow-up note or change its priority as your plans evolve.
- **Prepare task** creates a scoped development proposal so you can approve it with **Run task** or add it to the development queue with **Queue task**. The recommendation can track the resulting outcome and verification.
- **Approve** queues the recommendation's existing scope for automatic planning and serial development. **Approve all** applies this to eligible suggestions and can group closely related findings while tracking each result. Open Queue to review the approved scopes.
- **Dismiss** puts a proposal aside while retaining the original finding for later review.

You can discuss saved recommendations and add checklist follow-ups in Plan. Checklist work remains subject to the current improvement run's authorised scope.

![Native recommendation review with Approve, Approve all, Discuss, Add to checklist, Prepare task and source report controls](docs/screenshots/recommendation-review-20261231.jpg)

*Current native recommendation review using synthetic findings. In an [earlier managed-session example](docs/screenshots/recommendation-review-20261223.jpg), Blueprint surfaced a specific contrast problem and a measurable improvement target. See the [next-step workflow](.blueprint/next-steps.md) for its lifecycle and approval behavior.*

### Test the whole product

Open **Test** and choose **Run test** for a coordinated product review. Specialist agents inspect the current project, exercise workflows using isolated test fixtures, and report coverage across functionality, usability, branding, layout, accessibility, reliability, performance and engineering. Review evidence and proposed changes in Test, where findings link to the living specification and existing development queue. Use **Retest** after implementing changes to check the original acceptance criteria. See the [Test workspace](.blueprint/product-testing.md).

![Native Test workspace showing a partial review with three of five checks covered and all five result states](docs/screenshots/test-coverage-20261231.jpg)

*Current native Test presentation in an isolated fixture. [View the compact dark appearance](docs/screenshots/test-coverage-compact-dark-20261231.jpg).*

### Configure your improvement team

Open **Build → Configure…** to review the default two automatic improvement passes. The bundled mission prioritizes user experience, visual design, tangible fixes and verification, with dedicated brand and README specialist skills. The focused **Build task** mode lets you choose whether to include routines for an individual request.

The **Team prompt generator** helps you steer specialist effort across engineering, testing, user experience, accessibility, design, branding, documentation and delivery. Pick a preset, adjust priorities, set a concurrent-specialist limit and review the generated prompt before running it. The optional Continuous swarm operating model asks the orchestrator to overlap discovery, implementation and review within your priorities and available capacity.

![Blueprint team prompt generator showing the Continuous swarm operating model, design-focused specialist priorities and exact target effort allocation](docs/screenshots/current-team.jpg)

*Review the allocation or exact prompt alongside the priority controls. Smaller workspaces use compact Priorities and Prompt preview tabs.*

- **Bug hunt.** Reproduce defects, implement fixes and verify regression tests.
- **Design and user experience polish.** Exercise real workflows, inspect visual hierarchy and refine interactions.
- **Branding only.** Create original logos, app icons, marketing imagery and coherent brand guidelines.
- **README showcase.** Improve repository presentation with a product story, authentic screenshots and a verified quick start.

Add your own instructions or import prompts from Markdown files. Set **Minimum working time** in the [routine editor](docs/screenshots/current-routines.jpg) to sustain improvement across passes. The Build inspector reports active time, progress and whether the target was met. A routine pauses or ends when it needs your input, available usage or recovery from an interrupted session.

See [the routine and timing guide](docs/getting-started.md#sustained-improvement-routines) for scheduling, recovery and actual capacity limits. A live managed-account fixture completed 1 hour and 58 seconds of observed active work, passed 63 acceptance tests and released a separately approved queued task. [Recorded evidence](.blueprint/improvement-duration.md#31-december-managed-one-hour-acceptance).

[Brand identity skill](Resources/Skills/brand-identity/SKILL.md) · [Comprehensive README skill](Resources/Skills/comprehensive-readme/SKILL.md) · [Default product improvement mission](Resources/ProductImprovement.md)

## A living project workbook

Blueprint uses the project workbook to drive development. Agents read the current requirements and update relevant documents as decisions and verified implementation change. General builds refresh the entire `.blueprint/` folder, including plans added outside the app, and report coverage against the submitted documents.

- **Find every plan.** The Workbook overview lists discovered documents, unindexed plans, outstanding work and changes since the last general build.
- **Keep requirements current.** Optimise workbook prepares a reviewed restructure, consolidates completed plans into durable requirements and evidence, and preserves unfinished work. Enable automatic reviews after successful builds if desired.
- **Review and undo changes.** Inspect additions, updates and removals before applying them, then undo a complete optimisation while the reviewed file revisions still match.
- **Pick up where you left off.** Recent outcomes and verification ground new requests in what was actually delivered. Older reports stay searchable.
- **Keep the conversation focused.** Separate context budgets for specifications, older chat and development history keep repeated or unrelated material out of the immediate task brief.

[Workbook guide](docs/getting-started.md#manage-the-workbook) · [Example workbook index](.blueprint/index.md) · [Implementation state and context verification](.blueprint/state.md)

## Your project, your files

Blueprint starts with private ideas and grows them into real local project folders. Once you create a project, portable specifications, design previews and reference artwork live under `.blueprint/`, so you can inspect, edit and share them with your existing tools. The planning session is isolated from application source writes. An explicitly started development session can modify the selected workspace with the applicable approval policy.

- **Work locally.** Keep editable artifacts in the project, with versioned undo for app-applied text and image changes. Search saved conversation history, restore unsent drafts, and retry an interrupted request.
- **Use your existing editor.** Open the project in Visual Studio Code, copy the specification-aware build prompt or inspect stored Codex session history for the selected project.
- **Use your eligible ChatGPT subscription.** Blueprint connects through the local managed Codex session, checks included usage and pauses when allowance is unavailable. Image generation and specialist delegation depend on the actual runtime and account entitlement.

[How Blueprint keeps project data and sessions separate](docs/getting-started.md#project-data-and-privacy) · [Verified integration boundaries](docs/integration.md)

## Get started

**[Download Blueprint for macOS](https://github.com/lcherone/BluePrint/releases/latest)** from GitHub Releases. Choose `arm64` for Apple silicon or `x86_64` for Intel, open the disk image (or extract the ZIP archive if provided) and drag Blueprint into Applications.

**Requirements:** macOS 15 or later, a compatible local Codex installation, and an eligible ChatGPT account. Visual Studio Code is optional. The downloads use ad-hoc signing. If macOS blocks the first launch, review the download and choose **Open Anyway** under System Settings → Privacy & Security if you trust it. See the [installation guide](docs/getting-started.md#install-from-github).

Version tags trigger the [release workflow](.github/workflows/release.yml). Downloads are published after the full regression suite on Apple silicon and native build, packaging and compatibility checks on Intel succeed.

To build from source, install Swift 6, Apple development tools, Rust and Cargo, and Python 3, then run these commands in the source directory.

```sh
swiftc --version
PATH="$HOME/.cargo/bin:$PATH" cargo --version
python3 --version
./scripts/build.sh
```

For a first installation, or after quitting any running copy of Blueprint, run the installer and open the installed app.

```sh
./scripts/install.sh
open /Applications/Blueprint.app
```

Start a private idea with **New project**, or open an existing project folder. Blueprint tries to reuse your managed ChatGPT session. Connect or sign in through Settings if needed.

The locally signed application bundle is built in `dist/Blueprint.app`. When Blueprint is already installed, build a new candidate, finish or stop active work, then choose **Blueprint → Check for local Blueprint update…** to review and install it with a rollback copy. Wait for Blueprint to save your workspace and reopen automatically. To use the installer manually or open the development bundle directly, quit the existing copy first. Both bundles use the same private workspace store, which only one copy can open at a time. See the [complete getting started guide](docs/getting-started.md) for connection settings, design and build workflows, development checks and local distribution limitations.

<details>
<summary>Run local development checks</summary>

```sh
./scripts/test.sh
```

The suite covers filesystem and artifact protection, transport recovery and responsiveness, project selection, local persistence, allowance and approval handling, image payloads, serial task dispatch, native Markdown rendering and prompt generation. Optional live checks use disposable projects and the managed account's included allowance. See [development checks](docs/getting-started.md#development-checks) and [integration findings](docs/integration.md).

</details>

## Explore further

- [Getting started](docs/getting-started.md) – installation, connection, planning, design, build and improvement routines.
- [Integration findings](docs/integration.md) – live verification, supported capabilities and known limitations.
- [Blueprint's living product specification](.blueprint/product.md) – product direction and implementation requirements.
- [Interface specification](.blueprint/interface.md) and [brand identity guidelines and assets](.blueprint/branding.md) – current design decisions and reference studies.
- [Product social preview artwork](docs/assets/branding/social-preview.png) – established Blueprint identity alongside an authentic Fieldnote workspace capture.

The Fieldnote images use disposable demonstration projects. The earlier Fieldnote planning, development queue, completion report and recommendation captures record actual native interactions during managed-account runs. The current queue, recommendation and Test screenshots use a separate native acceptance fixture with synthetic data. The current design comparison shows the refreshed interface using copied Fieldnote design artifacts and a representative planning conversation in an isolated fixture. Configuration examples also use representative local fixture data. The [original single-concept screenshot](docs/screenshots/fieldnote-design.jpg) and animated tour preserve the earlier live workflow. See [integration findings](docs/integration.md) for verified live behavior and version-specific evidence.

# Getting started with Blueprint

Blueprint brings product planning, visual exploration, and Codex implementation into a native macOS workspace. This guide covers downloading or building the application, connecting your account, and running your first project.

**First session:** [Install Blueprint](#install-from-github) → [Connect Codex](#connect-codex) → [Plan a project](#plan-a-project) → [Run your first task](#build-and-improve-the-real-project).

**When work is running:** [Manage the development queue](#manage-the-development-queue) · [Review execution and approvals](#review-execution-and-approvals) · [Sustained improvement routines](#sustained-improvement-routines).

[Keyboard shortcuts](#keyboard-shortcuts) · [Recover from an interruption](#recover-from-an-interruption) · [Local data and privacy](#project-data-and-privacy) · [Development checks](#development-checks)

## System requirements

- macOS 15 or later. The application is built for the Mac's native architecture. The current integration has been verified on Apple silicon.
- A compatible local Codex installation with App Server support and an eligible ChatGPT account with included usage available.
- To compile from source, install Apple development tools with Swift 6, Rust and Cargo, and Python 3.

Visual Studio Code is optional. Blueprint can discover the Codex executable supplied by its installed extension, but it does not require the editor to run.

If you are setting up the tools for the first time, follow the [official Codex command-line installation guide](https://learn.chatgpt.com/docs/codex/cli) and choose ChatGPT sign-in. If you are building from source, check tool availability from your terminal.

```sh
swiftc --version
PATH="$HOME/.cargo/bin:$PATH" rustc --version
PATH="$HOME/.cargo/bin:$PATH" cargo --version
python3 --version
codex --version
```

The Rust commands use the same standard toolchain lookup path as Blueprint's build script. If Codex is available through Visual Studio Code or another local path, you can select it in Blueprint's advanced connection settings instead.

## Install from GitHub

1. Open [GitHub Releases](https://github.com/lcherone/BluePrint/releases/latest) and download the package for your Mac (a disk image or ZIP archive). Choose `arm64` for Apple silicon (Apple M-series chips) or `x86_64` for Intel.
2. Open the downloaded `.dmg` or extract the ZIP archive. Drag Blueprint into Applications and eject the disk image if used.
3. Open Blueprint from Applications. The app uses an ad-hoc signature. If macOS prevents the first launch, confirm the download is from the trusted release page, then open System Settings → Privacy & Security and choose **Open Anyway** for Blueprint. See [Apple's instructions](https://support.apple.com/en-gb/102445).
4. Install or locate Codex and [connect your ChatGPT account](#connect-codex).

To update a downloaded copy, finish or stop active work, quit Blueprint and replace it with the newer release from GitHub.

## Build and open

To build from source, open the Blueprint source directory in your terminal and run the following commands.

```sh
./scripts/build.sh
./scripts/install.sh
open /Applications/Blueprint.app
```

The build script compiles the Rust helper and SwiftUI application for the Mac’s native architecture, assembles a fresh bundle with the current icon, skills and default improvement prompt, and verifies its local signature before publishing `dist/Blueprint.app`. A failed build leaves the previous verified bundle available. The installer verifies and copies that bundle to `/Applications/Blueprint.app`. On an update it prints the location of the previous application retained in a hidden rollback folder beside the installed bundle. Keep that path while verifying the newly installed build. Building alone does not change the installed or running application. Settings shows the actual running bundle version, build timestamp and location, which are copyable for comparison. You can open `dist/Blueprint.app` directly for a local test instead. The source-build workflow uses the same ad-hoc signing as the GitHub downloads.

When updating an existing running copy, finish or stop its active work, save your changes and quit Blueprint normally before running the installer and reopening the application. The installer refuses to replace a running local bundle, including an app opened directly from `dist/Blueprint.app`. Normal quit checks that private project metadata and planner instructions are saved before closing the application's owned Codex sessions. If an artifact or generated image is still saving, Blueprint cancels quit. Wait for the save to finish and try again. If a private-state save fails, it keeps the window available to recover your draft. Correct the persistence problem, use **Retry save** and try quitting again. If a final save fails after the owned connection closes, reconnect before deliberately starting new work. An unfinished improvement sequence requires an explicit new run. Waiting development tasks are restored in a paused queue, where you can review them and resume deliberately.

Both the installed app and a source candidate use the same private project store. Quit the open copy before launching a candidate directly. To update from within Blueprint, select the Blueprint source project and choose **Blueprint → Check for local Blueprint update…** once development has finished.

## Connect Codex

Blueprint tries to reuse the existing managed ChatGPT session through its local Codex App Server process. If the connection does not succeed, open the **Account** tab in Settings.

1. If Codex was not discovered, expand **Codex executable** under **Advanced connection settings** and enter the executable path. Blueprint looks in `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin` and installed Visual Studio Code Codex extensions. **Use automatic discovery** clears a custom path. Path changes take effect on reconnect and are unavailable while work is active.
2. Select **Reconnect**.
3. If sign-in is required, select **Sign in with ChatGPT** and complete the official browser flow. While it is pending, Blueprint shows **Finish sign-in in your browser** with a **Cancel sign-in** action. Reconnect if necessary.
4. Confirm the status shows a connected ChatGPT account. Model and reasoning controls reflect the options returned by the installed server.

Blueprint uses managed ChatGPT included usage, subject to account entitlement and allowance. It checks the allowance before planning, image generation, development and improvement passes. Under **Account → Included usage**, select **Check allowance** to refresh the latest account information. When Codex returns usage windows, the settings show the actual percentages used, reset dates and the last successful check. If usage is exhausted or entitlement cannot be confirmed, wait for usage to become available. There is no automatic fallback to paid application programming interface (API) usage.

General application errors appear as dismissible inline notices. Expand the notice when additional details are available, or copy it when troubleshooting. Dismissing the notice does not change the connection or resolve a pending approval.

The **Appearance** tab chooses System, Light or Dark. The **Creative partner** tab edits your private planning instructions, which save automatically. **Instructions loaded** indicates that loading has succeeded. **Saving instructions…** and **Instructions saved** reflect the latest queued edit and its confirmed write. Wait while saved instructions are loading. If Blueprint displays fallback text after a read failure, select **Retry loading** after addressing the read error. It attempts to recover the stored instructions without saving the fallback. **Copy displayed instructions** copies only the fallback you can see. Editing that text or choosing **Restore defaults…** intentionally writes a replacement; the restore confirmation explains the consequence. Use **Copy instructions** to keep a copy before restoring successfully loaded instructions.

## Plan a project

### Start from an idea

![Idea Studio at compact window size with four visible starting actions and the private conversation editor](screenshots/idea-studio-compact-20261223.jpg)

*The native Idea Studio screen at 840 × 562 points, captured using an isolated interface fixture. All four starting actions remain visible at this window size.*

1. Select **New** in the workspace sidebar (Command–N) to open Idea Studio. Choose **Explore ideas** for brainstorming or **Develop an idea** when you have a direction in mind. Each fills the composer for your review. Finish or clear an existing draft before using another starter. The conversation and drafts remain private under **Ideas** without a project directory.
2. If you already have a complete build prompt, choose **Paste a specification**. The editor retains your exact text, including long specifications. Select **Prepare proposal** to submit it for planning or **Keep as draft** to resume later. If your account is disconnected or planning is unavailable, the editor explains why the proposal action is disabled, and you can retain the text. Finish or cancel a pending import before reviewing an earlier project proposal.
3. When you've settled on a direction, ask Blueprint to prepare a project proposal, or select **Prepare project**. Select **Review project…** on the resulting card. Check the project name, chosen parent folder, suggested folder name, exact destination and complete editable specification. Select **Full path…** when a long destination is shortened to inspect or copy the exact path. **Edit** focuses the specification editor, so you can revise the requirements immediately. You can choose a suggested default parent in Settings → Storage.
4. Select **Create project** to publish the portable workbook and transfer the conversation and referenced assets into **Projects**. Existing paths are protected against replacement. When you're ready to implement, ask for a scoped change or [review and start a development task](#build-and-improve-the-real-project).

To set an idea aside, right-click it in the sidebar and select **Archive idea**. Expand **Archived ideas** and choose **Restore** to reopen its conversation and drafts.

Open the **Idea workbook** and choose the numbered import to review its exact original text. Long imports show the current page, character range and previous and next page arrows. Each page starts at the top, with nearby line or word breaks used where available. The copy action preserves the entire original. [Review a long imported specification](screenshots/idea-import-page-20261223.jpg).

If you change direction after importing a specification, select **Mark historical…** and review the confirmation. Its exact original text remains in the workbook, marked Historical. To make those requirements active again, select **Restore requirements…** and confirm. Choose **Prepare project** in the conversation header after either change. The proposal card explains when an update or pending import must be resolved before review and creation. [See the confirmation](screenshots/idea-import-historical-20261223.jpg) and [current review guidance](screenshots/idea-proposal-compact-20261223.jpg).

### Open an existing codebase

Select **Open existing project** (Command–O). If the folder already contains a portable Markdown specification, the empty conversation offers **Review specification** as a starter. It prepares a draft for your review and explicit submission. Planning remains isolated from source-code writes.

To tidy the project list, right-click a project and select **Remove from workspace**. Its folder and files stay on disk, and Blueprint retains the private conversation, draft, waiting tasks and development history. Use **Open existing project** with the same folder to restore it.

### Work with specifications

Open **Specification** to read or edit the portable Markdown documents. The document picker and path identify which file you are editing. **Save changes** writes the draft to that project file, and **Revision details** shows the last observed artifact snapshot, the last confirmed build handoff, and any handoff awaiting server confirmation. Unfinished drafts are retained privately when you switch panels or projects, or relaunch Blueprint.

If the file changes on disk, choose **Review changes** to compare the current file with your draft. Copy either version from the comparison. Wider workspaces open side-by-side panes, and compact windows use a version picker. You can reload the file or explicitly choose **Continue editing my draft**, incorporate any reviewed disk edits you want to retain, and then save. If the file is missing, choose **Restore missing file** to recreate it from your draft. The scoped writer requires the path to be absent. If another process has restored the file, your draft remains available for review or copy. **Discard draft…** asks you to confirm before losing unsaved text.

### Manage the workbook

Open **Workbook** in the Specification pane to see all discovered Markdown documents and supporting files. Blueprint also detects plans added in your editor, including nested files and documents that are missing from the index. The general **Build** action refreshes the inventory immediately before submission and requests a coverage report for each Markdown document. Unreadable files need attention before a general build can proceed. Scoped Build tasks retain their reviewed scope.

After a general build finishes, the overview shows which documents the agent reported on, which require more work or review, and which authored documents changed since the handoff. A build with outstanding requirements stays incomplete even if individual implementation checks passed. Blueprint records the latest attributed coverage in `.blueprint/workbook-status.md`, which other coding agents can read from the project. You can refresh that generated record from the overview if needed.

Choose **Optimise workbook** to start an isolated, subscription-backed review of the current specification. The review examines the complete document inventory, uses existing recorded development evidence and prepares additions, updates or removals for your inspection. Unfinished plans and durable product requirements remain available. Select **View review** to inspect every proposed file change, its reason and any unresolved issues, then **Apply changes** to publish the reviewed restructure. Cancel or discard a review to leave the files as they are. Blueprint rejects stale reviews and changes that introduce broken workbook links.

Enable **Review automatically after successful builds** if you want a review prepared after a development sequence. This option uses included ChatGPT usage, and file restructuring still requires your review. The ordinary coverage record is updated independently of this setting. Use **Undo optimisation** in the workbook overview or **History** to restore the latest applied group while its recorded file revisions still match. After an interrupted application, **Review recovery** shows saved originals and the current disk state so you can recover the history safely.

Use **Manage history…** in the workbook overview or Settings → Storage → Project file history to inspect the saved local text and image payload. Choose how many recent revisions to retain and review the number and estimated size of older records to discard. Blueprint preserves complete recent optimisation groups and rechecks the selected history before removing older records. Discarding history permanently removes those local comparisons and undo entries. The project files and conversation records remain available.

### Compare and choose designs

Open **Designs** to preview visual concepts at desktop (1,024 pixels) or mobile (390 pixels) widths. Use **Compare** when at least two concepts are available. The **Image library** disclosure keeps generated artwork and reference or project images together, grouped by origin. Supported project PNG, JPEG and WebP files placed in `.blueprint/assets/` also appear. When there are no concepts, **Explore a design concept** prepares an editable Plan draft and preserves any existing unsent draft.

Open the full preview and scroll to the section you want to capture. Once rendering is ready, **Save viewport PNG** saves the visible viewport. Default `preview.html` concepts use `screenshot.png` or `screenshot-mobile.png` within the design folder. Named HTML concepts always use distinct filenames, such as `journal-screenshot.png`. If a concept changes on disk while its full preview is open, reload the updated revision before saving. Older generic PNGs are retained in place.

**Viewing** identifies the concept shown in the panel, **Selected** the current design choice, and **Referenced** other concepts linked in the specification. Choose **Use design** deliberately when you want to change the current design reference. Import reference images, or select **Generate image** to create artwork when the installed Codex tooling and account permit it and development is idle.

The following chat prefix also requests image generation:

```text
image: Create an original app icon concept with a simple geometric symbol.
```

Your project's specifications, design previews and image assets live in `.blueprint/`. These files remain accessible outside the app. Blueprint polls for external changes and supports restoring recorded app-applied artifact changes, with content fingerprint checks to avoid overwriting newer work. If some artifacts become unreadable, available files remain visible. Expand the unavailable-file message to review and copy the details, resolve the problem in your project, then select **Refresh**.

Text conflict and change-history comparisons show both documents side by side at wider widths. In a narrower sheet, switch between the versions using the comparison selector. The text remains selectable in either layout.

For the latest recorded PNG change, open **History → View changes** in Designs. The comparison displays the saved before image when available and reads the current image through the selected project. A newer on-disk revision is identified explicitly. If a file is missing or its earlier image was unavailable, the comparison explains that limitation. Undo still requires the current file to match the recorded change.

To change the chosen design, save or discard any unsaved interface specification draft first. If **Use design** is unavailable for that reason, choose **Review interface draft** in Designs to return to the Specification editor.

Artifact discovery and the image-opening check exclude symbolic links and files with multiple hard links. If a linked artifact is unavailable, copy its contents into an ordinary file under `.blueprint/` and refresh.

### Work in the conversation

Unsent text and available reference images are saved in the private project store and restored when you switch projects or reopen Blueprint. The message editor expands as you type. Messages stay in chronological order during planning and development. Scroll up in the conversation to review earlier messages at your own pace, then select **Latest message** when you want to catch up. Long development updates show a concise preview with access to the full report.

To show Blueprint a particular screen region, choose **Capture and annotate screenshot** (the viewfinder beside the attachment control) in Plan or Build task mode. Drag across the region using the macOS screenshot selector, or press Escape to cancel. In the [review sheet](screenshots/annotation-review-20261223.jpg), choose **Highlight** and drag across an area, or choose **Arrow** and drag from its tail to its tip. The annotation count and image dimensions remain visible. **Undo** (Command–Z) reverses the last annotation edit, including **Clear marks**, which removes all marks from the preview.

Select **Attach screenshot** to flatten the annotations into a PNG and add it to your unsent message. The file is stored under the selected project's `.blueprint/assets/`, or in your idea's private assets before project creation. **Cancel** discards the capture before attachment. If capture cannot start, check Blueprint's Screen Recording access in macOS System Settings and retry. During an active build, a pending approval notice tells you when to finish or cancel the capture before responding. Review the image and your message before explicitly sending the request.

Long streaming planning responses can show a bounded live preview marked **Earlier text is omitted from this live preview.** The complete received response is retained for the finished message.

Choose the magnifying glass beside **Planning** or press Command–Shift–F to find text in the selected project's saved conversation. Move between matching messages, including recorded artifact names, without using any model allowance or touching an unfinished draft. Wide Markdown tables also offer a stacked-row view when the columns cannot fit comfortably in the inspector.

Select the stop control in the composer while a planning or image request is preparing or running. If a request fails or is interrupted after submission, select **Retry request** beneath its response to restore the message and available reference images. Finish or clear the current draft first so that retrying cannot overwrite it. Review the restored request, then send it again when you are ready.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| Command–N | Start a new idea in Idea Studio |
| Command–O | Open a project folder |
| Return or Command–Return | Send the current message |
| Shift–Return | Insert a new line in the current message |
| Command–Shift–B | Build the selected project |
| Command–Shift–F | Find in the selected conversation |
| Command–Shift–W | Close the selected project |
| Command–Option–1 | Show or hide the project sidebar |
| Command–Option–2 | Show or hide the selected project context |

The View menu and toolbar expose the same panel controls. Blueprint remembers whether each panel was visible when you last used the application.

## Build and improve the real project

Ask Blueprint for a concrete fix directly in Plan, for example “Please fix the button alignment on the settings screen.” The planner prepares a scoped task in chat. Review the proposal and select **Run task** to implement it using Blueprint's normal development session, or dismiss it. Add automatic routines if you want the extra improvement cycles. While development is active or the project already has waiting tasks, **Queue task** approves the proposal for later execution. Multiple proposals can await approval as you continue planning. Each newly prepared task appears with the planning reply that produced it. Open Queue to review all saved proposals, including ones from earlier messages. A conversation draft count indicates how many are still awaiting review.

Open **Temporary files** in the Build inspector to see project scratch data and available disk space. New development runs receive a dedicated disposable directory and Blueprint attempts cleanup after confirmed successful delivery. Older files matching the project name are listed separately for review. Select items, inspect them in Finder if needed, and use **Clean up…** to remove them. Active processes, changed paths and unconfirmed development sessions are protected. Failed or interrupted runs remain available for diagnosis.

When working on Blueprint itself, ask it to build a signed local candidate. Once development has finished, use **Blueprint → Check for local Blueprint update…** to review the candidate in the selected project's `dist/Blueprint.app`. After choosing **Install and restart**, wait for Blueprint to reopen on its own. Opening it manually during installation can cause the updater to retain the previous version. If that happens, check for the local update again and wait for the automatic reopen. The installer preserves a rollback bundle and the workspace's saved state.

Select **Build** to implement the current specification and run enabled automatic improvement routines. The File menu offers **Queue Project Build** while another task is active. To perform only a focused change, select **Build task** in the composer, enter the specific work and select **Build**. **Include automatic routines** is off by default for this one-time request; enable it deliberately if you want the extra passes and any configured minimum. The choice applies to this task and leaves saved routine settings intact. In a project without a specification, the toolbar hammer prepares the scoped task without submitting it. See the [compact task composer](screenshots/polish-task.jpg). You can also direct an implementation turn using the existing explicit chat convention:

```text
build: Implement the navigation flow described in the specification.
```

An explicit `build:` request can start a focused development task when the project has no Markdown specification yet and retains the configured automatic routine behavior. The composer identifies recognized development commands and shows their execution policy before submission. A general **Build** action requires a specification. The planning model and reasoning selectors belong to Plan mode; they do not override the development session's model settings.

### Manage the development queue

Use the development queue when you have more than one change ready to implement. Blueprint runs approved tasks one at a time in the selected project.

For example, you want to make the keyboard focus visible in a hiking journal and then improve its empty-state copy. Both are independent changes to the same project.

1. In **Plan**, ask “Prepare a task to make keyboard focus visible on the form controls. Include verification.” Review the prepared proposal, then choose **Run task**. The Build inspector shows its active state and progress.
2. While it runs, ask “Let's improve the welcome message for first-time hikers. Prepare that as a separate task.” Discuss and refine the proposal until the scope is ready, then choose **Queue task**. You can also submit an already scoped request using **Build task**.
3. Open **Queue** in the conversation header. Drag a waiting task's handle or use the move arrows to reorder. Select **Review…** to edit and approve its scope, or **Remove** to discard it.
4. After confirmed successful delivery of the focus change and its selected routines, Blueprint starts the next waiting task when the current planning turn has also finished.

The queue panel distinguishes the active task, approved waiting tasks and proposals still awaiting approval. Expand any waiting task to read its full scope. The task name and editable approved brief are separate, so you can identify a waiting task at a glance and revise its name or scope using **Review…**. The [live Fieldnote example](screenshots/development-queue-active.jpg) shows the first task awaiting input while the approved welcome-message change remains waiting.

**Pause queue** holds subsequent work while the current task finishes. When the queue is paused, **Run next only** starts one task through the usual approval and allowance checks, leaving later entries paused. **Resume queue** restores automatic progression for all waiting tasks in their current order. You can resume while the current task is active, and the next request waits for its confirmed successful outcome.

![Blueprint’s paused native development queue with scoped tasks, a general specification build and reorder controls](screenshots/development-queue-20261231.jpg)

*A native disposable queue fixture with two approved waiting tasks after the preceding task completed. Choose the next execution mode or review the waiting scope.*

The queue is stored privately for each project. New approved requests join the end of an existing queue, including when it is paused. It pauses if you stop the current task, delivery fails or cannot be confirmed, or usage becomes unavailable. It also reopens paused after relaunch or when you return to a project whose queue was paused by switching away. Changing the account connection pauses waiting work for review.

If an approved task is retained in memory because private-state saving failed, leave Blueprint open, resolve the save error and select **Retry save** before continuing. Review the displayed reason before starting the next task.

Workbook edits, including design HTML and progress updates, keep the approved scope and routines. At dispatch, Blueprint refreshes the workbook context and records the current revision. A general specification build uses the current workbook and requires a readable specification.

Blueprint rechecks explicitly approved reference images and reviewed Build & Install targets at dispatch. If an approved image has changed or is unavailable, the task stays waiting. Choose **Review next task** and inspect the image before approving it. Restore a missing image before reviewing it, or remove the obsolete entry and prepare a task with the correct attachment.

If a reviewed Build & Install target is invalid, the task stays waiting. Choose **Review next task** to see the reason, remove the stale entry and prepare and approve a new Build & Install review for the current target.

After resolving the pause reason, choose **Run next only** or **Resume queue**. If a previous submission is uncertain, refresh Build history and confirm that the earlier development turn has finished before resolving the waiting entry.

While you plan, ask “What is currently waiting?” or “Compare the scopes of my next two approved tasks.” Blueprint can read the queue's current order and exact approved scopes. Use the Queue panel to change order or approval.

Each part of the workflow has a different purpose.

- **Prepared task** is a proposed scope you can review, approve or dismiss in Plan or the queue panel.
- **Development queue** contains approved requests that run in order after the preceding development succeeds.
- **Improvement checklist** contains findings, priorities and follow-up notes for relevant authorised improvement routines. Choose **Add to checklist** on a recommendation to save it there. To implement an independent recommendation, choose **Prepare task**, review its task, then run or queue it explicitly. The [current native recommendation review](screenshots/recommendation-review-20261231.jpg) shows both actions and the source report link.

Use **Approve** to queue a recommendation's existing scope and have Blueprint prepare its plan when the entry reaches the front of the queue. **Approve all** queues eligible suggestions and can group compatible findings into one entry. Each finding retains its own result and verification. Recommendations with saved drafts stay in task review. Open **Queue** to inspect the reviewed scopes or run one entry with **Run next**. A planning failure pauses the queue and keeps the approved scope available for retry.

See the [queue workflow and implementation boundaries](../.blueprint/task-queue.md) and [agent-suggested next steps](../.blueprint/next-steps.md).

### Review execution and approvals

Blueprint opens or resumes a separate writable development session in the selected folder. If an earlier submitted turn cannot be confirmed, refresh its saved history. After checking that the previous work has stopped, **Start a new development session…** detaches the uncertain session and leaves its stored history available. Start the next build explicitly. Inspect live progress in the **Build** tab, review any requested approvals, and select **Stop** to interrupt a running turn or sequence. Review requested permission summaries and expand **Exact permission details** when you need to inspect the server's full permission request. If another inspector dialog is open when Codex asks for input, close that dialog to respond to the pending request. While an approval or question dialog is open, **Stop build** requests the same interruption without submitting an approval decision. A failed or interrupted turn will not automatically advance to another improvement pass.

The Build panel compares recently observed artifacts with the last confirmed build handoff. Select the artifact-status row to open **Handoff details** and inspect the fingerprints and scan warnings. A prepared handoff awaiting server confirmation appears separately. A change in a design or image can change the fingerprint, and the running developer can still read live project files. Changes do not automatically start another turn. Pending approval notices show how many requests still need responses. If Stop is unconfirmed, use **Retry Stop** and wait for the actual terminal result before starting new work.

Answer every required question before submitting a response to Codex. Invalid or stale answers leave the request pending for correction. Approval actions reflect the decisions offered by the server. If no supported response is available, use **Stop build** to interrupt the request. Secret inputs are masked, and Blueprint redacts complete values echoed in output observed during the current app process. Partial values and previously unobserved external history may still contain sensitive material; be especially careful when copying saved Codex history.

**Settings → Approvals** shows the selected project's development approval policy. **Automatically approve command execution** covers development commands that request approval, including execution outside the sandbox. **Automatically allow Computer Use** covers any application requested for that project and takes precedence over remembered application choices. Enable either only when you intend to grant that access. File-change approvals and separate permission requests still require review. You can change the project policy when the workspace is idle. For an individual Computer Use request, **Remember this choice for this application** saves the allow or decline decision for future requests. Use **Forget** in the remembered choices list to remove it.

In Build activity, the current run shows completed file-change events, completed commands, recognized verification commands and recorded failures. These counts describe available event records. Repeated changes to a file can count more than once, and command-driven file writes may lack separate file-change events. Select a count to jump to the relevant activity, use **All activity** to inspect low-level commands, and show earlier runs when needed. Repeated successful inspection commands may appear in expandable groups. Use the build activity magnifying glass to find recorded text, narrow the search by category such as **Specialists**, and choose current or earlier runs. Specialist records show available delegation and lifecycle details. Open a group or individual activity to read and copy its recorded details. Failed commands and approvals remain individual entries. Use **Summary** to return to the **Completion report** after reviewing earlier activity. The report contains recorded status, named changed paths, recognized checks, improvement-turn outcomes and available timing details, together with the latest agent update when one was received. Expand the named paths to inspect or copy the recorded destinations, including path moves and deletions. Copy the report to keep a record. If history is unconfirmed, Blueprint identifies it as the **Last recorded report**. Included usage details show account-wide reported usage and reset time. They cannot attribute usage to individual runs.

### Test and retest your product

Open the **Test** tab once the selected project is idle and press **Run test**. Full product review starts with ten specialist disciplines; the actual number of active agents depends on the managed runtime. Configure the maximum concurrent specialists, optional time budget and launch or fixture instructions. Choose **Focused review** to limit the scope, or **Retest** to verify saved findings.

![Native Test coverage shows all five result states and three of five checks covered](screenshots/test-coverage-20261231.jpg)

The screenshot uses a disposable fixture. [View the compact dark appearance](screenshots/test-coverage-compact-dark-20261231.jpg).

Blueprint tests a disposable snapshot of the current project. Common dependency and build caches, recognized credential files and external symbolic links are omitted. Use **Exclude local-only files or folders** for project-specific sensitive paths, and supply safe fixture setup and launch instructions. The review cannot expand its filesystem and network permissions; requested application access is reviewed explicitly. Check the tested environment and coverage checklist, including blocked or outstanding checks, before interpreting results.

Actionable findings are saved in `.blueprint/test-findings.md`. Confirmed requirement gaps become outstanding work, while new feature and improvement proposals await review. Expand a finding for its evidence and acceptance check, discuss it in Plan, view it in Specification, or approve its scoped development task. After implementation, use Retest to verify the finding against the new snapshot. Partial or stopped runs remain available for deliberate continuation. An unresolved workbook write leaves its findings saved privately and offers a retry.

### Configure improvement routines

To configure the work after a successful build:

1. Open **Build → Configure…**.
2. Set up a project-specific improvement routine. Choose manual or automatic execution and one to five passes. The default continuous product improvement routine uses two automatic passes, with user experience and visual design given the highest specialist priorities. Its team limit is ten, subject to actual Codex capacity. An unedited copy of the previous bundled prompt receives these updated priorities. Customized prompts and team settings are preserved along with saved execution modes, passes and duration targets.
3. Select **New team prompt…** to choose a preset or customize specialist priorities. Set each discipline from 0 (disabled) to 5 (highest), adjust the maximum concurrent specialist count from one to 24 and add project-specific instructions. The **Operating model** can be set to **Continuous swarm** to request overlapping discovery, implementation, independent review and integration within those same limits. Priority groups with no enabled disciplines collapse when a preset is chosen; expand them to adjust any specialist. **Allocation** shows each active discipline's relative target effort and included skills. **Exact prompt** shows the complete generated instructions and character count. Actual delegation depends on available runtime capacity.
4. Select **Copy prompt** to copy the exact text, or **Use prompt** to place it in the editable routine draft. To edit a long prompt, select **Expand** and then **Apply to routine** to retain the edits, or **Cancel** to return to the prior draft. Select **Save** to keep the configuration for later, or **Save & run selected** to keep all routine edits and execute the selected routine independently of a build. The selected routine can change project files and uses included allowance.
5. Set **Minimum working time** when you want a sustained improvement run, as described below.

Complete any routine marked **Needs attention** before saving or running the configuration. When a generated routine has been edited manually, **Replace from team…** previews a newly generated prompt. Confirming it replaces the edited prompt, so copy any manual changes you want to keep first.

The bundled [Branding only](../Resources/Skills/brand-identity/SKILL.md) and [README showcase](../Resources/Skills/comprehensive-readme/SKILL.md) presets guide specialist work on actual assets and repository presentation. Agent delegation, browser or application interaction, and image generation depend on the installed Codex runtime, available usage and permissions.

### Sustained improvement routines

For a longer improvement session, choose **Minimum working time** in the routine editor. The default is **No minimum**. Choose 15 minutes, 30 minutes, 1 hour, 2 hours or a custom positive whole-minute value, and save the routine. For example, setting one hour and two passes targets one hour of observed active working time across both passes combined.

For a practical one-hour product polish session, create a manual routine in **Build → Configure…**, select **New team prompt…** and choose **Design & UX polish** with the **Continuous swarm** operating model. Review the disciplines, specialist limit and generated brief, then choose **Use prompt**. Set one or two passes and **Minimum working time** to one hour. Add any project-specific acceptance criteria and select **Save & run selected** when the scope is ready. You can keep planning while the routine runs, and approve separately scoped changes into the development queue to be considered after the authorised routine sequence finishes.

If the configured passes finish before reaching the minimum, Blueprint schedules another turn on the same development thread. Each turn retains the original routine and workspace scope and checks included account usage. The Build panel shows active working time, the target and remaining time separately from total session elapsed time. Once the target is met, Blueprint finishes the current turn safely, runs any remaining useful configured passes and avoids further duration-based continuations.

The timer measures observed active development-turn time, excluding approval waits and between-turn gaps. An exhaustion or no-progress report before the target prompts another turn with instructions to change approach, choose an unresolved finding, or discover work in another authorized discipline. If several successive turns have no confirmed work, Blueprint can refresh the same development thread's context before continuing. The run continues until the minimum is reached, unless stopped, failed, disconnected, paused for missing history or unavailable allowance. At the end, Blueprint records whether the minimum was met and why the routine ended. The final development report retains the recorded duration after later tasks start.

Stalled Computer Use interactions pause measured working time and display a recovery status. Blueprint checks that the current turn has finished before retrying an authorised improvement pass and guides the agent toward other available verification. If recovery fails repeatedly, review the paused run before continuing.

Open **Improvement checklist** in Build or from the improvement summary above chat to see discoveries, current work, blockers and reported verified fixes. Filter the checklist, set a priority, or reopen completed work. During a run the summary shows the active pass, remaining active time, current task, and latest agent milestone. In Plan, explicitly ask Blueprint to add a priority or follow-up to the checklist; it saves the request for a subsequent authorized pass. After development runs, the conversation receives dated reports for completed regular build tasks and improvement passes. The planner rebases its context on recent outcomes, and can search older recorded reports when you ask about a previous fix. Earlier planning questions remain available as history. Each improvement pass posts its report in Planning, where you can ask follow-up questions; the planning conversation receives the latest checklist and remains isolated from code-writing development.

For editor handoff, choose **Copy build prompt** or open the selected project in Visual Studio Code. Copying attempts a fresh artifact scan with the current path list and fingerprint. If discovery fails, the copied prompt identifies the last observed information and asks the recipient to verify the live files before implementation. Open **Other Codex sessions** to browse the read-only **Saved Codex sessions** window for the current account and project. The listing shows the reported source, status and update time when available. Its check time and the selected history's check time are shown separately. If a refresh fails, the window identifies any previous data that remains visible in the same context. Changing the project, account or connection clears the previous saved-session listing and activity. Select **Refresh history** to retry. Blueprint streams live events only from its own App Server session.

## Project data and privacy

| Location | What it contains |
| --- | --- |
| `<project>/.blueprint/` | Portable specifications, previews and reference assets |
| `~/Library/Application Support/Blueprint/projects.json` | Local conversations, unsent message and specification drafts, image references, recent projects, improvement prompts, recommendations, prepared and queued development tasks, development thread identifiers and build history |
| `~/Library/Application Support/Blueprint/planner.md` | Editable creative-partner instructions |

Blueprint keeps the 500 latest local build-activity records per project by default. **Settings → Storage → Build activity retention** lets you choose 100, 250, 500, 1,000, 2,000 or 5,000 records. Reducing the limit shows how many older local records will be permanently removed across your projects and requires your confirmation. Build summaries and Codex conversation context remain available. Use **Other Codex sessions** and Build history refresh for available saved server history.

Keep in mind that Blueprint sends conversation context, specifications and selected references to Codex for inference. Planning uses a read-only Codex thread and explicitly mediated artifact writes. Development uses workspace-write permissions in the selected project and retains the applicable approval policy. See the [integration findings](integration.md) for the verified boundaries and limitations.

If Blueprint reports that some saved project records could not be restored, keep the original private metadata for recovery. Blueprint retains malformed metadata in a `projects-recovery-*.json` file in its Application Support directory when it next saves the store. Copy any unsaved text you need to preserve before troubleshooting a private-state save error. After resolving the underlying error, select **Retry save** in the persistent workspace notice. The notice remains until the latest write succeeds. The **Creative partner** tab of Settings provides **Retry save** for a failed instruction write and **Retry loading** for a failed read.

## Recover from an interruption

Start with the state shown in the workspace, Build inspector or Queue panel.

| What you see | What to do |
| --- | --- |
| A local update did not install | Check the running version and build in the **Settings** footer, then use **Blueprint → Check for local Blueprint update…** from the Blueprint source project. Wait for the app to reopen automatically. [Build and open](#build-and-open). |
| Disconnected account or unknown included usage | Open **Settings → Account**, reconnect if needed and check allowance before starting work. [Connection guide](#connect-codex). |
| An approval or required question while another dialog is open | Close the unrelated review dialog, then respond to the pending request or stop the development turn. [Execution and approvals](#review-execution-and-approvals). |
| A stopped, failed or unconfirmed development task | Review the completion report and recorded history. Use **Retry requested task** when the incomplete scope still needs implementation and the previous writer has finished. |
| A paused queue, including after relaunch | Open **Queue** and check the pause reason. Workbook edits preserve approval. Use **Review next task** if an approved image changed or is unavailable, or if a reviewed Build & Install target is invalid. Follow the steps in the queue guide, then choose **Run next only** or **Resume queue**. [Queue guide](#manage-the-development-queue). |
| History unavailable or a previous submission still active | Refresh Build history and reconcile the earlier turn. Confirm it has stopped before resetting a development session or proceeding. [History recovery](integration.md#recovering-a-development-session). |
| Private-state or specification save failed | Keep the draft available, resolve the cause and use the visible **Retry save** or specification save action. Review on-disk conflicts before overwriting newer work. [Local data and privacy](#project-data-and-privacy). |

## Development checks

During implementation, choose the smallest relevant suite or Workspace scenario. The available commands include the following.

```sh
./scripts/test.sh view
./scripts/test.sh build-install workspace-build-install
./scripts/test.sh workspace-queue
./scripts/test.sh workspace-delivery
./scripts/test.sh --help
```

Swift compilation outputs are retained per fixture under `.build/blueprint-cache/tests`. Unchanged inputs reuse the compiled executable, and source edits use Swift's incremental dependency tracking. Each invocation executes the selected checks against new disposable fixtures. The runner reports compilation and suite times. The `cache` suite verifies the cache against changed inputs, restored timestamps, failed compiles and concurrent invocations.

Use targeted checks to finish isolated changes. Run the full local regression suite for cross-cutting changes, release candidates or explicit full regression verification once the source and fixtures have settled.

```sh
./scripts/test.sh
```

The full suite covers the Rust filesystem and artifact boundaries, a mocked transport lifecycle, responsiveness under blocked process input, and Swift persistence, project-selection, approval/allowance, history recovery, serial task dispatch, queue recovery, image handling, Markdown block parsing and prompt-generation checks. It uses disposable local fixtures and can run independently of a live Codex session.

The full suite runs the native WebKit rendering and network-isolation checks last. When a restricted execution environment blocks the renderer or loopback listener, rerun only that part in an authorised local macOS session with `./scripts/test.sh --webkit-only`. This verifies actual desktop/mobile preview pixels, viewport dimensions and isolation without requiring managed inference.

The optional integration scripts require Python 3, an executable `codex` on your shell path, compatible App Server support, and available managed ChatGPT usage. Build first so the signed helper inside `dist/Blueprint.app` is available for the smoke and callback checks:

```sh
python3 scripts/spike.py
python3 scripts/smoke.py
python3 scripts/check-integrations.py --callbacks
```

Run Python without `-O` and with `PYTHONOPTIMIZE` unset. The verification clients reject optimized Python before opening a transport because it disables the assertions used by their checks.

These scripts exercise live account access and disposable-project workflows. They use included account usage. The callback check requires both the user-input and permission-request callbacks on successful turns. If the installed model does not expose or invoke those tools, the check exits unsuccessfully and callback verification remains incomplete. For focused engine verification, set `BLUEPRINT_TEST_HELPER` to the path of a compiled helper before running the smoke or callback script. See [integration findings](integration.md) for what has been tested and which features depend on experimental runtime support.

## Publish a GitHub release

The [release workflow](../.github/workflows/release.yml) runs only when a version tag of the form `vMAJOR.MINOR.PATCH` is pushed to GitHub. Apple silicon must pass the full regression suite. Intel must pass the focused compatibility suites, including native WebKit checks. Both native builds and packaging must succeed before the release publishes disk images or ZIP fallback archives with SHA-256 checksums. No Apple Developer certificate is required for this ad-hoc distribution.

Set the application release version in `scripts/build.sh`, commit the release source, and push a matching version tag. Packaging assigns the bundle build number automatically.

```sh
git tag -a v0.5.9 -m "Blueprint 0.5.9"
git push origin v0.5.9
```

The [disk image script](../scripts/package-dmg.sh) can also package a verified native `dist/Blueprint.app` locally using `./scripts/package-dmg.sh v0.5.9 dist`. It checks the tag against the bundled application version.

Apple Developer signing and notarization remain available via the [optional notarization script](../scripts/notarize.sh).

## Source layout and design references

| Location | Purpose |
| --- | --- |
| `Sources/Blueprint/` | SwiftUI application, workspace state, Codex App Server client and prompt generator |
| `engine/src/main.rs` | Rust process relay and scoped artifact operations |
| `Package.swift`, `engine/Cargo.toml` | Swift and Rust build manifests |
| `scripts/build.sh` | Local application packaging |
| `scripts/install.sh` | Verify and install the built local application, retaining the previous bundle |
| `Resources/Skills/` | Bundled specialist skills used in generated prompts |
| [Product specification](../.blueprint/product.md) | Blueprint's portable requirements and product direction |

Blueprint's native interface follows system light and dark appearances with restrained cobalt accents. [Architect’s Studio](../.blueprint/designs/studio/preview.html) ([snapshot](../.blueprint/designs/studio/screenshot.png)) and [Midnight Atelier](../.blueprint/designs/midnight/preview.html) are exploratory design references. The [brand identity guidelines](../.blueprint/branding.md) describe the current framed-plan mark, native icon and reusable artwork. The [visual brand board](../.blueprint/designs/brand-board/preview.html) preserves three exploratory identity studies, The Draft, The Folio and The Form. The current working identity is used in the welcome screen, toolbar, conversation and About panel.

## Repository presentation

The [light README hero](assets/branding/readme-hero.png) and [dark README hero](assets/branding/readme-hero-dark.png) use the shipped icon and approved cobalt, ivory and graphite palette. The README selects its matching hero based on the reader's colour scheme. The 1280 × 640 [social preview](assets/branding/social-preview.png) pairs that identity with the [actual Fieldnote design workspace capture](screenshots/fieldnote-workspace-designs-20261223.jpg), using the existing mark and typography. Regenerate the image from its editable [local renderer](assets/branding/social-preview.swift) with the following command from the source directory.

```sh
swift docs/assets/branding/social-preview.swift
```

The social image is suitable for a future GitHub repository setting. When a repository is available and you have permission to configure it, upload the image under Settings → Social preview. [GitHub social preview instructions](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/customizing-your-repositorys-social-media-preview). The public repository is [lcherone/BluePrint](https://github.com/lcherone/BluePrint).

[Return to Blueprint](../README.md)

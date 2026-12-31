import SwiftUI
import WebKit

/// Permit a normal application quit only after the current private state is safely persisted.
final class BlueprintApplicationDelegate: NSObject, NSApplicationDelegate {
    var beforeQuit: (@MainActor () async -> Bool)?
    private var quitPending = false
    var preparedTermination = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if preparedTermination { return .terminateNow }
        guard !quitPending else { return .terminateLater }
        guard let beforeQuit else { return .terminateNow }
        quitPending = true
        Task { @MainActor in
            let canQuit = await beforeQuit()
            quitPending = false
            sender.reply(toApplicationShouldTerminate: canQuit)
        }
        return .terminateLater
    }
}

@main struct BlueprintApp: App {
    @NSApplicationDelegateAdaptor(BlueprintApplicationDelegate.self) private var applicationDelegate
    @State private var workspace = Workspace()
    @AppStorage("appearance") private var appearance = "System"
    @AppStorage("showProjects") private var showProjects = true
    @AppStorage("showProjectContext") private var showProjectContext = true
    @State private var reviewingLocalUpdate = false
    var body: some Scene {
        Window("Blueprint", id: "main") {
            MainView(sidebar: $showProjects, inspector: $showProjectContext)
                .environment(workspace)
                .tint(BlueprintForm.focus)
                .preferredColorScheme(appearance == "Dark" ? .dark : appearance == "Light" ? .light : nil)
                .frame(minWidth: 840, minHeight: 510)
                .disabled(workspace.preparingToQuit)
                .onAppear { applicationDelegate.beforeQuit = { await workspace.prepareForQuit() } }
                .onChange(of: workspace.localUpdateReviewRequest) { _, request in
                    guard let request else { return }
                    Task { await installLocalUpdate(expectedProjectID: request.projectID) }
                }
                .task {
                    await workspace.connect()
                    showLocalUpdateResult()
                }
        }
        .defaultSize(width: 1260, height: 820)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Blueprint") {
                    let style = NSMutableParagraphStyle()
                    style.alignment = .center
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .credits: NSAttributedString(
                            string: "Discuss it. Design it. Build it.\nA creative workspace for macOS.",
                            attributes: [.paragraphStyle: style, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
                        )
                    ])
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for local Blueprint update…") { Task { await installLocalUpdate() } }
                    .disabled(workspace.project == nil || workspace.busy || reviewingLocalUpdate)
            }
            CommandGroup(after: .toolbar) {
                Button(showProjects ? "Hide Projects" : "Show Projects") {
                    showProjects.toggle()
                }.keyboardShortcut("1", modifiers: [.command, .option])
                    .disabled(workspace.privateStoreError != nil)
                Button(showProjectContext ? "Hide Project Context" : "Show Project Context") {
                    showProjectContext.toggle()
                }.keyboardShortcut("2", modifiers: [.command, .option])
                    .disabled(workspace.project == nil)
            }
            CommandGroup(after: .newItem) {
                Button("New Project…") { workspace.newIdea() }.keyboardShortcut("n").disabled(workspace.busy)
                Button("Open Project…") { workspace.chooseProject() }.keyboardShortcut("o").disabled(workspace.busy)
                Button("Close Project") { workspace.select(nil) }.keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(workspace.project == nil || workspace.busy)
                Button(workspace.shouldQueueDevelopmentTask ? "Queue Project Build" : "Build Project") {
                    Task { await workspace.requestSpecificationBuild() }
                }.keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(!workspace.canRequestSpecificationBuildFromUI)
            }
        }
        Settings {
            Group {
                if workspace.privateStoreError != nil {
                    PrivateStoreUnavailableView().frame(minWidth: 580, minHeight: 420)
                } else {
                    SettingsView()
                }
            }.environment(workspace)
                .disabled(workspace.preparingToQuit)
                .tint(BlueprintForm.focus)
                .preferredColorScheme(appearance == "Dark" ? .dark : appearance == "Light" ? .light : nil)
        }
    }

    /// Review the selected Blueprint project's signed development bundle, then install after a graceful quit.
    @MainActor private func installLocalUpdate(expectedProjectID: UUID? = nil) async {
        guard let project = workspace.project, !project.isIdea, !workspace.busy, !reviewingLocalUpdate,
              expectedProjectID == nil || expectedProjectID == project.id else { return }
        reviewingLocalUpdate = true
        defer { reviewingLocalUpdate = false }
        let destination = Bundle.main.bundleURL.standardizedFileURL
        do {
            guard let candidate = ArtifactLinkDestination.localUpdateCandidate(root: project.root) else {
                throw BlueprintError(message: "The local update candidate must be inside the selected project's dist folder without symbolic links.")
            }
            let update = try await Task.detached(priority: .userInitiated) {
                try LocalBlueprintUpdate.inspect(candidate: candidate, destination: destination)
            }.value
            guard workspace.selected == project.id, !workspace.busy,
                  ArtifactLinkDestination.localUpdateCandidate(root: project.root) == candidate else { return }
            let alert = NSAlert()
            alert.messageText = "Install local Blueprint update?"
            alert.informativeText = "Running build: \(update.running.label)\nCandidate build: \(update.available.label)\n\n\(candidate.path)\n\nBlueprint saves your workspace, quits, installs the reviewed bundle with a rollback copy, and reopens. Wait for Blueprint to reopen before launching it again."
            alert.addButton(withTitle: "Install and restart")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn, workspace.selected == project.id, !workspace.busy,
                  ArtifactLinkDestination.localUpdateCandidate(root: project.root) == candidate else { return }
            let helper = try update.prepareRestart()
            guard await workspace.prepareForQuit() else { return }
            do { try helper.run() }
            catch { await workspace.connect(); throw error }
            // The workspace has already flushed. A second asynchronous termination round
            // would enter AppKit's termination run loop while the updater waits for this process.
            applicationDelegate.preparedTermination = true
            NSApplication.shared.terminate(nil)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    /// Surface an installer failure on relaunch; the running build identifies a successful update.
    @MainActor private func showLocalUpdateResult() {
        let result = ProjectStore.directory.appendingPathComponent("local-update-result.txt")
        guard let text = try? String(contentsOf: result, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: result)
        if text.hasPrefix("Local update failed") || text.contains("did not exit") {
            let alert = NSAlert()
            alert.messageText = "Blueprint update failed"
            alert.informativeText = text
            alert.runModal()
        }
    }
}

extension Workspace {
    /// Allow an explicit specification build to be queued while preserving the existing fresh-build checks.
    var canRequestSpecificationBuildFromUI: Bool {
        guard artifacts.contains(where: { $0.isMarkdown }) else { return false }
        if shouldQueueDevelopmentTask { return canAcceptDevelopmentTask }
        return specificationBuildIssue == nil && canStartDevelopmentFromUI()
    }
}

/// Inspect and stage a signed local candidate using installer code bundled in the running application.
struct LocalBlueprintUpdate: Sendable {
    let candidate: URL
    let destination: URL
    let running: LocalUpdateMetadata
    let available: LocalUpdateMetadata
    let codeHash: String

    /// Check the build sequence and signature before presenting the install action.
    static func inspect(candidate: URL, destination: URL, runningBundle: URL = Bundle.main.bundleURL) throws -> Self {
        guard candidate.resolvingSymlinksInPath() != destination.resolvingSymlinksInPath(),
              let available = try? LocalUpdateMetadata.read(at: candidate),
              let running = try? LocalUpdateMetadata.read(at: runningBundle),
              available.build > running.build else {
            throw BlueprintError(message: "No newer Blueprint bundle was found in the selected project's dist folder. Build the project first from Blueprint.")
        }
        _ = try codeSign(["--verify", "--deep", "--strict", candidate.path])
        let signature = try codeSign(["-d", "--verbose=4", candidate.path])
        guard try LocalUpdateMetadata.read(at: candidate) == available else {
            throw BlueprintError(message: "The candidate changed during verification. Check for the local update again.")
        }
        guard let line = signature.split(separator: "\n").first(where: { $0.hasPrefix("CDHash=") }) else {
            throw BlueprintError(message: "Could not identify the signed candidate bundle.")
        }
        return Self(candidate: candidate, destination: destination, running: running, available: available, codeHash: String(line.dropFirst("CDHash=".count)))
    }

    /// Execute the platform's signature checker and capture its diagnostic output.
    private static func codeSign(_ arguments: [String]) throws -> String {
        let process = Process(); let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = arguments
        process.standardOutput = pipe; process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else { throw BlueprintError(message: "Candidate signature verification failed: " + output) }
        return output
    }

    /// Stage the running bundle's installer outside the application before it is replaced.
    func prepareRestart() throws -> Process {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("blueprint-restart-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for name in ["install", "restart-update"] {
            guard let resource = Bundle.main.url(forResource: name, withExtension: "sh") else {
                throw BlueprintError(message: "This Blueprint bundle is missing its update installer.")
            }
            try FileManager.default.copyItem(at: resource, to: folder.appendingPathComponent(name + ".sh"))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [folder.appendingPathComponent("restart-update.sh").path, String(ProcessInfo.processInfo.processIdentifier), candidate.path, destination.path, codeHash,
                             ProjectStore.directory.appendingPathComponent("local-update.log").path,
                             ProjectStore.directory.appendingPathComponent("local-update-result.txt").path]
        return process
    }
}

/// Shared compact Blueprint identity, tinted for the current system appearance.
struct BlueprintMark: View {
    let size: CGFloat

    private static let artwork = Bundle.main.url(forResource: "BlueprintMark", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Group {
            if let artwork = Self.artwork {
                Image(nsImage: artwork).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: "square.dashed.inset.filled").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(BlueprintForm.focus)
        .accessibilityHidden(true)
    }
}

private enum RequestMode: String, CaseIterable {
    case plan = "Plan"
    case build = "Build task"
}

/// Reapply the user's last pane widths once when SwiftUI inserts a native split pane.
private struct WorkspaceSplitRestorer: NSViewRepresentable {
    enum Edge { case leading, trailing }
    let edge: Edge
    let leadingWidth: CGFloat
    let trailingWidth: CGFloat

    func makeNSView(context: Context) -> RestoreView {
        RestoreView(edge: edge, leadingWidth: leadingWidth, trailingWidth: trailingWidth)
    }

    func updateNSView(_ nsView: RestoreView, context: Context) {}

    final class RestoreView: NSView {
        private let edge: Edge
        private let leadingWidth: CGFloat
        private let trailingWidth: CGFloat
        private var attempted = false

        init(edge: Edge, leadingWidth: CGFloat, trailingWidth: CGFloat) {
            self.edge = edge
            self.leadingWidth = leadingWidth
            self.trailingWidth = trailingWidth
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        /// SwiftUI creates the split hierarchy before its first completed native layout.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !attempted, leadingWidth > 0 || trailingWidth > 0 else { return }
            attempted = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                var ancestor = self.superview
                while let view = ancestor {
                    if let split = view as? NSSplitView, split.isVertical,
                       split.arrangedSubviews.count >= 2 {
                        let outer = self.edge == .leading ? split.arrangedSubviews.first : split.arrangedSubviews.last
                        if let outer, self.isDescendant(of: outer) {
                            self.restore(split)
                            return
                        }
                    }
                    ancestor = view.superview
                }
            }
        }

        /// Respect native minimum and maximum positions at the current window size.
        private func restore(_ split: NSSplitView) {
            split.layoutSubtreeIfNeeded()
            let threePanes = split.arrangedSubviews.count == 3
            if trailingWidth > 0, threePanes || edge == .trailing {
                let position = split.bounds.width - trailingWidth - split.dividerThickness
                set(position, divider: split.arrangedSubviews.count - 2, in: split)
            }
            if leadingWidth > 0, threePanes || edge == .leading {
                set(leadingWidth, divider: 0, in: split)
            }
        }

        private func set(_ position: CGFloat, divider: Int, in split: NSSplitView) {
            let lower = split.minPossiblePositionOfDivider(at: divider)
            let upper = split.maxPossiblePositionOfDivider(at: divider)
            if lower <= upper {
                split.setPosition(min(upper, max(lower, position)), ofDividerAt: divider)
            }
        }
    }
}

struct MainView: View {
    /// Keep the two project panes distinct while replacing each pane when the project changes.
    private enum ProjectPaneIdentity: Hashable {
        case conversation(UUID?)
        case inspector(UUID?)
    }

    @Environment(Workspace.self) var ws
    @Binding var sidebar: Bool
    @Binding var inspector: Bool
    @State private var rename = false
    @State private var name = ""
    @State private var projectInstructions = false
    @State private var projectNotes = ""
    @State private var archivedIdeasExpanded = false
    @State private var archivedIdeaToRemove: Project?
    @State private var composerFocused = false
    @State private var requestMode = RequestMode.plan
    @State private var includeImprovementRoutines = false
    @State private var scrollingConversationProject: UUID?
    @AppStorage("projectSidebarWidth") private var rememberedSidebarWidth = 0.0
    @AppStorage("projectContextWidth") private var rememberedContextWidth = 0.0

    var body: some View {
        let _ = BuildTimingTrace.observeVisibleBuild(
            project: BuildTimingTrace.tracesReentry && inspector && ws.tab == "Build" && !ws.isIdea && ws.project != nil
                ? ws.selected : nil
        )
        workspaceContent
        .onChange(of: ws.selected) { _, _ in
            requestMode = .plan
            includeImprovementRoutines = false
        }
        .onChange(of: ws.revealInspectorRequest) { _, _ in
            inspector = true
        }
        .toolbar { workspaceToolbar }
        .alert(ws.isIdea ? "Rename Idea" : "Rename Project", isPresented: $rename) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { ws.rename(name.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("Remove archived idea?", isPresented: Binding(
            get: { archivedIdeaToRemove != nil },
            set: { if !$0 { archivedIdeaToRemove = nil } }
        ), presenting: archivedIdeaToRemove) { idea in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { ws.removeArchivedIdea(idea.id) }
        } message: { idea in
            Text("Remove “\(idea.name)” and its saved conversation, draft and proposal from Blueprint? This cannot be undone.")
        }
        .sheet(isPresented: $projectInstructions, onDismiss: {
            ws.setBlockingDialog("projectInstructions", presented: false)
        }) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Project instructions").font(.title2.bold())
                Text("Additional context and preferences for the creative partner.")
                    .foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
                BlueprintEditor(text: $projectNotes, placeholder: "Add project-specific goals, constraints or preferences…")
                    .frame(height: 200).accessibilityLabel("Project instructions")
                PendingApprovalNotice()
                HStack {
                    Spacer()
                    Button("Cancel") { projectInstructions = false }
                    Button("Save") { ws.projectInstructions(projectNotes); projectInstructions = false }.blueprintPrimaryAction()
                }
            }.padding(24).frame(width: 510)
        }
        .sheet(item: Binding<Approval?>(
            get: { ws.blockingDialogs.isEmpty ? ws.approvalForReview : nil },
            set: { _ in }
        )) { request in
            ApprovalView(request: request).id(request.id).environment(ws).interactiveDismissDisabled()
        }
    }

    private var retryInstructionSave: (() -> Void)? {
        guard ws.instructionError != nil, !ws.instructionLoadFailed else { return nil }
        return { ws.checkpointPrivateState() }
    }

    /// Keep the primary layout independent of native toolbar and sheet modifiers.
    @ViewBuilder private var workspaceContent: some View {
        if ws.privateStoreError != nil {
            PrivateStoreUnavailableView()
        } else {
            VStack(spacing: 0) {
                if ws.preparingToQuit {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Saving private state before quitting…").font(.callout)
                        Spacer()
                    }.padding(12).accessibilityElement(children: .combine)
                    Divider()
                } else if let persistenceError = ws.projectPersistenceError {
                    WorkspaceNotice(message: persistenceError, retryAction: ws.checkpointPrivateState)
                    Divider()
                } else if let error = ws.error {
                    WorkspaceNotice(message: error,
                                    retryAction: retryInstructionSave,
                                    onDismiss: { ws.error = nil })
                    Divider()
                }
                HSplitView {
                    if sidebar {
                        projects.frame(minWidth: 180, idealWidth: 190, maxWidth: 220)
                            .background(sidebarWidthRestoration)
                    }
                    ConversationPane(inspector: $inspector, requestMode: $requestMode,
                                     includeImprovementRoutines: $includeImprovementRoutines,
                                     scrollingConversationProject: $scrollingConversationProject,
                                     composerFocus: $composerFocused, onPreparePlanningStarter: preparePlanningStarter)
                        .id(ProjectPaneIdentity.conversation(ws.selected))
                        .frame(minWidth: 360, idealWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
                        .layoutPriority(1)
                    if inspector, ws.isIdea, let studio = ws.project?.ideaStudio,
                       studio.proposal != nil || !studio.documents.isEmpty || !studio.importedPrompts.isEmpty {
                        IdeaWorkbookInspector(studio: studio)
                            .id(ws.selected).frame(minWidth: 280, idealWidth: 360, maxWidth: 750)
                            .background(contextWidthRestoration)
                    } else if inspector, ws.project != nil, !ws.isIdea {
                        Inspector(scrollingConversationProject: $scrollingConversationProject, onExploreDesignConcept: {
                            preparePlanningStarter(hasSpecification ?
                                "Let's explore visual directions for the current specification. I'd like self-contained design concepts for " :
                                "Let's explore visual directions for my idea. I'd like self-contained design concepts for ")
                        }, onDiscussFinding: { item in
                            preparePlanningStarter(item.discussionPrompt)
                        }).id(ProjectPaneIdentity.inspector(ws.selected))
                            .frame(minWidth: 280, idealWidth: 370, maxWidth: 750)
                            .background(contextWidthRestoration)
                    }
                }
            }
        }
    }

    /// Restore the last visible context width when its native split pane is recreated.
    private var contextWidthRestoration: some View {
        WorkspaceSplitRestorer(edge: .trailing, leadingWidth: rememberedSidebarWidth, trailingWidth: rememberedContextWidth)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width >= 280 { rememberedContextWidth = width }
            }
    }

    /// Restore the project list width independently of the conversation and context.
    private var sidebarWidthRestoration: some View {
        WorkspaceSplitRestorer(edge: .leading, leadingWidth: rememberedSidebarWidth, trailingWidth: rememberedContextWidth)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width >= 180 { rememberedSidebarWidth = width }
            }
    }

    /// Keep the native window actions separate from workspace layout state.
    @ToolbarContentBuilder private var workspaceToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { sidebar.toggle() } label: { Image(systemName: "sidebar.left") }.help("Toggle projects").accessibilityLabel(sidebar ? "Hide projects" : "Show projects")
                .disabled(ws.privateStoreError != nil)
        }
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .principal) { workspaceIdentity }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) { workspaceIdentity }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if ws.privateStoreError == nil && (!ws.connected || ws.loginPending || ws.signingIn) && ws.project == nil && !ws.loadingProjects {
                ManagedConnectionAction()
            }
            if ws.project != nil, !ws.isIdea {
                Button { ws.openEditor() } label: { Label("Open in VS Code", systemImage: "chevron.left.forwardslash.chevron.right") }
                    .help("Open the current project in Visual Studio Code")
                    .accessibilityLabel("Open project in Visual Studio Code")
                if ws.buildInstallTarget != nil,
                   let helper = Bundle.main.url(forResource: "blueprint-build-install", withExtension: nil) {
                    Button {
                        ws.prepareBuildAndInstall(helper: helper)
                    } label: {
                        Label("Build & Install", systemImage: "hammer.circle").labelStyle(.iconOnly)
                    }
                    .help("Build & Install")
                    .accessibilityLabel("Build & Install")
                    .disabled(!ws.canAcceptDevelopmentTask)
                }
                if ws.building || ws.startingBuild || ws.developmentHistoryNeedsReview {
                    Button {
                        ws.tab = "Build"
                        inspector = true
                    } label: {
                        Label(ws.building || ws.startingBuild ? "View build" : "Review build history", systemImage: "hammer")
                    }.help(ws.building || ws.startingBuild ? "Build in progress. Show build activity." : "Review the previous development session before starting another.")
                } else if let project = ws.project, project.hasSpecificationWorkRemaining,
                          let coverage = project.workbookCoverage,
                          Workspace.WorkbookFollowUpBreakdown(rows: ws.workbookFollowUpRows(coverage))
                              .prefersReview(project: project, coverage: coverage) {
                    Button { ws.revealWorkbook() } label: {
                        Label(Workspace.WorkbookFollowUpBreakdown.reviewTitle, systemImage: "books.vertical")
                    }.blueprintPrimaryAction()
                } else if !hasSpecification {
                    Button {
                        requestMode = .build
                        includeImprovementRoutines = false
                        composerFocused = true
                    } label: { Label("Build task", systemImage: "hammer") }
                        .blueprintPrimaryAction().disabled(!ws.canStartDevelopmentFromUI(scoped: true))
                        .help(ws.developmentStartBlockReason(scoped: true) ?? "Prepare a focused development request. Choose Build in the composer when ready.")
                } else {
                    Button { Task { await ws.requestSpecificationBuild() } } label: {
                        Label(ws.shouldQueueDevelopmentTask ? "Queue build" : ws.project?.hasSpecificationWorkRemaining == true ? "Continue development" : "Build",
                              systemImage: ws.shouldQueueDevelopmentTask ? "text.badge.plus" : "hammer")
                    }.blueprintPrimaryAction().disabled(!ws.canRequestSpecificationBuildFromUI)
                        .help(ws.canRequestSpecificationBuildFromUI ? generalBuildHelp : ws.specificationBuildIssue ?? ws.developmentStartBlockReason() ?? generalBuildHelp)
                }
                Button { inspector.toggle() } label: { Image(systemName: "sidebar.right") }.help("Toggle project context").accessibilityLabel(inspector ? "Hide project context" : "Show project context")
            } else if let studio = ws.project?.ideaStudio, !studio.workbook.isEmpty {
                Button { inspector.toggle() } label: { Image(systemName: "sidebar.right") }
                    .help("Toggle the private idea workbook").accessibilityLabel(inspector ? "Hide idea workbook" : "Show idea workbook")
            }
        }
    }

    /// Keep the application identity, active project and managed-account state distinct on native toolbar chrome.
    private var workspaceIdentity: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                BlueprintMark(size: 14)
                Text("Blueprint").font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Blueprint")

            if let project = ws.project, project.name.caseInsensitiveCompare("Blueprint") != .orderedSame {
                Divider().frame(height: 13).accessibilityHidden(true)
                Text(project.name).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help(project.name).accessibilityLabel((project.isIdea ? "Idea: " : "Project: ") + project.name)
            }

            Divider().frame(height: 13).accessibilityHidden(true)
            Image(systemName: ws.connected ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ws.connected ? BlueprintForm.success : BlueprintForm.warning)
                .help("Account connection: \(ws.status)")
                .accessibilityLabel("Account connection")
                .accessibilityValue(ws.status)
        }
        .help((ws.project?.name ?? "Blueprint") + " · " + ws.status)
    }

    /// Make the automatic routine cost visible even when the Build panel is collapsed.
    private var generalBuildHelp: String {
        guard let project = ws.project else { return "Build the current specification" }
        let plan = BuildAutomaticPlan(project.routines)
        let action = ws.shouldQueueDevelopmentTask ? "Queue the current specification build" : project.hasSpecificationWorkRemaining ? "Continue development from the current specification and remaining requirements" : "Build the current specification"
        if plan.passes > 0 { return "\(action), then run \(plan.summary.lowercased()). For a single task, choose Build task in chat." }
        return "\(action). Automatic routines are disabled."
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Workspace").font(.headline)
                Spacer()
                Button { ws.newIdea() } label: {
                    Label("New", systemImage: "plus").font(.callout.weight(.medium))
                }
                    .buttonStyle(.bordered).controlSize(.regular).disabled(ws.busy)
                    .help("Start a new idea or project").accessibilityLabel("New project")
            }.padding(.horizontal, 14).padding(.top, 14)
            Button { ws.chooseProject() } label: {
                Label("Open existing project", systemImage: "folder").font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.borderless).disabled(ws.busy).padding(.horizontal, 14)
            ScrollViewReader { scroll in
                let visibleSelection = ws.visibleProjects.first(where: { $0.id == ws.selected })?.id
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if ws.loadingProjects {
                            Text("Loading projects…").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(9)
                        }
                        ForEach([true, false], id: \.self) { ideas in
                            let group = ws.visibleProjects.filter { $0.isIdea == ideas }
                            Text(ideas ? "Ideas" : "Projects").font(.caption.weight(.semibold))
                                .foregroundStyle(BlueprintForm.secondaryText).padding(.horizontal, 9).padding(.top, 8)
                                .accessibilityAddTraits(.isHeader)
                            if group.isEmpty {
                                Text(ideas ? "No saved ideas" : "No projects").font(.caption)
                                    .foregroundStyle(.secondary).padding(.horizontal, 9).padding(.vertical, 4)
                            }
                            ForEach(group) { project in
                            let active = ws.selected == project.id
                            let status = projectRowStatus(project, active: active)
                            Button { ws.select(project.id) } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: project.isIdea ? "lightbulb" : active ? "folder.fill" : "folder")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(active ? BlueprintForm.focus : Color.secondary)
                                        .frame(width: 26, height: 26)
                                        .background(active ? BlueprintForm.focus.opacity(0.10) : Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(project.name).font(.callout.weight(active ? .semibold : .regular))
                                            .lineLimit(1).truncationMode(.middle)
                                        if let status {
                                            Text(status).font(.caption2)
                                                .foregroundStyle(projectRowStatusColor(status, active: active))
                                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    Spacer(minLength: 2)
                                    if active && ws.busy {
                                        ProgressView().controlSize(.small)
                                            .accessibilityLabel("Project busy")
                                    }
                                }.padding(.horizontal, 9).padding(.vertical, 8)
                                .background(active ? BlueprintForm.focus.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                .overlay {
                                    if active { RoundedRectangle(cornerRadius: 9).strokeBorder(BlueprintForm.focus.opacity(0.20), lineWidth: 1) }
                                }
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!ws.canSwitchProjects && ws.selected != project.id)
                            .accessibilityAddTraits(ws.selected == project.id ? .isSelected : [])
                            .accessibilityLabel(project.name)
                            .accessibilityValue(active && ws.busy && !ws.building && !ws.startingBuild ? "Busy" : status ?? "")
                            .accessibilityHint(project.isIdea ? "Open the saved idea conversation" : "Open the project conversation")
                            .help(project.isIdea ? "Private idea conversation" : project.root)
                            .contextMenu {
                                if ws.selected == project.id {
                                    Button("Rename…") { name = project.name; rename = true }.disabled(ws.busy)
                                    Button("Project instructions…") {
                                        projectNotes = project.instructions
                                        ws.setBlockingDialog("projectInstructions", presented: true)
                                        projectInstructions = true
                                    }.disabled(ws.busy)
                                    Button(project.isIdea ? "Close idea" : "Close project") { ws.select(nil) }.disabled(ws.busy)
                                }
                                if project.isIdea {
                                    Button("Archive idea") {
                                        if ws.archiveIdea(project.id) { archivedIdeasExpanded = true }
                                    }.disabled(ws.busy || ws.projectPersistenceError != nil)
                                } else {
                                    Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: project.root)) }
                                    Divider()
                                    Button("Remove from workspace") { ws.removeProjectFromWorkspace(project.id) }
                                        .disabled(ws.busy || ws.projectPersistenceError != nil)
                                }
                            }.id(project.id)
                            }
                            if ideas && !ws.archivedIdeas.isEmpty {
                                archivedIdeas
                            }
                        }
                    }.padding(.horizontal, 9)
                }
                .onChange(of: visibleSelection, initial: true) { _, selection in
                    guard let selection else { return }
                    // Reveal the newly selected row after the list has incorporated it. Unrelated
                    // project updates leave the reader's manually chosen position alone.
                    DispatchQueue.main.async {
                        guard ws.selected == selection else { return }
                        scroll.scrollTo(selection)
                    }
                }
            }
            Spacer()
            Divider()
            HStack(spacing: 9) {
                Image(systemName: ws.connected ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(ws.connected ? BlueprintForm.success : BlueprintForm.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ws.status).font(.caption.weight(.medium)).lineLimit(1).help(ws.status)
                    if ws.connected { Text("Included usage").font(.caption2).foregroundStyle(BlueprintForm.secondaryText) }
                }
                Spacer()
                SettingsLink { Image(systemName: "gearshape").frame(width: 26, height: 26) }
                    .buttonStyle(.borderless).help("Settings").accessibilityLabel("Settings")
            }.padding(12)
        }.background(.background.secondary)
    }

    /// Show waiting work even when the project is inactive, without losing the active writer status.
    private func projectRowStatus(_ project: Project, active: Bool) -> String? {
        if active && (ws.building || ws.startingBuild) {
            return ws.approval != nil ? "Waiting for input" : "Development active"
        }
        if project.isIdea {
            if project.ideaStudio?.importingSpecification == true { return "Import pending" }
            if project.ideaStudio?.importsAwaitingReview.isEmpty == false { return "Review pending" }
            if project.ideaStudio?.proposalNeedsReview == true { return "Update needed" }
            return project.ideaStudio?.proposal == nil ? "Exploring" : "Ready to review"
        }
        if let waiting = project.developmentQueue?.count, waiting > 0 {
            return "\(waiting) waiting" + (project.developmentQueuePaused == true ? " · Paused" : "")
        }
        return active && !project.events.isEmpty ? project.developmentDisplayStatus : nil
    }

    /// Emphasize actionable development outcomes using the same semantic palette as the conversation.
    private func projectRowStatusColor(_ status: String, active: Bool) -> Color {
        if active && ws.approval != nil { return BlueprintForm.warning }
        if status == "Failed" { return BlueprintForm.failure }
        if ["Interrupted", Project.activityWarningStatus].contains(status) { return BlueprintForm.warning }
        if status == DevelopmentTaskOutcome.complete.label { return BlueprintForm.success }
        if [DevelopmentTaskOutcome.incomplete.label, DevelopmentTaskOutcome.blocked.label,
            DevelopmentTaskOutcome.unconfirmed.label].contains(status) { return BlueprintForm.warning }
        return BlueprintForm.secondaryText
    }

    /// Keep archived private ideas recoverable without crowding the active idea list.
    private var archivedIdeas: some View {
        DisclosureGroup(isExpanded: $archivedIdeasExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ws.archivedIdeas) { idea in
                    HStack(spacing: 6) {
                        Text(idea.name).font(.caption).lineLimit(1).help(idea.name)
                        Spacer(minLength: 2)
                        Button("Restore") { ws.select(idea.id) }
                            .buttonStyle(.borderless).font(.caption)
                            .disabled(ws.busy || ws.projectPersistenceError != nil)
                            .accessibilityLabel("Restore idea \(idea.name)")
                            .help("Restore and open this saved idea")
                        Button {
                            archivedIdeaToRemove = idea
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless).font(.caption)
                        .disabled(ws.busy || ws.projectPersistenceError != nil)
                        .accessibilityLabel("Remove archived idea \(idea.name)")
                        .help("Permanently remove this archived idea")
                    }.padding(.vertical, 3)
                }
            }.padding(.top, 5)
        } label: {
            Text("Archived ideas · \(ws.archivedIdeas.count)")
                .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
        }.padding(.horizontal, 9).padding(.top, 6)
    }

    /// A reopened project may already contain portable specifications.
    private var hasSpecification: Bool { ws.artifacts.contains { $0.isMarkdown } }

    /// Put an editable planning suggestion into an empty composer and preserve existing drafts.
    private func preparePlanningStarter(_ prompt: String) {
        guard ws.project?.ideaStudio?.importingSpecification != true,
              ws.composer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ws.attachments.isEmpty else { return }
        requestMode = .plan
        includeImprovementRoutines = false
        ws.composer = prompt
        composerFocused = true
    }

}

/// Surface improvement activity alongside chat without invalidating the conversation on each build event.
private struct ImprovementRunOverview: View {
    private enum RecommendationEntry { case count, featured }

    @Environment(Workspace.self) private var ws
    @FocusState private var focusedRecommendationEntry: RecommendationEntry?
    let onDiscuss: (ImprovementWorkItem) -> Void
    let onOpenAgents: () -> Void
    let onReviewTask: (RecommendationTaskDestination) -> Void
    let onReadDevelopment: (Message) -> Void
    @State private var showChecklist = false
    @State private var showSuggestions = false
    @State private var taskToReview: RecommendationTaskDestination?
    @State private var recommendationToDiscuss: ImprovementWorkItem?
    @State private var reviewingProjectID: UUID?
    @State private var featuredSuggestionID: UUID?

    var body: some View {
        let allItems = ws.project?.improvementWorkItems ?? []
        let items = allItems.filter(\.isChecklistItem)
        let prepared = Set((ws.project?.preparedTasks ?? []).compactMap(\.workItemID))
        let activeRecommendations = ws.building ? ws.project?.developmentTaskRun?.linkedWorkItemIDs ?? [] : []
        let reserved = prepared.union(ws.project?.queuedRecommendationIDs ?? []).union(activeRecommendations)
        let suggestions = ImprovementWorkItem.recommendationPreview(allItems.filter { !reserved.contains($0.id) })
        let hasSuggestionHistory = allItems.contains { $0.suggestion != nil }
        let active = ws.activeImprovementPass
        let developing = ws.building || ws.startingBuild
        let latestReport = developing ? nil : ws.project?.messages.last { $0.role == "development" && $0.productTestUpdate != true }
        let latestEvidence = latestReport?.developmentProgress?.observedWork
        let hasLatestResults = (latestEvidence?.changeEvents ?? 0) > 0 || (latestEvidence?.confirmedChecks ?? 0) > 0
        let earlierWork = !hasLatestResults && latestReport != nil
            ? ws.project?.messages.last { message in
                guard message.role == "development", message.productTestUpdate != true,
                      let evidence = message.developmentProgress?.observedWork else { return false }
                return evidence.changeEvents > 0 || evidence.confirmedChecks > 0
            }
            : nil
        if developing || active != nil || !items.isEmpty || hasSuggestionHistory || latestReport != nil {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if ws.building || ws.startingBuild { ProgressView().controlSize(.small).accessibilityLabel("Development running") }
                    Text(active?.title ?? (developing ? "Development" : "Improvements")).font(.caption.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if hasSuggestionHistory {
                        Button {
                            openRecommendationReview()
                        } label: {
                            Label(ImprovementWorkItem.recommendationCountLabel(suggestions.count), systemImage: "lightbulb")
                                .fixedSize(horizontal: true, vertical: false)
                                .font(.caption.weight(.medium))
                        }.buttonStyle(.bordered)
                            .accessibilityLabel(ImprovementWorkItem.recommendationReviewLabel(suggestions.count))
                            .focusable(interactions: .edit)
                            .focused($focusedRecommendationEntry, equals: .count)
                            .onKeyPress(keys: [.space, .return]) { _ in
                                openRecommendationReview()
                                return .handled
                            }
                    }
                    Button {
                        showChecklist = true
                    } label: {
                        Label(items.isEmpty ? "Checklist" : "\(items.filter { $0.status == .completed }.count)/\(items.count) done", systemImage: "checklist")
                            .font(.caption.weight(.medium))
                    }.buttonStyle(.bordered).accessibilityLabel("Open improvement checklist, \(items.filter { $0.status == .completed }.count) of \(items.count) completed")
                }
                if ws.building || ws.startingBuild {
                    if active == nil {
                        HStack(alignment: .firstTextBaseline) {
                            Text(ws.currentActivity.isEmpty ? "Preparing development…" : ws.currentActivity)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            Spacer(minLength: 4)
                            if let started = ws.buildStarted, ws.building {
                                Text(started, style: .timer).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let evidence = ws.developmentProgress.observedWork {
                        Text(evidence.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if active == nil, !ws.latestDevelopmentUpdate.isEmpty {
                        Text(InlineMarkdown.parse(ws.latestDevelopmentUpdate)).font(.caption).lineLimit(2)
                    }
                    if !ws.specialists.isEmpty {
                        Button(action: onOpenAgents) {
                            HStack {
                                Label("\(ws.specialists.filter(\.active).count) specialists active", systemImage: "person.2")
                                Spacer()
                                Text("View agents").foregroundStyle(BlueprintForm.focus)
                                Image(systemName: "chevron.right").font(.caption2)
                            }.font(.caption.weight(.medium))
                        }.buttonStyle(.plain)
                        ForEach(Array(ws.specialists.filter(\.active).prefix(3))) { agent in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(agent.name).fontWeight(.medium).lineLimit(1)
                                Text(agent.objective.isEmpty ? agent.status : agent.objective)
                                    .foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 0)
                            }.font(.caption)
                        }
                    }
                }
                if let latestReport, let report = DevelopmentReportPresentation(message: latestReport, preview: latestReport.developmentOutcome ?? latestReport.text) {
                    Button { onReadDevelopment(latestReport) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text").foregroundStyle(BlueprintForm.focus)
                                Text("Latest development").fontWeight(.medium)
                                Text(report.deliveryLabel ?? report.state)
                                    .foregroundStyle(report.outcome == .complete ? BlueprintForm.success : .secondary).lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption2)
                            }.font(.caption)
                            Text(report.title).font(.caption.weight(.semibold)).lineLimit(1)
                            if let evidence = latestReport.developmentProgress?.observedWork {
                                Text(evidence.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                if !evidence.recentPaths.isEmpty {
                                    Text(evidence.recentPaths.suffix(3).joined(separator: ", "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                            } else {
                                Text(InlineMarkdown.parse(String(report.narrative.prefix(280))))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Read the completed development report and its remaining work")
                }
                if let earlierWork, let evidence = earlierWork.developmentProgress?.observedWork {
                    Button { onReadDevelopment(earlierWork) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "checkmark.circle").foregroundStyle(BlueprintForm.focus)
                            Text("Previous recorded work").fontWeight(.medium)
                            Text(evidence.summary).foregroundStyle(.secondary).lineLimit(2)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption2)
                        }.font(.caption).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Read the earlier report containing recorded changes and checks")
                }
                if let next = suggestions.first {
                    Button {
                        openRecommendationReview(featuring: next.id)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "lightbulb").foregroundStyle(BlueprintForm.focus)
                            Text("Suggested next").font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
                            Text(next.title).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption2)
                        }.font(.caption).foregroundStyle(.primary)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .help(next.suggestion?.reason ?? "Review the recommendation")
                        .accessibilityLabel("Suggested next step: \(next.title)")
                        .focusable(interactions: .edit)
                        .focused($focusedRecommendationEntry, equals: .featured)
                        .onKeyPress(keys: [.space, .return]) { _ in
                            openRecommendationReview(featuring: next.id)
                            return .handled
                        }
                }
                if active != nil {
                    if let timing = ws.routineTiming, timing.target > 0 {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let elapsed = timing.elapsed()
                            let remaining = max(0, timing.target - elapsed)
                            HStack(spacing: 8) {
                                ProgressView(value: min(elapsed, timing.target), total: timing.target).tint(BlueprintForm.focus)
                                    .accessibilityLabel("Active work toward the routine minimum")
                                Text(remaining == 0 ? "Minimum reached" : "\(ImprovementTiming.format(ceil(remaining))) left")
                                    .font(.caption2.monospacedDigit()).foregroundStyle(BlueprintForm.secondaryText)
                            }.accessibilityElement(children: .combine)
                                .help("Observed active work time; approval waits and gaps between turns are excluded.")
                        }
                    }
                    if ws.approval != nil {
                        Text("Waiting for input · timer paused").font(.caption).foregroundStyle(BlueprintForm.warning)
                    } else if ws.stalledSessionElapsed != nil {
                        Text(ws.currentActivity).font(.caption).foregroundStyle(BlueprintForm.warning).lineLimit(2)
                    } else {
                        Text(items.first(where: { $0.status == .working })?.title ?? ws.currentActivity)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if !ws.latestImprovementUpdate.isEmpty {
                        Text(InlineMarkdown.parse(ws.latestImprovementUpdate)).font(.caption).lineLimit(2)
                    }
                }
            }.padding(.horizontal, 20).padding(.vertical, 7)
                .background(BlueprintForm.focus.opacity(0.045))
                .sheet(isPresented: $showChecklist) {
                    ImprovementChecklistView(onDiscuss: onDiscuss).environment(ws)
                }
                .sheet(isPresented: $showSuggestions, onDismiss: {
                    finishRecommendationReview(visibleFeaturedID: suggestions.first?.id)
                }) {
                    NextStepSuggestionsView(initialFilter: ImprovementWorkItem.initialRecommendationFilter(allItems),
                                            featuredSuggestionID: featuredSuggestionID, onDiscuss: { item in
                        recommendationToDiscuss = item
                        showSuggestions = false
                    }, onReviewTask: { destination in
                        taskToReview = destination
                        showSuggestions = false
                    }).environment(ws)
                }
        }
    }

    /// Bind a recommendation review and its return destination to the current project.
    private func openRecommendationReview(featuring id: UUID? = nil) {
        reviewingProjectID = ws.selected
        featuredSuggestionID = id
        focusedRecommendationEntry = nil
        showSuggestions = true
    }

    /// Restore or transfer focus after the sheet releases the workspace window.
    private func finishRecommendationReview(visibleFeaturedID: UUID?) {
        let discussion = recommendationToDiscuss
        let destination = taskToReview
        let projectID = reviewingProjectID
        let sourceID = featuredSuggestionID
        recommendationToDiscuss = nil
        taskToReview = nil
        reviewingProjectID = nil
        guard let projectID, ws.selected == projectID else { return }
        if let discussion {
            onDiscuss(discussion)
        } else if let destination {
            onReviewTask(destination)
        } else {
            let target: RecommendationEntry = sourceID != nil && sourceID == visibleFeaturedID ? .featured : .count
            Task { @MainActor in
                await Task.yield()
                guard ws.selected == projectID, !showSuggestions else { return }
                focusedRecommendationEntry = target
            }
        }
    }
}

/// Present the planner's proposed implementation task directly in the conversation.
private struct PreparedDevelopmentTaskCard: View {
    @Environment(Workspace.self) private var ws
    let task: PreparedDevelopmentTask
    @State private var includeRoutines = false
    enum Placement {
        case composer, conversation, queue
    }

    @State private var showFullBrief: Bool
    @State private var fullBriefHeight: CGFloat = 150
    let placement: Placement

    /// Keep the preview compact unless the user opened this draft specifically to review it.
    init(task: PreparedDevelopmentTask, placement: Placement = .composer, showsFullBrief: Bool = false) {
        self.task = task
        self.placement = placement
        _showFullBrief = State(initialValue: showsFullBrief)
    }

    var body: some View {
        let compact = placement != .composer
        let previewLines = compact ? 3 : 5
        let plan = BuildAutomaticPlan(task.buildInstallTarget == nil ? ws.project?.routines ?? [] : [])
        let linkedItem = task.workItemID.flatMap { id in ws.project?.improvementWorkItems?.first(where: { $0.id == id }) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(task.displayTitle, systemImage: "hammer")
                    .font(.callout.weight(.semibold)).lineLimit(2)
                    .accessibilityLabel("Prepared task: \(task.displayTitle)")
                Spacer()
                Button { ws.dismissPreparedDevelopmentTask(task.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss prepared task: \(task.displayTitle)")
                    .help("Dismiss prepared task")
                    .disabled(ws.startingBuild)
            }
            if let item = linkedItem {
                Label(item.title == task.displayTitle ? "Linked recommendation" : "Recommendation: \(item.title)", systemImage: "lightbulb")
                    .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
            }
            if ws.preparedTaskNeedsReview(task) {
                Label("Specification changed since preparation. Review this brief against the current project before approving.", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let target = task.buildInstallTarget {
                let destination = target.isBlueprint ? Bundle.main.bundleURL.standardizedFileURL.path : target.destination
                LabeledContent("Install destination", value: destination)
                    .font(.caption)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showFullBrief {
                ScrollView {
                    Text(task.brief).font(.callout).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { fullBriefHeight = $0 }
                }.frame(height: min(150, max(30, fullBriefHeight)))
                    .accessibilityLabel("Full prepared task scope")
            } else {
                Text(previewBrief(linkedItem)).font(.callout).lineLimit(previewLines).textSelection(.enabled)
            }
            Button(showFullBrief ? "Show less" : "Review full task") { showFullBrief.toggle() }
                .buttonStyle(.link).font(.caption)
                .accessibilityLabel((showFullBrief ? "Collapse task scope: " : "Review full task: ") + task.displayTitle)
                .accessibilityValue(showFullBrief ? "Expanded" : "Collapsed")
            if !task.images.isEmpty {
                Label("Reference images · " + task.images.map { Artifact(path: $0, text: "", hash: nil).designImageName }.joined(separator: ", "),
                      systemImage: "photo")
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText).lineLimit(2)
            }
            if let reason = ws.developmentStartBlockReason(scoped: true), !ws.canAcceptDevelopmentTask {
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    routineToggle(plan).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    approvalButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    routineToggle(plan)
                    HStack { Spacer(); approvalButton }
                }
            }
        }.padding(12).background(BlueprintForm.focus.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(BlueprintForm.focus.opacity(0.20)).allowsHitTesting(false) }
            .padding(.horizontal, placement == .composer ? 14 : 0).padding(.vertical, placement == .composer ? 5 : 0)
            .accessibilityElement(children: .contain)
    }

    /// Omit only exact, repeated generated recommendation headers from the collapsed preview.
    private func previewBrief(_ item: ImprovementWorkItem?) -> String {
        guard let item, let suggestion = item.suggestion, item.title == task.displayTitle else { return task.brief }
        let classification = suggestion.scope == .review ? "Requires explicit task review." : "Routine candidate only if authorized and in scope."
        let prefix = "Implement the reviewed next step: \(item.title).\n\nSaved recommendation: \(item.title)\n\nReview classification: \(classification)\n\n"
        guard task.brief.hasPrefix(prefix) else { return task.brief }
        return String(task.brief.dropFirst(prefix.count))
    }

    /// Describe the automatic workload before approving a task.
    @ViewBuilder private func routineToggle(_ plan: BuildAutomaticPlan) -> some View {
        if plan.passes > 0 {
            Toggle("Include \(plan.summary)", isOn: $includeRoutines).toggleStyle(.checkbox).font(.caption)
        }
    }

    /// Approve immediately or append to the waiting queue according to current activity.
    private var approvalButton: some View {
        Button { Task { await ws.runPreparedDevelopmentTask(task.id, includeRoutines: includeRoutines) } } label: {
            Label(ws.shouldQueueDevelopmentTask ? "Queue task" : "Run task", systemImage: ws.shouldQueueDevelopmentTask ? "text.badge.plus" : "play.fill")
        }.blueprintPrimaryAction().disabled(!ws.canAcceptDevelopmentTask)
            .accessibilityLabel((ws.shouldQueueDevelopmentTask ? "Queue task: " : "Run task: ") + task.displayTitle)
    }
}

/// Manage approved waiting tasks independently of planning and improvement suggestions.
private struct DevelopmentQueueView: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    @State private var editing: QueuedDevelopmentTask?
    @State private var removing: QueuedDevelopmentTask?
    @State private var queueContentHeight: CGFloat?
    @State private var visibleTaskID: UUID?
    @State private var queueRowFrames: [UUID: CGRect] = [:]
    @State private var queueViewport = CGRect.zero
    @State private var queueDropTarget: UUID?
    let onReviewHistory: () -> Void
    var destination: RecommendationTaskDestination?

    var body: some View {
        let preparedTaskID: UUID? = if case .prepared(let id) = destination { id } else { nil }
        let approvedTaskID: UUID? = if case .approved(let id) = destination { id } else { nil }
        let tasks = ws.project?.developmentQueue ?? []
        let availableApprovedTaskID = tasks.first { $0.id == approvedTaskID }?.id
        let drafts = ws.project?.preparedTasks ?? []
        let selectedDraft = drafts.first { $0.id == preparedTaskID }
        let otherDrafts = drafts.filter { $0.id != preparedTaskID }

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Development queue").font(.title2.weight(.semibold))
                    if let project = ws.project {
                        Text(project.name).font(.callout)
                            .foregroundStyle(BlueprintForm.secondaryText).lineLimit(1)
                    }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if (ws.building || ws.startingBuild) &&
                !(ws.isDispatchingQueuedTask && tasks.contains(where: { $0.dispatching == true })) {
                activeTask
            }
            PendingApprovalNotice()
            if approvedTaskID != nil && availableApprovedTaskID == nil {
                Label("The selected task is no longer in the waiting queue.", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(BlueprintForm.secondaryText)
            }
            if !tasks.isEmpty {
                queueControls(tasks.count)
            }
            if tasks.isEmpty && drafts.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let selectedDraft {
                            PreparedDevelopmentTaskCard(task: selectedDraft, placement: .queue, showsFullBrief: true)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(BlueprintForm.focus, lineWidth: 2)
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                                .id(selectedDraft.id)
                        }
                        ForEach(Array(tasks.enumerated()), id: \.element.id) { offset, task in
                            QueuedTaskRow(task: task, offset: offset,
                                          dropTargeted: queueDropTarget == task.id,
                                          onDrag: { point, finished in updateQueueDrag(task.id, point: point, finished: finished) },
                                          onCancelDrag: { queueDropTarget = nil },
                                          canMoveUp: offset > 0 && tasks[offset - 1].dispatching != true && tasks[offset - 1].isSpecificationBuild == task.isSpecificationBuild,
                                          canMoveDown: offset < tasks.count - 1 && tasks[offset + 1].dispatching != true && tasks[offset + 1].isSpecificationBuild == task.isSpecificationBuild,
                                          onReview: { review(task) },
                                          onRemove: {
                                              if task.dispatching == true { removing = task }
                                              else { ws.removeQueuedTask(task.id) }
                                          })
                                .overlay {
                                    if approvedTaskID == task.id {
                                        RoundedRectangle(cornerRadius: 10)
                                            .strokeBorder(BlueprintForm.focus, lineWidth: 2)
                                            .allowsHitTesting(false)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                                    queueRowFrames[task.id] = frame
                                }
                                .id(task.id)
                        }
                        if !otherDrafts.isEmpty {
                            if !tasks.isEmpty { Divider().padding(.vertical, 4) }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Awaiting your approval").font(.headline)
                                Text("Review a prepared task before it joins the queue or starts development.")
                                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                            }
                            ForEach(otherDrafts) { task in PreparedDevelopmentTaskCard(task: task, placement: .queue).id(task.id) }
                        }
                    }.padding(2)
                        .scrollTargetLayout()
                        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { queueContentHeight = $0 }
                }
                .scrollPosition(id: $visibleTaskID, anchor: .center)
                .task(id: availableApprovedTaskID) {
                    if let availableApprovedTaskID { visibleTaskID = availableApprovedTaskID }
                }
                .frame(height: min(400, max(80, queueContentHeight ?? CGFloat(tasks.count * 106 + drafts.count * 185))))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { queueViewport = $0 }
            }
        }
        .padding(22).frame(width: 560)
        .sheet(item: $editing) { task in
            QueuedTaskReviewSheet(task: task).environment(ws)
        }
        .alert("Remove uncertain submission?", isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        ), presenting: removing) { task in
            Button("Cancel", role: .cancel) { removing = nil }
            Button("Remove from queue", role: .destructive) {
                ws.removeQueuedTask(task.id)
                removing = nil
            }
        } message: { _ in
            Text("Only remove this entry after reviewing the previous build history. A submitted task may have already run.")
        }
    }

    /// Resolve drag locations within this sheet and retain the Workspace's approval and dispatch guards.
    private func updateQueueDrag(_ id: UUID, point: CGPoint, finished: Bool) {
        let tasks = ws.project?.developmentQueue ?? []
        let target = tasks.first { task in
            task.id != id && queueViewport.contains(point) && queueRowFrames[task.id]?.contains(point) == true
        }
        let validTarget: UUID?
        if let source = tasks.firstIndex(where: { $0.id == id }),
           let target, let destination = tasks.firstIndex(where: { $0.id == target.id }),
           tasks[source].isSpecificationBuild == target.isSpecificationBuild,
           tasks[min(source, destination)...max(source, destination)].allSatisfy({ $0.dispatching != true }),
           ws.planningRecommendationTaskID == nil {
            validTarget = target.id
        } else { validTarget = nil }
        if finished {
            queueDropTarget = nil
            if let validTarget { ws.moveQueuedTask(id, to: validTarget) }
        } else { queueDropTarget = validTarget }
    }

    /// Pause waiting work before opening its scope editor so the previous approval cannot dispatch mid-review.
    private func review(_ task: QueuedDevelopmentTask) {
        guard let current = ws.project?.developmentQueue?.first(where: { $0.id == task.id }),
              current.dispatching != true else { return }
        if ws.project?.developmentQueuePaused != true { ws.pauseDevelopmentQueue() }
        editing = current
    }

    /// Show the current writer independently of the approved waiting order.
    private var activeTask: some View {
        let preparing = ws.startingBuild
        let activePass = ws.activeImprovementPass
        let status = ws.approval != nil ? "Waiting for input" : preparing ? "Preparing development" : activePass != nil ? "Running improvement" : "Running now"
        let currentBrief = activePass?.title ?? (ws.building ? ws.project?.developmentTaskRun?.displayTitle : nil)
        return HStack(alignment: .top, spacing: 10) {
            if ws.approval != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.callout).foregroundStyle(BlueprintForm.warning)
            } else {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(status).font(.caption.weight(.semibold))
                    .foregroundStyle(ws.approval != nil ? BlueprintForm.warning : BlueprintForm.focus)
                Text(currentBrief ?? (preparing ? "Checking included usage and project history." : "Development in progress"))
                    .font(.callout.weight(.medium)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }.padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BlueprintForm.focus.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .combine)
    }

    /// Keep the current queue state and its next available action visible above the waiting tasks.
    private func queueControls(_ count: Int) -> some View {
        let paused = ws.project?.developmentQueuePaused == true
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(count) waiting").font(.headline)
                if paused {
                    Label("Paused", systemImage: "pause.circle")
                        .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
                }
                Spacer()
                if paused, let next = ws.project?.developmentQueue?.first,
                   next.dispatching == true && !ws.isDispatchingQueuedTask {
                    Button("Review build history") { dismiss(); onReviewHistory() }.blueprintPrimaryAction()
                } else if paused, let next = ws.project?.developmentQueue?.first,
                          next.dispatching != true, ws.queuedTaskNeedsReview(next) {
                    Button("Review next task") { review(next) }.blueprintPrimaryAction()
                } else if paused {
                    if !ws.busy {
                        Button("Run next only") { ws.runNextQueuedTask() }
                            .disabled(!ws.canRunNextQueuedTask)
                            .help("Run just the next approved task and keep the rest paused")
                    }
                    Button("Resume queue") { ws.resumeDevelopmentQueue() }
                        .blueprintPrimaryAction()
                        .disabled(!ws.canResumeDevelopmentQueue)
                        .help("Resume automatic execution of waiting tasks in this order")
                } else {
                    Button("Pause queue") { ws.pauseDevelopmentQueue() }
                        .help("Keep waiting tasks paused without stopping the active build")
                }
            }
            if let notice = ws.project?.developmentQueueNotice, notice != "Paused by you." {
                Text(notice).font(.callout).foregroundStyle(BlueprintForm.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Explain how to add work without occupying a full-height list when the queue is empty.
    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 29, weight: .regular)).foregroundStyle(BlueprintForm.focus)
                .accessibilityHidden(true)
            Text("No tasks waiting").font(.headline)
            Text("When development is running, use Build task in chat or approve a prepared task to add it to this queue.")
                .font(.callout).foregroundStyle(BlueprintForm.secondaryText)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360)
        }
        .padding(.vertical, 17)
        .frame(maxWidth: .infinity)
    }
}

/// A waiting task retains plain-text scope, numbered order, routine context and explicit actions.
private struct QueuedTaskRow: View {
    @Environment(Workspace.self) private var ws
    @GestureState private var dragging = false
    let task: QueuedDevelopmentTask
    let offset: Int
    let dropTargeted: Bool
    let onDrag: (CGPoint, Bool) -> Void
    let onCancelDrag: () -> Void
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onReview: () -> Void
    let onRemove: () -> Void

    var body: some View {
        let planningTask = ws.planningRecommendationTaskID == task.id
        let dispatching = task.dispatching == true || planningTask
        let canReorder = !dispatching && ws.planningRecommendationTaskID == nil
        let activeDispatch = planningTask || (dispatching && ws.isDispatchingQueuedTask)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 7) {
                if canReorder {
                    Image(systemName: "line.3.horizontal")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BlueprintForm.secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                            .updating($dragging) { _, state, _ in state = true }
                            .onChanged { onDrag($0.location, false) }
                            .onEnded { onDrag($0.location, true) })
                        .onChange(of: dragging) { _, active in if !active { onCancelDrag() } }
                        .help("Drag task to reorder")
                        .accessibilityHidden(true)
                }
                Text("\(offset + 1).")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(BlueprintForm.secondaryText)
                    .padding(.top, 3)
                    .accessibilityLabel("Position \(offset + 1)")
                DisclosureGroup {
                    Text(task.brief ?? task.originalRequest).font(.callout)
                        .foregroundStyle(.primary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 5)
                } label: {
                    Text(task.title).font(.callout.weight(.medium))
                        .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if dispatching {
                Label(planningTask ? "Planning recommendation" : activeDispatch ? "Preparing submission" : "Review required · previous submission uncertain",
                      systemImage: activeDispatch ? "hourglass" : "exclamationmark.circle")
                    .font(.caption).foregroundStyle(activeDispatch ? BlueprintForm.secondaryText : BlueprintForm.warning)
            } else if ws.queuedTaskNeedsReview(task) {
                Label(task.reviewReason ?? "Review required", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if task.needsRecommendationPlan == true && !planningTask {
                Label("Queued for planning", systemImage: "list.bullet").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
            }
            if task.isSpecificationBuild && !dispatching {
                Text("Runs after scoped tasks using the latest specification")
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
            }
            HStack(spacing: 8) {
                Text(routineSummary).font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                Spacer()
                Button { ws.moveQueuedTask(task.id, direction: -1) } label: {
                    Image(systemName: "arrow.up")
                }
                .accessibilityLabel("Move task up").accessibilityHint(task.title)
                .help("Move task up").disabled(!canMoveUp || dispatching || ws.planningRecommendationTaskID != nil)
                Button { ws.moveQueuedTask(task.id, direction: 1) } label: {
                    Image(systemName: "arrow.down")
                }
                .accessibilityLabel("Move task down").accessibilityHint(task.title)
                .help("Move task down").disabled(!canMoveDown || dispatching || ws.planningRecommendationTaskID != nil)
                if !dispatching {
                    Button("Review…", action: onReview)
                        .accessibilityLabel("Review task").accessibilityHint(task.title)
                }
                Button("Remove", role: .destructive, action: onRemove)
                    .accessibilityLabel("Remove task").accessibilityHint(task.title)
                    .disabled(activeDispatch)
            }.buttonStyle(.borderless)
        }
        .padding(12)
        .background(dropTargeted ? BlueprintForm.focus.opacity(0.12) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(dropTargeted ? BlueprintForm.focus : BlueprintForm.border.opacity(0.45))
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
    }

    /// Reflect the exact routine configuration attached to the approved task.
    private var routineSummary: String {
        let passes = ImprovementPass.queue(task.approvedRoutines, automatic: true).count
        return passes > 0 ? "\(passes) automatic \(passes == 1 ? "pass" : "passes")" : "Task only"
    }
}

/// Review an approved request in a native editor and explicitly reconfirm any changed scope.
private struct QueuedTaskReviewSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    @State private var brief: String
    @State private var title: String
    @State private var includeRoutines: Bool
    @State private var reviewError: String?
    @State private var referenceReview: Workspace.DevelopmentReferenceReview?
    let task: QueuedDevelopmentTask

    init(task: QueuedDevelopmentTask) {
        self.task = task
        _brief = State(initialValue: task.brief ?? task.originalRequest)
        _title = State(initialValue: task.title)
        _includeRoutines = State(initialValue: task.includeRoutines)
    }

    var body: some View {
        let currentRoutines = (ws.project?.routines ?? []).filter { $0.automatic && $0.valid }
        let consideredRoutines = task.includeRoutines ? task.approvedRoutines : currentRoutines
        let passCount = BuildAutomaticPlan(consideredRoutines).passes
        VStack(alignment: .leading, spacing: 13) {
            Text("Review queued task").font(.title2.weight(.semibold))
            Label("The queue is paused while you review. Approve changes, then resume the queue when ready.", systemImage: "pause.circle")
                .font(.callout).foregroundStyle(BlueprintForm.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if ws.queuedTaskNeedsReview(task) {
                Label(task.reviewReason ?? "Review required", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Task name").font(.callout.weight(.medium))
                TextField("Short descriptive name", text: $title).blueprintField().accessibilityLabel("Task name")
                if title.trimmingCharacters(in: .whitespacesAndNewlines).count > 100 {
                    Text("Use 100 characters or fewer.").font(.caption).foregroundStyle(BlueprintForm.warning)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Task scope").font(.callout.weight(.medium))
                if task.isRecommendationBatch {
                    ScrollView {
                        Text(brief).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 200).accessibilityLabel("Approved findings in this batch")
                    Text("These \(task.linkedWorkItemIDs.count) findings share one approved task. Remove the batch to approve them individually or change their scope.")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                } else {
                    BlueprintEditor(text: $brief, placeholder: "Describe the task to implement…")
                        .frame(height: 200).accessibilityLabel("Task scope")
                }
            }
            if passCount > 0 && !task.isRecommendationBatch {
                Toggle("Include automatic routines (\(passCount) \(passCount == 1 ? "pass" : "passes"))", isOn: $includeRoutines)
                if includeRoutines && task.includeRoutines && currentRoutines != task.approvedRoutines {
                    Text("This task retains its originally approved routines. New settings apply to newly approved tasks.")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                }
            } else if task.includeRoutines {
                Text("No previously approved routine passes are available for this task.")
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
            }
            if let referenceReview {
                TaskReferenceReviewGallery(paths: referenceReview.references.map(\.path), width: 110, height: 108) { index, _ in
                    let reference = referenceReview.references[index]
                    Group {
                        if let preview = reference.preview {
                            Image(decorative: preview, scale: 1).resizable().scaledToFit()
                        } else {
                            Image(systemName: "photo.badge.exclamationmark").font(.title2)
                                .foregroundStyle(BlueprintForm.warning)
                        }
                    }.frame(width: 110, height: 72, alignment: reference.preview == nil ? .center : .leading)
                    if let issue = reference.issue {
                        Text(issue).font(.caption).foregroundStyle(BlueprintForm.warning)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if referenceReview.hashes == nil {
                    Button("Reload reference images") {
                        self.referenceReview = ws.reviewQueuedTaskReferences(task.id)
                        reviewError = nil
                    }
                }
            }
            Text(task.isRecommendationBatch ? "Confirm the approved findings against the current specification." : "Approving confirms the revised scope against the current specification and references.")
                .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let reviewError {
                Label(reviewError, systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PendingApprovalNotice()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Approve changes") {
                    if ws.editQueuedTask(task.id, brief: brief, includeRoutines: includeRoutines && passCount > 0,
                                         title: title, reviewedReferenceHashes: referenceReview?.hashes) {
                        dismiss()
                    } else {
                        reviewError = ws.error ?? "This task could not be updated. Your edits remain here."
                        referenceReview = ws.reviewQueuedTaskReferences(task.id)
                    }
                }.blueprintPrimaryAction()
                    .disabled(brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              title.trimmingCharacters(in: .whitespacesAndNewlines).count > 100 ||
                              (!task.images.isEmpty && referenceReview?.hashes == nil))
            }
        }
        .padding(22).frame(width: 520)
        .task { referenceReview = ws.reviewQueuedTaskReferences(task.id) }
    }
}

/// Show the reference attachments in queued and retry approval sheets.
struct TaskReferenceReviewGallery<Preview: View>: View {
    let paths: [String]
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder var preview: (Int, String) -> Preview

    var body: some View {
        if !paths.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Reference images (\(paths.count))").font(.callout.weight(.medium))
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(paths.indices, id: \.self) { index in
                            let file = paths[index]
                            VStack(alignment: .leading, spacing: 4) {
                                preview(index, file)
                                Text(Artifact(path: file, text: "", hash: nil).designImageName)
                                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                                    .lineLimit(1).truncationMode(.middle).help(URL(fileURLWithPath: file).lastPathComponent)
                            }.frame(width: width, alignment: .leading)
                        }
                    }
                }.frame(height: height + 28)
            }
        }
    }
}

/// Scope conversation layout and composer observation independently of the surrounding workspace.
private struct ConversationPane: View {
    @Environment(Workspace.self) private var ws
    @Binding var inspector: Bool
    @Binding var requestMode: RequestMode
    @Binding var includeImprovementRoutines: Bool
    @Binding var scrollingConversationProject: UUID?
    let composerFocus: Binding<Bool>
    let onPreparePlanningStarter: (String) -> Void
    @State private var followConversation = true
    @State private var conversationWindow = ConversationWindow()
    @State private var shiftingHistory = false
    // Let the lazy stack lay out its first rows before the appearance callback anchors the latest message.
    @State private var conversationPosition = ScrollPosition()
    private var scrollingConversation: Bool {
        guard let scrollingConversationProject else { return false }
        return scrollingConversationProject == ws.selected
    }
    @State private var latestScrollPending = false
    @State private var composerWidth: CGFloat = 360
    @State private var composerHeight: CGFloat = BlueprintComposerMetrics.minimumHeight
    @State private var showConversationSearch = false
    @State private var conversationQuery = ""
    @State private var completedConversationQuery = ""
    @State private var conversationMatches: [UUID] = []
    @State private var conversationSearchTarget: UUID?
    @State private var conversationSearchJump = 0
    @State private var streamingMessageID = UUID()
    @State private var showIdeaImport = false
    @State private var showDevelopmentQueue = false
    @State private var developmentQueueDestination: RecommendationTaskDestination?
    @State private var readingMessage: Message?
    @State private var readingQuery: String?
    @FocusState private var searchFocused: Bool

    private struct SearchKey: Equatable {
        let project: UUID
        let query: String
        let messageCount: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            if ws.loadingProjects {
                Spacer()
                VStack(spacing: 14) {
                    BlueprintMark(size: 42)
                    ProgressView().controlSize(.small)
                    Text("Opening your workspace…").font(.callout).foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
                Spacer()
            } else if let project = ws.project {
                conversationHeader
                if !project.isIdea {
                    ImprovementRunOverview(onDiscuss: { item in
                        onPreparePlanningStarter(item.discussionPrompt)
                    }, onOpenAgents: {
                        inspector = true
                        ws.tab = "Build"
                    }, onReviewTask: { openDevelopmentQueue(at: $0) }, onReadDevelopment: openMessageReader)
                }
                if showConversationSearch { conversationSearchBar(project) }
                if project.isIdea && project.messages.isEmpty && !ws.planning && !ws.startingPlan && !ws.imageGenerating {
                    if project.ideaStudio?.importingSpecification == true {
                        VStack(spacing: 12) {
                            Image(systemName: "doc.on.clipboard").font(.system(size: 34))
                                .foregroundStyle(BlueprintForm.focus).accessibilityHidden(true)
                            Text("Specification import pending").font(.title2.weight(.semibold))
                            Button("Open import editor") { showIdeaImport = true }.blueprintPrimaryAction()
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        IdeaWelcomeView(onExplore: {
                            onPreparePlanningStarter("Suggest ten distinct, practical software project ideas I could build. Let's explore them together.")
                        }, onDevelop: {
                            onPreparePlanningStarter("I'd like to explore and refine an idea for ")
                        }, onImport: {
                            ws.beginIdeaImport()
                            showIdeaImport = true
                        }, onOpen: ws.chooseProject)
                    }
                } else if project.messages.isEmpty && !ws.planning && !ws.startingPlan && !ws.imageGenerating && !ws.building && !ws.startingBuild {
                    let compactStarter = composerWidth < 420
                    ScrollView {
                        VStack(alignment: .leading, spacing: compactStarter ? 11 : 16) {
                            BlueprintMark(size: compactStarter ? 34 : 42)
                            Text(workspaceWelcomeTitle(project))
                                .font(.system(size: compactStarter ? 26 : 32, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(workspaceWelcomeDescription(project))
                                .font(compactStarter ? .body : .title3).foregroundStyle(BlueprintForm.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            ViewThatFits(in: .horizontal) {
                                HStack { starterIdeas }
                                VStack(alignment: .leading, spacing: 8) { starterIdeas }
                            }
                        }.frame(maxWidth: 560, alignment: .leading).padding(compactStarter ? 20 : 30)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }.defaultScrollAnchor(.center, for: .alignment)
                } else {
                    Group {
                        let range = conversationWindow.range(total: project.messages.count)
                        let compactRows = lightweightConversation
                        let retryRequests = compactRows ? [:] : retryRequests(in: project.messages, range: range)
                        let preparedByReply = Dictionary(grouping: project.preparedTasks, by: \.replyMessageID)
                        VStack(spacing: 6) {
                            ScrollView {
                                // The history window is already bounded; eager layout avoids repeated lazy placement during streaming.
                                VStack(alignment: .leading, spacing: 24) {
                                    if range.lowerBound > 0 {
                                        Button("Earlier messages") {
                                            shiftHistory(older: true, project: project)
                                        }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                                    }
                                    ForEach(project.messages[range]) { message in
                                        VStack(alignment: .leading, spacing: 10) {
                                            if compactRows {
                                                concurrentMessagePreview(message)
                                            } else {
                                                messageRow(message, precedingRequest: retryRequests[message.id])
                                            }
                                            ForEach(preparedByReply[message.id] ?? []) { task in
                                                PreparedDevelopmentTaskCard(task: task, placement: .conversation)
                                                    .id(task.id)
                                            }
                                        }
                                            .overlay {
                                                if showConversationSearch && conversationQuery == completedConversationQuery && conversationSearchTarget == message.id {
                                                    RoundedRectangle(cornerRadius: 10)
                                                        .strokeBorder(BlueprintForm.focus.opacity(0.60), lineWidth: 1.5)
                                                        .padding(-5).allowsHitTesting(false)
                                                }
                                            }
                                            .padding(.bottom, message.id == project.messages.last?.id && !ws.planning && !ws.startingPlan && !ws.imageGenerating ? 10 : 0)
                                            .id(message.id)
                                    }
                                    if range.upperBound < project.messages.count {
                                        Button("Newer messages") {
                                            shiftHistory(older: false, project: project)
                                        }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                                    } else {
                                        if ws.building || ws.startingBuild {
                                            LiveDevelopmentProgressCard(onHeightChange: {
                                                if !ws.planning && !ws.startingPlan && !ws.imageGenerating { scrollToLatest() }
                                            }).id(ws.developmentProgressID)
                                        }
                                        if ws.planning || ws.startingPlan || ws.imageGenerating {
                                            streamingRow(onHeightChange: scrollToLatest).padding(.bottom, 10).id(streamingMessageID)
                                        }
                                    }
                                }.scrollTargetLayout()
                                    .frame(maxWidth: 740).padding(.horizontal, 24).padding(.vertical, 24)
                                    .frame(maxWidth: .infinity)
                            }
                            .defaultScrollAnchor(.bottom, for: .alignment)
                            .scrollPosition($conversationPosition)
                            .onAppear {
                                if followConversation { scrollToLatest() }
                            }
                            .onChange(of: followConversation) { _, following in
                                if following { conversationWindow.latest() }
                                else { conversationWindow.freeze(total: project.messages.count) }
                            }
                            .onChange(of: project.messages.count) { previous, _ in
                                if followConversation && !scrollingConversation { scrollToLatest() }
                                else { conversationWindow.freeze(total: previous) }
                            }
                            .onChange(of: project.preparedTasks.map(\.id)) { _, _ in
                                if followConversation && !scrollingConversation { scrollToLatest() }
                            }
                            .onChange(of: composerHeight) { _, _ in
                                if followConversation && !scrollingConversation { scrollToLatest() }
                            }
                            .onChange(of: ws.startingPlan) { _, starting in
                                if starting {
                                    followConversation = true
                                    if scrollingConversationProject == project.id { scrollingConversationProject = nil }
                                    conversationWindow.latest()
                                    scrollToLatest()
                                }
                            }
                            .onChange(of: ws.planning || ws.startingPlan || ws.imageGenerating) { _, _ in
                                if followConversation { scrollToLatest() }
                            }
                            .onChange(of: compactRows) { _, _ in
                                if followConversation { scrollToLatest() }
                            }
                            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { previous, current in
                                guard !shiftingHistory else { return }
                                let atLatest = range.upperBound == project.messages.count
                                let next = atLatest && BlueprintScrollFollow.update(from: previous, to: current,
                                                                       following: followConversation,
                                                                       userScrolling: scrollingConversation)
                                if next != followConversation { followConversation = next }
                                if next && !scrollingConversation && previous.containerSize != current.containerSize {
                                    scrollToLatest()
                                }
                            }
                            .onScrollPhaseChange { _, phase, context in
                                if scrollingConversation && phase == .idle && !shiftingHistory {
                                    let nearEnd = BlueprintScrollFollow.nearEnd(context.geometry)
                                    followConversation = range.upperBound == project.messages.count && nearEnd
                                    if context.geometry.visibleRect.minY < 80 && range.lowerBound > 0 {
                                        shiftHistory(older: true, project: project)
                                    } else if nearEnd && range.upperBound < project.messages.count {
                                        shiftHistory(older: false, project: project)
                                    }
                                }
                                let scrolling = phase == .tracking || phase == .interacting || phase == .decelerating
                                if scrolling {
                                    if ws.selected == project.id && scrollingConversationProject != project.id {
                                        scrollingConversationProject = project.id
                                    }
                                } else if scrollingConversationProject == project.id {
                                    scrollingConversationProject = nil
                                }
                            }
                            .onDisappear {
                                if scrollingConversationProject == project.id { scrollingConversationProject = nil }
                            }
                            .onChange(of: conversationSearchJump) { _, _ in
                                if showConversationSearch, let target = conversationSearchTarget,
                                   let offset = project.messages.firstIndex(where: { $0.id == target }) {
                                    followConversation = false
                                    conversationWindow.reveal(offset, total: project.messages.count)
                                    DispatchQueue.main.async { conversationPosition.scrollTo(id: target, anchor: .top) }
                                }
                            }
                            if !followConversation || range.upperBound < project.messages.count {
                                Button {
                                    followConversation = true
                                    conversationWindow.latest()
                                    scrollToLatest()
                                } label: {
                                    Label("Latest message", systemImage: "arrow.down.to.line")
                                        .font(.caption.weight(.medium))
                                }.buttonStyle(.bordered).padding(.bottom, 5)
                            }
                        }
                    }
                }
                if !ws.connected || ws.loginPending || ws.signingIn {
                    HStack {
                        if !ws.loginPending && !ws.signingIn { Text(ws.status).font(.callout) }
                        Spacer(minLength: 0)
                        ManagedConnectionAction()
                    }.padding(12).background((ws.loginPending || ws.signingIn ? BlueprintForm.focus : Color.orange).opacity(0.08))
                }
                if let studio = project.ideaStudio {
                    if let proposal = studio.proposal { IdeaProposalCard(proposal: proposal).id(proposal.id) }
                    if studio.importingSpecification {
                        HStack {
                            Label("Paste your complete specification", systemImage: "doc.on.clipboard")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Button("Cancel import") { ws.cancelIdeaImport() }.buttonStyle(.link).font(.caption)
                        }.padding(.horizontal, 24).padding(.vertical, 6)
                    }
                } else if let task = project.preparedTasks.last(where: { $0.replyMessageID == nil }) {
                    PreparedDevelopmentTaskCard(task: task).id(task.id)
                }
                if !project.isIdea, project.workbookApplication != nil || project.workbookReview?.changes.isEmpty == false || project.workbookReview?.issues.isEmpty == false {
                    HStack(spacing: 8) {
                        Label(project.workbookApplication != nil ? "Workbook recovery needed" : "Workbook review ready", systemImage: "books.vertical")
                            .font(.caption.weight(.medium))
                        if let review = project.workbookReview, project.workbookApplication == nil {
                            Text("\(review.changes.count) \(review.changes.count == 1 ? "change" : "changes")").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button("Open workbook") { ws.revealWorkbook() }.buttonStyle(.link).font(.caption)
                    }.padding(.horizontal, 24).padding(.vertical, 6)
                }
                ComposerPane(requestMode: $requestMode, includeImprovementRoutines: $includeImprovementRoutines,
                             composerWidth: $composerWidth, composerHeight: $composerHeight, composerFocus: composerFocus,
                             onImportIdea: { ws.beginIdeaImport(); showIdeaImport = true })
            } else {
                Spacer()
                VStack(spacing: 17) {
                    BlueprintMark(size: 78)
                    Text("Give your ideas shape.").font(.system(size: 32, weight: .semibold))
                    Text("Discuss it. Design it. Build it.").font(.title3.weight(.medium))
                    Text("Explore a new idea or open a project you're already building.")
                        .font(.body).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 330)
                    Button("New project") { ws.newIdea() }.blueprintPrimaryAction().controlSize(.large).disabled(ws.busy)
                    Button("Open existing project") { ws.chooseProject() }.buttonStyle(.link).disabled(ws.busy)
                }.padding()
                Spacer()
            }
        }.background(Color(nsColor: .windowBackgroundColor))
            .sheet(isPresented: $showIdeaImport, onDismiss: { ws.checkpointDraft(); composerFocus.wrappedValue = true }) {
                IdeaSpecificationImportView(onDone: { showIdeaImport = false }).environment(ws)
            }
            .sheet(item: $readingMessage, onDismiss: {
                ws.setBlockingDialog("conversationReader", presented: false)
                readingQuery = nil
            }) { message in
                FullMessageReader(message: message, query: readingQuery, onOpenURL: ws.openArtifactLink,
                                  onDone: { readingMessage = nil })
            }
    }

    /// Slide the lazy history by half a window and keep its shared edge message in view.
    private func shiftHistory(older: Bool, project: Project) {
        guard !shiftingHistory,
              let retained = conversationWindow.slide(older: older, total: project.messages.count) else { return }
        shiftingHistory = true
        followConversation = false
        let target = project.messages[retained].id
        DispatchQueue.main.async {
            conversationPosition.scrollTo(id: target, anchor: older ? .top : .bottom)
            shiftingHistory = false
        }
    }

    /// Anchor the latest actual message after the bounded conversation window changes.
    private func scrollToLatest() {
        guard followConversation, !scrollingConversation, !latestScrollPending else { return }
        latestScrollPending = true
        DispatchQueue.main.async {
            latestScrollPending = false
            guard followConversation, !scrollingConversation else { return }
            if ws.planning || ws.startingPlan || ws.imageGenerating {
                conversationPosition.scrollTo(id: streamingMessageID, anchor: .bottom)
            } else if ws.building || ws.startingBuild {
                conversationPosition.scrollTo(id: ws.developmentProgressID, anchor: .bottom)
            } else if let last = ws.project?.messages.last?.id {
                conversationPosition.scrollTo(id: last, anchor: .bottom)
            } else {
                conversationPosition.scrollTo(edge: .bottom)
            }
        }
    }

    /// Resolve retry targets once per visible window, avoiding repeated full-history scans for failed rows.
    private func retryRequests(in history: [Message], range: Range<Int>) -> [UUID: Message] {
        let visible = history[range]
        guard let firstRetry = visible.firstIndex(where: { $0.role == "assistant" && $0.status != nil && $0.status != "pending" }) else { return [:] }
        var previousRequest = history[..<firstRetry].last { $0.role == "user" }
        var requests: [UUID: Message] = [:]
        for message in visible[firstRetry...] {
            if message.role == "user" {
                previousRequest = message
            } else if message.role == "assistant", message.status != nil, message.status != "pending" {
                requests[message.id] = previousRequest
            }
        }
        return requests
    }

    /// Give historical rows immutable input so incoming tokens only redraw the current response.
    private func messageRow(_ message: Message, precedingRequest: Message?) -> some View {
        MessageView(message: message, projectRoot: ws.conversationImageRoot, precedingRequest: precedingRequest,
                    selectable: !(ws.building || ws.startingBuild || ws.planning || ws.startingPlan || ws.imageGenerating),
                    onOpenURL: ws.openArtifactLink,
                    onRetry: restoreRequest, onReadFull: { openMessageReader(message) }).equatable()
    }

    /// Show only the current streamed text while keeping persisted rows stable.
    private func streamingRow(onHeightChange: (() -> Void)? = nil) -> some View {
        LiveConversationMessage(id: streamingMessageID, onHeightChange: onHeightChange)
    }

    /// Keep the conversation reader lightweight while an agent is preparing or streaming a response.
    private var lightweightConversation: Bool {
        ws.startingBuild || ws.building || ws.startingPlan || ws.planning || ws.imageGenerating
    }

    /// Pass immutable message data into an equatable bounded row, independent of live token deltas.
    private func concurrentMessagePreview(_ message: Message) -> some View {
        ActiveConversationRow(message: message, projectID: ws.selected, onOpenURL: ws.openArtifactLink,
                              onReadFull: { openMessageReader(message) }).equatable()
    }

    /// Own the reader independently of row rendering so it survives changes in activity.
    private func openMessageReader(_ message: Message) {
        readingQuery = showConversationSearch && conversationQuery == completedConversationQuery &&
            conversationSearchTarget == message.id ? completedConversationQuery : nil
        ws.setBlockingDialog("conversationReader", presented: true)
        readingMessage = message
    }

    /// Restore an earlier request and focus its editable draft.
    private func restoreRequest(_ request: Message) {
        guard ws.canComposeRequest, ws.composer.isEmpty, ws.attachments.isEmpty else { return }
        requestMode = .plan
        includeImprovementRoutines = false
        ws.composer = request.text
        ws.attachments = request.images.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        composerFocus.wrappedValue = true
    }

    /// Open the existing queue at the matching task without changing its approval.
    private func openDevelopmentQueue(at destination: RecommendationTaskDestination? = nil) {
        switch destination {
        case .prepared(let id):
            guard ws.project?.preparedTasks.contains(where: { $0.id == id }) == true else { return }
        case .approved(let id):
            guard ws.project?.developmentQueue?.contains(where: { $0.id == id }) == true else { return }
        case nil: break
        }
        developmentQueueDestination = destination
        ws.setBlockingDialog("developmentQueue", presented: true)
        showDevelopmentQueue = true
    }

    /// Keep planning and the active development session distinct even when the context pane is hidden.
    private var conversationHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            if ws.isIdea { Text("Idea Studio").font(.headline).accessibilityAddTraits(.isHeader) }
            else { ConversationModeTitle(requestMode: requestMode) }
            Spacer(minLength: 4)
            if ws.isIdea, ws.project?.ideaStudio?.canCreateProject != true,
               ws.project?.ideaStudio?.importingSpecification != true, ws.project?.messages.isEmpty == false {
                Button {
                    ws.composer = "Prepare a project proposal for the idea we have agreed on, with a suggested project name and complete specification."
                    Task { await ws.send() }
                } label: {
                    Label("Prepare project", systemImage: "doc.badge.plus").font(.caption.weight(.medium))
                }.buttonStyle(.borderless).disabled(ws.busy || !ws.composerPresentation.isEmpty || !ws.canComposeRequest)
                    .help(ws.composerPresentation.isEmpty ? "Prepare a project proposal for review" : "Send or clear the current draft before preparing a project")
            }
            if !ws.isIdea, let project = ws.project {
                let count = project.developmentQueue?.count ?? 0
                let drafts = project.preparedTasks.count
                let paused = count > 0 && project.developmentQueuePaused == true
                Button { openDevelopmentQueue() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("Queue · \(count)" + (drafts > 0 ? " · \(drafts) \(drafts == 1 ? "draft" : "drafts")" : ""),
                              systemImage: paused ? "pause.circle" : "list.number")
                            .fixedSize(horizontal: true, vertical: false)
                        Label("Queue · \(count)" + (drafts > 0 ? " +\(drafts)" : ""), systemImage: paused ? "pause.circle" : "list.number")
                            .fixedSize(horizontal: true, vertical: false)
                        Label("\(count)" + (drafts > 0 ? "+\(drafts)" : ""), systemImage: paused ? "pause.circle" : "list.number")
                            .fixedSize(horizontal: true, vertical: false)
                    }.font(.caption.weight(.medium))
                }.buttonStyle(.borderless)
                    .accessibilityLabel("Development queue")
                    .accessibilityValue("\(count) waiting" + (paused ? ", paused" : "") + (drafts > 0 ? ", \(drafts) awaiting approval" : ""))
                    .help(paused ? "Queue paused. Review waiting tasks and prepared proposals" : "Review waiting development tasks and saved proposals")
                    .sheet(isPresented: $showDevelopmentQueue, onDismiss: {
                        ws.setBlockingDialog("developmentQueue", presented: false)
                    }) {
                        DevelopmentQueueView(onReviewHistory: {
                            ws.tab = "Build"
                            inspector = true
                        }, destination: developmentQueueDestination).environment(ws)
                    }
            }
            if ws.project?.messages.isEmpty == false {
                Button {
                    if showConversationSearch { closeConversationSearch() }
                    else { showConversationSearch = true; searchFocused = true }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(showConversationSearch ? BlueprintForm.focus : Color.secondary)
                        .frame(width: 26, height: 26)
                }.buttonStyle(.borderless).help("Find in conversation (⌘⇧F)")
                    .accessibilityLabel(showConversationSearch ? "Close conversation search" : "Find in conversation")
                    .keyboardShortcut("f", modifiers: [.command, .shift])
            }
            if ws.testingProduct && (!inspector || ws.tab != "Test" || ws.approval != nil) {
                Button {
                    ws.tab = "Test"
                    inspector = true
                } label: {
                    Label(ws.approval != nil ? "Input needed" : "Testing", systemImage: "checklist")
                        .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.focus)
                }.buttonStyle(.borderless).help("Open the current product review")
            } else if (ws.building || ws.startingBuild) && (!inspector || ws.tab != "Build" || ws.approval != nil) {
                let status = ws.approval != nil ? "Input needed" : ws.startingBuild ? "Preparing build" : "Building"
                let symbol = ws.approval != nil ? "exclamationmark.circle" : "hammer"
                Button {
                    ws.tab = "Build"
                    inspector = true
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(status, systemImage: symbol).fixedSize(horizontal: true, vertical: false)
                        Image(systemName: symbol)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ws.approval != nil ? BlueprintForm.warning : BlueprintForm.focus)
                }.buttonStyle(.borderless)
                    .accessibilityLabel(status)
                    .help("Open the current development session")
            } else if !inspector && hasSpecification {
                Button {
                    ws.tab = "Specification"
                    inspector = true
                } label: {
                    Label("Specification", systemImage: "doc.text").font(.caption.weight(.medium))
                }.buttonStyle(.borderless).help("Open the project specification")
            }
        }.padding(.horizontal, 24).frame(height: 48)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .bottom) { Divider() }
    }

    /// Keep browsing old decisions local, with stable message targets and no changes to the composer.
    private func conversationSearchBar(_ project: Project) -> some View {
        let awaitingResults = conversationQuery != completedConversationQuery
        return HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Find in conversation", text: $conversationQuery)
                .textFieldStyle(.plain).focused($searchFocused)
                .accessibilityLabel("Find in conversation")
                .onSubmit { moveConversationMatch(by: 1) }
            if !conversationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let index = conversationMatches.firstIndex { $0 == conversationSearchTarget }
                Text(awaitingResults ? "Searching…" : index.map { "\($0 + 1) of \(conversationMatches.count)" } ?? "No matches")
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText).fixedSize()
                    .accessibilityLabel(awaitingResults ? "Searching" : index.map { "Match \($0 + 1) of \(conversationMatches.count)" } ?? "No matches")
            }
            Button { moveConversationMatch(by: -1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(awaitingResults || conversationMatches.isEmpty)
                .help("Previous matching message").accessibilityLabel("Previous matching message")
            Button { moveConversationMatch(by: 1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(awaitingResults || conversationMatches.isEmpty)
                .help("Next matching message").accessibilityLabel("Next matching message")
            Button { closeConversationSearch() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless).help("Close search").accessibilityLabel("Close conversation search")
        }.padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(BlueprintForm.focus.opacity(0.45), lineWidth: 1).allowsHitTesting(false) }
            .padding(.horizontal, 22).padding(.vertical, 8)
            .onAppear { searchFocused = true }
            .onExitCommand(perform: closeConversationSearch)
            .task(id: SearchKey(project: project.id, query: conversationQuery, messageCount: project.messages.count)) {
                let query = conversationQuery
                let messages = project.messages
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                let worker = Task.detached(priority: .userInitiated) {
                    let candidates = messages.map { ($0.id, $0.text, ($0.changedFiles ?? []) + $0.images) }
                    return ConversationSearch.matchingIDs(in: candidates, query: query)
                }
                let matches = await withTaskCancellationHandler(operation: { await worker.value },
                                                               onCancel: { worker.cancel() })
                guard !Task.isCancelled, showConversationSearch, ws.selected == project.id, query == conversationQuery else { return }
                let changedQuery = completedConversationQuery != query
                let changedTarget = !matches.contains(where: { $0 == conversationSearchTarget })
                conversationMatches = matches
                completedConversationQuery = query
                if changedTarget {
                    conversationSearchTarget = matches.first
                }
                if conversationSearchTarget != nil && (changedQuery || changedTarget) { conversationSearchJump += 1 }
            }
    }

    /// Wrap through actual message matches while keeping the chosen message in view.
    private func moveConversationMatch(by offset: Int) {
        guard conversationQuery == completedConversationQuery, !conversationMatches.isEmpty else { return }
        let current = conversationMatches.firstIndex { $0 == conversationSearchTarget } ?? 0
        let next = (current + offset + conversationMatches.count) % conversationMatches.count
        conversationSearchTarget = conversationMatches[next]
        conversationSearchJump += 1
    }

    /// Clear only the local search state, leaving the unsent conversation draft untouched.
    private func closeConversationSearch() {
        showConversationSearch = false
        conversationQuery = ""
        completedConversationQuery = ""
        conversationMatches = []
        conversationSearchTarget = nil
        searchFocused = false
    }

    /// A reopened project may have portable specifications even before its first conversation.
    private var hasSpecification: Bool {
        ws.artifacts.contains { $0.isMarkdown }
    }

    private var isExistingWorkspace: Bool {
        hasSpecification || ws.project?.newProject == false
    }

    /// Explain the current stage without treating an active first build as a completed one.
    private func workspaceWelcomeTitle(_ project: Project) -> String {
        if ws.building || ws.startingBuild { return "Development is underway" }
        if !project.events.isEmpty { return "Ready for the next change?" }
        return isExistingWorkspace ? "What shall we work on?" : "What are we making?"
    }

    /// Keep the next useful action clear in an empty work conversation.
    private func workspaceWelcomeDescription(_ project: Project) -> String {
        if ws.building || ws.startingBuild {
            return "Follow the current build, plan another improvement, or approve a task to run when development finishes."
        }
        if !project.events.isEmpty { return "Review the last development result or plan your next improvement." }
        if hasSpecification { return "Review your existing specification, explore an alternative, or plan the next change." }
        if isExistingWorkspace { return "Plan a change to your existing codebase or start a focused development task." }
        return "Explore an idea, sketch a direction, or rethink something you’re building."
    }

    /// Offer the same contextual starter actions at wide and compact conversation widths.
    private var starterIdeas: some View {
        Group {
            if ws.building || ws.startingBuild {
                Button {
                    ws.tab = "Build"
                    inspector = true
                } label: { Label("View build activity", systemImage: "hammer").padding(7) }.buttonStyle(.bordered)
                starter("Plan another change", "lightbulb", "Let's plan another improvement while development is running. ")
            } else if let project = ws.project, !project.events.isEmpty {
                Button {
                    ws.tab = "Build"
                    inspector = true
                } label: { Label("Review build", systemImage: "hammer").padding(7) }.buttonStyle(.bordered)
                starter("Plan the next change", "lightbulb", "Let's plan the next improvement. ")
            } else if hasSpecification {
                starter("Review specification", "doc.text.magnifyingglass", "Let's review the current specification and discuss possible improvements. ")
                starter("Create a design", "rectangle.on.rectangle", "Let's explore visual directions for ")
            } else if isExistingWorkspace {
                starter("Plan a change", "lightbulb", "I want to plan an improvement to this project. ")
                Button {
                    requestMode = .build
                    includeImprovementRoutines = false
                    composerFocus.wrappedValue = true
                } label: { Label("Start a build task", systemImage: "hammer").padding(7) }
                    .buttonStyle(.bordered).help("Prepare a scoped development request without running automatic improvement routines")
            } else {
                starter("Explore an idea", "lightbulb", "I have an idea for ")
                starter("Create a design", "rectangle.on.rectangle", "Let's explore visual directions for ")
            }
        }
    }

    /// Prepare a first message and put the keyboard in the composer.
    private func starter(_ title: String, _ icon: String, _ prompt: String) -> some View {
        Button {
            onPreparePlanningStarter(prompt)
        } label: { Label(title, systemImage: icon).padding(7) }.buttonStyle(.bordered)
            .disabled(ws.composerPresentation.hasContent)
            .help(!ws.composerPresentation.hasContent ? "Start a draft using this suggestion" : "Finish or clear the current draft to use this suggestion")
    }

}

/// Update the mode heading independently of the conversation rows.
private struct ConversationModeTitle: View {
    @Environment(Workspace.self) private var ws
    let requestMode: RequestMode

    var body: some View {
        Text(requestMode == .build ? "Build task" : ws.composerCommand == nil ? "Planning" : "Build command")
            .font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
}

/// Render the editor and its controls without invalidating the conversation for each keystroke.
private struct ComposerPane: View {
    @Environment(Workspace.self) private var ws
    @Binding var requestMode: RequestMode
    @Binding var includeImprovementRoutines: Bool
    @Binding var composerWidth: CGFloat
    @Binding var composerHeight: CGFloat
    let composerFocus: Binding<Bool>
    let onImportIdea: () -> Void
    @State private var captureDraft: ScreenCaptureDraft?
    @State private var captureSelectionTask: Task<Void, Never>?
    @State private var captureSaving = false
    @State private var captureError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !ws.attachments.isEmpty || ws.importingAttachments {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        if ws.importingAttachments {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Importing images…").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                            }.padding(6).accessibilityElement(children: .combine)
                        }
                        ForEach(ws.attachments, id: \.self) { file in
                            let name = Artifact(path: file.path, text: "", hash: nil).designImageName
                            HStack(spacing: 6) {
                                BlueprintThumbnail(file: file.path, root: ws.conversationImageRoot, width: 32, height: 32).frame(width: 32, height: 32)
                                Text(name).font(.caption).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160)
                                    .help(file.lastPathComponent)
                                Button { ws.attachments.removeAll { $0 == file } } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                                    .accessibilityLabel("Remove attachment \(name)")
                            }.padding(6)
                                .background(BlueprintForm.focus.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }.padding(.horizontal, 10).padding(.top, 8)
            }
            ComposerTextEditor(requestMode: requestMode, composerWidth: $composerWidth,
                               composerHeight: $composerHeight, composerFocus: composerFocus, onSubmit: submitComposer)
            Divider().padding(.horizontal, 10)
            composerControls.padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))
        }.clipShape(RoundedRectangle(cornerRadius: 14))
            .blueprintInputSurface(focused: composerFocus.wrappedValue, radius: 14)
            .padding(.horizontal, 24).padding(.bottom, 18).frame(maxWidth: 788)
            .sheet(item: $captureDraft, onDismiss: {
                ws.endScreenCapture()
                composerFocus.wrappedValue = true
            }) { draft in
                VStack(spacing: 0) {
                    CaptureAnnotationView(draft: draft, saving: captureSaving, error: captureError,
                                          onCancel: { captureDraft = nil }, onAttach: { marks in
                        saveCapture(draft, marks: marks)
                    })
                    if ws.pendingApprovalCount > 0 {
                        Divider()
                        PendingApprovalNotice()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20).padding(.vertical, 12)
                    }
                }.interactiveDismissDisabled(captureSaving)
            }
            .onChange(of: ws.model) { _, value in
                if let item = ws.models.first(where: { $0.id == value }), !item.efforts.contains(ws.effort) {
                    ws.effort = item.efforts.contains("low") ? "low" : item.defaultEffort
                }
            }
    }

    /// Keep the same native mode control mounted while changing its surrounding options.
    private var composerControls: some View {
        let command = requestMode == .plan ? ws.composerCommand : nil
        let showPlanningOptions = requestMode == .plan && command == nil
        let planningLayout = showPlanningOptions ? BlueprintComposerMetrics.planningOptionsLayout(
            width: composerWidth, modelNames: ws.models.map(\.name), efforts: ws.models.first(where: { $0.id == ws.model })?.efforts ?? [],
            primaryControlsWidth: ws.isIdea ? 270 : 320) : .inlineRegular
        let compactBuildControls = !ws.isIdea && requestMode == .build && composerWidth < 420
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if ws.isIdea {
                    Button(action: onImportIdea) {
                        Label(ws.project?.ideaStudio?.importingSpecification == true ? "Resume import" : "Import spec", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.medium))
                    }.buttonStyle(.borderless).disabled(ws.busy)
                } else { requestModePicker }
                if !compactBuildControls {
                    composerAttachment
                    composerCapture
                }
                if showPlanningOptions && !planningLayout.separate {
                    composerOptions(controlSize: planningLayout == .inlineRegular ? .regular : .small)
                }
                Spacer(minLength: 0)
                ComposerActionContent { composerAction }
            }
            if !ws.isIdea && requestMode == .build {
                buildRequestDetails(compactActions: compactBuildControls)
            } else if planningLayout.separate {
                composerOptions(controlSize: .small, compact: planningLayout == .separateStacked)
            }
            if !ws.isIdea, let command {
                explicitBuildNotice(command)
            }
        }
    }

    /// Keep established typed build commands and their automatic execution policy visible before sending.
    private func explicitBuildNotice(_ command: Workspace.ComposerPresentation.CommandKind) -> some View {
        let reason = explicitBuildBlockReason(command)
        let plan = BuildAutomaticPlan(ws.project?.routines ?? [])
        let action = ws.shouldQueueDevelopmentTask ? "Adds to development queue" : "Writes project files"
        let description = plan.passes > 0
            ? "\(action) · \(plan.summary). Choose Build task to skip routines."
            : "\(action) · automatic routines disabled."
        return Label(reason ?? description, systemImage: reason == nil ? "hammer" : "exclamationmark.circle")
            .font(.caption).foregroundStyle(reason == nil ? BlueprintForm.focus : BlueprintForm.warning)
            .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }

    /// Share development readiness with the typed-command notice and send control.
    private func explicitBuildBlockReason(_ command: Workspace.ComposerPresentation.CommandKind) -> String? {
        if command == .missingBrief { return "Describe the development task after the colon." }
        return ws.canAcceptDevelopmentTask && ws.shouldQueueDevelopmentTask ? nil : ws.developmentStartBlockReason(scoped: command != .specification)
    }

    /// Keep task authorization details in one line when width allows, without hiding routine choices.
    private func buildRequestDetails(compactActions: Bool) -> some View {
        let automatic = (ws.project?.routines ?? []).filter { $0.automatic && $0.valid }
        let passCount = ImprovementPass.queue(automatic, automatic: true).count
        let timed = automatic.compactMap(\.minimumWorkingMinutes).filter { $0 > 0 }
        return VStack(alignment: .leading, spacing: 6) {
            if compactActions {
                HStack(spacing: 6) {
                    composerAttachment
                    composerCapture
                    buildRequestNote
                }
            }
            if passCount > 0 {
                let routineOption = Toggle("Include automatic routines (\(passCount) \(passCount == 1 ? "pass" : "passes"))", isOn: $includeImprovementRoutines)
                    .toggleStyle(.checkbox).font(.caption)
                    .help("Apply the project's saved improvement settings to this task only")
                    .disabled(ws.startingBuild)
                if compactActions {
                    routineOption
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            buildRequestNote.fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 0)
                            routineOption.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            buildRequestNote
                            routineOption
                        }
                    }
                }
                if includeImprovementRoutines, !timed.isEmpty {
                    Text(timed.count == 1 ? "Configured minimum: \(timed[0]) minutes of active routine time." : "Includes \(timed.count) timed routines, each with its own minimum.")
                        .font(.caption2).foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            } else if !compactActions {
                buildRequestNote
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Make a scoped development request an explicit choice alongside read-only planning.
    private var requestModePicker: some View {
        Picker("Request mode", selection: Binding(get: { requestMode }, set: { mode in
            DispatchQueue.main.async {
                requestMode = mode
                if mode == .plan { includeImprovementRoutines = false }
            }
        })) {
            ForEach(RequestMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
        }.pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            .help("Plan discusses ideas and edits specifications. Build task explicitly starts scoped development. Existing explicit build commands also work in Plan mode.")
            .accessibilityLabel("Request mode")
            .disabled(ws.startingPlan || ws.planning || ws.imageGenerating || ws.startingBuild || ws.importingAttachments || ws.capturingAttachment)
    }

    /// Explain the action consequence and any real preflight blocker while preserving the draft.
    private var buildRequestNote: some View {
        let reason = buildDraftBlockReason
        let paused = ws.shouldQueueDevelopmentTask && (ws.project?.developmentQueuePaused == true || !ws.building)
        let effect = paused ? "Adds to the paused queue" : ws.shouldQueueDevelopmentTask ? "Adds to the development queue" : "Writes project files"
        return Label(reason ?? effect, systemImage: reason == nil ? (ws.shouldQueueDevelopmentTask ? "text.badge.plus" : "hammer") : "exclamationmark.circle")
            .font(.caption).foregroundStyle(reason == nil ? BlueprintForm.secondaryText : BlueprintForm.warning)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }

    private var buildDraftBlockReason: String? {
        return ws.canAcceptDevelopmentTask && ws.shouldQueueDevelopmentTask ? nil : ws.developmentStartBlockReason(scoped: true)
    }


    /// Keep the attachment action on the same visual grid as the other composer controls.
    private var composerAttachment: some View {
        Button { ws.attach() } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 15, weight: .medium))
                .frame(width: BlueprintForm.controlHeight, height: BlueprintForm.controlHeight)
        }.buttonStyle(.borderless)
            .help(ws.importingAttachments ? "Importing reference images…" : ws.projectPersistenceError != nil ? "Retry saving private project state before attaching images." : "Attach reference images")
            .accessibilityLabel(ws.importingAttachments ? "Importing reference images" : "Attach reference images")
            .disabled(!ws.canComposeRequest)
    }

    /// Begin a native screen-region selection without placing image data in the composer until review.
    private var composerCapture: some View {
        Button {
            if let selection = captureSelectionTask {
                selection.cancel()
                return
            }
            guard let projectID = ws.beginScreenCapture() else { return }
            captureError = nil
            captureSelectionTask = Task {
                defer { captureSelectionTask = nil }
                do {
                    if let draft = try await ScreenRegionCapture.select(projectID: projectID), !Task.isCancelled {
                        NSApp.activate(ignoringOtherApps: true)
                        captureDraft = draft
                    } else { ws.endScreenCapture(); composerFocus.wrappedValue = true }
                } catch {
                    ws.endScreenCapture()
                    if !Task.isCancelled { ws.error = error.localizedDescription }
                }
            }
        } label: {
            Image(systemName: captureSelectionTask == nil ? "viewfinder" : "xmark.circle")
                .font(.system(size: 15, weight: .medium))
                .frame(width: BlueprintForm.controlHeight, height: BlueprintForm.controlHeight)
        }.buttonStyle(.borderless)
            .help(captureSelectionTask == nil ? "Capture and annotate a screen region" : "Cancel screen capture")
            .accessibilityLabel(captureSelectionTask == nil ? "Capture and annotate screenshot" : "Cancel screen capture")
            .disabled(!ws.canComposeRequest && captureSelectionTask == nil)
    }

    /// Render the accepted annotations off the main thread, then import into the original project's draft.
    private func saveCapture(_ draft: ScreenCaptureDraft, marks: [ScreenshotMark]) {
        guard !captureSaving else { return }
        captureSaving = true; captureError = nil
        Task {
            defer { captureSaving = false }
            guard let data = await Task.detached(priority: .userInitiated, operation: {
                ScreenshotMark.render(image: draft.image, marks: marks)
            }).value else {
                captureError = "Could not prepare the screenshot. Try a smaller region."
                return
            }
            if await ws.attachScreenshot(data, projectID: draft.projectID) { captureDraft = nil }
            else { captureError = ws.error ?? "Could not attach the screenshot. Retry or cancel." }
        }
    }

    /// Preserve native menu controls and their full labels, including at compact widths.
    @ViewBuilder private func composerOptions(controlSize: ControlSize, compact: Bool = false) -> some View {
        if !ws.models.isEmpty {
            let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Picker("Planning model", selection: Binding(get: { ws.model }, set: { ws.model = $0 })) {
                    ForEach(ws.models) { model in Text(model.name).tag(model.id) }
                }.labelsHidden().controlSize(controlSize).fixedSize(horizontal: !compact, vertical: false)
                    .help("Planning model: \(ws.models.first(where: { $0.id == ws.model })?.name ?? "Choose model")")
                if let model = ws.models.first(where: { $0.id == ws.model }), !model.efforts.isEmpty {
                    Picker("Planning reasoning", selection: Binding(get: { ws.effort }, set: { ws.effort = $0 })) {
                        ForEach(model.efforts, id: \.self) { Text("\($0.capitalized) effort").tag($0) }
                    }.labelsHidden().controlSize(controlSize).fixedSize(horizontal: !compact, vertical: false)
                        .help("Reasoning effort for planning conversations")
                }
            }.fixedSize(horizontal: !compact, vertical: false)
                .disabled(ws.startingPlan || ws.planning || ws.imageGenerating)
        }
    }

    /// Keep send and interrupt actions in a consistent target area.
    @ViewBuilder private var composerAction: some View {
        if ws.imageGenerating {
            Button { Task { await ws.interruptImage() } } label: {
                Image(systemName: "stop.fill").frame(width: BlueprintForm.controlHeight, height: BlueprintForm.controlHeight)
            }.buttonStyle(.borderless)
                .help(ws.finishingImage ? "Saving generated image…" : ws.stoppingImage ? "Stopping image generation…" : "Interrupt image generation")
                .accessibilityLabel(ws.finishingImage ? "Saving generated image" : ws.stoppingImage ? "Stopping image generation" : "Interrupt image generation")
                .disabled(ws.stoppingImage || ws.finishingImage)
        } else if ws.planning || ws.startingPlan {
            Button { Task { await ws.interrupt(plan: true) } } label: {
                Image(systemName: "stop.fill").frame(width: BlueprintForm.controlHeight, height: BlueprintForm.controlHeight)
            }.buttonStyle(.borderless)
                .help(ws.stoppingPlan ? "Stopping planning…" : "Interrupt planning")
                .accessibilityLabel(ws.stoppingPlan ? "Stopping planning" : "Interrupt planning")
                .disabled(ws.stoppingPlan)
        } else if requestMode == .build && !ws.isIdea {
            Button(action: submitComposer) {
                Label(ws.shouldQueueDevelopmentTask ? "Queue task" : "Build", systemImage: ws.shouldQueueDevelopmentTask ? "text.badge.plus" : "hammer").font(.callout.weight(.semibold))
            }.blueprintPrimaryAction().controlSize(.large)
                .help(buildDraftBlockReason ?? (ws.shouldQueueDevelopmentTask ? "Add this approved request to the development queue (Return)" : "Start this explicitly scoped development task (Return)"))
                .accessibilityLabel(ws.shouldQueueDevelopmentTask ? "Queue scoped build task" : "Start scoped build task")
                .disabled(buildDraftBlockReason != nil || !ws.composerPresentation.hasContent)
        } else {
            let importingIdea = ws.project?.ideaStudio?.importingSpecification == true
            let command = ws.isIdea ? nil : ws.composerCommand
            let commandBlock = command.flatMap(explicitBuildBlockReason)
            let canSend = ws.canComposeRequest && commandBlock == nil
            let queuedCommand = command != nil && ws.shouldQueueDevelopmentTask
            let sendHelp = commandBlock ?? planSubmissionHelp ?? (importingIdea ? "Prepare the project proposal (Command Return; Return for newline)" : command == nil ? "Send message (Return; Shift Return for newline)" : queuedCommand ? "Queue development with saved automatic routines (Return)" : "Start development with saved automatic routines (Return)")
            NativeComposerSendButton(contentChanges: ws.composerContentChanges, available: canSend,
                                     symbol: command == nil ? "arrow.up" : queuedCommand ? "text.badge.plus" : "hammer",
                                     label: importingIdea ? "Prepare proposal" : command == nil ? "Send message" : queuedCommand ? "Queue development command" : "Start development command",
                                     help: sendHelp, action: submitComposer)
                .frame(width: BlueprintForm.controlHeight, height: BlueprintForm.controlHeight)
        }
    }

    /// Apply the same submission guards to the native shortcut and the visible action.
    private func submitComposer() {
        guard ws.composerPresentation.hasContent else { return }
        if ws.isIdea {
            guard ws.canComposeRequest else { return }
            Task { await ws.send() }
        } else if requestMode == .build {
            guard buildDraftBlockReason == nil else { return }
            let includeRoutines = includeImprovementRoutines
            Task {
                if await ws.sendDevelopmentDraft(runImprovements: includeRoutines) { includeImprovementRoutines = false }
            }
        } else {
            guard ws.canComposeRequest, ws.composerPresentation.command.flatMap(explicitBuildBlockReason) == nil else { return }
            Task { await ws.send() }
        }
    }

    /// Explain recoverable blockers without preventing edits to the existing draft.
    private var planSubmissionHelp: String? {
        if ws.projectPersistenceError != nil { return "Retry saving private project state before sending." }
        if ws.importingAttachments { return "Wait for the reference images to finish importing." }
        return nil
    }
}

/// Observe send availability within its own control, independent of the surrounding layout.
private struct ComposerActionContent<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Observe text changes locally and publish dimensions only when the editor needs a different size.
private struct ComposerTextEditor: View {
    @Environment(Workspace.self) private var ws
    let requestMode: RequestMode
    @Binding var composerWidth: CGFloat
    @Binding var composerHeight: CGFloat
    let composerFocus: Binding<Bool>
    let onSubmit: () -> Void

    var body: some View {
        let importingIdea = ws.project?.ideaStudio?.importingSpecification == true
        let placeholder: String = {
            if importingIdea { return "Paste your complete specification…" }
            if !ws.isIdea && requestMode == .build { return "Describe what you want Codex to change…" }
            if !ws.attachments.isEmpty { return "Describe how to use the attached images…" }
            return ws.isIdea ? "Explore an idea, or ask for inspiration…" : "Describe an idea or ask a question…"
        }()
        NativeComposerEditor(text: Binding(get: { ws.composer }, set: { ws.updateComposerFromEditor($0) }),
                             placeholder: placeholder,
                             focused: composerFocus, submitOnReturn: !importingIdea,
                             inputLabel: importingIdea ? "Complete specification" : "Message Blueprint", onHeightChanged: { height in
                                 if composerHeight != height { composerHeight = height }
                             }, onSubmit: onSubmit)
            .padding(.horizontal, 5).padding(.vertical, 7)
            .frame(height: composerHeight)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                guard width > 0, abs(composerWidth - width) > 1 else { return }
                DispatchQueue.main.async { composerWidth = width }
            }
            .padding(.horizontal, 5).padding(.top, 4)
    }
}

/// Present the same managed account recovery actions wherever a connection is needed.
private struct ManagedConnectionAction: View {
    @Environment(Workspace.self) private var ws

    /// Present the next valid recovery action for the current managed-connection state.
    @ViewBuilder var body: some View {
        if ws.loginPending {
            HStack(spacing: 8) {
                Text("Finish sign-in in your browser").font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Cancel sign-in") { Task { await ws.cancelSignIn() } }
                    .disabled(ws.signingIn)
            }
        } else if ws.signingIn {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Opening sign-in…")
            }.accessibilityElement(children: .combine)
        } else if ws.status == "Sign in with ChatGPT" {
            Button("Sign in with ChatGPT") { Task { await ws.signIn() } }.disabled(ws.busy || ws.signingIn)
        } else if ws.status == "Connecting…" {
            ProgressView().controlSize(.small).accessibilityLabel("Connecting to Codex")
        } else {
            Button("Reconnect") { Task { await ws.connect() } }.disabled(ws.busy || ws.signingIn || ws.loginPending)
        }
    }

}

/// Protect a single private store from concurrent app instances while offering a safe recovery action.
private struct PrivateStoreUnavailableView: View {
    @Environment(Workspace.self) private var ws

    var body: some View {
        VStack(spacing: 16) {
            BlueprintMark(size: 44)
            Text(ws.privateStoreInUse ? "Blueprint is already open" : "Workspace unavailable")
                .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if let error = ws.privateStoreError {
                Text(error).font(.callout).foregroundStyle(BlueprintForm.secondaryText)
                    .multilineTextAlignment(.center).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let failure = ws.error {
                WorkspaceNotice(message: failure, onDismiss: { ws.error = nil })
            }
            HStack(spacing: 10) {
                if ws.privateStoreInUse {
                    Button("Retry access", action: retryAccess)
                    Button("Switch to Blueprint") {
                        ws.error = nil
                        ws.activateExistingInstance()
                    }.blueprintPrimaryAction()
                } else {
                    Button("Retry access", action: retryAccess).blueprintPrimaryAction()
                }
            }
        }.frame(maxWidth: 440).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
    }

    /// A fresh recovery attempt supersedes any error from the previous switch or retry.
    private func retryAccess() {
        ws.error = nil
        Task { await ws.connect() }
    }
}

/// Surface recoverable errors without interrupting an editor or competing with approval sheets.
struct WorkspaceNotice: View {
    let message: String
    var announcesChanges = true
    var retryAction: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(BlueprintForm.warning)
                    .accessibilityHidden(true)
                Text(message).font(.callout).foregroundStyle(.primary)
                    .lineLimit(2).textSelection(.enabled)
                    .accessibilityLabel("Blueprint needs attention: \(message)")
                Spacer(minLength: 4)
                Button { expanded.toggle() } label: {
                    Label(expanded ? "Hide details" : "Show details", systemImage: expanded ? "chevron.up" : "chevron.down")
                        .labelStyle(.iconOnly)
                }.buttonStyle(.borderless).help(expanded ? "Hide details" : "Show full error details")
                    .accessibilityLabel(expanded ? "Hide error details" : "Show error details")
                BlueprintCopyButton(title: "Copy error", text: message, iconOnly: true).buttonStyle(.borderless)
                if let retryAction {
                    Button("Retry save", action: retryAction).buttonStyle(.bordered)
                        .help("Retry saving private project data")
                }
                if let onDismiss {
                    Button(action: onDismiss) { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).help("Dismiss notice").accessibilityLabel("Dismiss error notice")
                }
            }
            if expanded {
                ScrollView {
                    Text(message).font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 120)
            }
        }.padding(12).background(Color.orange.opacity(0.08))
            .onAppear {
                if announcesChanges { AccessibilityNotification.Announcement("Blueprint needs attention. Review the error notice.").post() }
            }
            .onChange(of: message) { _, _ in
                expanded = false
                if announcesChanges { AccessibilityNotification.Announcement("Blueprint needs attention. Review the updated error notice.").post() }
            }
    }
}

/// Show the same pending-request status in every blocking project sheet.
struct PendingApprovalNotice: View {
    @Environment(Workspace.self) var ws

    var body: some View {
        Group {
            if ws.pendingApprovalCount > 0 {
                Label("\(ws.pendingApprovalCount) pending \(ws.testingProduct ? "test" : "build") \(ws.pendingApprovalCount == 1 ? "request" : "requests"). Close this dialog to respond or stop the \(ws.testingProduct ? "test" : "build").",
                      systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .onAppear {
                        AccessibilityNotification.Announcement("\(ws.testingProduct ? "Test" : "Build") needs your input. Close this dialog to respond or stop the current run.").post()
                    }
            }
        }
    }
}

struct ApprovalView: View {
    @Environment(Workspace.self) var ws
    let request: Approval
    @State private var answers: [String: String] = [:]
    @State private var customAnswers: Set<String> = []
    @State private var rememberComputerDecision = true
    @FocusState private var reviewFocused: Bool
    /// Follow the build inspector's interruption state while this modal is displayed.
    private var stoppingBuild: Bool { ws.testingProduct ? ws.stoppingProductTest && !ws.productTestStopNeedsRetry : ws.buildStopStatus == .stopping }

    /// Describe the actual request type without implying that permission has been granted.
    private var requestTitle: String {
        switch request.method {
        case "item/commandExecution/requestApproval": return "Approve command"
        case "item/fileChange/requestApproval": return "Approve file changes"
        case "item/permissions/requestApproval": return "Additional permissions requested"
        case "item/tool/requestUserInput": return "Codex has a question"
        case "mcpServer/elicitation/request": return "Allow Computer Use"
        default: return "Codex requests approval"
        }
    }

    /// Do not describe an explicitly requested session-scoped write grant as one-time access.
    private var allowTitle: String {
        if request.method == "item/tool/requestUserInput" { return "Submit" }
        if request.computerApp != nil { return "Allow app access" }
        return request.grantRoot == nil ? "Allow once" : "Allow requested scope"
    }

    /// Guide a multi-question response without revealing the answers or their secret values.
    private var answeredQuestionCount: Int {
        request.questions.filter { question in
            guard let id = question["id"] as? String else { return false }
            return !(answers[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
    }

    /// Keep an unconfirmed interruption visibly retryable while the request remains pending.
    private var stopNeedsRetry: Bool {
        ws.testingProduct ? ws.productTestStopNeedsRetry : ws.buildStopStatus == .unconfirmed
    }

    /// Explain requested access before a user decides, retaining the exact server payload for inspection.
    @ViewBuilder private var permissionDetails: some View {
        if !request.permissionSummary.isEmpty || request.permissionDetails != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Requested permissions")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(request.permissionSummary.enumerated()), id: \.offset) { _, summary in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(summary).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if let raw = request.permissionDetails {
                    DisclosureGroup("Exact permission details") {
                        Text(raw).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
                            .padding(.top, 6)
                    }.font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Label(requestTitle, systemImage: "exclamationmark.shield")
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    .focusable().focused($reviewFocused)
                if ws.pendingApprovalCount > 1 {
                    Text("\(ws.pendingApprovalCount - 1) more pending after this request")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let project = ws.project {
                    Label(project.name, systemImage: "folder")
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2).help(project.name)
                        .accessibilityLabel("Project: \(project.name)")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if request.method != "item/tool/requestUserInput" {
                        if !request.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(request.description)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let root = request.grantRoot {
                            VStack(alignment: .leading, spacing: 7) {
                                Label("Session-scoped write access", systemImage: "exclamationmark.shield")
                                    .font(.callout.weight(.semibold)).foregroundStyle(BlueprintForm.warning)
                                Text(root).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Codex requests write access under this directory for the remainder of the session. Review the scope before allowing it.")
                                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(BlueprintForm.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
                        }
                        permissionDetails
                    } else if request.allowDecisionAvailable {
                        ForEach(request.questions.indices, id: \.self) { i in
                            let question = request.questions[i]
                            let id = question["id"] as? String ?? ""
                            let prompt = (question["question"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Question \(i + 1)"
                            let options = question["options"] as? [JSON] ?? []
                            let allowsCustom = question["isOther"] as? Bool == true
                            VStack(alignment: .leading, spacing: 8) {
                                if let header = question["header"] as? String, !header.isEmpty, header != prompt {
                                    Text(header).font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
                                }
                                Text(prompt).font(.headline).accessibilityAddTraits(.isHeader)
                                if !options.isEmpty {
                                    ForEach(options.indices, id: \.self) { n in
                                        let label = options[n]["label"] as? String ?? ""
                                        QuestionChoice(title: label.isEmpty ? "Unavailable option" : label,
                                                       explanation: options[n]["description"] as? String ?? "",
                                                       selected: !label.isEmpty && !customAnswers.contains(id) && answers[id] == label) {
                                            customAnswers.remove(id)
                                            answers[id] = label
                                        }
                                        .disabled(label.isEmpty)
                                    }
                                    if allowsCustom {
                                        QuestionChoice(title: "Other", explanation: "Enter a different answer.",
                                                       selected: customAnswers.contains(id)) {
                                            if customAnswers.insert(id).inserted { answers[id] = "" }
                                        }
                                    }
                                }
                                if options.isEmpty || customAnswers.contains(id) {
                                    let answer = Binding(get: { answers[id] ?? "" }, set: { answers[id] = $0 })
                                    if question["isSecret"] as? Bool == true {
                                        SecureField("Your answer", text: answer).blueprintField().accessibilityLabel(prompt)
                                    } else {
                                        TextField("Your answer", text: answer).blueprintField().accessibilityLabel(prompt)
                                    }
                                }
                            }
                            if i < request.questions.count - 1 { Divider() }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 10)
            }.frame(maxHeight: ws.approvalError == nil ? 360 : 250).disabled(ws.submittingApproval || stoppingBuild)
            if let failure = ws.approvalError {
                WorkspaceNotice(message: failure)
            }
            if let app = request.computerApp {
                Text("Allow the \(ws.testingProduct ? "test" : "development") agent to view and interact with \(app) through Computer Use. Approve only if you intend to grant access to that application.")
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if !ws.testingProduct {
                    Toggle("Remember this choice for this application", isOn: $rememberComputerDecision)
                        .disabled(ws.submittingApproval || stoppingBuild)
                    Text("Applies across projects and future launches. You can forget the choice in Settings.")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                }
            } else if request.method != "item/tool/requestUserInput", request.allowDecisionAvailable {
                Text("Approval allows this request to proceed. The command or tool may still fail, and other tools may require their own authorization.")
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if request.method == "item/tool/requestUserInput", request.allowDecisionAvailable {
                Text("\(answeredQuestionCount) of \(request.questions.count) answered")
                    .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
                    .accessibilityLabel("\(answeredQuestionCount) of \(request.questions.count) questions answered")
            }
            if stoppingBuild || ws.submittingApproval {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(stoppingBuild ? (ws.testingProduct ? "Stopping test…" : "Stopping build…") : "Sending response…").font(.caption).foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
            } else if stopNeedsRetry {
                Label("Stop is unconfirmed. Retry Stop to interrupt the \(ws.testingProduct ? "test" : "build").", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(BlueprintForm.warning)
            }
            if !request.allowDecisionAvailable && request.declineDecisionLabel == nil {
                Label("Codex did not offer a supported response. Stop the build to cancel this request.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !request.allowDecisionAvailable {
                Text(request.method == "item/tool/requestUserInput" ? "The question is unavailable. Cancel it or stop the build." : "Codex did not offer a supported approval. Reject it or stop the build.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if request.declineDecisionLabel == nil {
                Text("To stop without granting permission, use Stop build.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(stopNeedsRetry ? "Retry Stop" : ws.testingProduct ? "Stop test" : "Stop build") {
                    Task {
                        if ws.testingProduct { await ws.stopProductTest() }
                        else { await ws.interrupt(plan: false) }
                    }
                }.help(ws.testingProduct ? "Interrupt the current product review" : "Interrupt the current development turn and remaining improvement passes")
                    .disabled(ws.submittingApproval || stoppingBuild)
                Spacer()
                if let declineTitle = request.declineDecisionLabel {
                    Button(declineTitle) { Task { await ws.answerApproval(false, requestID: request.id, remember: request.computerApp != nil && rememberComputerDecision) } }
                        .disabled(ws.submittingApproval || stoppingBuild)
                }
                if request.allowDecisionAvailable {
                    let isQuestion = request.method == "item/tool/requestUserInput"
                    let missingAnswers = isQuestion && answeredQuestionCount != request.questions.count
                    Button(allowTitle) { Task { await ws.answerApproval(true, requestID: request.id, answers: answers, remember: request.computerApp != nil && rememberComputerDecision) } }
                        .blueprintPrimaryAction()
                        .keyboardShortcut(isQuestion ? KeyboardShortcut(.return, modifiers: .command) : nil)
                        .help(isQuestion ? (missingAnswers ? "Answer every question to submit." : "Submit answers (⌘ Return)") : "Allow the displayed request.")
                        .accessibilityHint(isQuestion ? (missingAnswers ? "Answer every question to submit." : "Press Command Return to submit answers.") : "Allows the displayed request.")
                        .disabled(ws.submittingApproval || stoppingBuild || missingAnswers)
                }
            }
        }.padding(24).frame(width: 480)
            .defaultFocus($reviewFocused, true)
    }
}

/// Show each option's explanation before the user selects it, with a visible keyboard focus treatment.
private struct QuestionChoice: View {
    let title: String
    let explanation: String
    let selected: Bool
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? BlueprintForm.focus : Color.secondary)
                    .font(.system(size: 15, weight: .medium)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.callout.weight(.semibold))
                    if !explanation.isEmpty {
                        Text(explanation).font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                    }
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? BlueprintForm.focus.opacity(0.055) : Color.clear,
                            in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
                .overlay {
                    RoundedRectangle(cornerRadius: BlueprintForm.radius)
                        .strokeBorder(focused || selected ? BlueprintForm.focus : BlueprintForm.border,
                                      lineWidth: focused ? 1.5 : 1)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).focused($focused)
            .accessibilityLabel(explanation.isEmpty ? title : "\(title). \(explanation)")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Keep draft-dependent retry availability isolated from historical message rendering.
private struct RetryRequestButton: View {
    @Environment(Workspace.self) private var ws
    let request: Message
    let onRetry: (Message) -> Void

    var body: some View {
        let hasDraft = !ws.composerPresentation.isEmpty || !ws.attachments.isEmpty
        Button("Retry request") { onRetry(request) }
            .buttonStyle(.link)
            .disabled(!ws.canComposeRequest || hasDraft)
            .help(hasDraft ? "Finish or clear the current draft before restoring this request"
                  : "Restore this request and its available reference images to the composer")
    }
}

/// Give generated development reports a distinct task title and readable outcome while retaining the saved narrative.
private struct ConversationReportPreview: View {
    let text: String
    let message: Message
    let selectable: Bool

    var body: some View {
        if let report = DevelopmentReportPresentation(message: message, preview: text) {
            VStack(alignment: .leading, spacing: 7) {
                let title = Text(report.title).font(.body.weight(.semibold))
                let status = reportStatus(report)
                let heading = ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        title.fixedSize(horizontal: true, vertical: false)
                        status.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        title.fixedSize(horizontal: false, vertical: true)
                        status
                    }
                }
                if selectable { heading.textSelection(.enabled) }
                else { heading }
                if report.activityWarning {
                    Text(Project.activityWarningDetail).font(.caption).foregroundStyle(BlueprintForm.warning)
                }
                narrative(report.narrative)
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            narrative(text)
        }
    }

    /// Keep block formatting independent of the selection overlays used in idle history.
    @ViewBuilder private func narrative(_ value: String) -> some View {
        MarkdownView(text: value, selectable: selectable, typography: .conversation).equatable()
    }

    /// Attribute the delivery result separately from the lifecycle state, including an icon for non-color recognition.
    private func reportStatus(_ report: DevelopmentReportPresentation) -> some View {
        HStack(spacing: 6) {
            if let outcome = report.outcome {
                let success = outcome == .complete && !report.activityWarning
                Label(outcome == .complete && report.activityWarning ? Project.activityWarningStatus : (report.deliveryLabel ?? outcome.label),
                      systemImage: success ? "checkmark.circle" : report.hasProgressRemaining ? "arrow.forward.circle" : "exclamationmark.circle")
                    .foregroundStyle(success ? BlueprintForm.success : report.hasProgressRemaining ? BlueprintForm.focus : BlueprintForm.warning)
                Text("·").foregroundStyle(BlueprintForm.secondaryText).accessibilityHidden(true)
            }
            Text(report.state).foregroundStyle(BlueprintForm.secondaryText)
        }.font(.caption).accessibilityElement(children: .combine)
    }
}

/// Keep the live development card independently observed inside the chronological conversation.
private struct LiveDevelopmentProgressCard: View {
    @Environment(Workspace.self) private var ws
    let onHeightChange: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if ws.approval == nil { ProgressView().controlSize(.small) }
                else { Image(systemName: "exclamationmark.circle").foregroundStyle(BlueprintForm.warning) }
                Text(ws.approval != nil ? "Waiting for your input" : ws.activeImprovementPass?.title ?? ws.project?.developmentTaskRun?.displayTitle ?? "Development in progress")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                if let start = ws.buildStarted { Text(start, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            if ws.approval != nil || !ws.currentActivity.isEmpty || ws.developmentProgress.steps.isEmpty {
                Text(ws.currentActivity.isEmpty ? "Preparing development…" : ws.currentActivity)
                    .font(.callout).foregroundStyle(.secondary)
            }
            DevelopmentProgressContent(progress: ws.developmentProgress, live: true,
                                       streamingUpdate: String(ws.buildStream.suffix(1000)))
                .environment(\.openURL, OpenURLAction { ws.openArtifactLink($0) ? .handled : .systemAction })
        }.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BlueprintForm.focus.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(BlueprintForm.focus.opacity(0.16)).allowsHitTesting(false) }
            .onGeometryChange(for: Int.self) { Int($0.size.height.rounded()) } action: { _ in onHeightChange() }
    }
}

/// Render an agent's explicit checklist and public milestones in plain language.
private struct DevelopmentProgressContent: View {
    let progress: DevelopmentProgress
    let live: Bool
    let streamingUpdate: String
    var finishedNarrative: String? = nil
    @State private var showEarlier = false

    var body: some View {
        let updates = visibleUpdates
        if progress.observedWork != nil || !progress.steps.isEmpty || !progress.explanation.isEmpty || !updates.isEmpty || live {
            VStack(alignment: .leading, spacing: 9) {
                if let evidence = progress.observedWork {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(live ? "Work recorded so far" : "Work recorded in this turn").font(.caption.weight(.semibold))
                        Text(evidence.summary).font(.callout).foregroundStyle(.secondary)
                        if !evidence.recentPaths.isEmpty {
                            Text("Changed files").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            ForEach(evidence.recentPaths.suffix(5), id: \.self) { path in
                                Label(path, systemImage: "doc.badge.gearshape").font(.caption)
                                    .lineLimit(1).truncationMode(.middle).help(path)
                            }
                            if evidence.recentPaths.count > 5 {
                                Text("More changed paths in Build activity").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !progress.steps.isEmpty {
                    HStack {
                        Text(live ? "Work checklist" : "Work checklist at finish").font(.caption.weight(.semibold))
                        Spacer()
                        Text("\(progress.steps.filter { $0.status == .completed }.count)/\(progress.steps.count) done")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ForEach(progress.steps) { step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: icon(step.status)).foregroundStyle(step.status == .completed ? BlueprintForm.success : step.status == .blocked ? BlueprintForm.warning : step.status == .inProgress ? BlueprintForm.focus : .secondary)
                                .frame(width: 17).accessibilityHidden(true)
                            Text(step.title).font(.callout).foregroundStyle(step.status == .pending ? BlueprintForm.secondaryText : .primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }.accessibilityElement(children: .combine).accessibilityLabel(step.title + ", " + statusLabel(step.status))
                    }
                } else if live {
                    Text("Waiting for the agent’s work checklist").font(.caption).foregroundStyle(.secondary)
                }
                if !progress.explanation.isEmpty {
                    Text(progress.explanation).font(.callout).foregroundStyle(.secondary).lineLimit(4)
                }
                if updates.count > 1 {
                    DisclosureGroup("Earlier milestones (\(updates.count - 1))", isExpanded: $showEarlier) {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(updates.dropLast().enumerated()), id: \.offset) { _, update in
                                MarkdownView(text: update, selectable: false, typography: .compact).equatable()
                            }
                        }.padding(.top, 6)
                    }.font(.caption)
                }
                if let update = updates.last {
                    Text(live ? "Latest update" : "Earlier milestone").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    MarkdownView(text: update, selectable: false, typography: .compact).equatable()
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(live ? 0 : 12)
                .background(live ? Color.clear : BlueprintForm.focus.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    /// Avoid repeating a final agent report that is already visible in the saved message.
    private var visibleUpdates: [String] {
        if live {
            return streamingUpdate.isEmpty ? progress.updates : progress.updates + [streamingUpdate]
        }
        guard let finishedNarrative else { return progress.updates }
        let report = finishedNarrative.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return progress.updates.filter { !report.contains($0.split(whereSeparator: \.isWhitespace).joined(separator: " ")) }
    }

    /// Match visible and accessible status labels to the actual reported step.
    private func statusLabel(_ status: DevelopmentProgress.Step.Status) -> String {
        switch status {
        case .completed: return "Completed"
        case .inProgress: return live ? "In progress" : "In progress when turn ended"
        case .pending: return "Pending"
        case .blocked: return "Blocked"
        }
    }

    /// Use native semantic status icons for the reported checklist.
    private func icon(_ status: DevelopmentProgress.Step.Status) -> String {
        switch status {
        case .completed: return "checkmark.circle.fill"
        case .inProgress: return "circle.inset.filled"
        case .pending: return "circle"
        case .blocked: return "exclamationmark.circle"
        }
    }
}

/// Bounded saved history retains native formatting and exact copy without selection overlays.
private struct ActiveConversationRow: View, Equatable {
    let message: Message
    let projectID: UUID?
    let onOpenURL: (URL) -> Bool
    let onReadFull: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.projectID == rhs.projectID && lhs.message.id == rhs.message.id && lhs.message.role == rhs.message.role &&
        lhs.message.text == rhs.message.text && lhs.message.images == rhs.message.images &&
        lhs.message.recordedAt == rhs.message.recordedAt && lhs.message.status == rhs.message.status &&
        lhs.message.changedFiles == rhs.message.changedFiles && lhs.message.developmentOutcome == rhs.message.developmentOutcome && lhs.message.developmentActivityWarning == rhs.message.developmentActivityWarning &&
        lhs.message.developmentProgress == rhs.message.developmentProgress &&
        lhs.message.developmentSpecificationBuild == rhs.message.developmentSpecificationBuild && lhs.message.developmentObservedWork == rhs.message.developmentObservedWork
    }

    var body: some View {
        let preview = MarkdownBlocks.activePreview(message.developmentPreview ?? message.text)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if message.role == "user" {
                    Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).accessibilityHidden(true)
                } else {
                    BlueprintMark(size: 15).frame(width: 24, height: 24)
                        .background(BlueprintForm.focus.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                }
                Text(message.role == "user" ? "You" : message.role == "development" ? (message.productTestUpdate == true ? "Test update" : "Development update") : "Blueprint").font(.callout.weight(.semibold))
                if message.role == "development", let date = message.recordedAt {
                    Text(date, format: .dateTime.month().day().hour().minute()).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                if !message.text.isEmpty {
                    BlueprintCopyButton(title: "Copy message", text: message.text, iconOnly: true).buttonStyle(.plain)
                }
                if let status = message.status {
                    Text(status.capitalized).font(.caption)
                        .foregroundStyle(status == "pending" ? BlueprintForm.secondaryText : BlueprintForm.warning)
                }
            }
            if !preview.text.isEmpty {
                ConversationReportPreview(text: preview.text, message: message, selectable: false)
                    .environment(\.openURL, OpenURLAction { onOpenURL($0) ? .handled : .systemAction })
            }
            if let progress = message.developmentProgress {
                DevelopmentProgressContent(progress: progress, live: false, streamingUpdate: "", finishedNarrative: message.developmentOutcome ?? message.text)
                    .environment(\.openURL, OpenURLAction { onOpenURL($0) ? .handled : .systemAction })
            }
            if preview.truncated || message.developmentPreview != nil {
                Button(message.role == "development" ? "Open full update" : "Open full message", action: onReadFull)
                    .buttonStyle(.bordered).font(.caption)
                    .help("Read the complete saved response while development continues")
            }
            if let paths = message.changedFiles, !paths.isEmpty {
                MessageArtifactLinks(paths: paths, onOpenURL: onOpenURL)
            }
            if !message.images.isEmpty {
                ForEach(Array(message.images.prefix(3)), id: \.self) { path in
                    Label(Artifact(path: path, text: "", hash: nil).designImageName, systemImage: "photo")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText).lineLimit(1).truncationMode(.middle)
                }
                if message.images.count > 3 {
                    Text("\(message.images.count - 3) more saved image references").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(message.role == "user" ? 14 : 0)
            .background(message.role == "user" ? BlueprintForm.focus.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 12))
            .padding(.leading, message.role == "user" ? 22 : 0)
    }

}

/// Keep transient response updates confined to the live row and follow only actual height changes.
private struct LiveConversationMessage: View {
    @Environment(Workspace.self) private var ws
    let id: UUID
    let onHeightChange: (() -> Void)?

    var body: some View {
        let text = ws.imageGenerating
            ? (ws.finishingImage ? ws.imageStatus : ws.stoppingImage ? "Stopping image generation…" : ws.imageStatus)
            : activePlanMessage
        MessageView(message: Message(id: id, role: "assistant", text: text), projectRoot: nil, streaming: true,
                    selectable: false, onOpenURL: ws.openArtifactLink, onRetry: { _ in }, onReadFull: {}).equatable()
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { _ in
                onHeightChange?()
            }
    }

    /// Distinguish preparation, streaming and an acknowledged stop request.
    private var activePlanMessage: String {
        if !ws.stream.isEmpty {
            let prefix = ws.planPreviewTruncated ? "Earlier text is omitted from this live preview.\n\n" : ""
            return prefix + ws.stream + (ws.stoppingPlan ? "\n\nStopping…" : "")
        }
        if ws.stoppingPlan { return "Stopping…" }
        return ws.startingPlan && !ws.planning ? "Preparing your request…" : "Thinking…"
    }

}

/// A stable conversation row that need not observe unrelated Workspace notifications.
struct MessageView: View, Equatable {
    let message: Message
    let projectRoot: String?
    var streaming = false
    var precedingRequest: Message? = nil
    var selectable = true
    let onOpenURL: (URL) -> Bool
    let onRetry: (Message) -> Void
    let onReadFull: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.projectRoot == rhs.projectRoot && lhs.message.id == rhs.message.id && lhs.message.role == rhs.message.role &&
        lhs.message.text == rhs.message.text && lhs.message.status == rhs.message.status &&
        lhs.message.images == rhs.message.images && lhs.message.changedFiles == rhs.message.changedFiles &&
        lhs.message.recordedAt == rhs.message.recordedAt && lhs.message.developmentOutcome == rhs.message.developmentOutcome &&
        lhs.message.developmentActivityWarning == rhs.message.developmentActivityWarning &&
        lhs.message.developmentProgress == rhs.message.developmentProgress &&
        lhs.message.developmentSpecificationBuild == rhs.message.developmentSpecificationBuild && lhs.message.developmentObservedWork == rhs.message.developmentObservedWork &&
        lhs.streaming == rhs.streaming && lhs.precedingRequest?.id == rhs.precedingRequest?.id &&
        lhs.selectable == rhs.selectable
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                if message.role == "user" {
                    Image(systemName: "person.crop.circle").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary).frame(width: 24, height: 24).accessibilityHidden(true)
                } else {
                    BlueprintMark(size: 15).frame(width: 24, height: 24)
                        .background(BlueprintForm.focus.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                }
                Text(message.role == "user" ? "You" : message.role == "development" ? (message.productTestUpdate == true ? "Test update" : "Development update") : "Blueprint").font(.callout.weight(.semibold))
                if message.role == "development", let date = message.recordedAt {
                    Text(date, format: .dateTime.month().day().hour().minute()).font(.caption2).foregroundStyle(.secondary)
                }
                if streaming { ProgressView().controlSize(.mini).accessibilityLabel("Generating response") }
                Spacer()
                if !streaming && !message.text.isEmpty {
                    BlueprintCopyButton(title: "Copy message", text: message.text, iconOnly: true)
                        .buttonStyle(.plain)
                }
                if let status = message.status { Text(status.capitalized).font(.caption).foregroundStyle(status == "pending" ? BlueprintForm.secondaryText : BlueprintForm.warning) }
            }
            if streaming {
                let preview = MarkdownBlocks.activePreview(message.text, streaming: true)
                if preview.truncated { Text("Earlier text is omitted from this live preview.").font(.caption).foregroundStyle(BlueprintForm.secondaryText) }
                MarkdownView(text: preview.text, selectable: false, typography: .conversation).equatable()
                    .environment(\.openURL, OpenURLAction { url in onOpenURL(url) ? .handled : .systemAction })
            } else if let preview = message.developmentPreview ?? MarkdownBlocks.inlinePreview(message.text) {
                ConversationReportPreview(text: preview, message: message, selectable: selectable)
                    .environment(\.openURL, OpenURLAction { url in
                        onOpenURL(url) ? .handled : .systemAction
                    })
                Button(message.role == "development" ? "Open full update" : "Open full message", action: onReadFull)
                    .buttonStyle(.bordered).font(.caption)
                    .help("Read the complete saved response")
            } else {
                ConversationReportPreview(text: message.text, message: message, selectable: selectable)
                    .environment(\.openURL, OpenURLAction { url in
                        onOpenURL(url) ? .handled : .systemAction
                    })
            }
            if let progress = message.developmentProgress {
                DevelopmentProgressContent(progress: progress, live: false, streamingUpdate: "", finishedNarrative: message.developmentOutcome ?? message.text)
                    .environment(\.openURL, OpenURLAction { onOpenURL($0) ? .handled : .systemAction })
            }
            if let changed = message.changedFiles, !changed.isEmpty {
                MessageArtifactLinks(paths: changed, onOpenURL: onOpenURL)
            }
            ForEach(message.images, id: \.self) { file in
                BlueprintThumbnail(file: file, root: projectRoot, width: message.role == "assistant" ? 500 : 260,
                                   height: message.role == "assistant" ? 450 : 180,
                                   openOriginal: { _ = onOpenURL(URL(fileURLWithPath: file)) })
            }
            if let status = message.status, status != "pending", message.role == "assistant", let request = precedingRequest {
                RetryRequestButton(request: request, onRetry: onRetry)
            }
        }.padding(message.role == "user" ? 14 : 0)
         .background(message.role == "user" ? BlueprintForm.focus.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 12))
         .overlay {
             if message.role == "user" {
                 RoundedRectangle(cornerRadius: 12).strokeBorder(BlueprintForm.focus.opacity(0.15), lineWidth: 1)
                     .allowsHitTesting(false)
             }
         }
         .padding(.leading, message.role == "user" ? 22 : 0)
    }

}

/// Open saved artifact links using the same scoped route in active and idle conversation rows.
private struct MessageArtifactLinks: View {
    let paths: [String]
    let onOpenURL: (URL) -> Bool

    var body: some View {
        if paths.count == 1, let path = paths.first {
            Button { openUpdatedArtifact(path) } label: {
                Label("Updated " + URL(fileURLWithPath: path).lastPathComponent, systemImage: "checkmark.circle")
            }.buttonStyle(.link).font(.caption)
                .help("Open \(path)")
        } else {
            Menu {
                ForEach(Array(paths.enumerated()), id: \.offset) { _, path in
                    Button(path) { openUpdatedArtifact(path) }
                }
            } label: {
                Label("Updated \(paths.count) files", systemImage: "checkmark.circle")
            }.menuStyle(.borderlessButton).font(.caption).fixedSize()
                .help("Open an updated artifact")
        }
    }

    /// Route artifact paths through the existing project-scoped link handler.
    private func openUpdatedArtifact(_ path: String) {
        var components = URLComponents()
        components.path = path
        if let url = components.url { _ = onOpenURL(url) }
    }
}

/// Render very large responses in bounded, selectable Markdown sections.
struct FullMessageReader: View {
    @Environment(Workspace.self) private var ws
    let message: Message
    let query: String?
    var renderedText: String? = nil
    let onOpenURL: (URL) -> Bool
    let onDone: () -> Void
    @State private var pages: [[MarkdownBlock]] = []
    @State private var page = 0
    @State private var loading = true
    @State private var matchBlockID: Int?
    @State private var readerContentHeight: CGFloat = 220

    var body: some View {
        let pageCount = max(1, pages.count)
        let visibleBlocks = pages.indices.contains(page) ? pages[page] : []
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(message.role == "user" ? "Your message" : message.role == "development" ? (message.productTestUpdate == true ? "Test update" : "Development update") : "Blueprint response").font(.headline)
                Spacer()
                BlueprintCopyButton(title: "Copy message", text: message.text)
                Button("Done", action: onDone).keyboardShortcut(.cancelAction)
            }
            if message.developmentActivityWarning == true {
                Label(Project.activityWarningDetail, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(BlueprintForm.warning)
            }
            if loading {
                ProgressView("Preparing message…").frame(maxWidth: .infinity).frame(height: 140)
            } else {
                if pageCount > 1 {
                    HStack(spacing: 10) {
                        Button { page = 0 } label: { Image(systemName: "backward.end") }
                            .help("First page").accessibilityLabel("First page").disabled(page == 0)
                        Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                            .help("Previous page").accessibilityLabel("Previous page").disabled(page == 0)
                        Text("Page \(page + 1) of \(pageCount)").font(.caption.monospacedDigit())
                        Button { page += 1 } label: { Image(systemName: "chevron.right") }
                            .help("Next page").accessibilityLabel("Next page").disabled(page + 1 >= pageCount)
                        Button { page = pageCount - 1 } label: { Image(systemName: "forward.end") }
                            .help("Last page").accessibilityLabel("Last page").disabled(page + 1 >= pageCount)
                        Spacer()
                    }.buttonStyle(.borderless)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        MarkdownView(text: "", preparedBlocks: visibleBlocks, typography: .conversation).equatable()
                            .environment(\.openURL, OpenURLAction { url in
                                onOpenURL(url) ? .handled : .systemAction
                            })
                            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { readerContentHeight = $0 }
                    }.frame(height: pageCount > 1 ? 460 : min(460, max(140, readerContentHeight)))
                    .id(page)
                    .onAppear {
                        if let target = matchBlockID, visibleBlocks.contains(where: { $0.id == target }) {
                            DispatchQueue.main.async { proxy.scrollTo(target, anchor: .top) }
                        }
                    }
                }
            }
            PendingApprovalNotice()
        }.padding(20).frame(width: 560)
            .onAppear { ws.setBlockingDialog("fullMessageReader-\(message.id)", presented: true) }
            .onDisappear { ws.setBlockingDialog("fullMessageReader-\(message.id)", presented: false) }
            .task(id: message.id) {
                let text = renderedText ?? message.developmentReaderText
                let search = query?.trimmingCharacters(in: .whitespacesAndNewlines)
                let worker = Task.detached(priority: .userInitiated) {
                    let parsed = MarkdownBlocks.readerPages(text, query: search)
                    var match: (page: Int, id: Int)?
                    if let search, !search.isEmpty {
                        for (index, blocks) in parsed.enumerated() {
                            if let block = blocks.first(where: { $0.body.localizedStandardContains(search) }) {
                                match = (index, block.id)
                                break
                            }
                        }
                    }
                    return (parsed, match)
                }
                let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
                guard !Task.isCancelled else { return }
                pages = result.0
                matchBlockID = result.1?.id
                page = result.1?.page ?? 0
                loading = false
            }
    }
}

/// Decode only the displayed image scale away from the interface thread.
private struct BlueprintThumbnail: View {
    let file: String
    let root: String?
    let width: CGFloat
    let height: CGFloat
    var openOriginal: (() -> Void)? = nil
    @State private var thumbnail: CGImage?
    @State private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let name = Artifact(path: file, text: "", hash: nil).designImageName
            Group {
                if let thumbnail {
                    Image(thumbnail, scale: 2, label: Text(name))
                        .resizable().scaledToFit()
                } else if unavailable {
                    ViewThatFits(in: .horizontal) {
                        Label("Image unavailable", systemImage: "exclamationmark.triangle").fixedSize()
                        Image(systemName: "exclamationmark.triangle")
                            .accessibilityLabel("Image unavailable").help("Image unavailable")
                    }.font(.caption).foregroundStyle(BlueprintForm.warning)
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading image")
                }
            }.frame(maxWidth: width, maxHeight: height, alignment: .leading)
            if let openOriginal {
                let displayedWidth = thumbnail.map { min(width, height * CGFloat($0.width) / CGFloat($0.height)) } ?? width
                HStack(spacing: 8) {
                    Text(name).font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                        .lineLimit(1).truncationMode(.middle).help(file)
                        .accessibilityHidden(thumbnail != nil)
                    Spacer(minLength: 4)
                    Button(action: openOriginal) {
                        Label("Open original", systemImage: "arrow.up.right.square")
                    }.font(.caption).buttonStyle(.borderless).fixedSize()
                        .accessibilityLabel("Open original image \(name)")
                        .disabled(thumbnail == nil)
                }.frame(maxWidth: max(min(width, 160), displayedWidth), alignment: .leading)
            }
        }
        .task(id: [file, root ?? ""]) {
            thumbnail = nil
            unavailable = false
            guard let root else { unavailable = true; return }
            let url = URL(fileURLWithPath: file)
            let pixelLimit = Int(max(width, height) * 2)
            let worker = Task.detached(priority: .utility) { () -> CGImage? in
                guard !Task.isCancelled else { return nil }
                return RasterImage.thumbnail(url, maximumPixels: pixelLimit, root: root)
            }
            let decoded = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            thumbnail = decoded
            unavailable = decoded == nil
        }
        .onDisappear { thumbnail = nil }
    }
}

/// Reuse native inline Markdown formatting while the same saved content is displayed.
enum InlineMarkdown {
    private final class FormattedText {
        let value: AttributedString

        init(_ value: AttributedString) { self.value = value }
    }

    private static let cache: NSCache<NSString, FormattedText> = {
        let cache = NSCache<NSString, FormattedText>()
        cache.countLimit = 512
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    /// Preserve formatting and links in an immutable, size-bounded cache.
    static func parse(_ text: String) -> AttributedString {
        let key = text as NSString
        if let cached = cache.object(forKey: key) { return cached.value }
        let value = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        cache.setObject(FormattedText(value), forKey: key, cost: text.utf8.count * 4)
        return value
    }
}

/// Native Markdown typography for the document reader, conversation and compact activity surfaces.
enum MarkdownTypography {
    case document, conversation, compact

    var font: Font {
        switch self {
        case .document: return .system(size: 14)
        case .conversation: return .body
        case .compact: return .callout
        }
    }

    var pointSize: CGFloat {
        switch self {
        case .document: return 14
        case .conversation: return NSFont.preferredFont(forTextStyle: .body).pointSize
        case .compact: return NSFont.preferredFont(forTextStyle: .callout).pointSize
        }
    }

    /// Preserve the document outline hierarchy while keeping messages and activity headings proportionate.
    func heading(_ depth: Int) -> Font {
        switch self {
        case .document: return depth == 1 ? .title2 : depth == 2 ? .title3 : .headline
        case .conversation: return depth == 1 ? .headline : .body
        case .compact: return .callout
        }
    }
}

struct MarkdownView: View, Equatable {
    let text: String
    var lazyBlocks = false
    var selectable = true
    var preparedBlocks: [MarkdownBlock]? = nil
    var typography: MarkdownTypography = .document

    private var compact: Bool { typography == .compact }
    private var textFont: Font { typography.font }
    private var textSize: CGFloat { typography.pointSize }
    private var lineSpacing: CGFloat { typography == .document ? 4 : 3 }

    var body: some View {
        // SwiftUI's native text-selection overlays are expensive to update during a streaming session.
        // Saved, idle text remains selectable; live history retains exact per-message copy actions.
        if selectable { layout.textSelection(.enabled) }
        else { layout }
    }

    private var layout: some View {
        Group {
            if lazyBlocks {
                LazyVStack(alignment: .leading, spacing: compact ? 7 : 9) { lazyRenderedBlocks }
            } else {
                VStack(alignment: .leading, spacing: compact ? 7 : 9) { renderedBlocks }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A large list is rendered as independent outer-stack sections while the first retains its original block anchor.
    private struct LayoutSection: Identifiable {
        let id: Int
        let block: MarkdownBlock
        let items: ArraySlice<MarkdownListItem>?
        let markerWidths: [Int: CGFloat]
    }

    /// Flatten long lists into bounded eager chunks inside the outer lazy stack, preserving exact outline targets.
    private var lazyRenderedBlocks: some View {
        var sections: [LayoutSection] = []
        var continuationID = -2 // The document reader reserves -1 for its top anchor.
        for block in preparedBlocks ?? MarkdownBlocks.parse(text) {
            if block.kind == "list" {
                let items = MarkdownBlocks.listItems(block.body)
                let widths = markerWidths(items)
                for chunk in MarkdownBlocks.listSections(items) {
                    let id = chunk.startIndex == 0 ? block.id : continuationID
                    sections.append(LayoutSection(id: id, block: block, items: chunk, markerWidths: widths))
                    if chunk.startIndex > 0 { continuationID -= 1 }
                }
            } else {
                sections.append(LayoutSection(id: block.id, block: block, items: nil, markerWidths: [:]))
            }
        }
        return ForEach(sections) { section in
            Group {
                if let items = section.items {
                    VStack(alignment: .leading, spacing: 5) { listRows(items, widths: section.markerWidths) }
                } else {
                    render(section.block)
                }
            }.id(section.id)
        }
    }

    /// Preserve the same outline anchors and formatting in eager chat and lazy specification layouts.
    private var renderedBlocks: some View {
        ForEach(preparedBlocks ?? MarkdownBlocks.parse(text)) { block in
            render(block).id(block.id)
        }
    }

    /// Preserve stable block anchors for specification outlines while sharing native rendering with chat.
    @ViewBuilder private func render(_ block: MarkdownBlock) -> some View {
        if block.kind == "code" {
            MarkdownCodeView(text: block.body, language: block.language, compact: compact)
        } else if block.kind == "heading" {
            let depth = block.body.prefix { $0 == "#" }.count
            let heading = String(block.body.dropFirst(depth)).trimmingCharacters(in: .whitespaces)
            Text(inline(heading)).font(typography.heading(depth).weight(.semibold))
                .padding(.top, typography == .document && depth < 3 ? 6 : 2)
                .accessibilityAddTraits(.isHeader)
        } else if block.kind == "divider" {
            Divider().padding(.vertical, 3)
        } else if block.kind == "quote" {
            Text(inline(block.body)).font(textFont).lineSpacing(lineSpacing)
                .foregroundStyle(.primary)
                .padding(.vertical, 10).padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BlueprintForm.focus.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(BlueprintForm.focus.opacity(0.75)).frame(width: 3)
                }
        } else if block.kind == "table" {
            MarkdownTableView(rows: MarkdownBlocks.tableRows(block.body),
                              alignments: MarkdownBlocks.tableAlignments(block.body))
        } else if block.kind == "list" {
            list(block.body)
        } else {
            Text(inline(block.body))
                .font(textFont).lineSpacing(lineSpacing)
        }
    }

    /// Compute marker widths across the entire list, keeping alignment consistent through lazy sections.
    private func markerWidths(_ items: [MarkdownListItem]) -> [Int: CGFloat] {
        let font = NSFont.systemFont(ofSize: textSize)
        return Dictionary(grouping: items, by: \.indent).mapValues { rows in
            rows.map { item in
                item.taskCompleted == nil ? ceil((item.marker as NSString).size(withAttributes: [.font: font]).width) : ceil(textSize)
            }.max() ?? ceil(textSize)
        }
    }

    /// Align ordered markers, bullets and checklist indicators independently at each nesting level.
    private func listRows(_ items: ArraySlice<MarkdownListItem>, widths: [Int: CGFloat]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Group {
                    if let done = item.taskCompleted {
                        Image(systemName: done ? "checkmark.square.fill" : "square")
                            .foregroundStyle(done ? BlueprintForm.success : Color.secondary)
                            .accessibilityLabel(done ? "Completed task" : "Incomplete task")
                    } else {
                        Text(item.marker).foregroundStyle(BlueprintForm.secondaryText)
                            .accessibilityHidden(true)
                    }
                }.frame(width: widths[item.indent] ?? textSize, alignment: .trailing)
                Text(inline(item.text)).lineSpacing(lineSpacing)
            }.font(textFont).padding(.leading, CGFloat(item.indent))
                .accessibilityElement(children: .contain)
                .accessibilityHint(item.marker == "•" || item.taskCompleted != nil ? "" : "List item \(item.marker)")
        }
    }

    /// Keep ordinary inline conversations lightweight when a list exceeds the normal preview length.
    private func list(_ raw: String) -> some View {
        let items = MarkdownBlocks.listItems(raw)
        let widths = markerWidths(items)
        return Group {
            if items.count > 64 {
                LazyVStack(alignment: .leading, spacing: 5) { listRows(items[...], widths: widths) }
            } else {
                VStack(alignment: .leading, spacing: 5) { listRows(items[...], widths: widths) }
            }
        }
    }

    /// Preserve inline emphasis and links without flattening meaningful newlines.
    private func inline(_ text: String) -> AttributedString {
        InlineMarkdown.parse(text)
    }

}

/// Keep long snippets compact without changing or truncating the clipboard content.
private struct MarkdownCodeView: View {
    let text: String
    let language: String?
    let compact: Bool
    @State private var expanded = false
    private static let previewLines = 12

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        let longSnippet = lines.count > Self.previewLines
        let preview = longSnippet && !expanded ? lines.prefix(Self.previewLines).joined(separator: "\n") : text
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(language ?? "Code", systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText).lineLimit(1)
                    .help(language.map { "\($0) code" } ?? "Code")
                Spacer(minLength: 0)
                BlueprintCopyButton(title: "Copy code", text: text)
                    .font(.caption).buttonStyle(.borderless)
            }.padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            if expanded && longSnippet {
                ScrollView([.horizontal, .vertical]) { codeText(preview) }
                    .defaultScrollAnchor(.topLeading).frame(maxHeight: 320)
            } else {
                ScrollView(.horizontal) { codeText(preview) }.defaultScrollAnchor(.topLeading)
            }
            if longSnippet {
                Divider()
                HStack(spacing: 8) {
                    Text(expanded ? "\(lines.count) lines" : "\(lines.count - Self.previewLines) more lines")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText).lineLimit(1)
                    Spacer(minLength: 0)
                    Button(expanded ? "Show less" : "Show all") { expanded.toggle() }
                        .font(.caption).buttonStyle(.borderless)
                        .accessibilityLabel(expanded ? "Collapse code snippet" : "Expand all \(lines.count) code lines")
                }.padding(.horizontal, 12).padding(.vertical, 8)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1).allowsHitTesting(false) }
    }

    /// Preserve horizontal line length and native text selection in both preview and expanded states.
    private func codeText(_ value: String) -> some View {
        Text(value).font(.system(compact ? .callout : .body, design: .monospaced))
            .fixedSize(horizontal: true, vertical: true).padding(12)
    }
}

/// Keep table columns readable, wrap cell content, and expose horizontal overflow when necessary.
private struct MarkdownTableView: View {
    let rows: [[String]]
    let alignments: [MarkdownTableAlignment]
    @State private var availableWidth: CGFloat = 320
    @State private var prefersRows: Bool?

    var body: some View {
        let columns = rows.map(\.count).max() ?? 1
        let columnWidth = MarkdownBlocks.tableColumnWidth(availableWidth: availableWidth, columns: columns)
        let overflow = MarkdownBlocks.tableRequiresScroll(availableWidth: availableWidth, columns: columns)
        let canStack = overflow && columns > 2 && rows.count > 1
        let stacked = canStack && (prefersRows ?? (availableWidth < 420))
        VStack(alignment: .leading, spacing: 4) {
            if overflow {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(stacked ? "Table rows" : "Scroll to see all columns",
                          systemImage: stacked ? "list.bullet.rectangle" : "arrow.left.and.right")
                        .font(.caption2).foregroundStyle(BlueprintForm.secondaryText)
                    Spacer(minLength: 0)
                    if canStack {
                        Button(stacked ? "Show columns" : "Stack rows") { prefersRows = !stacked }
                            .font(.caption).buttonStyle(.borderless)
                            .help("Choose the most readable table presentation at this width")
                    }
                }
            }
            if stacked { stackedRows }
            else {
                ScrollView(.horizontal) {
                    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                            GridRow(alignment: .top) {
                                ForEach(Array(cells.enumerated()), id: \.offset) { column, cell in
                                    let alignment = alignments.indices.contains(column) ? alignments[column] : .leading
                                    Text(inline(cell))
                                        .font(index == 0 ? .callout.bold() : .callout)
                                        .multilineTextAlignment(alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(width: columnWidth, alignment: alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
                                }
                            }
                            if index == 0 { Divider() }
                        }
                    }.padding(.horizontal, MarkdownBlocks.tableHorizontalPadding).padding(.vertical, 12)
                }.defaultScrollAnchor(.topLeading)
                    .scrollIndicators(.visible)
                    .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
            }
        }.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            guard width > 0 else { return }
            DispatchQueue.main.async {
                if abs(availableWidth - width) > 0.5 { availableWidth = width }
            }
        }
    }

    /// Preserve each heading and its corresponding value in a compact, vertically readable table view.
    private var stackedRows: some View {
        let headers = rows.first ?? []
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.dropFirst().enumerated()), id: \.offset) { index, cells in
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { column, value in
                        VStack(alignment: .leading, spacing: 3) {
                            if column < headers.count, !headers[column].isEmpty {
                                Text(inline(headers[column])).font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
                            }
                            Text(inline(value)).font(column == 0 ? .callout.weight(.semibold) : .callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                if index < rows.count - 2 { Divider().padding(.horizontal, 12) }
            }
        }.background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
    }

    /// Render the same selectable inline Markdown in either table presentation.
    private func inline(_ text: String) -> AttributedString {
        InlineMarkdown.parse(text)
    }
}

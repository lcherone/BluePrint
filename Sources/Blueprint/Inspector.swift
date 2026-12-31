import SwiftUI
import UniformTypeIdentifiers
import Accessibility

/// Derive sheet sizing from the workspace window even when another sheet has focus.
@MainActor private func workspaceContentWidth(fallback: CGFloat) -> CGFloat {
    let workspaceWindow = NSApp.windows.first { $0.identifier?.rawValue == "main" }
        ?? NSApp.windows.first { $0.title == "Blueprint" && $0.isVisible && $0.sheetParent == nil }
    return workspaceWindow?.contentLayoutRect.width ?? fallback
}

/// Fit workbook sheets within the available native workspace height.
@MainActor private func workbookSheetHeight(ideal: CGFloat) -> CGFloat {
    let window = NSApp.windows.first { $0.identifier?.rawValue == "main" }
    return min(ideal, max(410, (window?.contentLayoutRect.height ?? ideal + 40) - 40))
}

struct Inspector: View {
    @Environment(Workspace.self) var ws
    @Binding var scrollingConversationProject: UUID?
    let onExploreDesignConcept: () -> Void
    var onDiscussFinding: ((ImprovementWorkItem) -> Void)? = nil
    @State private var edit = false
    @State private var selected: String?
    @State private var selectedDesign: String?
    @State private var designAssociations: (artifact: Artifact, value: DesignSelection.Associations)?
    @State private var draft = ""
    @State private var original: Artifact?
    @State private var editorProject: UUID?
    @State private var savingDocument = false
    @State private var saveFailure: String?
    @State private var confirmDiscardDraft = false
    @State private var savedDocument: Artifact?
    @State private var showRevisionDetails = false
    @State private var showWorkbook = false
    /// Identify the rendered document and block for an outline or link jump.
    private struct DocumentJump: Equatable {
        let path: String
        let block: Int
    }

    @State private var outlineTarget: DocumentJump?
    /// Comparison breakpoints match the available card width after the panel insets and gap.
    private enum PanelLayout: Equatable { case compact, stacked, mobilePair, pair }
    @State private var panelLayout = PanelLayout.stacked
    private var compactInspector: Bool { panelLayout == .compact }
    private var stackedComparison: Bool { panelLayout != .pair && !(viewport == "Mobile" && panelLayout == .mobilePair) }
    @State private var conflictReview: Artifact?
    @State private var warningsExpanded = false
    @State private var compare = false
    @State private var comparisonPage = 0
    @State private var imagePage = 0
    @State private var generatedPage = 0
    @State private var referencePage = 0
    @State private var fullDesign: Artifact?
    @State private var selectingDesign: String?
    @State private var viewport = "Desktop"
    @State private var snapshotRequest = UUID()
    @State private var snapshotSaving = false
    @State private var snapshotPath: String?
    @State private var previewProject: UUID?
    @State private var previewLoadState: DesignPreview.LoadState = .loading
    @State private var previewIdentity = UUID()
    private enum SnapshotStatus { case saved(String), failed(String) }
    @State private var snapshotStatus: SnapshotStatus?
    @State private var historyReview: HistoryReview?
    @State private var showSessions = false
    @State private var showRoutines = false
    // Reuse activity classifications when returning to Build within the same inspector.
    @State private var buildActivity = BuildActivityFeed()
    @State private var showImagePrompt = false
    @State private var imagePrompt = ""
    @FocusState private var imagePromptFocused: Bool
    @FocusState private var specificationEditorFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            Picker("Context", selection: Binding(get: { ws.tab }, set: { tab in
                ws.tab = tab
            })) {
                Text("Specification").tag("Specification")
                Text("Designs").tag("Designs")
                Text("Build").tag("Build")
                Text("Test").tag("Test")
            }.pickerStyle(.segmented).tint(BlueprintForm.accent).labelsHidden()
                .frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.vertical, 12)
            Divider()
            if ws.tab != "Build" && !ws.artifactWarnings.isEmpty {
                artifactWarnings
                Divider()
            }
            switch ws.tab {
            case "Designs": designs
            case "Build": build
            case "Test": ProductTestInspector(onDiscuss: onDiscussFinding, onViewFinding: { finding in
                revealTestFinding(finding)
            })
            default: specification
            }
        }.background(.background)
        .onGeometryChange(for: PanelLayout.self) { geometry in
            let width = geometry.size.width
            if width < 360 { return .compact }
            if width < 584 { return .stacked }
            if width < 644 { return .mobilePair }
            return .pair
        } action: { layout in
            DispatchQueue.main.async { panelLayout = layout }
        }
        .onAppear { restoreSpecificationEditor(); pinViewedArtifacts(); openRequestedWorkbook() }
        .onChange(of: ws.workbookPresentationRequest) { _, _ in openRequestedWorkbook() }
        .onChange(of: ws.selected) { _, _ in comparisonPage = 0; imagePage = 0; generatedPage = 0; referencePage = 0; outlineTarget = nil; buildActivity = BuildActivityFeed(); restoreSpecificationEditor(); pinViewedArtifacts(); imagePrompt = ""; historyReview = nil }
        .onChange(of: ws.selectedArtifact) { _, _ in pinViewedArtifacts() }
        .onChange(of: ws.artifacts.map(\.path)) { _, _ in pinViewedArtifacts() }
        .onChange(of: draft) { _, _ in checkpointSpecificationEditor() }
        .onChange(of: original) { _, _ in checkpointSpecificationEditor() }
        .onChange(of: compare) { _, _ in comparisonPage = 0 }
        .onDisappear { checkpointSpecificationEditor(); buildActivity = BuildActivityFeed() }
        .onChange(of: ws.buildLogRetention) { _, _ in
            if ws.tab != "Build" { buildActivity = BuildActivityFeed() }
        }
        .onChange(of: ws.tab) { _, tab in
            if tab != "Designs" { comparisonPage = 0 }
        }
        .confirmationDialog("Discard unsaved specification changes?", isPresented: $confirmDiscardDraft, titleVisibility: .visible) {
            Button("Discard draft", role: .destructive) { cancelSpecificationEdit() }
            Button("Keep editing", role: .cancel) { }
        } message: {
            Text("Your saved file will remain as it is on disk.")
        }
        .sheet(item: $conflictReview) { reviewed in
            VStack(alignment: .leading, spacing: 12) {
                Text("Review conflicting edits").font(.title2.bold())
                Text(reviewed.path).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle).help(reviewed.path).textSelection(.enabled)
                Text("Disk revision: " + (reviewed.hash ?? "Not recorded")).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(reviewed.hash ?? "Not recorded")
                Text("Compare the latest file with your draft. Continue editing your draft, incorporate any disk changes you want to preserve, then choose Save changes.")
                    .font(.callout).foregroundStyle(.secondary)
                ArtifactComparisonView(leftTitle: "Latest on disk", leftText: reviewed.text,
                                       rightTitle: "Your draft", rightText: draft)
                let current = docs.first { $0.path == reviewed.path }
                let changedAgain = current?.hash != reviewed.hash
                if changedAgain {
                    Text("The file changed again during review. Close this comparison and review the latest version.")
                        .font(.caption).foregroundStyle(BlueprintForm.warning)
                }
                HStack {
                    BlueprintCopyButton(title: "Copy draft", text: draft)
                    Spacer()
                    Button("Cancel") { conflictReview = nil }.keyboardShortcut(.cancelAction)
                    Button("Continue editing my draft") {
                        original = reviewed
                        saveFailure = nil
                        conflictReview = nil
                    }.blueprintPrimaryAction().disabled(changedAgain)
                }
            }.padding(20).frame(width: comparisonSheetWidth).frame(minHeight: 440, idealHeight: 580)
                .blueprintBlockingDialog("specification-conflict")
        }
        .sheet(isPresented: $showImagePrompt) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Generate an image").font(.title2.bold())
                Text("Describe the image you have in mind, including its style and intended use. Generation uses your included ChatGPT allowance.").font(.caption).foregroundStyle(.secondary)
                if !ws.attachments.isEmpty {
                    Label("Using \(ws.attachments.count) attached \(ws.attachments.count == 1 ? "image" : "images") as references. Your chat draft and attachments stay saved.", systemImage: "paperclip")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("For visual references, attach images in chat before opening this sheet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                BlueprintEditor(text: $imagePrompt, placeholder: "Describe your image…", focus: $imagePromptFocused)
                    .frame(minHeight: 130).accessibilityLabel("Image prompt")
                HStack {
                    Spacer()
                    Button("Cancel") { showImagePrompt = false }.keyboardShortcut(.cancelAction)
                    Button("Generate") {
                        let prompt = imagePrompt
                        let project = ws.selected
                        showImagePrompt = false
                        Task {
                            guard project == ws.selected else { return }
                            if await ws.generateImage(prompt: prompt), ws.selected == project, imagePrompt == prompt {
                                imagePrompt = ""
                            }
                        }
                    }.blueprintPrimaryAction().disabled(imagePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ws.busy || !ws.canComposeRequest)
                }
            }.padding(20).frame(width: 480)
                .onAppear { imagePromptFocused = true }
                .blueprintBlockingDialog("image-prompt")
        }
        .sheet(isPresented: $showRoutines) {
            ImprovementRoutinesView(routines: ws.project?.routines ?? []).blueprintBlockingDialog("routines").environment(ws)
        }
        .sheet(isPresented: $showSessions) {
            SavedSessionsView().blueprintBlockingDialog("saved-sessions").environment(ws)
        }
        .sheet(isPresented: $showWorkbook) {
            WorkbookOverview().environment(ws).blueprintBlockingDialog("workbook-overview")
        }
        .sheet(item: $historyReview) { review in
            VStack(alignment: .leading, spacing: 12) {
                Text("Latest file change").font(.title2.bold())
                Text(review.change.before.path).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle).help(review.change.before.path).textSelection(.enabled)
                if ws.selected != review.projectID || ws.project?.artifactChanges?.last?.id != review.change.id {
                    ContentUnavailableView("History changed", systemImage: "clock.arrow.circlepath",
                                           description: Text("Close this comparison and open the latest change."))
                } else if review.change.before.path.hasSuffix(".png") {
                    HistoryImageComparison(review: review)
                } else if let latest = ws.artifacts.first(where: { $0.path == review.change.before.path }) {
                    let exactAfter = latest.hash == review.change.expectedAfter
                    ArtifactComparisonView(leftTitle: "Before", leftText: review.change.before.hash == nil ? nil : review.change.before.text,
                                           rightTitle: exactAfter ? "After" : "Current on disk", rightText: latest.text)
                    if !exactAfter {
                        Text("The current revision differs from the recorded change. Undo requires the recorded revision.")
                            .font(.caption).foregroundStyle(BlueprintForm.warning)
                    }
                } else if review.change.removed == true {
                    ArtifactComparisonView(leftTitle: "Before", leftText: review.change.before.text, rightTitle: "After removal", rightText: nil)
                } else {
                    ContentUnavailableView("File unavailable", systemImage: "doc.questionmark", description: Text("The current version is unavailable for comparison."))
                }
                HStack { Spacer(); Button("Done") { historyReview = nil }.keyboardShortcut(.cancelAction) }
            }.padding(20).frame(width: comparisonSheetWidth).frame(minHeight: 420, idealHeight: 580)
                .blueprintBlockingDialog("history")
        }
        .sheet(item: $fullDesign, onDismiss: resetSnapshotRequest) { design in
            fullDesignSheet(design)
        }
    }

    /// Present the selected design with its pinned viewport and snapshot controls.
    private func fullDesignSheet(_ design: Artifact) -> some View {
        let displayedDesign = fullDesign ?? design
        let currentDesign = ws.selected == previewProject
            ? ws.artifacts.first { $0.path == displayedDesign.path } : nil
        let previewIsCurrent = currentDesign == displayedDesign
        let request = snapshotRequest
        let generation = previewIdentity
        let destination = snapshotPath
        let project = previewProject
        let plannedDestination = DesignPreview.snapshotPath(for: displayedDesign.path, viewport: viewport)
        return VStack {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(designTitle(displayedDesign)).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(artifactName(displayedDesign)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }.help(displayedDesign.path)
                Spacer(minLength: 8)
                Picker("Viewport", selection: Binding(get: { viewport }, set: { value in
                    guard value != viewport else { return }
                    viewport = value
                })) {
                    Text("Desktop").tag("Desktop")
                    Text("Mobile").tag("Mobile")
                }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(snapshotSaving)
                Button("Done") { fullDesign = nil }.keyboardShortcut(.cancelAction).disabled(snapshotSaving)
            }.padding()
            Text("\(viewport) · \(DesignPreview.viewportWidth(viewport)) CSS pixels · Fit to window. Scroll to review more.")
                .font(.caption).foregroundStyle(.secondary)
                .help("Offline preview. Inline styles and embedded images are supported; external and local file resources are blocked.")
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            if !previewIsCurrent {
                HStack(spacing: 10) {
                    Label(currentDesign == nil ? "This design is no longer available." : "This design changed on disk. You are viewing the previous revision.",
                          systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if let currentDesign {
                        Button("Reload preview") {
                            snapshotStatus = nil
                            openPreview(currentDesign)
                        }.disabled(snapshotSaving)
                    }
                }.padding(10).background(BlueprintForm.warning.opacity(0.07), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
                    .padding(.horizontal)
            }
            DesignPreview(html: displayedDesign.text, viewport: viewport, snapshotRequest: request, onLoadState: { state in
                guard snapshotRequest == request, previewIdentity == generation, previewProject == project, fullDesign?.path == displayedDesign.path else { return }
                previewLoadState = state
            }) { result in
                Task {
                    guard snapshotSaving, snapshotRequest == request, previewIdentity == generation else { return }
                    defer {
                        if snapshotRequest == request { snapshotSaving = false }
                    }
                    do {
                        let data = try result.get()
                        guard let project, project == ws.selected else {
                            throw BlueprintError(message: "The project changed before the snapshot could be saved.")
                        }
                        guard ws.artifacts.first(where: { $0.path == displayedDesign.path }) == displayedDesign else {
                            throw BlueprintError(message: "The design changed before the snapshot could be saved. Reload the preview.")
                        }
                        guard let destination else {
                            throw BlueprintError(message: "The snapshot destination was not selected.")
                        }
                        _ = try await ws.storeImage(data, relative: destination, expectedProjectID: project)
                        if snapshotRequest == request {
                            snapshotStatus = .saved((destination as NSString).lastPathComponent)
                        }
                    } catch {
                        if snapshotRequest == request { snapshotStatus = .failed(error.localizedDescription) }
                    }
                }
            }
            .equatable()
            .id(previewIdentity)
            .frame(maxWidth: viewport == "Mobile" ? 390 : .infinity)
            .frame(maxWidth: .infinity)
            .background(Color.secondary.opacity(0.06))
            Divider()
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    switch previewLoadState {
                    case .loading:
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Loading preview…")
                        }.font(.caption).foregroundStyle(.secondary)
                    case .ready:
                        Text(!previewIsCurrent ? "Reload the current design before saving a viewport." :
                            ws.connected ? "Snapshot captures the visible viewport and saves \((plannedDestination as NSString).lastPathComponent)." : "Reconnect to save this viewport.")
                            .font(.caption).foregroundStyle(.secondary).help(plannedDestination)
                    case .unavailable(let reason):
                        Text(reason).font(.caption).foregroundStyle(BlueprintForm.warning)
                    }
                    if previewIsCurrent, let snapshotStatus {
                        switch snapshotStatus {
                        case .saved(let name):
                            Label("Saved " + name, systemImage: "checkmark.circle.fill").font(.caption)
                                .foregroundStyle(BlueprintForm.success)
                        case .failed(let message):
                            Label(message, systemImage: "exclamationmark.circle").font(.caption)
                                .foregroundStyle(BlueprintForm.failure).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Spacer()
                if snapshotSaving { ProgressView().controlSize(.small) }
                if case .unavailable = previewLoadState {
                    Button("Retry preview") { previewLoadState = .loading; previewIdentity = UUID() }
                        .blueprintPrimaryAction().disabled(snapshotSaving)
                } else {
                    Button(snapshotSaving ? "Saving…" : "Save viewport PNG") {
                        snapshotSaving = true
                        snapshotPath = plannedDestination
                        snapshotStatus = nil
                        snapshotRequest = UUID()
                    }.blueprintPrimaryAction().disabled(snapshotSaving || !ws.connected || !previewIsCurrent || previewLoadState != .ready)
                }
            }.padding()
        }.frame(minWidth: 620, idealWidth: 960, minHeight: 460, idealHeight: 660)
            .interactiveDismissDisabled(snapshotSaving)
            .onAppear { snapshotStatus = nil }
            .onChange(of: viewport) { _, _ in
                snapshotStatus = nil
            }
            .blueprintBlockingDialog("design-preview")
    }

    /// Invalidate callbacks belonging to a closed preview and unlock subsequent previews.
    private func resetSnapshotRequest() {
        snapshotRequest = UUID()
        snapshotSaving = false
        snapshotPath = nil
        previewProject = nil
        snapshotStatus = nil
        previewLoadState = .loading
    }

    /// Route a conversation action to the current project overview, including after revealing the panel.
    private func openRequestedWorkbook() {
        guard let request = ws.workbookPresentationRequest else { return }
        showWorkbook = true
        ws.consumeWorkbookPresentation(request)
    }

    /// Open a true side-by-side comparison in wider workspaces and maintain tabs in compact windows.
    private var comparisonSheetWidth: CGFloat {
        let available = workspaceContentWidth(fallback: 560)
        return available >= 900 ? min(820, available - 40) : 520
    }

    /// Explain partial artifact discovery without interrupting ongoing planning or editing.
    private var artifactWarnings: some View {
        DisclosureGroup(isExpanded: $warningsExpanded) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Available files are still shown. Resolve these issues in your project folder, then refresh.")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(ws.artifactWarnings.enumerated()), id: \.offset) { _, warning in
                            Text(warning).font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.frame(maxHeight: 125)
                HStack {
                    BlueprintCopyButton(title: "Copy details", text: ws.artifactWarnings.joined(separator: "\n"))
                    Spacer()
                    Button("Refresh") { Task { await ws.refresh(force: true) } }.disabled(!ws.connected)
                }.font(.caption).buttonStyle(.borderless)
            }.padding(.top, 7)
        } label: {
            Label(ws.artifactWarnings.count == 1 ? "1 project file unavailable" : "\(ws.artifactWarnings.count) project files unavailable",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.warning)
        }.padding(.horizontal, 14).padding(.vertical, 8)
    }

    /// Start new readers at the workbook index, then the product brief, before other documents.
    private var docs: [Artifact] {
        let documents = ws.artifacts.filter { $0.isMarkdown }
        let welcome = [".blueprint/index.md", ".blueprint/product.md"]
        return welcome.compactMap { path in documents.first { $0.path == path } }
            + documents.filter { !welcome.contains($0.path) }
    }
    private var current: Artifact? {
        if edit, let original { return docs.first(where: { $0.path == original.path }) ?? original }
        return docs.first { $0.path == ws.selectedArtifact } ?? docs.first { $0.path == selected } ?? docs.first
    }
    private var specification: some View {
        let projectID = ws.selected
        return VStack(alignment: .leading, spacing: 10) {
            if !ws.isIdea, !edit, ws.project != nil {
                Button { showWorkbook = true } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "books.vertical")
                        Text("Workbook").fontWeight(.medium)
                        if let review = ws.project?.workbookReview, !review.changes.isEmpty || !review.issues.isEmpty {
                            Text(!review.changes.isEmpty ? "\(review.changes.count) to review" : "Review issues").foregroundStyle(BlueprintForm.focus)
                        } else {
                            Text("\(docs.count) \(docs.count == 1 ? "document" : "documents")").foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if let coverage = ws.project?.workbookCoverage, coverage.hasOutstandingWork {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(BlueprintForm.warning)
                                .accessibilityLabel("Outstanding workbook coverage")
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.font(.callout).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Inspect workbook discovery and build coverage")
                Divider()
            }
            if docs.isEmpty && !edit {
                InspectorEmptyState(title: "A living specification", icon: "doc.text", description: "Start with an idea in chat. As your decisions take shape, they will appear here in editable project files.")
                if let undo = ws.undo {
                    Button(ws.undoLabel ?? "Undo change to \(undo.0.name)") { Task { await undoChange(undo, projectID: projectID) } }.disabled(ws.busy)
                }
                Button("Create specification") {
                    Task {
                        guard let projectID, ws.selected == projectID else { return }
                        await ws.save(Artifact(path: ".blueprint/product.md", text: "", hash: nil), text: "# Product\n")
                    }
                }.blueprintPrimaryAction().frame(maxWidth: .infinity).padding(.bottom, 4).disabled(ws.planning || !ws.connected)
                    .help(!ws.connected ? "Connect and open the project to create a specification." :
                        ws.planning ? "Wait for the current planning turn." : "Create the first editable project document.")
            } else if let doc = current {
                if edit {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Label(artifactName(doc), systemImage: "doc.text")
                            .font(.headline).lineLimit(1).truncationMode(.middle).help(doc.path)
                        Spacer(minLength: 0)
                        let dirty = original?.text != draft
                        Text(savingDocument ? "Saving…" : dirty ? "Unsaved changes" : "Editing")
                            .font(.caption.weight(.medium)).foregroundStyle(dirty ? BlueprintForm.warning : Color.secondary)
                    }
                } else {
                    HStack(spacing: 8) {
                        if !compactInspector { Text("Document").font(.caption.weight(.medium)).foregroundStyle(.secondary) }
                        Picker("Document", selection: Binding(get: { doc.path }, set: { selected = $0; ws.selectedArtifact = $0 })) {
                            ForEach(docs) { file in Text(artifactName(file)).tag(file.path) }
                        }.labelsHidden().help(doc.path).accessibilityHint(doc.path)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if savedDocument?.path == doc.path && savedDocument?.hash == doc.hash {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle")
                                if !compactInspector { Text("Saved") }
                            }.font(.caption).foregroundStyle(BlueprintForm.success).fixedSize()
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Saved").help("Changes saved")
                        }
                    }
                }
                HStack(spacing: 9) {
                    if !edit {
                        Button("Edit") {
                            savedDocument = nil
                            original = doc
                            draft = doc.text
                            edit = true
                            saveFailure = nil
                        }.disabled(savingDocument)
                    }
                    BlueprintCopyButton(title: edit ? "Copy draft" : "Copy document", text: edit ? draft : doc.text, iconOnly: true)
                    Button { ws.openEditor(file: doc.path) } label: { Image(systemName: "arrow.up.right.square") }
                        .help("Open this file in VS Code").accessibilityLabel("Open in Visual Studio Code")
                        .disabled(!docs.contains { $0.path == doc.path })
                    Spacer(minLength: 0)
                    if !edit { documentOutline(doc) }
                    if let undo = ws.undo {
                        Menu {
                            Button("View changes") { openHistory() }
                            Button(ws.undoLabel ?? "Undo change to \(undo.0.name)") { Task { await undoChange(undo, projectID: projectID) } }.disabled(ws.busy)
                        } label: {
                            if compactInspector { Image(systemName: "clock.arrow.circlepath") }
                            else { Label("History", systemImage: "clock.arrow.circlepath").fixedSize() }
                        }.menuStyle(.borderlessButton).help("Specification changes and undo")
                            .accessibilityLabel("Specification history")
                    }
                }.font(.callout).buttonStyle(.borderless)
                Divider()
                if edit {
                    let live = docs.first { $0.path == doc.path }
                    let stale = live == nil || original?.hash != live?.hash
                    BlueprintEditor(text: $draft, placeholder: "Write your specification…", font: .system(.body, design: .monospaced), focus: $specificationEditorFocused).frame(maxHeight: .infinity)
                        .accessibilityLabel("Specification draft").disabled(savingDocument)
                        .onAppear { specificationEditorFocused = true }
                    if stale {
                        if let live {
                            Text("The file changed since editing began. Review both versions before saving.").foregroundStyle(BlueprintForm.warning).font(.caption)
                            HStack(spacing: 8) {
                                Button("Review changes") { conflictReview = live }
                                Menu("Reload…") {
                                    Button("Copy draft and reload") { ws.copy(draft); original = live; draft = live.text; saveFailure = nil }
                                    Button("Discard draft and reload") { original = live; draft = live.text; saveFailure = nil }
                                }.menuStyle(.borderlessButton)
                            }.disabled(savingDocument)
                        } else {
                            Text("The file is unavailable. Copy your draft or restore it if the file has been deleted.")
                                .foregroundStyle(BlueprintForm.warning).font(.caption)
                        }
                    }
                    if let saveFailure {
                        Label(saveFailure, systemImage: "exclamationmark.circle")
                            .font(.caption).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        Button(original?.text == draft ? "Cancel" : "Discard draft…") {
                            if original?.text != draft { confirmDiscardDraft = true }
                            else { cancelSpecificationEdit() }
                        }.disabled(savingDocument)
                        Button(savingDocument ? "Saving…" : live == nil ? "Restore missing file" : "Save changes") {
                            guard let original, let projectID = editorProject else { return }
                            let text = draft
                            Task { await saveDraft(original: original, text: text, projectID: projectID, restoringMissingFile: live == nil) }
                        }.disabled(savingDocument || !ws.connected || (live != nil && (stale || original?.text == draft)))
                            .blueprintPrimaryAction()
                            .keyboardShortcut(specificationEditorFocused ? KeyboardShortcut("s", modifiers: .command) : nil)
                            .help(live == nil ? "Restore the draft only when the file is absent on disk (⌘S)." : "Save changes to this document (⌘S).")
                    }
                } else {
                    documentReader(doc)
                    Divider()
                    HStack {
                        Button("Revision details") { showRevisionDetails.toggle() }
                            .font(.caption).foregroundStyle(.secondary).buttonStyle(.borderless)
                            .popover(isPresented: $showRevisionDetails) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Specification revisions").font(.headline)
                                    revisionDetail("Last observed artifact snapshot", value: ws.revision.isEmpty ? nil : ws.revision)
                                    revisionDetail("Last confirmed build handoff", value: ws.project?.buildRevision)
                                    if let pending = ws.project?.pendingBuildRevision {
                                        revisionDetail("Awaiting build confirmation", value: pending)
                                        Text("The previous confirmed handoff remains recorded until Codex confirms this build turn.")
                                            .font(.caption).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                                    }
                                    if !ws.artifactWarnings.isEmpty {
                                        Text("\(ws.artifactWarnings.count) project files unavailable; see the file warnings for details.")
                                            .font(.caption).foregroundStyle(BlueprintForm.warning)
                                    }
                                }.padding(14).frame(minWidth: 225)
                            }
                        Spacer(minLength: 2)
                        BlueprintHandoffCopyButton().font(.caption).buttonStyle(.borderless)
                    }
                }
            }
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Follow a stable finding identifier to its corresponding heading in the managed specification.
    private func revealTestFinding(_ finding: ProductTestFinding) {
        guard let artifact = ws.artifacts.first(where: { $0.path == ProductTestWorkbook.path }) else { return }
        var previousHeading: Int?
        for block in MarkdownBlocks.parse(artifact.text) {
            if block.kind == "heading" { previousHeading = block.id }
            if block.body.contains(finding.id.uuidString), let previousHeading {
                outlineTarget = DocumentJump(path: artifact.path, block: previousHeading)
                break
            }
        }
        ws.revealProductTestFindings()
    }

    /// Jump to a recognized heading without changing the file or its private draft.
    private func documentOutline(_ doc: Artifact) -> some View {
        DocumentOutline(text: doc.text, compact: compactInspector) {
            outlineTarget = DocumentJump(path: doc.path, block: $0)
        }.equatable()
    }

    /// Keep document navigation native, with a stable scroll target for each parsed heading.
    private func documentReader(_ doc: Artifact) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                Color.clear.frame(height: 1).id(-1).accessibilityHidden(true)
                MarkdownView(text: doc.text, lazyBlocks: true).equatable().padding(.vertical, 4)
            }
            .onChange(of: outlineTarget, initial: true) { _, target in
                guard let target, target.path == doc.path else { return }
                proxy.scrollTo(target.block, anchor: .top)
                outlineTarget = nil
            }
            .id(doc.path)
            .environment(\.openURL, OpenURLAction { url in
                let handled = ws.openArtifactLink(url, originatingArtifact: doc.path) { artifact, fragment in
                    guard let block = MarkdownBlocks.headingID(in: artifact.text, fragment: fragment) else { return false }
                    outlineTarget = DocumentJump(path: artifact.path, block: block)
                    return true
                }
                return handled ? .handled : .systemAction
            })
        }
    }

    /// Capture the exact project and latest change when opening an artifact comparison.
    private func openHistory() {
        guard let projectID = ws.selected, let change = ws.project?.artifactChanges?.last else { return }
        historyReview = HistoryReview(projectID: projectID, change: change)
    }

    /// Undo exactly the change displayed when the user invoked the action.
    private func undoChange(_ expected: (Artifact, String), projectID: UUID?) async {
        guard let projectID, ws.selected == projectID, !ws.busy,
              let latest = ws.undo, latest.0 == expected.0, latest.1 == expected.1 else {
            ws.report(BlueprintError(message: "The project or latest change is no longer the one displayed. Open History and retry the intended undo."))
            return
        }
        await ws.revert()
    }

    /// Distinguish documents with identical basenames without exposing an absolute project path.
    private func artifactName(_ artifact: Artifact) -> String {
        artifact.workbookRelativePath
    }

    /// Display exact recorded fingerprints on demand rather than in the reading column.
    private func revisionDetail(_ label: String, value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(value ?? "Not recorded").font(.callout.monospaced()).textSelection(.enabled)
                if let value {
                    BlueprintCopyButton(title: "Copy \(label.lowercased()) revision", text: value, iconOnly: true)
                        .buttonStyle(.borderless)
                }
            }
        }
    }

    /// Discard a draft only after the user explicitly chooses to do so, or when it is unchanged.
    private func cancelSpecificationEdit() {
        if let original, docs.contains(where: { $0.path == original.path }) {
            selected = original.path
            ws.selectedArtifact = original.path
        }
        edit = false
        original = nil
        draft = ""
        saveFailure = nil
        if let editorProject { ws.setSpecificationDraft(nil, projectID: editorProject) }
    }

    /// Keep each context's visible file stable as artifact refreshes add other entries.
    private func pinViewedArtifacts() {
        let documents = docs.map(\.path)
        let designs = ws.artifacts.filter(\.isDesign).map(\.path)
        if designs.count < 2 { compare = false }
        if let linked = ws.selectedArtifact, documents.contains(linked) {
            if selected != linked { selected = linked }
        } else if selected.map(documents.contains) != true {
            selected = documents.first
        }
        if let linked = ws.selectedArtifact, designs.contains(linked) {
            if selectedDesign != linked { selectedDesign = linked; comparisonPage = 0 }
        } else if selectedDesign.map(designs.contains) != true {
            selectedDesign = DesignSelection.preferredPath(designs, in: interfaceSpecification.text)
            comparisonPage = 0
        }
    }

    /// Restore an unfinished specification edit when the inspector is reopened or the project changes.
    private func restoreSpecificationEditor() {
        guard editorProject != ws.selected else { return }
        checkpointSpecificationEditor()
        editorProject = ws.selected
        let stored = ws.project?.specificationDraft
        original = stored?.original
        draft = stored?.text ?? ""
        edit = stored != nil
        selected = stored?.original.path
        selectedDesign = nil
        saveFailure = nil
        savedDocument = nil
        showRevisionDetails = false
        confirmDiscardDraft = false
        warningsExpanded = false
    }

    /// Track a private unfinished edit independently of the lifetime of this native inspector.
    private func checkpointSpecificationEditor() {
        guard edit, let editorProject, let original else { return }
        let stored = draft == original.text ? nil : SpecificationDraft(original: original, text: draft)
        ws.setSpecificationDraft(stored, projectID: editorProject)
    }

    /// Preserve the editable draft until the saved contents are confirmed by the workspace.
    private func saveDraft(original: Artifact, text: String, projectID: UUID, restoringMissingFile: Bool = false) async {
        guard !savingDocument, editorProject == projectID, ws.selected == projectID,
              self.original == original, draft == text else { return }
        savingDocument = true
        saveFailure = nil
        defer { savingDocument = false }
        if restoringMissingFile, docs.contains(where: { $0.path == original.path }) {
            saveFailure = "The file returned before restoration. Review its latest revision."
            return
        }
        let expected = restoringMissingFile ? Artifact(path: original.path, text: "", hash: nil) : original
        let success = await ws.save(expected, text: text)
        guard ws.selected == projectID else { return }
        if success {
            edit = false
            savedDocument = ws.artifacts.first { $0.path == original.path && $0.text == text }
            selected = original.path
            ws.selectedArtifact = original.path
            ws.setSpecificationDraft(nil, projectID: projectID)
        } else {
            saveFailure = restoringMissingFile ? "The file could not be restored. Your draft is still here."
                : "Changes could not be saved. Your draft is still here."
        }
    }

    private var designs: some View {
        let images = ws.artifacts.filter(\.isDesignLibraryImage)
        let generated = images.filter(\.isGeneratedDesignImage)
        let references = images.filter { !$0.isGeneratedDesignImage }
        let files = ws.artifacts.filter(\.isDesign)
        let preferred = currentDesignAssociations?.preferredPath(files.map(\.path))
            ?? DesignSelection.preferredPath(files.map(\.path), in: interfaceSpecification.text)
        let active = files.first { $0.path == ws.selectedArtifact }
            ?? files.first { $0.path == selectedDesign } ?? files.first { $0.path == preferred }
        let hasLibrary = !files.isEmpty || !images.isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            if hasLibrary || ws.undo != nil {
                HStack(spacing: 8) {
                    if hasLibrary { designConceptAction }
                    Spacer(minLength: 0)
                    if hasLibrary && !ws.imageGenerating { designImageAction(compact: compactInspector) }
                    if let undo = ws.undo {
                        let projectID = ws.selected
                        Menu {
                            Button("View changes") { openHistory() }
                            Button(ws.undoLabel ?? "Undo change to \(undo.0.name)") { Task { await undoChange(undo, projectID: projectID) } }.disabled(ws.busy)
                        } label: {
                            if compactInspector { Image(systemName: "clock.arrow.circlepath") }
                            else { Label("History", systemImage: "clock.arrow.circlepath") }
                        }.menuStyle(.borderlessButton).help("Artifact changes and undo").accessibilityLabel("Design history")
                    }
                }
            }
            if ws.imageGenerating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(ws.imageStatus).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(ws.stoppingImage ? "Stopping…" : "Stop") { Task { await ws.interruptImage() } }
                        .disabled(ws.stoppingImage || ws.finishingImage)
                        .help(ws.finishingImage ? "Waiting for saved image files." : "Stop image generation.")
                }
            }
            if !ws.imageGenerating && (ws.busy || !ws.canComposeRequest) {
                Text(ws.projectPersistenceError != nil ? "Retry saving private project state before generating an image." :
                     ws.building || ws.startingBuild ? "Image generation is available after development stops." :
                     ws.busy ? "Finish the current activity before generating an image." : "Connect and open a project to generate an image.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !files.isEmpty && hasUnsavedInterfaceDraft {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Save or discard your interface draft before choosing a design.", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                    Button("Review interface draft") { ws.tab = "Specification" }.font(.caption).buttonStyle(.borderless)
                }
            }
            if files.isEmpty {
                if images.isEmpty {
                    VStack(spacing: 8) {
                        InspectorEmptyState(title: "Give your idea a visual direction", icon: "rectangle.on.rectangle",
                                            description: "Prepare a visual concept in chat, then compare alternatives and choose a direction here. Generate image creates standalone artwork.")
                            .fixedSize(horizontal: false, vertical: true)
                        designConceptAction
                        if !ws.imageGenerating { designImageAction(compact: false) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Divider()
                    HStack {
                        Text("Image library").font(.headline)
                        Spacer()
                        Text("\(images.count) saved").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Choose an image to open its original file. Images are separate from interface concepts.")
                        .font(.caption).foregroundStyle(.secondary)
                    ScrollView { imageGallery(images, showType: true, page: $imagePage) }
                }
            } else {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Design concepts").font(.headline)
                        Spacer(minLength: 0)
                        Text("\(files.count) saved").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        designViewportPicker
                        if files.count > 1 { designCompareToggle }
                    }
                    Text("\(DesignPreview.viewportWidth(viewport)) CSS pixels · Scroll previews to see more.")
                        .font(.caption).foregroundStyle(.secondary)
                        .help("Comparing or viewing a concept keeps your selected design unchanged.")
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !generated.isEmpty || !references.isEmpty {
                            imageLibraryDisclosure(generated: generated, references: references)
                        }
                        if compare && files.count > 1, let active {
                            let alternatives = files.filter { $0.path != active.path }
                            let index = min(max(0, comparisonPage), alternatives.count - 1)
                            if alternatives.count > 1 {
                                HStack {
                                    Button("Previous") { comparisonPage = index - 1 }.disabled(index == 0)
                                    Spacer()
                                    Text("\(index + 1) of \(alternatives.count) alternatives").font(.caption.monospacedDigit())
                                    Spacer()
                                    Button("Next") { comparisonPage = index + 1 }.disabled(index == alternatives.count - 1)
                                }.buttonStyle(.bordered)
                            }
                            LazyVGrid(columns: designComparisonColumns, alignment: .leading, spacing: 16) {
                                ForEach([active, alternatives[index]]) { concept($0, comparing: true) }
                            }
                        } else if let active {
                            VStack(spacing: 18) {
                                concept(active, alternatives: files)
                                let alternatives = files.filter { $0.path != active.path }
                                if !alternatives.isEmpty {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("Other concepts").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                        ForEach(alternatives) { design in
                                            designRow(design)
                                            if design.path != alternatives.last?.path { Divider() }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: interfaceSpecification) {
                let artifact = interfaceSpecification
                guard designAssociations?.artifact != artifact else { return }
                let parsed = await Task.detached(priority: .userInitiated) {
                    DesignSelection.associations(in: artifact.text)
                }.value
                guard !Task.isCancelled, interfaceSpecification == artifact else { return }
                designAssociations = (artifact, parsed)
            }
    }

    /// Prepare a separate planning draft for an HTML visual concept without sending an inference request.
    private var designConceptAction: some View {
        let draftIsEmpty = ws.composerPresentation.isEmpty && ws.attachments.isEmpty
        let hasLibrary = ws.artifacts.contains { $0.isDesign || $0.isDesignLibraryImage }
        return Button(action: onExploreDesignConcept) {
            Label(hasLibrary ? "New concept" : "Explore a design concept", systemImage: "rectangle.on.rectangle")
        }.blueprintPrimaryAction().disabled(!draftIsEmpty)
            .help(draftIsEmpty ? "Prepare a Plan draft for a self-contained concept. Review before sending." :
                "Finish or clear the current draft to prepare a design concept.")
    }

    /// Keep standalone image creation beside concept creation; use an icon only in a narrow populated toolbar.
    private func designImageAction(compact: Bool) -> some View {
        Button { showImagePrompt = true } label: {
            if compact { Image(systemName: "photo.badge.plus") }
            else { Label("Generate image", systemImage: "photo.badge.plus") }
        }.buttonStyle(.bordered).disabled(ws.busy || !ws.canComposeRequest)
            .help("Generate a standalone image").accessibilityLabel("Generate image")
    }

    /// Use a clear segmented viewport control with a compact layout on narrow panels.
    private var designViewportPicker: some View {
        Picker("Viewport", selection: $viewport) {
            Label("Desktop", systemImage: "desktopcomputer").tag("Desktop")
            Label("Mobile", systemImage: "iphone").tag("Mobile")
        }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Design viewport")
    }

    /// Compare existing concepts without changing their selection in the specification.
    private var designCompareToggle: some View {
        Toggle(isOn: $compare) {
            if compactInspector { Text("Compare") }
            else { Label("Compare", systemImage: "rectangle.split.2x1") }
        }.toggleStyle(.button).fixedSize().accessibilityLabel("Compare concepts")
            .help("Compare the viewed concept with each alternative at the same viewport. Viewing preserves the selected design.")
    }

    /// Keep comparison cards within narrow inspector bounds and align canvas baselines across columns.
    private var designComparisonColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 16, alignment: .top), count: stackedComparison ? 1 : 2)
    }

    /// Initialize preview loading state before opening a new isolated browser view.
    private func openPreview(_ design: Artifact) {
        previewProject = ws.selected
        previewLoadState = .loading
        previewIdentity = UUID()
        fullDesign = design
    }

    /// Browse another concept independently of the selected interface specification design.
    private func viewDesign(_ path: String) {
        selectedDesign = path
        ws.selectedArtifact = path
        comparisonPage = 0
    }

    /// Apply a portable explicit selection and keep both concept actions disabled until the write finishes.
    private func selectDesign(_ design: Artifact, in file: Artifact, projectID: UUID?) async {
        guard selectingDesign == nil else { return }
        guard let projectID, ws.selected == projectID, !hasUnsavedInterfaceDraft,
              ws.artifacts.contains(where: { $0.path == design.path && $0.isDesign }) else {
            ws.report(BlueprintError(message: "The design or interface draft changed. Review the current design before choosing it."))
            return
        }
        selectingDesign = design.path
        defer { selectingDesign = nil }
        await ws.save(file, text: DesignSelection.selecting(design.path, label: designTitle(design), in: file.text))
    }

    /// Keep saved artwork accessible in one compact disclosure, with origin-specific sections.
    private func imageLibraryDisclosure(generated: [Artifact], references: [Artifact]) -> some View {
        DisclosureGroup("Image library (\(generated.count + references.count))") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose an image to open its original file.")
                    .font(.caption).foregroundStyle(.secondary)
                if !generated.isEmpty {
                    Text("Generated artwork").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    imageGallery(generated, showType: false, page: $generatedPage)
                }
                if !references.isEmpty {
                    Text("Reference and project images").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    imageGallery(references, showType: false, page: $referencePage)
                }
            }.padding(.top, 6)
        }
    }

    /// Display the available PNG artifacts using bounded native thumbnails.
    private func imageGallery(_ images: [Artifact], showType: Bool, page: Binding<Int>) -> some View {
        let pageSize = 12
        let currentPage = min(page.wrappedValue, max(0, (images.count - 1) / pageSize))
        let start = currentPage * pageSize
        let end = min(start + pageSize, images.count)
        return VStack(spacing: 8) {
            if images.count > pageSize {
                HStack {
                    Button("Previous") { page.wrappedValue = currentPage - 1 }.disabled(currentPage == 0)
                    Spacer()
                    Text("\(start + 1)–\(end) of \(images.count)").font(.caption)
                    Spacer()
                    Button("Next") { page.wrappedValue = currentPage + 1 }.disabled(end == images.count)
                }.buttonStyle(.bordered)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .top)], spacing: 8) {
                ForEach(images[start..<end]) { artifact in
                    if let root = ws.project?.root {
                        let url = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(artifact.path)
                        Button {
                            var components = URLComponents()
                            components.path = artifact.path
                            if let link = components.url { _ = ws.openArtifactLink(link) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                GeneratedArtworkThumbnail(url: url, revision: artifact.hash, root: root)
                                Text(artifact.designImageName).font(.caption.weight(.medium))
                                    .lineLimit(2).truncationMode(.middle)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(minHeight: 32, alignment: .topLeading)
                                if showType {
                                    Text(artifact.isGeneratedDesignImage ? "Generated artwork" : "Reference or project image")
                                        .font(.caption2).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.bottom, 4)
                        }.buttonStyle(.plain).accessibilityLabel("Open original image \(artifact.designImageName)")
                            .accessibilityHint(artifact.path)
                            .help("Open original: \(artifact.path)")
                    }
                }
            }
        }
    }

    /// Human-readable concept names, including when a design folder contains several previews.
    private func designTitle(_ design: Artifact) -> String {
        design.designTitle
    }

    /// Identify the current explicit choice without treating every exploratory reference as selected.
    private func isSelectedDesign(_ design: Artifact) -> Bool {
        if let associations = currentDesignAssociations { return associations.selectedPath == design.path }
        return DesignSelection.isSelected(design.path, in: interfaceSpecification.text)
    }

    /// Retain reference status for previously considered concepts.
    private func isReferencedDesign(_ design: Artifact) -> Bool {
        currentDesignAssociations?.referencedPaths.contains(design.path) == true
    }

    /// A previous project or specification revision must never supply design association labels.
    private var currentDesignAssociations: DesignSelection.Associations? {
        guard let designAssociations, designAssociations.artifact == interfaceSpecification else { return nil }
        return designAssociations.value
    }

    private var interfaceSpecification: Artifact {
        ws.artifacts.first { $0.path == ".blueprint/interface.md" } ?? Artifact(path: ".blueprint/interface.md", text: "# Interface\n", hash: nil)
    }

    /// Avoid writing a new design decision over a private, unfinished edit of the same specification file.
    private var hasUnsavedInterfaceDraft: Bool {
        let path = ".blueprint/interface.md"
        if edit, editorProject == ws.selected, let original, original.path == path {
            return draft != original.text
        }
        if let draft = ws.project?.specificationDraft, draft.original.path == path {
            return draft.text != draft.original.text
        }
        return false
    }

    /// A consistent status indicator for associated designs across the inspector.
    private var selectedDesignLabel: some View {
        Label("Selected", systemImage: "checkmark.circle.fill")
            .font(.callout.weight(.medium))
            .foregroundStyle(BlueprintForm.focus)
            .help("Current design choice in your interface specification")
    }

    private var referencedDesignLabel: some View {
        Label("Referenced", systemImage: "link")
            .font(.caption).foregroundStyle(.secondary)
            .help("Linked from your interface specification")
    }

    /// Offer direct viewing and full preview without changing the recorded design decision.
    private func designRow(_ design: Artifact) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                designThumbnail(design)
                VStack(alignment: .leading, spacing: 3) {
                    Text(designTitle(design)).font(.callout.weight(.medium))
                    Text(artifactName(design)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(design.path)
                }
                Spacer(minLength: 0)
                if isSelectedDesign(design) { selectedDesignLabel }
                else if isReferencedDesign(design) { referencedDesignLabel }
            }
            HStack(spacing: 8) {
                Button { viewDesign(design.path) } label: {
                    Label("View here", systemImage: "rectangle.inset.filled")
                }.accessibilityLabel("View \(designTitle(design)) here")
                Spacer(minLength: 0)
                Button { openPreview(design) } label: {
                    Label("Open preview", systemImage: "arrow.up.left.and.arrow.down.right")
                }.disabled(snapshotSaving).accessibilityLabel("Open \(designTitle(design)) preview")
            }.font(.caption).buttonStyle(.bordered)
        }.padding(.vertical, 4)
    }

    /// Display a saved viewport thumbnail when it exists, avoiding extra live web views in the library.
    private func designThumbnail(_ design: Artifact) -> some View {
        let snapshot = DesignPreview.snapshotPath(for: design.path, viewport: viewport)
        return Group {
            if let root = ws.project?.root, let artifact = ws.artifacts.first(where: { $0.path == snapshot }) {
                GeneratedArtworkThumbnail(url: URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(snapshot),
                                          revision: artifact.hash, root: root, height: 44)
                    .help("Last saved viewport snapshot. It may predate the current HTML.")
            } else {
                Image(systemName: "rectangle.on.rectangle").font(.system(size: 17, weight: .medium))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
                    .foregroundStyle(.secondary)
            }
        }.frame(width: 64, height: 44).accessibilityHidden(true)
    }

    /// Show the concept's association with the interface specification.
    private func concept(_ design: Artifact, alternatives: [Artifact] = [], comparing: Bool = false) -> some View {
        let projectID = ws.selected
        let file = interfaceSpecification
        let isSelected = isSelectedDesign(design)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if alternatives.count > 1 {
                    let options = DesignPickerOption.options(for: alternatives)
                    Picker("Viewing design", selection: Binding(get: { design.path }, set: { viewDesign($0) })) {
                        ForEach(options) { option in
                            Text(option.label).accessibilityLabel(option.label).tag(option.path)
                        }
                    }.labelsHidden().font(.headline)
                        .help(options.first { $0.path == design.path }?.label ?? designTitle(design))
                } else if comparing {
                    Text(designTitle(design)).font(.headline).lineLimit(1).truncationMode(.middle)
                        .help(designTitle(design))
                } else {
                    Text(designTitle(design)).font(.headline).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if isSelected { selectedDesignLabel }
                else if isReferencedDesign(design) { referencedDesignLabel }
            }
            Text(artifactName(design))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(design.path)
            HStack {
                Button { openPreview(design) } label: { Label("Open preview", systemImage: "arrow.up.left.and.arrow.down.right") }.buttonStyle(.bordered).disabled(snapshotSaving)
                    .accessibilityLabel("Open \(designTitle(design)) preview")
                Spacer()
                if !isSelected {
                    Button(selectingDesign == design.path ? "Selecting…" : "Use design") {
                        Task { await selectDesign(design, in: file, projectID: projectID) }
                    }.blueprintPrimaryAction().disabled(!ws.connected || hasUnsavedInterfaceDraft || selectingDesign != nil)
                        .accessibilityLabel("\(selectingDesign == design.path ? "Selecting" : "Use") \(designTitle(design)) design")
                        .help("Record this concept as the selected design in the interface specification.")
                }
            }
            ConceptCanvas(html: design.text, viewport: viewport)
                .frame(height: comparing && stackedComparison ? (viewport == "Mobile" ? 300 : 230) : (viewport == "Mobile" ? 360 : 300))
                .frame(maxWidth: viewport == "Mobile" ? 390 : .infinity)
                .frame(maxWidth: .infinity)
        }.padding(comparing ? 10 : 0)
            .background {
                if comparing {
                    RoundedRectangle(cornerRadius: BlueprintForm.radius)
                        .fill(Color.secondary.opacity(0.04))
                        .overlay { RoundedRectangle(cornerRadius: BlueprintForm.radius).strokeBorder(Color.secondary.opacity(0.14)) }
                }
            }
    }

    @ViewBuilder private var build: some View {
        let _ = BuildTimingTrace.mark(.inspectorBuildEvaluation)
        if let project = ws.project {
            GeometryReader { geometry in
                BuildInspector(project: project, onConfigure: { showRoutines = true }, onSessions: { showSessions = true },
                               onDiscussFinding: onDiscussFinding, onWorkbook: { showWorkbook = true }, scrollingConversationProject: $scrollingConversationProject,
                               feedProjection: $buildActivity, compactHeight: geometry.size.height < 620).id(project.id)
            }
        }
    }

}

/// Parse a document's heading list only when its contents change.
private struct DocumentOutline: View, Equatable {
    let text: String
    let compact: Bool
    let onJump: (Int) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text && lhs.compact == rhs.compact }

    @ViewBuilder var body: some View {
        let headings = MarkdownBlocks.parse(text).filter { $0.kind == "heading" }
        if !headings.isEmpty {
            Menu {
                Button("Top of document") { onJump(-1) }
                Divider()
                ForEach(headings) { heading in
                    let depth = heading.body.prefix { $0 == "#" }.count
                    let title = String(heading.body.dropFirst(depth)).trimmingCharacters(in: .whitespaces)
                    Button(String(repeating: "  ", count: max(0, depth - 1)) + title) { onJump(heading.id) }
                }
            } label: {
                if compact { Image(systemName: "list.bullet.indent") }
                else { Label("Outline", systemImage: "list.bullet.indent").fixedSize() }
            }.menuStyle(.borderlessButton).help("Document outline: jump to a section")
                .accessibilityLabel("Document outline")
        }
    }
}

/// Present a live design canvas with a clear loading, unavailable and retry state.
private struct ConceptCanvas: View {
    let html: String
    let viewport: String
    @State private var state: DesignPreview.LoadState = .loading
    @State private var identity = UUID()

    var body: some View {
        let generation = identity
        return DesignPreview(html: html, viewport: viewport, onLoadState: { value in
            guard identity == generation else { return }
            state = value
        }).equatable()
            .id(generation)
            .overlay {
                switch state {
                case .ready:
                    EmptyView()
                case .loading:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading preview…").font(.callout)
                    }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .allowsHitTesting(false)
                case .unavailable(let message):
                    VStack(spacing: 10) {
                        Image(systemName: "rectangle.slash")
                            .font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                        Text("Preview unavailable").font(.headline)
                        Text(message).font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Retry") { state = .loading; identity = UUID() }
                    }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(BlueprintForm.surface)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: BlueprintForm.radius))
            .overlay { RoundedRectangle(cornerRadius: BlueprintForm.radius).strokeBorder(BlueprintForm.border).allowsHitTesting(false) }
    }
}

/// Identify the captured history entry independently of subsequent project updates.
private struct HistoryReview: Identifiable {
    let projectID: UUID
    let change: ArtifactChange
    var id: UUID { change.id }
}

/// Display bounded before and current images without rereading project paths outside the helper.
private struct HistoryImageComparison: View {
    @Environment(Workspace.self) private var ws
    let review: HistoryReview

    private enum ImageState {
        case loading
        case image(CGImage)
        case unavailable(String)
    }

    @State private var before: ImageState = .loading
    @State private var current: ImageState = .loading
    @State private var currentHash: String?
    @State private var showingCurrent = false

    private var observedHash: String? {
        ws.artifacts.first { $0.path == review.change.before.path }?.hash
    }

    private var currentTitle: String {
        currentHash == review.change.afterHash ? "Recorded after revision" : "Current on disk"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                if geometry.size.width >= 560 {
                    HStack(alignment: .top, spacing: 12) {
                        pane(title: "Before", state: before)
                        pane(title: currentTitle, state: current)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Image version", selection: $showingCurrent) {
                            Text("Before").tag(false)
                            Text(currentTitle).tag(true)
                        }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Image version")
                        pane(title: showingCurrent ? currentTitle : "Before", state: showingCurrent ? current : before)
                    }
                }
            }.frame(minHeight: 220)
            if let currentHash, currentHash != review.change.afterHash {
                Label("The current image differs from the recorded after revision. Undo requires the recorded revision.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(BlueprintForm.warning)
            }
            Text("The current image is read when the comparison opens and when a changed revision is observed.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: observedHash) { await loadImages() }
    }

    /// Decode the prior snapshot and scoped current file off the interface thread.
    private func loadImages() async {
        before = .loading
        current = .loading
        currentHash = nil
        if review.change.before.hash == nil {
            before = .unavailable("The image did not exist before this change.")
        } else if let encoded = review.change.imageBefore {
            let decoded = await Task.detached(priority: .utility) {
                RasterImage.thumbnail(encodedPNG: encoded, maximumPixels: 1600)
            }.value
            guard !Task.isCancelled else { return }
            before = decoded.map(ImageState.image) ?? .unavailable("The saved before image could not be decoded.")
        } else {
            before = .unavailable("No before image was recorded.")
        }
        guard !Task.isCancelled else { return }
        do {
            guard let result = try await ws.readHistoryImage(projectID: review.projectID, changeID: review.change.id) else {
                if !Task.isCancelled { current = .unavailable("The image is missing on disk.") }
                return
            }
            let encoded = result.encoded
            let decoded = await Task.detached(priority: .utility) {
                RasterImage.thumbnail(encodedPNG: encoded, maximumPixels: 1600)
            }.value
            guard !Task.isCancelled, ws.selected == review.projectID,
                  ws.project?.artifactChanges?.last?.id == review.change.id else { return }
            currentHash = result.hash
            current = decoded.map(ImageState.image) ?? .unavailable("The current image could not be decoded.")
        } catch {
            if !Task.isCancelled { current = .unavailable(error.localizedDescription) }
        }
    }

    /// Keep each version clearly identified and fitted within its available region.
    private func pane(title: String, state: ImageState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Group {
                switch state {
                case .loading:
                    ProgressView().accessibilityLabel("Loading " + title.lowercased())
                case .image(let image):
                    Image(image, scale: 1, label: Text(title + " image"))
                        .resizable().scaledToFit()
                case .unavailable(let message):
                    ContentUnavailableView("Image unavailable", systemImage: "photo", description: Text(message))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(8).blueprintInputSurface()
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Present the complete currently discovered workbook and the last attributed general-build report.
private struct WorkbookOverview: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    private enum Page { case overview, review, recovery }
    @State private var page = Page.overview
    @State private var indexedPaths: Set<String>?
    @State private var followUpReview: Workspace.WorkbookFollowUpReview?

    var body: some View {
        switch page {
        case .overview:
            overview
        case .review:
            WorkbookOptimisationReview(onClose: { page = .overview })
        case .recovery:
            WorkbookRecoveryReview(onClose: { page = .overview })
        }
    }

    /// Switch between workbook pages within the same native sheet.
    @ViewBuilder private var overview: some View {
        let documents = ws.artifacts.filter(\.isMarkdown).sorted { $0.path < $1.path }
        let coverage = ws.project?.workbookCoverage
        let managed = documents.first { $0.path == WorkbookStatusDocument.path && WorkbookStatusDocument.isManaged($0.text) }
        let changed = Set(coverage?.changedPaths(in: ws.artifacts) ?? []).subtracting(managed.map { [$0.path] } ?? [])
        let reports = Dictionary(uniqueKeysWithValues: (coverage?.entries ?? []).map { ($0.path, $0) })
        let supportingPaths = (ws.artifacts.filter { !$0.isMarkdown }.map(\.path) + ws.supportingWorkbookFiles.map(\.path)).sorted()
        let index = documents.first { $0.path == ".blueprint/index.md" }
        let idealHeight: CGFloat = coverage != nil || ws.project?.workbookReview != nil || ws.project?.workbookApplication != nil
            ? 660 : min(620, 300 + CGFloat(min(documents.count, 8)) * 38)
        VStack(alignment: .leading, spacing: 12) {
            overviewHeader(documents: documents.count, supporting: supportingPaths.count)
            Toggle("Review automatically after successful builds", isOn: Binding(get: { ws.project?.automaticWorkbookReview == true },
                                                                                set: { ws.setAutomaticWorkbookReview($0) }))
                .toggleStyle(.checkbox).font(.callout)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    reviewStatus
                    if let reason = ws.workbookOptimisationBlockReason, !ws.canOptimiseWorkbook, !ws.optimisingWorkbook {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    }
                    coverageStatus(coverage, changed: changed)
                    if let coverage {
                        followUpList(coverage, documents: documents)
                    }
                    if !ws.artifactWarnings.isEmpty {
                        Label("Resolve unreadable files before a general build.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(BlueprintForm.warning)
                        Text(ws.artifactWarnings.joined(separator: "\n")).font(.caption)
                    }
                    if index == nil {
                        Label("No workbook index. Optimisation can prepare one when needed.", systemImage: "doc.text.magnifyingglass")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    if documents.isEmpty {
                        Text("No Markdown documents discovered.").font(.callout).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Workbook documents").font(.headline)
                        ForEach(documents.filter { reports[$0.path]?.needsFollowUp != true }) { document in
                            documentRow(document, report: reports[document.path], changed: changed.contains(document.path),
                                        managed: document.path == managed?.path,
                                        unindexed: index != nil && document.path != index?.path && document.path != managed?.path &&
                                            indexedPaths.map { !$0.contains(document.path) } == true)
                            Divider()
                        }
                        ForEach(changed.filter { path in !documents.contains(where: { $0.path == path }) }.sorted(), id: \.self) { path in
                            Label("Removed since handoff: \(path)", systemImage: "doc.badge.minus")
                                .font(.caption).foregroundStyle(BlueprintForm.warning).padding(.vertical, 8)
                        }
                        if !supportingPaths.isEmpty {
                            DisclosureGroup("Supporting files · \(supportingPaths.count)") {
                                ForEach(supportingPaths, id: \.self) { path in
                                    Text(String(path.dropFirst(".blueprint/".count))).font(.caption)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                                }
                            }.font(.callout).padding(.vertical, 8)
                        }
                    }
                    if ws.undoCount > 0 {
                        Divider()
                        ArtifactHistoryStorageControl()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 150)
            Divider()
            HStack {
                Button("Refresh") { Task { await ws.refresh(force: true) } }.disabled(!ws.connected)
                if ws.project?.artifactChanges?.last?.workbookBatchID != nil {
                    Button("Undo optimisation") { Task { await ws.revert() } }.disabled(!ws.canOptimiseWorkbook)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: min(600, max(460, workspaceContentWidth(fallback: 640) - 40)),
                            height: workbookSheetHeight(ideal: idealHeight))
            .sheet(item: $followUpReview) { review in
                VStack(alignment: .leading, spacing: 12) {
                    Text(review.isRetry ? "Review workbook retry" : "Review workbook follow-up").font(.headline)
                    ScrollView {
                        Text(review.brief).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("An idle queue waits for you to start it. An active queue can continue automatically.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Cancel", role: .cancel) { followUpReview = nil }.keyboardShortcut(.cancelAction)
                        Button("Add to queue") {
                            Task {
                                if await ws.queueWorkbookFollowUp(review) { followUpReview = nil }
                            }
                        }.disabled(ws.project?.workbookCoverage?.entries.first(where: { $0.path == review.scope.path })
                            .flatMap { ws.reviewWorkbookFollowUp($0) } != review)
                    }
                }.padding(20).frame(width: 460, height: 380)
            }
            .task(id: index?.hash) {
                indexedPaths = nil
                if let index {
                    let result = await Task.detached(priority: .utility) { WorkbookLinkAudit.targets(in: index.text, from: index.path) }.value
                    if !Task.isCancelled { indexedPaths = result }
                }
            }
    }

    /// Keep the primary action visible at every sheet width.
    private func overviewHeader(documents: Int, supporting: Int) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Workbook").font(.title2.bold())
                Text("\(documents) Markdown \(documents == 1 ? "document" : "documents") · \(supporting) supporting \(supporting == 1 ? "file" : "files")")
                    .foregroundStyle(.secondary).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if ws.optimisingWorkbook {
                ProgressView().controlSize(.small)
                Button("Stop review") { Task { await ws.interrupt(plan: true) } }
            } else {
                Button("Optimise workbook") { Task { await ws.optimiseWorkbook() } }
                    .blueprintPrimaryAction().disabled(!ws.canOptimiseWorkbook || !ws.canComposeRequest || !ws.artifactWarnings.isEmpty)
                    .help(ws.workbookOptimisationBlockReason ?? "Review the entire workbook and prepare proposed changes using included ChatGPT usage.")
            }
        }
    }

    /// Keep the pending review and recovery entry points distinct from general build coverage.
    @ViewBuilder private var reviewStatus: some View {
        if ws.optimisingWorkbook {
            Text(ws.workbookReviewProgress ?? "Preparing workbook review…").font(.caption).foregroundStyle(.secondary)
        } else if let journal = ws.project?.workbookApplication {
            HStack {
                Label("Interrupted optimisation · \(journal.changes.count) files", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(BlueprintForm.warning).font(.callout)
                Spacer()
                Button("Review recovery") { page = .recovery }
            }.padding(10).blueprintInputSurface()
        } else if let review = ws.project?.workbookReview {
            let stale = !review.matches(ws.artifacts, supportingFiles: ws.supportingWorkbookFiles) || !ws.artifactWarnings.isEmpty
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(review.changes.isEmpty ? "Workbook reviewed" : "\(review.changes.count) proposed \(review.changes.count == 1 ? "change" : "changes")").font(.callout.weight(.medium))
                    Text(stale ? "Workbook changed since review" : "\(review.issues.count) unresolved \(review.issues.count == 1 ? "issue" : "issues")")
                        .font(.caption).foregroundStyle(stale ? BlueprintForm.warning : .secondary)
                }
                Spacer()
                Button("View review") { page = .review }
            }.padding(10).blueprintInputSurface()
        } else if let notice = ws.workbookReviewNotice {
            Text(notice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Present status for the submitted inventory and distinguish the generated record from authored edits.
    @ViewBuilder private func coverageStatus(_ coverage: WorkbookCoverage?, changed: Set<String>) -> some View {
        if let coverage {
            Label("Last general build · \(coverage.reportedCount) of \(coverage.entries.count) reported", systemImage: "checklist")
                .font(.callout.weight(.medium))
            Text(coverage.outstandingCount == 0 ? "All reported documents are accounted for." : "\(coverage.outstandingCount) documents have follow-up items from this build.")
                .font(.callout).foregroundStyle(.secondary)
            if coverage.outstandingCriterionCount > 0 {
                Text("\(coverage.outstandingCriterionCount) acceptance checks are awaiting work or verification. See the individual items below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let issue = coverage.finalInventoryIssue {
                Label(issue, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
            Text("This is the last general-build report. Scoped fixes and later edits may need fresh verification.").font(.caption).foregroundStyle(.secondary)
            if !changed.isEmpty {
                DisclosureGroup("\(changed.count) documents changed since the recorded inventory") {
                    ForEach(changed.sorted(), id: \.self) { path in
                        Text(path).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("These edits may be intentional. A general build can refresh their coverage.").font(.caption).foregroundStyle(.secondary)
                }.font(.caption)
            }
            if coverage.terminal == "completed" {
                let current = ws.workbookStatusCurrent
                HStack {
                    Label(current ? "Portable coverage record is current" : "Portable coverage record needs an update",
                          systemImage: current ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                        .font(.caption).foregroundStyle(current ? BlueprintForm.success : BlueprintForm.warning)
                    Spacer()
                    if !current {
                        Button("Update coverage file") { Task { await ws.synchroniseWorkbookStatus() } }
                            .font(.caption).disabled(!ws.canSynchroniseWorkbookStatus)
                    }
                }
                if !current, let notice = ws.workbookStatusNotice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                }
            }
        } else {
            Text("Run a general specification build to record coverage across the workbook.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    /// Show outstanding evidence and the applicable review action.
    @ViewBuilder private func followUpList(_ coverage: WorkbookCoverage, documents: [Artifact]) -> some View {
        let rows = ws.workbookFollowUpRows(coverage)
        if !rows.isEmpty {
            let breakdown = Workspace.WorkbookFollowUpBreakdown(rows: rows)
            Divider()
            Text("Work to review").font(.headline)
            if coverage.terminal != nil {
                Text(breakdown.label).font(.callout.weight(.medium))
                Text(Workspace.WorkbookFollowUpBreakdown.overlapHelp)
                    .font(.caption).foregroundStyle(.secondary)
                if breakdown.manual > 0 {
                    Text(Workspace.WorkbookFollowUpBreakdown.manualHelp)
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Text("Review development work and outstanding evidence. The queue includes only the follow-ups you approve.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(rows) { row in
                let entry = row.entry
                let document = documents.first { $0.path == entry.path }
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        if let document {
                            Button(String(document.path.dropFirst(".blueprint/".count))) {
                                ws.selectedArtifact = document.path; ws.tab = "Specification"; dismiss()
                            }.buttonStyle(.link).font(.callout.weight(.medium))
                        } else {
                            Text(entry.path).font(.callout.weight(.medium))
                        }
                        Spacer(minLength: 8)
                        Text(entry.status?.title ?? "Awaiting report").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(entry.detail ?? "No specific result was recorded. Review current requirements and evidence.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    ForEach(entry.openCriteria) { criterion in
                        VStack(alignment: .leading, spacing: 3) {
                            let title = document.flatMap { WorkbookCoverage.criterionTitle(criterion.id, in: $0) }
                            Text([criterion.id, title, criterion.status.title].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption.weight(.semibold))
                            Text(criterion.evidence).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(row.prerequisites.labels, id: \.self) { label in
                        Text(label).font(.callout.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let attempts = row.attempts
                    ForEach(attempts) { attempt in
                        DisclosureGroup {
                            Text(attempt.report).font(.caption).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            HStack {
                                Text(attempt.label)
                                if let date = attempt.date { Text(date, format: .dateTime.month().day().hour().minute()) }
                            }.font(.caption)
                        }
                    }
                    if let state = ws.workbookFollowUpState(entry) {
                        Label(state, systemImage: "checklist").font(.caption).foregroundStyle(.secondary)
                    } else if attempts.first?.outcome != .complete, let action = row.prerequisites.reviewAction {
                        Button(attempts.isEmpty ? action : "Review retry…") {
                            followUpReview = ws.reviewWorkbookFollowUp(entry)
                        }
                        .buttonStyle(.bordered).disabled(!ws.canAcceptDevelopmentTask || coverage.turnID == nil)
                        .accessibilityLabel(attempts.isEmpty ? "Review workbook follow-up for \(entry.path)" : "Review workbook retry for \(entry.path)")
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).blueprintInputSurface()
            }
        }
    }

    /// Show discovered plans, index links and attributed delivery together, without reading document bodies in the list.
    private func documentRow(_ document: Artifact, report: WorkbookCoverage.Entry?, changed: Bool, managed: Bool, unindexed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Button(String(document.path.dropFirst(".blueprint/".count))) {
                    ws.selectedArtifact = document.path; ws.tab = "Specification"; dismiss()
                }.buttonStyle(.link).font(.callout.weight(.medium)).help(document.path)
                Spacer(minLength: 10)
                Text(managed ? "Managed coverage" : report?.status?.title ?? "Not reported")
                    .font(.caption).foregroundStyle(!managed && report?.status == .remaining ? BlueprintForm.warning : .secondary)
            }
            if !managed && (changed || unindexed) {
                HStack(spacing: 10) {
                    if changed { Label("Changed since handoff", systemImage: "arrow.triangle.2.circlepath") }
                    if unindexed { Label("No direct index link", systemImage: "link.badge.plus") }
                }.font(.caption).foregroundStyle(.secondary)
            }
            if !managed, let detail = report?.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            if !managed, let criteria = report?.criteria, !criteria.isEmpty {
                DisclosureGroup("Acceptance criteria · \(criteria.count)") {
                    ForEach(criteria) { criterion in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(criterion.id) · \(criterion.status.title)").font(.caption.weight(.medium))
                                .foregroundStyle([WorkbookCoverage.Status.remaining, .review].contains(criterion.status) ? BlueprintForm.warning : .secondary)
                            Text(criterion.evidence).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.font(.caption)
            }
        }.padding(.vertical, 8)
    }
}

/// Present full before/after text and explicit additions, replacements and removals before application.
private struct WorkbookOptimisationReview: View {
    @Environment(Workspace.self) private var ws
    let onClose: () -> Void
    @State private var selectedPath: String?
    @State private var applying = false
    @State private var showIssues = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review workbook changes").font(.title2.bold())
            if let review = ws.project?.workbookReview {
                let stale = !review.matches(ws.artifacts, supportingFiles: ws.supportingWorkbookFiles) || !ws.artifactWarnings.isEmpty
                if review.summary.count > 350 {
                    ScrollView {
                        Text(review.summary).font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 82)
                } else {
                    Text(review.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if !review.issues.isEmpty {
                    DisclosureGroup("\(review.issues.count) unresolved \(review.issues.count == 1 ? "issue" : "issues")", isExpanded: $showIssues) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(review.issues.indices, id: \.self) { index in
                                    Text(review.issues[index]).font(.caption)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }.frame(height: min(96, CGFloat(review.issues.count) * 36))
                    }.foregroundStyle(BlueprintForm.warning)
                }
                if stale {
                    Label("The workbook changed since this review. Run optimisation again before applying.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(BlueprintForm.warning)
                }
                if let change = review.changes.first(where: { $0.path == selectedPath }) ?? review.changes.first {
                    changeSelector(review.changes, selected: change.path)
                    Text(change.reason).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    changePreview(change, stale: stale)
                } else {
                    ContentUnavailableView("No changes proposed", systemImage: "checkmark.seal", description: Text("The existing workbook was preserved."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if applying { ProgressView().controlSize(.small) }
                HStack {
                    Button("Discard review") { ws.dismissWorkbookReview(review.id); onClose() }.disabled(ws.busy)
                    Spacer()
                    Button("Close") { onClose() }.keyboardShortcut(.cancelAction).disabled(applying)
                    if !review.changes.isEmpty {
                        let removals = review.changes.filter { $0.text == nil }.count
                        Button(applying ? "Applying…" : "Apply \(review.changes.count) \(review.changes.count == 1 ? "change" : "changes")" +
                               (removals == 0 ? "" : " · \(removals) \(removals == 1 ? "removal" : "removals")")) {
                            applying = true
                            Task {
                                let applied = await ws.applyWorkbookReview(review.id)
                                applying = false
                                if applied { onClose() }
                            }
                        }.blueprintPrimaryAction().disabled(applying || stale || !ws.canOptimiseWorkbook)
                    }
                }
            } else {
                ContentUnavailableView("Review unavailable", systemImage: "doc.questionmark")
                HStack { Spacer(); Button("Done") { onClose() }.keyboardShortcut(.cancelAction).disabled(applying) }
            }
        }.padding(20).frame(width: min(780, max(500, workspaceContentWidth(fallback: 820) - 40)),
                            height: workbookSheetHeight(ideal: 620)).interactiveDismissDisabled(applying)
    }

    /// Expose every proposed creation, update and removal without hiding the file list in a menu.
    private func changeSelector(_ changes: [WorkbookReviewProposal.Change], selected: String) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(changes) { item in
                    let active = item.path == selected
                    Button { selectedPath = item.path } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(item.action, systemImage: item.text == nil ? "doc.badge.minus" : item.expectedHash == nil ? "doc.badge.plus" : "pencil")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(item.text == nil ? BlueprintForm.warning : BlueprintForm.secondaryText)
                            Text(String(item.path.dropFirst(".blueprint/".count))).font(.callout.weight(.medium))
                                .lineLimit(1).truncationMode(.middle)
                        }.padding(9).frame(minWidth: 125, maxWidth: 220, alignment: .leading)
                            .background(active ? BlueprintForm.accent.opacity(0.10) : Color.secondary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
                            .overlay(RoundedRectangle(cornerRadius: BlueprintForm.radius)
                                .strokeBorder(active ? BlueprintForm.accent : Color.secondary.opacity(0.25)))
                    }.buttonStyle(.plain).accessibilityLabel("\(item.action) \(item.path)").accessibilityAddTraits(active ? .isSelected : [])
                        .help(item.path)
                }
            }.padding(.vertical, 3)
        }.accessibilityLabel("Proposed workbook files")
    }

    /// Use full-width exact text for additions and removals, and comparison for replacements.
    @ViewBuilder private func changePreview(_ change: WorkbookReviewProposal.Change, stale: Bool) -> some View {
        let current = ws.artifacts.first { $0.path == change.path }
        if change.text == nil {
            VStack(alignment: .leading, spacing: 7) {
                Label("Document to remove", systemImage: "doc.badge.minus").font(.headline).foregroundStyle(BlueprintForm.warning)
                if let current {
                    BlueprintReadOnlyText(text: current.text, label: "Document to remove").blueprintInputSurface()
                } else {
                    ContentUnavailableView("File already absent", systemImage: "doc.questionmark")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if change.expectedHash == nil, current == nil, let text = change.text {
            VStack(alignment: .leading, spacing: 7) {
                Label("New document", systemImage: "doc.badge.plus").font(.headline)
                BlueprintReadOnlyText(text: text, label: "Proposed new document").blueprintInputSurface()
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ArtifactComparisonView(leftTitle: stale ? "Current on disk" : "Before", leftText: current?.text,
                                   rightTitle: "Proposed", rightText: change.text)
        }
    }
}

/// Keep interrupted application originals accessible while the user reviews actual disk state.
private struct WorkbookRecoveryReview: View {
    @Environment(Workspace.self) private var ws
    let onClose: () -> Void
    @State private var selection: UUID?
    @State private var confirmConflicts = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recover workbook changes").font(.title2.bold())
            Text("Inspect the saved originals and current files. Recovery records changes that match the reviewed after-state and preserves current files.")
                .font(.callout).foregroundStyle(.secondary)
            if let journal = ws.project?.workbookApplication {
                let states = journal.states(in: ws.artifacts)
                let conflicts = states.values.contains(.conflict)
                if let change = journal.changes.first(where: { $0.id == selection }) ?? journal.changes.first {
                    Picker("File", selection: Binding(get: { change.id }, set: { selection = $0 })) {
                        ForEach(journal.changes) { entry in
                            Text("\(states[entry.id]?.rawValue.capitalized ?? "Unknown") · \(entry.before.path)").tag(entry.id)
                        }
                    }
                    ArtifactComparisonView(leftTitle: "Saved original", leftText: change.before.hash == nil ? nil : change.before.text,
                                           rightTitle: "Current on disk", rightText: ws.artifacts.first { $0.path == change.before.path }?.text)
                }
                HStack {
                    Button("Refresh") { Task { await ws.refresh(force: true) } }
                    Spacer()
                    Button("Close") { onClose() }.keyboardShortcut(.cancelAction)
                    Button(conflicts ? "Keep current files and recover…" : "Recover history") {
                        if conflicts { confirmConflicts = true }
                        else { Task { if await ws.recoverWorkbookApplication(journal.id) { onClose() } } }
                    }.blueprintPrimaryAction().disabled(ws.busy || !ws.artifactWarnings.isEmpty)
                }
                .confirmationDialog("Keep externally changed files?", isPresented: $confirmConflicts) {
                    Button("Keep current files and recover") {
                        Task { if await ws.recoverWorkbookApplication(journal.id, acceptingConflicts: true) { onClose() } }
                    }
                    Button("Cancel", role: .cancel) { }
                } message: { Text("The saved originals remain in History. Recovery leaves current files untouched.") }
            } else {
                ContentUnavailableView("Recovery complete", systemImage: "checkmark.circle")
                HStack { Spacer(); Button("Done") { onClose() }.keyboardShortcut(.cancelAction) }
            }
        }.padding(20).frame(width: min(760, max(500, workspaceContentWidth(fallback: 800) - 40)), height: workbookSheetHeight(ideal: 580))
    }
}

/// Expose private undo payload size and a deliberate older-history cleanup action.
private struct ArtifactHistoryStorageControl: View {
    @Environment(Workspace.self) private var ws
    @State private var showHistory = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Saved file changes").font(.callout.weight(.medium))
                Text("\(ws.undoCount) \(ws.undoCount == 1 ? "revision" : "revisions") · approximately " + ByteCountFormatter.string(fromByteCount: Int64(ws.artifactHistoryPayloadBytes), countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Manage history…") { showHistory = true }.disabled(ws.undoCount <= 1 || ws.busy || ws.project?.workbookApplication != nil)
        }.sheet(isPresented: $showHistory) {
            ArtifactHistoryRetentionView().environment(ws).blueprintBlockingDialog("artifact-history-retention")
        }
    }
}

/// Confirm the exact removal count and reclaimed payload while retaining whole optimisation groups.
private struct ArtifactHistoryRetentionView: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    @State private var keepLatest = 20
    @State private var pending: ArtifactHistoryRetentionReview?
    @State private var applying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Manage saved file history").font(.title2.bold())
            Text(ws.project?.name ?? "Current project").font(.callout.weight(.medium)).foregroundStyle(.secondary)
            Text("Choose how much recent file-change history to retain. The newest complete optimisation group is preserved.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            LabeledContent("Retained text and image payload") {
                Text(ByteCountFormatter.string(fromByteCount: Int64(ws.artifactHistoryPayloadBytes), countStyle: .file)).monospacedDigit()
            }
            Picker("Keep recent revisions", selection: $keepLatest) {
                Text("Latest change or group").tag(1)
                ForEach([20, 50, 100], id: \.self) { Text("\($0) revisions").tag($0) }
            }.pickerStyle(.menu)
            if let plan = ws.artifactHistoryRetentionReview(keepLatest: keepLatest) {
                LabeledContent("Keep") { Text("\(plan.keptCount) revisions").monospacedDigit() }
                LabeledContent("Discard") { Text("\(plan.removeIDs.count) revisions").monospacedDigit() }
                LabeledContent("Estimated payload reduction") {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(plan.payloadBytes), countStyle: .file)).monospacedDigit()
                }
                Text("Discarded revisions can no longer be compared or undone locally. Project files, saved conversations and Codex session records stay available.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(applying)
                    Button("Review removal…") { pending = plan }.blueprintPrimaryAction()
                        .disabled(plan.removeIDs.isEmpty || ws.busy || applying)
                }
            }
            if applying { ProgressView().controlSize(.small) }
        }.padding(20).frame(width: 460).interactiveDismissDisabled(applying)
            .alert("Discard older file history?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { review in
                Button("Cancel", role: .cancel) { pending = nil }
                Button("Discard \(review.removeIDs.count) revisions", role: .destructive) {
                    applying = true
                    Task {
                        if await ws.applyArtifactHistoryRetention(review) { dismiss() }
                        applying = false; pending = nil
                    }
                }
            } message: { review in
                Text("Remove approximately \(ByteCountFormatter.string(fromByteCount: Int64(review.payloadBytes), countStyle: .file)) of older local undo payloads. Keep \(review.keptCount) recent revisions. This history removal is permanent. Project files remain available.")
            }
    }
}

/// Compare full text in side-by-side panes or a single keyboard-accessible compact reading area.
private struct ArtifactComparisonView: View {
    let leftTitle: String
    let leftText: String?
    let rightTitle: String
    let rightText: String?
    @State private var showingRight = false

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width >= 560 {
                HSplitView {
                    comparisonPane(title: leftTitle, text: leftText)
                        .padding(.trailing, 6).frame(minWidth: 260)
                    comparisonPane(title: rightTitle, text: rightText)
                        .padding(.leading, 6).frame(minWidth: 260)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Comparison version", selection: $showingRight) {
                        Text(leftTitle).tag(false)
                        Text(rightTitle).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Comparison version")
                    comparisonPane(title: showingRight ? rightTitle : leftTitle,
                                   text: showingRight ? rightText : leftText)
                }
            }
        }.frame(minHeight: 180)
    }

    private func comparisonPane(title: String, text: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let text {
                    BlueprintCopyButton(title: "Copy " + title.lowercased(), text: text, iconOnly: true)
                        .buttonStyle(.borderless)
                }
            }
            if let text {
                BlueprintReadOnlyText(text: text, label: title + " contents")
                    .blueprintInputSurface()
            } else {
                ContentUnavailableView("File absent", systemImage: "doc", description: Text("There is no file on this side of the comparison."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Display selectable exact text with native, noncontiguous layout for long documents.
struct BlueprintReadOnlyText: NSViewRepresentable {
    let text: String
    let label: String
    var fontSize: CGFloat = NSFont.systemFontSize

    /// Retain the delivered revision so unrelated publications keep native scroll and selection state.
    final class Coordinator {
        var displayedText: String?
    }

    /// Keep native content state for the lifetime of this text pane.
    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Configure a native text view that lays out visible content without measuring the entire document.
    func makeNSView(context: Context) -> NSScrollView {
        let frame = NSRect(x: 0, y: 0, width: 390, height: 300)
        let scroll = NSScrollView(frame: frame)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = NSTextView(frame: frame)
        editor.isEditable = false
        editor.isSelectable = true
        editor.isRichText = false
        editor.drawsBackground = false
        editor.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        editor.textColor = .textColor
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.layoutManager?.allowsNonContiguousLayout = true
        editor.textContainer?.containerSize = NSSize(width: frame.width, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = editor
        updateNSView(scroll, context: context)
        return scroll
    }

    /// Preserve selection and scrolling across unrelated state updates; refresh only a changed revision.
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.setAccessibilityLabel(label)
        guard context.coordinator.displayedText != text else { return }
        context.coordinator.displayedText = text
        editor.string = text
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
}


/// Keep the root approval request pending until an unrelated inspector sheet is dismissed.
private struct InspectorDialog: ViewModifier {
    @Environment(Workspace.self) var ws
    let name: String
    @State private var instance = UUID()

    private var id: String { name + "-" + instance.uuidString }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            if ws.pendingApprovalCount > 0 {
                Divider()
                PendingApprovalNotice()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
            }
        }
        .onAppear { ws.setBlockingDialog(id, presented: true) }
        .onDisappear { ws.setBlockingDialog(id, presented: false) }
    }
}

extension View {
    /// Register a native inspector sheet and surface any approval deferred behind it.
    func blueprintBlockingDialog(_ name: String) -> some View {
        modifier(InspectorDialog(name: name))
    }
}

/// Decode only the thumbnail required by the gallery and keep full-size artwork off the interface thread.
private struct GeneratedArtworkThumbnail: View {
    let url: URL
    let revision: String?
    let root: String
    var height: CGFloat = 120
    @State private var bitmap: CGImage?
    @State private var loading = true
    private static let decodingQueue = DispatchQueue(label: "blueprint.gallery-thumbnails", qos: .utility)

    var body: some View {
        Group {
            if let bitmap {
                Image(decorative: bitmap, scale: 2).resizable().scaledToFit()
            } else if loading {
                ProgressView().controlSize(.small)
            } else if height < 60 {
                Image(systemName: "photo").foregroundStyle(.secondary).accessibilityLabel("Image unavailable")
            } else {
                Label("Image unavailable", systemImage: "photo").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity).frame(height: height)
            .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .task(id: revision) {
                loading = true
                bitmap = nil
                let image: CGImage? = await withCheckedContinuation { continuation in
                    Self.decodingQueue.async {
                        let thumbnail = autoreleasepool { RasterImage.thumbnail(url, maximumPixels: 320, root: root) }
                        continuation.resume(returning: thumbnail)
                    }
                }
                guard !Task.isCancelled else { return }
                bitmap = image
                loading = false
            }
            .onDisappear { bitmap = nil; loading = true }
    }
}

/// Edit a project's reusable improvement prompts and run a selected routine on demand.
struct ImprovementRoutinesView: View {
    @Environment(Workspace.self) var ws
    @Environment(\.dismiss) var dismiss
    @State var routines: [ImprovementRoutine]
    @State private var selection: UUID?
    @State private var routineSection = "Policy"
    @State private var importPrompt = false
    @State private var importingPrompt = false
    @State private var importFailure: String?
    @State private var saveFailure: String?
    @State private var routineProjectID: UUID?
    @State private var initialized = false
    @State private var generator: TeamGeneratorRequest?
    @State private var promptEditor: PromptEditorRequest?
    @State private var customDurationText: [UUID: String] = [:]
    private let durationPresets = [0, 15, 30, 60, 120]

    private struct TeamGeneratorRequest: Identifiable {
        let id = UUID()
        let routineID: UUID?
        let profile: TeamProfile
        let width: CGFloat
    }

    private struct PromptEditorRequest: Identifiable {
        let id = UUID()
        let routineID: UUID
        let name: String
        let text: String
    }

    private var valid: Bool { routines.allSatisfy(\.valid) }
    private var selectedRoutine: ImprovementRoutine? { routines.first { $0.id == selection } }

    /// Summarize the actual configured execution policy for both list and footer.
    private func executionSummary(_ routine: ImprovementRoutine) -> String {
        let mode = routine.automatic ? "Automatic" : "Manual"
        let count = min(5, max(1, routine.passes))
        let passes = "\(count) \(count == 1 ? "pass" : "passes")"
        let minutes = routine.minimumWorkingMinutes ?? 0
        let minimum = minutes < 0 ? "Invalid minimum" : minutes == 0 ? "No minimum" : "\(minutes)-minute minimum across the run"
        return "\(mode) · \(passes) · \(minimum)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Improvement routines").font(.title2.bold())
                Spacer()
                Button { openTeamGenerator(routineID: nil, profile: TeamProfile()) } label: {
                    Label("New team prompt…", systemImage: "person.3")
                }
            }
            Text("Configure reusable improvement prompts and choose when they run.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if routines.isEmpty {
                emptyRoutineEditor
            } else {
                populatedRoutineEditor
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                if let routine = selectedRoutine, routine.valid {
                    Text(executionSummary(routine)).font(.callout.weight(.medium))
                    Text("Save & run selected keeps all routine edits and starts development. Turns use included allowance and may change project files.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    routineAllowanceSummary
                }
                if !valid {
                    Text("Complete the routines marked “Needs attention”.").font(.caption).foregroundStyle(BlueprintForm.warning)
                }
                if let reason = ws.developmentStartBlockReason(scoped: true) {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
                if let saveFailure {
                    Text(saveFailure).font(.caption).foregroundStyle(BlueprintForm.warning)
                }
                HStack {
                    Button("Save & run selected") {
                        guard let routine = selectedRoutine, saveRoutineEdits() else { return }
                        let project = routineProjectID
                        dismiss()
                        Task {
                            guard ws.selected == project else {
                                ws.report(BlueprintError(message: "The routine was saved, but the project changed before it could run. Open the original project to run it."))
                                return
                            }
                            await ws.runRoutine(routine)
                        }
                    }.buttonStyle(.bordered).tint(BlueprintForm.focus)
                        .disabled(!valid || selection == nil || !ws.canStartDevelopmentFromUI(scoped: true) || importingPrompt)
                        .help(ws.developmentStartBlockReason(scoped: true) ?? "Save all edits and start the selected routine.")
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Save") { if saveRoutineEdits() { dismiss() } }.blueprintPrimaryAction().disabled(!valid || ws.busy || importingPrompt)
                        .keyboardShortcut("s", modifiers: .command)
                        .help("Save routine settings (⌘S)")
                }.padding(.top, 4)
            }
        }.padding(22)
            .frame(minWidth: 690, idealWidth: routines.isEmpty ? 690 : 850,
                   minHeight: routines.isEmpty ? nil : 520, idealHeight: routines.isEmpty ? nil : 730)
            .onAppear {
                guard !initialized else { return }
                initialized = true
                routineProjectID = ws.selected
                selection = routines.first?.id
            }
            .sheet(item: $generator) { request in
                TeamPromptView(profile: request.profile, width: request.width,
                               routineName: routines.first { $0.id == request.routineID }?.name) { profile in
                    if let index = routines.firstIndex(where: { $0.id == request.routineID }) {
                        routines[index].teamProfile = profile
                        routines[index].prompt = profile.prompt
                    } else {
                        let routine = ImprovementRoutine(name: "Custom improvement team", prompt: profile.prompt, automatic: false, passes: 1, teamProfile: profile)
                        routines.append(routine); selection = routine.id
                    }
                    routineSection = "Instructions"
                }.blueprintBlockingDialog("team-prompt").environment(ws)
            }
            .sheet(item: $promptEditor) { request in
                FullPromptEditor(name: request.name, text: request.text) { text in
                    if let index = routines.firstIndex(where: { $0.id == request.routineID }) { routines[index].prompt = text }
                }.blueprintBlockingDialog("full-routine-prompt").environment(ws)
            }
            .fileImporter(isPresented: $importPrompt, allowedContentTypes: [.plainText, UTType(filenameExtension: "md") ?? .plainText]) { result in
                importingPrompt = true
                Task {
                    defer { importingPrompt = false }
                    do {
                        let url = try result.get()
                        let text = try await Task.detached(priority: .utility) {
                            let scoped = url.startAccessingSecurityScopedResource()
                            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                            return try String(contentsOf: url, encoding: .utf8)
                        }.value
                        let routine = ImprovementRoutine(name: url.deletingPathExtension().lastPathComponent, prompt: text, automatic: false, passes: 1)
                        guard routine.valid else { throw BlueprintError(message: "This prompt file is empty. Choose a file containing instructions.") }
                        routines.append(routine); selection = routine.id; routineSection = "Instructions"
                    } catch let error as CocoaError where error.code == .userCancelled {
                        // Closing the file picker leaves the existing routine list intact.
                    } catch { importFailure = "Import failed: " + error.localizedDescription }
                }
            }
    }

    /// Offer creation actions directly when the project has no routine drafts.
    private var emptyRoutineEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No routines yet").font(.headline)
            HStack {
                Button("Add default", action: addDefaultRoutine)
                    .help("Add the bundled product improvement routine")
                Button("Add blank routine", action: addBlankRoutine)
                importRoutineButton
            }.buttonStyle(.bordered)
            importRoutineError
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Keep the existing list and detail layout for projects with routines.
    private var populatedRoutineEditor: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(routines == (ws.project?.routines ?? []) ? "Saved routines" : "Routine drafts").font(.headline)
                    Spacer()
                    Text("\(routines.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }.padding(.horizontal, 8)
                List(selection: $selection) {
                    ForEach(routines) { routine in
                        routineListRow(routine).tag(routine.id)
                    }
                }
                HStack(spacing: 8) {
                    Button(action: addBlankRoutine) { Image(systemName: "plus") }.help("Add routine").accessibilityLabel("Add routine")
                    Button {
                        if let selection {
                            routines.removeAll { $0.id == selection }
                            customDurationText.removeValue(forKey: selection)
                            self.selection = routines.first?.id
                        }
                    } label: { Image(systemName: "minus") }.help("Remove routine").accessibilityLabel("Remove routine").disabled(selection == nil)
                    importRoutineButton
                    Spacer()
                    if !routines.contains(where: { $0.id == ImprovementRoutine.standard.id }) {
                        Button("Add default", action: addDefaultRoutine).help("Add the bundled product improvement routine")
                    }
                }.buttonStyle(.borderless).padding(.horizontal, 6)
                importRoutineError
            }.frame(minWidth: 200, idealWidth: 220)
            if let index = routines.firstIndex(where: { $0.id == selection }) {
                VStack(alignment: .leading, spacing: 13) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Routine name").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        TextField("Routine name", text: $routines[index].name, prompt: Text("Name your routine"))
                            .blueprintField().accessibilityLabel("Routine name")
                        if routines[index].name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Enter a routine name.").font(.caption).foregroundStyle(BlueprintForm.warning)
                        }
                    }
                    Picker("Routine section", selection: $routineSection) {
                        Text("Execution policy").tag("Policy")
                        Text("Instructions").tag("Instructions")
                    }.pickerStyle(.segmented).labelsHidden()
                    if routineSection == "Policy" {
                        ScrollView { routinePolicy(index: index).padding(.trailing, 3) }
                            .scrollIndicators(.visible)
                    } else {
                        routineInstructions(index: index)
                    }
                }.padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 3).frame(minWidth: 390)
            } else {
                ContentUnavailableView("Choose a routine", systemImage: "text.badge.plus", description: Text("Choose a saved routine, create a team prompt, or add the default improvement routine."))
                    .frame(minWidth: 390)
            }
        }.frame(minHeight: 270)
    }

    /// Create a blank draft and open its instructions for editing.
    private func addBlankRoutine() {
        let routine = ImprovementRoutine(name: "New routine", prompt: "", automatic: false, passes: 1)
        routines.append(routine)
        selection = routine.id
        routineSection = "Instructions"
    }

    /// Add the bundled policy once and show its execution settings.
    private func addDefaultRoutine() {
        let standard = ImprovementRoutine.standard
        guard !routines.contains(where: { $0.id == standard.id }) else { return }
        routines.append(standard)
        selection = standard.id
        routineSection = "Policy"
    }

    /// Open the same prompt importer from either editor layout.
    private var importRoutineButton: some View {
        Button(importingPrompt ? "Importing…" : "Import…") {
            importFailure = nil
            importPrompt = true
        }.help("Import a Markdown or text prompt").disabled(importingPrompt)
    }

    /// Display importer failures alongside the routine creation actions.
    @ViewBuilder private var importRoutineError: some View {
        if let importFailure {
            Label(importFailure, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Keep run mode and time controls visible in a dedicated scrolling policy section.
    private func routinePolicy(index: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("When to run").font(.headline)
                Picker("Run routine", selection: $routines[index].automatic) {
                    Label("Manual", systemImage: "hand.tap").tag(false)
                    Label("After a build", systemImage: "arrow.clockwise").tag(true)
                }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Execution mode")
                Text(routines[index].automatic ? "Runs after a successful build or confirmed incremental specification result, in addition to manual runs." : "Runs only when you explicitly start this routine.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Passes per run").font(.callout.weight(.medium))
                    Text("Each pass can request implementation work.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                let passes = min(5, max(1, routines[index].passes))
                Stepper("\(passes)", value: Binding(get: { min(5, max(1, routines[index].passes)) }, set: { routines[index].passes = $0 }), in: 1...5)
                    .fixedSize().accessibilityLabel("Passes per run")
                    .accessibilityValue("\(passes)")
            }
            Divider()
            minimumDuration(index: index)
        }.padding(12)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    /// Give the actual prompt a full-height editing surface with its team and expansion actions.
    private func routineInstructions(index: Int) -> some View {
        let routine = routines[index]
        let differs = routine.teamProfile.map { routine.prompt != $0.prompt } ?? false
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    promptEditor = PromptEditorRequest(routineID: routine.id, name: routine.name, text: routine.prompt)
                } label: {
                    Label("Expand prompt", systemImage: "arrow.up.left.and.arrow.down.right")
                }.help("Edit the full routine prompt").accessibilityLabel("Edit full routine prompt")
                Spacer(minLength: 4)
                Button(routine.teamProfile == nil ? "Generate prompt…" : routine.isBundledMission ? "Customize team…" :
                    differs ? "Replace from team…" : "Edit team priorities…") {
                    openTeamGenerator(routineID: routine.id, profile: routine.teamProfile ?? TeamProfile())
                }.help("Generate or replace this routine's prompt from specialist priorities")
            }.font(.callout)
            if let profile = routine.teamProfile {
                VStack(alignment: .leading, spacing: 4) {
                    Label("\(profile.active.count) disciplines · Up to \(profile.agentLimit) specialists", systemImage: "person.2")
                    if profile.workflow == .continuousSwarm {
                        Label("Continuous swarm", systemImage: "arrow.triangle.branch")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            BlueprintEditor(text: $routines[index].prompt, placeholder: "Describe what this routine should do…", font: .system(.body, design: .monospaced))
                .frame(minHeight: 110, maxHeight: .infinity)
                .accessibilityLabel("Routine prompt")
            if routine.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Enter instructions for this routine.").font(.caption).foregroundStyle(BlueprintForm.warning)
            }
            if routine.isBundledMission {
                Label("Bundled product improvement mission. Customizing the team generates a replacement prompt for your review.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if differs {
                Label("Saved prompt differs from the current team template. Generating again replaces it.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Choose the initial native sheet width from its presenting workspace so wide review is reachable.
    private func openTeamGenerator(routineID: UUID?, profile: TeamProfile) {
        let availableWidth = workspaceContentWidth(fallback: 630)
        let width = availableWidth >= 950 ? min(1030, availableWidth - 40) : 630
        generator = TeamGeneratorRequest(routineID: routineID, profile: profile, width: width)
    }

    /// Surface reported allowance before starting an optional improvement run.
    @ViewBuilder private var routineAllowanceSummary: some View {
        if let allowance = ws.allowance, ws.connected, ws.allowanceError == nil {
            let usage = allowance.windows.map { "\($0.name): \($0.usedPercent)% used" }.joined(separator: " · ")
            let status = allowance.permitted ? "Available at last check" : "Unavailable at last check"
            Label(status + (usage.isEmpty ? "" : " · " + usage) + ". Rechecked before each turn.",
                  systemImage: allowance.permitted ? "checkmark.circle" : "exclamationmark.circle")
                .font(.caption).foregroundStyle(allowance.permitted ? Color.secondary : BlueprintForm.warning)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Label("Included allowance is checked before each turn.", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Present routine identity and execution policy in one selectable, readable row.
    private func routineListRow(_ routine: ImprovementRoutine) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: routine.automatic ? "arrow.clockwise" : "hand.tap")
                .foregroundStyle(.secondary).frame(width: 20).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(routine.name.isEmpty ? "New routine" : routine.name).font(.callout.weight(.medium))
                    .lineLimit(2).help(routine.name)
                Text(executionSummary(routine)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let profile = routine.teamProfile {
                    Label("Up to \(profile.agentLimit) specialists", systemImage: "person.2")
                        .font(.caption).foregroundStyle(.secondary)
                    if profile.workflow == .continuousSwarm {
                        Label("Continuous swarm", systemImage: "arrow.triangle.branch")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !routine.valid {
                    Label("Needs attention", systemImage: "exclamationmark.triangle")
                        .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.warning)
                }
            }
        }.padding(.vertical, 5)
    }

    /// Commit the entire edited routine list only to the project that opened this sheet.
    private func saveRoutineEdits() -> Bool {
        saveFailure = nil
        guard routineProjectID != nil, ws.selected == routineProjectID, !ws.busy, valid else {
            saveFailure = "Unable to save these edits. Review the current project and try again."
            return false
        }
        guard ws.saveRoutines(routines) else {
            saveFailure = "These edits could not be applied. Your routine drafts are still here."
            return false
        }
        return true
    }

    /// Edit a long raw prompt in a larger, independent draft before applying it to this routine.
    private struct FullPromptEditor: View {
        @Environment(\.dismiss) private var dismiss
        let name: String
        @State var text: String
        @FocusState private var focused: Bool
        let onUse: (String) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Edit routine prompt").font(.title2.bold())
                Text(name).font(.callout).foregroundStyle(.secondary)
                BlueprintEditor(text: $text, placeholder: "Describe what this routine should do…", font: .system(.body, design: .monospaced), focus: $focused)
                    .accessibilityLabel("Full routine prompt")
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Apply to routine") { onUse(text); dismiss() }.blueprintPrimaryAction()
                }
            }.padding(20).frame(minWidth: 620, idealWidth: 760, minHeight: 460, idealHeight: 600)
                .onAppear { focused = true }
        }
    }

    /// Configure an optional minimum across the entire routine invocation.
    private func minimumDuration(index: Int) -> some View {
        let routine = routines[index]
        let minutes = routine.minimumWorkingMinutes ?? 0
        let custom = customDurationText[routine.id] != nil || !durationPresets.contains(minutes)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                Text("Minimum working time").font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Picker("Minimum working time", selection: Binding(get: { custom ? -1 : minutes }, set: { value in
                    if value == -1 {
                        if minutes <= 0 { routines[index].minimumWorkingMinutes = 45 }
                        customDurationText[routine.id] = String(routines[index].minimumWorkingMinutes ?? 45)
                    } else {
                        customDurationText.removeValue(forKey: routine.id)
                        routines[index].minimumWorkingMinutes = value == 0 ? nil : value
                    }
                })) {
                    Text("No minimum").tag(0)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("2 hours").tag(120)
                    Text("Custom…").tag(-1)
                }.labelsHidden().accessibilityLabel("Minimum working time").fixedSize()
            }
            if custom {
                HStack(spacing: 8) {
                    Text("Custom minutes").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    TextField("Minutes", text: Binding(get: { customDurationText[routine.id] ?? String(minutes) }, set: { value in
                        customDurationText[routine.id] = value
                        let parsed = Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
                        routines[index].minimumWorkingMinutes = parsed.map { $0 > 0 ? $0 : -1 } ?? -1
                    })).blueprintField().monospacedDigit().frame(width: 90).accessibilityLabel("Custom minimum minutes")
                    Text("min").font(.caption).foregroundStyle(.secondary)
                }
                if minutes <= 0 {
                    Text("Enter a positive whole number of minutes.").font(.caption).foregroundStyle(BlueprintForm.warning)
                }
            }
            Text(minutes == 0 && !custom
                 ? "Runs the configured passes. Choose a duration to keep working across additional turns."
                 : "Counts observed active turn time across passes. Additional turns continue towards the minimum when the passes finish early and the run can proceed.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .help("Allowance, connection and a successful turn are required to continue. Working time does not measure product progress.")
        }
    }
}

/// Read-only project history for independently initiated local Codex sessions.
struct SavedSessionsView: View {
    @Environment(Workspace.self) var ws
    @Environment(\.dismiss) var dismiss
    @State private var chosen: String?
    @State private var refreshingList = false
    @State private var loadingHistory = false
    @State private var hasLoaded = false
    @State private var listingError: String?
    @State private var historyError: String?
    @State private var filterText = ""
    @FocusState private var filterFocused: Bool
    @State private var lastListRefresh: Date?
    @State private var lastHistoryRefresh: Date?
    @State private var lastInspectedUpdate: Date?
    @State private var lastInspectedStatus: String?
    @State private var listingToken: UUID?
    @State private var inspectionToken: UUID?
    @State private var historyPage = 0
    private var selectedSession: SavedSession? { ws.savedSessions.first { $0.id == chosen } }
    private var sheetWidth: CGFloat { min(880, max(620, workspaceContentWidth(fallback: 660) - 40)) }

    /// Filter the loaded saved listing locally without requesting extra history or starting a turn.
    private var displayedSessions: [SavedSession] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ws.savedSessions }
        return ws.savedSessions.filter { session in
            [session.name, session.source, session.reportedStatus].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Saved Codex sessions").font(.title2.bold())
                Spacer()
                if refreshingList || loadingHistory { ProgressView().controlSize(.small).accessibilityLabel("Refreshing saved history") }
                Button("Refresh history") { Task { await refresh(forceHistory: true) } }.disabled(refreshingList || loadingHistory || !ws.connected)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Read-only activity from independent Codex sessions for this project and ChatGPT account. Refresh fetches the latest available turn.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !ws.connected, !ws.savedSessions.isEmpty {
                Label("Connection unavailable. Showing the last loaded session listing.", systemImage: "wifi.slash")
                    .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.warning)
            } else if let listingError {
                Label(ws.savedSessions.isEmpty ? "Session listing unavailable" : "Showing previous session listing; refresh failed", systemImage: "exclamationmark.triangle")
                    .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.warning)
                Text(listingError).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            } else if let lastListRefresh {
                Text("Listing checked " + lastListRefresh.formatted(date: .omitted, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            } else if !ws.savedSessions.isEmpty {
                Text("Showing the previous listing while refreshing.").font(.caption).foregroundStyle(.secondary)
            }
            HSplitView {
                if ws.savedSessions.isEmpty {
                    emptySessionListing.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                            TextField("Filter sessions", text: $filterText).textFieldStyle(.plain)
                                .focused($filterFocused).accessibilityLabel("Filter saved sessions")
                            if !filterText.isEmpty {
                                Button { filterText = ""; filterFocused = true } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).accessibilityLabel("Clear session filter")
                            }
                        }.padding(.horizontal, 9).frame(minHeight: BlueprintForm.controlHeight)
                            .blueprintInputSurface(focused: filterFocused)
                        HStack(spacing: 4) {
                            Text("\(displayedSessions.count) of \(ws.savedSessions.count) loaded")
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            Spacer(minLength: 0)
                        }
                        if displayedSessions.isEmpty {
                            ContentUnavailableView("No matches", systemImage: "magnifyingglass", description: Text("Try another name, source or status."))
                        } else {
                            List(selection: $chosen) {
                                ForEach(displayedSessions) { session in
                                    sessionListRow(session).tag(session.id)
                                }
                            }.frame(maxHeight: .infinity)
                        }
                    }.frame(minWidth: 190, idealWidth: 250, maxWidth: 280, maxHeight: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading) {
                        if let session = selectedSession {
                            Text(session.name).font(.headline).lineLimit(2).help(session.name)
                            Text("\(session.source) · Reported thread status: \(session.reportedStatus)")
                                .font(.caption).foregroundStyle(.secondary)
                            if let date = session.updatedAt {
                                Text("Last update: \(date.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Update time not reported").font(.caption).foregroundStyle(.secondary)
                            }
                            Divider()
                            if !displayedSessions.contains(where: { $0.id == session.id }) {
                                Label("The selected session is outside the current filter.", systemImage: "line.3.horizontal.decrease.circle")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if let historyError {
                                Label(ws.savedSessionEvents.isEmpty ? "Stored activity unavailable" : "Showing last loaded activity; refresh failed", systemImage: "exclamationmark.triangle")
                                    .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.warning)
                                Text(historyError).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            } else if let lastHistoryRefresh {
                                HStack(spacing: 4) {
                                    Text(ws.savedSessionStatus.isEmpty ? "Stored status unavailable" : ws.savedSessionStatus)
                                        .font(.callout.weight(.medium))
                                    Spacer(minLength: 0)
                                    Text("Checked " + lastHistoryRefresh.formatted(date: .omitted, time: .shortened))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            let pageSize = ConversationWindow.capacity
                            let events = ws.savedSessionEvents
                            let lastPage = max(0, (events.count - 1) / pageSize)
                            let page = min(historyPage, lastPage)
                            let start = page * pageSize
                            let end = min(start + pageSize, events.count)
                            if events.count > pageSize {
                                HStack {
                                    Button("Previous") { historyPage = page - 1 }.disabled(page == 0)
                                    Spacer()
                                    Text("\(start + 1)–\(end) of \(events.count)").font(.caption)
                                    Spacer()
                                    Button("Next") { historyPage = page + 1 }.disabled(end == events.count)
                                    Button("Latest") { historyPage = lastPage }.disabled(page == lastPage)
                                        .help("Go to the newest page of stored activity")
                                }
                            }
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 12) {
                                    ForEach(start..<end, id: \.self) { index in
                                        SavedSessionActivity(raw: events[index]).equatable().id(events[index])
                                        Divider()
                                    }
                                    if ws.savedSessionEvents.isEmpty && historyError == nil {
                                        if loadingHistory || refreshingList {
                                            ProgressView("Loading stored activity…").frame(maxWidth: .infinity).padding(.vertical, 18)
                                        } else if listingError != nil {
                                            Text("Refresh history to load the selected session.").font(.callout).foregroundStyle(.secondary)
                                        } else if lastHistoryRefresh != nil {
                                            if ws.savedSessionStatus == "No stored turns" {
                                                ContentUnavailableView("No stored turns", systemImage: "doc.text.magnifyingglass", description: Text("This session has no turns in the available saved history."))
                                            } else {
                                                ContentUnavailableView("No displayable activity", systemImage: "doc.text.magnifyingglass", description: Text("No activity was returned for the latest stored turn. Some history may be unavailable."))
                                            }
                                        }
                                    }
                                }
                            }.id("\(session.id)-\(page)")
                        } else {
                            ContentUnavailableView("Select a session", systemImage: "clock.arrow.circlepath", description: Text("Read its latest saved activity."))
                        }
                    }.padding(12).frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(minHeight: 320, maxHeight: .infinity, alignment: .topLeading)
        }.padding(20).frame(width: sheetWidth).frame(minHeight: 480, maxHeight: .infinity, alignment: .topLeading)
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .onDisappear {
            listingToken = nil; inspectionToken = nil
            ws.releaseSavedSessionHistory()
        }
        .onChange(of: ws.savedSessionContextRevision) { _, _ in
            historyPage = 0
            resetHistoryContext()
            Task { await refresh() }
        }
        .onChange(of: chosen) { _, id in
            historyPage = 0
            inspectionToken = nil
            loadingHistory = false
            historyError = nil
            lastHistoryRefresh = nil; lastInspectedUpdate = nil; lastInspectedStatus = nil
            ws.savedSessionEvents = []; ws.savedSessionStatus = id == nil ? "" : "Loading…"
            if let id, !refreshingList { Task { await inspect(id) } }
        }
    }

    /// Use the full history viewer for loading and empty states before there is a selection to inspect.
    @ViewBuilder private var emptySessionListing: some View {
        if !ws.connected {
            ContentUnavailableView("Connection unavailable", systemImage: "wifi.slash", description: Text("Reconnect to ChatGPT to load saved sessions."))
        } else if !hasLoaded && refreshingList {
            ProgressView("Finding sessions…")
        } else if !hasLoaded {
            ContentUnavailableView("Waiting to refresh", systemImage: "clock", description: Text("Saved history will refresh when the project is ready."))
        } else if listingError != nil {
            ContentUnavailableView("Sessions unavailable", systemImage: "exclamationmark.triangle", description: Text("Try refreshing to load the saved sessions."))
        } else {
            ContentUnavailableView("No other sessions", systemImage: "clock.badge.questionmark", description: Text("Independent Codex sessions for this project will appear here."))
        }
    }

    /// Present saved source, reported state and recency together without implying live monitoring.
    private func sessionListRow(_ session: SavedSession) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(session.name).font(.callout.weight(.medium)).lineLimit(2).help(session.name)
            Text(session.source).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            VStack(alignment: .leading, spacing: 3) {
                Label(session.reportedStatus, systemImage: session.reportedStatus == "System error" ? "exclamationmark.circle" : "clock")
                    .foregroundStyle(.secondary)
                if let date = session.updatedAt { Text(date.formatted(date: .abbreviated, time: .shortened)).help("Last reported update") }
                else { Text("No update time") }
            }.font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 5)
    }

    /// Clear view-local results when the workspace invalidates the selected history context.
    private func resetHistoryContext() {
        listingToken = nil; inspectionToken = nil
        refreshingList = false; loadingHistory = false; hasLoaded = false
        listingError = nil; historyError = nil
        lastListRefresh = nil; lastHistoryRefresh = nil; lastInspectedUpdate = nil; lastInspectedStatus = nil
        chosen = nil
        filterText = ""
    }

    /// Refresh project-scoped listings, then the selected session's stored latest turn.
    private func refresh(forceHistory: Bool = false) async {
        guard ws.connected, !refreshingList && !loadingHistory else { return }
        let context = ws.savedSessionContextRevision
        let token = UUID()
        listingToken = token
        refreshingList = true
        let success = await ws.loadSavedSessions()
        guard context == ws.savedSessionContextRevision, listingToken == token else { return }
        listingToken = nil
        refreshingList = false
        guard success else {
            if let error = ws.savedSessionError {
                listingError = error
                hasLoaded = true
            }
            return
        }
        listingError = nil
        hasLoaded = true
        lastListRefresh = Date()
        if let chosen {
            if let session = ws.savedSessions.first(where: { $0.id == chosen }) {
                if forceHistory || shouldRefreshHistory(session) { await inspect(chosen) }
            } else {
                self.chosen = nil
            }
        }
    }

    /// Avoid rereading large, unchanged inactive histories on each four-second listing refresh.
    /// Missing metadata, active status and errors still refresh normally; even a settled record is rechecked periodically.
    private func shouldRefreshHistory(_ session: SavedSession) -> Bool {
        guard historyError == nil, let checked = lastHistoryRefresh, let updated = session.updatedAt,
              updated == lastInspectedUpdate, session.reportedStatus == lastInspectedStatus,
              ["Idle", "Not loaded", "System error"].contains(session.reportedStatus) else { return true }
        return Date().timeIntervalSince(checked) >= 60
    }

    /// Retain the selected session's visible activity when a background history read fails.
    private func inspect(_ id: String) async {
        guard ws.connected, chosen == id, !refreshingList else { return }
        let context = ws.savedSessionContextRevision
        let token = UUID()
        inspectionToken = token
        loadingHistory = true
        let success = await ws.inspectSavedSession(id)
        guard context == ws.savedSessionContextRevision, inspectionToken == token, chosen == id else { return }
        inspectionToken = nil
        if success {
            historyError = nil
            lastHistoryRefresh = Date()
            lastInspectedUpdate = selectedSession?.updatedAt
            lastInspectedStatus = selectedSession?.reportedStatus
        } else if let error = ws.savedSessionError {
            historyError = error
        }
        loadingHistory = false
    }
}

/// Keep saved command details selectable without forcing long output into the history layout.
private struct SavedSessionActivity: View, Equatable {
    let raw: String

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.raw == rhs.raw }

    var body: some View {
        let activity = BuildActivity(raw)
        let failed = activity.result == "failed" || activity.result == "errored"
        let content = activity.message ? ActivityText.agentNarrative(raw) : raw
        let preview = failed ? String(content.suffix(40_000)) : String(content.prefix(40_000))
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 7) {
                if activity.message {
                    MarkdownView(text: preview, lazyBlocks: true, typography: .compact).equatable()
                        .padding(.vertical, 6)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Text(preview).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: true).padding(8)
                    }.defaultScrollAnchor(failed ? .bottomLeading : .topLeading)
                        .frame(height: min(176, max(44, CGFloat(preview.components(separatedBy: "\n").count) * 16 + 16)))
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
                if preview.count < content.count {
                    Text(failed ? "Showing the last 40,000 characters. Copy details for all recorded text." : "Showing the first 40,000 characters. Copy details for all recorded text.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                BlueprintCopyButton(title: "Copy details", text: raw).font(.caption).buttonStyle(.borderless)
            }.frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: activity.icon).foregroundStyle(activity.message ? BlueprintForm.focus : Color.secondary)
                    .frame(width: 22, height: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(activity.message ? (try? AttributedString(markdown: activity.title)) ?? AttributedString(activity.title) : AttributedString(activity.title))
                        .font(.callout.weight(.medium)).lineLimit(2)
                    if let detail = activity.detail {
                        Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if let failure = activity.failureDetail, failure != activity.detail {
                        Text(failure).font(.caption).foregroundStyle(.primary).lineLimit(3)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let result = activity.result {
                    Text(result == "inprogress" ? "In progress" : result.capitalized)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(failed ? BlueprintForm.failure : result == "completed" ? BlueprintForm.success : Color.secondary)
                }
            }
        }.environment(\.openURL, OpenURLAction { _ in .discarded })
    }
}

/// A compact development status row with exact token counters available on demand.
struct BuildTokenUsage: View {
    let usage: ThreadTokenUsage
    @State private var showDetails = false

    var body: some View {
        Button { showDetails.toggle() } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title
                    Spacer(minLength: 4)
                    HStack(spacing: 8) { metrics }
                    disclosure
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        title
                        Spacer(minLength: 4)
                        disclosure
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { metrics }
                        VStack(alignment: .leading, spacing: 4) { metrics }
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(BlueprintForm.secondaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Development session token usage")
        .accessibilityValue("Input \(usage.input.formatted()), output \(usage.output.formatted()), last request input \(usage.context.formatted())")
        .help("Show exact development session token counts")
        .popover(isPresented: $showDetails) {
            TokenUsageSummary(title: "Development session tokens", usage: usage)
                .padding(14)
                .frame(width: 300, alignment: .leading)
        }
    }

    /// Keep the icon and title together when the counters move to their own line.
    private var title: some View {
        HStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .foregroundStyle(BlueprintForm.focus)
                .accessibilityHidden(true)
            Text("Tokens").fontWeight(.medium)
        }.fixedSize()
    }

    /// Share metric order and formatting across both label layouts.
    @ViewBuilder private var metrics: some View {
        metric("In", usage.input)
        metric("Out", usage.output)
        metric("Context", usage.context)
    }

    /// Mark the action that opens the exact token counts.
    private var disclosure: some View {
        Image(systemName: "chevron.down")
            .font(.caption2)
            .accessibilityHidden(true)
    }

    /// Keep the frequently changing counts compact and visually aligned.
    private func metric(_ label: String, _ value: Int) -> some View {
        HStack(spacing: 3) {
            Text(label)
            Text(value.formatted(.number.notation(.compactName)))
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .monospacedDigit()
        }.fixedSize()
    }
}

/// Server-reported usage totals for settings and detailed build statistics.
struct TokenUsageSummary: View {
    let title: String
    let usage: ThreadTokenUsage?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.medium))
            if let usage {
                Text("Input \(usage.input.formatted()) · Cached \(usage.cachedInput.formatted())")
                Text("Uncached \(usage.uncachedInput.formatted()) · Output \(usage.output.formatted()) · Reasoning \(usage.reasoning.formatted())")
                Text("Last request input \(usage.context.formatted())" + (usage.contextWindow.map { " / \($0.formatted())" } ?? ""))
            } else {
                Text("No usage reported yet")
            }
        }.font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsView: View {
    @Environment(Workspace.self) var ws
    @AppStorage("codexPath") var codexPath = ""
    @AppStorage("appearance") var appearance = "System"
    @State private var showExecutable = false
    @State private var confirmRestore = false
    @State private var pendingRetention: Int?
    private var loadingInstructions: Bool { ws.loadingProjects || ws.reloadingInstructions }

    var body: some View {
        VStack(spacing: 0) {
            settingsTabs
            if ws.pendingApprovalCount > 0 {
                Divider()
                HStack(spacing: 12) {
                    Label("\(ws.pendingApprovalCount) pending build \(ws.pendingApprovalCount == 1 ? "request" : "requests"). Return to the workspace to respond.", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Return to workspace") { returnToWorkspace() }.fixedSize()
                }.padding(.horizontal, 20).padding(.vertical, 10)
                    .onAppear { AccessibilityNotification.Announcement("Build needs your input. Return to the workspace to respond.").post() }
            }
            Divider()
            runningAppDetails
        }
        .frame(minWidth: 580, idealWidth: 620, minHeight: 500, idealHeight: 640)
    }

    /// Keep settings organized in the existing native preference tabs.
    private var settingsTabs: some View {
        TabView {
            Form {
                Section("Connection") {
                    if let persistenceError = ws.projectPersistenceError {
                        WorkspaceNotice(message: persistenceError, announcesChanges: false, retryAction: ws.checkpointPrivateState)
                    } else if let error = ws.error {
                        WorkspaceNotice(message: error, announcesChanges: false, onDismiss: { ws.error = nil })
                    }
                    connectionDetails
                }
                Section("Included usage") { allowanceDetails }
                Section("Development inference") {
                    Picker("Development model", selection: Binding(get: { ws.developmentModel }, set: {
                        ws.developmentModel = $0
                        if !ws.developmentReasoningOptions.contains(ws.developmentReasoning) { ws.developmentReasoning = "" }
                    })) {
                        Text("Automatic").tag("")
                        ForEach(ws.models) { model in Text(model.name).tag(model.id) }
                    }
                    Picker("Development reasoning", selection: Binding(get: { ws.developmentReasoning }, set: { ws.developmentReasoning = $0 })) {
                        Text("Automatic").tag("")
                        ForEach(ws.developmentReasoningOptions, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Development context budget", selection: Binding(get: { ws.inferenceBudget }, set: { ws.inferenceBudget = $0 })) {
                        ForEach(InferenceBudget.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text("Efficient compacts development earlier and limits retained tool output. Changes apply to new development sessions. Automatic uses the managed model and medium reasoning where available.")
                        .font(.caption).foregroundStyle(.secondary)
                }.disabled(ws.busy || !ws.connected)
                Section("Model token usage") {
                    TokenUsageSummary(title: "Latest planning session", usage: ws.planningUsage)
                    TokenUsageSummary(title: "Latest development session", usage: ws.developmentUsage)
                    Text("Server-reported thread totals include cached input. Last request input is the latest observed context size. These counters are separate from included allowance.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Advanced connection settings") {
                    DisclosureGroup(isExpanded: $showExecutable) {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("", text: $codexPath, prompt: Text("Use automatic discovery").foregroundStyle(.secondary))
                                .blueprintField()
                                .accessibilityLabel("Codex executable")
                                .disabled(ws.busy)
                            Text("Optional path. Changes take effect the next time you reconnect.")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Use automatic discovery") { codexPath = "" }
                                .disabled(ws.busy || codexPath.isEmpty)
                        }.padding(.top, 4)
                    } label: {
                        HStack {
                            Text("Codex executable")
                            Spacer(minLength: 8)
                            Text(codexPath.isEmpty ? "Automatic discovery" : "Custom path")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.formStyle(.grouped)
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
            Form {
                Section("Project development approvals") {
                    if let project = ws.project {
                        Label(project.name, systemImage: "folder")
                            .font(.headline)
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Automatically approve command execution", isOn: Binding(
                                get: { ws.project?.developmentApprovals?.allowCommands == true },
                                set: { value in
                                    var approvals = ws.project?.developmentApprovals ?? DevelopmentApprovals()
                                    approvals.allowCommands = value
                                    ws.setDevelopmentApprovals(approvals, projectID: project.id)
                                }))
                                .disabled(ws.busy)
                            Text("Allows commands that request approval during development, including commands requesting execution outside the sandbox.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Automatically allow Computer Use", isOn: Binding(
                                get: { ws.project?.developmentApprovals?.allowComputerUse == true },
                                set: { value in
                                    var approvals = ws.project?.developmentApprovals ?? DevelopmentApprovals()
                                    approvals.allowComputerUse = value
                                    ws.setDevelopmentApprovals(approvals, projectID: project.id)
                                }))
                                .disabled(ws.busy)
                            Text("Allows the development agent to view and interact with any requested application for this project, overriding remembered app choices.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Changes save for this project. File changes and separate permission requests still require review.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Open a project to configure its development approvals.").foregroundStyle(.secondary)
                    }
                }
                Section("Remembered Computer Use choices") {
                    if ws.computerUseDecisions.isEmpty {
                        Text("No saved application choices.").foregroundStyle(.secondary)
                    }
                    ForEach(ws.computerUseDecisions.keys.sorted(), id: \.self) { app in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(app)
                                Text(ws.computerUseDecisions[app] == "accept" ? "Allowed" : "Declined")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Forget") { ws.forgetComputerUseDecision(for: app) }
                                .accessibilityLabel("Forget Computer Use choice for " + app)
                        }
                    }
                    Text("Saved choices apply to future development requests for the named application.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
                .tabItem { Label("Approvals", systemImage: "hand.raised") }
            Form {
                Section("New project location") {
                    LabeledContent("Default project folder") {
                        Text(ws.ideaProjectParent).lineLimit(1).truncationMode(.middle).help(ws.ideaProjectParent)
                    }
                    Button("Choose project location…") { ws.setIdeaProjectParent() }.disabled(ws.busy)
                    Text("This is a suggested parent folder. Review each project's exact destination before creation.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Build activity retention") {
                    Picker("Keep the latest records per project", selection: Binding(
                        get: { ws.buildLogRetention },
                        set: requestRetention
                    )) {
                        ForEach(BuildHistory.retentionLimits, id: \.self) { limit in
                            Text(limit.formatted()).tag(limit)
                        }
                    }
                    Text("Older activity records are removed automatically. Build summaries and Codex conversation context are preserved. Lowering the limit can remove existing older records.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Project file history") {
                    if let project = ws.project, !project.isIdea {
                        Text(project.name).font(.caption).foregroundStyle(.secondary)
                        ArtifactHistoryStorageControl()
                    } else {
                        Text("Open a project to manage its saved file changes.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.formStyle(.grouped)
                .alert("Reduce build activity retention?", isPresented: Binding(
                    get: { pendingRetention != nil }, set: { if !$0 { pendingRetention = nil } }
                ), presenting: pendingRetention) { limit in
                    Button("Keep current limit", role: .cancel) { pendingRetention = nil }
                    Button("Apply lower limit", role: .destructive) {
                        ws.setBuildLogRetention(limit)
                        pendingRetention = nil
                    }
                } message: { limit in
                    let impact = retentionImpact(limit)
                    Text("Keeping only the latest \(limit.formatted()) records per project removes \(impact.events.formatted()) older local activity \(impact.events == 1 ? "record" : "records") across \(impact.projects) \(impact.projects == 1 ? "project" : "projects"). This permanently removes those records from Blueprint’s local build history. Build summaries and Codex conversation context are preserved.")
                }
                .tabItem { Label("Storage", systemImage: "internaldrive") }
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Appearance").font(.title2.weight(.semibold))
                    Text("Match your Mac’s appearance or choose a theme for Blueprint.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 14) {
                    ForEach(["System", "Light", "Dark"], id: \.self) { theme in
                        appearanceChoice(theme)
                    }
                }
                Label(appearance == "System" ? "Follows your Mac’s appearance settings." : "Your selected appearance applies to the workspace and settings windows.",
                      systemImage: appearance == "System" ? "desktopcomputer" : "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }.padding(24).frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }
            VStack(alignment: .leading, spacing: 14) {
                Text("Creative partner instructions").font(.title2.weight(.semibold))
                Text("These instructions guide planning conversations. Edits save automatically in your private settings.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                BlueprintEditor(text: Binding(get: { ws.instructions }, set: { text in
                    guard !loadingInstructions else { return }
                    ws.instructions = text
                }), placeholder: "Describe how Blueprint should collaborate with you…")
                    .frame(minHeight: 240, maxHeight: .infinity).accessibilityLabel("Creative partner instructions")
                    .disabled(loadingInstructions)
                if loadingInstructions {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Loading saved instructions…").font(.caption).foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine)
                } else if ws.instructionSaveStatus == .saving {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Saving instructions…").font(.caption).foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine)
                } else if let failure = ws.instructionError {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(BlueprintForm.failure)
                        .fixedSize(horizontal: false, vertical: true)
                    if ws.instructionLoadFailed {
                        Text("Retry loading to recover your saved instructions, or edit the displayed text to save a replacement.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Retry loading") { Task { await ws.retryInstructionLoad() } }
                    } else {
                        Button("Retry save") { ws.checkpointPrivateState() }
                    }
                } else if ws.instructionSaveStatus == .saved {
                    Label("Instructions saved", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(BlueprintForm.success)
                } else {
                    Label("Instructions loaded", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    BlueprintCopyButton(title: ws.instructionLoadFailed ? "Copy displayed instructions" : "Copy instructions", text: ws.instructions)
                        .disabled(loadingInstructions)
                    Spacer()
                    Button("Restore defaults…") { confirmRestore = true }
                        .disabled(loadingInstructions || (!ws.instructionLoadFailed && ws.instructions == Planning.instructions))
                }
            }
            .padding(20).frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .tabItem { Label("Creative partner", systemImage: "text.bubble") }
        }
        .alert("Restore default instructions?", isPresented: $confirmRestore) {
            Button("Cancel", role: .cancel) {}
            Button("Restore defaults", role: .destructive) {
                guard !loadingInstructions else { return }
                ws.instructions = Planning.instructions
            }.disabled(loadingInstructions)
        } message: {
            Text(ws.instructionLoadFailed
                 ? "The saved instructions could not be read. Restoring defaults will write a replacement. Retry loading first if you need to recover the existing instructions."
                 : "Your custom instructions will be replaced. Copy them first if you want to keep them.")
        }
    }

    /// Bring the main workspace and its pending approval forward without making Settings a blocking dialog.
    private func returnToWorkspace() {
        let workspaceWindow = NSApp.windows.first { $0.identifier?.rawValue == "main" }
            ?? NSApp.windows.first { $0.title == "Blueprint" && $0.sheetParent == nil }
        NSApp.windows.first { $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" }?.close()
        workspaceWindow?.makeKeyAndOrderFront(nil)
    }

    /// Count existing local history records that a lower retention setting would discard.
    private func retentionImpact(_ limit: Int) -> (projects: Int, events: Int) {
        BuildActivityRetentionImpact(eventCounts: ws.activityRecordCounts, limit: limit).counts
    }

    /// Ask for confirmation only when a change would remove existing records.
    private func requestRetention(_ limit: Int) {
        if limit < ws.buildLogRetention && retentionImpact(limit).events > 0 {
            pendingRetention = limit
        } else {
            ws.setBuildLogRetention(limit)
        }
    }

    /// Identify the exact running application bundle so local installations can be distinguished.
    private var runningAppDetails: some View {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown"
        let buildDate = bundle.object(forInfoDictionaryKey: "BlueprintBuildDate") as? String
        let location = bundle.bundleURL.path
        let identity = "Blueprint \(version) (build \(build))"
        let details = [identity, buildDate.map { "Built \($0)" }, location].compactMap { $0 }.joined(separator: "\n")
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(identity).font(.caption.weight(.medium))
                if let buildDate {
                    Text("Built \(buildDate)").font(.caption2).foregroundStyle(.secondary)
                }
                Text(location).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(location).textSelection(.enabled)
            }
            Spacer(minLength: 6)
            BlueprintCopyButton(title: "Copy version and location", text: details, iconOnly: true)
                .font(.caption)
        }.padding(.horizontal, 20).padding(.vertical, 10)
    }

    /// Show a small neutral workspace palette sample before applying the theme.
    private func appearanceChoice(_ theme: String) -> some View {
        let selected = appearance == theme
        return Button { appearance = theme } label: {
            VStack(spacing: 10) {
                if theme == "System" {
                    HStack(spacing: 0) {
                        appearanceSample(dark: false)
                        appearanceSample(dark: true)
                    }
                } else {
                    appearanceSample(dark: theme == "Dark")
                }
                HStack(spacing: 5) {
                    Text(theme).font(.callout.weight(.medium))
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(BlueprintForm.focus) }
                }
            }.padding(10).frame(maxWidth: .infinity)
                .background(selected ? BlueprintForm.focus.opacity(0.08) : Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? BlueprintForm.focus : BlueprintForm.border.opacity(0.35), lineWidth: selected ? 2 : 1) }
        }.buttonStyle(.plain).accessibilityLabel(theme + " appearance")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Represent only the light or dark palette without using screenshots or private project data.
    private func appearanceSample(dark: Bool) -> some View {
        let surface = dark ? Color(white: 0.13) : Color.white
        let chrome = dark ? Color(white: 0.20) : Color(white: 0.91)
        let line = dark ? Color(white: 0.64) : Color(white: 0.37)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(line.opacity(0.45)).frame(width: 4, height: 4) }
                Spacer()
            }.padding(6).background(chrome)
            HStack(spacing: 0) {
                VStack(spacing: 5) {
                    Capsule().fill(BlueprintForm.accent.opacity(0.6)).frame(height: 6)
                    Capsule().fill(line.opacity(0.35)).frame(height: 4)
                    Spacer()
                }.padding(5).frame(maxWidth: 35).background(chrome)
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(line).frame(height: 5)
                    Capsule().fill(line.opacity(0.45)).frame(height: 4)
                    Capsule().fill(line.opacity(0.28)).frame(height: 4)
                    Spacer()
                    RoundedRectangle(cornerRadius: 3).fill(BlueprintForm.accent).frame(width: 26, height: 9)
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(height: 90).background(surface)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(line.opacity(0.4)) }
            .accessibilityHidden(true)
    }

    /// Keep the managed account status and usable next actions ahead of executable configuration.
    private var connectionDetails: some View {
        let connection = Label(ws.status, systemImage: ws.connected ? "checkmark.circle" : "circle.dashed")
            .font(.callout.weight(.medium))
            .foregroundStyle(ws.connected ? BlueprintForm.success : .secondary)
        return VStack(alignment: .leading, spacing: 10) {
            if ws.loginPending {
                connection
                HStack(spacing: 8) {
                    Text("Finish sign-in in your browser").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel sign-in") { Task { await ws.cancelSignIn() } }
                        .disabled(ws.signingIn)
                }
            } else if ws.signingIn {
                connection
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Opening ChatGPT sign-in…").foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: BlueprintForm.spacing) {
                        connection.fixedSize()
                        Spacer(minLength: 10)
                        accountActions.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        connection
                        accountActions
                    }
                }
                if ws.busy {
                    Text("Reconnect, sign-in and executable changes are unavailable until the current task finishes.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Present reconnect and sign-in as distinct operations for the current managed account.
    private var accountActions: some View {
        HStack(spacing: BlueprintForm.spacing) {
            Button("Reconnect") { Task { await ws.connect() } }.disabled(ws.busy)
                .help("Reconnect to the managed Codex session")
            Button(ws.connected ? "Sign in again…" : "Sign in with ChatGPT") { Task { await ws.signIn() } }.disabled(ws.busy)
                .help("Open the managed ChatGPT sign-in flow")
        }
    }

    /// Report only the available included-usage data returned by Codex.
    private var allowanceDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let allowance = ws.allowance {
                    Label(allowance.permitted ? "Available at last check" : "Unavailable at last check",
                          systemImage: allowance.permitted ? "checkmark.circle" : "exclamationmark.circle")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(ws.allowanceError != nil || !ws.connected ? Color.secondary : allowance.permitted ? BlueprintForm.success : BlueprintForm.warning)
                } else {
                    Text(ws.allowanceError != nil ? "Allowance unavailable" : "Allowance not yet checked").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if ws.checkingAllowance {
                    ProgressView().controlSize(.small).accessibilityLabel("Checking included usage")
                }
                Button("Check allowance") { Task { await ws.refreshAllowance() } }
                    .disabled(!ws.connected || ws.busy || ws.loginPending)
                    .help(ws.loginPending ? "Finish or cancel the current sign-in" : ws.busy ? "Wait for the current task to finish" : "Refresh the managed account allowance")
            }
            if ws.checkingAllowance {
                Text("Checking the managed account…").font(.caption).foregroundStyle(.secondary)
            } else if ws.connected && ws.busy {
                Text("Refresh is unavailable during the current task. Usage may have changed since the last check.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !ws.connected {
                Text("Connect your managed account to check usage.").font(.caption).foregroundStyle(.secondary)
            }
            if let allowance = ws.allowance {
                if ws.allowanceError != nil || !ws.connected {
                    Text("This snapshot is stale. Reconnect or check allowance again when available.")
                        .font(.caption).foregroundStyle(BlueprintForm.warning)
                } else {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        if allowance.windows.contains(where: { $0.resetsAt.map { $0 <= context.date } ?? false }) {
                            Text("A reported usage window’s reset time has passed. Check allowance again for current values.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if allowance.windows.isEmpty {
                    Text("Detailed usage windows were not returned.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(allowance.windows.enumerated()), id: \.offset) { _, window in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(window.name).font(.caption.weight(.medium))
                            Spacer()
                            Text("\(window.usedPercent)% used").font(.caption.monospacedDigit())
                        }.foregroundStyle(.secondary)
                        ProgressView(value: Double(min(100, max(0, window.usedPercent))), total: 100)
                            .tint(window.usedPercent >= 100 ? Color.orange : BlueprintForm.focus)
                            .accessibilityLabel(window.name + " usage")
                            .accessibilityValue("\(window.usedPercent) percent used")
                        if let reset = window.resetsAt {
                            Text("Resets " + reset.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }.accessibilityElement(children: .contain)
                }
                Text("Last successful check " + allowance.checkedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let failure = ws.allowanceError {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Blueprint uses the included allowance on your eligible ChatGPT plan.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

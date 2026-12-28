import SwiftUI

/// A folder-free starting point for a conversation, an existing idea or a full specification.
struct IdeaWelcomeView: View {
    @Environment(Workspace.self) private var workspace
    let onExplore: () -> Void
    let onDevelop: () -> Void
    let onImport: () -> Void
    let onOpen: () -> Void

    private var starterAvailable: Bool { !workspace.composerPresentation.hasContent && workspace.attachments.isEmpty }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 460 || geometry.size.width < 520
            let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: geometry.size.width >= 440 ? 2 : 1)
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 14 : 22) {
                    VStack(alignment: .leading, spacing: 9) {
                        if compact {
                            HStack(spacing: 10) {
                                BlueprintMark(size: 32)
                                Text("What could we make?").font(.system(size: 26, weight: .semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            BlueprintMark(size: 48).padding(.bottom, 8)
                            Text("What could we make?").font(.system(size: 34, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(starterAvailable ? "Explore a new idea or bring a specification. Your conversation stays private, and you choose when to create a project."
                             : "Continue with your draft below, or clear it to use an idea starter.")
                            .font(compact ? .body : .title3).foregroundStyle(BlueprintForm.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    LazyVGrid(columns: columns, spacing: 10) {
                        IdeaStarterTile(title: "Explore ideas", detail: "Find something worth building.", icon: "lightbulb", compact: compact, action: onExplore)
                            .disabled(!starterAvailable)
                        IdeaStarterTile(title: "Develop an idea", detail: "Shape a concept you already have.", icon: "pencil.and.outline", compact: compact, action: onDevelop)
                            .disabled(!starterAvailable)
                        IdeaStarterTile(title: "Paste a specification", detail: "Bring a complete build prompt.", icon: "doc.on.clipboard", compact: compact, action: onImport)
                        IdeaStarterTile(title: "Open existing project", detail: "Continue in a local folder.", icon: "folder", compact: compact, action: onOpen)
                    }
                }.frame(maxWidth: 650, alignment: .leading).padding(compact ? 20 : 28)
                    .frame(maxWidth: .infinity, alignment: .center)
            }.defaultScrollAnchor(.center, for: .alignment)
        }
    }
}

/// A responsive starter retains the same action and accessible label in either layout.
private struct IdeaStarterTile: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    let detail: String
    let icon: String
    let compact: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if compact {
                    HStack(spacing: 10) {
                        symbol.frame(width: 28)
                        copy
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        symbol
                        copy
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: compact ? 46 : 86, alignment: .leading)
                .padding(compact ? 10 : 14)
                .background(hovered && enabled ? BlueprintForm.focus.opacity(0.07) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(hovered && enabled ? BlueprintForm.focus.opacity(0.55) : Color.secondary.opacity(0.18)) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityLabel(title).accessibilityHint(enabled ? detail : "Finish or clear your current draft to use this suggestion.")
    }

    /// Preserve the same symbol and typography for compact and regular actions.
    private var symbol: some View {
        Image(systemName: icon).font(.system(size: 19, weight: .medium)).foregroundStyle(BlueprintForm.focus)
            .accessibilityHidden(true)
    }

    /// Let the explanatory copy wrap without hiding the action title.
    private var copy: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            Text(title).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.callout).foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Provide a large, private, scrollable editor for complete build prompts before submission.
struct IdeaSpecificationImportView: View {
    @Environment(Workspace.self) private var workspace
    @State private var text = ""
    @State private var focused = false
    @State private var loaded = false
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Import a specification").font(.title2.weight(.semibold))
                Text("Paste your full build prompt. Blueprint retains the original text and prepares a structured project proposal for review.")
                    .foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            NativeComposerEditor(text: Binding(get: { text }, set: { value in
                text = value
                workspace.updateComposerFromEditor(value)
            }), placeholder: "Paste your complete specification…", focused: $focused,
                submitOnReturn: false, inputLabel: "Complete specification", onHeightChanged: { _ in }, onSubmit: submit)
                .padding(8).blueprintInputSurface(focused: focused, radius: 8)
                .accessibilityLabel("Complete specification")
            if !workspace.canComposeRequest {
                Label(workspace.connected ? "Planning is temporarily unavailable. You can keep this draft."
                      : "Connect your account to prepare a proposal. You can keep this draft.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(BlueprintForm.secondaryText)
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(text.count.formatted()) characters · private draft")
                    Text("Return adds a line. ⌘ Return prepares the proposal.")
                }.font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                Spacer()
                Button("Keep as draft") { workspace.checkpointDraft(); onDone() }.keyboardShortcut(.cancelAction)
                Button("Prepare proposal", action: submit).blueprintPrimaryAction()
                    .disabled(!workspace.canComposeRequest || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Prepare the proposal from this draft")
            }
        }.padding(22).frame(width: 700, height: 610)
            .onAppear {
                guard !loaded else { return }
                text = workspace.composer
                loaded = true
                focused = true
            }
            .onDisappear { workspace.checkpointDraft() }
    }

    /// Submit only the user's explicit import, retaining the ordinary draft if inference is unavailable.
    private func submit() {
        guard workspace.canComposeRequest, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        workspace.composer = text
        onDone()
        Task { await workspace.send() }
    }
}

/// Keep the agent-prepared proposal separate from an actual project creation action.
struct IdeaProposalCard: View {
    @Environment(Workspace.self) private var workspace
    let proposal: IdeaProposal
    @State private var reviewing = false
    private var importPending: Bool { workspace.project?.ideaStudio?.importingSpecification == true }
    private var needsReview: Bool { importPending || workspace.project?.ideaStudio?.canCreateProject != true }
    /// Explain a blocked proposal review while bounding ordinary proposal summaries.
    private var summaryMessage: String {
        if importPending { return "Finish the import or choose Cancel import before reviewing this proposal." }
        if needsReview {
            if !workspace.connected { return "Connect your account to prepare an updated proposal." }
            if !workspace.composerPresentation.isEmpty { return "Finish or clear your draft, then choose Prepare project above." }
            return "Choose Prepare project above to update the proposal for your current requirements."
        }
        return proposal.summary.isEmpty ? "Review the specification and destination." : proposal.summary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: needsReview ? "exclamationmark.circle" : "folder.badge.plus")
                    .foregroundStyle(needsReview ? BlueprintForm.warning : BlueprintForm.focus).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(importPending ? "Import pending" : needsReview ? "Proposal needs updating" : "Project proposal").font(.caption)
                        .foregroundStyle(needsReview ? BlueprintForm.warning : BlueprintForm.secondaryText)
                    Text(proposal.name).font(.headline).lineLimit(2).help(proposal.name)
                }
                Spacer()
                Button { workspace.dismissIdeaProposal() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).accessibilityLabel("Dismiss project proposal").disabled(workspace.busy)
            }
            if needsReview {
                proposalSummary
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        proposalSummary.frame(minWidth: 220)
                        reviewAction
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        proposalSummary
                        HStack {
                            Spacer(minLength: 0)
                            reviewAction
                        }
                    }
                }
            }
        }.padding(14).background(needsReview ? Color(nsColor: .controlBackgroundColor) : BlueprintForm.focus.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(needsReview ? BlueprintForm.border.opacity(0.55) : BlueprintForm.focus.opacity(0.22)) }
            .padding(.horizontal, 22).padding(.vertical, 7).frame(maxWidth: 820)
            .sheet(isPresented: $reviewing) {
                IdeaCreationReview(proposal: proposal, parent: workspace.ideaProjectParent, onDone: { reviewing = false })
                    .environment(workspace)
            }
    }

    /// Keep enough width for a useful summary before placing the action alongside it.
    private var proposalSummary: some View {
        Text(summaryMessage)
            .font(.callout).foregroundStyle(BlueprintForm.secondaryText).lineLimit(needsReview ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).help(summaryMessage)
    }

    /// Review the exact proposal only when its requirements are current.
    private var reviewAction: some View {
        Button("Review project…") { reviewing = true }.blueprintPrimaryAction().disabled(workspace.busy || needsReview).fixedSize()
    }
}

/// Review editable project identity, destination and complete specification before the exclusive publish.
private struct IdeaCreationReview: View {
    @Environment(Workspace.self) private var workspace
    @State private var proposal: IdeaProposal
    @State private var parent: String
    @State private var folder: String
    @State private var customFolder = false
    @State private var editing = false
    @State private var reviewingDestination = false
    @FocusState private var specificationFocused: Bool
    @State private var creating = false
    @State private var creationError: String?
    @State private var destinationError: String?
    @State private var checkingDestination = true
    let onDone: () -> Void

    init(proposal: IdeaProposal, parent: String, onDone: @escaping () -> Void) {
        _proposal = State(initialValue: proposal)
        _parent = State(initialValue: parent)
        _folder = State(initialValue: IdeaCreationIntent.suggestedFolder(proposal.name))
        self.onDone = onDone
    }

    private var intent: IdeaCreationIntent { IdeaCreationIntent(parent: parent, folder: folder, proposal: proposal) }
    private var suggestedFolder: String { IdeaCreationIntent.suggestedFolder(proposal.name) }
    private var valid: Bool { validationMessage == nil }

    /// Explain each required field before asking the filesystem to create a project.
    private var validationMessage: String? {
        if proposal.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a project name."
        }
        if proposal.name.utf8.count > 480 || proposal.name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
            return "Use a shorter project name without control characters."
        }
        if !IdeaCreationIntent.validFolder(folder) { return "Enter a safe folder name." }
        if proposal.specification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a project specification."
        }
        return nil
    }
    private var destinationReviewKey: String { parent + "\n" + folder + "\n" + proposal.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Create your project").font(.title2.weight(.semibold))
                Text("Your conversation stays private. Creation saves the workbook and referenced assets in the chosen folder. Development begins only when you request it.")
                    .foregroundStyle(BlueprintForm.secondaryText)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Project name").font(.callout.weight(.medium))
                    TextField("Project name", text: Binding(get: { proposal.name }, set: { proposal.rename(to: $0) }))
                        .blueprintField().accessibilityLabel("Project name")
                }
                GridRow {
                    Text("Parent folder").font(.callout.weight(.medium))
                    HStack {
                        Text(parent).font(.callout).lineLimit(1).truncationMode(.middle).help(parent).textSelection(.enabled)
                        Spacer()
                        Button("Choose…") { if let chosen = workspace.chooseIdeaParent(current: parent) { parent = chosen } }
                            .accessibilityLabel("Choose parent folder")
                    }
                }
                GridRow {
                    Text("Folder name").font(.callout.weight(.medium))
                    HStack(spacing: 8) {
                        TextField("Folder name", text: Binding(get: { folder }, set: { value in
                            folder = value
                            customFolder = value != suggestedFolder
                        })).blueprintField().accessibilityLabel("Folder name")
                        if customFolder {
                            Button("Use suggested") { folder = suggestedFolder; customFolder = false }
                                .help("Restore the folder name suggested for this project name")
                                .accessibilityLabel("Use suggested folder name")
                                .fixedSize()
                        }
                    }
                }
            }.onChange(of: proposal.name) { _, name in if !customFolder { folder = IdeaCreationIntent.suggestedFolder(name) } }
                .disabled(creating)
            ViewThatFits(in: .horizontal) {
                destinationLabel.fixedSize(horizontal: true, vertical: false)
                HStack(alignment: .top, spacing: 8) {
                    destinationLabel.lineLimit(2).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Full path…") { reviewingDestination = true }.buttonStyle(.borderless).font(.caption.weight(.medium))
                        .fixedSize().help("Review the complete destination folder")
                        .popover(isPresented: $reviewingDestination, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("Destination folder").font(.headline)
                                    Spacer(minLength: 0)
                                    BlueprintCopyButton(title: "Copy destination path", text: intent.destination.path, iconOnly: true)
                                }
                                ScrollView {
                                    Text(intent.destination.path).font(.callout).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }.frame(maxHeight: 220)
                            }.padding(16).frame(width: 460)
                        }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let validation = validationMessage ?? destinationError, creationError == nil {
                Label(validation, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text("Project specification").font(.headline)
                Spacer()
                Button(editing ? "Preview" : "Edit") {
                    if editing { specificationFocused = false }
                    editing.toggle()
                }.buttonStyle(.borderless)
                BlueprintCopyButton(title: "Copy specification", text: proposal.specification)
            }
            if editing {
                BlueprintEditor(text: $proposal.specification, placeholder: "Enter the project specification…", focus: $specificationFocused)
                    .accessibilityLabel("Project specification")
                    .onAppear {
                        DispatchQueue.main.async {
                            if editing { specificationFocused = true }
                        }
                    }
            } else {
                ScrollView {
                    MarkdownView(text: proposal.specification, lazyBlocks: true).equatable()
                        .padding(12).environment(\.openURL, OpenURLAction { _ in .discarded })
                }.background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            }
            if let error = creationError {
                Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(BlueprintForm.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel", role: .cancel, action: onDone).disabled(creating)
                Spacer()
                if creating { ProgressView().controlSize(.small).accessibilityLabel("Creating project") }
                Button("Create project") {
                    creating = true
                    creationError = nil
                    Task {
                        if await workspace.createIdeaProject(proposal, parent: parent, folder: folder) { onDone() }
                        else { creationError = workspace.error ?? "Could not create the project. Your idea is still saved." }
                        creating = false
                    }
                }.blueprintPrimaryAction().disabled(!valid || creating || checkingDestination || destinationError != nil).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 640, height: 600).interactiveDismissDisabled(creating)
            .task(id: destinationReviewKey) {
                checkingDestination = true
                creationError = nil
                let current = intent
                do {
                    try await Task.sleep(for: .milliseconds(150))
                    try await Task.detached(priority: .userInitiated) { try current.validateDestination() }.value
                    guard !Task.isCancelled else { return }
                    destinationError = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    destinationError = error.localizedDescription
                }
                checkingDestination = false
            }
    }

    /// Keep the exact destination accessible even when its compact presentation is truncated.
    private var destinationLabel: some View {
        Label(intent.destination.path, systemImage: "folder")
            .font(.caption).foregroundStyle(BlueprintForm.secondaryText).textSelection(.enabled)
            .help(intent.destination.path).accessibilityLabel("Destination: \(intent.destination.path)")
    }
}

/// Read draft requirements and isolated prototypes before they are written into a project.
struct IdeaWorkbookInspector: View {
    @Environment(Workspace.self) private var workspace
    let studio: IdeaStudioState
    @State private var selectedPath = ".blueprint/product.md"
    @State private var viewport = "Desktop"
    @State private var loadState: DesignPreview.LoadState = .loading
    @State private var previewID = UUID()
    @State private var page = 0
    @State private var importReview: ImportReview?

    private struct ImportReview {
        let projectID: UUID
        let index: Int
        let superseded: Bool
    }

    private var documents: [Artifact] { studio.workbook }

    private var selected: Artifact? { documents.first { $0.path == selectedPath } ?? documents.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Idea workbook").font(.headline)
            Text("Private drafts · awaiting project creation").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
            if let document = selected {
                Picker("Document", selection: Binding(get: { document.path }, set: { selectedPath = $0; page = 0; loadState = .loading; previewID = UUID() })) {
                    ForEach(documents) { item in
                        Text(documentName(item)).tag(item.path)
                    }
                }.labelsHidden()
                if document.isDesign {
                    Picker("Viewport", selection: $viewport) { Text("Desktop").tag("Desktop"); Text("Mobile").tag("Mobile") }
                        .pickerStyle(.segmented).labelsHidden()
                    ZStack {
                        DesignPreview(html: document.text, viewport: viewport, onLoadState: { loadState = $0 }).equatable().id(previewID)
                        if loadState == .loading { ProgressView("Loading design…").padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) }
                        if case .unavailable(let message) = loadState {
                            VStack(spacing: 8) {
                                Text(message).font(.callout).multilineTextAlignment(.center)
                                Button("Retry preview") { loadState = .loading; previewID = UUID() }
                            }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
                        }
                    }
                } else if let index = importIndex(document) {
                    importedSpecification(document, index: index)
                } else {
                    ScrollView { MarkdownView(text: document.text, lazyBlocks: true).equatable().padding(.vertical, 4)
                        .environment(\.openURL, OpenURLAction { workspace.openArtifactLink($0) ? .handled : .systemAction }) }
                }
            } else {
                Spacer()
                Text("Your decisions and design drafts will appear here.").foregroundStyle(.secondary)
                Spacer()
            }
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: workspace.selectedArtifact) { _, path in if let path { selectedPath = path; page = 0; loadState = .loading; previewID = UUID() } }
            .alert(importReview?.superseded == true ? "Mark imported specification historical?" : "Restore imported requirements?",
                   isPresented: Binding(get: { importReview != nil }, set: { if !$0 { importReview = nil } }),
                   presenting: importReview) { review in
                Button("Cancel", role: .cancel) { importReview = nil }
                Button(review.superseded ? "Mark historical" : "Restore requirements") {
                    if workspace.selected == review.projectID {
                        _ = workspace.setIdeaImportSuperseded(review.index, superseded: review.superseded)
                    }
                    importReview = nil
                }
            } message: { review in
                Text(review.superseded
                     ? "Import \(review.index + 1) will remain in the workbook with its exact original text. Its requirements become historical. Prepare an updated project proposal before creating the project."
                     : "Import \(review.index + 1) becomes active requirements again. Its exact original text is preserved. Prepare an updated project proposal before creating the project.")
            }
    }

    /// Match generated original-import documents using their durable sequence number.
    private func importIndex(_ document: Artifact) -> Int? {
        studio.importedPrompts.indices.first { document.path == ".blueprint/imported-specification-\($0 + 1).md" }
    }

    /// Display imported requirement status without obscuring the exact numbered source.
    private func documentName(_ document: Artifact) -> String {
        guard let index = importIndex(document) else { return document.name }
        return "Imported spec \(index + 1) · " + importStatus(index)
    }

    /// Distinguish historical content and incomplete coverage from active requirements.
    private func importStatus(_ index: Int) -> String {
        if (studio.supersededImports ?? []).contains(index) { return "Historical" }
        if studio.importsAwaitingReview.contains(index) { return "Review pending" }
        return "Active"
    }

    /// Preserve the exact original and make active/historical changes deliberate, reversible choices.
    private func importedSpecification(_ document: Artifact, index: Int) -> some View {
        let pageSize = 12_000
        let count = document.text.count
        let pageCount = max(1, (count + pageSize - 1) / pageSize)
        let start = importBoundary(at: min(count, page * pageSize), in: document.text, count: count)
        let end = importBoundary(at: min(count, (page + 1) * pageSize), in: document.text, count: count)
        let historical = (studio.supersededImports ?? []).contains(index)
        let pending = studio.importsAwaitingReview.contains(index)
        let changeUnavailable = workspace.busy || workspace.preparingToQuit || workspace.projectPersistenceError != nil || studio.creation != nil || studio.importingSpecification
        let status = Label(historical ? "Historical import" : pending ? "Review pending" : "Active requirements",
                           systemImage: historical ? "archivebox" : pending ? "exclamationmark.circle" : "checkmark.circle")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Original specification \(index + 1)").font(.caption.weight(.medium))
                Spacer(minLength: 0)
                BlueprintCopyButton(title: "Copy original specification", text: document.text, iconOnly: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    status.fixedSize()
                    Spacer(minLength: 0)
                    importDispositionAction(index: index, historical: historical, disabled: changeUnavailable).fixedSize()
                }
                VStack(alignment: .leading, spacing: 5) {
                    status
                    importDispositionAction(index: index, historical: historical, disabled: changeUnavailable)
                }
            }.font(.caption).foregroundStyle(pending ? BlueprintForm.warning : BlueprintForm.secondaryText)
            if historical {
                Text("Exact original retained for reference.").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
            } else if pending {
                Text("Choose Prepare project to have Blueprint review the complete import.").font(.caption).foregroundStyle(BlueprintForm.warning)
            }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    if pageCount > 1 {
                        Text("Page \(page + 1) of \(pageCount)").font(.caption.weight(.medium)).foregroundStyle(.primary)
                    }
                    Text(count == 0 ? "Empty imported source" : "Characters \(start + 1)–\(end) of \(count)")
                        .font(.caption2).foregroundStyle(BlueprintForm.secondaryText)
                }
                Spacer(minLength: 0)
                if pageCount > 1 {
                    Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0).accessibilityLabel("Previous page").help("Previous page of the original specification")
                    Button { page += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(end >= count).accessibilityLabel("Next page").help("Next page of the original specification")
                }
            }.font(.caption)
            ScrollView {
                Text(String(document.text.dropFirst(start).prefix(end - start))).font(.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.id(document.path + ":" + String(page))
        }
    }

    /// Prefer a nearby existing line or word boundary, using the same offset for adjoining pages.
    private func importBoundary(at offset: Int, in text: String, count: Int) -> Int {
        guard offset > 0, offset < count else { return offset }
        let searchStart = max(0, offset - 256)
        let search = text.dropFirst(searchStart).prefix(offset - searchStart)
        guard let breakpoint = search.lastIndex(where: \.isNewline) ?? search.lastIndex(where: \.isWhitespace) else { return offset }
        return searchStart + search.distance(from: search.startIndex, to: search.index(after: breakpoint))
    }

    /// Review the precise import and proposed status change before applying it to project requirements.
    private func importDispositionAction(index: Int, historical: Bool, disabled: Bool) -> some View {
        Button(historical ? "Restore requirements…" : "Mark historical…") {
            guard let projectID = workspace.selected else { return }
            importReview = ImportReview(projectID: projectID, index: index, superseded: !historical)
        }.buttonStyle(.borderless).foregroundStyle(BlueprintForm.focus).disabled(disabled)
            .help(historical ? "Restore this original as active requirements" : "Retain this original as historical reference")
    }
}

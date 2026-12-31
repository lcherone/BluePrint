import SwiftUI
import Accessibility

extension Workspace {
    /// Unknown or active saved history must be reconciled before another development turn starts.
    var developmentHistoryNeedsReview: Bool {
        let state = project?.buildStatus ?? ""
        return project?.buildSubmissionPending == true || state == "History unavailable" || state.contains("still active")
    }

    /// Explain why a new development request is unavailable using existing authoritative state.
    func developmentStartBlockReason(scoped: Bool = false) -> String? {
        guard project != nil else { return "Open a project before starting development." }
        guard !isIdea else { return "Create a project from this idea before starting development." }
        guard !loginPending && !signingIn else { return "Finish or cancel the current sign-in before starting development." }
        guard projectPersistenceError == nil else { return "Retry saving private project state before starting development." }
        guard !importingAttachments else { return "Wait for the reference images to finish importing." }
        guard !busy else { return "Wait for the current task to finish." }
        guard connected else { return "Connect your ChatGPT account before starting development." }
        guard !developmentHistoryNeedsReview else { return "Refresh development history and confirm the previous turn has stopped." }
        guard canComposeRequest else { return "Reconnect the project before starting development." }
        guard scoped || artifacts.contains(where: { $0.isMarkdown }) else {
            return "Add a specification or choose Build task in chat for a focused request."
        }
        return nil
    }

    /// Describe the existing linked task so the recommendation view can expose its actual execution route.
    fileprivate func recommendationDevelopmentStatus(_ id: UUID) -> RecommendationDevelopmentState? {
        if building, project?.developmentTaskRun?.linkedWorkItemIDs.contains(id) == true { return .running }
        if let task = project?.developmentQueue?.first(where: { $0.linkedWorkItemIDs.contains(id) }) {
            if planningRecommendationTaskID == task.id { return .planning }
            if queuedTaskNeedsReview(task) { return .needsReview }
            if project?.developmentQueuePaused == true { return .paused }
            if task.needsRecommendationPlan == true { return .queuedForPlanning }
            return .waiting
        }
        if project?.preparedTasks.contains(where: { $0.workItemID == id }) == true { return .prepared }
        return nil
    }

    /// Scope-specific requests and manual routines may run without a specification.
    func canStartDevelopmentFromUI(scoped: Bool = false) -> Bool {
        developmentStartBlockReason(scoped: scoped) == nil
    }
}

/// Present the distinct preparation, approval and execution states of a linked recommendation.
private enum RecommendationDevelopmentState: String {
    case prepared = "Task prepared"
    case queuedForPlanning = "Queued for planning"
    case planning = "Planning"
    case waiting = "Ready to implement"
    case paused = "Queue paused"
    case needsReview = "Task review required"
    case running = "Implementing"

    var reservesWork: Bool { self != .prepared }
}

/// Choose which existing task the recommendation review reveals in the development queue.
enum RecommendationTaskDestination {
    case prepared(UUID)
    case approved(UUID)
}

/// Compact, shared empty state for the narrow project inspector.
struct InspectorEmptyState: View {
    let title: String
    let icon: String
    let description: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 29, weight: .light)).foregroundStyle(BlueprintForm.focus)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(description).font(.callout).foregroundStyle(BlueprintForm.secondaryText)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Refresh and copy the project handoff with actual clipboard confirmation in either inspector footer.
struct BlueprintHandoffCopyButton: View {
    @Environment(Workspace.self) private var ws
    var iconOnly = false

    private enum CopyState { case idle, refreshing, copied, failed }
    @State private var state: CopyState = .idle
    @State private var feedbackTask: Task<Void, Never>?

    var body: some View {
        Button { copyPrompt() } label: {
            if iconOnly { Image(systemName: icon) }
            else {
                ZStack(alignment: .leading) {
                    Label("Copy prompt", systemImage: "doc.on.doc").opacity(state == .idle ? 1 : 0)
                    Label(title, systemImage: icon).opacity(state == .idle ? 0 : 1)
                }.accessibilityElement(children: .ignore)
            }
        }.buttonStyle(.borderless).foregroundStyle(state == .copied ? BlueprintForm.success : state == .failed ? BlueprintForm.failure : BlueprintForm.focus)
            .disabled(state == .refreshing)
            .accessibilityLabel("Copy build prompt")
            .accessibilityValue(state == .idle ? "" : title)
            .help(state == .idle ? "Refresh the observed project artifacts and copy the build prompt." : title)
            .onDisappear { clearFeedback() }
            .onChange(of: ws.selected) { _, _ in clearFeedback() }
    }

    private var icon: String {
        switch state {
        case .idle: return "doc.on.doc"
        case .refreshing: return "arrow.clockwise"
        case .copied: return "checkmark"
        case .failed: return "exclamationmark.circle"
        }
    }

    private var title: String {
        switch state {
        case .idle: return "Copy prompt"
        case .refreshing: return "Copying…"
        case .copied: return "Copied"
        case .failed: return "Copy failed"
        }
    }

    /// Confirm only a completed pasteboard write and keep feedback out of other projects after navigation.
    private func copyPrompt() {
        guard state != .refreshing else { return }
        feedbackTask?.cancel()
        state = .refreshing
        feedbackTask = Task { @MainActor in
            let success = await ws.copyBuildPrompt()
            guard !Task.isCancelled else { return }
            state = success ? .copied : .failed
            AccessibilityNotification.Announcement(success ? "Build prompt copied" : "Could not copy build prompt").post()
            do { try await Task.sleep(for: .milliseconds(1800)) } catch { return }
            state = .idle
            feedbackTask = nil
        }
    }

    /// Cancel obsolete feedback when leaving the inspector or changing projects.
    private func clearFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        state = .idle
    }
}

/// Ask for explicit approval of the attachment previews before retrying the prior task.
private struct RetryReferenceReviewSheet: View {
    @Environment(Workspace.self) private var ws
    let review: Workspace.RetryReferenceReview

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Review retry attachments").font(.title2.weight(.semibold))
            Text("Verify the current images before retrying the original task.")
                .font(.callout).foregroundStyle(BlueprintForm.secondaryText)
            TaskReferenceReviewGallery(paths: review.references.map(\.path), width: 220, height: 174) { index, _ in
                let reference = review.references[index]
                Group {
                    if let preview = reference.preview {
                        Image(decorative: preview, scale: 1).resizable().scaledToFit()
                    } else {
                        Image(systemName: "photo.badge.exclamationmark").font(.title2)
                            .foregroundStyle(BlueprintForm.warning)
                    }
                }.frame(width: 220, height: 150)
                if let issue = reference.issue {
                    Text(issue).font(.caption).foregroundStyle(BlueprintForm.warning)
                }
            }
            if review.hashes == nil {
                Text("Restore the unavailable images, then close this review and try again.")
                    .font(.callout).foregroundStyle(BlueprintForm.secondaryText)
            }
            PendingApprovalNotice()
            HStack {
                Button("Cancel") { ws.cancelRetryReferenceReview() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Approve attachments and retry") {
                    Task { await ws.retryDevelopmentTask(approvingReview: review.id) }
                }.blueprintPrimaryAction().disabled(ws.busy || review.hashes == nil)
            }
        }.padding(22).frame(width: 520)
    }
}

/// Collect only the mounted activity rows in content coordinates.
private struct BuildActivityRowFrames: PreferenceKey {
    static let defaultValue: [BuildActivityDisplayRow.ID: CGRect] = [:]

    static func reduce(value: inout [BuildActivityDisplayRow.ID: CGRect],
                       nextValue: () -> [BuildActivityDisplayRow.ID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

/// Keep high-frequency geometry outside SwiftUI's view invalidation.
private final class BuildActivityViewport {
    var frames: [BuildActivityDisplayRow.ID: CGRect] = [:]
    var visibleRect = CGRect.zero
    var restoringOffset = false
}

/// Present real development state, routine progress and chronological activity.
struct BuildInspector: View {
    /// Pair a saved navigation offset with the identity used by SwiftUI across retention updates.
    private struct PresentedActivityRow: Identifiable {
        let id: BuildActivityDisplayRow.ID
        let row: BuildActivityDisplayRow
    }

    /// Distinguish explicit navigation from background following when a gesture is active.
    private struct ActivityScrollRequest: Equatable {
        var sequence = 0
        var userInitiated = false
    }

    @Environment(Workspace.self) private var ws
    let project: Project
    let onConfigure: () -> Void
    let onSessions: () -> Void
    var onDiscussFinding: ((ImprovementWorkItem) -> Void)? = nil
    var onWorkbook: (() -> Void)? = nil
    @State private var followLatest = true
    @State private var userScrolling = false
    @State private var liveOutputExpanded = false
    @State private var confirmSessionReset = false
    @State private var showHandoffDetails = false
    @State private var showUsageDetails = false
    @State private var showTemporaryStorage = false
    @State private var showImprovementChecklist = false
    @State private var readingReport: Message?
    @Binding var scrollingConversationProject: UUID?
    @Binding var feedProjection: BuildActivityFeed
    @State private var activityRefreshTask: Task<Void, Never>?
    @State private var activityRefreshPending = false
    @State private var immediateActivityRefreshPending = false
    @State private var pendingRunStart: Date?
    @State private var activityScrollRequest = ActivityScrollRequest()
    @State private var showEarlierActivity = false
    @State private var activityWindow = ConversationWindow(capacity: 16)
    @State private var expandedInspectionGroups: Set<Int> = []
    @State private var activityDisclosures = BuildActivityDisclosures()
    @State private var showActivitySearch = false
    @State private var searchReadingAnchor: BuildActivityReadingAnchor?
    @State private var restoringSearch = false
    @State private var activityRestoreTarget: BuildActivityReadingAnchor?
    @State private var activityViewport = BuildActivityViewport()
    @State private var activityPosition = ScrollPosition()
    @State private var specialistSearch = ""
    @State private var showAgents = true
    @State private var activityMode: ActivityMode = .updates
    let compactHeight: Bool
    private var automaticPlan: BuildAutomaticPlan { BuildAutomaticPlan(project.routines) }

    /// Important updates remain visible in both modes; inspection details can be restored with one control.
    private enum ActivityMode: String, CaseIterable {
        case updates = "Updates"
        case all = "All activity"
    }

    private var developmentActive: Bool { ws.startingBuild || ws.building }

    private var activityScrolling: Bool { userScrolling || scrollingConversationProject == project.id }

    private var activityRefreshPaused: Bool { concurrentPlan || activityScrolling || showActivitySearch }

    private var hasRetryableTask: Bool { project.canRetryDevelopmentTask }
    private var retryIsScoped: Bool {
        project.developmentTaskRun?.brief != nil || project.legacyRetryBrief != nil
    }
    /// Explain the exact stored routine policy when the previous task has an approved snapshot.
    private var retryHelp: String {
        if project.hasProgressRemaining {
            return "Continue the remaining work within the original approved task and preserve completed changes and applicable verification evidence."
        }
        if let saved = project.developmentTaskRun?.approvedRoutines {
            let count = ImprovementPass.queue(saved, automatic: true).count
            return count == 0 ? "Retry the original task in a fresh development session without automatic routines." : "Retry the original task in a fresh development session with its saved \(count) automatic \(count == 1 ? "pass" : "passes") and current workspace."
        }
        return "Submit the original request in a fresh development session with its saved routine choice and current workspace."
    }
    private var hasFinalSummary: Bool { !developmentActive && BuildCompletionReport.isAvailable(for: project) }

    /// The terminal report must not present a previous or empty projection as the finished evidence.
    private var evidenceCurrent: Bool {
        if developmentActive { return true }
        return feedProjection.matchesSnapshot(project.events, summary: project.buildSummary,
            history: .init(projectID: project.id, discardedCount: project.buildHistoryDiscardedCount ?? 0))
            && !activityRefreshPending
    }


    private var stopPending: Bool { ws.buildStopStatus == .stopping }

    private var stopNeedsRetry: Bool {
        ws.buildStopStatus == .unconfirmed
    }

    /// Apply rows and offset-sensitive navigation together on the main actor.
    private func applyActivityProjection(_ projection: (feed: BuildActivityFeed, offsetsChanged: Bool)) {
        BuildTimingTrace.mark(.rowPublication)
        if projection.offsetsChanged {
            expandedInspectionGroups = projection.feed.retainedInspectionOffsets(expandedInspectionGroups, from: feedProjection)
        }
        if !activityDisclosures.entries.isEmpty {
            var retainedDisclosures = activityDisclosures
            retainedDisclosures.reconcile(from: feedProjection, to: projection.feed)
            if retainedDisclosures != activityDisclosures {
                activityDisclosures = retainedDisclosures
            }
        }
        feedProjection = projection.feed
    }

    /// Keep one projection in flight, then catch up with the newest saved activity if it changed during the work.
    private func scheduleActivityRefresh(immediate: Bool = false) {
        guard !activityRefreshPaused else { return }
        activityRefreshPending = true
        if immediate { immediateActivityRefreshPending = true }
        guard activityRefreshTask == nil else { return }
        activityRefreshTask = Task { @MainActor in
            while activityRefreshPending, !Task.isCancelled {
                if !immediateActivityRefreshPending && developmentActive {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                guard !activityRefreshPaused, let current = ws.project, current.id == project.id else { break }
                let shouldScroll = immediateActivityRefreshPending || !developmentActive
                activityRefreshPending = false
                immediateActivityRefreshPending = false
                let runStart = ws.buildStarted
                let history = BuildActivityFeed.History(projectID: current.id, discardedCount: current.buildHistoryDiscardedCount ?? 0)
                let projection = await feedProjection.projected(current.events, excludingSummary: ws.building ? nil : current.buildSummary,
                                                                history: history)
                guard !Task.isCancelled else { return }
                guard !activityRefreshPaused, ws.selected == current.id else { break }
                if ws.buildStarted == runStart {
                    if let projection { applyActivityProjection(projection) }
                    let startedNewRun = pendingRunStart != nil && pendingRunStart == runStart
                    if startedNewRun {
                        // Reset only for a run that actually started while this view was open.
                        pendingRunStart = nil
                        showEarlierActivity = false
                        activityWindow.latest()
                        followLatest = true
                    }
                    if restoringSearch { finishActivitySearchRestore() }
                    // Live catch-up can leave taller rows partially outside the native viewport.
                    // A remount with unchanged cached rows already uses the initial anchor.
                    if startedNewRun {
                        requestActivityScroll(refreshReason: .activityScrollNewRun)
                    } else if shouldScroll && (projection != nil || !developmentActive) {
                        requestActivityScroll(refreshReason: developmentActive ? .activityScrollLiveCatchUp : .activityScrollCompleted)
                    }
                }
            }
            if !Task.isCancelled { activityRefreshTask = nil }
        }
    }

    /// Save the unfiltered viewport once, before search replaces the timeline.
    private func openActivitySearch(query: String = "") {
        guard !showActivitySearch, !restoringSearch else { return }
        searchReadingAnchor = followLatest ? nil : BuildActivityReadingAnchor.capture(
            frames: activityViewport.frames, viewport: activityViewport.visibleRect)
        specialistSearch = query
        showActivitySearch = true
    }

    /// Wait for the latest retained rows before mounting a timeline at the saved position.
    private func closeActivitySearch() {
        specialistSearch = ""
        restoringSearch = searchReadingAnchor != nil && !concurrentPlan
        showActivitySearch = false
        if !restoringSearch { finishActivitySearchRestore() }
    }

    /// Resolve the stable identity in the current feed and use Latest if the row is gone.
    private func finishActivitySearchRestore() {
        let anchor = searchReadingAnchor
        searchReadingAnchor = nil
        restoringSearch = false
        if let anchor {
            let rows = activityRows(includingEarlier: showEarlierActivity)
            if let index = rows.firstIndex(where: { feedProjection.presentationID(for: $0.id) == anchor.id }) {
                activityWindow.restore(index - rows.startIndex, precedingRows: anchor.precedingRows, total: rows.count)
                activityRestoreTarget = anchor
                return
            }
        }
        activityWindow.latest()
        followLatest = true
    }

    /// Clear saved positions when the underlying timeline changes.
    private func discardActivitySearchRestore() {
        searchReadingAnchor = nil
        restoringSearch = false
        activityRestoreTarget = nil
        activityViewport.restoringOffset = false
    }

    /// Navigate after the refreshed activity rows have entered SwiftUI's view tree.
    private func requestActivityScroll(userInitiated: Bool = false, refreshReason: BuildTimingTrace.Marker? = nil) {
        guard !showActivitySearch, followLatest else { return }
        guard userInitiated || (!userScrolling && !activityScrollRequest.userInitiated) else { return }
        if !userInitiated { BuildTimingTrace.mark(.automaticScrollRequested) }
        if let refreshReason { BuildTimingTrace.mark(refreshReason) }
        BuildTimingTrace.mark(.activityScrollRequested)
        activityScrollRequest = ActivityScrollRequest(sequence: activityScrollRequest.sequence + 1,
                                                      userInitiated: userInitiated)
    }

    /// Discard pending presentation work when the inspector or activity context changes.
    private func cancelActivityRefresh() {
        activityRefreshTask?.cancel()
        activityRefreshTask = nil
        activityRefreshPending = false
        immediateActivityRefreshPending = false
    }

    /// Both an initial pass and a duration-driven continuation are active improvement stages.
    private var currentStageProgress: (name: String, detail: String)? {
        guard let progress = project.improvementProgress,
              let marker = [" · pass ", " · continuation "].compactMap({ progress.range(of: $0, options: .backwards) })
                .max(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        return (String(progress[..<marker.lowerBound]), String(progress[marker.lowerBound...].dropFirst(3)))
    }

    private var statusTitle: String {
        guard developmentActive else {
            return project.developmentDisplayStatus
        }
        if stopPending { return "Stopping" }
        if stopNeedsRetry { return "Stop unconfirmed" }
        if !ws.building { return "Preparing development" }
        if ws.approval != nil { return "Waiting for your input" }
        if ws.activeImprovementPass != nil || currentStageProgress != nil { return "Improving" }
        if ws.queuedImprovementPassCount > 0 && (feedProjection.evidence.routineOnly || project.improvementProgress?.hasSuffix(" remaining") == true) {
            return "Preparing improvement"
        }
        return "Building"
    }

    /// Prefer durable evidence and retain timeline-based warnings for older projects.
    private var hasCompletionActivityWarning: Bool {
        project.buildActivityWarning ?? (evidenceCurrent && feedProjection.evidence.failedSteps > 0)
    }

    private var statusIcon: (String, Color) {
        if stopNeedsRetry { return ("exclamationmark.circle.fill", BlueprintForm.warning) }
        if ws.approval != nil { return ("exclamationmark.circle.fill", BlueprintForm.warning) }
        if project.buildStatus.lowercased().hasPrefix("disconnected") { return ("wifi.slash", BlueprintForm.warning) }
        if project.buildStatus.contains("still active") { return ("clock.arrow.circlepath", BlueprintForm.warning) }
        if project.hasProgressRemaining && ["Completed", "Paused"].contains(project.buildStatus) {
            return ("arrow.forward.circle.fill", BlueprintForm.focus)
        }
        switch project.buildStatus.lowercased() {
        case "completed":
            return hasCompletionActivityWarning || project.taskOutcome.map { $0 != .complete } == true
                ? ("exclamationmark.triangle.fill", BlueprintForm.warning)
                : ("checkmark.circle.fill", BlueprintForm.success)
        case "failed", "errored": return ("exclamationmark.circle.fill", BlueprintForm.failure)
        case "interrupted", "paused", "cancelled", "canceled": return ("pause.circle.fill", BlueprintForm.warning)
        case "history unavailable": return ("exclamationmark.triangle", BlueprintForm.warning)
        case "not built": return ("hammer", .secondary)
        default: return ("circle.dotted", .secondary)
        }
    }

    var body: some View {
        let _ = BuildTimingTrace.mark(.buildBodyEvaluation)
        let report = developmentActive ? nil : BuildCompletionReport(project)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: compactHeight ? 7 : 12) {
                header(report: report)
                LiveBuildTokenUsage()
                let waitingCount = (project.developmentQueue ?? []).filter { $0.dispatching != true }.count
                if waitingCount > 0 {
                    let paused = project.developmentQueuePaused == true
                    Label("\(waitingCount) approved waiting" + (paused ? " · Paused" : ""), systemImage: paused ? "pause.circle" : "list.number")
                        .font(.caption.weight(.medium)).foregroundStyle(paused ? BlueprintForm.warning : BlueprintForm.secondaryText)
                        .help("Review the waiting development tasks using Queue above the conversation.")
                }
                if let draft = project.specificationDraft, draft.text != draft.original.text {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Label("Unsaved specification draft. Development uses saved files.", systemImage: "exclamationmark.circle")
                            .font(.caption).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Review draft") { ws.tab = "Specification" }
                            .font(.caption).buttonStyle(.borderless).fixedSize()
                    }
                }
                if !showActivitySearch {
                    BuildSpecialists(expanded: $showAgents, runActive: developmentActive, compactHeight: compactHeight) { id in
                        openActivitySearch(query: id)
                    }
                }
                if !showActivitySearch {
                    Button { showImprovementChecklist = true } label: {
                        let items = (project.improvementWorkItems ?? []).filter(\.isChecklistItem)
                        Label(items.isEmpty ? "Improvement checklist" : "Improvement checklist · \(items.filter { $0.status == .completed }.count) of \(items.count) done", systemImage: "checklist")
                            .font(.caption.weight(.medium))
                    }.buttonStyle(.plain).foregroundStyle(BlueprintForm.focus)
                    if !developmentActive { compactRoutineConfiguration }
                }
                if ws.building {
                    if ws.routineTiming != nil || currentStageProgress != nil || ws.activeImprovementPass != nil {
                        routines
                            .padding(compactHeight ? 7 : 10)
                            .background(BlueprintForm.focus.opacity(0.045), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
                            .overlay { RoundedRectangle(cornerRadius: BlueprintForm.radius).strokeBorder(BlueprintForm.focus.opacity(0.12)).allowsHitTesting(false) }
                    } else {
                        routines
                    }
                }
            }.padding(12)
            Divider()
            if showActivitySearch {
                BuildActivitySearchView(projectRoot: project.root, initialQuery: specialistSearch,
                                        onClose: closeActivitySearch, onOpenURL: ws.openArtifactLink)
            } else if restoringSearch {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if concurrentPlan {
                pausedActivity
            } else if !developmentActive && !hasFinalSummary
                && !BuildActivityFeed.hasVisibleEvents(project.events, excludingSummary: project.buildSummary) {
                emptyActivityState
            } else {
                activityFeed(report: report)
            }
            Divider()
            footer.padding(.horizontal, 14).padding(.vertical, 10)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onReceive(ws.activityCheckpoints) { id in
                if id == project.id { scheduleActivityRefresh() }
            }
            .onChange(of: project.events) { _, _ in
                // Restoring or trimming saved history can also change the regular project snapshot.
                scheduleActivityRefresh()
            }
            .onChange(of: project.buildHistoryDiscardedCount) { _, _ in
                scheduleActivityRefresh()
            }
            .onChange(of: project.buildSummary) { _, _ in
                scheduleActivityRefresh(immediate: true)
            }
            .onChange(of: developmentActive) { _, _ in
                cancelActivityRefresh()
                scheduleActivityRefresh(immediate: true)
            }
            .onChange(of: ws.buildStarted) { _, started in
                guard started != nil else { return }
                discardActivitySearchRestore()
                pendingRunStart = started
                cancelActivityRefresh()
                scheduleActivityRefresh(immediate: true)
            }
            .onChange(of: concurrentPlan) { _, paused in
                if paused { discardActivitySearchRestore() }
                if !paused {
                    activityWindow.latest()
                    followLatest = true
                }
            }
            .onChange(of: activityRefreshPaused) { _, paused in
                if paused {
                    cancelActivityRefresh()
                } else {
                    scheduleActivityRefresh(immediate: true)
                }
            }
            .onDisappear {
                cancelActivityRefresh()
                discardActivitySearchRestore()
                showActivitySearch = false
            }
            .sheet(isPresented: $showTemporaryStorage) {
                TemporaryStorageView(project: project).blueprintBlockingDialog("temporaryStorage").environment(ws)
            }
            .sheet(isPresented: $showImprovementChecklist) {
                ImprovementChecklistView(onDiscuss: onDiscussFinding).environment(ws)
            }
            .sheet(item: $readingReport) { message in
                FullMessageReader(message: message, query: nil, renderedText: Project.presentableDevelopmentReport(message.text),
                                  onOpenURL: ws.openArtifactLink, onDone: { readingReport = nil }).environment(ws)
            }
            .sheet(isPresented: Binding(get: { ws.retryReferenceReview != nil }, set: { presented in
                if !presented { ws.cancelRetryReferenceReview() }
            })) {
                if let review = ws.retryReferenceReview {
                    RetryReferenceReviewSheet(review: review)
                        .blueprintBlockingDialog("retry-reference-review").environment(ws)
                }
            }
            .alert("Start a new development session?", isPresented: $confirmSessionReset) {
                Button("Cancel", role: .cancel) {}
                Button("Reset session", role: .destructive) { ws.resetUnconfirmedSession() }
            } message: {
                Text("The previous request may have run. Verify that it has stopped before resetting the session. Its history remains available in Other Codex sessions. Resetting will not start a new turn. Choose Build when you are ready.")
            }
    }

    /// Present status and routine timing from the same completed report used by the feed.
    private func header(report: BuildCompletionReport?) -> some View {
        let breakdown = project.workbookCoverage.flatMap { coverage in
            coverage.terminal == nil ? nil : Workspace.WorkbookFollowUpBreakdown(rows: ws.workbookFollowUpRows(coverage))
        }
        let reviewAction = onWorkbook.flatMap { action in
            project.workbookCoverage.flatMap { coverage in
                !developmentActive && breakdown?.prefersReview(project: project, coverage: coverage) == true ? action : nil
            }
        }
        return VStack(alignment: .leading, spacing: compactHeight ? 5 : 9) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    statusHeading(reviewingEvidence: reviewAction != nil).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    headerAction(reviewAction: reviewAction).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    statusHeading(reviewingEvidence: reviewAction != nil)
                    headerAction(reviewAction: reviewAction)
                }
            }
            if developmentActive {
                BuildLiveStatus(compactHeight: compactHeight)
            }
            if let coverage = project.workbookCoverage, let onWorkbook {
                let followUps = ws.workbookShortcutFollowUps(for: coverage)
                let followUpSummary = followUps.isEmpty ? nil : "Scoped follow-up · " + followUps.joined(separator: "; ")
                Button(action: onWorkbook) {
                    HStack(spacing: 6) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(coverage.buildShortcutLabel)
                                if let breakdown {
                                    Text(breakdown.label)
                                    Text(Workspace.WorkbookFollowUpBreakdown.overlapHelp)
                                        .foregroundStyle(BlueprintForm.secondaryText)
                                }
                                if let followUpSummary {
                                    Text(followUpSummary)
                                        .foregroundStyle(BlueprintForm.secondaryText)
                                        .lineLimit(2)
                                }
                            }.fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "books.vertical")
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }.contentShape(Rectangle())
                }.buttonStyle(.borderless).font(.caption)
                    .accessibilityLabel([coverage.buildShortcutLabel, breakdown?.label, breakdown.map { _ in Workspace.WorkbookFollowUpBreakdown.overlapHelp }, followUpSummary].compactMap { $0 }.joined(separator: ". "))
                    .foregroundStyle(coverage.hasOutstandingWork && coverage.terminal != nil ? BlueprintForm.accent : BlueprintForm.secondaryText)
                    .help("Review workbook coverage and outstanding requirements")
            }
            if project.buildRevision != nil || project.pendingBuildRevision != nil {
                let pending = project.pendingBuildRevision
                let changed = project.buildRevision.map { $0 != ws.revision } ?? false
                let incomplete = !ws.artifactWarnings.isEmpty
                Button { showHandoffDetails.toggle() } label: {
                    HStack(spacing: 6) {
                        Label(pending != nil ? (incomplete ? "Awaiting build confirmation · scan incomplete" : "Awaiting build confirmation")
                              : incomplete ? "Project artifact scan incomplete" : changed ? (ws.building ? "Project artifacts changed since handoff. Files remain live." : "Project artifacts changed since last handoff.") : "Last observed artifacts match handoff",
                              systemImage: pending != nil ? "clock.badge.questionmark" : incomplete ? "exclamationmark.triangle" : changed ? "arrow.triangle.2.circlepath" : "checkmark.circle")
                            .fixedSize(horizontal: false, vertical: true).lineLimit(compactHeight ? 2 : nil)
                        Spacer(minLength: 0)
                        Image(systemName: "info.circle").accessibilityHidden(true)
                    }.contentShape(Rectangle())
                }.buttonStyle(.borderless).font(.caption)
                    .foregroundStyle(pending != nil || changed || incomplete ? BlueprintForm.warning : BlueprintForm.secondaryText)
                    .help("Handoff and current artifact fingerprints")
                    .accessibilityHint("Show exact artifact fingerprints and handoff details")
                    .popover(isPresented: $showHandoffDetails) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Handoff details").font(.headline).accessibilityAddTraits(.isHeader)
                        if let pending {
                            Text("Pending handoff: \(pending)").font(.caption.monospaced()).textSelection(.enabled)
                            Text("This revision has been prepared. Codex has not yet confirmed the new turn.")
                                .font(.caption).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Last confirmed handoff: \(project.buildRevision ?? "Not recorded")")
                            .font(.caption.monospaced()).textSelection(.enabled)
                        Text("Last observed: \(ws.revision)").font(.caption.monospaced()).textSelection(.enabled)
                        Text("These fingerprints describe observed project artifacts, including images and designs. The developer can read current files.")
                            .font(.caption).foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
                        if incomplete {
                            Text("\(ws.artifactWarnings.count) project \(ws.artifactWarnings.count == 1 ? "file is" : "files are") unavailable. See Specification or Designs for details.")
                                .font(.caption).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                        }
                    }.foregroundStyle(.primary).padding(14).frame(width: 270)
                }
            }
            if !developmentActive, let reason = project.buildEndReason ?? (project.buildStatus == "Interrupted" ? "The termination reason was not recorded for this run." : nil) {
                Label(reason, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(BlueprintForm.warning)
                    .lineLimit(3).help(reason).textSelection(.enabled)
            }
            if let note = project.historyNote {
                let displayedNote = project.buildStatus == "History unavailable" && project.buildSubmissionPending != true
                    ? (ws.connected ? "Previous development history could not be confirmed. Refresh history before continuing." : "Reconnect to confirm previous development history.")
                    : note
                Label(displayedNote, systemImage: "info.circle").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !developmentActive {
                if project.improvementTiming?.contains(" · minimum unmet · ") == true
                    || report?.routineResults.contains(where: { $0.contains(" · minimum unmet · ") }) == true {
                    Label("Routine minimum unmet", systemImage: "clock.badge.exclamationmark")
                        .font(.caption).foregroundStyle(BlueprintForm.warning)
                        .help(project.improvementTiming ?? "Review the recorded improvement results for the actual duration and reason.")
                } else if project.improvementTiming?.contains(" · minimum met · ") == true {
                    Label("Routine minimum met", systemImage: "clock.badge.checkmark")
                        .font(.caption).foregroundStyle(BlueprintForm.success)
                        .help(project.improvementTiming ?? "Review the recorded improvement results for the actual duration.")
                }
            }
            if !developmentActive, project.historyNote == nil, let reason = ws.developmentStartBlockReason(scoped: hasRetryableTask && retryIsScoped) {
                Text(reason).font(.caption).foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if ws.canResetUnconfirmedSession {
                Button("Start a new development session…") { confirmSessionReset = true }
                    .font(.caption).buttonStyle(.bordered)
                    .help("Reset the saved session only after verifying that the previous turn has stopped.")
            }
        }
    }

    /// Keep the authoritative state and its action prominent, allowing narrow inspectors to stack them.
    /// Distinguish a review-first general build from actionable work.
    private func statusHeading(reviewingEvidence: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if developmentActive && ws.approval == nil && !stopNeedsRetry {
                ProgressView().controlSize(.small).tint(BlueprintForm.focus).accessibilityHidden(true)
            } else {
                Image(systemName: statusIcon.0).foregroundStyle(statusIcon.1).font(.system(size: 17)).accessibilityHidden(true)
            }
            Text(reviewingEvidence ? "Evidence remaining" : statusTitle).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// Offer only a sanctioned next action for the current state.
    @ViewBuilder private func headerAction(reviewAction: (() -> Void)?) -> some View {
        if let reviewAction {
            VStack(alignment: .trailing, spacing: 6) {
                Button(Workspace.WorkbookFollowUpBreakdown.reviewTitle, action: reviewAction)
                    .blueprintPrimaryAction()
                developmentAction(reviewingEvidence: true)
            }
        } else {
            developmentAction(reviewingEvidence: false)
        }
    }

    /// Keep the existing start and recovery gates for deliberate continuation.
    @ViewBuilder private func developmentAction(reviewingEvidence: Bool) -> some View {
        if developmentActive {
            Button { Task { await ws.interrupt(plan: false) } } label: {
                Label(stopNeedsRetry ? "Retry Stop" : "Stop", systemImage: "stop.fill")
            }.disabled(stopPending)
                .help(stopNeedsRetry ? "Retry the interrupt request while the previous turn remains unconfirmed." : "Stop development and cancel further improvement turns.")
        } else if !ws.connected || ws.loginPending || ws.signingIn {
            if ws.loginPending {
                Button("Cancel sign-in") { Task { await ws.cancelSignIn() } }.disabled(ws.signingIn)
                    .help("Finish sign-in in your browser or cancel it to reconnect.")
            } else if ws.signingIn || ws.status == "Connecting…" {
                ProgressView().controlSize(.small).accessibilityLabel(ws.signingIn ? "Opening sign-in" : "Connecting")
            } else if ws.status == "Sign in with ChatGPT" {
                Button("Sign in") { Task { await ws.signIn() } }.blueprintPrimaryAction().disabled(ws.busy)
            } else {
                Button("Reconnect") { Task { await ws.connect() } }.blueprintPrimaryAction().disabled(ws.busy)
            }
        } else if ws.developmentHistoryNeedsReview {
            if ws.connected && project.buildThread != nil {
                Button("Refresh history") { Task { await ws.reconcile() } }
                    .blueprintPrimaryAction().disabled(ws.busy)
                    .help("Check that the previous development turn has stopped before continuing.")
            } else {
                Button("Reconnect") { Task { await ws.connect() } }
                    .blueprintPrimaryAction().disabled(ws.busy)
            }
        } else if hasRetryableTask {
            Button(project.hasProgressRemaining ? "Continue task" : "Retry requested task") { Task { await ws.retryDevelopmentTask() } }
                .blueprintPrimaryAction().disabled(!ws.canStartDevelopmentFromUI(scoped: retryIsScoped))
                .help(ws.developmentStartBlockReason(scoped: retryIsScoped) ?? retryHelp)
        } else if reviewingEvidence {
            Button {
                Task { await ws.requestSpecificationBuild() }
            } label: {
                Label(ws.hasWaitingDevelopmentTasks ? "Queue build" : "Run general build again",
                      systemImage: ws.hasWaitingDevelopmentTasks ? "list.bullet" : "arrow.clockwise")
            }.buttonStyle(.bordered).controlSize(.small).font(.caption)
                .disabled(!ws.canRequestSpecificationBuildFromUI)
                .help(ws.hasWaitingDevelopmentTasks ? "Approve a specification build at the end of the waiting queue." : ws.developmentStartBlockReason() ?? Workspace.WorkbookFollowUpBreakdown.manualHelp)
        } else {
            Button(specificationBuildTitle) {
                Task { await ws.requestSpecificationBuild() }
            }.blueprintPrimaryAction().disabled(!ws.canRequestSpecificationBuildFromUI)
                .help(ws.hasWaitingDevelopmentTasks ? "Approve a specification build at the end of the waiting queue." : ws.developmentStartBlockReason() ?? (project.hasSpecificationWorkRemaining ? "Continue from the current specification and its outstanding requirements, preserving completed work and evidence." : "Start development from the current project handoff."))
        }
    }

    /// Distinguish a general build from the previous focused task or manually started routine.
    private var specificationBuildTitle: String {
        if ws.hasWaitingDevelopmentTasks { return "Queue build" }
        if project.hasSpecificationWorkRemaining { return "Continue development" }
        if project.buildThread == nil { return "Build" }
        if project.developmentTaskRun?.brief != nil || feedProjection.evidence.routineOnly || feedProjection.evidence.skippedAutomaticRoutines { return "Build specification" }
        return "Continue development"
    }

    /// Describe the actual available action when no recorded activity or completion report exists.
    @ViewBuilder private var emptyActivityState: some View {
        if ws.canResetUnconfirmedSession {
            InspectorEmptyState(title: "Verify the previous session", icon: "exclamationmark.triangle",
                description: "Check Other Codex sessions before resetting the saved development session.")
        } else if ws.developmentHistoryNeedsReview {
            if project.buildStatus.contains("still active") {
                InspectorEmptyState(title: "Previous turn is active", icon: "clock.arrow.circlepath",
                    description: "Wait for the previous development turn to stop and refresh history before continuing.")
            } else {
                InspectorEmptyState(title: "Development history unavailable", icon: "exclamationmark.triangle",
                    description: "Refresh history or reconnect to confirm that the previous development turn has stopped.")
            }
        } else if !ws.connected {
            InspectorEmptyState(title: "Connect to start development", icon: "wifi.slash",
                description: "Reconnect your managed ChatGPT account before starting a build.")
        } else if let reason = ws.developmentStartBlockReason() {
            InspectorEmptyState(title: "Development unavailable", icon: "info.circle", description: reason)
        } else {
            InspectorEmptyState(title: "Ready to build", icon: "hammer",
                description: ws.hasWaitingDevelopmentTasks ? "Choose Queue build to add development from the current specification to your waiting tasks." : "Choose Build to start a development session using your current specification.")
        }
    }

    private var routines: some View {
        VStack(alignment: .leading, spacing: compactHeight ? 4 : 7) {
            if feedProjection.evidence.skippedAutomaticRoutines {
                Label("Task only · automatic routines skipped", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
            } else if let progress = project.improvementProgress, !progress.isEmpty {
                if let pass = ws.activeImprovementPass {
                    Text(pass.routine.name).font(.callout.weight(.semibold)).lineLimit(2).help(pass.routine.name)
                        .accessibilityLabel(pass.routine.name)
                    let stage = pass.continuation > 0 ? "\(pass.total)/\(pass.total) passes complete · continuation \(pass.continuation)" : "Pass \(pass.number) of \(pass.total) · \(pass.number - 1) complete"
                    let queued = ws.queuedImprovementPassCount
                    Text(stage + (queued > 0 ? " · \(queued) queued" : ""))
                        .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
                } else if let stage = currentStageProgress {
                    Text(stage.name).font(.callout.weight(.semibold)).lineLimit(2).help(stage.name)
                        .accessibilityLabel(stage.name)
                    let detail = stage.detail.components(separatedBy: " · ").first ?? stage.detail
                    if detail.hasPrefix("continuation "), let timing = ws.routineTiming, timing.routine.name == stage.name {
                        let total = min(5, max(1, timing.routine.passes))
                        Text("Configured passes completed: \(total) of \(total)").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                    }
                    Text(detail.capitalized).font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(progress).font(.caption).foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
            if project.improvementProgress?.isEmpty != false && !feedProjection.evidence.skippedAutomaticRoutines {
                Text(automaticPlanLabel).font(.caption.weight(automaticPlan.minimumMinutes > 0 ? .semibold : .regular))
                    .foregroundStyle(automaticPlan.minimumMinutes > 0 ? BlueprintForm.focus : BlueprintForm.secondaryText)
                    .fixedSize(horizontal: false, vertical: true).help(automaticPlanHelp)
            }
            if let timing = ws.routineTiming {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let elapsed = timing.elapsed()
                    let remaining = max(0, timing.target - elapsed)
                    VStack(alignment: .leading, spacing: compactHeight ? 3 : 5) {
                        timingValue("Observed active work", seconds: elapsed)
                        if timing.target > 0 {
                            ProgressView(value: min(elapsed, timing.target), total: timing.target)
                                .tint(BlueprintForm.focus).accessibilityLabel("Elapsed active time toward minimum")
                                .accessibilityValue("\(ImprovementTiming.format(elapsed)) of \(ImprovementTiming.format(timing.target))")
                            if remaining > 0 {
                                HStack(spacing: 4) {
                                    Text("Goal \(ImprovementTiming.format(timing.target))")
                                    Spacer(minLength: 2)
                                    Text("\(ImprovementTiming.format(ceil(remaining))) left")
                                }.font(.caption2.monospacedDigit()).foregroundStyle(BlueprintForm.secondaryText)
                                    .accessibilityElement(children: .combine)
                            }
                            if stopPending || stopNeedsRetry {
                                Text("Timer paused until Stop is confirmed.").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                            } else if ws.approval != nil {
                                Text("Waiting for input · timer paused").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                            } else if remaining == 0 {
                                let pass = ws.activeImprovementPass
                                Text(pass.map { $0.number < $0.total } == true ? "Minimum reached · configured passes continue" : "Minimum reached · current work and verification continue")
                                    .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.focus)
                            } else if !compactHeight && (ws.activeImprovementPass?.continuation ?? 0) > 0 {
                                Text("Configured passes finished. Discovering and implementing further improvements until the minimum.")
                                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.help("Observed active development time. Approval waits and time between turns are excluded.")
                }
            } else if let result = project.improvementTiming {
                if project.buildStatus == "Interrupted" && result.contains(" · minimum unmet · ") {
                    Text("Stopped · minimum unmet").font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.warning)
                }
                Text(result).font(.caption).foregroundStyle(BlueprintForm.secondaryText).lineLimit(3).help(result)
                    .accessibilityLabel(result)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Keep routine configuration accessible without reserving an inactive progress card.
    private var compactRoutineConfiguration: some View {
        HStack(alignment: .top, spacing: 6) {
            Label(automaticPlanLabel, systemImage: "arrow.triangle.2.circlepath")
                .font(.caption.weight(automaticPlan.minimumMinutes > 0 ? .semibold : .regular))
                .foregroundStyle(automaticPlan.minimumMinutes > 0 ? BlueprintForm.focus : BlueprintForm.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Configure…", action: onConfigure).buttonStyle(.borderless).font(.caption).disabled(ws.busy)
                .accessibilityLabel("Configure improvement routines")
        }.help(automaticPlanHelp)
    }

    private var automaticPlanLabel: String {
        automaticPlan.passes > 0 && !developmentActive ? "After build: \(automaticPlan.summary)" : automaticPlan.summary
    }

    /// Explain the next general build's opt-in duration policy, separate from the status of a previous run.
    private var automaticPlanHelp: String {
        guard automaticPlan.passes > 0 else { return "Run a configured routine manually when you need it." }
        return "Scheduled after a successful general build or a confirmed incremental specification result. A minimum sums the configured active-time targets; timed work continues to the minimum unless interrupted or blocked by the runtime. Use Build task in chat for a single task without automatic routines."
    }

    /// Label measured duration separately from the progress of the development work itself.
    private func timingValue(_ title: String, seconds: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            Text(ImprovementTiming.format(seconds)).monospacedDigit().fixedSize()
        }.font(.caption).foregroundStyle(BlueprintForm.secondaryText).accessibilityElement(children: .combine)
    }

    /// Keep the recorded result, routine outcomes and latest agent update together, even without agent prose.
    private func completionCard(_ report: BuildCompletionReport) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(report.historyUnconfirmed ? "Last recorded report" : report.status == "Completed" ? "Completion report" : "Run report")
                    .font(.callout.weight(.semibold)).foregroundStyle(BlueprintForm.focus)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                BlueprintCopyButton(title: "Copy completion report", text: report.clipboardText + "\n\n" + evidenceReportText, iconOnly: true)
                    .buttonStyle(.borderless).disabled(!evidenceCurrent)
            }
            Label(statusTitle, systemImage: statusIcon.0).font(.callout.weight(.medium))
                .foregroundStyle(statusIcon.1)
            if let reason = report.endReason {
                Text(reason).font(.caption).foregroundStyle(BlueprintForm.warning)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let outcome = report.taskOutcome {
                if report.status == "Completed", outcome != .complete {
                    Text("Turn completed").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                } else if report.status != "Completed", report.status != statusTitle {
                    Text("Development status: " + report.status).font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                }
                let deliveryLabel = report.deliveryLabel ?? outcome.label
                if statusTitle != deliveryLabel {
                    Text(deliveryLabel).font(.caption.weight(.medium)).foregroundStyle(outcome == .complete || report.hasProgressRemaining ? BlueprintForm.secondaryText : BlueprintForm.warning)
                }
                if outcome == .complete {
                    Text("Review the recorded evidence and agent update to confirm delivery.")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                } else if report.hasSpecificationWorkRemaining {
                    Text(report.hasProgressRemaining ? "The turn made progress. Continue development from the current specification and outstanding requirements." : report.noWorkRecorded ? "No successful work activity was recorded. Review the result before continuing development from the current specification." : "Requirements remain. Continue development from the current specification after reviewing the recorded result.")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                } else if report.hasProgressRemaining {
                    Text(hasRetryableTask ? "The task made progress. Continue its remaining approved work, or start development from the specification." : "The task made progress. Review its result and continue development from the current specification.")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                } else {
                    Text(report.unsupportedCompletionClaim
                         ? "The agent declared completion, but no successful work activity was recorded for the task turn. Review the report before continuing."
                         : report.noWorkRecorded ? "No successful work activity was recorded. Retry the original request in a fresh development session."
                         : outcome == .unconfirmed ? "Blueprint has no confirmed task delivery report. Review the activity and outstanding requirements before continuing."
                         : "The agent reported outstanding work. Review its report before retrying the original request.")
                        .font(.caption).foregroundStyle(BlueprintForm.warning)
                }
            }
            if report.status == "Completed", hasCompletionActivityWarning {
                Text(Project.activityWarningDetail)
                    .font(.caption).foregroundStyle(BlueprintForm.warning)
            }
            if report.historyUnconfirmed {
                Text("Current development history is unconfirmed.")
                    .font(.caption).foregroundStyle(BlueprintForm.warning)
            }
            if let timing = project.improvementTiming ?? report.timing {
                Text(timing.replacingOccurrences(of: " · minimum reached · minimum met · ", with: " · "))
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText).textSelection(.enabled).help(timing)
            }
            if let summary = report.summary {
                HStack {
                    Text("Latest agent update").font(.callout.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
                    Spacer()
                    BlueprintCopyButton(title: "Copy agent update", text: summary, iconOnly: true).buttonStyle(.borderless)
                }
                reportNarrative(summary)
            } else {
                Text("No agent summary was recorded.").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
            }
            Divider()
            if let brief = project.developmentTaskRun?.brief ?? project.legacyRetryBrief {
                DisclosureGroup("Requested scope") {
                    MarkdownView(text: brief, typography: .compact).equatable()
                    BlueprintCopyButton(title: "Copy requested scope", text: brief).font(.caption).buttonStyle(.borderless)
                }.font(.caption)
            }
            if let turnCounts = report.turnCounts {
                Text("Recorded improvement turns: " + turnCounts).font(.caption).foregroundStyle(BlueprintForm.secondaryText)
            }
            if evidenceCurrent, feedProjection.evidence.skippedAutomaticRoutines {
                Text("Task only · automatic routines were skipped.").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
            }
            if !report.routineResults.isEmpty {
                DisclosureGroup("Recorded improvement results (\(report.routineResults.count))") {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(report.routineResults.enumerated()), id: \.offset) { _, result in
                            Text(result).font(.caption).textSelection(.enabled)
                        }
                    }.padding(.vertical, 5)
                }.font(.caption)
            }
            if evidenceCurrent, !feedProjection.evidence.namedPaths.isEmpty {
                DisclosureGroup("Named changed paths (\(feedProjection.evidence.namedPaths.count))") {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Paths named in completed file-change records, including deletions.")
                            .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(feedProjection.evidence.namedPaths.sorted(), id: \.self) { path in
                                    let displayPath = path.hasPrefix(project.root + "/") ? String(path.dropFirst(project.root.count + 1)) : path
                                    Text(displayPath).font(.caption.monospaced()).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true).help(path)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 160)
                        BlueprintCopyButton(title: "Copy named paths", text: feedProjection.evidence.namedPaths.sorted().joined(separator: "\n"))
                            .font(.caption).buttonStyle(.borderless)
                    }.padding(.vertical, 5)
                }.font(.caption)
            }
        }.environment(\.openURL, OpenURLAction { ws.openArtifactLink($0) ? .handled : .systemAction })
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(BlueprintForm.focus.opacity(0.055), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
            .padding(.top, 10)
    }

    /// Keep unusually long reports in the existing paginated reader while preserving exact copying.
    private func reportNarrative(_ summary: String) -> some View {
        let narrative = Project.presentableDevelopmentReport(summary)
        let preview = MarkdownBlocks.activePreview(narrative)
        return VStack(alignment: .leading, spacing: 8) {
            if preview.truncated {
                Button {
                    readingReport = Message(role: "development", text: summary)
                } label: {
                    Label("Open full report", systemImage: "doc.text.magnifyingglass")
                }.buttonStyle(.bordered).font(.caption)
                    .help("Read the complete recorded report in a separate reader")
            }
            if developmentActive {
                Text(InlineMarkdown.parse(preview.text)).font(.callout).lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                MarkdownView(text: preview.truncated ? preview.text : narrative, typography: .compact).equatable()
            }
        }
    }

    /// Display the bounded activity window and its completed report.
    private func activityFeed(report: BuildCompletionReport?) -> some View {
        BuildTimingTrace.mark(.activityFeedEvaluation)
        let rows = activityRows(includingEarlier: showEarlierActivity)
        let range = activityWindow.range(total: rows.count)
        let displayedRange = (range.lowerBound + rows.startIndex)..<(range.upperBound + rows.startIndex)
        let atLatest = range.upperBound == rows.count
        // Touching the timeline or scrolling within the live tail does not create a reading position.
        let tracksReadingPosition = !followLatest || activityRestoreTarget != nil
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if !evidenceCurrent {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Updating recorded activity…").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                        Spacer()
                    }.padding(.horizontal, 14).padding(.vertical, 10)
                } else if compactHeight { compactRunEvidence(proxy) }
                else { runEvidence(proxy) }
                HStack {
                    Picker("Activity detail", selection: $activityMode) {
                        ForEach(ActivityMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
                        .accessibilityLabel("Activity detail")
                        .accessibilityHint("Updates groups successful inspections. All activity shows every recorded row.")
                        .help("Updates groups successful inspections. All activity shows every recorded row.")
                    Spacer(minLength: 4)
                    Button {
                        openActivitySearch()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }.buttonStyle(.borderless).help("Find in recorded build activity (⌘⌥F)")
                        .accessibilityLabel("Find in build activity")
                        .keyboardShortcut("f", modifiers: [.command, .option])
                    if !followLatest || !atLatest || hasFinalSummary || concurrentPlan {
                        Button { jumpToLatestActivity() } label: {
                            Label(hasFinalSummary ? "Summary" : "Latest", systemImage: hasFinalSummary ? "doc.text" : "arrow.down.to.line")
                        }.buttonStyle(.borderless).font(.caption)
                    }
                }.padding(.horizontal, 14).padding(.vertical, 8)
                Divider()
                if ws.project?.buildHistoryTrimmed == true {
                    Text("Showing retained activity. Older records were removed.")
                        .font(.caption2).foregroundStyle(BlueprintForm.secondaryText)
                        .padding(.horizontal, 14).padding(.top, 6)
                }
                ScrollView {
                    // The explicit activity window bounds row creation without lazy scroll-placement churn.
                    buildActivityRows {
                        if range.lowerBound > 0 {
                            Button("Earlier activity") {
                                shiftActivity(older: true, rows: rows, proxy: proxy)
                            }.buttonStyle(.bordered).frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        ForEach(rows[displayedRange].map { PresentedActivityRow(id: feedProjection.presentationID(for: $0.id), row: $0) }) { row in
                            activityRow(row)
                                .background {
                                    if tracksReadingPosition {
                                        GeometryReader { geometry in
                                            Color.clear.preference(key: BuildActivityRowFrames.self,
                                                                   value: [row.id: geometry.frame(in: .named("buildActivityContent"))])
                                        }
                                    }
                                }
                                .id(row.id)
                        }
                        if !atLatest {
                            Button("Newer activity") {
                                shiftActivity(older: false, rows: rows, proxy: proxy)
                            }.buttonStyle(.bordered).frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        if atLatest {
                            if let report {
                                // The anchor remains short even when report contents or disclosures grow.
                                Color.clear.frame(height: 1).id("summary").accessibilityHidden(true)
                                completionCard(report)
                            } else if let summary = project.buildSummary, !summary.isEmpty {
                                DisclosureGroup(ws.startingBuild && !ws.building ? "Previous completed turn update" : "Latest completed turn update") {
                                    reportNarrative(summary).padding(.top, 6)
                                }.font(.callout.weight(.medium)).padding(12)
                                    .environment(\.openURL, OpenURLAction { ws.openArtifactLink($0) ? .handled : .systemAction })
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(BlueprintForm.focus.opacity(0.055), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
                                    .padding(.top, 10).id("intermediate-summary")
                            }
                            LiveBuildAgentResponse()
                            if ws.hasCommandOutput {
                                DisclosureGroup("Live command output", isExpanded: $liveOutputExpanded) {
                                    if liveOutputExpanded { LiveBuildCommandOutput() }
                                }.font(.callout).padding(.vertical, 8)
                                    .onChange(of: liveOutputExpanded) { _, expanded in
                                        if expanded { followLatest = false }
                                    }
                            }
                        }
                        Color.clear.frame(height: 1).id("latest")
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                        .coordinateSpace(name: "buildActivityContent")
                }
                .scrollPosition($activityPosition)
                .onPreferenceChange(BuildActivityRowFrames.self) { frames in
                    activityViewport.frames = frames
                    guard let target = activityRestoreTarget, let offset = target.scrollOffset(in: frames) else { return }
                    activityRestoreTarget = nil
                    let viewport = activityViewport.visibleRect
                    activityViewport.restoringOffset = viewport.isEmpty || abs(viewport.minY - offset) > 0.5
                    if activityViewport.restoringOffset {
                        activityPosition.scrollTo(y: offset)
                    }
                }
                .defaultScrollAnchor(followLatest && !hasFinalSummary && !concurrentPlan ? .bottom : nil, for: .initialOffset)
                .defaultScrollAnchor(followLatest && !userScrolling && !hasFinalSummary && !concurrentPlan ? .bottom : nil, for: .sizeChanges)
                .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { previous, current in
                    BuildTimingTrace.viewport(previousY: previous.contentOffset.y, currentY: current.contentOffset.y,
                                              viewportBottom: current.visibleRect.maxY, contentHeight: current.contentSize.height)
                    activityViewport.visibleRect = current.visibleRect
                    guard activityRestoreTarget == nil else { return }
                    if activityViewport.restoringOffset {
                        if previous.visibleRect.minY != current.visibleRect.minY {
                            activityViewport.restoringOffset = false
                        }
                        return
                    }
                    let next = atLatest && BlueprintScrollFollow.update(from: previous, to: current, following: followLatest, userScrolling: userScrolling)
                    if next != followLatest {
                        BuildTimingTrace.mark(.followLatestWrite)
                        followLatest = next
                    }
                }
                .onScrollPhaseChange { _, phase, context in
                    switch phase {
                    case .tracking: BuildTimingTrace.mark(.scrollTracking)
                    case .interacting: BuildTimingTrace.mark(.scrollInteracting)
                    case .decelerating: BuildTimingTrace.mark(.scrollDecelerating)
                    case .animating: BuildTimingTrace.mark(.scrollAnimating)
                    case .idle: BuildTimingTrace.mark(.scrollIdle)
                    @unknown default: break
                    }
                    if userScrolling && phase == .idle {
                        followLatest = atLatest && BlueprintScrollFollow.nearEnd(context.geometry)
                    }
                    let scrolling = phase == .tracking || phase == .interacting || phase == .decelerating
                    if scrolling { activityViewport.restoringOffset = false }
                    userScrolling = scrolling
                }
                .onChange(of: followLatest) { _, value in
                    if value { activityWindow.latest() }
                    else { activityWindow.freeze(total: rows.count) }
                }
                .onChange(of: rows.count) { previous, _ in
                    if !followLatest { activityWindow.freeze(total: previous) }
                }
                .onChange(of: activityMode) { _, _ in
                    activityWindow.latest()
                    followLatest = true
                    requestActivityScroll()
                }
                .onAppear {
                    BuildTimingTrace.mark(.activityFeedAppearance)
                    scheduleActivityRefresh(immediate: true)
                }
                .onDisappear {
                    userScrolling = false
                    activityViewport.frames = [:]
                    activityViewport.visibleRect = .zero
                    activityViewport.restoringOffset = false
                    activityPosition = ScrollPosition()
                }
                .onChange(of: activityScrollRequest.sequence) { _, _ in
                    let userInitiated = activityScrollRequest.userInitiated
                    activityScrollRequest.userInitiated = false
                    guard followLatest, !showActivitySearch, userInitiated || !userScrolling else { return }
                    if hasFinalSummary {
                        BuildTimingTrace.mark(.activityScrollToSummary)
                        proxy.scrollTo("summary", anchor: .top)
                    } else {
                        BuildTimingTrace.mark(.activityScrollToLatest)
                        proxy.scrollTo("latest", anchor: .bottom)
                    }
                }
                .onChange(of: ws.hasCommandOutput) { _, available in
                    if !available { liveOutputExpanded = false }
                }
            }
        }
    }

    /// Keep the ordinary stack on the default path and wrap the same layout only for tracing.
    @ViewBuilder private func buildActivityRows<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if BuildTimingTrace.tracesReentry {
            TracedBuildRowsLayout {
                VStack(alignment: .leading, spacing: 0, content: content)
            }
        } else {
            VStack(alignment: .leading, spacing: 0, content: content)
        }
    }

    /// Record development normally while avoiding simultaneous native timeline and planning layout updates.
    private var concurrentPlan: Bool {
        ws.building && (ws.startingPlan || ws.planning || ws.imageGenerating)
    }

    /// Unmount the live timeline during a concurrent response, retaining saved activity and search.
    private var pausedActivity: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Development activity continues", systemImage: "clock.arrow.circlepath")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Text("The timeline resumes when your planning or image request finishes. You can still search saved activity.")
                .font(.callout).foregroundStyle(BlueprintForm.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            BuildSavedActivityCount()
            if feedProjection.hasRunBoundary {
                let evidence = feedProjection.evidence
                Text("Last timeline counts: \(evidence.changeRecords) file-change events, \(evidence.completedCommands) completed commands, \(evidence.failedSteps) failures")
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { openActivitySearch() } label: {
                Label("Find saved activity", systemImage: "magnifyingglass")
            }.buttonStyle(.bordered).keyboardShortcut("f", modifiers: [.command, .option])
                .help("Find saved build activity (⌘⌥F)")
            Spacer(minLength: 0)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Offer visible evidence of actual edits and verification, rather than equating elapsed time with product progress.
    private func runEvidence(_ proxy: ScrollViewProxy) -> some View {
        let evidence = feedProjection.evidence
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(evidenceScopeTitle).font(.caption.weight(.semibold)).foregroundStyle(BlueprintForm.secondaryText)
                Spacer(minLength: 4)
                if !feedProjection.earlierGroups.isEmpty {
                    Button {
                        toggleEarlierActivity(proxy)
                    } label: {
                        Label(showEarlierActivity ? "Hide earlier" : "Earlier runs", systemImage: "clock.arrow.circlepath")
                    }.buttonStyle(.borderless).font(.caption)
                }
            }
            HStack(spacing: 8) {
                evidenceMetric("File-change events", count: evidence.changeRecords, icon: "doc.badge.gearshape", tint: BlueprintForm.focus, offset: evidence.lastChangeOffset, proxy: proxy)
                evidenceMetric("Completed commands", count: evidence.completedCommands, icon: "terminal", tint: BlueprintForm.success, offset: evidence.lastCommandOffset, proxy: proxy)
                evidenceMetric("Recorded failures", count: evidence.failedSteps, icon: "exclamationmark.circle", tint: evidence.failedSteps > 0 ? BlueprintForm.failure : .secondary, offset: feedProjection.lastFailureOffset, proxy: proxy)
            }
            recognizedChecks(evidence, proxy: proxy)
            if developmentActive, let detail = evidence.lastChangeDetail {
                Text("Latest change: \(detail)").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                    .lineLimit(1).help(detail)
            }
        }.padding(.horizontal, 14).padding(.top, 10)
            .help(evidenceReportText)
    }

    /// Preserve the three jump targets and earlier-history action in one line when space is limited.
    private func compactRunEvidence(_ proxy: ScrollViewProxy) -> some View {
        let evidence = feedProjection.evidence
        return VStack(alignment: .leading, spacing: 3) {
            if ws.startingBuild && !ws.building {
                Text(evidenceScopeTitle).font(.caption2.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
            }
            HStack(spacing: 8) {
                compactEvidenceMetric("File-change events", shortTitle: "Changes", count: evidence.changeRecords, icon: "doc.badge.gearshape", tint: BlueprintForm.focus, offset: evidence.lastChangeOffset, proxy: proxy)
                compactEvidenceMetric("Completed commands", shortTitle: "Commands", count: evidence.completedCommands, icon: "terminal", tint: BlueprintForm.success, offset: evidence.lastCommandOffset, proxy: proxy)
                compactEvidenceMetric("Recorded failures", shortTitle: "Failures", count: evidence.failedSteps, icon: "exclamationmark.circle", tint: evidence.failedSteps > 0 ? BlueprintForm.failure : .secondary, offset: feedProjection.lastFailureOffset, proxy: proxy)
                Spacer(minLength: 2)
                if !feedProjection.earlierGroups.isEmpty {
                    Button {
                        toggleEarlierActivity(proxy)
                    } label: {
                        Image(systemName: showEarlierActivity ? "chevron.up" : "clock.arrow.circlepath")
                    }.buttonStyle(.borderless).help(showEarlierActivity ? "Hide earlier runs" : "Show earlier runs")
                        .accessibilityLabel(showEarlierActivity ? "Hide earlier runs" : "Show earlier runs")
                }
            }
            recognizedChecks(evidence, proxy: proxy)
        }.padding(.horizontal, 14).padding(.top, 8).font(.caption)
            .help(evidenceReportText)
    }

    /// Show verification totals for recognized checks in either evidence layout.
    @ViewBuilder private func recognizedChecks(_ evidence: BuildRunEvidence, proxy: ScrollViewProxy) -> some View {
        if let summary = evidence.verificationSummary {
            evidenceAction("Confirmed verification commands", count: evidence.completedChecks, offset: evidence.lastCheckOffset, proxy: proxy) {
                Label(summary, systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(evidence.completedChecks > 0 ? BlueprintForm.focus : BlueprintForm.secondaryText)
            }
        }
    }

    /// A narrow, accessible evidence counter retains the same event-navigation behavior as the full card.
    private func compactEvidenceMetric(_ title: String, shortTitle: String, count: Int, icon: String, tint: Color, offset: Int?, proxy: ScrollViewProxy) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Label("\(count)", systemImage: icon).font(.caption.weight(.semibold).monospacedDigit()).fixedSize()
                if offset != nil {
                    Spacer(minLength: 1)
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            Text(shortTitle).font(.caption2).lineLimit(1).minimumScaleFactor(0.85)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(tint).padding(.horizontal, 5).padding(.vertical, 4)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
        return evidenceAction(title, count: count, offset: offset, proxy: proxy) { content }
    }

    /// Include the same scoped, recorded evidence in the copied completion report.
    private var evidenceReportText: String {
        guard evidenceCurrent else { return "Recorded activity is updating." }
        let evidence = feedProjection.evidence
        let skipped = evidence.skippedAutomaticRoutines ? " Automatic routines skipped for this request." : ""
        return "\(evidenceScopeTitle): \(evidence.changeRecords) completed file-change events, \(evidence.namedPaths.count) named paths, \(evidence.completedCommands) completed command records, \(evidence.recognizedChecks) recognized checks with \(evidence.completedChecks) confirmed successful, \(evidence.failedSteps) failure records. Counts describe available tool records; file changes made through commands may lack separate change records.\(skipped)"
    }

    /// Keep earlier evidence clearly labeled until a new run adds its own boundary.
    private var evidenceScopeTitle: String {
        guard feedProjection.hasRunBoundary else { return ws.project?.buildHistoryTrimmed == true ? "Retained activity" : "Recorded activity" }
        return ws.startingBuild && !ws.building ? "Last recorded run" : "Recorded in this run"
    }

    /// Jump to the exact recorded event that supports each evidence count.
    private func evidenceMetric(_ title: String, count: Int, icon: String, tint: Color, offset: Int?, proxy: ScrollViewProxy) -> some View {
        evidenceAction(title, count: count, offset: offset, proxy: proxy) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Label("\(count)", systemImage: icon).font(.headline.monospacedDigit()).foregroundStyle(tint)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if offset != nil {
                        Spacer(minLength: 1)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(tint).accessibilityHidden(true)
                    }
                }
                Text(title).font(.caption).foregroundStyle(BlueprintForm.secondaryText).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(8).frame(minHeight: 52, alignment: .topLeading)
                .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
    }

    /// Unavailable jump targets are readable static metrics rather than faded disabled controls.
    @ViewBuilder private func evidenceAction<Content: View>(_ title: String, count: Int, offset: Int?, proxy: ScrollViewProxy,
                                                            @ViewBuilder content: () -> Content) -> some View {
        if let offset {
            Button {
                followLatest = false
                let groups = showEarlierActivity ? feedProjection.groups[...] : feedProjection.currentGroups
                // A completed command may be collapsed inside an inspection group. Reveal it first.
                if activityMode == .updates,
                   let group = groups.first(where: { $0.inspection && $0.entries.contains(where: { $0.offset == offset }) }) {
                    expandedInspectionGroups.insert(group.id)
                }
                let rows = activityRows(includingEarlier: showEarlierActivity)
                let savedTarget = BuildActivityDisplayRow.ID.event(offset)
                if let index = rows.firstIndex(where: { $0.id == savedTarget }) {
                    let target = feedProjection.presentationID(for: savedTarget)
                    activityWindow.reveal(index - rows.startIndex, total: rows.count)
                    activityWindow.freeze(total: rows.count)
                    DispatchQueue.main.async { proxy.scrollTo(target, anchor: .center) }
                }
            } label: { content() }
                .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue("\(count)")
                .help("Jump to latest recorded \(title.lowercased())")
        } else {
            content().accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue("\(count)")
                .help("No recorded \(title.lowercased())")
        }
    }

    /// Resume following from any activity page and reveal the latest status or final summary.
    private func jumpToLatestActivity() {
        followLatest = true
        activityWindow.latest()
        requestActivityScroll(userInitiated: true)
    }

    /// Move through bounded pages while keeping a shared activity row in view.
    private func shiftActivity(older: Bool, rows: ArraySlice<BuildActivityDisplayRow>, proxy: ScrollViewProxy) {
        guard let index = activityWindow.slide(older: older, total: rows.count) else { return }
        followLatest = false
        let target = feedProjection.presentationID(for: rows[rows.startIndex + index].id)
        DispatchQueue.main.async { proxy.scrollTo(target, anchor: older ? .top : .bottom) }
    }

    /// Open the most recent earlier run or return to the current activity tail.
    private func toggleEarlierActivity(_ proxy: ScrollViewProxy) {
        showEarlierActivity.toggle()
        activityWindow.latest()
        if showEarlierActivity {
            let rows = activityRows(includingEarlier: true)
            let earlierCount = feedProjection.earlierRowCount(compact: activityMode == .updates,
                                                             expanded: expandedInspectionGroups)
            if earlierCount > 0 {
                let index = earlierCount - 1
                followLatest = false
                activityWindow.reveal(index, total: rows.count)
                activityWindow.freeze(total: rows.count)
                let target = feedProjection.presentationID(for: rows[index].id)
                DispatchQueue.main.async { proxy.scrollTo(target, anchor: .center) }
            }
        } else {
            followLatest = true
            requestActivityScroll()
        }
    }

    /// Keep inspection summaries grouped and expose expanded events as individual feed rows.
    private func activityRows(includingEarlier: Bool) -> ArraySlice<BuildActivityDisplayRow> {
        feedProjection.displayRows(compact: activityMode == .updates, includingEarlier: includingEarlier,
                                   expanded: expandedInspectionGroups)
    }

    /// Preserve exact event navigation and individual disclosure state across activity modes.
    @ViewBuilder private func activityRow(_ presented: PresentedActivityRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch presented.row {
            case let .inspection(offset, count):
                let expanded = expandedInspectionGroups.contains(offset)
                Button {
                    toggleInspectionGroup(offset, expanded: expanded)
                } label: {
                    HStack {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption2).accessibilityHidden(true)
                        Label(count == 1 ? "1 inspection step" : "\(count) inspection steps", systemImage: "magnifyingglass")
                            .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed").padding(.vertical, 9)
            case let .event(offset, raw):
                BuildActivityRow(raw: raw, preparedActivity: feedProjection.activity(at: offset),
                                 projectRoot: project.root, expanded: activityDisclosures.entries.contains(presented.id), selectable: !developmentActive, onToggle: { open in
                    guard feedProjection.projectID == project.id, feedProjection.eventOffset(for: presented.id) != nil else { return }
                    activityDisclosures.setExpanded(open, for: presented.id, in: feedProjection)
                    if open { followLatest = false }
                }, onOpenURL: ws.openArtifactLink).equatable()
            }
            Divider().padding(.leading, 32)
        }
    }

    /// Include a newly expanded group's first step before pausing live following.
    private func toggleInspectionGroup(_ offset: Int, expanded: Bool) {
        if expanded {
            expandedInspectionGroups.remove(offset)
            return
        }
        activityWindow.freeze(total: activityRows(includingEarlier: showEarlierActivity).count)
        expandedInspectionGroups.insert(offset)
        let rows = activityRows(includingEarlier: showEarlierActivity)
        if let header = rows.firstIndex(where: { $0.id == .inspection(offset) }),
           header + 1 < rows.endIndex {
            activityWindow.reveal(header + 1 - rows.startIndex, total: rows.count)
        }
        activityWindow.freeze(total: rows.count)
        followLatest = false
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            footerActions(iconOnly: false)
            footerActions(iconOnly: true)
        }
    }

    /// Retain all footer actions in a narrow inspector without clipping their native controls.
    private func footerActions(iconOnly: Bool) -> some View {
        HStack(spacing: 8) {
            Button(action: onSessions) {
                if iconOnly { Image(systemName: "clock.arrow.circlepath") }
                else { Label("Other sessions", systemImage: "clock.arrow.circlepath").fixedSize() }
            }
                .disabled(!ws.connected).help("Other Codex sessions").accessibilityLabel("Other Codex sessions")
            Button { Task { await ws.reconcile() } } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh saved build history").accessibilityLabel("Refresh build history")
                .disabled(ws.busy || !ws.connected || project.buildThread == nil)
            Spacer(minLength: 0)
            Button { showTemporaryStorage = true } label: {
                if iconOnly { Image(systemName: "internaldrive") }
                else { Label("Temporary files", systemImage: "internaldrive").fixedSize() }
            }.help("Review project temporary files and disk usage").accessibilityLabel("Temporary files")
            Button { showUsageDetails.toggle() } label: { Image(systemName: "gauge.medium") }
                .help("Last confirmed account-wide included usage")
                .accessibilityLabel("Included usage details")
                .popover(isPresented: $showUsageDetails) { usagePopover }
            BlueprintHandoffCopyButton(iconOnly: iconOnly)
        }.font(.caption).buttonStyle(.borderless)
    }

    /// Explain the last known subscription allowance without assigning account-wide usage to this run.
    private var usagePopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Included account usage").font(.headline).accessibilityAddTraits(.isHeader)
            if let allowance = ws.allowance {
                if ws.allowanceError != nil || !ws.connected {
                    Label("Last known information", systemImage: "clock.badge.exclamationmark")
                        .font(.caption).foregroundStyle(BlueprintForm.warning)
                }
                Label(allowance.permitted ? "Included usage available" : "Included usage unavailable",
                      systemImage: allowance.permitted ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.callout).foregroundStyle(allowance.permitted ? BlueprintForm.success : BlueprintForm.warning)
                ForEach(allowance.windows) { window in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(window.name)
                            Spacer(minLength: 4)
                            Text("\(window.usedPercent)% used").monospacedDigit()
                        }.font(.caption.weight(.medium))
                        ProgressView(value: Double(min(100, max(0, window.usedPercent))), total: 100)
                            .tint(window.usedPercent >= 100 ? BlueprintForm.warning : BlueprintForm.focus)
                            .accessibilityLabel(window.name + " usage")
                            .accessibilityValue("\(window.usedPercent) percent used")
                        if let reset = window.resetsAt {
                            Text("Resets " + reset.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if allowance.windows.isEmpty {
                    Text("The account did not report detailed usage windows.").font(.caption).foregroundStyle(.secondary)
                }
                Text("Last confirmed " + allowance.checkedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("No confirmed usage information is available.").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Text("Usage includes other account sessions. These values cannot establish how much this run consumed.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(14).frame(width: 280)
    }
}

/// Update the live label and elapsed time without making the timeline observe each activity change.
private struct BuildLiveStatus: View {
    @Environment(Workspace.self) private var ws
    let compactHeight: Bool

    var body: some View {
        let activity = ws.currentActivity
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(activity.isEmpty ? "Preparing development session…" : activity)
                .font(.callout).foregroundStyle(BlueprintForm.secondaryText).lineLimit(compactHeight ? 2 : 3).fixedSize(horizontal: false, vertical: true)
                .help(activity)
            Spacer(minLength: 2)
            if ws.building, let start = ws.buildStarted {
                let frozen = ws.stalledSessionElapsed
                VStack(alignment: .trailing, spacing: 2) {
                    if let frozen {
                        Text("Recovery paused").font(.caption2)
                        Text(ImprovementTiming.format(frozen)).font(.caption.monospacedDigit())
                    } else if compactHeight {
                        Text("Elapsed \(Text(start, style: .timer))")
                            .font(.caption2.monospacedDigit()).fixedSize()
                    } else {
                        Text("Session elapsed").font(.caption2)
                        Text(start, style: .timer).font(.caption.monospacedDigit())
                    }
                }.foregroundStyle(BlueprintForm.secondaryText)
                    .help(frozen == nil ? "Session elapsed" : "Elapsed session time before Computer Use recovery")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Elapsed session time")
                    .accessibilityValue(frozen.map { Text(ImprovementTiming.format($0) + " · recovery paused") } ?? Text(start, style: .timer))
            }
        }
    }
}

/// Observe token reports without rebuilding the timeline or resetting the usage disclosure.
private struct LiveBuildTokenUsage: View {
    @Environment(Workspace.self) private var ws

    var body: some View {
        if let usage = ws.developmentUsage {
            BuildTokenUsage(usage: usage)
        }
    }
}

/// Scope specialist updates to their own section while preserving expansion through activity search.
private struct BuildSpecialists: View {
    @Environment(Workspace.self) private var ws
    @Binding var expanded: Bool
    let runActive: Bool
    let compactHeight: Bool
    let onSearch: (String) -> Void

    var body: some View {
        let agents = ws.specialists
        if !agents.isEmpty {
            DisclosureGroup(isExpanded: $expanded) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(agents.sorted { $0.active && !$1.active }) { agent in
                            SpecialistActivityCard(agent: agent, runActive: runActive) { onSearch(agent.id) }
                        }
                    }.padding(.vertical, 4)
                }.frame(maxHeight: compactHeight ? 115 : 210)
            } label: {
                Label(runActive ? "Agents · \(agents.filter(\.active).count) active" : "Agents · \(agents.count) observed",
                      systemImage: "person.2")
                    .font(.caption.weight(.medium))
            }
        }
    }
}

/// Show the latest attributed objective, lifecycle and reported specialist message.
private struct SpecialistActivityCard: View {
    let agent: SpecialistActivity
    let runActive: Bool
    let onSearch: () -> Void
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 5) {
                if !agent.objective.isEmpty { Text(agent.objective).font(.caption).textSelection(.enabled) }
                else { Text("Assignment not reported").font(.caption).foregroundStyle(.secondary) }
                if !agent.update.isEmpty { Text(agent.update).font(.caption).textSelection(.enabled) }
                HStack {
                    Text(agent.updated, style: .time).font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("Find activity", action: onSearch).font(.caption).buttonStyle(.borderless)
                }
            }.padding(.vertical, 4)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(agent.name).font(.caption.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(!runActive && agent.active ? "Last active" : agent.status)
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if !expanded, !agent.objective.isEmpty || !agent.update.isEmpty {
                    Text(agent.update.isEmpty ? agent.objective : agent.update)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }.onChange(of: agent.active) { _, active in
            if !active { expanded = false }
        }
    }
}

/// Keep checkpoint invalidations for the paused timeline count local to the label.
private struct BuildSavedActivityCount: View {
    @Environment(Workspace.self) private var ws

    var body: some View {
        let _ = BuildTimingTrace.mark(.savedCountEvaluation)
        Text("\(ws.activityProject?.events.count ?? 0) saved activity records")
            .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.secondaryText)
    }
}

private struct BuildActivitySearchView: View {
    @Environment(Workspace.self) private var ws
    let projectRoot: String
    var initialQuery = ""
    let onClose: () -> Void
    let onOpenURL: (URL) -> Bool
    @State private var query = ""
    @State private var filter = BuildActivityFilter.all
    @State private var allRuns = false
    @State private var snapshot: [String] = []
    @State private var omittedSummary: String?
    @State private var snapshotGeneration = 0
    @State private var results: [BuildActivitySearchMatch] = []
    @State private var completedKey: SearchKey?
    @State private var expandedEntries: Set<Int> = []
    @State private var resultPage = 0
    @FocusState private var queryFocused: Bool

    private var events: [String] { ws.activityProject?.events ?? [] }
    private var excludingSummary: String? { ws.building ? nil : ws.project?.buildSummary }

    private struct SearchKey: Equatable {
        let query: String
        let filter: BuildActivityFilter
        let allRuns: Bool
        let generation: Int
    }

    private var key: SearchKey {
        SearchKey(query: query, filter: filter, allRuns: allRuns, generation: snapshotGeneration)
    }

    private var hasCriteria: Bool {
        filter != .all || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// An active run or terminal summary can change after the user captured a search snapshot.
    private func snapshotIsOutdated(comparedTo currentEvents: [String]) -> Bool {
        guard snapshotGeneration > 0 else { return false }
        if omittedSummary != excludingSummary || snapshot.count != currentEvents.count { return true }
        return snapshot.last != currentEvents.last || snapshot != currentEvents
    }

    var body: some View {
        let currentEvents = events
        let isOutdated = snapshotIsOutdated(comparedTo: currentEvents)
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Find activity").font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Button(action: onClose) {
                        Label("Back to activity", systemImage: "chevron.backward").font(.caption)
                    }.buttonStyle(.borderless)
                }
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("File, command or detail", text: $query)
                        .textFieldStyle(.plain).focused($queryFocused)
                        .accessibilityLabel("Find saved build activity")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).accessibilityLabel("Clear activity query")
                    }
                }.padding(.horizontal, 9).frame(height: BlueprintForm.controlHeight)
                    .blueprintInputSurface(focused: queryFocused)
                let eventType = Picker("Event type", selection: $filter) {
                    ForEach(BuildActivityFilter.allCases, id: \.self) { type in Text(type.rawValue).tag(type) }
                }.labelsHidden().accessibilityLabel("Event type")
                let historyScope = Picker("History scope", selection: $allRuns) {
                    Text("Current run").tag(false)
                    Text("All runs").tag(true)
                }.labelsHidden().accessibilityLabel("History scope")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) {
                        eventType.fixedSize()
                        historyScope.fixedSize()
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Event type").foregroundStyle(BlueprintForm.secondaryText).accessibilityHidden(true)
                            Spacer(minLength: 4)
                            eventType.fixedSize()
                        }
                        HStack {
                            Text("Run scope").foregroundStyle(BlueprintForm.secondaryText).accessibilityHidden(true)
                            Spacer(minLength: 4)
                            historyScope.fixedSize()
                        }
                    }.font(.caption)
                }.controlSize(.small)
                HStack(spacing: 7) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(snapshot.count) saved \(snapshot.count == 1 ? "record" : "records")")
                            .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                        if isOutdated {
                            Text(currentEvents.count > snapshot.count ? "New activity available" : "Saved history updated")
                                .font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.focus)
                        }
                    }
                    Spacer(minLength: 0)
                    Button(action: refreshSnapshot) { Label("Refresh", systemImage: "arrow.clockwise") }
                        .font(.caption).buttonStyle(.borderless).help("Refresh the saved activity search snapshot")
                }
            }.padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            if !hasCriteria {
                searchNotice("Find a file, command, error or choose an event type.", icon: "magnifyingglass")
            } else if completedKey != key {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Searching saved activity…").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .combine)
            } else if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text("No matching activity").font(.callout.weight(.medium))
                    Text("Try another search or change the filters.")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText).multilineTextAlignment(.center)
                    if !allRuns {
                        Button("Search all runs") { allRuns = true }.buttonStyle(.bordered)
                    }
                }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let pageSize = ConversationWindow.capacity
                let start = min(resultPage * pageSize, max(0, results.count - 1))
                let end = min(start + pageSize, results.count)
                HStack {
                    if results.count > pageSize {
                        Button { resultPage -= 1 } label: { Image(systemName: "chevron.left") }
                            .disabled(resultPage == 0).accessibilityLabel("Previous page of activity results")
                            .help("Previous page")
                        Spacer(minLength: 4)
                        Text("\(start + 1)–\(end) of \(results.count) matches").font(.caption.monospacedDigit())
                        Spacer(minLength: 4)
                        Button { resultPage += 1 } label: { Image(systemName: "chevron.right") }
                            .disabled(end == results.count).accessibilityLabel("Next page of activity results")
                            .help("Next page")
                    } else {
                        Text("\(results.count) matching \(results.count == 1 ? "event" : "events")")
                            .font(.caption.weight(.medium))
                        Spacer(minLength: 4)
                    }
                }.foregroundStyle(BlueprintForm.secondaryText).padding(.horizontal, 14).padding(.vertical, 8)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(results[start..<end]) { match in
                            BuildActivityRow(raw: match.raw, projectRoot: projectRoot,
                                             expanded: expandedEntries.contains(match.offset), onToggle: { open in
                                if open { expandedEntries.insert(match.offset) }
                                else { expandedEntries.remove(match.offset) }
                            }, onOpenURL: onOpenURL).equatable()
                            Divider().padding(.leading, 32)
                        }
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                }.id(resultPage)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear {
                if !initialQuery.isEmpty { query = initialQuery; filter = .specialists }
                refreshSnapshot()
                DispatchQueue.main.async { queryFocused = true }
            }
            .onExitCommand(perform: onClose)
            .onChange(of: isOutdated) { _, outdated in
                if outdated {
                    AccessibilityNotification.Announcement("Saved activity changed. Refresh the search snapshot.").post()
                }
            }
            .task(id: key) {
                let searchKey = key
                guard hasCriteria, snapshotGeneration > 0 else { return }
                let history = snapshot
                let summary = omittedSummary
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard !Task.isCancelled, searchKey == key else { return }
                let worker = Task.detached(priority: .userInitiated) {
                    BuildActivityFeed.search(history, excludingSummary: summary, query: searchKey.query,
                                             filter: searchKey.filter, allRuns: searchKey.allRuns)
                }
                let matches = await withTaskCancellationHandler(operation: { await worker.value },
                                                               onCancel: { worker.cancel() })
                guard !Task.isCancelled, searchKey == key else { return }
                resultPage = 0
                expandedEntries.removeAll()
                results = matches
                completedKey = searchKey
            }
    }

    /// Update the query source on demand, preserving the active development session and its live timeline.
    private func refreshSnapshot() {
        snapshot = events
        omittedSummary = excludingSummary
        snapshotGeneration += 1
        expandedEntries.removeAll()
    }

    /// Keep the empty and no-match states informative while leaving the search controls available.
    private func searchNotice(_ title: String, icon: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: icon).font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.callout).foregroundStyle(BlueprintForm.secondaryText)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Observe the live agent response without rebuilding saved activity rows on each text update.
private struct LiveBuildAgentResponse: View {
    @Environment(Workspace.self) private var ws

    var body: some View {
        let response = ws.buildStream
        if !response.isEmpty {
            let preview = MarkdownBlocks.activePreview(response, streaming: true)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("Agent response", systemImage: "text.bubble").font(.caption.weight(.semibold)).foregroundStyle(BlueprintForm.focus)
                    Spacer()
                    BlueprintCopyButton(title: "Copy live agent response", text: response, iconOnly: true)
                        .buttonStyle(.borderless)
                }
                if preview.truncated {
                    Text("Earlier text is omitted from this live preview.")
                        .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                }
                Text(preview.text).font(.callout).lineSpacing(3)
            }.padding(.vertical, 9)
        }
    }
}

/// Observe the streaming preview only inside the expanded output disclosure.
private struct LiveBuildCommandOutput: View {
    @Environment(Workspace.self) private var ws

    var body: some View {
        let output = ws.commandOutput
        ScrollView([.horizontal, .vertical]) {
            Text(output).font(.system(.caption, design: .monospaced))
                .fixedSize(horizontal: true, vertical: true).padding(8)
        }.defaultScrollAnchor(.bottomLeading).frame(height: 140)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        Text("Recent output. Completed command details appear in activity history.")
            .font(.caption).foregroundStyle(.secondary)
        BlueprintCopyButton(title: "Copy live command output", text: output)
            .font(.caption).buttonStyle(.borderless)
    }
}

/// Keep diagnostic output collapsed and bounded, including long commands and source listings.
private struct BuildActivityRow: View, Equatable {
    let raw: String
    var preparedActivity: BuildActivity? = nil
    let projectRoot: String
    let expanded: Bool
    var selectable = true
    let onToggle: (Bool) -> Void
    let onOpenURL: (URL) -> Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.raw == rhs.raw && lhs.projectRoot == rhs.projectRoot && lhs.expanded == rhs.expanded && lhs.selectable == rhs.selectable
    }

    private var boundary: Bool {
        raw.hasPrefix("Build requested · revision ") || raw.hasPrefix("Improvement run requested · ") || raw.hasPrefix("Improvement started · ")
    }

    private func outcome(for activity: BuildActivity) -> (String, Color, String)? {
        switch activity.result {
        case "completed": return ("checkmark.circle", BlueprintForm.success, "Completed")
        case "failed", "errored": return ("exclamationmark.circle.fill", BlueprintForm.failure, "Failed")
        case "interrupted": return ("minus.circle", BlueprintForm.warning, "Interrupted")
        case "cancelled": return ("minus.circle", BlueprintForm.warning, "Canceled")
        case "declined": return ("xmark.circle", BlueprintForm.warning, "Declined")
        case "inprogress": return ("circle.dotted", BlueprintForm.focus, "Running")
        default: return nil
        }
    }

    var body: some View {
        let activity = preparedActivity ?? BuildActivity(raw)
        let outcome = outcome(for: activity)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                onToggle(!expanded)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: activity.icon).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(activity.message ? BlueprintForm.focus : Color.secondary)
                        .frame(width: 22, height: 22).background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        if activity.message {
                            Text((try? AttributedString(markdown: activity.title, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(activity.title))
                                .font(.callout.weight(.medium)).lineLimit(2)
                        } else {
                            Text(activity.title).font(.callout.weight(.medium)).lineLimit(2)
                        }
                        if let detail = activity.detail {
                            Text(detail).font(activity.title == "Improvement evidence" ? .caption : .caption.monospaced())
                                .foregroundStyle(BlueprintForm.secondaryText).lineLimit(activity.title == "Improvement evidence" ? 3 : 2)
                        }
                        if let failure = activity.failureDetail, failure != activity.detail {
                            Text(failure).font(.caption).foregroundStyle(.primary).lineLimit(3)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let outcome {
                        if activity.result == "failed" || activity.result == "errored" {
                            Label(outcome.2, systemImage: outcome.0).font(.caption.weight(.medium)).foregroundStyle(outcome.1)
                        } else {
                            Image(systemName: outcome.0).foregroundStyle(outcome.1).font(.caption)
                                .help(outcome.2).accessibilityLabel(outcome.2)
                        }
                    }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 3).accessibilityHidden(true)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    changedFileLinks(activity.changedFilePaths)
                    if let guidance = activity.recoveryGuidance {
                        Label(guidance, systemImage: "info.circle")
                            .font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if activity.message {
                        let narrative = Project.presentableDevelopmentReport(activity.raw)
                        Group {
                            if selectable {
                                MarkdownView(text: narrative, typography: .compact).equatable()
                            } else {
                                let preview = MarkdownBlocks.activePreview(narrative)
                                Text(InlineMarkdown.parse(preview.text)).font(.callout).lineSpacing(3)
                                if preview.truncated {
                                    Text("Copy recorded details for the complete message.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }.environment(\.openURL, OpenURLAction { onOpenURL($0) ? .handled : .systemAction })
                    } else {
                        let failed = activity.result == "failed" || activity.result == "errored"
                        let preview = failed ? String(activity.raw.suffix(40_000)) : String(activity.raw.prefix(40_000))
                        ScrollView([.horizontal, .vertical]) {
                            let output = Text(preview).font(.system(.caption, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: true).padding(8)
                            if selectable { output.textSelection(.enabled) }
                            else { output }
                        }.defaultScrollAnchor(failed ? .bottomLeading : .topLeading)
                            .frame(height: min(176, max(44, CGFloat(preview.components(separatedBy: "\n").count) * 16 + 16)))
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        if preview.count < activity.raw.count {
                            Text(failed ? "Showing the last 40,000 characters. Copy recorded details for all saved text." : "Showing the first 40,000 characters. Copy recorded details for all saved text.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    BlueprintCopyButton(title: "Copy recorded details", text: activity.raw)
                        .font(.caption).buttonStyle(.borderless)
                }.padding(.leading, 32)
            }
        }.padding(.vertical, boundary ? 12 : 9).frame(maxWidth: .infinity, alignment: .leading)
            .background(boundary ? BlueprintForm.focus.opacity(0.055) : Color.clear)
    }

    /// Route recorded changes through the application's existing project-scoped file opener.
    @ViewBuilder private func changedFileLinks(_ paths: [String]) -> some View {
        let root = URL(fileURLWithPath: projectRoot, isDirectory: true).standardizedFileURL
        let urls = paths.map { path in
            URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
        }.filter { $0.path.hasPrefix(root.path + "/") }
        if !urls.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Open recorded files").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(urls.enumerated()), id: \.offset) { _, url in
                    let relativePath = String(url.path.dropFirst(root.path.count + 1))
                    Button { _ = onOpenURL(url) } label: {
                        Label(relativePath, systemImage: "arrow.up.right.square")
                            .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                    }.buttonStyle(.borderless).font(.caption)
                        .accessibilityLabel("Open \(relativePath)").help(relativePath)
                }
            }
        }
    }
}


/// Display the current project's durable improvement findings and accept user priorities.
struct ImprovementChecklistView: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var filter = "All"
    @State private var expandedDetails = Set<UUID>()
    var onDiscuss: ((ImprovementWorkItem) -> Void)? = nil

    private var allItems: [ImprovementWorkItem] { ImprovementWorkItem.ordered((ws.project?.improvementWorkItems ?? []).filter(\.isChecklistItem)) }
    private var decisionsUnavailable: Bool { ws.preparingToQuit || ws.projectPersistenceError != nil }
    private var hasDraft: Bool { !ws.composerPresentation.isEmpty || !ws.attachments.isEmpty }
    private var titleValidation: String? {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.count > 200 { return "Use up to 200 characters." }
        if title.contains("|") || title.contains(where: \.isNewline) { return "Use one line without the | character." }
        return nil
    }

    private var items: [ImprovementWorkItem] {
        switch filter {
        case "Open": return allItems.filter { $0.status != .completed }
        case "Completed": return allItems.filter { $0.status == .completed }
        case "Blocked": return allItems.filter { $0.status == .blocked }
        default: return allItems
        }
    }

    var body: some View {
        let visibleItems = items
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Improvement checklist").font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Add a priority for the next improvement pass. The agent updates findings and verification as it works.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("Add an improvement", text: $newTitle)
                    .blueprintField().accessibilityLabel("New improvement priority")
                    .onSubmit(add).disabled(decisionsUnavailable)
                Button("Add priority", action: add).buttonStyle(.bordered)
                    .disabled(decisionsUnavailable || newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || titleValidation != nil)
            }
            if let titleValidation {
                Text(titleValidation).font(.caption).foregroundStyle(BlueprintForm.warning)
            }
            if ws.projectPersistenceError != nil {
                Label("Checklist changes are unavailable until private state is saved successfully.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
            }
            if hasDraft && onDiscuss != nil {
                Label("Finish or clear your unsent draft before discussing a finding.", systemImage: "text.bubble")
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if !allItems.isEmpty {
                Picker("Filter findings", selection: $filter) {
                    Text("All \(allItems.count)").tag("All")
                    Text("Open \(allItems.filter { $0.status != .completed }.count)").tag("Open")
                    Text("Completed \(allItems.filter { $0.status == .completed }.count)").tag("Completed")
                    Text("Blocked \(allItems.filter { $0.status == .blocked }.count)").tag("Blocked")
                }.pickerStyle(.segmented).labelsHidden()
            }
            if visibleItems.isEmpty {
                ContentUnavailableView(allItems.isEmpty ? "No findings yet" : "No matching findings", systemImage: "checklist", description: Text(allItems.isEmpty ? "New discoveries and verified fixes will appear here during improvement runs." : "Choose another filter to review the checklist."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(visibleItems) { item in
                            checklistRow(item)
                            if item.id != visibleItems.last?.id { Divider() }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(20).frame(minWidth: 520, minHeight: 420)
            .blueprintBlockingDialog("improvement-checklist")
    }

    /// Keep each finding’s action controls independent for keyboard and assistive navigation.
    private func checklistRow(_ item: ImprovementWorkItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.status == .completed ? "checkmark.square.fill" : item.status == .working ? "hourglass" : item.status == .blocked ? "exclamationmark.square" : "square")
                .foregroundStyle(item.status == .completed ? BlueprintForm.success : item.status == .blocked ? BlueprintForm.warning : BlueprintForm.secondaryText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.body.weight(.medium))
                HStack(spacing: 5) {
                    Text(item.status.rawValue.capitalized)
                        .foregroundStyle(item.status == .completed ? BlueprintForm.success : item.status == .blocked ? BlueprintForm.warning : BlueprintForm.secondaryText)
                    Text("· " + item.effectivePriority.rawValue.capitalized + " priority" + (item.prioritySetByUser == true || item.userPriority ? " · Set by you" : ""))
                        .foregroundStyle(BlueprintForm.secondaryText)
                }.font(.caption).accessibilityElement(children: .combine)
                if item.suggestion?.scope == .review, item.status != .completed {
                    Label("Requires task review", systemImage: "lock.doc").font(.caption).foregroundStyle(BlueprintForm.warning)
                }
                if let status = ws.recommendationDevelopmentStatus(item.id) {
                    Label(status.rawValue, systemImage: "list.number").font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.focus)
                }
                checklistDetails(item)
                HStack {
                    if let onDiscuss {
                        Button("Discuss in chat") { dismiss(); onDiscuss(item) }.buttonStyle(.borderless)
                            .disabled(hasDraft)
                            .help("Discuss this finding in the main conversation after sending or clearing your current draft")
                    }
                    if item.suggestion != nil, [.pending, .blocked].contains(item.status) {
                        Button("Prepare task") { if ws.prepareSuggestionDraft(item.id) != nil { dismiss() } }
                            .buttonStyle(.borderless)
                            .disabled(ws.recommendationDevelopmentStatus(item.id) != nil || ws.planning || ws.startingPlan || ws.startingBuild || ws.preparingToQuit || ws.projectPersistenceError != nil)
                            .help("Prepare a task card for review in the conversation")
                    }
                    if item.status == .completed {
                        Button("Reopen") {
                            if item.suggestion != nil { ws.setSuggestionDismissed(item.id, dismissed: false) }
                            else { ws.addImprovementWorkItem(item.title) }
                        }.buttonStyle(.borderless).disabled(decisionsUnavailable || ws.isRecommendationReserved(item.id))
                    } else {
                        Menu("Priority") {
                            ForEach(ImprovementWorkItem.Priority.allCases, id: \.self) { priority in
                                Button { ws.setImprovementPriority(item.id, priority: priority) } label: {
                                    if priority == item.effectivePriority {
                                        Label(priority.rawValue.capitalized, systemImage: "checkmark")
                                    } else {
                                        Text(priority.rawValue.capitalized)
                                    }
                                }
                            }
                        }.menuStyle(.borderlessButton).disabled(decisionsUnavailable)
                    }
                }.font(.caption)
            }
            Spacer()
        }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Keep long reports or notes readable on demand without pushing the row's actions out of view.
    @ViewBuilder private func checklistDetails(_ item: ImprovementWorkItem) -> some View {
        let notes = item.userNotes ?? ""
        let long = item.detail.count + notes.count > 320 || (item.detail + notes).filter(\.isNewline).count > 4
        let expanded = expandedDetails.contains(item.id)
        if !long || expanded {
            if !item.detail.isEmpty { MarkdownView(text: item.detail, selectable: false, typography: .compact).equatable() }
            if !notes.isEmpty {
                Text("Your follow-up").font(.caption.weight(.medium))
                Text(notes).font(.callout).foregroundStyle(.secondary)
            }
        } else {
            if !item.detail.isEmpty {
                Text(InlineMarkdown.parse(String(item.detail.prefix(220)) + (item.detail.count > 220 ? "…" : "")))
                    .font(.callout).foregroundStyle(BlueprintForm.secondaryText).lineLimit(3)
            }
            if !notes.isEmpty {
                Text("Your follow-up: " + String(notes.prefix(120)) + (notes.count > 120 ? "…" : ""))
                    .font(.caption).foregroundStyle(BlueprintForm.secondaryText).lineLimit(2)
            }
        }
        if long {
            Button(expanded ? "Hide details" : "Show details") {
                if expanded { expandedDetails.remove(item.id) }
                else { expandedDetails.insert(item.id) }
            }.font(.caption).buttonStyle(.borderless)
                .accessibilityLabel((expanded ? "Hide details for " : "Show details for ") + item.title)
        }
    }

    /// Save the new priority and clear the entry field.
    private func add() {
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decisionsUnavailable, !clean.isEmpty, clean.count <= 200, !clean.contains("|"), !clean.contains(where: \.isNewline) else { return }
        if ws.addImprovementWorkItem(clean) { newTitle = ""; filter = "Open" }
    }
}

/// A compact native action whose first responder can be restored after a nested sheet closes.
private struct RecommendationLinkButton: NSViewRepresentable {
    let title: String
    let accessibilityLabel: String
    let help: String
    var symbol: String? = nil
    var enabled = true
    let restoreFocus: Bool
    let onFocusRestored: () -> Void
    let action: () -> Void

    final class FocusButton: NSButton {
        var pendingFocus = false
        var onFocusRestored: (() -> Void)?
        var onAction: (() -> Void)?
        private var windowObserver: NSObjectProtocol?

        override var acceptsFirstResponder: Bool { isEnabled }

        /// Make the compact native action accessible to Return as well as Space.
        override func keyDown(with event: NSEvent) {
            if event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == " " {
                performClick(nil)
            } else { super.keyDown(with: event) }
        }

        @objc func activate() { onAction?() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
            windowObserver = nil
            if let window {
                windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.restoreIfReady() }
                }
            }
            restoreIfReady()
        }

        deinit {
            if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
        }

        /// Wait for the actual parent window to regain key status before making the button first responder.
        func restoreIfReady() {
            guard pendingFocus, isEnabled, window?.isKeyWindow == true else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingFocus, let window = self.window, window.isKeyWindow,
                      window.makeFirstResponder(self) else { return }
                self.pendingFocus = false
                self.onFocusRestored?()
            }
        }
    }

    func makeNSView(context: Context) -> FocusButton {
        let button = FocusButton()
        button.isBordered = false
        button.focusRingType = .exterior
        button.target = button
        button.action = #selector(FocusButton.activate)
        return button
    }

    func updateNSView(_ button: FocusButton, context: Context) {
        button.title = title
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: symbol == nil ? .regular : .medium)
        button.contentTintColor = BlueprintForm.focusColor
        button.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        button.imagePosition = symbol == nil ? .noImage : .imageLeading
        button.isEnabled = enabled
        button.setAccessibilityLabel(accessibilityLabel)
        button.setAccessibilityHelp(help)
        button.toolTip = help
        button.onAction = action
        button.onFocusRestored = onFocusRestored
        button.pendingFocus = restoreFocus
        button.restoreIfReady()
    }
}

/// Review agent-reported opportunities while retaining the existing checklist and task confirmation flow.
struct NextStepSuggestionsView: View {
    private enum ReviewFocus: Hashable { case filter, note(UUID), report(UUID) }

    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    @State private var filter: String
    @State private var recommendationToReveal: UUID?
    @FocusState private var reviewFocus: ReviewFocus?
    @State private var pendingReviewFocus: ReviewFocus?
    @FocusState private var noteEditorFocused: Bool
    @State private var noteItem: ImprovementWorkItem?
    @State private var noteReturnTarget: UUID?
    @State private var noteText = ""
    @State private var sourceReport: Message?
    @State private var reportReturnTarget: UUID?
    @State private var preparedTaskToDiscard: PreparedDevelopmentTask?
    @State private var confirmingPreparedTaskDiscard = false
    @State private var dismissedRecommendationID: UUID?
    let featuredSuggestionID: UUID?
    let onDiscuss: (ImprovementWorkItem) -> Void
    let onReviewTask: (RecommendationTaskDestination) -> Void

    /// Choose an opening filter once so live updates preserve the reader's selection.
    init(initialFilter: String, featuredSuggestionID: UUID?, onDiscuss: @escaping (ImprovementWorkItem) -> Void,
         onReviewTask: @escaping (RecommendationTaskDestination) -> Void) {
        _filter = State(initialValue: initialFilter)
        self.featuredSuggestionID = featuredSuggestionID
        self.onDiscuss = onDiscuss
        self.onReviewTask = onReviewTask
    }

    private let filters = ["Suggested", "Checklist", "Dismissed", "All"]

    private var allItems: [ImprovementWorkItem] {
        (ws.project?.improvementWorkItems ?? []).filter { $0.suggestion != nil }
    }

    private var items: [ImprovementWorkItem] {
        switch filter {
        case "Suggested": return ImprovementWorkItem.recommendations(allItems, featuring: featuredSuggestionID)
        case "Checklist": return ImprovementWorkItem.ordered(allItems.filter(\.isChecklistItem))
        case "Dismissed": return allItems.filter { $0.status == .dismissed }
        default: return ImprovementWorkItem.recommendations(allItems) + allItems.filter { $0.status != .suggested }
        }
    }

    private var hasDraft: Bool { !ws.composerPresentation.isEmpty || !ws.attachments.isEmpty }
    private var decisionsUnavailable: Bool { ws.preparingToQuit || ws.projectPersistenceError != nil }
    private var taskReviewUnavailable: Bool {
        decisionsUnavailable || ws.planning || ws.startingPlan || ws.startingBuild
    }

    var body: some View {
        let visibleItems = items
        let sourceReports = ImprovementWorkItem.recommendationSourceReports(
            for: visibleItems, in: ws.project?.messages ?? []
        )
        let suggestions = ImprovementWorkItem.recommendations(allItems)
        let approvableIDs = suggestions.filter(ws.canQueueRecommendationForAutomaticPlanning).map(\.id)
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Suggested next steps").font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Group {
                    if suggestions.isEmpty {
                        Text("There are no new suggestions to approve.")
                    } else if approvableIDs.isEmpty {
                        Text("Every new suggestion already has a saved task draft or approved work.")
                    } else {
                        Text("Approve eligible new suggestions across all filters. Related findings can run together in batches of up to five.")
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(approvableIDs.isEmpty ? "Approve all" : "Approve all (\(approvableIDs.count))") {
                    if ws.approveSuggestions(approvableIDs) {
                        reviewFocus = .filter
                    }
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .disabled(!ws.canApproveRecommendations || approvableIDs.isEmpty)
                .help("Approve the new suggestions without a prepared or approved task, regardless of the selected filter")
            }
            Text("Saved drafts stay in manual review. Approved work stays in the queue.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Recommendation status", selection: $filter) {
                ForEach(filters, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
                .focused($reviewFocus, equals: .filter)
                .onChange(of: filter) { dismissedRecommendationID = nil }
            if ws.projectPersistenceError == nil,
               let dismissedItem = allItems.first(where: { $0.id == dismissedRecommendationID && $0.status == .dismissed }) {
                HStack {
                    Label("Recommendation moved to Dismissed.", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                    Button("Find in Dismissed") {
                        dismissedRecommendationID = nil
                        reveal(dismissedItem, in: "Dismissed")
                    }
                    .accessibilityLabel("Find \(dismissedItem.title) in Dismissed")
                }.font(.caption)
            }
            if ws.projectPersistenceError != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label("Recommendation changes are unavailable until private state is saved successfully.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(BlueprintForm.warning).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Retry save") {
                        ws.checkpointPrivateState()
                        reviewFocus = .filter
                    }.buttonStyle(.bordered).fixedSize()
                }.font(.caption)
            }
            if hasDraft {
                Label("Your unsent draft is preserved. Finish it before discussing a recommendation.", systemImage: "text.bubble")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollViewReader { scroll in
                Group {
                    if visibleItems.isEmpty {
                        ContentUnavailableView(filter == "Suggested" ? "No new recommendations" : "No matching recommendations",
                                               systemImage: "lightbulb", description: Text(allItems.isEmpty ? "Relevant findings will appear here as development continues." : "Choose another filter to review recorded recommendations."))
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(visibleItems) { item in
                                    if let suggestion = item.suggestion {
                                        row(item, suggestion: suggestion, source: sourceReports[item.id]).id(item.id)
                                        if item.id != visibleItems.last?.id { Divider() }
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .onChange(of: recommendationToReveal) { _, id in
                    guard let id else { return }
                    scroll.scrollTo(id, anchor: .top)
                    recommendationToReveal = nil
                }
            }
        }.padding(20).frame(minWidth: 520, minHeight: 440, idealHeight: 540)
            .defaultFocus($reviewFocus, .filter)
            .blueprintBlockingDialog("recommendation-review")
            .sheet(item: $noteItem, onDismiss: {
                let target = noteReturnTarget
                noteReturnTarget = nil
                let destination: ReviewFocus = if let target, !decisionsUnavailable, items.contains(where: { $0.id == target }) {
                    .note(target)
                } else { .filter }
                restoreReviewFocus(destination)
            }) { item in
                let note = ImprovementWorkItem.validateFollowUpNote(noteText)
                let noteTooLong = note.textToSave == nil
                VStack(alignment: .leading, spacing: 12) {
                    Text("Your follow-up").font(.title2.weight(.semibold))
                    Text(item.title).font(.callout.weight(.medium))
                    Text(noteExplanation(for: item))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    TextEditor(text: $noteText).font(.body).frame(minHeight: 130)
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(BlueprintForm.border).allowsHitTesting(false) }
                        .accessibilityLabel("Follow-up note for \(item.title)")
                        .focused($noteEditorFocused)
                    if ws.projectPersistenceError != nil {
                        Label("Retry saving private project state before saving this note.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(BlueprintForm.warning)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Retry save") { ws.checkpointPrivateState() }
                            .disabled(ws.preparingToQuit)
                    }
                    HStack {
                        Text("\(note.characterCount) / \(ImprovementWorkItem.followUpNoteLimit)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .accessibilityLabel("\(note.characterCount) of \(ImprovementWorkItem.followUpNoteLimit) characters")
                        if noteTooLong {
                            Text("Use up to \(ImprovementWorkItem.followUpNoteLimit) characters.")
                                .font(.caption).foregroundStyle(BlueprintForm.warning)
                        }
                        Spacer()
                        Button("Cancel") { noteItem = nil }.keyboardShortcut(.cancelAction)
                        Button("Save note") {
                            if ws.setSuggestionNotes(item.id, notes: noteText) { noteItem = nil }
                        }.blueprintPrimaryAction().disabled(decisionsUnavailable || noteTooLong).keyboardShortcut(.defaultAction)
                    }
                }.padding(20).frame(minWidth: 420)
                    .defaultFocus($noteEditorFocused, true)
                    .blueprintBlockingDialog("recommendation-note")
            }
            .sheet(item: $sourceReport, onDismiss: {
                let target = reportReturnTarget
                reportReturnTarget = nil
                let currentReports = ImprovementWorkItem.recommendationSourceReports(
                    for: items, in: ws.project?.messages ?? []
                )
                let destination: ReviewFocus = if let target, currentReports[target] != nil {
                    .report(target)
                } else { .filter }
                restoreReviewFocus(destination)
            }) { report in
                FullMessageReader(message: report, query: nil, onOpenURL: ws.openArtifactLink,
                                  onDone: { sourceReport = nil })
                    .blueprintBlockingDialog("recommendation-source")
            }
            .confirmationDialog("Dismiss recommendation and discard its task draft?",
                                isPresented: $confirmingPreparedTaskDiscard, titleVisibility: .visible,
                                presenting: preparedTaskToDiscard) { draft in
                Button("Discard draft and dismiss", role: .destructive) {
                    if let id = draft.workItemID, ws.setSuggestionDismissed(id, dismissed: true, discardingPreparedTask: draft.id) {
                        acknowledgeDismissal(id)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { draft in
                Text("The saved task draft for ‘\(draft.displayTitle)’ will be removed. The recommendation and its evidence will stay in Dismissed.")
            }
    }

    /// Confirm a saved dismissal while keeping the current filter available for review.
    private func acknowledgeDismissal(_ id: UUID) {
        dismissedRecommendationID = id
        reviewFocus = .filter
        AccessibilityNotification.Announcement("Recommendation moved to Dismissed.").post()
    }

    /// Keep the acted-on row in view when it moves to a different filter.
    private func reveal(_ item: ImprovementWorkItem, in destination: String) {
        filter = destination
        recommendationToReveal = item.id
        reviewFocus = .filter
    }

    /// Explain when follow-up notes are captured by a separately reviewed development task.
    private func noteExplanation(for item: ImprovementWorkItem) -> String {
        switch ws.recommendationDevelopmentStatus(item.id) {
        case .prepared:
            return "To include this note in a new draft, save the note and choose Review prepared task. In the queue, use Dismiss prepared task, then return here and choose Prepare task."
        case .queuedForPlanning, .planning, .waiting, .paused, .needsReview, .running:
            return "This note is saved for future discussion or tasks. The approved development task keeps its reviewed scope."
        case nil:
            return "Keep any context or priorities you want the next authorized task to consider."
        }
    }

    /// Keep the proposed action, reason, priority and allowed execution route visible together.
    private func row(_ item: ImprovementWorkItem, suggestion: ImprovementWorkItem.Suggestion, source: Message?) -> some View {
        let developmentStatus = ws.recommendationDevelopmentStatus(item.id)
        let developmentReserved = developmentStatus?.reservesWork == true
        let queuedTask = ws.project?.developmentQueue?.first(where: { $0.linkedWorkItemIDs.contains(item.id) })
        let priorityLabel = item.effectivePriority.rawValue.capitalized + " priority"
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                if item.status == .completed {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(BlueprintForm.success)
                        .accessibilityLabel("Completed")
                }
                Text(item.title).font(.body.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if item.canEditRecommendationPriority && !decisionsUnavailable {
                    Menu(priorityLabel) {
                        ForEach(ImprovementWorkItem.Priority.allCases, id: \.self) { priority in
                            Button {
                                ws.setImprovementPriority(item.id, priority: priority)
                            } label: {
                                if priority == item.effectivePriority {
                                    Label(priority.rawValue.capitalized, systemImage: "checkmark")
                                } else {
                                    Text(priority.rawValue.capitalized)
                                }
                            }
                        }
                    }.menuStyle(.borderlessButton).font(.caption).fixedSize()
                        .accessibilityLabel("\(priorityLabel): \(item.title)")
                } else {
                    Text(priorityLabel)
                        .font(.caption.weight(.medium)).foregroundStyle(.primary).fixedSize()
                        .accessibilityLabel("\(priorityLabel): \(item.title)")
                }
            }
            Label(suggestion.scope == .review ? "Requires task review" : "Routine candidate · if in scope",
                  systemImage: suggestion.scope == .review ? "lock.doc" : "arrow.clockwise")
                .font(.caption.weight(.medium))
                .foregroundStyle(suggestion.scope == .review ? BlueprintForm.warning : BlueprintForm.focus)
            if let developmentStatus {
                Label(developmentStatus.rawValue, systemImage: "list.number").font(.caption.weight(.medium)).foregroundStyle(BlueprintForm.focus)
            }
            MarkdownView(text: suggestion.reason, selectable: false, typography: .compact).equatable()
            let action = suggestion.proposedAction ?? item.detail
            if !action.isEmpty { MarkdownView(text: action, selectable: false, typography: .compact).equatable() }
            if item.detail != action, !item.detail.isEmpty {
                Text("Latest result").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                MarkdownView(text: item.detail, selectable: false, typography: .compact).equatable()
            }
            if let notes = item.userNotes, !notes.isEmpty {
                Text("Your follow-up: \(notes)").font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 5) {
                Text("Agent-reported").fontWeight(.medium)
                Text(suggestion.firstReportedAt, format: .dateTime.month().day())
                if developmentStatus == nil {
                    Text("· \(item.status == .pending ? "In checklist" : item.status.rawValue.capitalized)")
                }
                Spacer()
                RecommendationLinkButton(title: item.userNotes == nil ? "Add note" : "Edit note",
                                         accessibilityLabel: (item.userNotes == nil ? "Add note for " : "Edit note for ") + item.title,
                                         help: "Edit the saved follow-up for this recommendation", enabled: !decisionsUnavailable,
                                         restoreFocus: pendingReviewFocus == .note(item.id),
                                         onFocusRestored: { if pendingReviewFocus == .note(item.id) { pendingReviewFocus = nil } },
                                         action: { openNote(for: item) })
                    .fixedSize()
            }.font(.caption2).foregroundStyle(.secondary)
                .help("Source development turns: " + suggestion.sourceTurns.joined(separator: ", "))
            if let source {
                let isEvidenceReport = source.developmentTurnID == item.recommendationEvidenceTurn
                let reportLabel = isEvidenceReport ? "View source report" : "View related report"
                RecommendationLinkButton(title: reportLabel, accessibilityLabel: "\(reportLabel) for \(item.title)",
                                         help: isEvidenceReport ? "Open the report behind this evidence" : "The evidence report is unavailable. Open a related saved report.",
                                         symbol: "doc.text", restoreFocus: pendingReviewFocus == .report(item.id),
                                         onFocusRestored: { if pendingReviewFocus == .report(item.id) { pendingReviewFocus = nil } },
                                         action: { openReport(source, for: item.id) })
                    .fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    recommendationActions(item, developmentStatus: developmentStatus, developmentReserved: developmentReserved, queuedTask: queuedTask)
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 10) {
                    recommendationActions(item, developmentStatus: developmentStatus, developmentReserved: developmentReserved, queuedTask: queuedTask)
                }
            }.buttonStyle(.borderless).font(.callout)
        }.padding(.vertical, 7)
            .environment(\.openURL, OpenURLAction { ws.openArtifactLink($0) ? .handled : .systemAction })
    }

    /// Restore the exact native row action, or return to the filter when it no longer exists.
    private func restoreReviewFocus(_ destination: ReviewFocus) {
        if destination == .filter {
            pendingReviewFocus = nil
            reviewFocus = .filter
        } else {
            pendingReviewFocus = destination
        }
    }

    /// Return focus to the originating note control when its editor closes.
    private func openNote(for item: ImprovementWorkItem) {
        noteText = item.userNotes ?? ""
        noteReturnTarget = item.id
        pendingReviewFocus = nil
        reviewFocus = nil
        noteItem = item
    }

    /// Return focus to the originating evidence control when its reader closes.
    private func openReport(_ report: Message, for itemID: UUID) {
        reportReturnTarget = itemID
        pendingReviewFocus = nil
        reviewFocus = nil
        sourceReport = report
    }

    /// Keep every recommendation action reachable when the horizontal row runs out of room.
    @ViewBuilder private func recommendationActions(_ item: ImprovementWorkItem,
        developmentStatus: RecommendationDevelopmentState?, developmentReserved: Bool, queuedTask: QueuedDevelopmentTask?) -> some View {
        if item.status == .dismissed {
            Button("Reopen") {
                if ws.setSuggestionDismissed(item.id, dismissed: false) {
                    reveal(item, in: "Suggested")
                }
            }.disabled(decisionsUnavailable || ws.startingBuild)
                .accessibilityLabel("Reopen \(item.title)")
        } else {
            Button("Discuss") { onDiscuss(item) }.disabled(hasDraft)
                .accessibilityLabel("Discuss \(item.title)")
                .help("Continue discussing this recommendation in the main conversation")
            if item.status == .completed {
                Button("Reopen") {
                    if ws.setSuggestionDismissed(item.id, dismissed: false) {
                        reveal(item, in: "Checklist")
                    }
                }
                    .disabled(decisionsUnavailable || ws.startingBuild)
                    .accessibilityLabel("Reopen \(item.title)")
            }
            if item.status == .suggested {
                Button("Add to checklist") {
                    if ws.queueSuggestion(item.id) {
                        reveal(item, in: "Checklist")
                    }
                }
                    .disabled(decisionsUnavailable || developmentReserved)
                    .accessibilityLabel("Add \(item.title) to checklist")
                    .help("Add this finding to the improvement checklist; items requiring task review still require approval")
            }
            if [.suggested, .pending, .blocked].contains(item.status) {
                if ws.canQueueRecommendationForAutomaticPlanning(item) {
                    Button(item.status == .blocked ? "Retry" : "Approve") {
                        if ws.approveSuggestions([item.id]) {
                            reviewFocus = .filter
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!ws.canApproveRecommendations)
                    .accessibilityLabel("\(item.status == .blocked ? "Retry" : "Approve") \(item.title) for automatic planning and implementation")
                    .help("Plan and implement this recommendation through the serial development queue")
                }
                if developmentStatus == .prepared,
                   let task = ws.project?.preparedTasks.first(where: { $0.workItemID == item.id }) {
                    Button("Review prepared task") { onReviewTask(.prepared(task.id)) }
                        .accessibilityLabel("Review prepared task: \(item.title)")
                        .help("Open this draft in the development queue for review")
                } else if developmentStatus == nil {
                    Button("Prepare task") {
                        if let draft = ws.prepareSuggestionDraft(item.id) {
                            onReviewTask(.prepared(draft.id))
                        }
                    }
                        .disabled(taskReviewUnavailable)
                        .accessibilityLabel("Prepare task for \(item.title)")
                        .help("Save and open a draft for explicit Run task or Queue task approval")
                }
            }
            if let queuedTask {
                Button("View in queue") { onReviewTask(.approved(queuedTask.id)) }
                    .accessibilityLabel("View queued task: \(item.title)")
            }
            if [.suggested, .pending, .blocked].contains(item.status) {
                Button("Dismiss") {
                    if let draft = ws.project?.preparedTasks.first(where: { $0.workItemID == item.id }) {
                        preparedTaskToDiscard = draft
                        confirmingPreparedTaskDiscard = true
                    } else if ws.setSuggestionDismissed(item.id, dismissed: true) {
                        acknowledgeDismissal(item.id)
                    }
                }
                    .foregroundStyle(.secondary).disabled(decisionsUnavailable || ws.startingBuild || developmentReserved)
                    .accessibilityLabel("Dismiss \(item.title)")
                    .help(developmentStatus == .prepared ? "Dismiss this recommendation and remove its unapproved task draft." : "Keep this recommendation in dismissed history.")
            }
        }
    }
}


/// Trace proposals to the native row stack without replacing its layout algorithm.
private struct TracedBuildRowsLayout: Layout {
    /// Measure the single native stack child under the original proposal.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let onMainThread = Thread.isMainThread
        if onMainThread { MainActor.assumeIsolated { BuildTimingTrace.mark(.rowMeasureBegin) } }
        defer {
            if onMainThread { MainActor.assumeIsolated { BuildTimingTrace.mark(.rowMeasureEnd) } }
        }
        return subviews[0].sizeThatFits(proposal)
    }

    /// Submit placement for the stack. SwiftUI may place descendants after this call returns.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let onMainThread = Thread.isMainThread
        if onMainThread { MainActor.assumeIsolated { BuildTimingTrace.mark(.rowPlaceBegin) } }
        defer {
            if onMainThread { MainActor.assumeIsolated { BuildTimingTrace.mark(.rowPlaceEnd) } }
        }
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
    }
}

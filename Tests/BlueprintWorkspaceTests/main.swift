import Foundation
import CryptoKit
import Combine
import Observation
import Synchronization

#if BLUEPRINT_WORKSPACE_FOCUSED
/// Supply a controlled instant to the timing model while leaving Workspace deadlines on the system clock.
struct SuspendingClock {
    typealias Instant = Swift.SuspendingClock.Instant
    static let routineInstant = Mutex<Instant?>(nil)

    private let usesRoutineInstant: Bool
    private let system = Swift.SuspendingClock()

    init(file: StaticString = #fileID) {
        usesRoutineInstant = file.description.hasSuffix("/Models.swift")
    }

    var now: Instant {
        if usesRoutineInstant, let instant = Self.routineInstant.withLock({ $0 }) { return instant }
        return system.now
    }

    /// Preserve the real clock for Workspace timer deadlines.
    func sleep(until deadline: Instant) async throws {
        try await system.sleep(until: deadline)
    }
}
#endif

/// Exercise the real Workspace and Rust transport with a disposable protocol fixture.
@main struct WorkspaceChecks {
    /// Capture the next activity coordinate before submitting a turn.
    private static func activityEnd(_ project: Project?) -> Int {
        (project?.buildHistoryDiscardedCount ?? 0) + (project?.events.count ?? 0)
    }

    /// Verify below-target continuation through exhaustion and unsupported reports until allowance pauses it.
    @MainActor private static func verifyBelowTargetRoutines(workspace: Workspace, directory: URL) async throws {
        let deny = directory.appendingPathComponent("deny-allowance")
        let sustained = ImprovementRoutine(name: "Fixture duration", prompt: "mock sustained routine", automatic: false, passes: 2, minimumWorkingMinutes: 1)
        await workspace.runRoutine(sustained)
        try await until("sustained continuation past exhaustion until allowance pause") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.improvementTiming?.contains("minimum unmet") == true)
        precondition(workspace.project?.events.contains(where: { $0.contains("continuation 2") }) == true)
        precondition(workspace.project?.improvementSequenceStatus == "Paused")
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        let eventOffset = activityEnd(workspace.project)
        let unproductive = ImprovementRoutine(name: "Fixture unproductive", prompt: "mock unsupported progress", automatic: false, passes: 2, minimumWorkingMinutes: 60)
        await workspace.runRoutine(unproductive)
        try await until("unproductive routine continues until allowance pause") { !workspace.building && !workspace.startingBuild }
        let unproductiveEvents = activity(workspace.project, since: eventOffset)
        precondition(unproductiveEvents.filter { $0.hasPrefix("Improvement started") }.count == 3)
        precondition(unproductiveEvents.filter { $0.hasPrefix("Improvement evidence") }.count == 3)
        precondition(unproductiveEvents.contains(where: {
            BuildActivity.recordedCommand(in: $0) != nil && BuildActivity.isFailure($0) && $0.contains("exited with code 7")
        }))
        precondition(workspace.project?.improvementTiming?.contains("minimum unmet") == true)
        precondition(workspace.project?.improvementSequenceStatus == "Paused")
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        print("Workspace continued a timed routine after unsupported progress claims until the allowance paused")
        let markerOffset = activityEnd(workspace.project)
        let markerRecovery = ImprovementRoutine(name: "Fixture marker recovery", prompt: "mock bare marker recovery", automatic: false, passes: 1, minimumWorkingMinutes: 60)
        await workspace.runRoutine(markerRecovery)
        try await until("bare marker recovery continues with substantive work") { !workspace.busy }
        let markerEvents = activity(workspace.project, since: markerOffset)
        precondition(markerEvents.filter { $0.hasPrefix("Improvement started") }.count == 3)
        precondition(workspace.project?.messages.last?.text.contains("Recovered useful work.") == true)
        precondition(workspace.project?.improvementSequenceStatus == "Paused")
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        print("Workspace recovered from a marker-only turn with the prior meaningful report and concrete next action")

        let contextOffset = activityEnd(workspace.project)
        let contextRecovery = ImprovementRoutine(name: "Fixture context recovery", prompt: "mock context refresh", automatic: false, passes: 1, minimumWorkingMinutes: 60)
        await workspace.runRoutine(contextRecovery)
        try await until("context refresh restores productive work") { !workspace.busy }
        let contextEvents = activity(workspace.project, since: contextOffset)
        precondition(contextEvents.filter { $0.hasPrefix("Improvement started") }.count == 5)
        precondition(contextEvents.filter { $0.hasPrefix("Improvement context refresh completed") }.count == 1)
        precondition(workspace.project?.messages.last?.text.contains("Productive recovery after context refresh.") == true)
        precondition(workspace.project?.routineCompactionPreviousTurnID == nil)
        precondition(workspace.project?.routineCompactionTurnID == nil)
        precondition(workspace.project?.improvementTiming?.contains("minimum unmet") == true)
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        print("Workspace refreshed context on the same thread after repeated unsupported reports and recovered productive work")

        let holdRefresh = directory.appendingPathComponent("hold-context-refresh")
        let refreshHeld = directory.appendingPathComponent("context-refresh-held")
        try Data().write(to: holdRefresh)
        let stopOffset = activityEnd(workspace.project)
        let stoppedRefresh = ImprovementRoutine(name: "Fixture context refresh Stop", prompt: "mock context refresh stop", automatic: false, passes: 1, minimumWorkingMinutes: 60)
        await workspace.runRoutine(stoppedRefresh)
        try await until("auxiliary refresh active") { FileManager.default.fileExists(atPath: refreshHeld.path) }
        await workspace.interrupt(plan: false)
        try await until("Stop confirms context refresh interruption") { !workspace.busy }
        try FileManager.default.removeItem(at: holdRefresh)
        try FileManager.default.removeItem(at: refreshHeld)
        precondition(workspace.project?.buildStatus == "Interrupted")
        precondition(workspace.project?.routineCompactionPreviousTurnID == nil)
        precondition(workspace.project?.routineCompactionTurnID != workspace.project?.buildTurnID)
        precondition(workspace.project?.buildSubmissionPending != true)
        precondition(workspace.project?.improvementTiming?.contains("minimum unmet") == true)
        precondition(activity(workspace.project, since: stopOffset).filter { $0.hasPrefix("Improvement started") }.count == 4)
        let writer = workspace.project?.buildTurnID
        let reports = workspace.project?.messages.count
        await workspace.reconcile()
        precondition(workspace.project?.buildTurnID == writer && workspace.project?.messages.count == reports)
        precondition(workspace.project?.buildStatus == "Interrupted")
        print("Workspace stopped an active auxiliary context refresh and recovered without replacing the writer report")

        let repeatedOffset = activityEnd(workspace.project)
        var repeatedProgress = ImprovementRoutine.standard
        repeatedProgress.name = "Fixture repeated progress"
        repeatedProgress.passes = 1
        repeatedProgress.minimumWorkingMinutes = 60
        await workspace.runRoutine(repeatedProgress)
        try await until("repeated verification-only report triggers further discovery") { !workspace.building && !workspace.startingBuild }
        let repeatedEvents = activity(workspace.project, since: repeatedOffset)
        precondition(repeatedEvents.filter { $0.hasPrefix("Improvement started") }.count == 4)
        precondition(workspace.project?.improvementTiming?.contains("minimum unmet") == true)
        precondition(workspace.project?.improvementSequenceStatus == "Paused")
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        print("Workspace continued despite repeated check-only reports until the allowance paused")

    }

    /// Read retained activity added since a captured coordinate.
    private static func activity(_ project: Project?, since offset: Int) -> ArraySlice<String> {
        (project?.events ?? []).dropFirst(max(0, offset - (project?.buildHistoryDiscardedCount ?? 0)))
    }

    @MainActor static func main() async throws {
#if BLUEPRINT_WORKSPACE_FOCUSED
        try await runFocusedCase()
#else
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("blueprint-workspace-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = directory.appendingPathComponent("state")
        let firstRoot = directory.appendingPathComponent("First")
        let secondRoot = directory.appendingPathComponent("Second")
        try FileManager.default.createDirectory(at: firstRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondRoot, withIntermediateDirectories: true)
        let mock = directory.appendingPathComponent("mock-codex")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[2]), to: mock)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
        let helper = URL(fileURLWithPath: CommandLine.arguments[1])
        let defaultsName = "local.blueprint.tests." + UUID().uuidString
        let preferences = UserDefaults(suiteName: defaultsName)!
        defer { preferences.removePersistentDomain(forName: defaultsName) }
        var first = Project(name: "First", root: firstRoot.path)
        first.improvementRoutines = []
        first.buildThread = "never-materialized"
        first.buildStatus = "Building"
        var second = Project(name: "Second", root: secondRoot.path)
        second.improvementRoutines = []
        let thirdRoot = directory.appendingPathComponent("Uncertain")
        try FileManager.default.createDirectory(at: thirdRoot, withIntermediateDirectories: true)
        var uncertain = Project(name: "Uncertain", root: thirdRoot.path)
        uncertain.buildThread = "unconfirmed-thread"
        uncertain.buildSubmissionPending = true
        uncertain.buildRevision = "previous-confirmed-revision"
        uncertain.pendingBuildRevision = "uncertain-revision"
        uncertain.buildStatus = "Building"
        uncertain.events = ["Previous development submission"]
        let activeRoot = directory.appendingPathComponent("Recovered")
        try FileManager.default.createDirectory(at: activeRoot, withIntermediateDirectories: true)
        var recovered = Project(name: "Recovered", root: activeRoot.path)
        recovered.buildThread = "fixture-stored-active"
        recovered.buildTurnID = "fixture-stored-turn"
        recovered.buildStatus = "Building"
        let interruptedRoutineRoot = directory.appendingPathComponent("InterruptedRoutine")
        try FileManager.default.createDirectory(at: interruptedRoutineRoot, withIntermediateDirectories: true)
        var interruptedRoutine = Project(name: "Interrupted routine", root: interruptedRoutineRoot.path)
        interruptedRoutine.buildThread = "fixture-stored-routine"
        interruptedRoutine.buildTurnID = "fixture-previous-pass"
        interruptedRoutine.buildSubmissionPending = true
        interruptedRoutine.buildStatus = "Building"
        interruptedRoutine.buildSummary = "Prior continuation result"
        interruptedRoutine.improvementProgress = "Continuation in progress"
        interruptedRoutine.improvementTiming = "Sustained · 8m 20s active / 15m 0s minimum"
        var retentionFixture = Project(name: "Retention", root: directory.appendingPathComponent("Retention").path)
        retentionFixture.events = (0..<850).map { "Fixture log \($0)" }
        retentionFixture.buildSummary = "Retained summary"
        let recoveryProposal = IdeaProposal(name: "Recovered Idea", summary: "Recovered conversation", specification: "# Recovered Idea\nRequirements")
        let recoveryIntent = IdeaCreationIntent(parent: directory.resolvingSymlinksInPath().path, folder: "RecoveredIdea", proposal: recoveryProposal)
        var recoveryIdea = Project(name: "Recovering", root: "")
        recoveryIdea.messages = [Message(role: "user", text: "Retain this conversation")]
        recoveryIdea.draft = ProjectDraft(text: "Retain my unsent draft", images: [])
        recoveryIdea.ideaStudio = IdeaStudioState(proposal: recoveryProposal, creation: recoveryIntent)
        try recoveryIntent.create(studio: recoveryIdea.ideaStudio!)
        let abandonedIntent = IdeaCreationIntent(parent: directory.resolvingSymlinksInPath().path, folder: "NeverPublished", proposal: recoveryProposal)
        var abandonedIdea = Project(name: "Abandoned attempt", root: "")
        abandonedIdea.ideaStudio = IdeaStudioState(proposal: recoveryProposal, creation: abandonedIntent)
        abandonedIdea.draft = ProjectDraft(text: "Retain this private draft", images: [])
        try ProjectStore.save([first, second, uncertain, recovered, interruptedRoutine, retentionFixture, recoveryIdea, abandonedIdea], to: state)
        try state.appendingPathComponent("projects.json").path.write(to: directory.appendingPathComponent("assert-intent-path"), atomically: true, encoding: .utf8)
        let activeMarker = directory.appendingPathComponent("stored-turn-state.json")
        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-stored-active", "turnId": "fixture-stored-turn", "status": "inProgress"]).write(to: activeMarker, options: .atomic)
        let store = ProjectStoreWriter(location: state)
        let blockedInstructions = state.appendingPathComponent("planner.md")
        try FileManager.default.createDirectory(at: blockedInstructions, withIntermediateDirectories: false)
        let relay = Relay(helper: helper, codex: mock.path, requestTimeout: .seconds(6))
        defer { relay.stop() }
        var opened: [URL] = []
        let workspace = Workspace(relay: relay, storeLocation: state, preferences: preferences, store: store, openLoginURL: { url in
            opened.append(url)
            return true
        }, computerRecoveryDelay: .seconds(2), computerQuietDelay: .seconds(4))
        defer { removeFixtureScratch(workspace.projects) }
        var existingLease: ProjectStoreLease? = try ProjectStore.acquireInstanceLease(at: state)
        let privateStateBeforeConflict = try Data(contentsOf: state.appendingPathComponent("projects.json"))
        await workspace.connect()
        precondition(existingLease != nil && workspace.privateStoreInUse && workspace.privateStoreError != nil && workspace.busy)
        precondition(!workspace.connected && workspace.projects.isEmpty && relay.connectionID == nil)
        let duplicateQuit = await workspace.prepareForQuit()
        precondition(duplicateQuit && (try? Data(contentsOf: state.appendingPathComponent("projects.json"))) == privateStateBeforeConflict)
        existingLease = nil
        await workspace.connect()
        precondition(workspace.connected && workspace.selected == first.id && workspace.canComposeRequest)
        let recoveredIdea = workspace.projects.first { $0.id == recoveryIdea.id }
        let recoveredUnpublished = workspace.projects.first { $0.id == abandonedIdea.id }
        precondition(recoveredIdea?.isIdea == false && recoveredIdea?.root == recoveryIntent.destination.path
                     && recoveredIdea?.messages.first?.text == "Retain this conversation" && recoveredIdea?.draft?.text == "Retain my unsent draft")
        precondition(recoveredUnpublished?.isIdea == true && recoveredUnpublished?.ideaStudio?.creation == nil
                     && recoveredUnpublished?.draft?.text == "Retain this private draft" && !abandonedIntent.wasPublished())
        print("Workspace recovered published and unpublished idea creation intents without losing conversation or draft")
        let reviewCandidate = firstRoot.appendingPathComponent("dist/Blueprint.app")
        try FileManager.default.createDirectory(at: reviewCandidate, withIntermediateDirectories: true)
        precondition(workspace.openArtifactLink(URL(string: "dist/Blueprint.app")!))
        let firstReview = workspace.localUpdateReviewRequest
        precondition(firstReview?.projectID == first.id && workspace.connected && !workspace.preparingToQuit)
        precondition(workspace.openArtifactLink(reviewCandidate))
        let secondReview = workspace.localUpdateReviewRequest
        precondition(secondReview?.projectID == first.id && secondReview != firstReview && !workspace.preparingToQuit)
        precondition(workspace.openArtifactLink(secondRoot.appendingPathComponent("dist/Blueprint.app")))
        precondition(workspace.localUpdateReviewRequest == secondReview && workspace.error != nil && !workspace.preparingToQuit)
        workspace.error = nil
        print("Workspace candidate links emit review-only requests for the selected project")
        precondition(workspace.privateStoreError == nil && !workspace.privateStoreInUse)
        print("Workspace blocks duplicate private-state ownership before loading or connecting and retries after lease release")
        precondition(workspace.buildLogRetention == 500)
        let migrated = workspace.projects.first(where: { $0.id == retentionFixture.id })
        precondition(migrated?.events.count == 500 && migrated?.events.first == "Fixture log 350")
        precondition(migrated?.buildSummary == retentionFixture.buildSummary && migrated?.buildHistoryTrimmed == true)
        workspace.setBuildLogRetention(100)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let savedRetention = ProjectStore.load(from: state).first(where: { $0.id == retentionFixture.id })
        precondition(savedRetention?.events.count == 100 && savedRetention?.events.first == "Fixture log 750")
        precondition(savedRetention?.events.last == "Fixture log 849" && savedRetention?.buildSummary == "Retained summary")
        let reopenedRetention = Workspace(storeLocation: state, preferences: preferences)
        precondition(reopenedRetention.buildLogRetention == 100)
        workspace.setBuildLogRetention(500)
        precondition(workspace.projects.first(where: { $0.id == retentionFixture.id })?.events.count == 100)
        print("Workspace build log migration, configurable retention and persisted summaries passed")
        precondition(workspace.project?.buildThread == nil && workspace.project?.buildStatus == "Interrupted")
        precondition(workspace.instructionLoadFailed && workspace.instructionError != nil && workspace.instructionSaveStatus == .unchanged)
        try FileManager.default.removeItem(at: blockedInstructions)
        let restoredInstructions = "Existing private instructions recovered after the startup read failure"
        try restoredInstructions.write(to: blockedInstructions, atomically: true, encoding: .utf8)
        workspace.checkpointPrivateState()
        let instructionReadCheckpoint = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushPrivateState { continuation.resume(returning: $0) }
        }
        try instructionReadCheckpoint.get()
        let checkpointedInstructions = try String(contentsOf: blockedInstructions, encoding: .utf8)
        precondition(checkpointedInstructions == restoredInstructions)
        precondition(workspace.instructionLoadFailed && workspace.instructionError != nil)
        await workspace.retryInstructionLoad()
        precondition(workspace.instructions == restoredInstructions && !workspace.instructionLoadFailed && workspace.instructionError == nil && workspace.instructionSaveStatus == .unchanged)
        print("Workspace initial instruction read failure preserved recoverable custom text and retried loading")
        await workspace.signIn()
        precondition(workspace.loginPending && opened.count == 1 && opened.first?.host == "auth.openai.com")
        await workspace.signIn()
        precondition(opened.count == 1)
        await workspace.cancelSignIn()
        try await until("canceled sign-in leaves managed account available") { !workspace.loginPending && workspace.connected }
        precondition(workspace.error == nil)
        let badLogin = directory.appendingPathComponent("bad-login")
        try Data().write(to: badLogin)
        await workspace.signIn()
        precondition(opened.count == 1 && !workspace.loginPending && workspace.error != nil)
        try FileManager.default.removeItem(at: badLogin)
        workspace.error = nil
        print("Workspace managed sign-in start, duplicate prevention and cancel passed")

        let sessionListing = directory.appendingPathComponent("saved-session-list.json")
        let firstList: [JSON] = [["id": "older-fixture-session", "name": "Older fixture"]]
        let latestList: [JSON] = [["id": "fixture-other-session", "name": "Latest fixture"], ["id": "fixture-other-session", "name": "Duplicate page entry"]]
        try JSONSerialization.data(withJSONObject: firstList).write(to: sessionListing)
        try Data().write(to: directory.appendingPathComponent("hold-session-list"))
        let delayedListing = Task { await workspace.loadSavedSessions() }
        try await until("older listing captured") { FileManager.default.fileExists(atPath: directory.appendingPathComponent("captured-session-list").path) }
        try JSONSerialization.data(withJSONObject: latestList).write(to: sessionListing)
        let newListingLoaded = await workspace.loadSavedSessions()
        precondition(newListingLoaded && workspace.savedSessions.map(\.id) == ["fixture-other-session"])
        try Data().write(to: directory.appendingPathComponent("release-session-list"))
        let oldListingLoaded = await delayedListing.value
        precondition(!oldListingLoaded && workspace.savedSessions.map(\.id) == ["fixture-other-session"])

        let listingInvalidated = Mutex(false)
        withObservationTracking { _ = workspace.savedSessions } onChange: {
            listingInvalidated.withLock { $0 = true }
        }
        let unchangedListingLoaded = await workspace.loadSavedSessions()
        precondition(unchangedListingLoaded && !listingInvalidated.withLock { $0 })
        let changedMetadata: [JSON] = [["id": "fixture-other-session", "name": "Updated fixture", "status": ["type": "active"]]]
        try JSONSerialization.data(withJSONObject: changedMetadata).write(to: sessionListing)
        let changedListingLoaded = await workspace.loadSavedSessions()
        precondition(changedListingLoaded && listingInvalidated.withLock { $0 })
        precondition(workspace.savedSessions.first?.name == "Updated fixture" && workspace.savedSessions.first?.reportedStatus == "Active")
        try JSONSerialization.data(withJSONObject: latestList).write(to: sessionListing)
        let restoredListingLoaded = await workspace.loadSavedSessions()
        precondition(restoredListingLoaded && workspace.savedSessions.first?.name == "Latest fixture")
        print("Workspace saved-session listing avoids redundant observation and publishes changed metadata")

        let originalStoredTurn = try Data(contentsOf: activeMarker)
        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-other-session", "turnId": "fixture-other-turn", "status": "completed",
            "items": [["id": "fixture-history-item", "type": "agentMessage", "text": "Account-scoped stored fixture"]]]).write(to: activeMarker, options: .atomic)
        let loadedHistory = await workspace.inspectSavedSession("fixture-other-session")
        precondition(loadedHistory && workspace.savedSessionEvents == ["Account-scoped stored fixture"])
        workspace.releaseSavedSessionHistory()
        precondition(workspace.savedSessions.isEmpty && workspace.savedSessionEvents.isEmpty && workspace.savedSessionStatus.isEmpty)
        let reopenedList = await workspace.loadSavedSessions()
        precondition(reopenedList && workspace.savedSessions.map(\.id) == ["fixture-other-session"])
        let reopenedHistory = await workspace.inspectSavedSession("fixture-other-session")
        precondition(reopenedHistory && workspace.savedSessionEvents == ["Account-scoped stored fixture"])
        workspace.setBuildLogRetention(100)
        let longStoredItems = (0..<240).map { ["id": "history-\($0)", "type": "agentMessage", "text": "Stored activity \($0)"] }
        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-other-session", "turnId": "fixture-other-turn", "status": "completed",
            "items": longStoredItems]).write(to: activeMarker, options: .atomic)
        let limitedHistoryLoaded = await workspace.inspectSavedSession("fixture-other-session")
        precondition(limitedHistoryLoaded && workspace.savedSessionEvents.count == 100)
        precondition(workspace.savedSessionEvents.first == "Stored activity 140" && workspace.savedSessionEvents.last == "Stored activity 239")
        workspace.setBuildLogRetention(500)
        let historyContext = workspace.savedSessionContextRevision
        try Data().write(to: directory.appendingPathComponent("session-history-account-update"))
        let staleHistoryLoaded = await workspace.inspectSavedSession("fixture-other-session")
        precondition(!staleHistoryLoaded && workspace.savedSessionContextRevision != historyContext)
        precondition(workspace.savedSessionEvents.isEmpty && workspace.savedSessions.isEmpty && workspace.savedSessionStatus.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("stale-session-page-requested").path))
        try originalStoredTurn.write(to: activeMarker, options: .atomic)
        try await until("managed account reverified after saved history invalidation") { workspace.connected }

        let currentListingLoaded = await workspace.loadSavedSessions()
        precondition(currentListingLoaded && workspace.savedSessions.map(\.id) == ["fixture-other-session"])
        try Data().write(to: directory.appendingPathComponent("session-list-account-update"))
        let staleAccountListing = await workspace.loadSavedSessions()
        precondition(!staleAccountListing && workspace.savedSessions.isEmpty && workspace.savedSessionError == nil)
        try FileManager.default.removeItem(at: sessionListing)
        try await until("managed account reverified after saved list invalidation") { workspace.connected }
        print("Workspace saved session history rejected out-of-order and account-invalidated responses")

        let failedCatalog = directory.appendingPathComponent("fail-model-list")
        try Data().write(to: failedCatalog)
        try Data().write(to: directory.appendingPathComponent("session-list-account-update"))
        let accountConnection = relay.connectionID
        let staleCatalogCheck = await workspace.loadSavedSessions()
        precondition(!staleCatalogCheck && !workspace.connected)
        try await until("managed account model discovery failure published") { workspace.status.contains("Account verification failed") }
        precondition(!workspace.canComposeRequest && workspace.models.isEmpty && workspace.allowance == nil)
        precondition(relay.connectionID == accountConnection, "Account verification failure unnecessarily severed the live helper")
        try FileManager.default.removeItem(at: failedCatalog)
        let paginatedCatalog = directory.appendingPathComponent("paginate-model-list")
        try Data().write(to: paginatedCatalog)
        workspace.model = "missing-previous-model"
        await workspace.connect()
        precondition(workspace.canComposeRequest && workspace.models.map(\.id) == ["fixture-extra", "fixture-model"])
        precondition(workspace.model == "fixture-model" && workspace.effort == "low")
        try FileManager.default.removeItem(at: paginatedCatalog)
        workspace.error = nil
        print("Workspace revokes stale account readiness on discovery failure and discovers all paginated models on reconnect")
        try Data().write(to: directory.appendingPathComponent("model-page-account-update"))
        try Data().write(to: directory.appendingPathComponent("session-list-account-update"))
        let invalidatedModelPage = await workspace.loadSavedSessions()
        precondition(!invalidatedModelPage)
        try await until("refreshed account catalog invalidated the previous page") { workspace.canComposeRequest && workspace.models.map(\.id) == ["fixture-model"] }
        precondition(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("stale-model-page-requested").path))
        print("Workspace rejects stale model catalog pages across account changes")

        let projectInvalidated = Mutex(false)
        let composerInvalidated = Mutex(false)
        let presentationInvalidated = Mutex(false)
        withObservationTracking { _ = workspace.project; _ = workspace.currentActivity } onChange: {
            projectInvalidated.withLock { $0 = true }
        }
        workspace.composer = "mock immediate"
        withObservationTracking { _ = workspace.composer } onChange: {
            composerInvalidated.withLock { $0 = true }
        }
        withObservationTracking { _ = workspace.composerPresentation } onChange: {
            presentationInvalidated.withLock { $0 = true }
        }
        workspace.updateComposerFromEditor("mock immediate pla")
        precondition(!composerInvalidated.withLock { $0 })
        precondition(workspace.composer == "mock immediate pla")
        workspace.composer = "mock immediate plan"
        precondition(composerInvalidated.withLock { $0 })
        workspace.checkpointDraft()
        precondition(workspace.project?.draft?.text == "mock immediate plan")
        precondition(!projectInvalidated.withLock { $0 } && !presentationInvalidated.withLock { $0 })
        print("Workspace native typing keeps the local editor and project observation stable; external replacements invalidate the editor")
        await workspace.send()
        try await until("early planning terminal") { !workspace.planning && !workspace.startingPlan }
        precondition(workspace.project?.messages.count == 2)
        precondition(workspace.project?.messages.last?.text.contains("completed before") == true)

        workspace.composer = "mock stale plan"
        await workspace.send()
        try await until("stale planning terminal ignored") { !workspace.planning && !workspace.startingPlan }
        precondition(workspace.project?.messages.count == 4)
        precondition(workspace.project?.messages.last?.text.contains("completed before") == true)
        print("Workspace early and stale planning notifications passed")

        workspace.composer = "mock stale tool"
        await workspace.send()
        try await until("valid scoped planning callback") { !workspace.planning && !workspace.startingPlan }
        let specification = firstRoot.appendingPathComponent(".blueprint/mock-plan.md")
        precondition(FileManager.default.fileExists(atPath: specification.path))
        precondition(!FileManager.default.fileExists(atPath: firstRoot.appendingPathComponent(".blueprint/stale-fixture.md").path))
        let staleDecision = try json(directory.appendingPathComponent("decision-stale-tool.json"))
        precondition(staleDecision["success"] as? Bool == false)
        let currentDecision = try json(directory.appendingPathComponent("decision-tool.json"))
        precondition(currentDecision["success"] as? Bool == true)
        print("Workspace confirmed-turn artifact callback scope passed")

        workspace.composer = "mock queue improvement"
        await workspace.send()
        try await until("chat checklist callback") { !workspace.planning && !workspace.startingPlan }
        let staleQueue = try json(directory.appendingPathComponent("decision-stale-queue.json"))
        let acceptedQueue = try json(directory.appendingPathComponent("decision-queue.json"))
        precondition(staleQueue["success"] as? Bool == false && acceptedQueue["success"] as? Bool == true)
        let chatItem = workspace.project?.improvementWorkItems?.first { $0.title == "Fixture chat priority" }
        precondition(chatItem?.userNotes == "Check on a compact window" && chatItem?.effectivePriority == .high)
        precondition(workspace.project?.improvementWorkItems?.contains(where: { $0.title == "Stale priority" }) == false)
        workspace.setImprovementPriority(chatItem!.id, priority: .low)
        precondition(workspace.project?.improvementWorkItems?.first { $0.id == chatItem!.id }?.effectivePriority == .low)
        print("Workspace scoped chat checklist additions, follow-up notes and user priority passed")


        workspace.selectedArtifact = ".blueprint/mock-plan.md"
        workspace.composer = "mock conflict tool"
        await workspace.send()
        precondition(workspace.planning)
        let contextualPrompt = try String(contentsOf: directory.appendingPathComponent("planning-prompt.txt"), encoding: .utf8)
        precondition(contextualPrompt.contains("Last explicitly selected portable artifact: .blueprint/mock-plan.md"))
        precondition(contextualPrompt.localizedCaseInsensitiveContains("selection does not authorize an edit"))
        let stablePageURL = directory.appendingPathComponent("decision-conflict-stable-page.json")
        try await until("first two specification pages read") { (try? json(stablePageURL))?["success"] as? Bool == true }
        try "# External edit\nKeep this real external version.\n".write(to: specification, atomically: true, encoding: .utf8)
        try Data().write(to: directory.appendingPathComponent("emit-tool"))
        try await until("conflict reread and retry") { !workspace.planning && !workspace.startingPlan }
        let nextPage = try json(directory.appendingPathComponent("decision-conflict-next-page.json"))
        let nextPageContent = nextPage["contentItems"] as? [JSON]
        precondition(nextPage["success"] as? Bool == false && (nextPageContent?.first?["text"] as? String)?.contains("offset 0") == true)
        let conflicting = try json(directory.appendingPathComponent("decision-conflict-write.json"))
        let reread = try json(directory.appendingPathComponent("decision-conflict-read.json"))
        let retried = try json(directory.appendingPathComponent("decision-conflict-retry.json"))
        precondition(conflicting["success"] as? Bool == false && reread["success"] as? Bool == true && retried["success"] as? Bool == true)
        let merged = try String(contentsOf: specification, encoding: .utf8)
        precondition(merged.contains("Keep this real external version.") && merged.contains("Merged by fixture."))
        print("Workspace rejects mixed-revision pages and stale saves, then accepts exact reread and retry")

        let unicodeArtifact = firstRoot.appendingPathComponent(".blueprint/東京.md")
        try "# Unicode discovery fixture".write(to: unicodeArtifact, atomically: true, encoding: .utf8)
        workspace.composer = "mock discover artifacts"
        await workspace.send()
        try await until("scoped artifact discovery completed") { !workspace.planning && !workspace.startingPlan }
        let discoveryResult = try json(directory.appendingPathComponent("decision-discovery.json"))
        let discoveryContent = discoveryResult["contentItems"] as? [JSON] ?? []
        precondition(discoveryResult["success"] as? Bool == true && (discoveryContent.first?["text"] as? String)?.contains("東京.md") == true)
        try FileManager.default.removeItem(at: unicodeArtifact)
        print("Workspace isolated planner discovered the observed non-ASCII artifact without an index")

        workspace.newIdea()
        try await until("idea scope cleared") { workspace.isIdea && workspace.canComposeRequest }
        let ideaID = workspace.selected
        precondition(workspace.project?.root == "" && workspace.artifacts.isEmpty)
        let ideaReference = directory.appendingPathComponent("idea-reference.png")
        let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNQCbkGAAHuAU9rNolZAAAAAElFTkSuQmCC")!
        try tinyPNG.write(to: ideaReference)
        guard let ideaImport = workspace.beginAttachmentImport([ideaReference], projectID: ideaID!) else {
            preconditionFailure("Private idea image import failed to start")
        }
        await ideaImport.value
        guard let privateReference = workspace.attachments.first else { preconditionFailure("Private image not retained") }
        precondition(privateReference.path.hasPrefix(state.path + "/ideas/") && !FileManager.default.fileExists(atPath: firstRoot.appendingPathComponent(".blueprint/assets/" + privateReference.lastPathComponent).path))
        workspace.beginIdeaImport()
        let largeIdea = "mock idea import\n" + String(repeating: "a", count: 75_100) + " Exact final weather requirement."
        workspace.composer = largeIdea
        await workspace.send()
        try await until("private idea proposal completed") { !workspace.planning && !workspace.startingPlan }
        guard let idea = workspace.project, let studio = idea.ideaStudio, let proposal = studio.proposal else {
            preconditionFailure("Idea proposal missing")
        }
        precondition(studio.importedPrompts == [largeIdea] && idea.messages.first?.text == largeIdea)
        precondition(idea.messages.first?.images == [privateReference.path])
        let ideaImageInput = try json(directory.appendingPathComponent("idea-image-input.json"))
        precondition(ideaImageInput["count"] as? Int == 1 && ideaImageInput["validPNG"] as? Bool == true)
        precondition(studio.documents.first?.path == ".blueprint/decisions.md")
        precondition(proposal.name == "Weather App" && idea.preparedDevelopmentTask == nil)
        let deniedWrite = try json(directory.appendingPathComponent("decision-idea-forbidden-write.json"))
        let deniedBuild = try json(directory.appendingPathComponent("decision-idea-forbidden-build.json"))
        let deniedPrematureProposal = try json(directory.appendingPathComponent("decision-idea-premature-proposal.json"))
        let exactRead = try json(directory.appendingPathComponent("decision-idea-read.json"))
        let exactContent = exactRead["contentItems"] as? [JSON] ?? []
        precondition(deniedWrite["success"] as? Bool == false && deniedBuild["success"] as? Bool == false)
        precondition(deniedPrematureProposal["success"] as? Bool == false)
        precondition(exactRead["success"] as? Bool == true && (exactContent.first?["text"] as? String)?.contains("Exact final weather requirement.") == true)
        precondition(!FileManager.default.fileExists(atPath: firstRoot.appendingPathComponent(".blueprint/forbidden.md").path))
        let prematureBuild = await workspace.build(brief: "Forbidden", runImprovements: false)
        precondition(!prematureBuild && workspace.isIdea)
        let parent = directory.resolvingSymlinksInPath().path
        let staleProposal = IdeaProposal(name: proposal.name, summary: proposal.summary, specification: proposal.specification)
        let staleCreation = await workspace.createIdeaProject(staleProposal, parent: parent, folder: "StaleProposal")
        precondition(!staleCreation && workspace.isIdea && !FileManager.default.fileExists(atPath: directory.appendingPathComponent("StaleProposal").path))
        workspace.beginIdeaImport()
        workspace.composer = "Pending new requirement for the proposal"
        let pendingImportCreation = await workspace.createIdeaProject(proposal, parent: parent, folder: "PendingImport")
        precondition(!pendingImportCreation && workspace.project?.ideaStudio?.canCreateProject == false)
        precondition(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("PendingImport").path))
        precondition(workspace.composer == "Pending new requirement for the proposal")
        workspace.cancelIdeaImport()
        workspace.composer = ""
        precondition(workspace.project?.ideaStudio?.canCreateProject == true)
        let ideaMetadata = state.appendingPathComponent("projects.json")
        let ideaBackup = state.appendingPathComponent("idea-metadata-fixture-backup.json")
        try FileManager.default.moveItem(at: ideaMetadata, to: ideaBackup)
        try FileManager.default.createDirectory(at: ideaMetadata, withIntermediateDirectories: false)
        let failedCreation = await workspace.createIdeaProject(proposal, parent: parent, folder: "MustNotBeCreated")
        precondition(!failedCreation && workspace.isIdea && !FileManager.default.fileExists(atPath: directory.appendingPathComponent("MustNotBeCreated").path))
        try await until("failed idea checkpoint exposed") { workspace.projectPersistenceError != nil }
        try FileManager.default.removeItem(at: ideaMetadata)
        try FileManager.default.moveItem(at: ideaBackup, to: ideaMetadata)
        workspace.checkpointPrivateState()
        try await until("idea checkpoint recovered") { workspace.projectPersistenceError == nil }
        let created = await workspace.createIdeaProject(proposal, parent: parent, folder: "WeatherApp")
        precondition(created && workspace.selected == ideaID && !workspace.isIdea)
        precondition(workspace.project?.messages.first?.text == largeIdea && workspace.project?.buildThread == nil)
        let publishedReference = directory.appendingPathComponent("WeatherApp/.blueprint/assets/" + privateReference.lastPathComponent)
        precondition(FileManager.default.fileExists(atPath: publishedReference.path))
        precondition(workspace.project?.messages.first?.images.first == publishedReference.resolvingSymlinksInPath().path)
        let imported = try String(contentsOf: directory.appendingPathComponent("WeatherApp/.blueprint/imported-specification-1.md"), encoding: .utf8)
        precondition(imported == largeIdea && workspace.artifacts.contains(where: { $0.path == ".blueprint/product.md" }))
        workspace.select(first.id)
        try await until("previous project rebound after idea promotion") { workspace.selected == first.id && workspace.canComposeRequest }
        workspace.error = nil
        print("Workspace idea planning tools, exact oversized import, rejected project access and promotion continuity passed")

        workspace.newIdea()
        try await until("second private idea ready") { workspace.isIdea && workspace.canComposeRequest }
        let interruptedImport = "mock idea interrupted import\n" + String(repeating: "b", count: 70_000) + " Exact final requirement retained."
        workspace.beginIdeaImport()
        workspace.composer = interruptedImport
        await workspace.send()
        try await until("large import interrupted") { !workspace.planning && !workspace.startingPlan }
        precondition(workspace.project?.ideaStudio?.importsAwaitingReview == [0]
                     && workspace.project?.ideaStudio?.importedPrompts == [interruptedImport]
                     && workspace.project?.ideaStudio?.canCreateProject == false)
        workspace.composer = "mock idea resume"
        await workspace.send()
        try await until("resumed import proposal") { !workspace.planning && !workspace.startingPlan }
        let deniedSupersession = try json(directory.appendingPathComponent("decision-idea-supersede-denied.json"))
        precondition(deniedSupersession["success"] as? Bool == false)
        precondition(workspace.project?.ideaStudio?.supersededImports?.isEmpty != false)
        let resumedDenial = try json(directory.appendingPathComponent("decision-idea-resume-premature.json"))
        let resumedTail = try json(directory.appendingPathComponent("decision-idea-resume-tail.json"))
        let resumedContent = resumedTail["contentItems"] as? [JSON] ?? []
        precondition(resumedDenial["success"] as? Bool == false && resumedTail["success"] as? Bool == true
                     && (resumedContent.first?["text"] as? String)?.contains("Exact final requirement retained.") == true)
        precondition(workspace.project?.ideaStudio?.proposal?.name == "Resumed Idea"
                     && workspace.project?.ideaStudio?.importsAwaitingReview.isEmpty == true
                     && workspace.project?.ideaStudio?.canCreateProject == true)
        precondition(!workspace.setIdeaImportSuperseded(1, superseded: true))
        precondition(workspace.setIdeaImportSuperseded(0, superseded: true))
        precondition(workspace.project?.ideaStudio?.supersededImports == [0])
        precondition(workspace.project?.ideaStudio?.canCreateProject == false)
        precondition(workspace.project?.ideaStudio?.importedPrompts == [interruptedImport])
        precondition(!workspace.setIdeaImportSuperseded(0, superseded: true))
        precondition(workspace.setIdeaImportSuperseded(0, superseded: false))
        precondition(workspace.project?.ideaStudio?.importsAwaitingReview == [0])
        precondition(workspace.project?.ideaStudio?.canCreateProject == false)
        workspace.composer = "mock idea resume"
        await workspace.send()
        try await until("restored import fully reviewed again") { !workspace.planning && !workspace.startingPlan }
        precondition(workspace.project?.ideaStudio?.canCreateProject == true)
        precondition(workspace.project?.ideaStudio?.importedPrompts == [interruptedImport])
        print("Workspace preserved exact imported requirements and required explicit historical/restore decisions")
        let resumedIdeaID = workspace.selected!
        let resumedIdeaMessages = workspace.project?.messages.map(\.id)
        precondition(workspace.archiveIdea(resumedIdeaID))
        try await until("archiving the selected idea selects another workspace") { !workspace.busy }
        precondition(workspace.archivedIdeas.contains(where: { $0.id == resumedIdeaID }))
        precondition(!workspace.visibleProjects.contains(where: { $0.id == resumedIdeaID }))
        workspace.select(resumedIdeaID)
        try await until("restored idea has isolated planning scope") { workspace.selected == resumedIdeaID && workspace.canComposeRequest }
        precondition(workspace.project?.messages.map(\.id) == resumedIdeaMessages)
        precondition(workspace.project?.ideaStudio?.importedPrompts == [interruptedImport])
        precondition(!workspace.archivedIdeas.contains(where: { $0.id == resumedIdeaID }))
        precondition(workspace.archiveIdea(resumedIdeaID))
        try await until("archived idea hidden again") { !workspace.busy }
        workspace.newIdea()
        try await until("fresh private idea is ready") { workspace.isIdea && workspace.canComposeRequest }
        let blankIdeaID = workspace.selected!
        precondition(workspace.archiveIdea(blankIdeaID))
        try await until("blank archived idea hidden") { !workspace.busy }
        workspace.newIdea()
        try await until("new idea never reuses an archived blank") { workspace.isIdea && workspace.canComposeRequest }
        precondition(workspace.selected != blankIdeaID)
        precondition(!workspace.removeArchivedIdea(workspace.selected!))
        precondition(!workspace.removeArchivedIdea(first.id))
        let selectedBeforeRemoval = workspace.selected
        precondition(workspace.removeArchivedIdea(blankIdeaID))
        precondition(workspace.selected == selectedBeforeRemoval)
        precondition(!workspace.projects.contains(where: { $0.id == blankIdeaID }))
        precondition(workspace.archivedIdeas.contains(where: { $0.id == resumedIdeaID }))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        precondition(!ProjectStore.load(from: state).contains(where: { $0.id == blankIdeaID }))
        precondition(workspace.archiveIdea(workspace.selected!))
        try await until("new fixture archived") { !workspace.busy }
        workspace.select(first.id)
        try await until("resume previous project after interrupted idea") { workspace.selected == first.id && workspace.canComposeRequest }
        print("Workspace retained incomplete large-import review across a new planning turn and rejected an unread proposal")

        let budgetDocument = firstRoot.appendingPathComponent(".blueprint/context-budget.md")
        let fixtureBody = "# Context checkpoint\nUnique document body.\n" + String(repeating: "A", count: 24_000)
        try fixtureBody.write(to: budgetDocument, atomically: true, encoding: .utf8)
        workspace.selectedArtifact = ".blueprint/context-budget.md"
        workspace.composer = "mock immediate plan"
        await workspace.send()
        try await until("new selected fixture specification presented") { !workspace.planning && !workspace.startingPlan }
        let planningPrompt = directory.appendingPathComponent("planning-prompt.txt")
        let firstPrompt = try String(contentsOf: planningPrompt, encoding: .utf8)
        precondition(firstPrompt.contains("Unique document body.") && firstPrompt.utf8.count < 24_000)
        workspace.composer = "mock immediate plan"
        await workspace.send()
        try await until("unchanged specification turn completed") { !workspace.planning && !workspace.startingPlan }
        let reusedPrompt = try String(contentsOf: planningPrompt, encoding: .utf8)
        precondition(!reusedPrompt.contains("Unique document body."))
        precondition(reusedPrompt.utf8.count < firstPrompt.utf8.count)
        precondition(reusedPrompt.contains("Development state is unchanged"))
        precondition(workspace.project?.planningTokenUsage?.uncachedInput == 2000)
        precondition(workspace.project?.planningTokenUsage?.context == 12000)
        try "# Context checkpoint\nExternal change visible in the next turn.".write(to: budgetDocument, atomically: true, encoding: .utf8)
        workspace.composer = "mock immediate plan"
        await workspace.send()
        try await until("changed specification turn completed") { !workspace.planning && !workspace.startingPlan }
        let changedPrompt = try String(contentsOf: planningPrompt, encoding: .utf8)
        precondition(changedPrompt.contains("External change visible in the next turn.") && !changedPrompt.contains("Unique document body."))
        try FileManager.default.removeItem(at: budgetDocument)
        workspace.composer = "mock immediate plan"
        await workspace.send()
        try await until("removed specification turn completed") { !workspace.planning && !workspace.startingPlan }
        let removedPrompt = try String(contentsOf: planningPrompt, encoding: .utf8)
        precondition(removedPrompt.contains("Previously observed documents absent from this scan: .blueprint/context-budget.md"))
        print("Workspace reused planner context without resending unchanged specification: \(firstPrompt.utf8.count) to \(reusedPrompt.utf8.count) bytes")

        try Data().write(to: directory.appendingPathComponent("session-list-account-update"))
        let invalidatedPlanningSession = await workspace.loadSavedSessions()
        precondition(!invalidatedPlanningSession)
        try await until("managed account reverified before new planning turn") { workspace.connected }
        workspace.composer = "mock immediate plan"
        await workspace.send()
        try await until("new isolated planner after account invalidation") { !workspace.planning && !workspace.startingPlan }
        let refreshedAccountPrompt = try String(contentsOf: planningPrompt, encoding: .utf8)
        precondition(refreshedAccountPrompt.contains("Current specification excerpts:"))
        precondition(!refreshedAccountPrompt.contains("No repeated document bodies"))
        workspace.composer = "mock duplicate planning"
        await workspace.send()
        try await until("planning terminal items merged once") { !workspace.planning && !workspace.startingPlan }
        precondition(workspace.project?.messages.last?.text == "First planning update.\n\nTerminal planning summary.")
        print("Workspace recovered missing final planning response without duplicated live events")
        let planTurnCount = directory.appendingPathComponent("turn-request-count")
        let beforeSilentPlan = Int(try String(contentsOf: planTurnCount, encoding: .utf8))!
        workspace.composer = "mock silent plan"
        await workspace.send()
        precondition(workspace.planning)
        try await until("quiet planner recovered missing ordinary terminal", timeout: 24) { !workspace.planning }
        precondition(workspace.project?.messages.last?.text == "Earlier saved planning message.\n\nLater live planning message.")
        let afterSilentPlan = Int(try String(contentsOf: planTurnCount, encoding: .utf8))
        precondition(afterSilentPlan == beforeSilentPlan + 1)
        print("Workspace recovered a quiet planner terminal in saved message order without issuing a replacement turn")

        let unreadable = firstRoot.appendingPathComponent(".blueprint/unreadable.md")
        try Data([0xff]).write(to: unreadable)
        let partialHandoff = await workspace.refresh(force: true)
        precondition(partialHandoff && workspace.handoff.contains("project files remain live"))
        precondition(workspace.handoff.contains("1 artifact(s) could not be read"))
        precondition(workspace.handoff.contains(".blueprint/mock-plan.md") && workspace.handoff.contains("unreadable.md"))
        let blockedGeneralBuild = await workspace.build(runImprovements: false)
        precondition(!blockedGeneralBuild && workspace.error?.contains("unreadable files") == true)
        try FileManager.default.removeItem(at: unreadable)
        _ = await workspace.refresh(force: true)

        workspace.composer = "mock hold"
        await workspace.send()
        precondition(workspace.planning)
        workspace.composer = "Draft typed during a held turn"
        await workspace.interrupt(plan: true)
        try await until("held planner interruption") { !workspace.planning && !workspace.startingPlan }
        precondition(workspace.project?.messages.last?.status == "interrupted")
        precondition(workspace.composer == "Draft typed during a held turn")
        let silentPlanStop = directory.appendingPathComponent("silent-terminal")
        try Data().write(to: silentPlanStop)
        workspace.composer = "mock hold"
        await workspace.send()
        await workspace.interrupt(plan: true)
        try await until("planner Stop recovered missing terminal from saved turn", timeout: 14) { !workspace.planning }
        precondition(workspace.project?.messages.last?.status == "interrupted")
        precondition(workspace.project?.messages.last?.text == "The persisted interrupted response contains saved activity.")
        try FileManager.default.removeItem(at: silentPlanStop)
        print("Workspace recovered planner Stop from its own saved turn without replay")

        workspace.composer = "mock long plan"
        await workspace.send()
        try await until("long planning preview marked") { workspace.planning && workspace.planPreviewTruncated }
        precondition(workspace.stream.count == 24_000 && !workspace.stream.contains("BEGINNING") && workspace.stream.hasSuffix(" LAST"))
        try Data().write(to: silentPlanStop)
        await workspace.interrupt(plan: true)
        try await until("long planning preview stopped via saved terminal", timeout: 14) { !workspace.planning && !workspace.startingPlan }
        try FileManager.default.removeItem(at: silentPlanStop)
        precondition(!workspace.planPreviewTruncated && workspace.project?.messages.last?.text.hasPrefix("BEGINNING") == true)
        print("Workspace identified truncated live planning preview and retained full interrupted text")

        let delay = directory.appendingPathComponent("delay-allowance")
        try "1".write(to: delay, atomically: true, encoding: .utf8)
        workspace.composer = "Cancel before submission"
        let starting = Task { await workspace.send() }
        try await until("planning preparation") { workspace.startingPlan }
        await workspace.interrupt(plan: true)
        await starting.value
        try FileManager.default.removeItem(at: delay)
        precondition(workspace.composer == "Cancel before submission" && !workspace.planning)
        print("Workspace interruption during preparation and active turn passed")

        let planThreadDelay = directory.appendingPathComponent("delay-thread-start")
        let capturedThreadStart = directory.appendingPathComponent("captured-thread-start")
        let planMessagesBeforeSetup = workspace.project?.messages.count
        let planRequests = directory.appendingPathComponent("turn-request-count")
        let planRequestsBeforeSetup = try Data(contentsOf: planRequests)
        try "1".write(to: planThreadDelay, atomically: true, encoding: .utf8)
        workspace.composer = "Keep this draft until the planner is ready"
        let preparingPlanner = Task { await workspace.send() }
        try await until("isolated planner thread preparation") { FileManager.default.fileExists(atPath: capturedThreadStart.path) }
        precondition(workspace.startingPlan && !workspace.planning)
        await workspace.interrupt(plan: true)
        await preparingPlanner.value
        try FileManager.default.removeItem(at: planThreadDelay)
        try FileManager.default.removeItem(at: capturedThreadStart)
        precondition(workspace.composer == "Keep this draft until the planner is ready")
        precondition(workspace.project?.messages.count == planMessagesBeforeSetup)
        try Data().write(to: directory.appendingPathComponent("account-change-during-thread"))
        await workspace.send()
        precondition(workspace.composer == "Keep this draft until the planner is ready")
        precondition(workspace.project?.messages.count == planMessagesBeforeSetup)
        precondition((try? Data(contentsOf: planRequests)) == planRequestsBeforeSetup)
        try await until("managed account reverified after planner setup invalidation") { workspace.connected }
        workspace.error = nil
        print("Workspace preserves the unsent planner draft during thread setup Stop and account changes")

        let deny = directory.appendingPathComponent("deny-allowance")
        try Data().write(to: deny)
        workspace.composer = "Allowance blocked draft"
        await workspace.send()
        precondition(workspace.composer == "Allowance blocked draft" && !workspace.planning && workspace.error != nil)
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        let turnRequests = directory.appendingPathComponent("turn-request-count")
        let requestsBeforeAccountChange = try Data(contentsOf: turnRequests)
        try Data().write(to: directory.appendingPathComponent("account-change-during-allowance"))
        await workspace.send()
        precondition(workspace.composer == "Allowance blocked draft" && !workspace.planning)
        precondition((try? Data(contentsOf: turnRequests)) == requestsBeforeAccountChange)
        try await until("managed account reverified after allowance invalidation") { workspace.connected }
        workspace.error = nil
        workspace.checkpointDraft()
        workspace.select(second.id)
        try await until("switch to second project") { workspace.selected == second.id && workspace.canComposeRequest }
        precondition(workspace.composer.isEmpty)
        workspace.composer = "Build this project"
        await workspace.send()
        precondition(workspace.composer == "Build this project" && !workspace.building)
        workspace.error = nil
        workspace.composer = "build: "
        await workspace.send()
        precondition(workspace.composer == "build: " && !workspace.building)
        precondition(workspace.error?.contains("Describe the development task after the colon") == true)
        workspace.error = nil

        let scopedDraft = scopedDevelopmentDraft
        workspace.composer = scopedDraft
        let retainedAttachment = directory.appendingPathComponent("retained-reference.png")
        workspace.attachments = [retainedAttachment]
        let acceptedWithAttachments = await workspace.sendDevelopmentDraft(runImprovements: true)
        precondition(!acceptedWithAttachments)
        precondition(workspace.composer == scopedDraft && workspace.attachments == [retainedAttachment] && !workspace.building)
        precondition(workspace.error?.contains("Could not read retained-reference.png") == true)
        workspace.attachments = []
        workspace.error = nil
        try Data().write(to: deny)
        let acceptedWithoutAllowance = await workspace.sendDevelopmentDraft(runImprovements: true)
        precondition(!acceptedWithoutAllowance)
        precondition(workspace.composer == scopedDraft && !workspace.building && workspace.error != nil)
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil

        let threadDelay = directory.appendingPathComponent("delay-thread-start")
        try "1".write(to: threadDelay, atomically: true, encoding: .utf8)
        workspace.composer = "build: mock early build"
        let connectBuild = Task { await workspace.send() }
        try await until("new development thread creation") { workspace.building && workspace.currentActivity.contains("Connecting") }
        await workspace.interrupt(plan: false)
        await connectBuild.value
        try FileManager.default.removeItem(at: threadDelay)
        precondition(workspace.project?.buildThread == nil && workspace.project?.buildTurnID == nil)
        precondition(workspace.project?.buildStatus == "Interrupted")
        precondition(workspace.project?.buildRevision == nil && workspace.project?.pendingBuildRevision == nil)
        precondition(workspace.composer == "build: mock early build")

        let requestsBeforeBuildAccountChange = try Data(contentsOf: turnRequests)
        try Data().write(to: directory.appendingPathComponent("account-change-during-thread"))
        workspace.composer = "build: mock early build"
        await workspace.send()
        try await until("account change invalidated build preflight") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.buildStatus == "Paused")
        precondition(workspace.project?.buildSubmissionPending != true)
        precondition(workspace.project?.buildRevision == nil && workspace.project?.pendingBuildRevision == nil)
        precondition(workspace.composer == "build: mock early build")
        precondition((try? Data(contentsOf: turnRequests)) == requestsBeforeBuildAccountChange)
        try await until("managed account reverified after build setup invalidation") { workspace.connected }
        workspace.error = nil

        workspace.composer = scopedDraft
        let acceptedScopedDraft = await workspace.sendDevelopmentDraft(runImprovements: true)
        precondition(acceptedScopedDraft)
        try await until("early development terminal") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.buildStatus == "Completed")
        precondition(workspace.composer.isEmpty)
        let scopedRequest = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(scopedRequest.contains("For this turn, implement only this explicitly requested scope:\n" + scopedDraft))
        precondition(!scopedRequest.contains("Implement the current Blueprint specification"))
        precondition(workspace.project?.buildSummary == "Immediate mock build finished.\nBlueprint task result: complete")
        precondition(workspace.project?.taskOutcome == .complete)
        precondition(workspace.project?.buildRevision == workspace.revision && workspace.project?.pendingBuildRevision == nil)
        precondition(workspace.project?.events.contains(where: { $0.contains("Computer Use was not approved to use the fixture application") }) == true)
        let beforeHistoryChange = workspace.project?.events
        try Data().write(to: directory.appendingPathComponent("session-history-account-update"))
        await workspace.reconcile()
        precondition(workspace.project?.buildStatus == "Completed" && workspace.project?.events == beforeHistoryChange)
        precondition(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("stale-session-page-requested").path))
        try await until("managed account reverified after own history invalidation") { workspace.connected }
        print("Workspace canceled stale own-session reconciliation after account invalidation")
        print("Workspace blocked allowance, scoped build and early terminal handling passed")
        print("Workspace account changes during allowance and thread preparation prevented turn submission")

        let developmentReportCount = workspace.project?.messages.filter { $0.role == "development" }.count
        precondition(workspace.project?.messages.contains(where: { $0.role == "development" && $0.text.contains("Immediate mock build finished.") }) == true)
        await workspace.reconcile()
        precondition(workspace.project?.messages.filter { $0.role == "development" }.count == developmentReportCount)
        workspace.composer = "mock development history"
        await workspace.send()
        try await until("planning reads current and historic development results") { !workspace.planning && !workspace.startingPlan }
        let latestDevelopmentPrompt = try String(contentsOf: directory.appendingPathComponent("planning-prompt.txt"), encoding: .utf8)
        precondition(latestDevelopmentPrompt.contains("CURRENT PROJECT DEVELOPMENT STATE") && latestDevelopmentPrompt.contains("Immediate mock build finished."))
        precondition(latestDevelopmentPrompt.contains("Historical planning conversation") && latestDevelopmentPrompt.contains("Current specification excerpts:"))
        let historyResult = try json(directory.appendingPathComponent("decision-development-history.json"))
        let historyContent = historyResult["contentItems"] as? [JSON] ?? []
        precondition(historyResult["success"] as? Bool == true && (historyContent.first?["text"] as? String)?.contains("Immediate mock build finished.") == true)
        print("Workspace current development context, ordinary build reports, deduplicated history and isolated history reader passed")

        workspace.composer = "mock prepare development task"
        await workspace.send()
        try await until("planner prepared a development proposal") { !workspace.planning && !workspace.startingPlan }
        guard let prepared = workspace.project?.preparedDevelopmentTask else { fatalError("Missing scoped chat proposal") }
        precondition(prepared.brief.contains("button fix") && prepared.requestedMessage == "mock prepare development task")
        precondition(prepared.displayTitle == "Verify button fix")
        precondition(!workspace.building)
        workspace.composer = "Preserve this unsent planning draft"
        let acceptedProposal = await workspace.runPreparedDevelopmentTask(prepared.id, includeRoutines: false)
        precondition(acceptedProposal)
        try await until("prepared development task completed") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.preparedDevelopmentTask == nil && workspace.composer == "Preserve this unsent planning draft")
        precondition(workspace.project?.developmentTaskRun?.displayTitle == "Verify button fix")
        precondition(workspace.project?.developmentTaskRun?.brief == prepared.brief)
        precondition(workspace.project?.developmentTaskRun?.originalRequest == prepared.requestedMessage)
        let preparedBuildPrompt = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(preparedBuildPrompt.contains(prepared.brief) && preparedBuildPrompt.contains(prepared.requestedMessage))
        precondition(preparedBuildPrompt.contains("Source planning message for background only. It may describe other tasks. Implement only the approved scope above."))
        print("Workspace chat proposal reviewed and submitted through scoped development while preserving the independent planning draft")



        try await verifyMultiplePreparedTasks(workspace: workspace, directory: directory)
        try await verifyBuildInstallReview(workspace: workspace, directory: directory)
        try await verifyDevelopmentQueue(workspace: workspace, directory: directory)
        try await verifyQueuePersistenceFailure(workspace: workspace, directory: directory, store: store)

        let lastConfirmedRevision = workspace.project?.buildRevision
        let changedSpec = secondRoot.appendingPathComponent(".blueprint/revised-requirements.md")
        try FileManager.default.createDirectory(at: changedSpec.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Changed fixture requirements\n".write(to: changedSpec, atomically: true, encoding: .utf8)
        let refreshedChangedSpec = await workspace.refresh(force: true)
        precondition(refreshedChangedSpec && workspace.revision != lastConfirmedRevision)
        let revisionsBeforeStop = try Data(contentsOf: turnRequests)
        try "1".write(to: threadDelay, atomically: true, encoding: .utf8)
        let stoppedHandoff = Task { await workspace.build(brief: "mock early build", runImprovements: false) }
        try await until("changed revision handoff preparing") { workspace.building && workspace.currentActivity.contains("Connecting") }
        precondition(workspace.project?.buildRevision == lastConfirmedRevision)
        await workspace.interrupt(plan: false)
        _ = await stoppedHandoff.value
        try FileManager.default.removeItem(at: threadDelay)
        precondition(workspace.project?.buildRevision == lastConfirmedRevision && workspace.project?.pendingBuildRevision == nil)
        precondition((try? Data(contentsOf: turnRequests)) == revisionsBeforeStop)
        let acceptedUpdatedHandoff = await workspace.build(brief: "mock early build", runImprovements: false)
        precondition(acceptedUpdatedHandoff && workspace.project?.buildRevision == workspace.revision && workspace.project?.pendingBuildRevision == nil)
        try FileManager.default.removeItem(at: changedSpec)
        _ = await workspace.refresh(force: true)
        print("Workspace preserves the last confirmed handoff revision through Stop and promotes only a submitted newer revision")

        try await verifyTaskDelivery(workspace: workspace, directory: directory)

        try await testNextStepRecommendations(workspace, directory: directory, store: store)

        // Planning and a continuation can prepare concurrently. Share the in-flight account check,
        // so a late permit or denial cannot overwrite another response for the same account.
        let heldDevelopment = await workspace.build(brief: "mock held development")
        precondition(heldDevelopment && workspace.building)
        let allowanceCounter = directory.appendingPathComponent("allowance-request-count")
        let countBeforeSharedCheck = Int(try String(contentsOf: allowanceCounter, encoding: .utf8))!
        let holdAllowance = directory.appendingPathComponent("hold-allowance")
        let capturedAllowance = directory.appendingPathComponent("captured-allowance")
        try Data().write(to: holdAllowance)
        workspace.composer = "mock immediate plan"
        let parallelPlanning = Task { await workspace.send() }
        try await until("planning allowance reply held") { FileManager.default.fileExists(atPath: capturedAllowance.path) }
        try "complete".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("automatic pass awaits the shared check") { workspace.building && workspace.currentActivity == "Checking included usage…" }
        try await Task.sleep(for: .milliseconds(100))
        let sharedRequestCount = Int(try String(contentsOf: allowanceCounter, encoding: .utf8))
        precondition(sharedRequestCount == countBeforeSharedCheck + 1)
        try Data().write(to: directory.appendingPathComponent("release-allowance"))
        await parallelPlanning.value
        try await until("parallel planning and automation complete") { !workspace.planning && !workspace.building && !workspace.startingPlan && !workspace.startingBuild }
        precondition(workspace.project?.buildStatus == "Completed")
        let settledRequestCount = Int(try String(contentsOf: allowanceCounter, encoding: .utf8))
        precondition(settledRequestCount == countBeforeSharedCheck + 1)
        try FileManager.default.removeItem(at: capturedAllowance)
        print("Workspace shared concurrent planning and improvement allowance checks without dropping either request")
        precondition(workspace.saveRoutines([]))
        print("Workspace one-shot development task excludes or includes configured automatic routines without changing saved settings")

        // A stop during build preparation preserves the explicit unsent request.
        try "1".write(to: delay, atomically: true, encoding: .utf8)
        workspace.composer = scopedDraft
        let preparing = Task { await workspace.sendDevelopmentDraft(runImprovements: true) }
        try await until("development preparation") { workspace.startingBuild }
        await workspace.interrupt(plan: false)
        let acceptedAfterStop = await preparing.value
        precondition(!acceptedAfterStop)
        try FileManager.default.removeItem(at: delay)
        precondition(workspace.composer == scopedDraft && !workspace.building)
        workspace.composer = ""
        print("Workspace explicit development mode preserves blocked drafts/attachments and sends the verbatim scoped brief without a specification")

        let invalidRoutine = ImprovementRoutine(name: "Invalid", prompt: "")
        precondition(!workspace.saveRoutines([invalidRoutine]) && workspace.project?.routines.isEmpty == true)
        precondition(workspace.saveRoutines([]))
        let building = await workspace.build(brief: "mock approval build")
        precondition(building && workspace.building)
        try await until("actual command described during live build") { workspace.currentActivity == "Running tests" }
        let proposedRoutine = ImprovementRoutine(name: "Later", prompt: "Keep working")
        precondition(!workspace.saveRoutines([proposedRoutine]) && workspace.project?.routines.isEmpty == true)
        let approvalCapture = workspace.beginScreenCapture()
        precondition(approvalCapture == workspace.selected && workspace.capturingAttachment)
        try "all".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("first queued approval") { workspace.approval?.method == "item/commandExecution/requestApproval" && workspace.pendingApprovalCount == 3 }
        precondition(workspace.blockingDialogs.contains("screen-capture"))
        workspace.endScreenCapture()
        precondition(workspace.blockingDialogs.isEmpty && !workspace.capturingAttachment && workspace.pendingApprovalCount == 3)
        await workspace.answerApproval(false, requestID: workspace.approval!.id)
        try await until("queued question") { workspace.approval?.method == "item/tool/requestUserInput" && workspace.pendingApprovalCount == 2 }
        let questionID = workspace.approval!.id
        let questionDecision = directory.appendingPathComponent("decision-question.json")
        let secret = "synthetic-disposable-private-value"
        await workspace.answerApproval(true, requestID: questionID, answers: ["fixture-choice": "Custom fixture"])
        precondition(workspace.approval?.id == questionID && workspace.approvalError != nil)
        precondition(!FileManager.default.fileExists(atPath: questionDecision.path))
        await workspace.answerApproval(true, requestID: questionID, answers: ["fixture-choice": "Custom fixture", "fixture-fixed": "Invalid", "fixture-secret": secret])
        precondition(workspace.approval?.id == questionID && workspace.approvalError != nil)
        precondition(!FileManager.default.fileExists(atPath: questionDecision.path))
        await workspace.answerApproval(true, requestID: questionID, answers: ["fixture-choice": "Custom fixture", "fixture-fixed": "Fixed", "fixture-secret": secret, "stale": "unexpected"])
        precondition(workspace.pendingApprovalCount == 2 && !FileManager.default.fileExists(atPath: questionDecision.path))
        await workspace.answerApproval(true, requestID: questionID, answers: ["fixture-choice": "Custom fixture", "fixture-fixed": "Fixed", "fixture-secret": secret])
        try await until("queued permission request") { workspace.approval?.method == "item/permissions/requestApproval" && workspace.pendingApprovalCount == 1 }
        await workspace.answerApproval(false, requestID: workspace.approval!.id)
        try await until("completed queued replies") { !workspace.building }
        precondition(workspace.pendingApprovalCount == 0)
        let command = try json(directory.appendingPathComponent("decision-approval.json"))
        precondition(command["decision"] as? String == "decline")
        let question = try json(directory.appendingPathComponent("decision-question.json"))
        precondition(((question["answers"] as? JSON)?["fixture-choice"] as? JSON)?["answers"] as? [String] == ["Custom fixture"])
        precondition(((question["answers"] as? JSON)?["fixture-fixed"] as? JSON)?["answers"] as? [String] == ["Fixed"])
        precondition(((question["answers"] as? JSON)?["fixture-secret"] as? JSON)?["answers"] as? [String] == [secret])
        precondition(workspace.project?.events.contains(where: { $0.contains("Fixture echoed [redacted]") }) == true)
        precondition(workspace.project?.events.allSatisfy { !$0.contains(secret) } == true && workspace.project?.buildSummary?.contains(secret) != true)
        guard let boundedEcho = workspace.project?.events.first(where: { $0.contains("Final bounded diagnostic") }) else {
            throw BlueprintError(message: "Expected the bounded private-value diagnostic")
        }
        precondition(boundedEcho.contains("[redacted]") && !boundedEcho.contains("synthetic-disposable"))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let storedProjects = try String(contentsOf: state.appendingPathComponent("projects.json"), encoding: .utf8)
        precondition(!storedProjects.contains(secret))
        let permissions = try json(directory.appendingPathComponent("decision-permissions.json"))
        precondition((permissions["permissions"] as? JSON)?.isEmpty == true)
        print("Workspace command, question and permission queue passed")

        let computerBuild = await workspace.build(brief: "mock computer approval build")
        precondition(computerBuild)
        try "computer-pair".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("only current supported computer requests queued") {
            workspace.pendingApprovalCount == 2 && workspace.approval?.computerApp == "Fixture Calculator"
        }
        let computerID = workspace.approval!.id
        precondition(workspace.approval?.description == "Allow Computer Use to use \"Fixture Calculator\"?")
        await workspace.answerApproval(true, requestID: computerID, remember: true)
        try await until("second app requires its own approval") { workspace.approval?.computerApp == "Fixture Editor" }
        await workspace.answerApproval(true, requestID: computerID)
        precondition(workspace.approval?.computerApp == "Fixture Editor")
        await workspace.answerApproval(false, requestID: workspace.approval!.id, remember: true)
        try await until("computer approvals completed") { !workspace.building }
        let computerAccepted = try json(directory.appendingPathComponent("decision-computer.json"))
        let computerDeclined = try json(directory.appendingPathComponent("decision-computer-other.json"))
        let staleComputer = try json(directory.appendingPathComponent("decision-computer-stale.json"))
        let invalidComputer = try json(directory.appendingPathComponent("decision-computer-invalid.json"))
        precondition(computerAccepted["action"] as? String == "accept" && (computerAccepted["content"] as? JSON)?.isEmpty == true)
        precondition(computerDeclined["action"] as? String == "decline" && computerDeclined["content"] == nil)
        precondition(staleComputer.isEmpty && invalidComputer.isEmpty)
        precondition(workspace.project?.events.contains("Computer Use access approved") == true)
        precondition(workspace.project?.events.contains("Computer Use access declined") == true)
        print("Workspace app-specific Computer Use approvals, independent decisions and stale/malformed request rejection passed")

        precondition(workspace.computerUseDecisions == ["Fixture Calculator": "accept", "Fixture Editor": "decline"])
        let reopened = Workspace(storeLocation: state, preferences: preferences)
        precondition(reopened.computerUseDecisions == workspace.computerUseDecisions)
        for kind in ["computer", "computer-other", "computer-stale", "computer-invalid"] {
            try FileManager.default.removeItem(at: directory.appendingPathComponent("decision-\(kind).json"))
        }
        let rememberedBuild = await workspace.build(brief: "mock computer approval build")
        precondition(rememberedBuild)
        try "computer-pair".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("remembered computer choices resolve automatically") { !workspace.building }
        let rememberedAccept = try json(directory.appendingPathComponent("decision-computer.json"))
        let rememberedDecline = try json(directory.appendingPathComponent("decision-computer-other.json"))
        let rememberedStale = try json(directory.appendingPathComponent("decision-computer-stale.json"))
        let rememberedInvalid = try json(directory.appendingPathComponent("decision-computer-invalid.json"))
        precondition(rememberedAccept["action"] as? String == "accept")
        precondition(rememberedDecline["action"] as? String == "decline")
        precondition(rememberedStale.isEmpty && rememberedInvalid.isEmpty)
        workspace.forgetComputerUseDecision(for: "Fixture Calculator")
        precondition(workspace.computerUseDecisions == ["Fixture Editor": "decline"])
        let forgottenBuild = await workspace.build(brief: "mock computer approval build")
        precondition(forgottenBuild)
        try "computer".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("forgotten choice requires review") { workspace.approvalForReview?.computerApp == "Fixture Calculator" }
        await workspace.answerApproval(true, requestID: workspace.approval!.id)
        try await until("one-time computer approval completed") { !workspace.building }
        precondition(workspace.computerUseDecisions == ["Fixture Editor": "decline"])
        print("Workspace remembered app decisions, persisted preferences, automatic responses and revocation passed")

        let trustedProjectID = workspace.selected!
        let trustedApprovals = DevelopmentApprovals(allowCommands: true, allowComputerUse: true)
        workspace.setDevelopmentApprovals(trustedApprovals, projectID: trustedProjectID)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let policyProjects = ProjectStore.load(from: state)
        precondition(policyProjects.first(where: { $0.id == trustedProjectID })?.developmentApprovals == trustedApprovals)
        precondition(policyProjects.filter { $0.id != trustedProjectID }.allSatisfy { $0.developmentApprovals == nil })

        let commandPolicyBuild = await workspace.build(brief: "mock held development")
        precondition(commandPolicyBuild)
        try "approval".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("project command approval resolves automatically") { !workspace.building }
        let policyCommand = try json(directory.appendingPathComponent("decision-approval.json"))
        precondition(policyCommand["decision"] as? String == "accept")
        precondition(workspace.project?.events.contains("Approval granted for this request\nAutomatic decision from project policy") == true)

        let computerPolicyBuild = await workspace.build(brief: "mock computer approval build")
        precondition(computerPolicyBuild)
        try "computer-pair".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("project computer approvals resolve automatically") { !workspace.building }
        let policyComputer = try json(directory.appendingPathComponent("decision-computer.json"))
        let policyOther = try json(directory.appendingPathComponent("decision-computer-other.json"))
        let policyStale = try json(directory.appendingPathComponent("decision-computer-stale.json"))
        let policyInvalid = try json(directory.appendingPathComponent("decision-computer-invalid.json"))
        precondition(policyComputer["action"] as? String == "accept" && policyOther["action"] as? String == "accept")
        precondition(policyStale.isEmpty && policyInvalid.isEmpty)
        precondition(workspace.computerUseDecisions == ["Fixture Editor": "decline"])
        precondition(workspace.project?.events.contains("Computer Use access approved\nAutomatic decision from project policy") == true)

        let permissionPolicyBuild = await workspace.build(brief: "mock held development")
        precondition(permissionPolicyBuild)
        try "permissions".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("separate permission still requires review") { workspace.approvalForReview?.method == "item/permissions/requestApproval" }
        await workspace.answerApproval(false, requestID: workspace.approval!.id)
        try await until("separate permission completed") { !workspace.building }

        let unsupportedBuild = await workspace.build(brief: "mock held development")
        precondition(unsupportedBuild)
        try "unsupported".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("unsupported explicit decisions") { workspace.approval?.method == "item/fileChange/requestApproval" }
        let unsupportedID = workspace.approval!.id
        // Python and Foundation may choose different /var vs /private/var aliases on macOS.
        let expectedGrantSuffix = "/\(directory.lastPathComponent)/synthetic-session-root"
        precondition(workspace.approval?.grantRoot?.hasSuffix(expectedGrantSuffix) == true,
                     "Expected fixture write-scope suffix \(expectedGrantSuffix), got \(workspace.approval?.grantRoot ?? "nil")")
        precondition(workspace.approval?.allowDecisionAvailable == false && workspace.approval?.declineDecisionLabel == nil)
        await workspace.answerApproval(true, requestID: unsupportedID)
        await workspace.answerApproval(false, requestID: unsupportedID)
        precondition(workspace.approval?.id == unsupportedID && workspace.approvalError != nil)
        precondition(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("decision-unsupported.json").path))
        await workspace.interrupt(plan: false)
        try await until("unsupported approval stopped without decision") { !workspace.building }
        print("Workspace unsupported approval decisions were blocked without a transport response")
        workspace.setDevelopmentApprovals(DevelopmentApprovals(), projectID: trustedProjectID)
        let revokedCommandBuild = await workspace.build(brief: "mock held development")
        precondition(revokedCommandBuild)
        try "approval".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("revoked project command authorization requires review") { workspace.approvalForReview?.method == "item/commandExecution/requestApproval" }
        await workspace.answerApproval(false, requestID: workspace.approval!.id)
        try await until("revoked command approval completed") { !workspace.building }
        print("Workspace project-specific development approvals, policy persistence, distinct request types and revocation passed")

        try await testComputerInteractionRecovery(workspace, directory: directory)
        try await verifyMissingRoutineReport(workspace)

        try await verifyBelowTargetRoutines(workspace: workspace, directory: directory)

        let terminalOffset = activityEnd(workspace.project)
        let terminalEvidence = ImprovementRoutine(name: "Fixture terminal evidence", prompt: "mock terminal evidence", automatic: false, passes: 1, minimumWorkingMinutes: 60)
        workspace.addImprovementWorkItem("Fixture change")
        await workspace.runRoutine(terminalEvidence)
        try await until("terminal event supplied unstreamed evidence") { !workspace.building && !workspace.startingBuild }
        let terminalEvents = activity(workspace.project, since: terminalOffset)
        precondition(terminalEvents.filter { $0.contains("fixture test") }.count == 1)
        precondition(terminalEvents.contains(where: { $0.hasPrefix("File changes · completed") && $0.contains("fixture.txt") }))
        precondition(terminalEvents.contains(where: { $0.hasPrefix("Improvement evidence") && $0.contains("1 file change entry") && $0.contains("1 successful command/tool action") }))
        precondition(workspace.project?.buildSummary?.contains("Verified fixture change.") == true)
        precondition(workspace.project?.improvementWorkItems?.contains(where: { $0.title == "Fixture change" && $0.userPriority && $0.status == .completed }) == true)
        precondition(workspace.project?.messages.contains(where: { $0.role == "development" && $0.text.contains("Verified fixture change") }) == true)
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        print("Workspace terminal history retained missing items and counted replayed notifications only once")
        let pause = ImprovementRoutine(name: "Fixture allowance pause", prompt: "mock allowance pause", automatic: false, passes: 2)
        await workspace.runRoutine(pause)
        try await until("allowance paused queued pass") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.improvementSequenceStatus == "Paused")
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        await workspace.reconcile()
        precondition(workspace.project?.buildStatus == "Paused")
        print("Workspace duration continuation, exhaustion and allowance pause passed")

        let replay = ImprovementRoutine(name: "Replayed start", prompt: "mock duplicate terminal routine", automatic: false, passes: 1, minimumWorkingMinutes: 1)
        await workspace.runRoutine(replay)
        try await until("deferred terminal with replayed start") { !workspace.building && !workspace.startingBuild }
        let replayTiming = workspace.project?.improvementTiming ?? ""
        precondition(replayTiming.contains("0m 0s active") || replayTiming.contains("0m 1s active"), "Delayed reply was counted as active work: \(replayTiming)")
        precondition(replayTiming.contains("minimum unmet") && replayTiming.contains("paused"))
        try FileManager.default.removeItem(at: deny)
        workspace.error = nil
        print("Workspace duplicate start cannot count time after terminal notification")

        let heldRoutine = ImprovementRoutine(name: "Held routine", prompt: "mock held routine", automatic: false, passes: 1, minimumWorkingMinutes: 1)
        await workspace.runRoutine(heldRoutine)
        precondition(workspace.building && workspace.routineTiming != nil)
        precondition(workspace.activeImprovementPass?.routine.id == heldRoutine.id)
        let initialCheckpoint = workspace.project?.improvementTiming
        try await until("long turn periodic working time checkpoint", timeout: 15) {
            workspace.project?.improvementTiming != initialCheckpoint && (workspace.routineTiming?.elapsed() ?? 0) > 8
        }
        try "all".write(to: directory.appendingPathComponent("emit-approval"), atomically: true, encoding: .utf8)
        try await until("timed routine waiting for approval") { workspace.pendingApprovalCount == 3 }
        let beforeWait = workspace.routineTiming!.elapsed()
        try await Task.sleep(for: .milliseconds(400))
        precondition(workspace.routineTiming!.elapsed() == beforeWait, "Approval wait inflated active routine time")
        let ignoreInterrupt = directory.appendingPathComponent("ignore-interrupt")
        try Data().write(to: ignoreInterrupt)
        let stoppedRequest = workspace.approval!.id
        let priorDecision = try Data(contentsOf: directory.appendingPathComponent("decision-approval.json"))
        await workspace.interrupt(plan: false)
        precondition(workspace.building && workspace.pendingApprovalCount == 3)
        await workspace.answerApproval(true, requestID: stoppedRequest)
        precondition(workspace.approval?.id == stoppedRequest && workspace.pendingApprovalCount == 3)
        let decisionAfterStop = try Data(contentsOf: directory.appendingPathComponent("decision-approval.json"))
        precondition(decisionAfterStop == priorDecision,
                     "A pending Stop must not send a permission decision")
        try FileManager.default.removeItem(at: ignoreInterrupt)
        try await until("unconfirmed Stop offers retry", timeout: 12) { workspace.currentActivity.contains("retry Stop") }
        await workspace.interrupt(plan: false)
        try await until("held routine stopped") { !workspace.building }
        precondition(workspace.pendingApprovalCount == 0 && workspace.activeImprovementPass == nil)
        precondition(workspace.project?.improvementTiming?.contains("minimum unmet") == true)
        print("Workspace long active turn retained periodic checkpoint and excluded approval wait")

        let noEvent = directory.appendingPathComponent("silent-terminal")
        try Data().write(to: noEvent)
        _ = await workspace.build(brief: "mock held development")
        precondition(workspace.building)
        await workspace.interrupt(plan: false)
        try await until("missing terminal recovered from stored turn", timeout: 12) { !workspace.building }
        precondition(workspace.project?.buildStatus == "Interrupted")
        precondition(workspace.project?.buildEndReason == "Stop requested by the user.")
        precondition(workspace.project?.buildSummary == "The persisted interrupted response contains saved activity.")
        precondition(workspace.project?.events.filter { $0 == "The persisted interrupted response contains saved activity." }.count == 1)
        try FileManager.default.removeItem(at: noEvent)
        print("Workspace recovered a missing interrupt terminal from stored history")

        let discardedBeforeSilent = workspace.project?.buildHistoryDiscardedCount ?? 0
        let retentionLimit = BuildHistory.defaultRetention
        precondition((workspace.project?.events.count ?? 0) >= retentionLimit - 3)
        let silentOffset = activityEnd(workspace.project)
        let submittedBeforeSilent = Int(try String(contentsOf: turnRequests, encoding: .utf8))!
        _ = await workspace.build(brief: "mock silent completion", runImprovements: false)
        precondition(workspace.building)
        try await until("missing ordinary terminal recovered without Stop", timeout: 22) { !workspace.building }
        precondition(workspace.project?.buildStatus == "Completed")
        precondition(workspace.project?.buildSummary == "Silent completion recovered from durable history.")
        let silentEvents = activity(workspace.project, since: silentOffset)
        precondition(silentEvents.filter { $0.contains("silent fixture verification") }.count == 1)
        precondition(silentEvents.filter { $0 == "Silent completion recovered from durable history." }.count == 1)
        precondition(silentEvents.filter { $0 == "Recovered terminal development status from saved history · completed" }.count == 1)
        precondition(workspace.project?.events.count == retentionLimit)
        precondition((workspace.project?.buildHistoryDiscardedCount ?? 0) > discardedBeforeSilent)
        let submittedAfterSilent = Int(try String(contentsOf: turnRequests, encoding: .utf8))
        precondition(submittedAfterSilent == submittedBeforeSilent + 1)
        print("Workspace recovered a quiet live terminal exactly once without Stop or replay")

        let evidenceOffset = activityEnd(workspace.project)
        _ = await workspace.build(brief: "mock activity evidence", runImprovements: false)
        try await until("schema-backed activity evidence completed") { !workspace.building }
        let evidenceEvents = activity(workspace.project, since: evidenceOffset)
        let fileEvidence = evidenceEvents.first(where: { $0.hasPrefix("File changes · completed") }) ?? ""
        precondition(fileEvidence.contains("Move from · Sources/Original.swift\nMove to · Sources/Renamed.swift"))
        precondition(fileEvidence.contains("\n  Update · Sources/Forged.swift") && !fileEvidence.contains("\nAdd · Sources/Injected.swift"))
        precondition(evidenceEvents.contains("Dynamic tool · fixture-tool · failed\nFixture dynamic tool failed"))
        precondition(evidenceEvents.contains("imageView\ndesigns/fixture.png") && evidenceEvents.contains("Web search\nFixture search target"))
        print("Workspace preserves move destinations, real search/image targets and dynamic-tool failure evidence without forged path headers")

        try await verifyActivityCheckpoint(workspace: workspace, directory: directory, state: state, store: store)

        workspace.setBuildLogRetention(250)
        var publishedProjectSnapshots = 0
        let activityPublication = workspace.projectSnapshots.dropFirst().sink { _ in publishedProjectSnapshots += 1 }
        let burst = Task { await workspace.build(brief: "mock burst build") }
        try await until("burst started") { workspace.building || workspace.startingBuild }
        var last = ProcessInfo.processInfo.systemUptime
        var longest: TimeInterval = 0
        while workspace.building || workspace.startingBuild {
            try await Task.sleep(for: .milliseconds(25))
            let now = ProcessInfo.processInfo.systemUptime
            longest = max(longest, now - last)
            last = now
        }
        _ = await burst.value
        precondition(workspace.project?.buildStatus == "Completed")
        precondition(workspace.project?.events.contains(where: { $0.contains("fixture diagnostic 299") }) == true)
        guard let unicodeOutput = workspace.project?.events.last(where: { $0.contains("fixture diagnostic 299") }) else {
            throw BlueprintError(message: "Missing Unicode command diagnostic")
        }
        precondition(unicodeOutput.utf8.count < 8_100 && unicodeOutput.contains("UNICODE_HEAD") && unicodeOutput.contains("UNICODE_TAIL"))
        precondition(longest < 1, "Main actor stalled for \(longest) seconds while receiving command activity")
        let recordedBurst = workspace.project?.events.filter { $0.contains("fixture diagnostic ") }
        precondition(workspace.project?.events.count == 250)
        precondition(recordedBurst?.count == 249 && recordedBurst?.first?.contains("fixture diagnostic 51\n") == true)
        precondition(workspace.project?.recordedBuildItems?.count == 301)
        precondition(workspace.project?.buildSummary == "Synthetic command burst completed.")
        activityPublication.cancel()
        precondition(publishedProjectSnapshots < 100, "A 300-item burst published \(publishedProjectSnapshots) project snapshots")
        await workspace.reconcile()
        precondition(workspace.project?.events.filter { $0.contains("fixture diagnostic ") } == recordedBurst,
                     "Paged reconciliation must not reintroduce trimmed records from the previously recorded burst")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        precondition(ProjectStore.load(from: state).first(where: { $0.id == second.id })?.events.count == 250)
        workspace.setBuildLogRetention(500)
        print("Workspace 300-command burst and 250-record retention passed; \(publishedProjectSnapshots) published project snapshots; longest 25 ms heartbeat interval \(Int(longest * 1000)) ms")

        workspace.select(uncertain.id)
        try await until("uncertain stored submission blocked") { workspace.selected == uncertain.id && !workspace.busy }
        precondition(workspace.project?.buildStatus == "History unavailable")
        precondition(workspace.project?.buildSubmissionPending == true && workspace.canResetUnconfirmedSession)
        workspace.resetUnconfirmedSession()
        precondition(workspace.project?.buildThread == nil && workspace.project?.buildSubmissionPending == nil)
        precondition(workspace.project?.buildRevision == "previous-confirmed-revision" && workspace.project?.pendingBuildRevision == nil)
        precondition(workspace.project?.buildStatus == "Interrupted")
        precondition(workspace.project?.events.contains("Previous development submission") == true)
        precondition(!workspace.building && !workspace.canResetUnconfirmedSession)
        print("Workspace empty orphan versus uncertain submitted session recovery passed")

        let lastTurnMarker = directory.appendingPathComponent("turn-started.json")
        let submittedBefore = try Data(contentsOf: lastTurnMarker)
        workspace.select(recovered.id)
        try await until("previous active turn observed") { workspace.selected == recovered.id && !workspace.busy }
        precondition(workspace.project?.buildStatus.contains("still active") == true)
        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-stored-active", "turnId": "fixture-stored-turn", "status": "completed",
            "items": [["type": "agentMessage", "id": "fixture-recovered-item", "text": "Recovered terminal summary"]]]).write(to: activeMarker, options: .atomic)
        try await until("previous active turn reached completion", timeout: 14) { workspace.project?.buildStatus == "Completed" }
        precondition(workspace.project?.buildSummary == "Recovered terminal summary")
        precondition((try? Data(contentsOf: lastTurnMarker)) == submittedBefore)
        print("Workspace observed a recovered active turn through stored history without starting work")

        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-stored-routine", "turnId": "fixture-previous-pass", "status": "inProgress"]).write(to: activeMarker, options: .atomic)
        workspace.select(interruptedRoutine.id)
        try await until("previous active turn still leaves the continuation uncertain") { workspace.selected == interruptedRoutine.id && !workspace.busy }
        precondition(workspace.project?.buildSubmissionPending == true && workspace.project?.buildTurnID == "fixture-previous-pass")
        precondition(workspace.project?.buildSummary == "Prior continuation result")
        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-stored-routine", "turnId": "fixture-recovered-continuation", "status": "inProgress"]).write(to: activeMarker, options: .atomic)
        try await until("unconfirmed continuation recovered", timeout: 14) { workspace.project?.buildSubmissionPending == nil && workspace.project?.buildTurnID == "fixture-recovered-continuation" }
        precondition(workspace.project?.buildSubmissionPending == nil)
        precondition(workspace.project?.buildStatus.contains("still active") == true)
        precondition(workspace.project?.improvementTiming?.contains("8m 20s active") == true)
        precondition(workspace.project?.improvementSequenceStatus == "Interrupted")
        precondition(workspace.project?.buildSummary == nil)
        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-stored-routine", "turnId": "fixture-recovered-continuation", "status": "completed"]).write(to: activeMarker, options: .atomic)
        try await until("interrupted sequence result restored", timeout: 14) { workspace.project?.buildStatus == "Interrupted" }
        precondition(workspace.project?.improvementTiming?.contains("8m 20s active") == true)
        precondition(workspace.project?.messages.last?.developmentTurnID == "fixture-recovered-continuation")
        precondition(workspace.project?.messages.last?.text.contains("No agent completion report was recovered.") == true)
        precondition((try? Data(contentsOf: lastTurnMarker)) == submittedBefore)
        print("Workspace recovered a submitted continuation without losing the prior duration or replaying work")

        workspace.select(first.id)
        try await until("restored first project") { workspace.selected == first.id && workspace.canComposeRequest }
        precondition(workspace.composer == "Allowance blocked draft")
        await workspace.generateImage(prompt: "Synthetic fixture image")
        try await until("scoped generated image saved") { !workspace.imageGenerating }
        precondition(workspace.composer == "Allowance blocked draft", "Inspector generation consumed an unrelated chat draft")
        guard let file = workspace.project?.messages.last?.images.first else {
            throw BlueprintError(message: "Image fixture did not save an asset")
        }
        precondition(FileManager.default.fileExists(atPath: file))
        precondition(file.hasPrefix(firstRoot.path + "/.blueprint/assets/"))
        let staleSnapshotPath = ".blueprint/assets/stale-snapshot.png"
        do {
            _ = try await workspace.storeImage(Data(contentsOf: URL(fileURLWithPath: file)), relative: staleSnapshotPath, expectedProjectID: second.id)
            preconditionFailure("A snapshot from another project was accepted")
        } catch {
            precondition(!FileManager.default.fileExists(atPath: firstRoot.appendingPathComponent(staleSnapshotPath).path))
        }
        print("Workspace rejects a stale image save targeting the wrong originating project")
        let externalAttachment = directory.appendingPathComponent("user-selected-reference.png")
        try Data(contentsOf: URL(fileURLWithPath: file)).write(to: externalAttachment)
        workspace.composer = "Keep this draft until its selected image imports"
        guard let importing = workspace.beginAttachmentImport([externalAttachment], projectID: first.id) else {
            throw BlueprintError(message: "Fixture attachment import did not start")
        }
        precondition(workspace.importingAttachments && !workspace.canComposeRequest && workspace.busy)
        workspace.select(second.id)
        precondition(workspace.selected == first.id)
        await workspace.send()
        precondition(!workspace.planning && workspace.composer == "Keep this draft until its selected image imports")
        await importing.value
        precondition(!workspace.importingAttachments && workspace.canComposeRequest && workspace.attachments.count == 1)
        precondition(workspace.attachments[0].path.hasPrefix(firstRoot.path + "/.blueprint/assets/") && FileManager.default.fileExists(atPath: workspace.attachments[0].path))
        workspace.composer = "Allowance blocked draft"
        workspace.attachments = []
        print("Workspace reserves the originating project and preserves the unsent request while a selected attachment imports")
        await workspace.generateImage(prompt: "mock referenced image")
        try await until("reconstruct referenced and terminal-only generated images") { !workspace.imageGenerating }
        let referencedImages = workspace.project?.messages.last?.images ?? []
        precondition(referencedImages.count == 3 && Set(referencedImages).count == 3)
        precondition(referencedImages.allSatisfy { $0.hasPrefix(firstRoot.path + "/.blueprint/assets/") && FileManager.default.fileExists(atPath: $0) })
        let imageReadRequests = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("image-read-requests.json"))) as? [JSON]
        precondition(imageReadRequests?.count == 1 && imageReadRequests?.first?["index"] as? Int == 0)
        precondition((imageReadRequests?.first?["itemId"] as? String)?.hasPrefix("referenced-image-") == true)
        print("Workspace imported an owned generated-image reference and terminal/ack images exactly once despite replayed notifications")
        await workspace.generateImage(prompt: "mock partial image")
        try await until("partial generated image result settled") { !workspace.imageGenerating }
        let partialImage = workspace.project?.messages.last
        precondition(partialImage?.status == "partial" && partialImage?.images.count == 1)
        precondition(partialImage?.text.contains("Another image could not be generated or saved. Fixture referenced image unavailable") == true)
        print("Workspace preserves saved artwork and reports a missing second referenced image as partial")
        let beforeSilentImage = Int(try String(contentsOf: turnRequests, encoding: .utf8))!
        await workspace.generateImage(prompt: "mock silent image")
        precondition(workspace.imageGenerating)
        try await until("quiet image generation recovered deferred saved item", timeout: 24) { !workspace.imageGenerating }
        let silentImages = workspace.project?.messages.last?.images ?? []
        precondition(silentImages.count == 1 && FileManager.default.fileExists(atPath: silentImages[0]))
        let afterSilentImage = Int(try String(contentsOf: turnRequests, encoding: .utf8))
        precondition(afterSilentImage == beforeSilentImage + 1)
        let deferredReadRequests = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("image-read-requests.json"))) as? [JSON]
        precondition(deferredReadRequests?.count == 2 && deferredReadRequests?.last?["sourceKey"] as? String == "fixture-silent-source")
        print("Workspace recovered a quiet image turn and its exact deferred image reference without another generation")
        workspace.attachments = [URL(fileURLWithPath: file)]
        await workspace.generateImage(prompt: "Synthetic fixture image with reference")
        try await until("inspector image with reference") { !workspace.imageGenerating }
        precondition(workspace.composer == "Allowance blocked draft" && workspace.attachments == [URL(fileURLWithPath: file)])
        precondition(workspace.project?.messages.dropLast().last?.images == [file])
        workspace.composer = "image: Synthetic fixture image from chat"
        await workspace.send()
        try await until("chat image with reference") { !workspace.imageGenerating }
        precondition(workspace.composer.isEmpty && workspace.attachments.isEmpty)
        precondition(workspace.project?.messages.dropLast().last?.images == [file])
        print("Workspace image generation preserves Inspector drafts and consumes submitted chat requests")
        workspace.composer = "mock immediate plan"
        workspace.attachments = [URL(fileURLWithPath: file)]
        await workspace.send()
        try await until("reference input planning") { !workspace.planning && !workspace.startingPlan }
        precondition(workspace.project?.messages.dropLast().last?.images == [file])
        precondition(workspace.attachments.isEmpty)

        let captureProject = workspace.beginScreenCapture()
        precondition(captureProject == first.id && workspace.capturingAttachment && !workspace.canComposeRequest && workspace.busy)
        workspace.select(second.id)
        precondition(workspace.selected == first.id)
        let screenshotData = try Data(contentsOf: URL(fileURLWithPath: file))
        let screenshotAttached = await workspace.attachScreenshot(screenshotData, projectID: first.id)
        precondition(screenshotAttached && workspace.attachments.count == 1)
        let screenshot = workspace.attachments[0]
        precondition(screenshot.lastPathComponent.hasSuffix("-Screenshot.png") && FileManager.default.fileExists(atPath: screenshot.path))
        workspace.endScreenCapture()
        precondition(!workspace.capturingAttachment && workspace.canComposeRequest)
        workspace.composer = "mock early build: make the captured area smaller"
        let visualBuild = await workspace.sendDevelopmentDraft()
        precondition(visualBuild && workspace.composer.isEmpty && workspace.attachments.isEmpty)
        try await until("visual build completed") { !workspace.building && !workspace.startingBuild }
        let visualInput = try json(directory.appendingPathComponent("build-image-input.json"))
        precondition(visualInput["count"] as? Int == 1 && visualInput["validPNG"] as? Bool == true)
        precondition(workspace.project?.events.contains(where: { $0.contains(screenshot.lastPathComponent) }) == true)
        print("Workspace captured screenshot remains project-scoped and is sent to an explicit development turn")

        workspace.composer = "image:"
        await workspace.send()
        precondition(workspace.composer == "image:" && !workspace.imageGenerating)
        workspace.error = nil

        workspace.composer = "Unsafe attachment remains unsent"
        workspace.attachments = [directory.appendingPathComponent("outside.png")]
        await workspace.send()
        precondition(workspace.composer == "Unsafe attachment remains unsent" && !workspace.planning && workspace.attachments.count == 1)
        workspace.attachments = []
        workspace.instructions = "Fixture private planner instructions"
        precondition(workspace.instructionSaveStatus == .saving)
        workspace.checkpointPrivateState()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.flush { continuation.resume() }
        }
        let saved = ProjectStore.load(from: state)
        precondition(saved.first(where: { $0.id == first.id })?.draft?.text == "Unsafe attachment remains unsent")
        precondition((try? String(contentsOf: state.appendingPathComponent("planner.md"), encoding: .utf8)) == "Fixture private planner instructions")
        try await until("latest instruction save acknowledged") { workspace.instructionSaveStatus == .saved }
        print("Workspace generated image, scoped reference and durable draft checks passed")

        // Temporarily obstruct the disposable metadata destination to force an actual local write failure.
        let projectsFile = state.appendingPathComponent("projects.json")
        let savedProjects = state.appendingPathComponent("saved-projects-fixture.json")
        let turnsBeforeFailedCheckpoint = try Data(contentsOf: turnRequests)
        let messagesBeforeFailedCheckpoint = workspace.project?.messages.count
        try FileManager.default.moveItem(at: projectsFile, to: savedProjects)
        try FileManager.default.createDirectory(at: projectsFile, withIntermediateDirectories: false)
        workspace.composer = "Planning draft blocked by a failed durable checkpoint"
        await workspace.send()
        try await until("planning checkpoint failure surfaced") { workspace.projectPersistenceError != nil && !workspace.startingPlan }
        precondition(workspace.project?.messages.count == messagesBeforeFailedCheckpoint && !workspace.planning)
        precondition(workspace.composer == "Planning draft blocked by a failed durable checkpoint")
        precondition((try? Data(contentsOf: turnRequests)) == turnsBeforeFailedCheckpoint && !workspace.canComposeRequest)
        await workspace.send()
        let blockedGeneration = await workspace.generateImage(prompt: "Blocked generation")
        precondition(!blockedGeneration && (try? Data(contentsOf: turnRequests)) == turnsBeforeFailedCheckpoint)
        try FileManager.default.removeItem(at: projectsFile)
        try FileManager.default.moveItem(at: savedProjects, to: projectsFile)
        workspace.checkpointPrivateState()
        let planningCheckpointRetry = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try planningCheckpointRetry.get()
        try await until("planning checkpoint retry acknowledged") { workspace.projectPersistenceError == nil }

        try FileManager.default.moveItem(at: projectsFile, to: savedProjects)
        try FileManager.default.createDirectory(at: projectsFile, withIntermediateDirectories: false)
        workspace.composer = "image: Draft blocked by a failed durable image checkpoint"
        await workspace.send()
        try await until("image checkpoint failure surfaced") { workspace.projectPersistenceError != nil && !workspace.imageGenerating }
        precondition(workspace.project?.messages.count == messagesBeforeFailedCheckpoint)
        precondition(workspace.composer == "image: Draft blocked by a failed durable image checkpoint")
        precondition((try? Data(contentsOf: turnRequests)) == turnsBeforeFailedCheckpoint)
        try FileManager.default.removeItem(at: projectsFile)
        try FileManager.default.moveItem(at: savedProjects, to: projectsFile)
        workspace.checkpointPrivateState()
        let imageCheckpointRetry = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try imageCheckpointRetry.get()
        try await until("image checkpoint retry acknowledged") { workspace.projectPersistenceError == nil }
        print("Workspace refuses planning/image inference when the pending private checkpoint fails, retaining unsent drafts and no false message")

        let writerHeldForRequest = directory.appendingPathComponent("held-request-checkpoint")
        let releaseRequestCheckpoint = DispatchSemaphore(value: 0)
        store.save(workspace.projects, onSuccess: {
            try? Data().write(to: writerHeldForRequest)
            _ = releaseRequestCheckpoint.wait(timeout: .now() + 10)
        }, onError: { _ in })
        try await until("writer held before staged planning request") { FileManager.default.fileExists(atPath: writerHeldForRequest.path) }
        workspace.composer = "Stop this request during its durable checkpoint"
        let stoppedCheckpoint = Task { await workspace.send() }
        try await until("planning message staged during checkpoint") {
            workspace.startingPlan && !workspace.planning && workspace.project?.messages.last?.status == "pending"
        }
        await workspace.interrupt(plan: true)
        releaseRequestCheckpoint.signal()
        await stoppedCheckpoint.value
        precondition(workspace.composer == "Stop this request during its durable checkpoint" && !workspace.planning)
        precondition(workspace.project?.messages.count == messagesBeforeFailedCheckpoint)
        precondition((try? Data(contentsOf: turnRequests)) == turnsBeforeFailedCheckpoint)
        let stagedCleanup = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try stagedCleanup.get()
        precondition(ProjectStore.load(from: state).first(where: { $0.id == first.id })?.messages.last?.status != "pending")
        print("Workspace Stop during a held durable checkpoint clears the staged message and preserves its draft without a turn")

        try FileManager.default.moveItem(at: projectsFile, to: savedProjects)
        try FileManager.default.createDirectory(at: projectsFile, withIntermediateDirectories: false)
        workspace.error = nil
        workspace.composer = "Draft to retry after a private store write failure"
        workspace.checkpointPrivateState()
        let failedWrite = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        guard case .failure = failedWrite else { throw BlueprintError(message: "Fixture expected private metadata write to fail") }
        try await until("private draft save failure surfaced") { workspace.projectPersistenceError != nil && workspace.error == workspace.projectPersistenceError }
        try FileManager.default.removeItem(at: projectsFile)
        try FileManager.default.moveItem(at: savedProjects, to: projectsFile)
        workspace.error = nil
        workspace.checkpointPrivateState()
        let retriedWrite = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try retriedWrite.get()
        try await until("latest successful private-state save clears failure") { workspace.projectPersistenceError == nil }
        precondition(ProjectStore.load(from: state).first(where: { $0.id == first.id })?.draft?.text == workspace.composer)
        print("Workspace retained and retried unchanged private draft after failed persistence")

        let retainedFile = secondRoot.appendingPathComponent("keep-on-disk.txt")
        try "Retain the project files".write(to: retainedFile, atomically: true, encoding: .utf8)
        precondition(workspace.selected == first.id && workspace.removeProjectFromWorkspace(second.id))
        precondition(workspace.selected == first.id && !workspace.visibleProjects.contains(where: { $0.id == second.id }))
        precondition(!workspace.removeProjectFromWorkspace(second.id))
        workspace.select(second.id)
        try await until("removed project reopened") { !workspace.busy && workspace.selected == second.id }
        precondition(workspace.visibleProjects.contains(where: { $0.id == second.id }))
        let retainedMessages = workspace.project?.messages.count
        workspace.composer = "Draft retained when removing a project"
        precondition(workspace.removeProjectFromWorkspace(second.id))
        try await until("selected project removed") { !workspace.busy && workspace.selected != second.id }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let hiddenProject = ProjectStore.load(from: state).first(where: { $0.id == second.id })
        precondition(hiddenProject?.removedFromWorkspace == true && hiddenProject?.draft?.text == "Draft retained when removing a project")
        precondition(hiddenProject?.messages.count == retainedMessages && (try? String(contentsOf: retainedFile, encoding: .utf8)) == "Retain the project files")
        workspace.select(second.id)
        try await until("selected project reopened") { !workspace.busy && workspace.selected == second.id }
        precondition(workspace.project?.removedFromWorkspace != true && workspace.composer == "Draft retained when removing a project")
        precondition(workspace.project?.messages.count == retainedMessages)
        workspace.select(first.id)
        try await until("original project restored") { !workspace.busy && workspace.selected == first.id }
        print("Workspace removed inactive and selected projects, retained files and private history, and reopened the same identity")

        let quitArtifact = Artifact(path: ".blueprint/quit-artifact.md", text: "", hash: nil)
        let artifactText = "# Quit fixture\n" + String(repeating: "Safe fixture line\n", count: 5000)
        let mutation = Task { await workspace.save(quitArtifact, text: artifactText) }
        for _ in 0..<100 where !workspace.busy { await Task.yield() }
        precondition(workspace.busy)
        let mutationQuit = await workspace.prepareForQuit()
        precondition(!mutationQuit && workspace.connected && !workspace.preparingToQuit && workspace.error?.contains("Quit canceled") == true)
        let artifactSaved = await mutation.value
        precondition(artifactSaved)
        let writtenArtifact = try String(contentsOf: firstRoot.appendingPathComponent(quitArtifact.path), encoding: .utf8)
        precondition(writtenArtifact == artifactText && workspace.project?.artifactChanges?.last?.before.path == quitArtifact.path)
        workspace.error = nil
        print("Workspace canceled quit during an artifact save and retained the change history")

        // Quit must leave the current connection and development turn untouched when either private store fails.
        let quitBuild = await workspace.build(brief: "mock held development")
        precondition(quitBuild && workspace.building && workspace.connected)

        // Hold a successful writer callback while quit awaits its first flush. Simulate an editor
        // commit already queued on the main actor, then obstruct the next snapshot destination.
        let heldCheckpoint = directory.appendingPathComponent("held-private-checkpoint")
        let releaseCheckpoint = DispatchSemaphore(value: 0)
        store.save(workspace.projects, onSuccess: {
            try? Data().write(to: heldCheckpoint)
            _ = releaseCheckpoint.wait(timeout: .now() + 10)
        }, onError: { _ in })
        try await until("private checkpoint held") { FileManager.default.fileExists(atPath: heldCheckpoint.path) }
        let delayedEditQuit = Task { await workspace.prepareForQuit() }
        try await until("quit waiting on initial checkpoint") { workspace.preparingToQuit }
        workspace.composer = "New editor commit while the first quit checkpoint waits"
        try FileManager.default.moveItem(at: projectsFile, to: savedProjects)
        try FileManager.default.createDirectory(at: projectsFile, withIntermediateDirectories: false)
        releaseCheckpoint.signal()
        let delayedEditQuitResult = await delayedEditQuit.value
        precondition(!delayedEditQuitResult && workspace.building && workspace.connected && !workspace.preparingToQuit,
                     "A failed newest editor checkpoint must cancel quit before disconnecting")
        try await until("delayed editor commit failure is retryable") { workspace.projectPersistenceError != nil }
        try FileManager.default.removeItem(at: projectsFile)
        try FileManager.default.moveItem(at: savedProjects, to: projectsFile)
        workspace.checkpointPrivateState()
        let delayedEditRecovery = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushPrivateState { continuation.resume(returning: $0) }
        }
        try delayedEditRecovery.get()
        try await until("delayed editor commit recovered") { workspace.projectPersistenceError == nil }
        precondition(ProjectStore.load(from: state).first(where: { $0.id == first.id })?.draft?.text == workspace.composer)
        print("Workspace canceled quit before disconnect when a newer editor checkpoint failed")

        try FileManager.default.moveItem(at: projectsFile, to: savedProjects)
        try FileManager.default.createDirectory(at: projectsFile, withIntermediateDirectories: false)
        workspace.composer = "Draft retained when quit is canceled"
        let projectQuit = await workspace.prepareForQuit()
        precondition(!projectQuit && workspace.building && workspace.connected && !workspace.preparingToQuit)
        precondition(workspace.composer == "Draft retained when quit is canceled" && workspace.error?.contains("Quit canceled") == true)
        try await until("quit project failure is retryable") { workspace.projectPersistenceError != nil }
        try FileManager.default.removeItem(at: projectsFile)
        try FileManager.default.moveItem(at: savedProjects, to: projectsFile)
        workspace.checkpointPrivateState()
        let recoveredBeforeQuit = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushPrivateState { continuation.resume(returning: $0) }
        }
        try recoveredBeforeQuit.get()
        try await until("project retry confirmed before next quit") { workspace.projectPersistenceError == nil }

        let instructionsFile = state.appendingPathComponent("planner.md")
        let savedInstructions = state.appendingPathComponent("saved-planner-fixture.md")
        try FileManager.default.moveItem(at: instructionsFile, to: savedInstructions)
        try FileManager.default.createDirectory(at: instructionsFile, withIntermediateDirectories: false)
        workspace.instructions = "Instructions retained when quit is canceled"
        let instructionsQuit = await workspace.prepareForQuit()
        precondition(!instructionsQuit && workspace.building && workspace.connected && !workspace.preparingToQuit)
        precondition(workspace.instructions == "Instructions retained when quit is canceled" && workspace.error?.contains("Quit canceled") == true)
        try await until("quit instruction failure is retryable") { workspace.instructionError != nil }
        precondition(workspace.instructionSaveStatus == .unchanged)
        try FileManager.default.removeItem(at: instructionsFile)
        try FileManager.default.moveItem(at: savedInstructions, to: instructionsFile)

        let finalQuit = await workspace.prepareForQuit()
        precondition(finalQuit && !workspace.building && !workspace.connected && !workspace.preparingToQuit)
        let finalProject = ProjectStore.load(from: state).first(where: { $0.id == first.id })
        precondition(finalProject?.draft?.text == "Draft retained when quit is canceled" && finalProject?.buildStatus == "Interrupted")
        precondition((try? String(contentsOf: instructionsFile, encoding: .utf8)) == "Instructions retained when quit is canceled")
        try await until("retried instructions saved") { workspace.instructionSaveStatus == .saved }
        print("Workspace quit preserved live state on project/instruction failure and confirmed final interrupted snapshot after retry")
#endif
    }

    #if BLUEPRINT_WORKSPACE_FOCUSED
    /// Run one existing Workspace scenario against an independently initialized disposable project.
    @MainActor private static func runFocusedCase() async throws {
        guard CommandLine.arguments.count == 4 else {
            throw BlueprintError(message: "Expected helper, mock server and Workspace case")
        }
        let directory = TemporaryStorage.root.appendingPathComponent("blueprint-workspace-focused-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let mock = directory.appendingPathComponent("mock-codex")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[2]), to: mock)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
        let state = directory.appendingPathComponent("state")
        var project = Project(name: "Fixture", root: root.path)
        project.improvementRoutines = []
        if CommandLine.arguments[3] == "recovery" {
            project.buildThread = "fixture-report-recovery"
            project.buildTurnID = "fixture-old-turn"
            project.buildSubmissionPending = true
            project.buildStatus = "Building"
            let earlierSummary = "An earlier turn reported success."
            project.buildSummary = earlierSummary
            project.recordDevelopmentUpdate(turnID: "fixture-old-turn", title: "Earlier task", state: "completed", summary: earlierSummary)
            project.developmentTaskRun = DevelopmentTaskRun(brief: "Recover the new request", referenceImages: [], includeRoutines: false)
            try JSONSerialization.data(withJSONObject: ["threadId": "fixture-report-recovery", "turnId": "fixture-new-turn", "status": "completed"])
                .write(to: directory.appendingPathComponent("stored-turn-state.json"), options: .atomic)
        }
        var projects = [project]
        if CommandLine.arguments[3] == "product-test" {
            let other = directory.appendingPathComponent("Other")
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            projects.append(Project(name: "Other", root: other.path))
        }
        try ProjectStore.save(projects, to: state)
        try state.appendingPathComponent("projects.json").path.write(to: directory.appendingPathComponent("assert-intent-path"), atomically: false, encoding: .utf8)
        let defaultsName = "local.blueprint.focused." + UUID().uuidString
        let preferences = UserDefaults(suiteName: defaultsName)!
        defer { preferences.removePersistentDomain(forName: defaultsName) }
        let store = ProjectStoreWriter(location: state)
        let relay = Relay(helper: URL(fileURLWithPath: CommandLine.arguments[1]), codex: mock.path, requestTimeout: .seconds(6))
        defer { relay.stop() }
        let workspace = Workspace(relay: relay, storeLocation: state, preferences: preferences, store: store,
                                  computerRecoveryDelay: .seconds(2), computerQuietDelay: .seconds(4))
        defer { removeFixtureScratch(workspace.projects) }
        await workspace.connect()
        precondition(workspace.connected && workspace.selected == project.id && workspace.canComposeRequest)

        switch CommandLine.arguments[3] {
        case "activity":
            try await verifyActivityCheckpoint(workspace: workspace, directory: directory, state: state, store: store)
        case "routine-duration":
            try await verifyTimedRoutineCompletion(workspace: workspace, directory: directory, state: state, store: store)
            try await verifyBelowTargetRoutines(workspace: workspace, directory: directory)
        case "build-install":
            try await verifyBuildInstallReview(workspace: workspace, directory: directory)
        case "delivery":
            try await verifyTaskDelivery(workspace: workspace, directory: directory)
        case "workbook":
            try await verifyWorkbookLifecycle(workspace: workspace, directory: directory, store: store)
        case "product-test":
            try await verifyProductTest(workspace: workspace, directory: directory, state: state, store: store)
        case "queue":
            try await verifyDevelopmentQueue(workspace: workspace, directory: directory)
            try await verifyQueuePersistenceFailure(workspace: workspace, directory: directory, store: store)
        case "recommendations":
            try await testNextStepRecommendations(workspace, directory: directory, store: store)
        case "proposals":
            try await verifyMultiplePreparedTasks(workspace: workspace, directory: directory)
        case "recovery":
            try await verifyMissingDevelopmentReport(workspace, directory: directory)
            _ = await workspace.build(brief: "mock development interruption reason", runImprovements: false)
            try await until("interruption diagnostic recorded") { !workspace.building }
            guard let interruptedTurn = workspace.project?.buildTurnID else {
                throw BlueprintError(message: "The interrupted fixture did not retain its turn identifier.")
            }
            precondition(workspace.project?.buildStatus == "Interrupted")
            let reason = "Fixture upstream stream closed\nFixture connection reset"
            precondition(workspace.project?.buildEndReason == reason)
            precondition(workspace.project?.canRetryDevelopmentTask == true)
            precondition(workspace.project?.messages.first { $0.developmentTurnID == interruptedTurn }?.text.contains(reason) == true)
            await workspace.reconcile()
            precondition(workspace.project?.buildEndReason == reason)
            try await testComputerInteractionRecovery(workspace, directory: directory)
            try await verifyMissingRoutineReport(workspace)
            precondition(workspace.project?.messages.first { $0.developmentTurnID == interruptedTurn }?.text.contains(reason) == true)
            let terminalBeforeInterrupt = directory.appendingPathComponent("terminal-before-interrupt")
            try Data().write(to: terminalBeforeInterrupt)
            let routine = ImprovementRoutine(name: "Stop after terminal", prompt: "mock held routine",
                                             automatic: false, passes: 2, minimumWorkingMinutes: 1)
            await workspace.runRoutine(routine)
            let stoppedTurn = workspace.project?.buildTurnID
            precondition(workspace.building && stoppedTurn != nil)
            await workspace.interrupt(plan: false)
            try await until("rejected Stop recovers the saved terminal turn") { !workspace.building }
            precondition(workspace.project?.improvementSequenceStatus == "Interrupted")
            precondition(workspace.project?.improvementTiming?.contains("minimum unmet") == true)
            precondition(workspace.project?.buildTurnID == stoppedTurn)
            precondition(workspace.project?.buildSummary == "The routine report was saved before Stop.")
            try FileManager.default.removeItem(at: terminalBeforeInterrupt)
            print("Workspace recovered the saved terminal report after a rejected Stop and cancelled future passes")
        default:
            throw BlueprintError(message: "Unknown Workspace case: " + CommandLine.arguments[3])
        }
    }

    /// Verify serial continuation, the controlled active-time minimum and durable Planning delivery.
    @MainActor private static func verifyTimedRoutineCompletion(workspace: Workspace, directory: URL, state: URL,
                                                               store: ProjectStoreWriter) async throws {
        var routine = ImprovementRoutine.standard
        routine.passes = 1
        routine.minimumWorkingMinutes = 1
        precondition(routine.requiresImplementationEvidence)
        let start = Swift.SuspendingClock().now
        SuspendingClock.routineInstant.withLock { $0 = start }
        defer { SuspendingClock.routineInstant.withLock { $0 = nil } }

        let eventOffset = activityEnd(workspace.project)
        let requests = directory.appendingPathComponent("timed-turn-requests")
        let timedFixture = directory.appendingPathComponent("fixture-timed-completion")
        try Data().write(to: timedFixture, options: .atomic)
        defer { try? FileManager.default.removeItem(at: timedFixture) }
        await workspace.runRoutine(routine)
        guard let thread = workspace.project?.buildThread, let initialTurn = workspace.project?.buildTurnID,
              workspace.routineTiming?.elapsed(at: start.advanced(by: .seconds(1))) == 1 else {
            throw BlueprintError(message: "Expected the configured pass to be active.")
        }
        let belowTarget = start.advanced(by: .seconds(59))
        SuspendingClock.routineInstant.withLock { $0 = belowTarget }
        try Data().write(to: directory.appendingPathComponent("finish-timed-pass"), options: .atomic)
        try await until("timed continuation is waiting on two requests") { workspace.pendingApprovalCount == 2 }
        guard let request = workspace.approval, let turn = workspace.project?.buildTurnID,
              let pausedElapsed = workspace.routineTiming?.elapsed() else {
            throw BlueprintError(message: "Expected a timed continuation paused for approval.")
        }
        precondition(turn != initialTurn && workspace.project?.buildThread == thread)
        precondition(pausedElapsed == 59 && workspace.project?.improvementSequenceStatus == nil)
        try Data().write(to: directory.appendingPathComponent("resolve-fixture-question-\(turn)"), options: .atomic)
        try await until("withdrawn queued request disappears") { workspace.pendingApprovalCount == 1 }
        precondition(workspace.approval?.id == request.id)
        precondition(workspace.routineTiming?.elapsed(at: belowTarget.advanced(by: .seconds(2))) == 59)
        try Data().write(to: directory.appendingPathComponent("resolve-fixture-command-\(turn)"), options: .atomic)
        try await until("withdrawn active request disappears and the timer resumes") {
            workspace.pendingApprovalCount == 0 &&
                workspace.routineTiming?.elapsed(at: belowTarget.advanced(by: .seconds(2))) == 61
        }

        SuspendingClock.routineInstant.withLock { $0 = belowTarget.advanced(by: .seconds(2)) }
        precondition(workspace.building && workspace.routineTiming?.elapsed() == 61)
        precondition(workspace.project?.improvementSequenceStatus == nil)
        try Data().write(to: directory.appendingPathComponent("finish-timed-continuation"), options: .atomic)
        try await until("timed routine finished") { !workspace.building && !workspace.startingBuild }

        // The periodic Workspace poll runs scheduling before scanning for artifacts.
        let pollMarker = ".blueprint/scheduler-cycle.md"
        let marker = URL(fileURLWithPath: workspace.project!.root).appendingPathComponent(pollMarker)
        try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# Scheduler cycle fixture".utf8).write(to: marker, options: .atomic)
        try await until("Workspace polled after routine completion") {
            workspace.artifacts.contains { $0.path == pollMarker }
        }
        await workspace.reconcile()

        let checkpoint: Result<Void, Error> = await withCheckedContinuation { continuation in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try checkpoint.get()
        guard let saved = ProjectStore.load(from: state).first else {
            throw BlueprintError(message: "Timed routine project did not survive reload.")
        }
        let events = activity(saved, since: eventOffset)
        let completions = events.filter { $0.hasPrefix(routine.name + " · ") && $0.contains(" · minimum met · ") }
        let reports = saved.messages.filter { $0.role == "development" }
        let finalReports = reports.filter { $0.text.contains("Final timed continuation report.") }
        let capturedRequests = try String(contentsOf: requests, encoding: .utf8).split(separator: "\n")
        precondition(saved.improvementSequenceStatus == "Completed")
        precondition(completions.count == 1 && saved.improvementTiming == completions.first)
        precondition(events.filter { $0.hasPrefix("Improvement started") }.count == 2)
        precondition(reports.map(\.developmentTurnID) == [initialTurn, turn])
        precondition(reports.first?.text.contains("Initial timed pass report.") == true)
        precondition(finalReports.count == 1 && finalReports.first?.developmentTurnID == turn)
        precondition(finalReports.first?.developmentRoutineTiming == completions.first)
        precondition(finalReports.first?.text.contains("**Recorded routine duration**") == true)
        precondition(reports.first?.developmentRoutineTiming == nil)
        var later = saved
        later.improvementTiming = nil
        later.events.removeAll()
        precondition(later.messages.last?.developmentRoutineTiming == completions.first)
        precondition(later.messages.last?.text.contains("minimum met") == true)
        precondition(finalReports.first?.text.contains("Initial timed pass report.") == false)
        precondition(saved.buildTurnID == turn && saved.buildSummary?.contains("Final timed continuation report.") == true)
        precondition(capturedRequests == [Substring(thread + " " + initialTurn), Substring(thread + " " + turn)])
        precondition(saved.developmentQueue?.isEmpty != false && workspace.routineTiming == nil && workspace.activeImprovementPass == nil)
        precondition(!workspace.building && !workspace.startingBuild && workspace.pendingApprovalCount == 0)
        let followup = await workspace.build(brief: "mock task read-only diagnosis", runImprovements: false)
        precondition(followup)
        try await until("later scoped task preserves prior routine timing") { !workspace.busy && workspace.project?.taskOutcome == .complete }
        precondition(workspace.project?.improvementTiming == nil)
        let historicalReport = workspace.project?.messages.first { $0.developmentTurnID == turn }
        precondition(historicalReport?.developmentRoutineTiming == completions.first)
        precondition(historicalReport?.text.contains("**Recorded routine duration**") == true)
        precondition(workspace.project?.messages.last?.developmentRoutineTiming == nil)
        print("Workspace crossed the target at 61 active seconds, saved one final timed report and preserved it through a later scoped task")
    }

    /// Exercise isolated review, real event routing, durable findings, workbook conflicts and retest linkage.
    /// Verify that a background review keeps its identity, controls and results through project selection.
    @MainActor private static func verifyActiveTestNavigation(workspace: Workspace, directory: URL, original: UUID, other: Project,
                                                              configuration: ProductTestConfiguration, findingsDocument: URL) async throws {
        let otherWorkbook = URL(fileURLWithPath: other.root).appendingPathComponent(".blueprint")
        let otherProduct = otherWorkbook.appendingPathComponent("product.md")
        let otherBytes = try Data(contentsOf: otherProduct)
        let requests = directory.appendingPathComponent("turn-request-count")
        var navigation = configuration
        navigation.instructions = "fixture test navigation"
        await workspace.startProductTest(navigation)
        guard let run = workspace.latestProductTest, let turn = run.turnID else {
            throw BlueprintError(message: "Expected a running navigation fixture")
        }
        let requestCount = try Data(contentsOf: requests)
        workspace.select(other.id)
        try await until("switch to project B during Test") { workspace.selected == other.id && workspace.canSwitchProjects }
        precondition(!workspace.testingProduct && workspace.latestProductTest == nil && workspace.productTestFindings.isEmpty)
        precondition(workspace.productTestActivity.isEmpty && workspace.productTestSpecialists.isEmpty && workspace.productTestNotice == nil)
        precondition(!workspace.canStartProductTest && workspace.busy)
        await workspace.stopProductTest()
        await workspace.startProductTest(configuration)

        try Data().write(to: directory.appendingPathComponent("test-navigation-progress"))
        try await until("progress saved to project A while B is selected") {
            workspace.projects.first { $0.id == original }?.productTestRuns?.last?.checks.contains { $0.id == "navigation" } == true
        }
        precondition(workspace.selected == other.id && workspace.approval == nil && workspace.pendingApprovalCount == 0)
        precondition(workspace.productTestFindings.isEmpty && workspace.latestProductTest == nil)
        workspace.select(original)
        try await until("restore A's live run and exact approval") {
            workspace.selected == original && workspace.canSwitchProjects && workspace.testingProduct && workspace.approval != nil
        }
        precondition(workspace.latestProductTest?.id == run.id && workspace.latestProductTest?.turnID == turn)
        precondition(workspace.latestProductTest?.checkedCount == run.checkedCount + 1 && workspace.productTestSpecialists.count == 1)
        precondition(workspace.productTestFindings.contains { $0.runID == run.id && $0.key == "navigation-fixture" })
        let approval = workspace.approval!.id
        workspace.select(other.id)
        try await until("second switch to project B during Test") { workspace.selected == other.id && workspace.canSwitchProjects }
        let decision = directory.appendingPathComponent("decision-test-navigation.json")
        await workspace.answerApproval(true, requestID: approval, answers: ["continue": "wrong project"])
        precondition(!FileManager.default.fileExists(atPath: decision.path))
        workspace.select(original)
        try await until("restore the same scoped request") { workspace.selected == original && workspace.canSwitchProjects }
        precondition(workspace.approval?.id == approval)
        await workspace.answerApproval(true, requestID: approval, answers: ["continue": "yes"])
        try await until("review control reached the originating turn") { FileManager.default.fileExists(atPath: decision.path) }
        workspace.select(other.id)
        try await until("select B before completion") { workspace.selected == other.id && workspace.canSwitchProjects }
        try Data().write(to: directory.appendingPathComponent("test-navigation-complete"))
        try await until("project A terminates in the background") { workspace.canStartProductTest }
        precondition(workspace.selected == other.id && workspace.latestProductTest == nil && workspace.productTestFindings.isEmpty)
        precondition(workspace.project?.messages.isEmpty == true)
        let finalOtherBytes = try Data(contentsOf: otherProduct)
        let finalRequestCount = try Data(contentsOf: requests)
        precondition(finalOtherBytes == otherBytes && finalRequestCount == requestCount)
        precondition(!FileManager.default.fileExists(atPath: otherWorkbook.appendingPathComponent("test-findings.md").path))

        workspace.select(original)
        try await until("reopen A's finished review and sync its workbook") {
            workspace.selected == original && workspace.canStartProductTest && workspace.project?.productTestWorkbookPending == false
        }
        precondition(workspace.latestProductTest?.id == run.id && workspace.latestProductTest?.status == .partial)
        precondition(workspace.project?.messages.filter { $0.developmentTurnID == turn && $0.productTestUpdate == true }.count == 1)
        precondition(workspace.productTestFindings.filter { $0.key == "navigation-fixture" && $0.runID == run.id }.count == 1)
        let findings = try String(contentsOf: findingsDocument, encoding: .utf8)
        precondition(findings.contains("Progress delivered while visiting the other project"))
    }

    @MainActor private static func verifyProductTest(workspace: Workspace, directory: URL, state: URL, store: ProjectStoreWriter) async throws {
        let root = URL(fileURLWithPath: workspace.project!.root)
        let workbook = root.appendingPathComponent(".blueprint")
        try FileManager.default.createDirectory(at: workbook, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.txt")
        try "preserve source".write(to: source, atomically: false, encoding: .utf8)
        try "# Confirmed requirements\n\nAccount forms use 16-point insets.\n".write(to: workbook.appendingPathComponent("product.md"), atomically: false, encoding: .utf8)
        try "synthetic registry configuration".write(to: root.appendingPathComponent(".npmrc"), atomically: false, encoding: .utf8)
        try "synthetic local-only content".write(to: root.appendingPathComponent("private-fixture.txt"), atomically: false, encoding: .utf8)
        let historical = Artifact(path: ".blueprint/history.md", text: "# Historical implementation snapshot\n\nAccount forms use 16-point insets.", hash: nil)
        let active = Artifact(path: ".blueprint/current.md", text: "# Confirmed requirements\n\nAccount forms use 16-point insets.", hash: nil)
        precondition(!ProductTestReport.confirmsRequirement(path: historical.path, section: ["Historical implementation snapshot"], quote: "Account forms use 16-point insets.", artifacts: [historical]))
        precondition(ProductTestReport.confirmsRequirement(path: active.path, section: ["Confirmed requirements"], quote: "Account forms use 16-point insets.", artifacts: [active]))
        let archived = Artifact(path: ProductTestWorkbook.externalEditsPath(active.text), text: active.text, hash: nil)
        precondition(!ProductTestReport.confirmsRequirement(path: archived.path, section: ["Confirmed requirements"], quote: "Account forms use 16-point insets.", artifacts: [archived]))
        let sections = Artifact(path: ".blueprint/sections.md", text: """
        # Product

        ## Confirmed requirements

        Account forms use 16-point insets.

        ### Deferred work

        #### Confirmed requirements

        Guest forms use 24-point insets.

        ## Confirmed requirements

        Account forms use 18-point insets.

        ## Design selection

        Selected design: [Studio](studio.html).

        Selected design: [Brand Board](brand-board.html).

        ## Notes

        **Status:** Confirmed requirement

        Switching panels preserves the editor draft.
        """, hash: nil)
        precondition(!ProductTestReport.confirmsRequirement(path: sections.path, section: ["Product", "Confirmed requirements"], quote: "Account forms use 16-point insets.", artifacts: [sections]))
        precondition(!ProductTestReport.confirmsRequirement(path: sections.path, section: ["Product", "Confirmed requirements", "Deferred work", "Confirmed requirements"], quote: "Guest forms use 24-point insets.", artifacts: [sections]))
        precondition(!ProductTestReport.confirmsRequirement(path: sections.path, section: ["Product", "Design selection"], quote: "Selected design: [Studio](studio.html).", artifacts: [sections]))
        precondition(ProductTestReport.confirmsRequirement(path: sections.path, section: ["Product", "Design selection"], quote: "Selected design: [Brand Board](brand-board.html).", artifacts: [sections]))
        precondition(ProductTestReport.confirmsRequirement(path: sections.path, section: ["Product", "Notes"], quote: "Switching panels preserves the editor draft.", artifacts: [sections]))
        let manager = FileManager.default
        let credential = root.appendingPathComponent("fixture[private].txt")
        let nested = root.appendingPathComponent("settings/local state/nested")
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        let privateArtifact = nested.appendingPathComponent("state.txt")
        let credentialMarker = "synthetic-credential-7d91"
        let stateMarker = "synthetic-private-state-a36e"
        try credentialMarker.write(to: credential, atomically: false, encoding: .utf8)
        try stateMarker.write(to: privateArtifact, atomically: false, encoding: .utf8)
        try "safe literal control".write(to: root.appendingPathComponent("fixturep.txt"), atomically: false, encoding: .utf8)
        try "synthetic-env-10ff".write(to: root.appendingPathComponent(".env.fixture"), atomically: false, encoding: .utf8)
        var configuration = ProductTestConfiguration()
        configuration.snapshotExclusions = "private-fixture.txt\nfixture[private].txt\nsettings/local state"
        await workspace.startProductTest(configuration)
        try await until("test terminal and workbook write", timeout: 20) {
            !workspace.testingProduct && workspace.project?.productTestWorkbookPending == false
        }
        precondition(workspace.latestProductTest?.status == .partial)
        precondition(workspace.latestProductTest?.checks.count == 11 && workspace.latestProductTest?.checkedCount == 1)
        let findings = workspace.productTestFindings
        precondition(findings.count == 2 && workspace.project?.improvementWorkItems?.count == 2)
        workspace.setImprovementPriority(findings.first { $0.key == "form-insets" }!.id, priority: .high)
        precondition(findings.first { $0.key == "form-insets" }?.confirmedRequirement == true)
        precondition(workspace.latestProductTest?.specialistCount == 1)
        let screenshotFinding = findings.first { $0.key == "form-insets" }!
        let portableEvidence = workbook.appendingPathComponent("assets/test-evidence")
        let document = workbook.appendingPathComponent("test-findings.md")
        let privateText = try String(contentsOf: document, encoding: .utf8)
        precondition(screenshotFinding.screenshotPath == nil && screenshotFinding.reviewedScreenshotDigest == nil)
        precondition(!privateText.contains("[Screenshot]") && !privateText.contains("form.png"))
        precondition(!manager.fileExists(atPath: portableEvidence.path))
        let privateReview = await workspace.reviewProductTestScreenshot(screenshotFinding.id)
        guard let privateReview else { throw BlueprintError(message: "Expected a private synthetic screenshot") }
        let scratch = TemporaryStorage.runFolder(project: privateReview.projectID, run: privateReview.run)
        let temporaryEntries = try TemporaryStorage.scan(project: privateReview.projectID, projectRoot: root.path, name: root.lastPathComponent).entries
        let screenshotEntries = temporaryEntries.filter { $0.path == scratch.path }
        precondition(screenshotEntries.count == 1, "Expected \(scratch.path) in \(temporaryEntries.map(\.path)) from \(TemporaryStorage.root.path)")
        let cleanup = await workspace.cleanTemporaryFiles(screenshotEntries, projectID: privateReview.projectID)
        precondition(cleanup.count == 1 && cleanup[0].contains("awaiting review"))
        let privateFile = scratch.appendingPathComponent("project").appendingPathComponent(privateReview.path)
        let sanitized = try Data(contentsOf: privateFile.deletingLastPathComponent().appendingPathComponent("sanitized.png"))
        try sanitized.write(to: privateFile)
        workspace.approveProductTestScreenshot(privateReview)
        try await until("changed screenshot requires a fresh review") {
            workspace.productTestNotice?.contains("screenshot changed") == true && workspace.canStartProductTest
        }
        precondition(!manager.fileExists(atPath: portableEvidence.path))
        let fresh = await workspace.reviewProductTestScreenshot(screenshotFinding.id)
        guard let fresh, fresh.digest != privateReview.digest else { throw BlueprintError(message: "Expected different sanitized pixels") }

        try "External screenshot review conflict".write(to: document, atomically: false, encoding: .utf8)
        workspace.approveProductTestScreenshot(fresh)
        try await until("reviewed screenshot awaits workbook recovery") {
            workspace.productTestNotice?.contains("external edits") == true && workspace.canStartProductTest
        }
        let conflict = try String(contentsOf: document, encoding: .utf8)
        precondition(conflict == "External screenshot review conflict" && !manager.fileExists(atPath: portableEvidence.path))
        let checkpoint: Result<Void, Error> = await withCheckedContinuation { continuation in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try checkpoint.get()
        let savedScreenshot = ProjectStore.load(from: state).first { $0.id == privateReview.projectID }?
            .productTestFindings?.first { $0.id == privateReview.id }
        precondition(savedScreenshot?.reviewedScreenshotDigest == fresh.digest && savedScreenshot?.screenshotPath == nil)
        try privateText.write(to: document, atomically: false, encoding: .utf8)
        await workspace.syncProductTestWorkbook()
        try await until("sanitized screenshot and finding published after retry") {
            workspace.project?.productTestWorkbookPending == false && workspace.canStartProductTest
        }
        let screenshotPath = workspace.productTestFindings.first { $0.id == privateReview.id }!.screenshotPath!
        let published = root.appendingPathComponent(screenshotPath)
        let portableFiles = try manager.contentsOfDirectory(atPath: portableEvidence.path)
        let publishedBytes = try Data(contentsOf: published)
        precondition(portableFiles == [published.lastPathComponent] && publishedBytes == fresh.data && publishedBytes != privateReview.data)
        precondition(RasterImage.thumbnail(published, maximumPixels: 128, root: root.path) != nil)
        precondition(findings.first { $0.key == "export-feature" }?.confirmedRequirement == false)
        let text = try String(contentsOf: document, encoding: .utf8)
        precondition(ProductTestWorkbook.isManaged(text) && text.contains("Outstanding confirmed work") && text.contains("Proposed; requires product approval") && text.contains("[Screenshot]"))
        let indexText = try String(contentsOf: workbook.appendingPathComponent("index.md"), encoding: .utf8)
        precondition(indexText.contains("(test-findings.md)"))
        let after = try String(contentsOf: source, encoding: .utf8)
        precondition(after == "preserve source" && !FileManager.default.fileExists(atPath: root.appendingPathComponent("fixture-output.txt").path))
        precondition(workspace.project?.buildThread == nil && workspace.project?.buildRevision == nil)
        let settings = try json(directory.appendingPathComponent("test-thread-params.json"))
        precondition(settings["cwd"] as? String != root.path && (settings["config"] as? JSON)?["agents.max_concurrent_threads_per_session"] as? Int == 10)
        let featureID = findings.first { $0.key == "export-feature" }!.id
        workspace.dismissProductTestFinding(featureID, dismissed: true)
        try await until("dismissal synced") { workspace.project?.productTestWorkbookPending == false && workspace.canStartProductTest }
        try "External workbook edit".write(to: document, atomically: false, encoding: .utf8)
        await workspace.startProductTest(configuration)
        do {
            try await until("external workbook conflict preserved", timeout: 10) { !workspace.testingProduct && workspace.productTestNotice?.contains("external edits") == true }
        } catch {
            throw BlueprintError(message: "Test conflict state: active=\(workspace.testingProduct) status=\(workspace.latestProductTest?.status.label ?? "none") pending=\(workspace.project?.productTestWorkbookPending == true) notice=\(workspace.productTestNotice ?? "none") report=\(workspace.latestProductTest?.summary ?? "none")")
        }
        let external = try String(contentsOf: document, encoding: .utf8)
        precondition(external == "External workbook edit" && workspace.project?.productTestWorkbookPending == true)
        precondition(workspace.productTestFindings.map(\.id) == findings.map(\.id))
        precondition(workspace.project?.improvementWorkItems?.first { $0.id == featureID }?.status == .dismissed)
        await workspace.syncProductTestWorkbook()
        let retainedExternal = try String(contentsOf: document, encoding: .utf8)
        precondition(retainedExternal == external)
        let archivedEdits = root.appendingPathComponent(ProductTestWorkbook.externalEditsPath(external))
        precondition(!manager.fileExists(atPath: archivedEdits.path))
        await workspace.syncProductTestWorkbook(preservingExternalEdits: true)
        let archivedText = try String(contentsOf: archivedEdits, encoding: .utf8)
        let currentIndex = try String(contentsOf: workbook.appendingPathComponent("index.md"), encoding: .utf8)
        precondition(archivedText == external && currentIndex.contains(archivedEdits.lastPathComponent))
        try await until("conflicted workbook recovered") { workspace.project?.productTestWorkbookPending == false && workspace.canStartProductTest }
        let replacement = workspace.productTestFindings.first { $0.id == privateReview.id }!
        precondition(replacement.screenshotPath == screenshotPath && replacement.snapshotScreenshotRun != nil)
        workspace.discardProductTestScreenshot(replacement, projectID: privateReview.projectID)
        precondition(workspace.productTestFindings.first { $0.id == privateReview.id }?.snapshotScreenshotRun == nil)
        let preservedEvidence = try Data(contentsOf: published)
        precondition(preservedEvidence == fresh.data)
        print("Test screenshots stay private through changed pixels and workbook conflict; approved sanitized bytes publish on retry and prior evidence survives discard")

        var unverified = configuration; unverified.mode = .retest; unverified.instructions = "fixture unverified retest"
        await workspace.startProductTest(unverified)
        try await until("unverified retest remains open", timeout: 20) { !workspace.testingProduct && workspace.canStartProductTest }
        precondition(workspace.productTestFindings.first { $0.key == "form-insets" }?.resolved == false)
        precondition(workspace.latestProductTest?.checks.first { $0.id == "retest-form-insets" }?.status == .blocked)
        var retest = configuration; retest.mode = .retest
        let projectIndex = workspace.projects.firstIndex { $0.id == workspace.selected }!
        let baselineIndex = workspace.productTestFindings.firstIndex { $0.key == "form-insets" }!
        let originalArtifact = workspace.productTestFindings[baselineIndex].observedArtifact!
        let unchangedArtifact = ProductTestArtifactIdentity.canonicalFingerprint(originalArtifact.fingerprint)
        precondition(unchangedArtifact != nil)
        workspace.projects[projectIndex].productTestFindings?[baselineIndex].observedArtifact = ProductTestArtifactIdentity(
            fingerprint: "SHA256 digest: " + unchangedArtifact!, exclusions: originalArtifact.exclusions)
        let baselineFinding = workspace.productTestFindings[baselineIndex]
        try "# Workbook-only change\n".write(to: workbook.appendingPathComponent("retest-notes.md"), atomically: false, encoding: .utf8)
        await workspace.startProductTest(retest)
        try await until("unchanged product retest rejected") { workspace.canStartProductTest }
        precondition(workspace.latestProductTest?.id != baselineFinding.runID)
        precondition(workspace.latestProductTest?.artifactFingerprint == unchangedArtifact)
        precondition(workspace.latestProductTest?.checks.first { $0.id == "retest-form-insets" }?.status == .blocked)
        precondition(workspace.productTestFindings.first { $0.key == "form-insets" } == baselineFinding)

        let legacySave: Result<Void, Error> = await withCheckedContinuation { continuation in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try legacySave.get()
        let legacy = ProjectStore.load(from: state).first { $0.id == workspace.selected }?
            .productTestFindings?.first { $0.key == "export-feature" }
        precondition(legacy?.snapshotFingerprint != nil && legacy?.observedArtifact == nil && legacy?.resolved == false)
        try "preserve source with fix".write(to: source, atomically: false, encoding: .utf8)
        var changedExclusions = retest
        changedExclusions.snapshotExclusions = retest.exclusions.joined(separator: "\n") + "\nadditional-exclusion"
        precondition(changedExclusions.retestExclusionMismatchCount(findings: workspace.productTestFindings) > 0)
        await workspace.startProductTest(changedExclusions)
        try await until("retest with different snapshot exclusions rejected") { workspace.canStartProductTest }
        let mismatched = workspace.latestProductTest?.checks.first { $0.id == "retest-form-insets" }
        precondition(mismatched?.status == .blocked)
        precondition(mismatched?.evidence.contains("snapshot exclusions differ from the original finding") == true)
        precondition(workspace.latestProductTest?.rejectedRetestKeys.contains("form-insets") == true)
        precondition(workspace.latestProductTest?.reapplicableRetestKeys(findings: workspace.productTestFindings).contains("form-insets") == false)
        precondition(workspace.productTestFindings.first { $0.key == "form-insets" } == baselineFinding)
        for (scenario, key) in [
            ("legacy missing tested identity", "export-feature"), ("missing tested identity", "form-insets"),
            ("wrong artifact", "form-insets"), ("wrong acceptance", "form-insets"),
            ("failed acceptance", "form-insets"), ("source retest", "form-insets")
        ] {
            var rejected = retest
            rejected.instructions = "fixture " + scenario
            await workspace.startProductTest(rejected)
            try await until("retest rejected: " + scenario) { workspace.canStartProductTest }
            precondition(workspace.latestProductTest?.artifactFingerprint != unchangedArtifact)
            precondition(workspace.latestProductTest?.checks.first { $0.id == "retest-" + key }?.status == .blocked, scenario)
            precondition(workspace.productTestFindings.first { $0.key == "form-insets" } == baselineFinding, scenario)
            precondition(workspace.productTestFindings.first { $0.key == "export-feature" } == legacy, scenario)
        }
        var legacyRetest = retest
        legacyRetest.instructions = "fixture legacy baseline"
        await workspace.startProductTest(legacyRetest)
        try await until("legacy acceptance verified on current artifact") { workspace.canStartProductTest && workspace.project?.productTestWorkbookPending == false }
        let verifiedLegacy = workspace.productTestFindings.first { $0.key == "export-feature" }!
        precondition(verifiedLegacy.id == legacy?.id && verifiedLegacy.resolved && verifiedLegacy.observedArtifact == nil)
        precondition(verifiedLegacy.resolvedArtifactFingerprint == workspace.latestProductTest?.artifactFingerprint)
        precondition(verifiedLegacy.evidence.contains("original artifact identity is unavailable"))
        precondition(workspace.latestProductTest?.checks.first { $0.id == "retest-export-feature" }?.status == .passed)
        precondition(workspace.productTestFindings.first { $0.key == "form-insets" } == baselineFinding)
        precondition(workspace.project?.improvementWorkItems?.first { $0.id == featureID }?.status == .dismissed)
        // Simulate a saved pre-normalization report rejected despite matching digest bytes.
        let rejectedRunIndex = workspace.project!.productTestRuns!.count - 1
        let rejectedCheckIndex = workspace.latestProductTest!.checks.firstIndex { $0.id == "retest-export-feature" }!
        let legacyIndex = workspace.productTestFindings.firstIndex { $0.key == "export-feature" }!
        workspace.projects[projectIndex].productTestRuns?[rejectedRunIndex].artifactFingerprint = "SHA256 digest: " + verifiedLegacy.resolvedArtifactFingerprint!
        workspace.projects[projectIndex].productTestRuns?[rejectedRunIndex].status = .partial
        workspace.projects[projectIndex].productTestRuns?[rejectedRunIndex].checks[rejectedCheckIndex].status = .blocked
        workspace.projects[projectIndex].productTestRuns?[rejectedRunIndex].checks[rejectedCheckIndex].evidence = ProductTestReport.retestRejectionPrefix
        workspace.projects[projectIndex].productTestFindings?[legacyIndex] = legacy!
        let turnRequests = directory.appendingPathComponent("turn-request-count")
        let requestCount = try Data(contentsOf: turnRequests)
        precondition(workspace.canReapplyProductTestRetests)
        await workspace.reapplyProductTestRetests()
        try await until("saved legacy resolution reapplied") { workspace.canStartProductTest && workspace.project?.productTestWorkbookPending == false }
        let requestCountAfter = try Data(contentsOf: turnRequests)
        precondition(requestCountAfter == requestCount)
        precondition(workspace.productTestFindings.first { $0.key == "export-feature" } == verifiedLegacy)
        precondition(workspace.latestProductTest?.checks.first { $0.id == "retest-export-feature" }?.status == .passed)
        precondition(workspace.latestProductTest?.rejectedRetestKeys.isEmpty == true)
        precondition(workspace.productTestFindings.first { $0.key == "form-insets" } == baselineFinding)
        await workspace.startProductTest(retest)
        try await until("retest results synced", timeout: 20) { !workspace.testingProduct && workspace.project?.productTestWorkbookPending == false }
        let fixed = workspace.productTestFindings.first { $0.key == "form-insets" }
        precondition(fixed?.resolved == true && fixed?.id == findings.first { $0.key == "form-insets" }?.id)
        precondition(workspace.latestProductTest?.status == .partial)
        // A boundary violation must be rejected before sending another inference turn.
        try await until("test workspace ready after retest") { workspace.canStartProductTest }
        let marker = directory.appendingPathComponent("unsafe-test-sandbox")
        try Data().write(to: marker)
        let countBefore = try String(contentsOf: directory.appendingPathComponent("turn-request-count"), encoding: .utf8)
        await workspace.startProductTest(configuration)
        precondition(workspace.latestProductTest?.status == .failed)
        let countAfter = try String(contentsOf: directory.appendingPathComponent("turn-request-count"), encoding: .utf8)
        precondition(countBefore == countAfter)
        try FileManager.default.removeItem(at: marker)
        try await until("test workspace ready after rejected boundary") { workspace.canStartProductTest }
        var held = configuration; held.instructions = "fixture hold test"
        await workspace.startProductTest(held)
        precondition(workspace.testingProduct)
        await workspace.stopProductTest()
        try await until("test interrupted", timeout: 15) { !workspace.testingProduct }
        precondition(workspace.latestProductTest?.status == .interrupted && workspace.productTestFindings.count == 2)
        try await until("test workspace ready after Stop") { workspace.canStartProductTest }
        let original = workspace.productTestFindings.first { $0.key == "form-insets" }!
        var independent = configuration; independent.instructions = "fixture independent titles"
        await workspace.startProductTest(independent)
        try await until("same-title distinct findings persisted", timeout: 20) { !workspace.testingProduct && workspace.project?.productTestWorkbookPending == false }
        let sameTitle = workspace.productTestFindings.filter { $0.title == "Form insets" }
        precondition(sameTitle.count == 2, "Each stable key must retain its own same-title record")
        let other = sameTitle.first { $0.key == "other-form-insets" }!
        precondition(other.id != original.id && other.evidence == "Separate synthetic issue")
        precondition(other.previousEvidence.isEmpty && !other.resolved && other.screenshotPath == nil)
        precondition(sameTitle.contains(original))
        precondition(workspace.project?.improvementWorkItems?.first { $0.id == other.id }?.priority == .normal)
        precondition(workspace.project?.improvementWorkItems?.first { $0.id == other.id }?.status == .suggested)
        let identitySave: Result<Void, Error> = await withCheckedContinuation { continuation in store.flushProjects { continuation.resume(returning: $0) } }
        try identitySave.get()
        let reloaded = ProjectStore.load(from: state).first { $0.id == workspace.selected }!
        precondition(reloaded.productTestFindings == workspace.productTestFindings)
        precondition(reloaded.improvementWorkItems?.first { $0.id == original.id }?.priority == .high)

        try "preserve source with other fix".write(to: source, atomically: false, encoding: .utf8)
        try await until("ready to retest the other key") { workspace.canStartProductTest }
        var otherRetest = retest; otherRetest.instructions = "fixture retest other form"
        await workspace.startProductTest(otherRetest)
        try await until("other key retested") { !workspace.testingProduct && workspace.project?.productTestWorkbookPending == false }
        let retestedOther = workspace.productTestFindings.first { $0.key == other.key }!
        precondition(retestedOther.id == other.id && retestedOther.resolved && retestedOther.previousEvidence == [other.evidence])
        precondition(retestedOther.evidence == "Verified other-form-insets on changed fixture")
        precondition(workspace.latestProductTest?.findingIDs == [other.id])
        precondition(workspace.productTestFindings.first { $0.key == original.key } == original)
        try await until("ready for renamed finding") { workspace.canStartProductTest }
        var renamed = configuration; renamed.instructions = "fixture renamed title"
        await workspace.startProductTest(renamed)
        try await until("renamed finding persisted") { !workspace.testingProduct && workspace.project?.productTestWorkbookPending == false }
        let updated = workspace.productTestFindings.first { $0.key == original.key }!
        precondition(updated.id == original.id && updated.title == "Revised form insets")
        precondition(updated.evidence == "Updated original fixture evidence" && updated.previousEvidence.contains(original.evidence))
        precondition(workspace.project?.improvementWorkItems?.first { $0.id == original.id }?.priority == .high)
        precondition(workspace.productTestFindings.first { $0.key == other.key } == retestedOther)

        try "preserve source with both fixes".write(to: source, atomically: false, encoding: .utf8)
        try await until("ready to retest original key") { workspace.canStartProductTest }
        await workspace.startProductTest(retest)
        try await until("original key retested") { !workspace.testingProduct && workspace.project?.productTestWorkbookPending == false }
        let retestedOriginal = workspace.productTestFindings.first { $0.key == original.key }!
        precondition(retestedOriginal.id == original.id && retestedOriginal.resolved && retestedOriginal.evidence == "Verified form-insets on changed fixture")
        precondition(workspace.latestProductTest?.findingIDs == [original.id])
        precondition(workspace.productTestFindings.first { $0.key == other.key } == retestedOther)

        let retestSave: Result<Void, Error> = await withCheckedContinuation { continuation in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try retestSave.get()
        let savedRetest = ProjectStore.load(from: state).first { $0.id == workspace.selected }
        precondition(savedRetest?.productTestFindings == workspace.productTestFindings)
        precondition(retestedOriginal.observedArtifact == updated.observedArtifact && retestedOriginal.resolvedArtifactFingerprint != nil)
        precondition(retestedOther.observedArtifact == other.observedArtifact && retestedOther.resolvedArtifactFingerprint != nil)
        precondition(retestedOriginal.resolvedArtifactFingerprint == savedRetest?.productTestRuns?.last?.artifactFingerprint)
        // Give the resolved records the same display title while retaining the identities exercised above.
        let originalOffset = workspace.productTestFindings.firstIndex { $0.id == original.id }!
        workspace.projects[projectIndex].productTestFindings?[originalOffset].title = retestedOther.title
        // Retest requires at least one open finding. Keep the unrelated export finding outstanding.
        let exportOffset = workspace.productTestFindings.firstIndex { $0.key == "export-feature" }!
        workspace.projects[projectIndex].productTestFindings?[exportOffset].resolved = false
        workspace.projects[projectIndex].productTestFindings?[exportOffset].resolvedArtifactFingerprint = nil
        let resolvedFindings = workspace.productTestFindings
        let completedItems = workspace.project!.improvementWorkItems!
        let target = resolvedFindings.first { $0.id == original.id }!
        precondition(target.title == retestedOther.title && target.key != retestedOther.key)
        for id in [original.id, other.id] {
            precondition(completedItems.first { $0.id == id }?.status == .completed)
        }
        try "preserve source with a regression".write(to: source, atomically: false, encoding: .utf8)
        for scenario in ["observation", "missing artifact", "wrong artifact", "missing check", "passing check", "verified"] {
            var regression = retest
            regression.instructions = "fixture reopen " + scenario
            try await until("ready for regression retest") { workspace.canStartProductTest }
            let previousRunID = workspace.latestProductTest?.id
            await workspace.startProductTest(regression)
            try await until("regression retest finished: " + scenario) {
                workspace.canStartProductTest && workspace.project?.productTestWorkbookPending == false
            }
            precondition(workspace.latestProductTest?.id != previousRunID, scenario)
            if scenario != "verified" {
                precondition(workspace.productTestFindings == resolvedFindings, scenario)
                precondition(workspace.project?.improvementWorkItems == completedItems, scenario)
            }
        }
        let reopened = workspace.productTestFindings.first { $0.id == original.id }!
        precondition(!reopened.resolved && reopened.resolvedArtifactFingerprint == nil)
        precondition(reopened.observedArtifact == workspace.latestProductTest?.artifactIdentity)
        precondition(reopened.evidence == "Fixture regression on the account form")
        precondition(reopened.previousEvidence == Array((target.previousEvidence + [target.evidence]).suffix(5)))
        precondition(reopened.approved == target.approved)
        precondition(workspace.latestProductTest?.findingIDs == [original.id])
        precondition(workspace.productTestFindings.first { $0.id == other.id } == retestedOther)
        var expectedItems = completedItems
        expectedItems[expectedItems.firstIndex { $0.id == original.id }!].status = .pending
        precondition(workspace.project?.improvementWorkItems == expectedItems)
        let regressionSave: Result<Void, Error> = await withCheckedContinuation { continuation in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try regressionSave.get()
        let savedRegression = ProjectStore.load(from: state).first { $0.id == workspace.selected }
        precondition(savedRegression?.productTestFindings == workspace.productTestFindings)
        precondition(savedRegression?.improvementWorkItems == expectedItems)

        let oldSnapshot = try json(directory.appendingPathComponent("test-thread-params.json"))["cwd"] as? String
        try await until("test ready to continue") { workspace.canStartProductTest }
        await workspace.startProductTest(configuration, continuing: true)
        try await until("continued review uses a verified fresh snapshot") {
            workspace.latestProductTest?.status == .partial && workspace.canStartProductTest && workspace.project?.productTestWorkbookPending == false
        }
        let newSnapshot = try json(directory.appendingPathComponent("test-thread-params.json"))["cwd"] as? String
        precondition(newSnapshot != nil && oldSnapshot != newSnapshot)
        let originalProject = workspace.selected!
        let otherProject = workspace.projects.first { $0.id != originalProject && !$0.isIdea }!
        let requests = directory.appendingPathComponent("test-thread-count")
        let previousCount = try String(contentsOf: requests, encoding: .utf8)
        for invalid in ["/absolute", "C:/absolute", "../escape", "nested/../escape", "nested//empty", ".", "nested/", "bad\0path"] {
            var malformed = configuration
            malformed.snapshotExclusions = invalid
            await workspace.startProductTest(malformed)
            precondition(workspace.productTestNotice?.contains("literal project-relative") == true)
        }
        let alias = root.appendingPathComponent("alias")
        try manager.createSymbolicLink(at: alias, withDestinationURL: credential)
        await workspace.startProductTest(configuration)
        precondition(workspace.latestProductTest?.status == .failed && workspace.latestProductTest?.summary.contains("contains a link") == true)
        try manager.removeItem(at: alias)
        try manager.createSymbolicLink(at: alias, withDestinationURL: nested)
        await workspace.startProductTest(configuration)
        precondition(workspace.latestProductTest?.status == .failed && workspace.latestProductTest?.summary.contains("contains a link") == true)
        try manager.removeItem(at: alias)
        // A hard link outside the excluded path must not bypass the copy policy.
        try manager.linkItem(at: credential, to: alias)
        await workspace.startProductTest(configuration)
        precondition(workspace.latestProductTest?.status == .failed && workspace.latestProductTest?.summary.contains("contains a link") == true)
        try manager.removeItem(at: alias)

        workspace.setProductTestStagingFixture { folder in
            try "unexpected fixture file".write(to: folder.appendingPathComponent("unexpected.txt"), atomically: false, encoding: .utf8)
        }
        await workspace.startProductTest(configuration, continuing: true)
        workspace.setProductTestStagingFixture(nil)
        precondition(workspace.latestProductTest?.status == .failed && workspace.latestProductTest?.summary.contains("snapshot verification failed") == true)
        let unsafeFolder = TemporaryStorage.runFolder(project: originalProject, run: workspace.latestProductTest!.id).appendingPathComponent("project")
        precondition(!manager.fileExists(atPath: unsafeFolder.path))
        precondition((try? String(contentsOf: requests, encoding: .utf8)) == previousCount)
        precondition((try? String(contentsOf: credential, encoding: .utf8)) == credentialMarker)
        precondition((try? String(contentsOf: privateArtifact, encoding: .utf8)) == stateMarker)

        let otherRoot = URL(fileURLWithPath: otherProject.root)
        try "preserve source".write(to: otherRoot.appendingPathComponent("source.txt"), atomically: false, encoding: .utf8)
        try "safe literal control".write(to: otherRoot.appendingPathComponent("fixturep.txt"), atomically: false, encoding: .utf8)
        try "safe second-project control".write(to: otherRoot.appendingPathComponent("fixture[private].txt"), atomically: false, encoding: .utf8)
        try Data().write(to: otherRoot.appendingPathComponent("default-policy-control.txt"))
        try "synthetic key material".write(to: otherRoot.appendingPathComponent(".pem"), atomically: false, encoding: .utf8)
        try "synthetic-env-10ff".write(to: otherRoot.appendingPathComponent(".env.fixture"), atomically: false, encoding: .utf8)
        try "synthetic registry configuration".write(to: otherRoot.appendingPathComponent(".npmrc"), atomically: false, encoding: .utf8)
        let otherWorkbook = otherRoot.appendingPathComponent(".blueprint")
        try manager.createDirectory(at: otherWorkbook, withIntermediateDirectories: true)
        try "# Confirmed requirements\n\nAccount forms use 16-point insets.\n".write(to: otherWorkbook.appendingPathComponent("product.md"), atomically: false, encoding: .utf8)
        let mixedRequirements = """
        # Product

        ## Historical implementation snapshot (20 December 2026)

        Superseded as a current-state inventory by state.md.

        The requirements below remain the product intent.

        ## Confirmed requirements

        Account forms use 16-point insets.

        ### Current delivery

        The requirements below remain the product intent.

        ### Proposed settings

        Settings forms use 24-point insets.

        ## Approved design decisions

        Account cards use cobalt borders.

        ### Exploratory design

        Account cards use orange borders.
        """
        try mixedRequirements.write(to: otherWorkbook.appendingPathComponent("product.md"), atomically: false, encoding: .utf8)
        try await verifyActiveTestNavigation(workspace: workspace, directory: directory, original: originalProject,
                                             other: otherProject, configuration: configuration, findingsDocument: document)
        workspace.select(otherProject.id)
        try await until("select default snapshot fixture") { workspace.selected == otherProject.id && workspace.canStartProductTest }
        precondition(workspace.project?.productTestConfiguration == nil)
        var focused = ProductTestConfiguration()
        focused.mode = .focused
        focused.focus = "Snapshot control files and fixture requirement provenance"
        await workspace.startProductTest(focused)
        try await until("focused review with default exclusions") { workspace.latestProductTest?.status == .partial && workspace.canStartProductTest && workspace.project?.productTestWorkbookPending == false }
        let citationFindings = Dictionary(uniqueKeysWithValues: workspace.productTestFindings.map { ($0.key, $0) })
        let citationDocument = try String(contentsOf: otherWorkbook.appendingPathComponent("test-findings.md"), encoding: .utf8)
        for key in ["form-insets", "approved-design", "active-duplicate"] {
            precondition(citationFindings[key]?.confirmedRequirement == true, key)
        }
        for key in ["historical", "proposal", "exploratory", "wrong-path", "wrong-section", "inexact", "missing-section"] {
            precondition(citationFindings[key]?.confirmedRequirement == false, key)
            precondition(citationFindings[key]?.evidence == "Synthetic fixture evidence", key)
            let entry = citationDocument.components(separatedBy: "## ").first { $0.contains("Key: `" + key + "`") }
            precondition(entry?.contains("Proposed; requires product approval") == true, key)
        }
        workspace.select(originalProject)
        try await until("restore project snapshot exclusions") { workspace.selected == originalProject && workspace.canStartProductTest }
        precondition(workspace.project?.productTestConfiguration?.snapshotExclusions == configuration.snapshotExclusions)
        let saved: Result<Void, Error> = await withCheckedContinuation { continuation in store.flushProjects { continuation.resume(returning: $0) } }
        try saved.get()
        let persisted = ProjectStore.load(from: state)
        precondition(persisted.first { $0.id == originalProject }?.productTestConfiguration?.snapshotExclusions == configuration.snapshotExclusions)
        precondition(persisted.first { $0.id == otherProject.id }?.productTestConfiguration?.snapshotExclusions == nil)
        try await verifyProductTestRequirementRecovery(workspace: workspace, directory: directory, state: state, store: store)
        verifyProductTestHistory(workspace)
        print("Test requirement provenance, snapshot exclusions, project persistence, staging rejection, findings, retest and Stop passed")
    }

    /// Switch between disjoint report evidence and approve only the intended current record.
    @MainActor private static func verifyProductTestHistory(_ workspace: Workspace) {
        let index = workspace.projects.firstIndex { $0.id == workspace.selected }!
        let olderFinding = workspace.productTestFindings.first { $0.key == "form-insets" }!
        let findingIndex = workspace.productTestFindings.firstIndex { $0.key == "other-form-insets" }!
        let recommendationIndex = workspace.project!.improvementWorkItems!.firstIndex {
            $0.id == workspace.productTestFindings[findingIndex].id
        }!
        workspace.projects[index].productTestFindings?[findingIndex].resolved = false
        workspace.projects[index].improvementWorkItems?[recommendationIndex].status = .suggested
        let newerFinding = workspace.productTestFindings[findingIndex]
        var older = ProductTestRun(configuration: .init(), revision: "older", findings: [])
        older.startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        older.summary = "Older report evidence"
        older.findingIDs = [olderFinding.id]
        var newer = ProductTestRun(configuration: .init(), revision: "newer", findings: [])
        newer.startedAt = older.startedAt.addingTimeInterval(86_400)
        newer.summary = "Newer report evidence"
        newer.checks[0].status = .passed
        newer.findingIDs = [newerFinding.id]
        workspace.projects[index].productTestRuns = [older, newer]
        let runs = workspace.project!.productTestRuns!
        let history = ProductTestReviewSelection(runs: runs, selectedID: older.id)!
        precondition(history.isHistorical && history.heading == "Historical report")
        precondition(history.run == older && history.run.coverageLabel != newer.coverageLabel)
        precondition(workspace.canApproveRecommendations && !newerFinding.approved && !newerFinding.resolved && newerFinding.canImplement)
        workspace.approveProductTestFindings([newerFinding.id])
        workspace.pauseDevelopmentQueue()
        precondition(workspace.project?.developmentQueue?.map(\.workItemID) == [newerFinding.id])
        precondition(workspace.productTestFindings.first { $0.id == newerFinding.id }?.approved == true)
        precondition(workspace.productTestFindings.first { $0.id == olderFinding.id } == olderFinding)
        precondition(workspace.project?.productTestRuns == runs)
        let latest = ProductTestReviewSelection(runs: runs, selectedID: newer.id)!
        precondition(!latest.isHistorical && latest.heading == "Latest report" && latest.run == newer)
        precondition(ProductTestReviewSelection(runs: runs, selectedID: UUID())?.run == newer)
        print("Test history switches dated, disjoint report evidence and approves only the selected current finding")
    }

    /// Replay a partially imported Test report from a fresh private store and separately saved history.
    @MainActor private static func verifyProductTestRequirementRecovery(
        workspace: Workspace, directory: URL, state: URL, store: ProjectStoreWriter
    ) async throws {
        let projectID = workspace.selected!
        let root = URL(fileURLWithPath: workspace.project!.root)
        let workbook = root.appendingPathComponent(".blueprint")
        let requirement = workbook.appendingPathComponent("recovery.md")
        let original = "# Confirmed requirements\n\nUse the original width.\n\n# Proposed layout\n\nUse the proposed width.\n"
        try original.write(to: requirement, atomically: false, encoding: .utf8)
        let findings = workbook.appendingPathComponent("test-findings.md")
        let before = try Data(contentsOf: findings)
        var config = workspace.project?.productTestConfiguration ?? ProductTestConfiguration()
        config.instructions = "fixture recovery citation control"
        await workspace.startProductTest(config)
        do {
            try await until("uninterrupted requirement reports published") {
                workspace.canStartProductTest && workspace.project?.productTestWorkbookPending == false
            }
        } catch {
            throw BlueprintError(message: "Uninterrupted citation fixture: status=\(workspace.latestProductTest?.status.label ?? "none") pending=\(workspace.project?.productTestWorkbookPending == true) notice=\(workspace.productTestNotice ?? "none") report=\(workspace.latestProductTest?.summary ?? "none")")
        }
        let control = workspace.productTestFindings.filter { $0.key.hasPrefix("recovery-") }
        precondition(control.count == 3 && control.filter(\.confirmedRequirement).count == 2)
        let testedRevision = workspace.latestProductTest!.revision
        let projectIndex = workspace.projects.firstIndex { $0.id == projectID }!
        let controlIDs = Set(control.map(\.id))
        workspace.projects[projectIndex].productTestFindings?.removeAll { controlIDs.contains($0.id) }
        workspace.projects[projectIndex].improvementWorkItems?.removeAll { controlIDs.contains($0.id) }
        try before.write(to: findings)
        config.instructions = "fixture recovery citation interrupt"
        await workspace.startProductTest(config)
        try await until("first finding changed the tested workbook revision") {
            workspace.productTestFindings.contains { $0.key == "recovery-first" } &&
                workspace.revision != testedRevision && workspace.project?.productTestWorkbookPending == false
        }
        let run = workspace.latestProductTest!
        precondition(run.revision == testedRevision && run.status == .running)
        let first = workspace.productTestFindings.first { $0.key == "recovery-first" }!
        precondition(first.confirmedRequirement && first.revision == testedRevision)
        precondition(!workspace.productTestFindings.contains { $0.key == "recovery-second" })
        workspace.setImprovementPriority(first.id, priority: .high)
        let saved: Result<Void, Error> = await withCheckedContinuation { continuation in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try saved.get()
        let checkpoint = ProjectStore.load(from: state).first { $0.id == projectID }!
        precondition(checkpoint.productTestRuns?.last?.requirementEvidence == run.requirementEvidence)
        let encoded = try JSONEncoder().encode(run.requirementEvidence!)
        precondition(encoded.count <= ProductTestRequirementEvidence.byteLimit)
        precondition(!String(decoding: encoded, as: UTF8.self).contains("Use the proposed width."))

        let oversized = Artifact(path: ".blueprint/oversized.md",
            text: "# Confirmed requirements\n\n" + String(repeating: "wide ", count: 120_000), hash: nil)
        let bounded = ProductTestRequirementEvidence(revision: testedRevision, artifacts: [oversized])
        let boundedBytes = try JSONEncoder().encode(bounded).count
        precondition(bounded.sections.isEmpty && boundedBytes <= ProductTestRequirementEvidence.byteLimit)

        let snapshot = TemporaryStorage.runFolder(project: projectID, run: run.id)
        try FileManager.default.removeItem(at: snapshot)
        let partial = try Data(contentsOf: findings)
        for scenario in ["saved", "legacy matching", "legacy changed"] {
            var recoveredProject = checkpoint
            let offset = recoveredProject.productTestRuns!.count - 1
            let matching = scenario == "legacy matching"
            if scenario.hasPrefix("legacy") {
                recoveredProject.productTestRuns?[offset].requirementEvidence = nil
                recoveredProject.productTestRuns?[offset].requirementHashes = [
                    ".blueprint/recovery.md": SHA256.hash(data: Data(original.utf8)).map { String(format: "%02x", $0) }.joined()
                ]
            }
            try (matching ? before : partial).write(to: findings)
            try (matching ? original : "# Confirmed requirements\n\nUse the proposed width.\n")
                .write(to: requirement, atomically: false, encoding: .utf8)
            let recoveryState = directory.appendingPathComponent(scenario)
            try ProjectStore.save([recoveredProject], to: recoveryState)
            let suite = "local.blueprint.fixture." + UUID().uuidString
            let preferences = UserDefaults(suiteName: suite)!
            defer { preferences.removePersistentDomain(forName: suite) }
            let relay = Relay(helper: URL(fileURLWithPath: CommandLine.arguments[1]),
                              codex: directory.appendingPathComponent("mock-codex").path, requestTimeout: .seconds(6))
            defer { relay.stop() }
            let restored = Workspace(relay: relay, storeLocation: recoveryState, preferences: preferences)
            await restored.connect()
            precondition(restored.latestProductTest?.status == .uncertain)
            precondition((restored.revision == testedRevision) == matching)
            await restored.recoverProductTest()
            try await until("recovered findings published: " + scenario) {
                restored.canStartProductTest && restored.project?.productTestWorkbookPending == false
            }
            let reports = restored.productTestFindings.filter { $0.key.hasPrefix("recovery-") }
            precondition(reports.count == 3 && reports.allSatisfy { $0.revision == testedRevision })
            precondition(reports.first { $0.key == first.key } == first)
            precondition(reports.first { $0.key == "recovery-second" }?.confirmedRequirement == (scenario != "legacy changed"))
            precondition(reports.first { $0.key == "recovery-proposal" }?.confirmedRequirement == false)
            if scenario == "saved" {
                precondition(Dictionary(uniqueKeysWithValues: reports.map { ($0.key, $0.confirmedRequirement) }) ==
                    Dictionary(uniqueKeysWithValues: control.map { ($0.key, $0.confirmedRequirement) }))
            }
            let index = restored.projects.firstIndex { $0.id == projectID }!
            let decisions = restored.project?.improvementWorkItems
            precondition(decisions?.first { $0.id == first.id }?.priority == .high)
            restored.projects[index].productTestRuns?[offset].status = .uncertain
            await restored.recoverProductTest()
            precondition(restored.productTestFindings.filter { $0.key.hasPrefix("recovery-") } == reports)
            precondition(restored.project?.improvementWorkItems == decisions)
            try await until("replayed history checkpoint settled") { restored.project?.productTestWorkbookPending == false }
        }
        print("Interrupted Test replay preserved original requirement classifications, identities and decisions across workbook changes; legacy fallback and storage cap passed")
    }

    /// Exercise discovery, attributed coverage, isolated review, stale approval, application and recovery.
    @MainActor private static func verifyWorkbookLifecycle(workspace: Workspace, directory: URL, store: ProjectStoreWriter) async throws {
        let root = URL(fileURLWithPath: workspace.project!.root)
        let workbook = root.appendingPathComponent(".blueprint")
        let product = workbook.appendingPathComponent("product.md")
        let audit = workbook.appendingPathComponent("audits/external.md")
        let retired = workbook.appendingPathComponent("retired.md")
        let index = workbook.appendingPathComponent("index.md")
        let portableStatus = workbook.appendingPathComponent("workbook-status.md")
        let supporting = workbook.appendingPathComponent("audits/evidence.tsv")
        try FileManager.default.createDirectory(at: audit.deletingLastPathComponent(), withIntermediateDirectories: true)
        let productText = "# Product\nPreserved requirement.\n"
        let auditText = "# External audit\nOutstanding requirements\n" + String(repeating: "é", count: 51000)
        let retiredText = "# Completed plan\nFixture check passed.\n"
        try productText.write(to: product, atomically: true, encoding: .utf8)
        try auditText.write(to: audit, atomically: true, encoding: .utf8)
        try retiredText.write(to: retired, atomically: true, encoding: .utf8)
        try "evidence\tfixture".write(to: supporting, atomically: true, encoding: .utf8)
        try "enabled".write(to: directory.appendingPathComponent("workbook-fixture"), atomically: true, encoding: .utf8)
        let refreshedWorkbook = await workspace.refresh(force: true)
        precondition(refreshedWorkbook)
        precondition(workspace.artifacts.count == 3 && workspace.handoff.contains("audits/external.md"))
        precondition(workspace.supportingWorkbookFiles.map(\.path) == [".blueprint/audits/evidence.tsv"] && workspace.handoff.contains("audits/evidence.tsv"))
        workspace.composer = "Unsent creative draft"
        await workspace.optimiseWorkbook()
        try await until("complete workbook review") { !workspace.busy && workspace.project?.workbookReview != nil }
        let review = workspace.project!.workbookReview!
        precondition(review.changes.count == 3 && review.changes.last?.path == ".blueprint/retired.md")
        precondition(workspace.composer == "Unsent creative draft" && workspace.project?.preparedTasks.isEmpty == true)
        precondition((try? String(contentsOf: product, encoding: .utf8)) == productText)
        precondition(FileManager.default.fileExists(atPath: retired.path) && !FileManager.default.fileExists(atPath: index.path))
        for kind in ["workbook-forbidden-save", "workbook-forbidden-task", "workbook-premature-submit", "workbook-unread-stage", "workbook-traversal", "workbook-core-remove"] {
            let result = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("decision-\(kind).json"))) as! JSON
            precondition(result["success"] as? Bool == false, "Expected rejected callback: \(kind)")
        }
        let config = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("planning-thread-params.json"))) as! JSON
        let names = (config["dynamicTools"] as? [JSON] ?? []).compactMap { $0["name"] as? String }
        precondition(names.contains("stage_workbook_edit") && !names.contains("save_artifact") && !names.contains("prepare_development_task"))
        precondition((config["runtimeWorkspaceRoots"] as? [String])?.isEmpty == true && config["isolatedDynamicTools"] as? Bool == true)

        try (auditText + "\nExternal edit").write(to: audit, atomically: true, encoding: .utf8)
        let staleAccepted = await workspace.applyWorkbookReview(review.id)
        precondition(!staleAccepted && FileManager.default.fileExists(atPath: retired.path))
        try auditText.write(to: audit, atomically: true, encoding: .utf8)
        _ = await workspace.refresh(force: true)
        let applied = await workspace.applyWorkbookReview(review.id)
        precondition(applied && workspace.project?.workbookReview == nil && workspace.project?.workbookApplication == nil)
        precondition((try? String(contentsOf: product, encoding: .utf8))?.contains("Previously verified plan") == true)
        precondition(!FileManager.default.fileExists(atPath: retired.path) && FileManager.default.fileExists(atPath: index.path))
        precondition((try? String(contentsOf: audit, encoding: .utf8)) == auditText)
        precondition(workspace.project?.artifactChanges?.count == 3 && workspace.undoLabel == "Undo workbook optimisation")
        await workspace.revert()
        precondition((try? String(contentsOf: product, encoding: .utf8)) == productText)
        precondition((try? String(contentsOf: retired, encoding: .utf8)) == retiredText)
        precondition(!FileManager.default.fileExists(atPath: index.path) && workspace.undoCount == 0)
        print("Workspace reviewed unindexed plans with exact pages, rejected unauthorised callbacks and stale review, applied and undid a consolidated workbook")

        let accepted = await workspace.build(runImprovements: false)
        precondition(accepted)
        try await until("workbook development coverage") { !workspace.busy && workspace.project?.workbookCoverage?.terminal == "completed" }
        let coverage = workspace.project!.workbookCoverage!
        precondition(coverage.entries.count == 3 && coverage.reportedCount == 3 && coverage.outstandingCount == 2)
        precondition(coverage.entries.first { $0.path == ".blueprint/audits/external.md" }?.status == .remaining)
        precondition(workspace.project?.taskOutcome == .incomplete && workspace.project?.developmentTaskRun?.outcome == .complete,
                     "A complete claim cannot override outstanding workbook coverage")
        let generated = try String(contentsOf: portableStatus, encoding: .utf8)
        precondition(WorkbookStatusDocument.isManaged(generated) && generated.contains("audits/external.md") && generated.contains("Work remains"))
        precondition(workspace.workbookStatusCurrent)
        let followUp = coverage.entries.first { $0.path == ".blueprint/audits/external.md" }!
        let otherFollowUp = coverage.entries.first { $0.path == ".blueprint/product.md" }!
        precondition(workspace.workbookFollowUpState(followUp) == nil)
        let firstReview = workspace.reviewWorkbookFollowUp(followUp)!
        precondition(!firstReview.isRetry && workspace.project?.developmentQueue?.isEmpty != false)
        let queuedFollowUp = await workspace.queueWorkbookFollowUp(firstReview)
        precondition(queuedFollowUp && workspace.project?.developmentQueuePaused == true)
        let approvedFollowUp = workspace.project!.developmentQueue!.first!
        precondition(approvedFollowUp.originalRequest == followUp.followUpRequest && approvedFollowUp.brief == firstReview.brief)
        precondition(workspace.workbookFollowUpState(followUp) == "In development queue")
        let duplicateFollowUp = await workspace.queueWorkbookFollowUp(firstReview)
        precondition(!duplicateFollowUp && workspace.project?.developmentQueue?.count == 1)
        precondition(workspace.composer == "Unsent creative draft" && !workspace.building)
        workspace.removeQueuedTask(approvedFollowUp.id)
        precondition(workspace.workbookFollowUpState(followUp) == nil)
        let statusIndex = workspace.projects.firstIndex { $0.id == workspace.selected }!
        let statusArtifact = workspace.artifacts.first { $0.path == WorkbookStatusDocument.path }!
        workspace.projects[statusIndex].specificationDraft = SpecificationDraft(original: statusArtifact, text: generated + "\nUnsaved fixture edit")
        workspace.projects[statusIndex].workbookStatusPendingTurnID = coverage.turnID
        workspace.persist()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let savedPending = ProjectStore.load(from: directory.appendingPathComponent("state")).first { $0.id == workspace.selected }
        precondition(savedPending?.workbookStatusPendingTurnID == coverage.turnID)
        precondition(!workspace.canSynchroniseWorkbookStatus)
        workspace.projects[statusIndex].specificationDraft = nil
        try FileManager.default.removeItem(at: portableStatus)
        _ = await workspace.refresh(force: true)
        try await until("durable pending coverage publication recovers") {
            workspace.project?.workbookStatusPendingTurnID == nil && workspace.workbookStatusCurrent && !workspace.busy
        }
        precondition((try? String(contentsOf: portableStatus, encoding: .utf8)) == generated)
        let statusHistoryCount = workspace.undoCount
        await workspace.synchroniseWorkbookStatus()
        precondition(workspace.undoCount == statusHistoryCount)
        try (generated + "\nUser edit").write(to: portableStatus, atomically: true, encoding: .utf8)
        workspace.projects[statusIndex].workbookStatusPendingTurnID = coverage.turnID
        await workspace.synchroniseWorkbookStatus()
        precondition((try? String(contentsOf: portableStatus, encoding: .utf8)) == generated + "\nUser edit")
        precondition(workspace.project?.workbookStatusPendingTurnID == coverage.turnID && !workspace.busy)
        try generated.write(to: portableStatus, atomically: true, encoding: .utf8)
        await workspace.synchroniseWorkbookStatus()
        precondition(workspace.project?.workbookStatusPendingTurnID == nil && workspace.workbookStatusCurrent)
        let priorCoverage = workspace.project?.workbookCoverage
        workspace.setAutomaticWorkbookReview(true)
        let scoped = await workspace.build(brief: "mock immediate build: finish scoped fixture", runImprovements: false)
        precondition(scoped)
        do {
            try await until("automatic post-build workbook review", timeout: 15) { !workspace.busy && workspace.project?.workbookReview != nil }
        } catch {
            let details = "Build: \(workspace.project?.buildStatus ?? "none"); outcome: \(String(describing: workspace.project?.taskOutcome)); busy: \(workspace.busy); can optimise: \(workspace.canOptimiseWorkbook); failed: \(workspace.error ?? "none"); review notice: \(workspace.workbookReviewNotice ?? "none"); report: \(workspace.project?.buildSummary ?? "none")"
            FileHandle.standardError.write(Data((details + "\n").utf8))
            throw error
        }
        precondition(workspace.project?.workbookCoverage == priorCoverage)
        precondition(FileManager.default.fileExists(atPath: retired.path) && workspace.composer == "Unsent creative draft")
        workspace.setAutomaticWorkbookReview(false)
        workspace.dismissWorkbookReview(workspace.project!.workbookReview!.id)
        print("Workspace recorded general-build coverage separately from a scoped task and ran an optional post-build review without writing files")

        let original = workspace.artifacts.first { $0.path == ".blueprint/retired.md" }!
        try FileManager.default.removeItem(at: retired)
        let recoveryID = UUID()
        let record = ArtifactChange(before: original, afterHash: "", removed: true, workbookBatchID: recoveryID)
        workspace.projects[0].workbookApplication = WorkbookApplication(id: recoveryID, changes: [record])
        let recovered = await workspace.recoverWorkbookApplication(recoveryID)
        precondition(recovered && workspace.project?.workbookApplication == nil && workspace.undoCount == statusHistoryCount + 1)
        precondition(!FileManager.default.fileExists(atPath: retired.path))
        await workspace.revert()
        precondition((try? String(contentsOf: retired, encoding: .utf8)) == retiredText && workspace.undoCount == statusHistoryCount)
        let syntheticHistory = (0..<25).map { offset in
            ArtifactChange(before: Artifact(path: ".blueprint/old.md", text: String(repeating: "Revision \(offset) ", count: 1000), hash: "before-\(offset)"), afterHash: "after-\(offset)")
        }
        workspace.projects[0].artifactChanges = syntheticHistory + (workspace.project?.artifactChanges ?? [])
        let historyPlan = workspace.artifactHistoryRetentionReview(keepLatest: statusHistoryCount)!
        precondition(historyPlan.removeIDs.count == 25 && historyPlan.payloadBytes > 0)
        let extra = ArtifactChange(before: original, afterHash: "extra")
        workspace.projects[0].artifactChanges?.append(extra)
        let staleHistoryAccepted = await workspace.applyArtifactHistoryRetention(historyPlan)
        precondition(!staleHistoryAccepted && workspace.undoCount == 26 + statusHistoryCount)
        workspace.projects[0].artifactChanges?.removeLast()
        let retained = await workspace.applyArtifactHistoryRetention(historyPlan)
        precondition(retained && workspace.undoCount == statusHistoryCount)
        precondition((try? String(contentsOf: portableStatus, encoding: .utf8)) == generated)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let saved = ProjectStore.load(from: directory.appendingPathComponent("state"))
        precondition(saved.first?.workbookCoverage == workspace.project?.workbookCoverage)
        print("Workspace recovered an interrupted removal into fingerprint-checked history and restored the original document")
        var shortcutCoverage = coverage
        shortcutCoverage.entries += (0..<22).map { index in
            let criteria = index == 0 ? (0..<20).map {
                WorkbookCoverage.Criterion(id: "FIX-\($0)", status: .remaining, evidence: "Pending fixture check")
            } : nil
            return WorkbookCoverage.Entry(path: ".blueprint/fixture-\(index).md", hash: "fixture",
                                          status: index < 11 ? .remaining : .verified, criteria: criteria)
        }
        var evidenceCoverage = shortcutCoverage
        evidenceCoverage.entries = (0..<25).map { index in
            let criteria = index == 0 ? (0..<20).map {
                WorkbookCoverage.Criterion(id: "MANUAL-\($0)", status: .remaining,
                                           evidence: "Manual check required: Operator must supply the native capture.")
            } : nil
            return .init(path: ".blueprint/evidence-\(index).md", hash: "fixture",
                         status: index < 13 ? .remaining : .verified,
                         detail: index < 10 ? "Manual check required: Operator must supply the native capture." : nil,
                         criteria: criteria)
        }
        var evidenceProject = workspace.projects[statusIndex]
        evidenceProject.developmentTaskRun = .init(brief: nil, referenceImages: [], includeRoutines: false,
                                                   turnID: evidenceCoverage.turnID, outcome: .incomplete)
        let evidenceOnly = Workspace.WorkbookFollowUpBreakdown(rows: workspace.workbookFollowUpRows(evidenceCoverage))
        precondition(evidenceCoverage.reportedCount == 25 && evidenceCoverage.outstandingCount == 13 &&
                     evidenceCoverage.outstandingCriterionCount == 20)
        precondition(evidenceOnly.label == "Documents · 0 actionable development · 10 manual evidence · 3 review or uncertain")
        precondition(evidenceOnly.prefersReview(project: evidenceProject, coverage: evidenceCoverage))

        evidenceCoverage.entries[0].detail = "Development needed: Repair the acceptance path. Manual check required: Operator must supply the native capture."
        let mixed = Workspace.WorkbookFollowUpBreakdown(rows: workspace.workbookFollowUpRows(evidenceCoverage))
        precondition(mixed.development == 1 && mixed.manual == 10 && mixed.review == 3)
        precondition(!mixed.prefersReview(project: evidenceProject, coverage: evidenceCoverage))
        evidenceCoverage.entries[0].detail = nil
        evidenceCoverage.entries[12].status = nil
        let partlyReported = Workspace.WorkbookFollowUpBreakdown(rows: workspace.workbookFollowUpRows(evidenceCoverage))
        precondition(partlyReported.review == 3 && evidenceCoverage.reportedCount == 24)
        precondition(partlyReported.prefersReview(project: evidenceProject, coverage: evidenceCoverage))

        var unreported = evidenceCoverage
        unreported.entries = unreported.entries.map { .init(path: $0.path, hash: $0.hash) }
        let missing = Workspace.WorkbookFollowUpBreakdown(rows: workspace.workbookFollowUpRows(unreported))
        precondition(missing.review == 25 && missing.development == 0)
        precondition(!missing.prefersReview(project: evidenceProject, coverage: unreported))
        var unattributed = evidenceCoverage
        unattributed.turnID = nil
        precondition(!partlyReported.prefersReview(project: evidenceProject, coverage: unattributed))
        unattributed.turnID = "older-report"
        precondition(!partlyReported.prefersReview(project: evidenceProject, coverage: unattributed))
        evidenceProject.developmentTaskRun = .init(brief: "Scoped fixture", referenceImages: [], includeRoutines: false,
                                                   turnID: evidenceCoverage.turnID, outcome: .incomplete)
        precondition(!partlyReported.prefersReview(project: evidenceProject, coverage: evidenceCoverage))
        precondition(evidenceProject.canRetryDevelopmentTask)
        print("Workbook review-first continuation verified for 25/25, 13 documents and 20 checks, mixed, missing and scoped outcomes")
        workspace.projects[statusIndex].workbookCoverage = shortcutCoverage
        let shortcutLabel = "Workbook · Last general build · 25/25 reported · 13 outstanding documents"
        precondition(shortcutCoverage.buildShortcutLabel == shortcutLabel && shortcutCoverage.outstandingCriterionCount == 20)
        precondition(workspace.workbookShortcutFollowUps(for: shortcutCoverage).isEmpty)
        let approvedHistoricalFollowUp = await workspace.queueWorkbookFollowUp(firstReview)
        precondition(approvedHistoricalFollowUp)
        precondition(workspace.workbookShortcutFollowUps(for: shortcutCoverage) == ["audits/external.md · In development queue"])
        workspace.runNextQueuedTask()
        try await until("blocked Workbook follow-up saved") { !workspace.busy && workspace.workbookFollowUpAttempts(followUp).count == 1 }
        precondition(workspace.project?.canRetryDevelopmentTask == false)
        let attempt = workspace.workbookFollowUpAttempts(followUp)[0]
        precondition(attempt.outcome == .blocked && attempt.report.contains("Automated inspector check passed"))
        precondition(attempt.report.contains("Spoken VoiceOver remains blocked") && attempt.report.contains("approved audible graphical session"))
        precondition(workspace.project?.workbookCoverage == shortcutCoverage)
        precondition(workspace.project?.workbookCoverage?.buildShortcutLabel == shortcutLabel)
        precondition(workspace.workbookShortcutFollowUps(for: shortcutCoverage) == ["audits/external.md · " + attempt.outcome.label])
        precondition(workspace.workbookFollowUpAttempts(otherFollowUp).isEmpty)
        precondition(workspace.project?.messages.contains {
            $0.developmentTurnID == attempt.id && $0.workbookFollowUpResult?.scope == firstReview.scope
        } == true)
        workspace.projects[statusIndex].workbookCoverage = coverage
        let queuedOther = await workspace.queueWorkbookFollowUp(workspace.reviewWorkbookFollowUp(otherFollowUp)!)
        precondition(queuedOther)
        workspace.runNextQueuedTask()
        try await until("second Workbook follow-up saved") { !workspace.busy && workspace.workbookFollowUpAttempts(otherFollowUp).first?.outcome == .complete }
        let unrelated = await workspace.build(brief: "mock immediate build: unrelated Workbook fixture", runImprovements: false)
        precondition(unrelated)
        try await until("unrelated run replaced latest Workbook task") { !workspace.busy && workspace.project?.taskOutcome == .complete }
        let state = directory.appendingPathComponent("state")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let savedProject = ProjectStore.load(from: state).first { $0.id == workspace.selected }!
        let reopenedState = directory.appendingPathComponent("reopened-workbook-state")
        try ProjectStore.save([savedProject], to: reopenedState)
        let reopenedSuite = "local.blueprint.workbook-reopen." + UUID().uuidString
        let reopenedPreferences = UserDefaults(suiteName: reopenedSuite)!
        defer { reopenedPreferences.removePersistentDomain(forName: reopenedSuite) }
        let reopenedRelay = Relay(helper: URL(fileURLWithPath: CommandLine.arguments[1]),
                                  codex: directory.appendingPathComponent("mock-codex").path, requestTimeout: .seconds(6))
        let reopened = Workspace(relay: reopenedRelay, storeLocation: reopenedState, preferences: reopenedPreferences)
        await reopened.connect()
        reopenedRelay.stop()
        precondition(reopened.workbookFollowUpAttempts(followUp).first?.report == attempt.report)
        precondition(reopened.workbookFollowUpAttempts(otherFollowUp).first?.label.hasPrefix("Follow-up completed") == true)
        precondition(reopened.project?.workbookCoverage == coverage)

        // An older exact approval footprint can identify a report. A matching path alone cannot.
        let savedMessage = savedProject.messages.firstIndex { $0.developmentTurnID == attempt.id }!
        workspace.projects[statusIndex].messages[savedMessage].workbookFollowUpResult = nil
        precondition(workspace.workbookFollowUpAttempts(followUp).first?.outcome == .blocked)
        workspace.projects[statusIndex].messages[savedMessage].text = savedProject.messages[savedMessage].developmentOutcome!
        precondition(workspace.workbookFollowUpAttempts(followUp).isEmpty)
        workspace.projects[statusIndex] = savedProject
        workspace.projects[statusIndex].workbookCoverage?.turnID = "another-general-report"
        precondition(workspace.workbookFollowUpAttempts(followUp).isEmpty)
        precondition(workspace.workbookShortcutFollowUps(for: coverage).isEmpty)
        precondition(workspace.workbookShortcutFollowUps(for: workspace.project!.workbookCoverage!).isEmpty)
        workspace.projects[statusIndex] = savedProject

        let waiting = QueuedDevelopmentTask(brief: "mock immediate build: already waiting", originalRequest: "Already waiting",
            images: [], includeRoutines: false, workItemID: nil, revision: workspace.revision, referenceHashes: [:], approvedRoutines: [])
        let second = QueuedDevelopmentTask(brief: "mock immediate build: second waiting", originalRequest: "Second waiting",
            images: [], includeRoutines: false, workItemID: nil, revision: workspace.revision, referenceHashes: [:], approvedRoutines: [])
        let manual = WorkbookCoverage.Entry(path: ".blueprint/manual.md", hash: "manual", status: .remaining,
            detail: "Spoken VoiceOver remains open.")
        var actionable = followUp
        actionable.detail = "Development needed: Repair focus return."
        var reviewCoverage = coverage
        reviewCoverage.entries = [manual] + coverage.entries.map { $0.id == actionable.id ? actionable : $0 }
        workspace.projects[statusIndex].workbookCoverage = reviewCoverage
        workspace.projects[statusIndex].developmentQueue = [waiting, second]
        let rows = workspace.workbookFollowUpRows(reviewCoverage)
        precondition(rows.first?.entry == actionable && rows.first?.attempts.first?.id == attempt.id)
        precondition(rows.first?.prerequisites.labels.first == "Development needed: Repair focus return.")
        precondition(rows.first?.prerequisites.manual.count == 1)
        let manualRow = rows.first { $0.entry == manual }!
        precondition(manualRow.prerequisites.labels.first?.hasPrefix("Manual check required:") == true)
        precondition(manualRow.prerequisites.reviewAction == nil && workspace.reviewWorkbookFollowUp(manual) == nil)
        precondition(workspace.project?.developmentQueue == [waiting, second])
        workspace.persist()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let reloadedCoverage = ProjectStore.load(from: state).first { $0.id == workspace.selected }?.workbookCoverage
        precondition(reloadedCoverage == reviewCoverage && reloadedCoverage?.entries.first?.needsFollowUp == true)
        let retry = workspace.reviewWorkbookFollowUp(actionable)!
        precondition(retry.isRetry && retry.brief.contains("Automated inspector check passed"))
        precondition(retry.brief.contains("approved audible graphical session") && retry.brief.contains("Spoken VoiceOver remains blocked"))
        // Discarding a preview does not call approval or change the queue.
        _ = workspace.reviewWorkbookFollowUp(actionable)
        precondition(workspace.project?.developmentQueue == [waiting, second])
        let stale = await workspace.queueWorkbookFollowUp(firstReview)
        precondition(!stale && workspace.project?.developmentQueue == [waiting, second])
        let retried = await workspace.queueWorkbookFollowUp(retry)
        let duplicateRetry = await workspace.queueWorkbookFollowUp(retry)
        precondition(retried && !duplicateRetry && workspace.project?.developmentQueue?.map(\.brief) == [waiting.brief, second.brief, retry.brief])
        workspace.runNextQueuedTask()
        try await until("first waiting task finished") { !workspace.busy && workspace.project?.developmentTaskRun?.queuedTaskID == waiting.id }
        precondition(workspace.project?.developmentQueue?.map(\.brief) == [second.brief, retry.brief])
        precondition(workspace.project?.developmentQueuePaused == true)
        workspace.runNextQueuedTask()
        try await until("second waiting task finished") { !workspace.busy && workspace.project?.developmentTaskRun?.queuedTaskID == second.id }
        workspace.runNextQueuedTask()
        try await until("second attempt saved separately") { !workspace.busy && workspace.workbookFollowUpAttempts(actionable).count == 2 }
        let attempts = workspace.workbookFollowUpAttempts(actionable)
        precondition(attempts[0].id != attempts[1].id && attempts[1].id == attempt.id)
        precondition(workspace.project?.developmentTaskRun?.brief == retry.brief)
        let submitted = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("turn-started.json"))) as! JSON
        precondition((submitted["text"] as? String)?.contains(retry.brief) == true)
        precondition(workspace.project?.workbookCoverage == reviewCoverage && workspace.project?.workbookStatusPendingTurnID == nil)
        workspace.projects[statusIndex].workbookCoverage = coverage
        print("Workbook kept blocked and completed reports through persistence; reviewed an attributed retry with unchanged coverage and queue order")
        let driftMarker = directory.appendingPathComponent("workbook-completion-drift")
        try Data().write(to: driftMarker)
        defer { try? FileManager.default.removeItem(at: driftMarker) }
        let driftAccepted = await workspace.build(runImprovements: false)
        precondition(driftAccepted)
        try await until("completion reconciles an added requirement") { !workspace.busy }
        let driftCoverage = workspace.project!.workbookCoverage!
        precondition(driftCoverage.entries.first(where: { $0.path == ".blueprint/completion-drift.md" })?.status == .remaining)
        precondition(driftCoverage.deliveryOutcome == .incomplete && workspace.project?.taskOutcome == .incomplete)
        let driftStatus = try String(contentsOf: portableStatus, encoding: .utf8)
        precondition(driftStatus.contains("completion-drift.md"))
        await workspace.reconcile()
        precondition(workspace.project?.workbookCoverage == driftCoverage)
        print("Workspace reconciled final workbook additions before recording delivery and preserved the result during history recovery")
    }
    #endif

    /// Recover a terminal turn whose narrative becomes available only on a later history read.
    @MainActor private static func verifyMissingDevelopmentReport(_ workspace: Workspace, directory: URL) async throws {
        let marker = directory.appendingPathComponent("stored-turn-state.json")
        precondition(workspace.project?.buildTurnID == "fixture-new-turn")
        precondition(workspace.project?.taskOutcome == .unconfirmed)
        precondition(workspace.project?.buildSummary == nil, "The new turn inherited the earlier summary")
        let missing = workspace.project?.messages.last
        precondition(missing?.developmentTurnID == "fixture-new-turn")
        precondition(missing?.text.contains("No agent completion report was recovered.") == true)
        precondition(missing?.text.contains("Requested scope: Recover the new request") == true)
        await workspace.reconcile()
        precondition(workspace.project?.messages.count == 2 && workspace.project?.messages.last?.id == missing?.id)

        let report = "Recovered the request.\nBlueprint task result: complete"
        let wrapper = #"./scripts/test.sh inspector; result=$?; exit "$result""#
        let expectedCommands = [
            "/bin/zsh -lc 'cd /tmp/project && ./scripts/test.sh workspace'",
            "./scripts/test.sh workspace || true", "python3 -I scripts/test-relay.py", "git diff --check",
            wrapper, wrapper, wrapper, wrapper,
        ]
        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-report-recovery", "turnId": "fixture-new-turn", "status": "completed", "items": [
            ["type": "commandExecution", "id": "fixture-recovered-command", "command": expectedCommands[0], "status": "completed", "exitCode": 0],
            ["type": "commandExecution", "id": "fixture-masked-command", "command": expectedCommands[1], "status": "completed", "exitCode": 0],
            ["type": "commandExecution", "id": "fixture-failed-command", "command": expectedCommands[2], "status": "completed", "exitCode": 2],
            ["type": "commandExecution", "id": "fixture-unknown-command", "command": expectedCommands[3], "status": "completed"],
            ["type": "commandExecution", "id": "fixture-wrapper-success", "command": wrapper, "status": "completed", "exitCode": 0],
            ["type": "commandExecution", "id": "fixture-wrapper-failure", "command": wrapper, "status": "completed", "exitCode": 1],
            ["type": "commandExecution", "id": "fixture-wrapper-unknown", "command": wrapper, "status": "completed"],
            ["type": "commandExecution", "id": "fixture-wrapper-incomplete", "command": wrapper, "status": "inProgress", "exitCode": 0],
            ["type": "agentMessage", "id": "fixture-recovered-report", "text": report]
        ]]).write(to: marker, options: .atomic)
        await workspace.reconcile()
        precondition(workspace.project?.taskOutcome == .complete && workspace.project?.buildSummary == report)
        let recovered = workspace.project?.messages.last
        precondition(recovered?.id == missing?.id && recovered?.text.contains("Recovered the request.") == true)
        precondition(recovered?.text.contains("Requested scope: Recover the new request") == true)
        precondition(workspace.project?.messages.first?.text.contains("An earlier turn reported success.") == true)

        await workspace.reconcile()
        let events = workspace.project?.events ?? []
        precondition(events.compactMap(BuildActivity.recordedCommand) == expectedCommands)
        var evidence = BuildRunEvidence()
        for (offset, event) in events.enumerated() {
            evidence.record(event, offset: offset)
        }
        precondition(evidence.recognizedChecks == 8 && evidence.completedChecks == 2 && evidence.failedSteps == 2)
        let wrapperRecords = events.filter { BuildActivity.recordedCommand(in: $0) == wrapper }
        precondition(wrapperRecords.map(BuildRunEvidence.isCompletedCheck) == [true, false, false, false])
        let progress = workspace.project?.messages.last?.developmentProgress?.observedWork
        precondition(progress?.recognizedChecks == 8 && progress?.confirmedChecks == 2)
        print("Workspace replayed verification commands once and confirmed only the attributable zero exit")

        try JSONSerialization.data(withJSONObject: ["threadId": "fixture-report-recovery", "turnId": "fixture-new-turn", "status": "completed"])
            .write(to: marker, options: .atomic)
        await workspace.reconcile()
        precondition(workspace.project?.messages.count == 2 && workspace.project?.messages.last?.text == recovered?.text)
        precondition(workspace.project?.taskOutcome == .complete && workspace.project?.buildSummary == report)
        precondition(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("turn-started.json").path))
        print("Workspace recovered a missing terminal report in place, preserved earlier history and submitted no turn")
    }

    /// Keep a silent final routine pass distinct from the preceding pass's reported result.
    @MainActor private static func verifyMissingRoutineReport(_ workspace: Workspace) async throws {
        let routine = ImprovementRoutine(name: "Missing routine report", prompt: "mock missing routine report", automatic: false, passes: 2)
        let messageCount = workspace.project?.messages.count ?? 0
        await workspace.runRoutine(routine)
        try await until("silent final routine pass finished") { !workspace.building && !workspace.startingBuild }
        let reports = Array((workspace.project?.messages ?? []).dropFirst(messageCount))
        precondition(reports.count == 2)
        precondition(reports.first?.text.contains("First routine pass reported success.") == true)
        precondition(reports.last?.text.contains("No agent completion report was recovered.") == true)
        precondition(workspace.project?.buildSummary == nil)
        print("Workspace kept the final silent routine pass separate from the prior reported result")
    }

    /// Verify that changing live labels reaches the header without invalidating Stop controls.
    @MainActor private static func verifyBuildStatusObservation(workspace: Workspace) {
        let priorActivity = workspace.currentActivity
        defer { workspace.currentActivity = priorActivity }
        workspace.currentActivity = "Working…"

        let labelChanged = Mutex(false)
        let controlsChanged = Mutex(false)
        withObservationTracking { _ = workspace.currentActivity } onChange: {
            labelChanged.withLock { $0 = true }
        }
        withObservationTracking { _ = workspace.buildStopStatus } onChange: {
            controlsChanged.withLock { $0 = true }
        }
        workspace.currentActivity = "Running tests"
        workspace.currentActivity = "Working…"
        precondition(labelChanged.withLock { $0 } && !controlsChanged.withLock { $0 })

        workspace.currentActivity = "Stopping…"
        precondition(workspace.buildStopStatus == .stopping && controlsChanged.withLock { $0 })
        workspace.currentActivity = "Could not stop. Retry Stop."
        precondition(workspace.buildStopStatus == .unconfirmed)
        workspace.currentActivity = "Stop requested. Waiting for Codex; retry Stop if needed."
        precondition(workspace.buildStopStatus == .unconfirmed)
        workspace.currentActivity = ""
        precondition(workspace.buildStopStatus == .available)
        print("Workspace live activity labels update independently of Stop controls, which react to stopping, retry, and reset")
    }

    /// Verify independent activity observation, live retention counts and persistence before the turn ends.
    @MainActor private static func verifyActivityCheckpoint(workspace: Workspace, directory: URL,
                                                           state: URL, store: ProjectStoreWriter) async throws {
        verifyBuildStatusObservation(workspace: workspace)
        let projectID = workspace.selected
        let emit = directory.appendingPathComponent("emit-approval")
        let started = await workspace.build(brief: "mock held development", runImprovements: false)
        precondition(started)
        try "checkpoint-first".write(to: emit, atomically: true, encoding: .utf8)
        try await until("first active checkpoint") {
            workspace.building && workspace.project?.events.contains(where: { $0.contains("verify fixture checkpoint-first") }) == true
        }

        precondition(workspace.currentActivity == "Working…")
        let briefStatusInvalidated = Mutex(false)
        let briefOutputInvalidated = Mutex(false)
        withObservationTracking { _ = workspace.currentActivity } onChange: {
            briefStatusInvalidated.withLock { $0 = true }
        }
        withObservationTracking { _ = workspace.hasCommandOutput } onChange: {
            briefOutputInvalidated.withLock { $0 = true }
        }
        try "status-burst".write(to: emit, atomically: true, encoding: .utf8)
        try await until("brief command saved") {
            workspace.activityProject?.recordedBuildItems?.contains(where: { $0.hasSuffix("status-burst") }) == true
        }
        precondition(!briefStatusInvalidated.withLock { $0 }, "A command that starts and completes in one preview interval must not redraw the live status")
        precondition(!briefOutputInvalidated.withLock { $0 }, "Completed output must not briefly open the live output section")
        precondition(workspace.activityProject?.events.contains(where: { $0.contains("Fixture command output.") }) == true,
                     "Completed command output must remain available in saved activity")

        let progressID = workspace.developmentProgressID
        let progressInvalidated = Mutex(false)
        let scrollTargetInvalidated = Mutex(false)
        withObservationTracking { _ = workspace.developmentProgress } onChange: {
            progressInvalidated.withLock { $0 = true }
        }
        withObservationTracking { _ = workspace.developmentProgressID } onChange: {
            scrollTargetInvalidated.withLock { $0 = true }
        }
        try "update-progress".write(to: emit, atomically: true, encoding: .utf8)
        try await until("live progress update") { workspace.developmentProgress.steps.count == 1 }
        precondition(progressInvalidated.withLock { $0 }, "The card must receive live progress")
        precondition(workspace.developmentProgress.id == progressID)
        precondition(!scrollTargetInvalidated.withLock { $0 }, "Progress text must preserve the conversation's scroll target")

        let milestone = "Fixture milestone [redacted]"
        let event = "Fixture milestone\n[redacted]"
        try "milestone-first".write(to: emit, atomically: true, encoding: .utf8)
        try await until("first milestone checkpoint") {
            workspace.activityProject?.events.contains(event) == true
        }
        precondition(workspace.latestDevelopmentUpdate == milestone)
        precondition(workspace.developmentProgress.updates.last == event)
        let milestoneInvalidated = Mutex(false)
        withObservationTracking {
            _ = workspace.latestDevelopmentUpdate
            _ = workspace.developmentProgress
        } onChange: {
            milestoneInvalidated.withLock { $0 = true }
        }
        try "milestone-repeat".write(to: emit, atomically: true, encoding: .utf8)
        try await until("repeated milestone checkpoint") {
            workspace.activityProject?.events.filter { $0 == event }.count == 2
        }
        precondition(!milestoneInvalidated.withLock { $0 }, "Repeating a milestone must preserve the live preview and progress card")

        try "progress-change".write(to: emit, atomically: true, encoding: .utf8)
        try await until("live recorded work shows changed files") {
            workspace.developmentProgress.observedWork?.recentPaths.contains(".blueprint/index.md") == true &&
            workspace.activityProject?.recordedBuildItems?.contains(where: { $0.hasSuffix("progress-change") }) == true
        }
        precondition(workspace.building && workspace.developmentProgressID == progressID)

        let projectInvalidated = Mutex(false)
        let activityInvalidated = Mutex(false)
        let storageInvalidated = Mutex(false)
        withObservationTracking { _ = workspace.project } onChange: {
            projectInvalidated.withLock { $0 = true }
        }
        withObservationTracking { _ = workspace.activityProject } onChange: {
            activityInvalidated.withLock { $0 = true }
        }
        withObservationTracking { _ = workspace.activityRecordCounts } onChange: {
            storageInvalidated.withLock { $0 = true }
        }
        var checkpointProjects: [UUID] = []
        let checkpoints = workspace.activityCheckpoints.sink { id in
            precondition(workspace.project?.events.contains(where: {
                $0.contains("verify fixture checkpoint-second")
            }) == true, "Refresh must be signaled after the recorded activity is readable")
            checkpointProjects.append(id)
        }
        var publishedActivity = false
        let saved = workspace.projectSnapshots.dropFirst().sink { projects in
            publishedActivity = projects.first(where: { $0.id == projectID })?.events.contains(where: {
                $0.contains("verify fixture checkpoint-second")
            }) == true
        }
        try "checkpoint-second".write(to: emit, atomically: true, encoding: .utf8)
        try await until("second active checkpoint") {
            workspace.building && workspace.activityProject?.events.contains(where: { $0.contains("verify fixture checkpoint-second") }) == true
        }
        precondition(!projectInvalidated.withLock { $0 }, "Recording another command invalidated general project readers")
        precondition(activityInvalidated.withLock { $0 } && storageInvalidated.withLock { $0 } && publishedActivity)
        precondition(checkpointProjects == projectID.map { [$0] } ?? [], "Build must receive one refresh signal for the checkpoint")
        checkpoints.cancel()
        precondition(workspace.activityRecordCounts == workspace.projects.map { $0.events.count })
        saved.cancel()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        let history = ProjectStore.load(from: state).first(where: { $0.id == projectID })?.events
        precondition(history?.contains(where: { $0.contains("verify fixture checkpoint-second") }) == true)
        precondition(history?.contains(where: { $0.hasSuffix("\nFixture command output.\n[redacted]") }) == true,
                     "The checkpoint must retain safe streamed text and mark the masked credential")
        precondition(history?.contains(where: { $0.contains("synthetic-disposable-output") }) == false,
                     "Saved output must mask synthetic credentials split between deltas")
        let confirmedBeforeCheck = workspace.developmentProgress.observedWork?.confirmedChecks ?? 0
        let recognizedBeforeCheck = workspace.developmentProgress.observedWork?.recognizedChecks ?? 0
        try "status-long".write(to: emit, atomically: true, encoding: .utf8)
        try await until("longer command shows live status and output") {
            workspace.currentActivity == "Running tests" && workspace.hasCommandOutput
                && workspace.commandOutput == "Fixture command output."
        }
        try "status-long-complete".write(to: emit, atomically: true, encoding: .utf8)
        try await until("completed command replaces the preview with its final saved output") {
            !workspace.hasCommandOutput && workspace.developmentProgress.observedWork?.recognizedChecks == recognizedBeforeCheck + 3
                && workspace.activityProject?.events.contains(where: {
                $0.hasSuffix("\nFinal fixture command output.")
            }) == true
        }
        precondition(workspace.developmentProgress.observedWork?.confirmedChecks == confirmedBeforeCheck + 1)
        let wrapper = #"./scripts/test.sh inspector; result=$?; exit "$result""#
        let wrapperRecords = workspace.activityProject?.events.filter { BuildActivity.recordedCommand(in: $0) == wrapper }
        precondition(wrapperRecords?.map(BuildRunEvidence.isCompletedCheck) == [true, false, false])
        try "status-approval".write(to: emit, atomically: true, encoding: .utf8)
        try await until("approval takes precedence over queued command status") { workspace.approval != nil }
        precondition(workspace.currentActivity == "Waiting for your input")
        try await Task.sleep(for: .milliseconds(180))
        precondition(workspace.currentActivity == "Waiting for your input")
        await workspace.answerApproval(false, requestID: workspace.approval!.id)
        await workspace.interrupt(plan: false)
        try await until("active checkpoint build stopped") { !workspace.building }
        precondition(projectInvalidated.withLock { $0 }, "The turn ending must still notify general project readers")
        precondition(scrollTargetInvalidated.withLock { $0 }, "Resetting progress must refresh the conversation's scroll target")
        precondition(workspace.developmentProgressID != progressID && workspace.developmentProgressID == workspace.developmentProgress.id)
        print("Workspace coalesced brief status and output without dropping the saved command or delaying approval")
        print("Workspace progress updates notified the card and preserved its scroll target until reset")
        print("Workspace recorded both redacted milestones without republishing an unchanged progress preview")
        print("Workspace activity-only checkpoints refreshed Build and Storage and persisted without invalidating the conversation")
    }

    /// Dispose of managed folders for these uniquely identified mock projects, including failed runs.
    private static func removeFixtureScratch(_ projects: [Project]) {
        let prefixes = projects.map { "blueprint-scratch-\($0.id.uuidString)-" }
        let folders = (try? FileManager.default.contentsOfDirectory(at: TemporaryStorage.root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where prefixes.contains(where: { folder.lastPathComponent.hasPrefix($0) }) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private static let scopedDevelopmentDraft = "  mock early build: exact scoped instruction.\nKeep the surrounding whitespace.  "

    /// Verify routine opt-in, fresh retry, exact brief preservation and completion evidence.
    @MainActor private static func verifyTaskDelivery(workspace: Workspace, directory: URL) async throws {
        let scopedDraft = scopedDevelopmentDraft
        let automaticFixture = ImprovementRoutine(name: "Fixture automatic followup", prompt: "mock immediate build", automatic: true, passes: 1)
        precondition(workspace.saveRoutines([automaticFixture]))
        let skippedOffset = activityEnd(workspace.project)
        workspace.developmentModel = "fixture-model"
        workspace.developmentReasoning = "low"
        workspace.composer = scopedDraft
        let acceptedTaskOnly = await workspace.sendDevelopmentDraft(runImprovements: false)
        precondition(acceptedTaskOnly)
        try await until("explicit development task without automatic routines") { !workspace.building && !workspace.startingBuild }
        let skippedEvents = activity(workspace.project, since: skippedOffset)
        precondition(skippedEvents.contains("Automatic improvement routines skipped for this request"))
        precondition(!skippedEvents.contains(where: { $0.hasPrefix("Improvement started") }))
        let skippedPrompt = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(skippedPrompt.contains("will not schedule automatic follow-up improvement routines"))
        let threadConfig = try json(directory.appendingPathComponent("development-thread-params.json"))
        precondition(threadConfig["model"] as? String == "fixture-model")
        precondition((threadConfig["config"] as? JSON)?["model_auto_compact_token_limit"] as? Int == 96000)
        precondition((threadConfig["config"] as? JSON)?["tool_output_token_limit"] as? Int == 4000)
        let startedParameters = try json(directory.appendingPathComponent("turn-started.json"))
        precondition(startedParameters["effort"] as? String == "low")
        precondition(workspace.project?.developmentTokenUsage?.uncachedInput == 2000)
        workspace.developmentModel = ""
        workspace.developmentReasoning = ""
        precondition(workspace.project?.routines == [automaticFixture] && workspace.composer.isEmpty)
        let includedOffset = activityEnd(workspace.project)
        workspace.composer = scopedDraft
        let acceptedWithRoutines = await workspace.sendDevelopmentDraft(runImprovements: true)
        precondition(acceptedWithRoutines)
        try await until("explicit development task including automatic routines") { !workspace.building && !workspace.startingBuild }
        let includedEvents = activity(workspace.project, since: includedOffset)
        precondition(includedEvents.filter { $0.hasPrefix("Improvement started") }.count == 1)
        precondition(workspace.project?.routines == [automaticFixture] && workspace.composer.isEmpty)

        // A successful transport turn must not imply successful delivery of its request.
        let unfinishedScope = "mock task delivery\n" + String(repeating: "Original requirement preserved. ", count: 100)
        let unfinishedOffset = activityEnd(workspace.project)
        let precedingThread = workspace.project?.buildThread
        let acceptedUnfinished = await workspace.build(brief: unfinishedScope, runImprovements: true)
        precondition(acceptedUnfinished)
        try await until("unfinished task pauses improvement sequence") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.taskOutcome == .incomplete && workspace.project?.buildStatus == "Paused")
        precondition(workspace.project?.developmentDisplayStatus == "Task incomplete")
        precondition(workspace.project?.developmentTaskRun?.endedWithoutObservedWork == true)
        precondition(workspace.project?.messages.last?.text.contains("No successful work activity was recorded") == true)
        precondition(workspace.project?.developmentTaskRun?.brief == unfinishedScope)
        precondition(workspace.project?.buildThread != precedingThread)
        precondition(workspace.project?.buildSummary?.contains("still needs implementation") == true)
        precondition(workspace.project?.events.contains(where: { $0.contains("::browser-complete") }) == false)
        let unfinishedEvents = activity(workspace.project, since: unfinishedOffset)
        precondition(!unfinishedEvents.contains(where: { $0.hasPrefix("Improvement started") }))
        precondition(unfinishedEvents.contains("Automatic improvement routines paused · Task incomplete"))
        precondition(workspace.project?.messages.last?.text.contains("turn completed · Task incomplete") == true)
        await workspace.reconcile()
        precondition(workspace.project?.taskOutcome == .incomplete && workspace.project?.buildStatus == "Paused")
        precondition(workspace.project?.developmentTaskRun?.approvedRoutines == [automaticFixture])
        let replacementRoutine = ImprovementRoutine(name: "Changed routine setting", prompt: "mock immediate build", automatic: true, passes: 2)
        precondition(workspace.saveRoutines([replacementRoutine]))
        let retryOffset = activityEnd(workspace.project)
        let unfinishedThread = workspace.project?.buildThread
        let finishDelivery = directory.appendingPathComponent("finish-task-delivery")
        try Data().write(to: finishDelivery)
        let retriedDelivery = await workspace.retryDevelopmentTask()
        precondition(retriedDelivery)
        try await until("explicit retry and authorized routines finished") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.taskOutcome == .complete && workspace.project?.buildStatus == "Completed")
        precondition(workspace.project?.developmentTaskRun?.brief == unfinishedScope)
        precondition(workspace.project?.buildThread != unfinishedThread)
        precondition(workspace.project?.events.contains("Fresh development session · reasoning: medium") == true)
        precondition(workspace.project?.developmentTaskRun?.turnID != workspace.project?.buildTurnID)
        precondition(workspace.project?.developmentTaskRun?.approvedRoutines == [automaticFixture])
        precondition(workspace.project?.routines == [replacementRoutine])
        let retryEvents = activity(workspace.project, since: retryOffset)
        precondition(retryEvents.filter { $0.hasPrefix("Improvement started · ") }.count == 1)
        precondition(retryEvents.contains { $0.contains("Improvement started · Fixture automatic followup") })
        precondition(workspace.saveRoutines([automaticFixture]))
        try FileManager.default.removeItem(at: finishDelivery)
        let noReport = await workspace.build(brief: "mock task unconfirmed", runImprovements: false)
        precondition(noReport)
        try await until("server completed without delivery declaration") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.buildStatus == "Completed" && workspace.project?.taskOutcome == .unconfirmed)
        precondition(workspace.project?.developmentDisplayStatus == "Task outcome unconfirmed")
        await workspace.reconcile()
        precondition(workspace.project?.taskOutcome == .unconfirmed)
        let unsupportedClaim = await workspace.build(brief: "mock task unsupported claim", runImprovements: true)
        precondition(unsupportedClaim)
        try await until("unsupported complete declaration requires review") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.developmentTaskRun?.outcome == .complete && workspace.project?.taskOutcome == .unconfirmed)
        precondition(workspace.project?.buildStatus == "Paused" && workspace.project?.developmentTaskRun?.observedWork != true)
        precondition(workspace.project?.messages.last?.text.contains("no successful work activity") == true)
        let blockedOutcome = await workspace.build(brief: "mock task actionable blocker", runImprovements: false)
        precondition(blockedOutcome)
        try await until("actionable blocker preserved") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.taskOutcome == .blocked)
        precondition(workspace.project?.developmentTaskRun?.endedWithoutObservedWork == false)
        let readOnlyDiagnosis = await workspace.build(brief: "mock task read-only diagnosis", runImprovements: false)
        precondition(readOnlyDiagnosis)
        try await until("read-only diagnosis completed with observed inspection") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.taskOutcome == .complete && workspace.project?.developmentTaskRun?.observedWork == true)
        let progressMessage = workspace.project?.messages.last
        let progress = progressMessage?.developmentProgress
        precondition(progress?.steps.map(\.title) == ["Inspect the fixture", "Explain the diagnosis"])
        precondition(progress?.steps.allSatisfy { $0.status == .completed } == true)
        precondition(progress?.updates.contains("Located the fixture context. I will verify the diagnosis.") == true)
        precondition(progress?.id == progressMessage?.id)
        await workspace.reconcile()
        precondition(workspace.project?.messages.last?.developmentProgress == progress)
        precondition(workspace.project?.taskOutcome == .complete)
        let unsupportedRoutine = ImprovementRoutine(name: "Unconfirmed followup", prompt: "mock unsupported progress", automatic: true, passes: 1)
        precondition(workspace.saveRoutines([unsupportedRoutine]))
        let unsupportedFollowup = await workspace.build(brief: "mock task read-only diagnosis", runImprovements: true)
        precondition(unsupportedFollowup)
        try await until("completed primary task preserves unconfirmed routine status") { !workspace.busy }
        precondition(workspace.project?.taskOutcome == .complete)
        precondition(workspace.project?.improvementSequenceStatus == "Paused")
        precondition(workspace.project?.buildEndReason?.contains("without confirmed work") == true)
        precondition(workspace.saveRoutines([automaticFixture]))
        try await verifyIncompleteSpecificationRoutines(workspace: workspace, directory: directory)
        try await verifyRetryAttachments(workspace: workspace, directory: directory)
        print("Workspace separated task delivery from terminal status, paused routines, preserved full retry scope and recovered outcomes")
    }

    /// Confirm that incremental general builds run approved improvements while genuine delivery failures pause.
    @MainActor private static func verifyIncompleteSpecificationRoutines(workspace: Workspace, directory: URL) async throws {
        let workbook = URL(fileURLWithPath: workspace.project!.root).appendingPathComponent(".blueprint")
        try FileManager.default.createDirectory(at: workbook, withIntermediateDirectories: true)
        let specification = workbook.appendingPathComponent("routine-progression-fixture.md")
        try "# Improve the fixture incrementally".write(to: specification, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: specification) }
        let refreshed = await workspace.refresh(force: true)
        precondition(refreshed)
        let partial = directory.appendingPathComponent("partial-specification-build")
        let initial = activityEnd(workspace.project)
        try "incomplete".write(to: partial, atomically: true, encoding: .utf8)
        let accepted = await workspace.requestSpecificationBuild()
        precondition(accepted)
        try await until("verified incremental specification runs automatic improvements") { !workspace.busy }
        precondition(workspace.project?.taskOutcome == .incomplete && workspace.project?.buildStatus == "Completed")
        precondition(workspace.project?.developmentTaskRun?.observedWork == true)
        precondition(workspace.project?.improvementSequenceStatus == "Completed")
        precondition(workspace.project?.developmentDisplayStatus == "Work remaining")
        precondition(workspace.project?.hasSpecificationWorkRemaining == true && workspace.project?.canRetryDevelopmentTask == false)
        precondition(workspace.project?.developmentTaskRun?.turnID != workspace.project?.buildTurnID)
        let events = activity(workspace.project, since: initial)
        precondition(events.contains("Automatic improvement routines continuing · specification work remains"))
        precondition(events.filter { $0.hasPrefix("Improvement started · ") }.count == 1)
        precondition(workspace.project?.messages.contains { $0.developmentTurnID == workspace.project?.developmentTaskRun?.turnID && $0.developmentOutcome?.contains("Task incomplete") == true } == true)
        let routinePrompt = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(routinePrompt.contains("primary specification turn reported remaining work"))
        precondition(routinePrompt.contains("If an evidence-based retry still fails, record the precise verification blocker and continue independent in-scope work."))
        await workspace.reconcile()
        precondition(workspace.project?.taskOutcome == .incomplete && workspace.project?.improvementSequenceStatus == "Completed")
        precondition(workspace.handoff.contains("Continue the outstanding authorized work from the current workspace."))
        precondition(workspace.handoff.contains("A verified specification slice was delivered; further requirements remain."))

        for (mode, expected) in [("no-work", DevelopmentTaskOutcome.incomplete), ("blocked", .blocked), ("unconfirmed", .unconfirmed)] {
            let offset = activityEnd(workspace.project)
            try mode.write(to: partial, atomically: true, encoding: .utf8)
            let started = await workspace.requestSpecificationBuild()
            precondition(started)
            try await until("general specification pauses for \(mode)") { !workspace.busy }
            precondition(workspace.project?.taskOutcome == expected && workspace.project?.buildStatus == "Paused")
            precondition(!activity(workspace.project, since: offset).contains { $0.hasPrefix("Improvement started · ") })
            if mode == "no-work" {
                let submitted = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
                precondition(submitted.contains("Continue the outstanding authorized work from the current workspace."))
                precondition(submitted.contains("A verified specification slice was delivered; further requirements remain."))
            }
        }

        let scopedMarker = directory.appendingPathComponent("partial-task-delivery")
        try Data().write(to: scopedMarker)
        let scopedOffset = activityEnd(workspace.project)
        let scoped = await workspace.build(brief: "mock task delivery: scoped incomplete with evidence", runImprovements: true)
        precondition(scoped)
        try await until("incomplete scoped request still pauses routines") { !workspace.busy }
        try FileManager.default.removeItem(at: scopedMarker)
        precondition(workspace.project?.taskOutcome == .incomplete && workspace.project?.buildStatus == "Paused")
        precondition(workspace.project?.developmentTaskRun?.observedWork == true)
        precondition(workspace.project?.developmentDisplayStatus == "Work remaining" && workspace.project?.canRetryDevelopmentTask == true)
        precondition(!activity(workspace.project, since: scopedOffset).contains { $0.hasPrefix("Improvement started · ") })
        let recordedPartialWork = workspace.project?.messages.last?.developmentProgress?.observedWork
        precondition(recordedPartialWork?.recentPaths == ["fixture.txt"] && recordedPartialWork?.changeEvents == 1)
        precondition(recordedPartialWork?.recognizedChecks == 1 && recordedPartialWork?.confirmedChecks == 1)
        await workspace.reconcile()
        precondition(workspace.project?.messages.last?.developmentProgress?.observedWork == recordedPartialWork,
                     "Recovering an incomplete turn must keep its actual changes and checks without counting them twice")
        if let projectIndex = workspace.projects.firstIndex(where: { $0.id == workspace.selected }) {
            workspace.projects[projectIndex].recordedBuildItems = nil
            await workspace.reconcile()
            precondition(workspace.project?.messages.last?.developmentProgress?.observedWork == recordedPartialWork,
                         "A legacy saved summary without recorded identities must be rebuilt from the turn, not added twice")
        }

        let release = directory.appendingPathComponent("release-held-queue-build")
        try? FileManager.default.removeItem(at: release)
        let held = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(held)
        let first = await workspace.requestSpecificationBuild()
        let second = await workspace.requestSpecificationBuild()
        precondition(first && second && workspace.project?.developmentQueue?.count == 2)
        let finalID = workspace.project?.developmentQueue?.last?.id
        let queueOffset = activityEnd(workspace.project)
        try "incomplete".write(to: partial, atomically: true, encoding: .utf8)
        let complete = directory.appendingPathComponent("complete-specification-build")
        try Data().write(to: complete)
        defer { try? FileManager.default.removeItem(at: complete) }
        try Data().write(to: release)
        try await until("partial general build and routines release the next specification build", timeout: 20) {
            !workspace.busy && !workspace.hasWaitingDevelopmentTasks
        }
        precondition(workspace.project?.developmentTaskRun?.queuedTaskID == finalID)
        precondition(workspace.project?.taskOutcome == .complete && workspace.project?.developmentQueuePaused == nil)
        precondition(activity(workspace.project, since: queueOffset).filter { $0.hasPrefix("Improvement started · ") }.count == 2)
        print("Workspace continued approved automatic routines and queued general builds after an evidenced incomplete specification turn")
    }

    /// Verify retry uses approved bytes and only an explicit review can replace that approval.
    @MainActor private static func verifyRetryAttachments(workspace: Workspace, directory: URL) async throws {
        let assets = URL(fileURLWithPath: workspace.project!.root).appendingPathComponent(".blueprint/assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let reference = assets.appendingPathComponent("retry-reference-fixture.png")
        defer { try? FileManager.default.removeItem(at: reference) }
        let original = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNQCbkGAAHuAU9rNolZAAAAAElFTkSuQmCC")!
        let replacement = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
        try original.write(to: reference)
        let accepted = await workspace.build(brief: "mock task delivery", runImprovements: false,
                                             referenceImages: [reference], shortTitle: "Fixture task",
                                             originalRequest: "Original fixture request")
        precondition(accepted)
        try await until("attachment task requests retry") { !workspace.building && workspace.project?.taskOutcome == .incomplete }
        let unchanged = await workspace.retryDevelopmentTask()
        precondition(unchanged)
        try await until("unchanged attachment retries") { !workspace.building && workspace.project?.taskOutcome == .incomplete }
        let savedTask = try JSONDecoder().decode(DevelopmentTaskRun.self, from: JSONEncoder().encode(workspace.project!.developmentTaskRun!))
        precondition(savedTask.referenceHashes?[reference.path] != nil)

        let turnCount = directory.appendingPathComponent("turn-request-count")
        let before = try Data(contentsOf: turnCount)
        let writer = directory.appendingPathComponent("development-thread-params.json")
        try FileManager.default.removeItem(at: writer)

        /// Check both writer creation and turn submission after a refused or canceled retry.
        func expectNoWriter() throws {
            let after = try Data(contentsOf: turnCount)
            precondition(before == after && !FileManager.default.fileExists(atPath: writer.path))
            precondition(workspace.project?.developmentTaskRun?.referenceHashes == savedTask.referenceHashes)
        }

        try replacement.write(to: reference, options: .atomic)
        let changed = await workspace.retryDevelopmentTask()
        precondition(!changed, "A changed attachment was accepted for retry")
        let changedReview = workspace.retryReferenceReview!
        precondition(changedReview.references.first?.issue == "Changed since approval")
        precondition(changedReview.references.first?.preview != nil)
        workspace.cancelRetryReferenceReview()
        let canceled = await workspace.retryDevelopmentTask(approvingReview: changedReview.id)
        precondition(!canceled && workspace.retryReferenceReview == nil)
        try expectNoWriter()

        try FileManager.default.removeItem(at: reference)
        let missing = await workspace.retryDevelopmentTask()
        precondition(!missing && workspace.retryReferenceReview?.hashes == nil)
        let unavailableReview = workspace.retryReferenceReview!
        precondition(unavailableReview.references.first?.issue == "Missing or unreadable")
        let unavailable = await workspace.retryDevelopmentTask(approvingReview: unavailableReview.id)
        precondition(!unavailable)
        try expectNoWriter()
        workspace.cancelRetryReferenceReview()

        try original.write(to: reference)
        let projectIndex = workspace.projects.firstIndex { $0.id == workspace.selected }!
        workspace.projects[projectIndex].developmentTaskRun?.referenceHashes = nil
        let legacy = await workspace.retryDevelopmentTask()
        precondition(!legacy && workspace.retryReferenceReview?.references.first?.issue == "Previous approval unavailable")
        precondition(!FileManager.default.fileExists(atPath: writer.path))
        let legacyTurnCount = try Data(contentsOf: turnCount)
        precondition(legacyTurnCount == before)
        let legacyReview = workspace.retryReferenceReview!
        try replacement.write(to: reference, options: .atomic)
        let stale = await workspace.retryDevelopmentTask(approvingReview: legacyReview.id)
        precondition(!stale)
        let refreshedReview = workspace.retryReferenceReview!
        precondition(refreshedReview.id != legacyReview.id && refreshedReview.hashes != legacyReview.hashes)
        precondition(!FileManager.default.fileExists(atPath: writer.path))
        let staleTurnCount = try Data(contentsOf: turnCount)
        precondition(staleTurnCount == before)
        workspace.cancelRetryReferenceReview()

        workspace.projects[projectIndex].developmentTaskRun = savedTask
        let savedThread = workspace.project?.buildThread
        let savedTurn = workspace.project?.buildTurnID
        let savedSummary = workspace.project?.buildSummary
        precondition(savedThread != nil && savedTurn != nil && savedSummary != nil)
        let needsReview = await workspace.retryDevelopmentTask()
        precondition(!needsReview)
        let review = workspace.retryReferenceReview!
        precondition(review.references.first?.issue == "Changed since approval")
        try expectNoWriter()
        let capturedThread = directory.appendingPathComponent("captured-development-thread")
        let releaseThread = directory.appendingPathComponent("release-development-thread")
        try Data().write(to: directory.appendingPathComponent("hold-development-thread"))
        let retry = Task { await workspace.retryDevelopmentTask(approvingReview: review.id) }
        try await until("reviewed retry opened its writer") { FileManager.default.fileExists(atPath: capturedThread.path) }
        try FileManager.default.removeItem(at: reference)
        try Data().write(to: releaseThread)
        let sent = await retry.value
        precondition(!sent && workspace.project?.buildSubmissionPending != true)
        precondition(workspace.project?.developmentTaskRun?.turnID == savedTask.turnID)
        precondition(workspace.project?.developmentTaskRun?.referenceHashes == savedTask.referenceHashes)
        precondition(workspace.project?.buildThread == savedThread && workspace.project?.buildTurnID == savedTurn)
        precondition(workspace.project?.buildSummary == savedSummary)
        let missingAfterReview = workspace.retryReferenceReview!
        precondition(missingAfterReview.id != review.id && missingAfterReview.hashes == nil)
        let afterWriterSetup = try Data(contentsOf: turnCount)
        precondition(afterWriterSetup == before)
        await workspace.reconcile()
        precondition(workspace.project?.buildThread == savedThread && workspace.project?.buildTurnID == savedTurn)
        precondition(workspace.project?.taskOutcome == .incomplete && workspace.project?.buildSummary == savedSummary)
        try FileManager.default.removeItem(at: capturedThread)
        try FileManager.default.removeItem(at: releaseThread)

        try replacement.write(to: reference)
        let needsFreshReview = await workspace.retryDevelopmentTask()
        precondition(!needsFreshReview)
        let freshReview = workspace.retryReferenceReview!
        precondition(freshReview.id != review.id && freshReview.hashes == review.hashes)
        let reapproved = await workspace.retryDevelopmentTask(approvingReview: freshReview.id)
        precondition(reapproved && workspace.retryReferenceReview == nil)
        try await until("reviewed attachment retries") { !workspace.building && workspace.project?.taskOutcome == .incomplete }
        let newTask = workspace.project?.developmentTaskRun
        precondition(newTask?.referenceHashes == review.hashes && newTask?.referenceHashes != savedTask.referenceHashes)
        precondition(newTask?.brief == savedTask.brief && newTask?.shortTitle == savedTask.shortTitle &&
                     newTask?.originalRequest == savedTask.originalRequest && newTask?.approvedRoutines == savedTask.approvedRoutines)
        let submitted = try json(directory.appendingPathComponent("build-image-input.json"))
        precondition(submitted["urls"] as? [String] == ["data:image/png;base64," + replacement.base64EncodedString()])
        print("Workspace verified retry attachment review, cancellation, drift during writer setup and explicit reapproval")
    }

    /// Exercise failed, quiet and repeatedly authorized Computer Use calls through the real transport.
    @MainActor private static func testComputerInteractionRecovery(_ workspace: Workspace, directory: URL) async throws {
        let recoveryOffset = activityEnd(workspace.project)
        let computerRecovery = ImprovementRoutine(name: "Computer recovery", prompt: "mock computer interaction recovery", automatic: false, passes: 1)
        await workspace.runRoutine(computerRecovery)
        try await until("Computer Use failure froze the session counter") { workspace.stalledSessionElapsed != nil }
        let frozenElapsed = workspace.stalledSessionElapsed
        try await Task.sleep(for: .milliseconds(250))
        precondition(workspace.stalledSessionElapsed == frozenElapsed)
        try await until("Computer Use recovery resumed the same pass", timeout: 15) { !workspace.building && !workspace.startingBuild }
        let recoveryEvents = activity(workspace.project, since: recoveryOffset)
        precondition(recoveryEvents.filter { $0.hasPrefix("Improvement started") }.count == 2)
        precondition(recoveryEvents.contains(where: { $0.contains("retrying the same improvement pass once after confirmed termination") }))
        precondition(workspace.project?.improvementSequenceStatus == "Completed" && workspace.stalledSessionElapsed == nil)
        let recoveryPrompt = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(recoveryPrompt.contains("Recovery from the previous confirmed ended turn") && recoveryPrompt.contains("Do not repeat the failed Computer Use call"))

        let repeatedRecovery = ImprovementRoutine(name: "Repeated Computer recovery", prompt: "mock computer interaction recovery repeat failure", automatic: false, passes: 1, minimumWorkingMinutes: 1)
        let repeatedRecoveryOffset = activityEnd(workspace.project)
        await workspace.runRoutine(repeatedRecovery)
        try await until("repeated Computer Use failure pauses rather than loops", timeout: 20) { !workspace.building && !workspace.startingBuild }
        let repeatedRecoveryEvents = activity(workspace.project, since: repeatedRecoveryOffset)
        precondition(repeatedRecoveryEvents.filter { $0.hasPrefix("Improvement started") }.count == 2)
        precondition(workspace.project?.improvementSequenceStatus == "Paused" && workspace.project?.improvementTiming?.contains("minimum unmet") == true)
        let natural = await workspace.build(brief: "mock computer interaction recovery natural recovery", runImprovements: false)
        precondition(natural)
        try await until("natural Computer Use recovery completed") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.buildStatus == "Completed" && workspace.stalledSessionElapsed == nil)
        precondition(workspace.project?.taskOutcome == .complete)
        precondition(workspace.project?.developmentDisplayStatus == Project.activityWarningStatus)
        precondition(workspace.project?.messages.last?.developmentActivityWarning == true)
        print("Workspace froze stalled Computer Use time, confirmed interruption before a bounded same-pass retry, and allowed natural recovery")

        let quiet = ImprovementRoutine(name: "Quiet Computer interaction", prompt: "mock computer interaction recovery quiet", automatic: false, passes: 1)
        let quietOffset = activityEnd(workspace.project)
        await workspace.runRoutine(quiet)
        try await until("quiet Computer Use recovered", timeout: 20) { !workspace.building && !workspace.startingBuild }
        let quietEvents = activity(workspace.project, since: quietOffset)
        precondition(quietEvents.contains(where: { $0.contains("Computer Use produced no further activity") }))
        precondition(quietEvents.filter { $0.hasPrefix("Improvement started") }.count == 2)

        guard let projectID = workspace.selected else { fatalError("Missing recovery fixture project") }
        workspace.setDevelopmentApprovals(DevelopmentApprovals(allowComputerUse: true), projectID: projectID)
        let loop = ImprovementRoutine(name: "Computer authorization loop", prompt: "mock computer interaction recovery approval loop", automatic: false, passes: 1)
        let loopOffset = activityEnd(workspace.project)
        await workspace.runRoutine(loop)
        try await until("approval loop recovered", timeout: 20) { !workspace.building && !workspace.startingBuild }
        let loopEvents = activity(workspace.project, since: loopOffset)
        precondition(loopEvents.contains(where: { $0.contains("Eight repeated authorization requests for Fixture Calculator") }))
        precondition(loopEvents.filter { $0.hasPrefix("Improvement started") }.count == 2)
        precondition(workspace.project?.developmentApprovals?.allowComputerUse == true)
        workspace.setDevelopmentApprovals(DevelopmentApprovals(), projectID: projectID)

        let ignoredInterrupt = directory.appendingPathComponent("ignore-interrupt")
        try Data().write(to: ignoredInterrupt)
        await workspace.runRoutine(computerRecovery)
        try await until("unconfirmed recovery stays paused", timeout: 15) { workspace.currentActivity.contains("waiting for Codex to confirm") }
        let pausedElapsed = workspace.stalledSessionElapsed
        let originalTurn = try Data(contentsOf: directory.appendingPathComponent("turn-started.json"))
        try await Task.sleep(for: .milliseconds(400))
        precondition(workspace.building && pausedElapsed != nil && workspace.stalledSessionElapsed == pausedElapsed)
        precondition((try? Data(contentsOf: directory.appendingPathComponent("turn-started.json"))) == originalTurn)
        try FileManager.default.removeItem(at: ignoredInterrupt)
        await workspace.interrupt(plan: false)
        try await until("explicit Stop ends the unconfirmed recovery") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.improvementSequenceStatus == "Interrupted")
        print("Workspace recovered quiet and repeated-approval Computer Use calls and prevented overlapping work after an unconfirmed interruption")
    }

    /// Verify recommendation ingestion, explicit review and linked task recovery on the real Workspace.
    @MainActor private static func testNextStepRecommendations(_ workspace: Workspace, directory: URL, store: ProjectStoreWriter) async throws {
        // Agent recommendations are retained from real completed items, including terminal-only output.
        let recommendationsAccepted = await workspace.build(brief: "mock next steps primary", runImprovements: false)
        precondition(recommendationsAccepted)
        try await until("primary next-step recommendations received") { !workspace.building && !workspace.startingBuild }
        guard let proposed = workspace.project?.improvementWorkItems,
              let navigation = proposed.first(where: { $0.title == "Fix fixture navigation" }),
              let export = proposed.first(where: { $0.title == "Review fixture export" }) else { fatalError("Missing build recommendations") }
        precondition(navigation.status == .suggested && export.status == .suggested)
        precondition(navigation.suggestion?.sourceTurns.count == 1 && export.suggestion?.scope == .review)
        precondition(workspace.project?.messages.last?.text.contains("Suggested next steps") == true)
        let initialRecommendations = ImprovementWorkItem.recommendations(proposed)
        await workspace.reconcile()
        precondition(ImprovementWorkItem.recommendations(workspace.project?.improvementWorkItems ?? []) == initialRecommendations)
        // Review actions do not submit a model turn or change the current development mapping.
        let beforeReview = try Data(contentsOf: directory.appendingPathComponent("turn-started.json"))
        let projectID = workspace.project?.id
        let state = directory.appendingPathComponent("state")
        var expectedItem = export
        for count in 3_999...4_001 {
            for padded in [false, true] {
                let prefix = padded ? "c  \n" : "a  \n"
                let note = prefix + String(repeating: "b", count: count - 5) + "👩🏽‍💻"
                let draft = padded ? " \n\(note)\n " : note
                let validation = ImprovementWorkItem.validateFollowUpNote(draft)
                let shouldSave = count <= 4_000
                precondition(validation.characterCount == count)
                precondition(validation.textToSave == (shouldSave ? note : nil))
                precondition(workspace.setSuggestionNotes(export.id, notes: draft) == shouldSave)
                if shouldSave { expectedItem.userNotes = note }
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.flush { continuation.resume() }
                }
                let reloaded = ProjectStore.load(from: state).first { $0.id == projectID }
                precondition(reloaded?.improvementWorkItems?.first { $0.id == export.id } == expectedItem)
            }
        }
        let blank = " \n "
        let blankValidation = ImprovementWorkItem.validateFollowUpNote(blank)
        precondition(blankValidation.characterCount == 0 && blankValidation.textToSave == "")
        precondition(workspace.setSuggestionNotes(export.id, notes: blank))
        expectedItem.userNotes = nil
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.flush { continuation.resume() }
        }
        let reloaded = ProjectStore.load(from: state).first { $0.id == projectID }
        precondition(reloaded?.improvementWorkItems?.first { $0.id == export.id } == expectedItem)
        precondition(workspace.setSuggestionNotes(export.id, notes: "Only include portable export after review."))
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .suggested)
        precondition(workspace.setSuggestionDismissed(navigation.id, dismissed: true))
        precondition(!workspace.setSuggestionDismissed(navigation.id, dismissed: true))
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == navigation.id })?.status == .dismissed)
        precondition(workspace.setSuggestionDismissed(navigation.id, dismissed: false))
        precondition(!workspace.setSuggestionDismissed(navigation.id, dismissed: false))
        precondition(workspace.queueSuggestion(navigation.id) && workspace.queueSuggestion(export.id))
        precondition(!workspace.queueSuggestion(export.id))
        guard let proposal = workspace.prepareSuggestionDraft(export.id) else { fatalError("Missing reviewed suggestion task") }
        precondition(workspace.project?.preparedDevelopmentTask?.id == proposal.id)
        precondition(proposal.workItemID == export.id && proposal.brief.contains("possible feature") && proposal.brief.contains("Only include portable export after review."))
        let revisedNote = "Include the portable export format and its review criteria."
        precondition(workspace.setSuggestionNotes(export.id, notes: revisedNote))
        precondition(workspace.project?.preparedDevelopmentTask == proposal)
        precondition(workspace.prepareSuggestionDraft(navigation.id) != nil && !workspace.building)
        guard let navigationDraft = workspace.project?.preparedDevelopmentTask else { fatalError("Missing second prepared task") }
        precondition(navigationDraft.workItemID == navigation.id && workspace.project?.preparedTasks.count == 2)
        precondition(workspace.prepareSuggestionDraft(navigation.id) == nil)
        precondition(!workspace.setSuggestionDismissed(navigation.id, dismissed: true))
        precondition(!workspace.setSuggestionDismissed(navigation.id, dismissed: true, discardingPreparedTask: proposal.id))
        precondition(workspace.project?.preparedTasks.count == 2)
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == navigation.id })?.status == .pending)
        precondition(workspace.setSuggestionDismissed(navigation.id, dismissed: true, discardingPreparedTask: navigationDraft.id))
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == navigation.id })?.status == .dismissed)
        precondition(workspace.setSuggestionDismissed(navigation.id, dismissed: false))
        precondition(workspace.queueSuggestion(navigation.id))
        precondition(workspace.project?.preparedDevelopmentTask?.id == proposal.id)
        let afterReview = try Data(contentsOf: directory.appendingPathComponent("turn-started.json"))
        precondition(afterReview == beforeReview)
        workspace.dismissPreparedDevelopmentTask(proposal.id)
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .pending)
        guard let refreshed = workspace.prepareSuggestionDraft(export.id) else { fatalError("Missing refreshed recommendation draft") }
        precondition(refreshed.id != proposal.id && refreshed.brief.contains(revisedNote))
        workspace.dismissPreparedDevelopmentTask(refreshed.id)
        precondition(workspace.setSuggestionNotes(export.id, notes: "Only include portable export after review."))
        let suggestionRoutine = ImprovementRoutine(name: "Fixture suggestions", prompt: "mock next steps routine", automatic: false, passes: 1)
        await workspace.runRoutine(suggestionRoutine)
        try await until("suggestion routine completed") { !workspace.building && !workspace.startingBuild }
        let selectedPrompt = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(selectedPrompt.contains("Fix fixture navigation") && !selectedPrompt.contains("Review fixture export"))
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == navigation.id })?.status == .completed)
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .pending)
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.title == "Consider fixture shortcuts" })?.status == .suggested)
        workspace.composer = "mock prepare named recommendation: Implement Review fixture export"
        await workspace.send()
        try await until("named recommendation prepared in chat") { !workspace.planning && !workspace.startingPlan }
        guard let approved = workspace.project?.preparedDevelopmentTask else { fatalError("Missing reviewed export task") }
        precondition(approved.workItemID == export.id && !workspace.building)
        precondition(approved.brief.contains("Only include portable export after review.") && approved.brief.contains("Requires explicit task review."))
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .pending)
        let acceptedSuggestion = await workspace.runPreparedDevelopmentTask(approved.id, includeRoutines: false)
        precondition(acceptedSuggestion)
        try await until("explicit suggestion implementation completed") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.developmentTaskRun?.workItemID == export.id && workspace.project?.taskOutcome == .complete)
        let linkedPrompt = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(linkedPrompt.contains("Only include portable export after review."))
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .completed)
        precondition(workspace.project?.preparedDevelopmentTask == nil)
        await workspace.reconcile()
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .completed)
        precondition(workspace.setSuggestionDismissed(export.id, dismissed: false))
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .pending)
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.userNotes == "Only include portable export after review.")
        await workspace.reconcile()
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .pending)
        // Batch approval schedules both plans and implementations without consuming a draft.
        guard let shortcuts = workspace.project?.improvementWorkItems?.first(where: { $0.title == "Consider fixture shortcuts" }) else {
            fatalError("Missing shortcut recommendation")
        }
        precondition(workspace.setSuggestionDismissed(navigation.id, dismissed: false))
        precondition(workspace.prepareSuggestionDraft(navigation.id) != nil)
        guard let protectedDraft = workspace.project?.preparedDevelopmentTask else { fatalError("Missing protected draft") }
        precondition(protectedDraft.workItemID == navigation.id)
        workspace.composer = "Keep this unsent draft"
        let failedPlan = directory.appendingPathComponent("fail-recommendation-plan")
        try Data().write(to: failedPlan)
        let held = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(held && workspace.building)
        precondition(!workspace.approveSuggestions([navigation.id]))
        precondition(workspace.project?.developmentQueue?.isEmpty != false)
        precondition(workspace.approveSuggestions([export.id, navigation.id, shortcuts.id, export.id]))
        precondition(workspace.project?.developmentQueue?.compactMap(\.workItemID) == [export.id, shortcuts.id])
        precondition(workspace.project?.preparedDevelopmentTask?.id == protectedDraft.id)
        precondition(workspace.project?.preparedDevelopmentTask?.brief == protectedDraft.brief)
        precondition(workspace.project?.developmentQueue?.allSatisfy { $0.needsRecommendationPlan == true } == true)
        precondition(!workspace.approveSuggestions([export.id]))
        let release = directory.appendingPathComponent("release-held-queue-build")
        try Data().write(to: release)
        try await until("failed recommendation planning retains the batch") {
            !workspace.busy && workspace.project?.developmentQueuePaused == true
        }
        try FileManager.default.removeItem(at: release)
        precondition(workspace.project?.developmentQueue?.count == 2)
        precondition(workspace.project?.developmentQueue?.first?.needsRecommendationPlan == true)
        precondition(workspace.project?.preparedTasks.map(\.id) == [protectedDraft.id])
        try FileManager.default.removeItem(at: failedPlan)

        let holdPlan = directory.appendingPathComponent("hold-recommendation-plan")
        let acceptedPlan = directory.appendingPathComponent("accepted-recommendation-plan")
        let releasePlan = directory.appendingPathComponent("release-recommendation-plan")
        let workbook = URL(fileURLWithPath: workspace.project!.root).appendingPathComponent(".blueprint")
        try FileManager.default.createDirectory(at: workbook, withIntermediateDirectories: true)
        let changedSpec = workbook.appendingPathComponent("recommendation-plan-scope-fixture.md")
        defer { try? FileManager.default.removeItem(at: changedSpec) }
        let originalScope = workspace.queueScopeRevision
        try Data().write(to: holdPlan)
        workspace.resumeDevelopmentQueue()
        try await until("the isolated planner submitted a plan") {
            FileManager.default.fileExists(atPath: acceptedPlan.path)
        }
        try "# Changed requirements\nNew context for the approved scope.".write(to: changedSpec, atomically: true, encoding: .utf8)
        await workspace.refresh(force: true)
        precondition(workspace.queueScopeRevision != originalScope)
        let requestCounter = directory.appendingPathComponent("turn-request-count")
        let requestsBeforeWriterSetup = try Data(contentsOf: requestCounter)
        let capturedThread = directory.appendingPathComponent("captured-development-thread")
        let releaseThread = directory.appendingPathComponent("release-development-thread")
        try Data().write(to: directory.appendingPathComponent("hold-development-thread"))
        try FileManager.default.removeItem(at: holdPlan)
        try Data().write(to: releasePlan)
        try await until("changed scope does not pause recommendation writer setup") {
            FileManager.default.fileExists(atPath: capturedThread.path)
        }
        try FileManager.default.removeItem(at: acceptedPlan)
        try FileManager.default.removeItem(at: releasePlan)
        guard let approved = workspace.project?.developmentQueue?.first, let brief = approved.brief else {
            fatalError("Missing recommendation during writer setup")
        }
        precondition(approved.scopeRevision == originalScope && !workspace.queuedTaskNeedsReview(approved))
        precondition(brief.contains("Proposed implementation plan"))
        try "# Changed again\nNew context during writer setup.".write(to: changedSpec, atomically: true, encoding: .utf8)
        try Data().write(to: releaseThread)
        try await until("approved recommendations planned and implemented", timeout: 30) {
            !workspace.busy && !workspace.hasWaitingDevelopmentTasks
        }
        let requestsAfterWriterSetup = try Data(contentsOf: requestCounter)
        precondition(requestsAfterWriterSetup != requestsBeforeWriterSetup)
        precondition(workspace.project?.buildRevision == workspace.revision)
        try FileManager.default.removeItem(at: capturedThread)
        try FileManager.default.removeItem(at: releaseThread)
        precondition(workspace.composer == "Keep this unsent draft")
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.status == .completed)
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == shortcuts.id })?.status == .completed)
        precondition(workspace.project?.preparedTasks.map(\.id) == [protectedDraft.id])
        guard let completed = workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id }) else {
            fatalError("Missing completed recommendation")
        }
        let changedPriority: ImprovementWorkItem.Priority = completed.effectivePriority == .low ? .high : .low
        workspace.setImprovementPriority(export.id, priority: changedPriority)
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id }) == completed)
        let requestsBeforeReopen = try Data(contentsOf: requestCounter)
        precondition(workspace.setSuggestionDismissed(export.id, dismissed: false))
        let reopened = workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })
        precondition(reopened?.status == .pending && reopened?.isChecklistItem == true)
        precondition(reopened?.detail == completed.detail && reopened?.suggestion?.sourceTurns == completed.suggestion?.sourceTurns)
        precondition(reopened?.userNotes == "Only include portable export after review.")
        workspace.setImprovementPriority(export.id, priority: changedPriority)
        precondition(workspace.project?.improvementWorkItems?.first(where: { $0.id == export.id })?.effectivePriority == changedPriority)
        let requestsAfterReopen = try Data(contentsOf: requestCounter)
        precondition(requestsBeforeReopen == requestsAfterReopen && !workspace.hasWaitingDevelopmentTasks)
        workspace.composer = ""
        for name in ["first", "second", "independent"] {
            let related = await workspace.build(brief: "mock related findings \(name)", runImprovements: false)
            precondition(related)
            try await until("related fixture recommendations received") { !workspace.busy }
        }
        let batchItems = (workspace.project?.improvementWorkItems ?? []).filter {
            $0.title.hasPrefix("Related fixture ") || $0.title == "Independent fixture"
        }
        precondition(batchItems.count == 7)
        let beforeBatch = Int(try String(contentsOf: requestCounter, encoding: .utf8))!
        precondition(workspace.approveSuggestions(batchItems.map(\.id)))
        precondition(workspace.project?.developmentQueue?.map { $0.linkedWorkItemIDs.count } == [5, 1, 1])
        precondition(batchItems.allSatisfy { workspace.isRecommendationReserved($0.id) })
        try await until("bounded related batches delivered", timeout: 30) { !workspace.busy && !workspace.hasWaitingDevelopmentTasks }
        let afterBatch = Int(try String(contentsOf: requestCounter, encoding: .utf8))!
        precondition(afterBatch - beforeBatch == 6, "Three plans and three writers should cover seven findings")
        precondition(batchItems.allSatisfy { item in
            workspace.project?.improvementWorkItems?.first(where: { $0.id == item.id })?.status == .completed
        })
        print("Workspace verified batching five related findings, separate scope for unrelated findings and individual completion evidence")
        print("Workspace verified recommendation approval across workbook edits, automatic implementation and reopening completed recommendations")

    }

    /// Preserve distinct unapproved proposals from one conversation turn, associated with the reply.
    @MainActor private static func verifyMultiplePreparedTasks(workspace: Workspace, directory: URL) async throws {
        let priorRun = workspace.project?.buildTurnID
        let retainedDraft = workspace.composer
        workspace.composer = "mock prepare multiple development tasks"
        await workspace.send()
        try await until("multiple task proposals prepared") { !workspace.planning && !workspace.startingPlan }
        guard let project = workspace.project else { fatalError("Missing selected project") }
        let drafts = project.preparedTasks
        precondition(drafts.count == 2 && Set(drafts.map(\.brief)) == ["mock immediate build: reviewed first", "mock immediate build: reviewed second"])
        precondition(Set(drafts.map(\.displayTitle)) == ["Reviewed first", "Reviewed second"])
        let userID = project.messages.last(where: { $0.role == "user" })?.id
        let replyID = project.messages.last(where: { $0.role == "assistant" })?.id
        precondition(userID != nil && replyID != nil)
        precondition(drafts.allSatisfy { $0.sourceMessageID == userID && $0.replyMessageID == replyID })
        precondition(project.buildTurnID == priorRun && !workspace.building)
        let held = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(held && workspace.building)
        guard let chosen = drafts.first(where: { $0.displayTitle == "Reviewed first" }) else { fatalError("Missing named proposal") }
        let accepted = await workspace.runPreparedDevelopmentTask(chosen.id, includeRoutines: false)
        precondition(accepted && workspace.project?.preparedTasks.count == 1)
        guard let waiting = workspace.project?.developmentQueue?.first else { fatalError("Missing approved proposal") }
        precondition(waiting.brief == chosen.brief && waiting.originalRequest == chosen.requestedMessage)
        let release = directory.appendingPathComponent("release-held-queue-build")
        try Data().write(to: release)
        try await until("one independently scoped proposal completed") {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        try FileManager.default.removeItem(at: release)
        precondition(workspace.project?.developmentTaskRun?.brief == chosen.brief)
        precondition(workspace.project?.developmentTaskRun?.originalRequest == chosen.requestedMessage)
        let prompt = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(prompt.contains("Source planning message for background only") && prompt.contains(chosen.requestedMessage))
        for task in drafts where task.id != chosen.id { workspace.dismissPreparedDevelopmentTask(task.id) }
        workspace.composer = retainedDraft
        print("Workspace preserved multiple distinct reviewed drafts and their originating conversation")
    }

    /// Verify the toolbar's target state and approval card through immediate and queued dispatch.
    @MainActor private static func verifyBuildInstallReview(workspace: Workspace, directory: URL) async throws {
        let root = BuildInstallTarget.physicalDirectory(URL(fileURLWithPath: workspace.project!.root, isDirectory: true))!
        let installFolder = BuildInstallTarget.physicalDirectory(directory)!.appendingPathComponent("fixture-applications")
        try FileManager.default.createDirectory(at: installFolder, withIntermediateDirectories: true)
        let target = BuildInstallTarget(bundleIdentifier: "local.blueprint.review-fixture", buildScript: "build-review-fixture",
                                        artifact: "dist/ReviewFixture.app", destination: installFolder.appendingPathComponent("ReviewFixture.app").path)
        let script = root.appendingPathComponent(target.buildScript)
        let declaration = root.appendingPathComponent(BuildInstallTarget.declaration)
        try FileManager.default.createDirectory(at: declaration.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\ntouch never-during-review\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        defer {
            try? FileManager.default.removeItem(at: script)
            try? FileManager.default.removeItem(at: declaration)
        }
        let helper = directory.resolvingSymlinksInPath().appendingPathComponent("review-only-helper")
        precondition(workspace.buildInstallTarget == nil && !workspace.prepareBuildAndInstall(helper: helper))
        try JSONEncoder().encode([target, target]).write(to: declaration)
        await workspace.refresh(force: true)
        precondition(workspace.buildInstallTarget == nil && !workspace.prepareBuildAndInstall(helper: helper))
        try JSONEncoder().encode(target).write(to: declaration, options: .atomic)
        try await until("eligible target detected by polling") { workspace.buildInstallTarget == target }
        let selectedBeforeSwitch = workspace.selected
        workspace.select(nil)
        precondition(workspace.selected == nil && workspace.buildInstallTarget == nil)
        try await until("empty project selection settled") { !workspace.busy }
        workspace.select(selectedBeforeSwitch)
        precondition(workspace.selected == selectedBeforeSwitch && workspace.buildInstallTarget == nil)
        try await until("active project eligibility restored") {
            workspace.buildInstallTarget == target && workspace.canAcceptDevelopmentTask
        }
        try JSONEncoder().encode([target, target]).write(to: declaration, options: .atomic)
        try await until("ambiguous configuration hides target without reselection") { workspace.buildInstallTarget == nil }
        try JSONEncoder().encode(target).write(to: declaration, options: .atomic)
        try await until("eligible configuration restored without reselection") { workspace.buildInstallTarget == target }
        precondition(!workspace.shouldQueueDevelopmentTask)
        let previousThread = workspace.project?.buildThread
        let draft = workspace.composer
        precondition(workspace.prepareBuildAndInstall(helper: helper))
        let prepared = workspace.project!.preparedDevelopmentTask!
        precondition(workspace.prepareBuildAndInstall(helper: helper) && workspace.project?.preparedDevelopmentTask?.id == prepared.id)
        precondition(prepared.brief.contains(target.destination) && prepared.brief.contains(target.buildScript))
        precondition(workspace.project?.buildThread == previousThread && !workspace.building && workspace.composer == draft)
        precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("never-during-review").path))
        try JSONEncoder().encode([target]).write(to: declaration)
        let staleApproval = await workspace.runPreparedDevelopmentTask(prepared.id, includeRoutines: true)
        precondition(!staleApproval && workspace.project?.preparedDevelopmentTask?.id == prepared.id && workspace.project?.buildThread == previousThread)
        workspace.error = nil
        try JSONEncoder().encode(target).write(to: declaration)
        let accepted = await workspace.runPreparedDevelopmentTask(prepared.id, includeRoutines: true)
        precondition(accepted && workspace.project?.buildThread != previousThread)
        try await until("approved Build & Install finished") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.developmentTaskRun?.brief == prepared.brief && workspace.project?.developmentTaskRun?.includeRoutines == false)
        precondition(workspace.project?.preparedDevelopmentTask == nil && workspace.composer == draft)

        let held = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(held && workspace.shouldQueueDevelopmentTask && workspace.prepareBuildAndInstall(helper: helper))
        let queuedDraft = workspace.project!.preparedDevelopmentTask!
        let heldThread = workspace.project?.buildThread
        precondition(workspace.project?.developmentQueue?.isEmpty != false)
        let queued = await workspace.runPreparedDevelopmentTask(queuedDraft.id, includeRoutines: true)
        precondition(queued && workspace.project?.buildThread == heldThread)
        let projectID = workspace.project!.id
        let projectIndex = workspace.projects.firstIndex { $0.id == projectID }!
        let approval = BuildInstallApproval(projectID: projectID, rootPath: root.path, target: target)
        let savedQueue = ProjectStore.load(from: directory.appendingPathComponent("state"))
            .first { $0.id == projectID }!.developmentQueue!
        precondition(savedQueue.count == 1 && savedQueue == workspace.project?.developmentQueue)
        let approvedTask = savedQueue[0]
        precondition(approvedTask.brief == queuedDraft.brief && approvedTask.approvedRoutines.isEmpty)
        precondition(queuedDraft.buildInstallApproval == approval && approvedTask.buildInstallApproval == approval)
        workspace.projects[projectIndex].developmentQueue = savedQueue
        precondition(!workspace.editQueuedTask(approvedTask.id, brief: queuedDraft.brief + "\nChanged command", includeRoutines: false))
        precondition(!workspace.editQueuedTask(approvedTask.id, brief: queuedDraft.brief, includeRoutines: true))
        let release = directory.appendingPathComponent("release-held-queue-build")
        let failure = directory.appendingPathComponent("fail-build-install")
        try Data().write(to: failure)
        try Data().write(to: release)
        defer {
            try? FileManager.default.removeItem(at: release)
            try? FileManager.default.removeItem(at: failure)
        }
        try await until("queued Build & Install finished") {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        let failedThread = workspace.project?.buildThread
        precondition(workspace.project?.developmentTaskRun?.brief == queuedDraft.brief && failedThread != heldThread)
        precondition(workspace.project?.developmentTaskRun?.buildInstallApproval == approval)
        precondition(workspace.project?.buildStatus == "Failed")
        let retried = await workspace.retryDevelopmentTask()
        precondition(retried)
        try await until("unchanged Build & Install retry failed") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.buildThread != failedThread && workspace.project?.buildStatus == "Failed")
        let retryRun = workspace.project!.developmentTaskRun!
        precondition(retryRun.buildInstallApproval == approval && retryRun.brief == queuedDraft.brief)
        let retryPrompt = try json(directory.appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(retryPrompt.contains(queuedDraft.brief))

        let changedTarget = BuildInstallTarget(bundleIdentifier: target.bundleIdentifier, buildScript: target.buildScript,
            artifact: target.artifact, destination: installFolder.appendingPathComponent("OtherFixture.app").path)
        let writer = directory.appendingPathComponent("development-thread-params.json")
        let turn = directory.appendingPathComponent("turn-started.json")
        let writerSentinel = try Data(contentsOf: writer) + Data("\n".utf8)
        let turnSentinel = try Data(contentsOf: turn) + Data("\n".utf8)
        try writerSentinel.write(to: writer)
        try turnSentinel.write(to: turn)

        // Neither retry nor queue rejection should reach a mock writer or change the fixture paths.
        try JSONEncoder().encode(changedTarget).write(to: declaration)
        let staleRetry = await workspace.retryDevelopmentTask()
        precondition(!staleRetry && workspace.error?.contains("new Build & Install review") == true)
        var legacyRun = retryRun
        legacyRun.buildInstallApproval = nil
        workspace.projects[projectIndex].developmentTaskRun = try JSONDecoder().decode(DevelopmentTaskRun.self,
            from: JSONEncoder().encode(legacyRun))
        try JSONEncoder().encode(target).write(to: declaration)
        let legacyRetry = await workspace.retryDevelopmentTask()
        precondition(!legacyRetry && workspace.error?.contains("approval is missing") == true)
        workspace.projects[projectIndex].developmentTaskRun = retryRun

        let changedDeclaration = try JSONEncoder().encode(changedTarget)
        let ambiguousDeclaration = try JSONEncoder().encode([target, changedTarget])
        let originalDeclaration = try JSONEncoder().encode(target)
        let invalidTarget = BuildInstallTarget(bundleIdentifier: target.bundleIdentifier, buildScript: "../build-review-fixture",
            artifact: target.artifact, destination: target.destination)
        let invalidDeclaration = try JSONEncoder().encode(invalidTarget)
        let scenarios: [(String, Data?, BuildInstallApproval?)] = [
            ("changed destination", changedDeclaration, approval),
            ("missing declaration", nil, approval),
            ("invalid build script", invalidDeclaration, approval),
            ("ambiguous declaration", ambiguousDeclaration, approval),
            ("legacy queue approval", originalDeclaration, nil),
            ("incomplete saved approval", originalDeclaration, BuildInstallApproval(projectID: projectID, rootPath: root.path, target: nil)),
            ("wrong saved project", originalDeclaration, BuildInstallApproval(projectID: UUID(), rootPath: root.path, target: target)),
            ("wrong saved workspace", originalDeclaration, BuildInstallApproval(projectID: projectID, rootPath: installFolder.path, target: target))
        ]
        for (name, metadata, expectedApproval) in scenarios {
            if let metadata { try metadata.write(to: declaration) }
            else { try FileManager.default.removeItem(at: declaration) }
            var restoredTask = approvedTask
            restoredTask.id = UUID()
            restoredTask.revision = workspace.revision
            restoredTask.scopeRevision = workspace.queueScopeRevision
            restoredTask.buildInstallApproval = expectedApproval
            workspace.projects[projectIndex].developmentQueue = [
                try JSONDecoder().decode(QueuedDevelopmentTask.self, from: JSONEncoder().encode(restoredTask))
            ]
            workspace.projects[projectIndex].developmentQueuePaused = true
            workspace.runNextQueuedTask()
            try await until("blocked queued Build & Install for \(name)") {
                workspace.project?.developmentQueue?.first?.reviewReason?.contains("new Build & Install review") == true
            }
            precondition(workspace.project?.developmentQueuePaused == true)
            precondition(!workspace.editQueuedTask(restoredTask.id, brief: queuedDraft.brief, includeRoutines: false))
            workspace.removeQueuedTask(restoredTask.id)
        }
        let writerAfterRejections = try Data(contentsOf: writer)
        let turnAfterRejections = try Data(contentsOf: turn)
        precondition(writerAfterRejections == writerSentinel && turnAfterRejections == turnSentinel)
        precondition(!FileManager.default.fileExists(atPath: target.destination))
        precondition(!FileManager.default.fileExists(atPath: changedTarget.destination))
        precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("never-during-review").path))

        try originalDeclaration.write(to: declaration)
        try FileManager.default.removeItem(at: failure)
        let recovered = await workspace.retryDevelopmentTask()
        precondition(recovered)
        try await until("reviewed Build & Install retry succeeded") { !workspace.building && !workspace.startingBuild }
        precondition(workspace.project?.taskOutcome == .complete && workspace.project?.developmentTaskRun?.buildInstallApproval == approval)
        try FileManager.default.removeItem(at: declaration)
        try await verifyQueuedBlueprintCandidate(workspace: workspace, root: root, helper: helper, release: release)
        workspace.error = nil
        print("Workspace preserved the reviewed Build & Install identity through persistence, dispatch and retry, and rejected changed, unsupported and missing approvals before opening a writer")
    }

    /// Verify the queued Blueprint workflow still sends the candidate-only handoff to a mock writer.
    @MainActor private static func verifyQueuedBlueprintCandidate(workspace: Workspace, root: URL, helper: URL, release: URL) async throws {
        let scripts = root.appendingPathComponent("scripts")
        let package = root.appendingPathComponent("Package.swift")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: scripts)
            try? FileManager.default.removeItem(at: package)
        }
        try "name: \"Blueprint\"".write(to: package, atomically: true, encoding: .utf8)
        try "BLUEPRINT_INSTALL_EXPECTED_CDHASH".write(to: scripts.appendingPathComponent("restart-update.sh"),
            atomically: true, encoding: .utf8)
        for scriptName in ["build.sh", "install.sh"] {
            let script = scripts.appendingPathComponent(scriptName)
            try "#!/bin/sh\n# <string>local.blueprint.desktop</string>\nexit 99\n".write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        }
        await workspace.refresh(force: true)
        try FileManager.default.removeItem(at: release)
        let held = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(held && workspace.prepareBuildAndInstall(helper: helper))
        let proposal = workspace.project!.preparedDevelopmentTask!
        let queued = await workspace.runPreparedDevelopmentTask(proposal.id, includeRoutines: true)
        precondition(queued)
        let approval = workspace.project?.developmentQueue?.first?.buildInstallApproval
        precondition(approval?.target?.isBlueprint == true && approval?.target?.destination == "")
        precondition(approval?.target?.artifact == "dist/Blueprint.app")
        try Data().write(to: release)
        try await until("queued Blueprint candidate handoff") {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        let prompt = try json(release.deletingLastPathComponent().appendingPathComponent("turn-started.json"))["text"] as? String ?? ""
        precondition(workspace.project?.taskOutcome == .complete && workspace.project?.developmentTaskRun?.buildInstallApproval == approval)
        precondition(prompt.contains("Check for local Blueprint update menu after this task ends.") && prompt.contains(proposal.brief))
        precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("dist/Blueprint.app").path))
    }

    /// Verify serial task authorization, management, completion and deliberate resume.
    @MainActor private static func verifyDevelopmentQueue(workspace: Workspace, directory: URL) async throws {
        // A held development turn allows explicitly approved work to accumulate without a second writer.
        let held = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(held && workspace.building)
        let ordinaryBrief = "mock immediate build: queued first\nDocument the Build & Install destination."
        workspace.composer = ordinaryBrief
        let firstQueued = await workspace.sendDevelopmentDraft()
        precondition(firstQueued && workspace.composer.isEmpty)
        let persistedQueue = ProjectStore.load(from: directory.appendingPathComponent("state"))
            .first { $0.id == workspace.selected }
        precondition(persistedQueue?.developmentQueue?.first?.originalRequest == ordinaryBrief)
        precondition(persistedQueue?.developmentQueue?.first?.buildInstallApproval == nil)
        precondition(persistedQueue?.draft?.text.isEmpty != false)
        workspace.composer = "mock immediate build: queued second"
        let secondQueued = await workspace.sendDevelopmentDraft()
        precondition(secondQueued && workspace.project?.developmentQueue?.count == 2)
        workspace.composer = "mock immediate build: queued third"
        let thirdQueued = await workspace.sendDevelopmentDraft()
        precondition(thirdQueued)
        guard let waiting = workspace.project?.developmentQueue, waiting.count == 3 else { fatalError("Missing waiting tasks") }
        guard let projectIndex = workspace.projects.firstIndex(where: { $0.id == workspace.selected }) else {
            fatalError("Missing queue project")
        }
        workspace.projects[projectIndex].developmentQueue?[1].dispatching = true
        precondition(!workspace.moveQueuedTask(waiting[2].id, to: waiting[0].id))
        precondition(!workspace.moveQueuedTask(waiting[2].id, direction: -1))
        precondition(workspace.project?.developmentQueue?.map(\.id) == waiting.map(\.id))
        workspace.projects[projectIndex].developmentQueue?[1].dispatching = waiting[1].dispatching
        precondition(workspace.moveQueuedTask(waiting[2].id, to: waiting[0].id))
        precondition(workspace.project?.developmentQueue?.map(\.id) == [waiting[2].id, waiting[0].id, waiting[1].id])
        workspace.removeQueuedTask(waiting[2].id)
        workspace.moveQueuedTask(waiting[1].id, direction: -1)
        precondition(workspace.project?.developmentQueue?.first?.id == waiting[1].id)
        precondition(workspace.editQueuedTask(waiting[1].id, brief: "mock immediate build: revised second", includeRoutines: false, title: "Revised second task"))
        precondition(workspace.project?.developmentQueue?.first?.title == "Revised second task")
        workspace.removeQueuedTask(waiting[0].id)
        precondition(workspace.project?.developmentQueue?.count == 1)
        try Data().write(to: directory.appendingPathComponent("release-held-queue-build"))
        try await until("serial queue delivery", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        precondition(workspace.project?.developmentTaskRun?.brief == "mock immediate build: revised second")
        precondition(workspace.project?.developmentTaskRun?.displayTitle == "Revised second task")
        precondition(workspace.project?.taskOutcome == .complete)
        print("Workspace serial development queue, editing, ordering and automatic dispatch passed")

        try FileManager.default.removeItem(at: directory.appendingPathComponent("release-held-queue-build"))
        let heldForStop = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(heldForStop && workspace.building)
        workspace.composer = "mock immediate build: waiting after stop"
        let queuedForStop = await workspace.sendDevelopmentDraft()
        precondition(queuedForStop)
        await workspace.interrupt(plan: false)
        try await until("queue pauses on stop") { !workspace.building && workspace.project?.developmentQueuePaused == true }
        precondition(workspace.project?.developmentQueue?.count == 1)
        // A title/scope edit keeps the already approved routine definitions even if settings change.
        let priorRoutines = workspace.project!.routines
        let approvedRoutine = ImprovementRoutine(name: "Queue approved routine", prompt: "mock immediate build", automatic: true, passes: 1)
        let changedRoutine = ImprovementRoutine(name: "Queue changed routine", prompt: "mock immediate build", automatic: true, passes: 2)
        precondition(workspace.saveRoutines([approvedRoutine]))
        workspace.composer = "mock immediate build: routine approval preservation"
        let acceptedRoutineTask = await workspace.sendDevelopmentDraft(runImprovements: true)
        precondition(acceptedRoutineTask)
        guard let approvedTask = workspace.project?.developmentQueue?.last else { fatalError("Missing approved routine task") }
        precondition(approvedTask.approvedRoutines == [approvedRoutine])
        precondition(workspace.saveRoutines([changedRoutine]))
        precondition(workspace.editQueuedTask(approvedTask.id, brief: approvedTask.originalRequest, includeRoutines: true, title: "Renamed waiting task"))
        precondition(workspace.project?.developmentQueue?.last?.approvedRoutines == [approvedRoutine])
        precondition(workspace.editQueuedTask(approvedTask.id, brief: approvedTask.originalRequest, includeRoutines: false))
        precondition(workspace.project?.developmentQueue?.last?.approvedRoutines.isEmpty == true)
        precondition(workspace.editQueuedTask(approvedTask.id, brief: approvedTask.originalRequest, includeRoutines: true))
        precondition(workspace.project?.developmentQueue?.last?.approvedRoutines == [changedRoutine])
        workspace.removeQueuedTask(approvedTask.id)
        precondition(workspace.saveRoutines(priorRoutines))
        print("Workspace queued review preserves approved routine definitions until explicitly changed")
        workspace.resumeDevelopmentQueue()
        try await until("explicit queue resume", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        precondition(workspace.project?.developmentTaskRun?.brief == "mock immediate build: waiting after stop")
        print("Workspace queue pauses on Stop and resumes only by explicit request")

        // An active planner does not permit a queued writer to overlap it or lose dispatch.
        let releaseMarker = directory.appendingPathComponent("release-held-queue-build")
        try? FileManager.default.removeItem(at: releaseMarker)
        let heldForPlan = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(heldForPlan)
        workspace.composer = "mock immediate build: after planning"
        let queuedDuringPlan = await workspace.sendDevelopmentDraft()
        precondition(queuedDuringPlan)
        workspace.composer = "mock inspect task queue"
        await workspace.send()
        try await until("planning queue reader finished") { !workspace.planning && !workspace.startingPlan }
        let queueRead = try json(directory.appendingPathComponent("decision-task-queue.json"))
        let queueContent = queueRead["contentItems"] as? [JSON] ?? []
        precondition(queueRead["success"] as? Bool == true &&
            queueContent.first?["text"] as? String != nil &&
            (queueContent.first?["text"] as? String)?.contains("mock immediate build: after planning") == true)
        precondition(workspace.building && workspace.project?.developmentQueue?.count == 1)
        workspace.composer = "mock hold queue planning"
        await workspace.send()
        try await until("held planning is active") { workspace.planning }
        let prompt = try String(contentsOf: directory.appendingPathComponent("planning-prompt.txt"), encoding: .utf8)
        precondition(prompt.contains("Approved development queue") && prompt.contains("mock immediate build: after planning"))
        try Data().write(to: releaseMarker)
        try await until("active build finished while planning") { !workspace.building && workspace.planning }
        precondition(workspace.project?.developmentQueue?.count == 1)
        await workspace.interrupt(plan: true)
        try await until("dispatch after planner releases ownership", timeout: 15) {
            !workspace.building && !workspace.startingBuild && !workspace.planning && workspace.project?.developmentQueue?.isEmpty == true
        }
        precondition(workspace.project?.developmentTaskRun?.brief == "mock immediate build: after planning")

        // Pausing the queue during the next task's allowance check prevents submission.
        try FileManager.default.removeItem(at: releaseMarker)
        let heldForPause = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(heldForPause)
        workspace.composer = "mock immediate build: paused preflight"
        let queuedForPause = await workspace.sendDevelopmentDraft()
        precondition(queuedForPause)
        workspace.pauseDevelopmentQueue()
        try Data().write(to: releaseMarker)
        try await until("first job complete with queue paused") { !workspace.building && workspace.project?.developmentQueuePaused == true }
        let requestCounter = directory.appendingPathComponent("turn-request-count")
        let before = try String(contentsOf: requestCounter, encoding: .utf8)
        let captured = directory.appendingPathComponent("captured-allowance")
        try? FileManager.default.removeItem(at: captured)
        try Data().write(to: directory.appendingPathComponent("hold-allowance"))
        workspace.resumeDevelopmentQueue()
        try await until("queued allowance preflight held") { FileManager.default.fileExists(atPath: captured.path) }
        workspace.pauseDevelopmentQueue()
        try Data().write(to: directory.appendingPathComponent("release-allowance"))
        try await until("queued preflight canceled") { !workspace.building && !workspace.startingBuild && !workspace.isDispatchingQueuedTask }
        precondition(workspace.project?.developmentQueue?.first?.dispatching == false)
        precondition(workspace.project?.developmentQueuePaused == true)
        let after = try String(contentsOf: requestCounter, encoding: .utf8)
        precondition(after == before)
        try FileManager.default.removeItem(at: captured)
        let deny = directory.appendingPathComponent("deny-allowance")
        try Data().write(to: deny)
        workspace.runNextQueuedTask()
        try await until("one-task preflight denied and paused") {
            !workspace.building && !workspace.startingBuild && !workspace.isDispatchingQueuedTask &&
                workspace.project?.developmentQueuePaused == true &&
                workspace.project?.developmentQueueNotice?.hasPrefix("Could not start the next task.") == true
        }
        precondition(workspace.project?.developmentQueue?.first?.dispatching == false)
        let afterDenial = try String(contentsOf: requestCounter, encoding: .utf8)
        precondition(afterDenial == before)
        try FileManager.default.removeItem(at: deny)
        workspace.resumeDevelopmentQueue()
        try await until("explicit resume after preflight pause", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        print("Workspace waits for planning, includes queue context, and honors pause during preflight")

        try await verifyQueuedReviewAndRoutineCompletion(workspace: workspace, directory: directory)

    }

    /// Workbook edits preserve approval; references still require review and a confirmed routine releases the writer.
    @MainActor private static func verifyQueuedReviewAndRoutineCompletion(workspace: Workspace, directory: URL) async throws {
        let release = directory.appendingPathComponent("release-held-queue-build")
        try? FileManager.default.removeItem(at: release)
        let root = URL(fileURLWithPath: workspace.project!.root)
        let design = root.appendingPathComponent(".blueprint/designs/queue-snapshot-fixture.html")
        try FileManager.default.createDirectory(at: design.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "<!doctype html><title>Queue snapshot fixture</title>".write(to: design, atomically: true, encoding: .utf8)
        let initialRefresh = await workspace.refresh(force: true)
        precondition(initialRefresh)
        let heldForSnapshot = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(heldForSnapshot)
        workspace.composer = "mock immediate build: after derived snapshot"
        let acceptedSnapshotTask = await workspace.sendDevelopmentDraft()
        precondition(acceptedSnapshotTask)
        guard let snapshotTask = workspace.project?.developmentQueue?.first else { fatalError("Missing snapshot-approval fixture") }
        let snapshotPath = ArtifactRevision.snapshotPath(for: ".blueprint/designs/queue-snapshot-fixture.html", viewport: "Mobile")
        let screenshot = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNQCbkGAAHuAU9rNolZAAAAAElFTkSuQmCC")!
        try screenshot.write(to: root.appendingPathComponent(snapshotPath))
        let snapshotRefresh = await workspace.refresh(force: true)
        precondition(snapshotRefresh && workspace.revision != snapshotTask.revision)
        precondition(!workspace.queuedTaskNeedsReview(snapshotTask))
        try Data().write(to: release)
        try await until("derived snapshot does not pause waiting scope", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        precondition(workspace.project?.developmentTaskRun?.brief == "mock immediate build: after derived snapshot")

        try FileManager.default.removeItem(at: release)
        let held = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(held)
        workspace.composer = "mock immediate build: review changed specification"
        let accepted = await workspace.sendDevelopmentDraft()
        precondition(accepted)
        let change = root.appendingPathComponent(".blueprint/queue-review-fixture.md")
        try FileManager.default.createDirectory(at: change.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Changed queue review fixture".write(to: change, atomically: true, encoding: .utf8)
        let refreshed = await workspace.refresh(force: true)
        precondition(refreshed)
        try Data().write(to: release)
        try await until("changed specification does not pause approved scoped task", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        precondition(workspace.project?.developmentTaskRun?.brief == "mock immediate build: review changed specification")
        precondition(workspace.project?.buildRevision == workspace.revision)

        // A missing approved reference must never be silently dropped on dispatch or reapproval.
        let assetDirectory = root.appendingPathComponent(".blueprint/assets")
        try FileManager.default.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
        let reference = assetDirectory.appendingPathComponent("queue-reference-fixture.png")
        try screenshot.write(to: reference)
        let referenceRefresh = await workspace.refresh(force: true)
        precondition(referenceRefresh)
        try FileManager.default.removeItem(at: release)
        let heldForReference = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(heldForReference)
        workspace.composer = "mock immediate build: reference review"
        workspace.attachments = [reference]
        let referenceAccepted = await workspace.sendDevelopmentDraft()
        precondition(referenceAccepted)
        guard let referenceTask = workspace.project?.developmentQueue?.first else { fatalError("Missing reference task") }
        precondition(referenceTask.images == [reference.path] && referenceTask.referenceHashes[reference.path] != nil)
        try FileManager.default.removeItem(at: reference)
        try Data().write(to: release)
        try await until("missing reference pauses queue") { !workspace.building && workspace.project?.developmentQueuePaused == true }
        precondition(workspace.project?.developmentQueue?.first?.id == referenceTask.id)
        precondition(workspace.reviewQueuedTaskReferences(referenceTask.id)?.hashes == nil)
        precondition(!workspace.editQueuedTask(referenceTask.id, brief: referenceTask.originalRequest, includeRoutines: false))
        try screenshot.write(to: reference)
        let restoredReferenceRefresh = await workspace.refresh(force: true)
        precondition(restoredReferenceRefresh)
        guard let shown = workspace.reviewQueuedTaskReferences(referenceTask.id), shown.hashes == referenceTask.referenceHashes,
              shown.references.first?.preview != nil else { fatalError("Missing original reference preview") }
        let replacement = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
        try replacement.write(to: reference, options: .atomic)
        precondition(!workspace.editQueuedTask(referenceTask.id, brief: referenceTask.originalRequest, includeRoutines: false,
                                               reviewedReferenceHashes: shown.hashes))
        precondition(workspace.project?.developmentQueue?.first?.referenceHashes == referenceTask.referenceHashes)
        let replacementRefresh = await workspace.refresh(force: true)
        precondition(replacementRefresh)
        guard let updated = workspace.reviewQueuedTaskReferences(referenceTask.id), let updatedHashes = updated.hashes,
              updatedHashes != shown.hashes, updated.references.first?.preview != nil,
              updated.references.first?.issue == "Changed since approval" else { fatalError("Missing replacement reference preview") }
        precondition(workspace.editQueuedTask(referenceTask.id, brief: referenceTask.originalRequest, includeRoutines: false,
                                              reviewedReferenceHashes: updatedHashes))
        let capturedThread = directory.appendingPathComponent("captured-development-thread")
        let releaseThread = directory.appendingPathComponent("release-development-thread")
        let requestCount = directory.appendingPathComponent("turn-request-count")
        let beforeWriterSetup = try Data(contentsOf: requestCount)
        try Data().write(to: directory.appendingPathComponent("hold-development-thread"))
        workspace.resumeDevelopmentQueue()
        try await until("queued reference task opened its writer") { FileManager.default.fileExists(atPath: capturedThread.path) }
        try FileManager.default.removeItem(at: reference)
        try Data().write(to: releaseThread)
        try await until("late reference change pauses queue") { !workspace.busy }
        let afterWriterSetup = try Data(contentsOf: requestCount)
        precondition(beforeWriterSetup == afterWriterSetup)
        guard let staleReferenceTask = workspace.project?.developmentQueue?.first else { fatalError("Lost reference task during writer setup") }
        precondition(staleReferenceTask.id == referenceTask.id && staleReferenceTask.needsReview)
        precondition(staleReferenceTask.dispatching != true && staleReferenceTask.submissionStarted != true)
        precondition(staleReferenceTask.reviewReason?.contains("Reference images changed") == true)
        try FileManager.default.removeItem(at: capturedThread)
        try FileManager.default.removeItem(at: releaseThread)
        try replacement.write(to: reference)
        let refreshedAfterRestore = await workspace.refresh(force: true)
        precondition(refreshedAfterRestore)
        let finalReview = workspace.reviewQueuedTaskReferences(referenceTask.id)
        precondition(finalReview?.hashes == updatedHashes)
        precondition(workspace.editQueuedTask(referenceTask.id, brief: referenceTask.originalRequest, includeRoutines: false,
                                              reviewedReferenceHashes: finalReview?.hashes))
        workspace.resumeDevelopmentQueue()
        try await until("restored approved reference dispatches", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        precondition(workspace.project?.developmentTaskRun?.referenceImages == [reference.path])
        precondition(workspace.project?.developmentTaskRun?.referenceHashes == updatedHashes)
        let submittedReference = try json(directory.appendingPathComponent("build-image-input.json"))
        precondition(submittedReference["urls"] as? [String] == ["data:image/png;base64," + replacement.base64EncodedString()])
        print("Workspace rejected stale queued previews and missing references, and submitted the exact reapproved image")

        try FileManager.default.removeItem(at: release)
        let routine = ImprovementRoutine(name: "Fixture reviewed routine", prompt: "mock held queue build", automatic: false, passes: 1)
        await workspace.runRoutine(routine)
        precondition(workspace.building)
        workspace.composer = "mock immediate build: after confirmed routine"
        let afterRoutine = await workspace.sendDevelopmentDraft()
        precondition(afterRoutine)
        try Data().write(to: release)
        try await until("queue follows confirmed manual routine", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        precondition(workspace.project?.developmentTaskRun?.brief == "mock immediate build: after confirmed routine")

        try FileManager.default.removeItem(at: release)
        let unconfirmed = ImprovementRoutine(name: "Fixture unconfirmed routine", prompt: "mock held queue build without evidence", automatic: false, passes: 1)
        await workspace.runRoutine(unconfirmed)
        precondition(workspace.building)
        workspace.composer = "mock immediate build: waiting for routine review"
        let afterUnconfirmed = await workspace.sendDevelopmentDraft()
        precondition(afterUnconfirmed)
        try Data().write(to: release)
        try await until("unconfirmed manual routine pauses queue") {
            !workspace.building && workspace.project?.developmentQueuePaused == true
        }
        precondition(workspace.project?.developmentQueue?.count == 1)
        workspace.composer = "Build the current specification"
        let generalAccepted = await workspace.requestSpecificationBuild()
        precondition(generalAccepted && workspace.composer == "Build the current specification")
        guard let waiting = workspace.project?.developmentQueue, waiting.count == 2 else { fatalError("General build bypassed the waiting queue") }
        precondition(waiting.last?.brief == nil)
        let specificationTask = waiting.last!
        precondition(workspace.editQueuedTask(specificationTask.id, brief: specificationTask.originalRequest, includeRoutines: false))
        workspace.composer = "mock immediate build: second waiting for explicit resume"
        let second = await workspace.sendDevelopmentDraft()
        precondition(second && workspace.project?.developmentQueue?.count == 3)
        precondition(workspace.project?.developmentQueue?.last?.id == specificationTask.id)
        let scoped = workspace.project!.developmentQueue![1]
        precondition(!workspace.moveQueuedTask(specificationTask.id, direction: -1))
        precondition(!workspace.moveQueuedTask(scoped.id, to: specificationTask.id))

        precondition(workspace.canRunNextQueuedTask)
        workspace.runNextQueuedTask()
        try await until("run next only leaves remaining work paused", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.count == 2 &&
            workspace.project?.developmentQueuePaused == true
        }
        precondition(workspace.project?.developmentTaskRun?.brief == "mock immediate build: waiting for routine review")
        precondition(workspace.project?.developmentQueue?.first?.brief == "mock immediate build: second waiting for explicit resume")
        precondition(workspace.project?.developmentQueueNotice?.hasPrefix("One task finished.") == true)
        workspace.runNextQueuedTask()
        try await until("second scoped task finishes before specification build", timeout: 15) {
            !workspace.busy && workspace.project?.developmentQueue?.count == 1 && workspace.project?.developmentQueuePaused == true
        }
        precondition(workspace.project?.developmentTaskRun?.brief == scoped.brief)
        precondition(workspace.project?.developmentQueue?.first?.id == specificationTask.id)
        try "# Latest specification after scoped tasks".write(to: change, atomically: true, encoding: .utf8)
        let marker = directory.appendingPathComponent("complete-specification-build")
        try Data().write(to: marker)
        defer { try? FileManager.default.removeItem(at: marker) }
        try Data().write(to: directory.appendingPathComponent("hold-development-thread"))
        workspace.resumeDevelopmentQueue()
        try await until("general build opened its writer after scoped tasks") {
            FileManager.default.fileExists(atPath: capturedThread.path)
        }
        try "# Latest specification during writer startup".write(to: change, atomically: true, encoding: .utf8)
        try Data().write(to: releaseThread)
        try await until("deliberate resume after routine review", timeout: 15) {
            !workspace.busy && workspace.project?.developmentQueue?.isEmpty == true
        }
        precondition(workspace.project?.developmentTaskRun?.queuedTaskID == specificationTask.id)
        precondition(workspace.project?.developmentTaskRun?.brief == nil)
        let confirmedRevision = workspace.project?.buildRevision
        precondition(confirmedRevision == workspace.project?.workbookCoverage?.revision && workspace.workbookStatusCurrent)
        guard let observed = workspace.artifacts.first(where: { $0.path == ".blueprint/queue-review-fixture.md" }) else { fatalError("Missing updated plan") }
        precondition(workspace.project?.workbookCoverage?.entries.contains(where: { $0.path == observed.path && $0.hash == observed.hash }) == true)
        let submitted = try json(directory.appendingPathComponent("turn-started.json"))
        precondition((submitted["text"] as? String)?.contains("Specification revision: \(confirmedRevision ?? "").") == true)
        try FileManager.default.removeItem(at: capturedThread)
        try FileManager.default.removeItem(at: releaseThread)
        precondition(workspace.project?.developmentQueuePaused == nil && workspace.project?.developmentQueueNotice == nil)
        print("Workspace reapproval markers, manual-routine queue handoff, general build ordering and run-next-only passed")
    }

    /// An approved queue entry must survive a private-state write failure in memory and remain paused.
    @MainActor private static func verifyQueuePersistenceFailure(workspace: Workspace, directory: URL, store: ProjectStoreWriter) async throws {
        let release = directory.appendingPathComponent("release-held-queue-build")
        try? FileManager.default.removeItem(at: release)
        let held = await workspace.build(brief: "mock held queue build", runImprovements: false)
        precondition(held)
        let initial = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try initial.get()
        let metadata = directory.appendingPathComponent("state/projects.json")
        let saved = directory.appendingPathComponent("queue-persistence-backup.json")
        try FileManager.default.moveItem(at: metadata, to: saved)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: false)
        workspace.composer = "mock immediate build: queue save retry"
        let accepted = await workspace.sendDevelopmentDraft()
        precondition(accepted)
        try await until("queue write failure visible") { workspace.projectPersistenceError != nil }
        precondition(workspace.project?.developmentQueue?.first?.brief == "mock immediate build: queue save retry")
        precondition(workspace.project?.developmentQueuePaused == true && !workspace.canResumeDevelopmentQueue)
        try FileManager.default.removeItem(at: metadata)
        try FileManager.default.moveItem(at: saved, to: metadata)
        workspace.checkpointPrivateState()
        let savedResult = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, Error>, Never>) in
            store.flushProjects { continuation.resume(returning: $0) }
        }
        try savedResult.get()
        try await until("queue metadata save retry succeeded") { workspace.projectPersistenceError == nil }
        try Data().write(to: release)
        try await until("queue stays paused after writer completes") { !workspace.building }
        precondition(workspace.project?.developmentQueue?.count == 1 && workspace.project?.developmentQueuePaused == true)
        workspace.resumeDevelopmentQueue()
        try await until("persisted queue retry completed", timeout: 15) {
            !workspace.building && !workspace.startingBuild && workspace.project?.developmentQueue?.isEmpty == true
        }
        print("Workspace retained approved queued work through a failed private save and required explicit resume")
    }

    /// Wait for an actual asynchronous state transition with a finite test deadline.
    @MainActor private static func until(_ description: String, timeout: Int = 8, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock().now.advanced(by: .seconds(timeout))
        while !condition() {
            guard ContinuousClock().now < deadline else { throw BlueprintError(message: "Timed out: " + description) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func json(_ url: URL) throws -> JSON {
        guard let result = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON else {
            throw BlueprintError(message: "Invalid fixture reply: " + url.lastPathComponent)
        }
        return result
    }
}

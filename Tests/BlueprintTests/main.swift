import Foundation
import AppKit
import Darwin

// The owned child fixture holds a real interprocess lease until forcibly terminated by its parent.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--hold-lease" {
    let location = URL(fileURLWithPath: CommandLine.arguments[2])
    let lease = try ProjectStore.acquireInstanceLease(at: location)
    try Data().write(to: location.appendingPathComponent("child-ready"))
    withExtendedLifetime(lease) { Thread.sleep(forTimeInterval: 20) }
    exit(0)
}

/// Artifact access requires a current helper confirmation and rejects delayed replies.
func testProjectScope() {
    var scope = ProjectScope()
    let first = UUID(), second = UUID()
    precondition(!scope.isReady)
    scope.select(first)
    let firstRequest = scope.requestID
    precondition(!scope.isReady)
    scope.confirm(first, request: firstRequest)
    precondition(scope.isReady)
    scope.select(second)
    precondition(!scope.isReady)
    scope.confirm(first, request: firstRequest)
    precondition(!scope.isReady)
    let secondRequest = scope.requestID
    scope.confirm(second, request: secondRequest)
    precondition(scope.isReady)
    scope.invalidate()
    scope.confirm(second, request: secondRequest)
    precondition(!scope.isReady)
    scope.confirm(second, request: scope.requestID)
    precondition(scope.isReady)
    scope.select(nil)
    precondition(!scope.isReady)
}

testProjectScope()
print("Project root selection checks passed")

/// Persist and restore independent conversation and build metadata in an isolated directory.
func testProjectRoundTrip() throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    var project = Project(name: "Palette", root: "/sample")
    project.messages = [Message(role: "user", text: "A palette gallery"), Message(role: "assistant", text: "Two concepts", changedFiles: [".blueprint/product.md"])]
    let priority = ImprovementWorkItem(title: "Fix scroll hitch", detail: "Requested by user", userPriority: true)
    project.improvementWorkItems = ImprovementWorkItem.merge("""
        Blueprint work item: pending low | Inspect keyboard focus | Reproduce on compact screen
        Blueprint work item: pending high | Fix crash | Reproduce startup issue
        Blueprint work item: working | Fix scroll hitch | Captured a trace
        Blueprint work item: completed low | fix scroll hitch | Repeated interaction after fix
        Blueprint work item: invalid | Invalid finding | Ignored
        """, into: [priority])
    precondition(project.improvementWorkItems?.count == 3)
    precondition(project.improvementWorkItems?.first?.id == priority.id)
    precondition(project.improvementWorkItems?.first?.userPriority == true && project.improvementWorkItems?.first?.status == .completed)
    precondition(project.improvementWorkItems?.first?.effectivePriority == .high)
    precondition(ImprovementWorkItem.ordered(project.improvementWorkItems ?? []).map(\.title) == ["Fix crash", "Inspect keyboard focus", "Fix scroll hitch"])
    let example = "```text\r\nBlueprint work item: completed | Fix crash | Example only\r\n```\r\nBlueprint work item: working | Inspect keyboard focus | Observed focus issue"
    let exampleResults = ImprovementWorkItem.merge(example, into: project.improvementWorkItems ?? [])
    precondition(exampleResults.first(where: { $0.title == "Fix crash" })?.status == .pending)
    precondition(exampleResults.first(where: { $0.title == "Inspect keyboard focus" })?.status == .working)
    let exampleNarrative = Project.readableDevelopmentReport(example)
    precondition(exampleNarrative.contains("Blueprint work item: completed | Fix crash | Example only"))
    precondition(exampleNarrative.contains("**Inspect keyboard focus** (Working). Observed focus issue"))
    let reviewReport = "```text\r\nBlueprint test baseline: \"Fenced example\"\r\n```\r\nBlueprint test baseline: \"Current implementation\""
    let parsedReview = ProductTestReport.parse(reviewReport)
    precondition(parsedReview.records.count == 1)
    if case let .baseline(value) = parsedReview.records[0] { precondition(value == "Current implementation") }
    else { preconditionFailure("Expected only the unfenced Test baseline") }
    precondition(parsedReview.narrative.contains("Fenced example") && !parsedReview.narrative.contains("Current implementation"))
    project.draft = ProjectDraft(text: "Unsent idea", images: ["/sample/.blueprint/assets/reference.png"])
    project.specificationDraft = SpecificationDraft(original: Artifact(path: ".blueprint/product.md", text: "Earlier", hash: "original"), text: "Unfinished edit")
    project.buildThread = "development-thread"
    project.buildRevision = "abc123"
    project.buildStatus = "Completed"
    project.artifactChanges = [
        ArtifactChange(before: Artifact(path: ".blueprint/product.md", text: "", hash: nil), afterHash: "one"),
        ArtifactChange(before: Artifact(path: ".blueprint/product.md", text: "First", hash: "one"), afterHash: "two")
    ]
    try ProjectStore.save([project], to: temp)
    guard let restored = ProjectStore.load(from: temp).first else { fatalError("Project failed to restore") }
    precondition(restored.id == project.id)
    precondition(restored.messages.last?.changedFiles == [".blueprint/product.md"])
    precondition(restored.buildThread == "development-thread")
    precondition(restored.buildRevision == "abc123")
    precondition(restored.artifactChanges == project.artifactChanges)
    precondition(restored.draft == project.draft)
    precondition(restored.improvementWorkItems == project.improvementWorkItems)
    precondition(restored.specificationDraft == project.specificationDraft)
    let directoryMode = try FileManager.default.attributesOfItem(atPath: temp.path)[.posixPermissions] as? Int
    let fileMode = try FileManager.default.attributesOfItem(atPath: temp.appendingPathComponent("projects.json").path)[.posixPermissions] as? Int
    precondition(directoryMode == 0o700 && fileMode == 0o600)
}

/// Recommendation records remain distinct from the checklist until an explicit user decision and survive recovery.
func testSuggestedNextSteps() throws {
    var project = Project(name: "Suggestions", root: "/sample")
    let report = """
    Implementation verified.
    Blueprint next step: routine normal | Review keyboard focus | Tab order interrupted | Inspect and verify compact controls.
    Blueprint next step: review high | New export feature | Users may need portable data | Explore export formats before implementation.
    ```text
    Blueprint next step: routine high | Literal example | Example only | Do not parse.
    ```
    Blueprint next step: routine invalid | Invalid priority | Unknown | Ignore.
    Blueprint next step: routine low | Review empty states | Empty mode underexplained | Verify empty and populated states.
    Blueprint next step: routine high | Extra finding | Fourth recommendation | Do not grow the turn.
    """
    let items = ImprovementWorkItem.mergeSuggestions(report, turn: "turn-one", into: [])
    precondition(items.count == 3 && items.allSatisfy { $0.status == .suggested && !$0.isRoutineEligible })
    precondition(ImprovementWorkItem.recommendations(items).map(\.title) == ["New export feature", "Review keyboard focus", "Review empty states"])
    precondition((try? ImprovementWorkItem.resolveRecommendation("new EXPORT feature", request: "Implement ‘New export feature’.", items: items).id) == items[1].id)
    precondition((try? ImprovementWorkItem.resolveRecommendation(items[1].id.uuidString, request: "Implement \(items[1].id.uuidString).", items: items).id) == items[1].id)
    precondition((try? ImprovementWorkItem.resolveRecommendation("New export feature", request: "Implement another task", items: items)) == nil)
    precondition((try? ImprovementWorkItem.resolveRecommendation("New export", request: "Implement New export", items: items)) == nil)
    var duplicate = items[1]; duplicate.id = UUID()
    precondition((try? ImprovementWorkItem.resolveRecommendation("New export feature", request: "Implement New export feature", items: items + [duplicate])) == nil)
    duplicate.status = .dismissed
    precondition((try? ImprovementWorkItem.resolveRecommendation(duplicate.title, request: "Implement New export feature", items: [duplicate])) == nil)
    let preview = ImprovementWorkItem.recommendationPreview(items)
    precondition(preview.count == 3 && preview.first?.title == "New export feature")
    let ranked = ImprovementWorkItem.recommendations(items)
    let featured = ImprovementWorkItem.recommendations(items, featuring: ranked[2].id)
    precondition(featured.map(\.id) == [ranked[2].id, ranked[0].id, ranked[1].id])
    var closed = ranked[2]
    closed.status = .dismissed
    precondition(ImprovementWorkItem.recommendations(Array(ranked.prefix(2)) + [closed], featuring: closed.id) == Array(ranked.prefix(2)))
    precondition(ImprovementWorkItem.recommendations(items, featuring: UUID()) == ranked)
    precondition(ImprovementWorkItem.recommendationCountLabel(0) == "Next steps")
    precondition(ImprovementWorkItem.recommendationCountLabel(1) == "1 next step")
    precondition(ImprovementWorkItem.recommendationCountLabel(3) == "3 next steps")
    precondition(ImprovementWorkItem.recommendationReviewLabel(0) == "Review next steps")
    precondition(ImprovementWorkItem.recommendationReviewLabel(1) == "Review 1 next step")
    precondition(ImprovementWorkItem.recommendationReviewLabel(3) == "Review 3 next steps")
    for status in ImprovementWorkItem.Status.allCases {
        var item = items[0]
        item.status = status
        precondition(item.canEditRecommendationPriority == (status != .completed && status != .dismissed))
    }
    precondition(ImprovementWorkItem.mergeSuggestions(report, turn: "turn-one", into: items) == items)
    let stricter = ImprovementWorkItem.mergeSuggestions("Blueprint next step: review high | Review keyboard focus | Wider review needed | Discuss first.", turn: "turn-one", into: items)
    precondition(stricter[0].suggestion?.scope == .review && stricter[0].suggestion?.sourceTurns == ["turn-one"])
    let mixedFence = """
    ~~~~text
    ```
    Blueprint next step: review high | Literal nested fence | Example | Ignore.
    ~~~~
    Blueprint next step: routine normal | Valid after fence | Verified finding | Investigate.
    """
    precondition(ImprovementWorkItem.mergeSuggestions(mixedFence, turn: "fence-turn", into: []).map(\.title) == ["Valid after fence"])
    precondition(ImprovementWorkItem.removingSuggestionRecords(mixedFence).contains("Literal nested fence"))
    let windowsFence = mixedFence.replacingOccurrences(of: "\n", with: "\r\n")
    precondition(ImprovementWorkItem.mergeSuggestions(windowsFence, turn: "fence-turn", into: []).map(\.title) == ["Valid after fence"])
    precondition(ImprovementWorkItem.removingSuggestionRecords(windowsFence).contains("Literal nested fence"))
    precondition(!ImprovementWorkItem.removingSuggestionRecords(windowsFence).contains("Valid after fence"))
    var reviewed = items
    reviewed[0].status = .dismissed
    reviewed[0].priority = .low
    reviewed[0].prioritySetByUser = true
    reviewed[1].status = .pending
    precondition(ImprovementWorkItem.initialRecommendationFilter([]) == "Suggested")
    precondition(ImprovementWorkItem.initialRecommendationFilter(items) == "Suggested")
    precondition(ImprovementWorkItem.initialRecommendationFilter(Array(reviewed.prefix(2))) == "All")
    let nextReport = "Blueprint next step: routine high | review  keyboard focus | Reproduced again | Verify focus."
    reviewed = ImprovementWorkItem.mergeSuggestions(nextReport, turn: "turn-two", into: reviewed)
    precondition(reviewed.count == 3 && reviewed[0].id == items[0].id)
    precondition(reviewed[0].status == .dismissed && reviewed[0].effectivePriority == .low)
    precondition(reviewed[0].suggestion?.sourceTurns == ["turn-one", "turn-two"])
    let originalReport = Message(role: "development", text: "Original evidence", developmentTurnID: "turn-one")
    let repeatedReport = Message(role: "development", text: "Reproduced again", developmentTurnID: "turn-two")
    let adjacentReport = Message(role: "development", text: "Another finding", developmentTurnID: "turn-three")
    let wrongRole = Message(role: "user", text: "User context", developmentTurnID: "turn-one")
    precondition(items[0].recommendationEvidenceTurn == originalReport.developmentTurnID)
    precondition(reviewed[0].recommendationEvidenceTurn == repeatedReport.developmentTurnID)
    precondition(ImprovementWorkItem.recommendationSourceReports(for: [reviewed[0]], in: [originalReport, wrongRole])[reviewed[0].id]?.developmentTurnID != reviewed[0].recommendationEvidenceTurn)
    precondition(ImprovementWorkItem.recommendationSourceReports(for: [reviewed[0]], in: [originalReport, repeatedReport, wrongRole, adjacentReport])[reviewed[0].id]?.id == repeatedReport.id)
    precondition(ImprovementWorkItem.recommendationSourceReports(for: [reviewed[0]], in: [originalReport, wrongRole, adjacentReport])[reviewed[0].id]?.id == originalReport.id)
    precondition(ImprovementWorkItem.recommendationSourceReports(for: [reviewed[0]], in: [repeatedReport, wrongRole, adjacentReport])[reviewed[0].id]?.id == repeatedReport.id)
    precondition(ImprovementWorkItem.recommendationSourceReports(for: [reviewed[0]], in: [wrongRole, adjacentReport])[reviewed[0].id] == nil)
    let newestRepeat = Message(role: "development", text: "Final report", developmentTurnID: "turn-two")
    let batch = ImprovementWorkItem.recommendationSourceReports(
        for: reviewed, in: [originalReport, repeatedReport, adjacentReport, newestRepeat]
    )
    precondition(batch[reviewed[0].id]?.id == newestRepeat.id)
    precondition(batch[reviewed[1].id]?.id == originalReport.id)
    var retained = reviewed
    for repeatIndex in 1...12 {
        retained = ImprovementWorkItem.mergeSuggestions(nextReport, turn: "repeat-\(repeatIndex)", into: retained)
    }
    precondition(retained[0].suggestion?.sourceTurns.count == 10)
    precondition(retained[0].suggestion?.sourceTurns.prefix(2) == ["turn-one", "turn-two"])
    precondition(retained[0].suggestion?.sourceTurns.last == "repeat-12")
    let replay = "Blueprint next step: routine high | Review keyboard focus | Earlier partial evidence | Verify focus."
    retained = ImprovementWorkItem.mergeSuggestions(replay, turn: "turn-two", into: retained)
    precondition(retained[0].suggestion?.reason == "Reproduced again")
    precondition(ImprovementWorkItem.recommendationSourceReports(for: [retained[0]], in: [originalReport, repeatedReport])[retained[0].id]?.id == repeatedReport.id)
    // Older records may already have lost the evidence turn from their bounded history.
    retained[0].suggestion?.sourceTurns.removeAll { $0 == "turn-two" }
    retained = ImprovementWorkItem.mergeSuggestions(replay, turn: "turn-two", into: retained)
    precondition(retained[0].suggestion?.reason == "Reproduced again")
    let repeatedUnchanged = ImprovementWorkItem.mergeSuggestions(report, turn: "turn-two", into: items)
    precondition(ImprovementWorkItem.recommendationSourceReports(for: [repeatedUnchanged[0]], in: [originalReport, repeatedReport])[repeatedUnchanged[0].id]?.id == originalReport.id)
    let repeatedAfterReview = ImprovementWorkItem.mergeSuggestions(nextReport, turn: "turn-two", into: [items[0]].map {
        var item = $0
        item.status = .pending
        return item
    })
    precondition(ImprovementWorkItem.recommendationSourceReports(for: [repeatedAfterReview[0]], in: [originalReport, repeatedReport])[repeatedAfterReview[0].id]?.id == originalReport.id)
    precondition(!reviewed[1].isRoutineEligible)
    reviewed[1].userNotes = "Preserve workbook compatibility."
    reviewed[1].detail = "Latest fixture outcome."
    let discussion = reviewed[1].discussionPrompt
    precondition(discussion.contains("This is a discussion only") && discussion.contains("Requires explicit task review"))
    precondition(discussion.contains("Users may need portable data") && discussion.contains("Explore export formats before implementation."))
    precondition(discussion.contains("Latest fixture outcome.") && discussion.contains("Preserve workbook compatibility."))
    let attempts = """
    Blueprint work item: working high | Review keyboard focus | Attempt to reopen
    Blueprint work item: completed | New export feature | Attempt to approve wider scope
    Blueprint work item: working | Review empty states | Attempt to queue a proposal
    Blueprint work item: dismissed | Unexpected status | Ignore
    """
    precondition(ImprovementWorkItem.merge(attempts, into: reviewed) == reviewed)
    reviewed[2].status = .pending
    precondition(ImprovementWorkItem.routineQueue(reviewed, scoped: false, linkedItem: nil).map(\.id) == [reviewed[2].id])
    precondition(ImprovementWorkItem.routineQueue(reviewed, scoped: true, linkedItem: nil).isEmpty)
    precondition(ImprovementWorkItem.routineQueue(reviewed, scoped: true, linkedItem: reviewed[2].id).count == 1)
    precondition(ImprovementWorkItem.routineQueue(reviewed, scoped: false, linkedItem: nil, reserved: [reviewed[2].id]).isEmpty)
    precondition(ImprovementWorkItem.merge("Blueprint work item: working | Review empty states | Out of scope", into: reviewed, eligibleSuggestions: []) == reviewed)
    let queued = ImprovementWorkItem.merge("Blueprint work item: completed | Review empty states | Verified compact and wide layouts", into: reviewed)
    precondition(queued[2].status == .completed)
    project.improvementWorkItems = queued
    project.recordDevelopmentUpdate(turnID: "turn-one", title: "Development", state: "completed", summary: report)
    precondition(project.messages.last?.text.contains("Suggested next steps") == true)
    precondition(project.messages.last?.text.contains("Blueprint next step: review high") == false)
    let display = Project.presentableDevelopmentReport("Blueprint work item: completed high | Review empty states | Verified keyboard focus.\n" + report)
    precondition(display.contains("**Review empty states** (Completed, high priority). Verified keyboard focus."))
    precondition(display.contains("**Suggested next steps**") && display.contains("- New export feature"))
    precondition(!display.contains("completed high |") && !display.contains("- Extra finding"))
    let context = PlannerContext.currentDevelopment(project)
    precondition(context.contains("Review keyboard focus") && context.contains("requires explicit task review"))
    precondition(context.utf8.count < PlannerContext.developmentBudget)
    let longFindings: [ImprovementWorkItem] = (0..<1000).map { index in
        ImprovementWorkItem(title: "Finding \(index)", detail: String(repeating: "測", count: 600), priority: .high,
                            userNotes: String(repeating: "Investigate. ", count: 500))
    }
    let boundedFindings = ImprovementWorkItem.context(longFindings, budget: 4000, perItemBudget: 650)
    precondition(boundedFindings.utf8.count <= 4000 && boundedFindings.contains("Finding 0") && boundedFindings.contains("Finding 4"))
    let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
    precondition(restored.improvementWorkItems == project.improvementWorkItems)
    struct PreviousChecklistItem: Decodable {
        enum Status: String, Decodable { case pending, working, blocked, completed }
        let title: String
        let status: Status
        let detail: String
    }
    let compatible = try JSONDecoder().decode([PreviousChecklistItem].self, from: JSONEncoder().encode(queued))
    precondition(compatible[0].status == .blocked && compatible[1].status == .blocked)
    precondition(compatible[0].detail.contains("Await explicit recommendation review"))
    precondition(compatible[2].status == .completed)

    // A priority annotation is metadata, not part of a stable checklist title.
    let priorityItem = ImprovementWorkItem(title: "Named user follow-up", detail: "Requested by user", userPriority: true,
                                           priority: .high, prioritySetByUser: true, userNotes: "Keep these instructions.")
    let alias = ImprovementWorkItem(title: "Named user follow-up (user priority)", status: .completed, detail: "Verified by the agent.", priority: .high)
    let mergedPriority = ImprovementWorkItem.merge("Blueprint work item: completed high | Named user follow-up (user priority) | Verified by the agent.", into: [priorityItem])
    precondition(mergedPriority.count == 1 && mergedPriority[0].id == priorityItem.id && mergedPriority[0].status == .completed)
    precondition(ImprovementWorkItem.context([priorityItem]).contains("| Named user follow-up | user priority"))
    let repaired = ImprovementWorkItem.coalescingPriorityAliases([priorityItem, alias])
    precondition(repaired == mergedPriority && repaired[0].userNotes == priorityItem.userNotes)
    var intentionallyNamed = alias
    intentionallyNamed.prioritySetByUser = true
    precondition(ImprovementWorkItem.coalescingPriorityAliases([priorityItem, intentionallyNamed]).count == 2)

    // Explicit implementation associates the verified terminal outcome with the linked recommendation.
    project.developmentTaskRun = DevelopmentTaskRun(brief: "Review export", referenceImages: [], includeRoutines: false,
                                                    turnID: "explicit-turn", workItemID: reviewed[1].id)
    project.improvementWorkItems?[1].status = .working
    project.recordSuggestedTaskResult(turn: "wrong-turn", state: "completed", summary: "Verified", outcome: .complete)
    precondition(project.improvementWorkItems?[1].status == .working)
    project.recordSuggestedTaskResult(turn: "explicit-turn", state: "completed", summary: "Verified export.", outcome: .complete)
    precondition(project.improvementWorkItems?[1].status == .completed && project.improvementWorkItems?[1].detail == "Verified export.")
    precondition(project.improvementWorkItems?[1].suggestion?.proposedAction == "Explore export formats before implementation.")
    project.improvementWorkItems?[1].status = .pending
    project.recordSuggestedTaskResult(turn: "explicit-turn", state: "completed", summary: "Verified export.", outcome: .complete)
    precondition(project.improvementWorkItems?[1].status == .pending, "Replay must preserve an explicit reopen")

    // A related batch is bounded and requires distinct evidence for every member.
    let reports = (1...6).map { "Blueprint next step: review normal | Repair fixture \($0) | Evidence: Sources/Fixture.swift:42 | Verify the change." }
        + ["Blueprint next step: review normal | Repair documentation | Evidence: docs/guide.md:8 | Verify wording."]
    let findings = reports.enumerated().reduce([ImprovementWorkItem]()) { items, entry in
        ImprovementWorkItem.mergeSuggestions(entry.element, turn: "batch-source-\(entry.offset)", into: items)
    }
    let groups = RecommendationBatch.groups(findings, findings: [])
    precondition(groups.map(\.count) == [5, 1, 1])
    var large = findings[0]
    large.userNotes = String(repeating: "a", count: RecommendationBatch.scopeBudget)
    precondition(RecommendationBatch.groups([large, findings[1]], findings: []).map(\.count) == [1, 1])
    large.userNotes = "x"
    let spareBytes = RecommendationBatch.scopeBudget - RecommendationBatch.brief([large, findings[1]]).utf8.count
    large.userNotes = "x" + String(repeating: "é", count: spareBytes / 2) + String(repeating: "x", count: spareBytes % 2)
    precondition(RecommendationBatch.groups([large, findings[1]], findings: []).map(\.count) == [2])
    large.userNotes = (large.userNotes ?? "") + "x"
    precondition(RecommendationBatch.groups([large, findings[1]], findings: []).map(\.count) == [1, 1])
    var high = findings[0]
    high.priority = .high
    precondition(RecommendationBatch.groups([high, findings[1]], findings: []).map(\.count) == [1, 1])
    let members = Array(groups[0].prefix(2))
    let ids = members.map(\.id)
    project.improvementWorkItems = members
    project.developmentTaskRun = DevelopmentTaskRun(brief: RecommendationBatch.brief(members), referenceImages: [], includeRoutines: false,
        turnID: "batch-turn", observedWork: true, workItemID: ids[0], additionalWorkItemIDs: [ids[1]])
    let first = "Blueprint finding result: \(ids[0]) | complete | Verified first fixture."
    let second = "Blueprint finding result: \(ids[1]) | blocked | Fixture unavailable."
    let missing = first + "\nBlueprint task result: complete"
    precondition(project.recordTaskOutcome(turn: "batch-turn", state: "completed", summary: missing) == .unconfirmed)
    precondition(RecommendationBatch.results(in: first + "\n" + first).isEmpty)
    precondition(RecommendationBatch.results(in: "````\n```\n" + first + "\n````").isEmpty)
    precondition(RecommendationBatch.results(in: "```\n" + first + "\n```\n" + first).count == 1)
    precondition(RecommendationBatch.results(in: "```\r\n" + first + "\r\n```\r\n" + first).count == 1)
    let completedSecond = "Blueprint finding result: \(ids[1]) | complete | Verified second fixture."
    let complete = [first, completedSecond, "Blueprint task result: complete"].joined(separator: "\n")
    precondition(project.recordTaskOutcome(turn: "batch-turn", state: "completed", summary: complete) == .complete)
    let unrelated = "Blueprint finding result: \(findings[2].id) | complete | Outside the approved batch."
    let extra = [first, completedSecond, unrelated, "Blueprint task result: complete"].joined(separator: "\n")
    precondition(project.recordTaskOutcome(turn: "batch-turn", state: "completed", summary: extra) == .unconfirmed)
    let partial = [first, second, "Blueprint task result: incomplete"].joined(separator: "\n")
    let outcome = project.recordTaskOutcome(turn: "batch-turn", state: "completed", summary: partial)
    project.recordSuggestedTaskResult(turn: "batch-turn", state: "completed", summary: partial, outcome: outcome)
    precondition(project.improvementWorkItems?.map(\.status) == [.completed, .blocked])
    precondition(project.improvementWorkItems?.map(\.detail) == ["Verified first fixture.", "Fixture unavailable."])
    let restoredBatch = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
    precondition(restoredBatch.developmentTaskRun?.linkedWorkItemIDs == ids)
    project.improvementWorkItems = members
    project.developmentTaskRun?.turnID = "blocked-batch"
    let unfinished = "Blueprint finding result: \(ids[0]) | incomplete | More verification needed."
    let blocked = [unfinished, second, "Blueprint task result: blocked"].joined(separator: "\n")
    let blockedOutcome = project.recordTaskOutcome(turn: "blocked-batch", state: "completed", summary: blocked)
    project.recordSuggestedTaskResult(turn: "blocked-batch", state: "completed", summary: blocked, outcome: blockedOutcome)
    precondition(project.improvementWorkItems?.map(\.status) == [.pending, .blocked])

}

/// Handle unavailable metadata without opening a project or claiming a successful build.
func testMissingAndMalformedStore() throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    precondition(ProjectStore.load(from: temp).isEmpty)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    try Data("malformed".utf8).write(to: temp.appendingPathComponent("projects.json"))
    precondition(ProjectStore.load(from: temp).isEmpty)
    precondition(ProjectStore.loadResult(from: temp).warning != nil)
    try ProjectStore.save([], to: temp)
    let files = try FileManager.default.contentsOfDirectory(atPath: temp.path)
    precondition(files.contains { $0.hasPrefix("projects-recovery-") })
}

/// Restore valid records alongside damaged entries while retaining the original on save.
func testPartialStore() throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    let project = Project(name: "Recoverable", root: "/sample")
    let valid = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project))
    let damaged = try JSONSerialization.data(withJSONObject: [valid, ["name": "Damaged"]])
    let path = temp.appendingPathComponent("projects.json")
    try damaged.write(to: path)
    let result = ProjectStore.loadResult(from: temp)
    precondition(result.projects.count == 1 && result.projects.first?.id == project.id && result.warning != nil)
    try ProjectStore.save(result.projects, to: temp)
    let backup = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("projects-recovery-") }
    precondition(backup != nil)
    let preserved = try Data(contentsOf: backup!)
    precondition(preserved == damaged)
}

/// Tighten existing private metadata and reject replaced store objects.
func testPrivateStorePaths() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let privateStore = root.appendingPathComponent("private")
    try FileManager.default.createDirectory(at: privateStore, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    let project = Project(name: "Example", root: "/sample")
    let metadata = privateStore.appendingPathComponent("projects.json")
    try JSONEncoder().encode([project]).write(to: metadata)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: metadata.path)
    precondition(ProjectStore.load(from: privateStore).first?.id == project.id)
    let mode = try FileManager.default.attributesOfItem(atPath: metadata.path)[.posixPermissions] as? Int
    precondition(mode == 0o600)
    let stamp = try ProjectStore.save([project], to: privateStore)
    precondition(stamp != nil)
    let damaged = Data("external damage".utf8)
    try damaged.write(to: metadata, options: .atomic)
    try ProjectStore.save([project], to: privateStore, knownStamp: stamp)
    let recovery = try FileManager.default.contentsOfDirectory(at: privateStore, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("projects-recovery-") }
    precondition(recovery != nil)
    precondition((try? Data(contentsOf: recovery!)) == damaged)

    let outside = root.appendingPathComponent("outside.json")
    try JSONEncoder().encode([Project(name: "Outside", root: "/outside")]).write(to: outside)
    try FileManager.default.removeItem(at: metadata)
    try FileManager.default.createSymbolicLink(at: metadata, withDestinationURL: outside)
    precondition(ProjectStore.loadResult(from: privateStore).warning != nil)
    do { try ProjectStore.save([project], to: privateStore); preconditionFailure("Symlink write accepted") } catch {}
    precondition((try? JSONDecoder().decode([Project].self, from: Data(contentsOf: outside)))?.first?.name == "Outside")
    let instructions = privateStore.appendingPathComponent("planner.md")
    try FileManager.default.createSymbolicLink(at: instructions, withDestinationURL: outside)
    let suite = "local.blueprint.private-store-test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    precondition(ProjectStore.loadInstructions(from: privateStore, preferences: defaults) == Planning.instructions)
    precondition(ProjectStore.loadInstructionResult(from: privateStore, preferences: defaults).warning != nil)
    do { try ProjectStore.saveInstructions("unsafe", to: privateStore); preconditionFailure("Planner symlink write accepted") } catch {}
}

/// The private-state lease excludes independent opens and becomes available without deleting its file.
func testPrivateStoreLease() throws {
    let location = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: location) }
    var lease: ProjectStoreLease? = try ProjectStore.acquireInstanceLease(at: location)
    precondition(lease != nil)
    do {
        _ = try ProjectStore.acquireInstanceLease(at: location)
        preconditionFailure("Another open acquired the same private-state lease")
    } catch ProjectStoreLeaseError.inUse { }
    let lockFile = location.appendingPathComponent(".instance.lock")
    let mode = try FileManager.default.attributesOfItem(atPath: lockFile.path)[.posixPermissions] as? Int
    precondition(mode == 0o600)
    lease = nil
    lease = try ProjectStore.acquireInstanceLease(at: location)
    precondition(lease != nil && FileManager.default.fileExists(atPath: lockFile.path))
    lease = nil
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--hold-lease", location.path]
    try child.run()
    defer {
        if child.isRunning { child.terminate(); child.waitUntilExit() }
    }
    let ready = location.appendingPathComponent("child-ready")
    let deadline = Date().addingTimeInterval(5)
    while !FileManager.default.fileExists(atPath: ready.path), child.isRunning, Date() < deadline {
        Thread.sleep(forTimeInterval: 0.02)
    }
    precondition(FileManager.default.fileExists(atPath: ready.path) && child.isRunning)
    do {
        _ = try ProjectStore.acquireInstanceLease(at: location)
        preconditionFailure("A second process acquired the lease held by the child fixture")
    } catch ProjectStoreLeaseError.inUse { }
    Darwin.kill(child.processIdentifier, SIGKILL)
    child.waitUntilExit()
    precondition(child.terminationReason == .uncaughtSignal)
    lease = try ProjectStore.acquireInstanceLease(at: location)
    precondition(lease != nil, "The operating system did not release the private-state lease after process death")

    let outside = location.appendingPathComponent("outside-lock-fixture")
    let aliasLocation = location.appendingPathComponent("alias-state")
    let alias = aliasLocation.appendingPathComponent(".instance.lock")
    let marker = Data("ordinary fixture contents".utf8)
    try marker.write(to: outside)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: outside.path)
    try FileManager.default.createDirectory(at: aliasLocation, withIntermediateDirectories: false)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: outside)
    do { _ = try ProjectStore.acquireInstanceLease(at: aliasLocation); preconditionFailure("A symlink lease was accepted") } catch {}
    try FileManager.default.removeItem(at: alias)
    try FileManager.default.linkItem(at: outside, to: alias)
    do { _ = try ProjectStore.acquireInstanceLease(at: aliasLocation); preconditionFailure("A hard-linked lease was accepted") } catch {}
    let outsideMode = try FileManager.default.attributesOfItem(atPath: outside.path)[.posixPermissions] as? Int
    precondition(outsideMode == 0o644 && (try? Data(contentsOf: outside)) == marker)
}

try testProjectRoundTrip()
try testSuggestedNextSteps()
try testMissingAndMalformedStore()
try testPartialStore()
try testPrivateStorePaths()
try testPrivateStoreLease()
print("Private-state lease excluded concurrent opens and processes and recovered after fixture process exit")
print("Swift persistence and partial recovery checks passed")

/// Check included-only policy against exhaustion, expired identity and malformed responses.
func testAccountAccess() {
    precondition(AccountAccess.managed(["account": ["type": "chatgpt"]]))
    precondition(!AccountAccess.managed(["account": ["type": "apiKey"]]))
    precondition(!AccountAccess.managed(nil))
    precondition(AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimits": ["primary": ["usedPercent": 50]]]))
    precondition(!AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": false]))
    precondition(!AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimits": ["secondary": ["usedPercent": 100]]]))
    precondition(!AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimitsByLimitId": ["codex": ["spendControlReached": true]]]))
    precondition(!AccountAccess.permitsIncludedUsage(["rateLimits": ["primary": ["usedPercent": 0]]]))
    // JSONSerialization bridges numeric 1 to NSNumber, which can also cast to Swift Bool.
    let numericEntitlement = try! JSONSerialization.jsonObject(with: Data("{\"ordinaryUsageAllowed\":1}".utf8)) as! JSON
    precondition(!AccountAccess.permitsIncludedUsage(numericEntitlement))
    precondition(UsageAllowance(response: numericEntitlement) == nil)
    precondition(!AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimits": ["primary": ["usedPercent": "100"]]]))
    precondition(!AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimits": ["primary": ["usedPercent": true]]]))
    precondition(!AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimits": ["primary": ["usedPercent": -1]]]))
    precondition(!AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimits": ["spendControlReached": "false"]]))
    precondition(!AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimitsByLimitId": ["codex": "unavailable"]]))
    precondition(AccountAccess.permitsIncludedUsage(["ordinaryUsageAllowed": true, "rateLimits": ["primary": NSNull(), "spendControlReached": NSNull()]]))
}

/// Confirm precise account usage, server isolation and explicit workspace roots.
func testSessionBoundaries() {
    let time = Date(timeIntervalSince1970: 1234567890)
    let window: JSON = ["usedPercent": 25, "windowDurationMins": 300, "resetsAt": 1234567890.0]
    let allowance = UsageAllowance(response: ["ordinaryUsageAllowed": true, "rateLimits": ["primary": window]], checkedAt: time)
    precondition(allowance?.permitted == true && allowance?.windows.first?.name == "5-hour window")
    precondition(allowance?.windows.first?.resetsAt == time && allowance?.windows.first?.usedPercent == 25)
    precondition(UsageAllowance(response: ["ordinaryUsageAllowed": false])?.permitted == false)
    precondition(UsageAllowance(response: [:]) == nil)

    let root = "/tmp/blueprint-boundary"
    var readOnly: JSON = ["modelProvider": "openai", "cwd": root, "runtimeWorkspaceRoots": [], "isolatedDynamicTools": true, "approvalPolicy": "never",
        "sandbox": ["type": "readOnly", "networkAccess": false],
        "thread": ["id": "plan", "cwd": root, "modelProvider": "openai", "ephemeral": true, "environments": []]]
    precondition(SessionBoundary.planningThread(readOnly, folder: root) == "plan")
    readOnly["runtimeWorkspaceRoots"] = [root]
    precondition(SessionBoundary.planningThread(readOnly, folder: root) == nil)
    readOnly["runtimeWorkspaceRoots"] = []
    readOnly["isolatedDynamicTools"] = false
    precondition(SessionBoundary.planningThread(readOnly, folder: root) == nil)
    precondition(SessionBoundary.readOnlyThread(readOnly, folder: root) == "plan")
    readOnly["modelProvider"] = "external"
    precondition(SessionBoundary.readOnlyThread(readOnly, folder: root) == nil)

    var build: JSON = ["modelProvider": "openai", "cwd": root, "runtimeWorkspaceRoots": [root],
        "approvalPolicy": "on-request", "approvalsReviewer": "user",
        "sandbox": ["type": "workspaceWrite", "networkAccess": false, "writableRoots": []],
        "thread": ["id": "build", "cwd": root, "modelProvider": "openai", "ephemeral": false]]
    precondition(SessionBoundary.developmentThread(build, root: root) == "build")
    build["runtimeWorkspaceRoots"] = [root, "/outside"]
    precondition(SessionBoundary.developmentThread(build, root: root) == nil)
    build["runtimeWorkspaceRoots"] = [root]
    build["approvalsReviewer"] = "agent"
    precondition(SessionBoundary.developmentThread(build, root: root) == nil)
    build["approvalsReviewer"] = "user"
    build["sandbox"] = ["type": "workspaceWrite", "networkAccess": false, "writableRoots": ["/outside"]]
    precondition(SessionBoundary.developmentThread(build, root: root) == nil)
}

/// Verify bounded planning context, paged reads and local/web link classification.
func testPlanningContextAndLinks() throws {
    precondition(ExplicitDevelopmentRequest.parse("Please build it!") == .specification)
    precondition(ExplicitDevelopmentRequest.parse("  IMPLEMENT: Keep Case: exactly  ") == .scoped("Keep Case: exactly"))
    precondition(ExplicitDevelopmentRequest.parse("build:   ") == .missingBrief)
    precondition(ExplicitDevelopmentRequest.parse("Could we build this project?") == nil)
    precondition(ExplicitDevelopmentRequest.parse("image: build it") == nil)
    let longBrief = String(repeating: "Keep the original text 👋. ", count: 10_000)
    precondition(ExplicitDevelopmentRequest.kind("  Please IMPLEMENT: " + longBrief) == .scoped)
    precondition(ExplicitDevelopmentRequest.parse("  Please IMPLEMENT: " + longBrief + " ") == .scoped(longBrief.trimmingCharacters(in: .whitespacesAndNewlines)))
    precondition(ExplicitDevelopmentRequest.kind(longBrief) == nil)
    precondition(ExplicitDevelopmentRequest.kind("please build: \n\t") == .missingBrief)
    precondition(ExplicitDevelopmentRequest.parse(".build it.! ") == .specification)
    precondition(ExplicitDevelopmentRequest.kind("\nPlease .IMPLEMENT THE CURRENT SPECIFICATION!!.\u{00A0}") == .specification)
    precondition(ExplicitDevelopmentRequest.kind("Please .build it !") == nil)
    precondition(ExplicitDevelopmentRequest.kind("Please !build it\u{0301}") == nil)
    precondition(ExplicitDevelopmentRequest.kind("! Follow-up\n" + String(repeating: "Résumé 🚀\n", count: 4_000)) == nil)
    let first = Artifact(path: ".blueprint/spec.md", text: String(repeating: "A", count: 100_000), hash: "one")
    let second = Artifact(path: ".blueprint/other.md", text: String(repeating: "B", count: 100_000), hash: "two")
    let context = PlannerContext.specifications([first, second], budget: 100)
    precondition(context.utf8.count <= 100 && context.contains("read_artifact"))
    let selectedContext = PlannerContext.specifications([first, second], priorityPath: second.path, budget: 100)
    precondition(selectedContext.hasPrefix(second.path + "\n") && !selectedContext.contains(first.path))
    precondition(PlannerContext.specifications([first, second], priorityPath: ".blueprint/missing.md", budget: 100) == context)
    let workbook = [Artifact(path: ".blueprint/index.md", text: "# Workbook\nRead state and relevant requirements.", hash: "index"),
                    Artifact(path: ".blueprint/state.md", text: "# Current state\nVerified fixture outcome.", hash: "state"),
                    Artifact(path: ".blueprint/design.md", text: "# Design\n" + String(repeating: "Layout café 🧭; ", count: 5000), hash: "design"),
                    Artifact(path: ".blueprint/runtime.md", text: "# Runtime\n" + String(repeating: "Observed build and verification. ", count: 4500), hash: "runtime"),
                    Artifact(path: ".blueprint/search.md", text: "# Search\nRelevant search pagination outcome.\n" + String(repeating: "Search results. ", count: 4000), hash: "search")]
    let topic = "Improve search pagination"
    let catalog = PlannerContext.catalog(workbook, topic: topic, selected: ".blueprint/design.md")
    let routed = PlannerContext.excerpts(workbook, priorityPath: ".blueprint/design.md", topic: topic, budget: 8000)
    precondition(routed.paths.prefix(2) == [".blueprint/index.md", ".blueprint/design.md"] && routed.text.contains("Relevant search pagination outcome"))
    precondition(routed.text.utf8.count <= 8000 && catalog.utf8.count <= 2400)
    precondition(PlannerContext.catalog(Array(workbook.dropFirst())).contains("No workbook index observed"))
    precondition(PlannerContext.developmentRouting(workbook, topic: topic).contains("Consult .blueprint/index.md first"))
    precondition(!PlannerContext.developmentRouting(workbook, topic: topic).contains("Layout café"))
    let unindexed = Artifact(path: ".blueprint/audits/December review.md", text: "# Audit\nOutstanding work", hash: "audit")
    let allDocuments = workbook + (0..<120).map { number in
        Artifact(path: ".blueprint/plans/\(number)-long-filename-for-catalogue.md", text: "# Plan", hash: "plan-\(number)")
    } + [unindexed]
    precondition(WorkbookCoverage.instruction(allDocuments).contains("December review.md"))
    precondition(WorkbookCoverage.instruction(allDocuments).contains("\(allDocuments.count) Markdown documents"))
    precondition(!WorkbookCoverage.instruction(allDocuments).contains("Outstanding work"))
    var coverage = WorkbookCoverage(artifacts: workbook + [unindexed], revision: "submitted")
    coverage.turnID = "fixture-turn"
    let coverageReport = """
    Blueprint workbook: {"path":".blueprint/index.md","status":"reference","detail":"Reviewed the workbook map."}
    Blueprint workbook: {"path":".blueprint/audits/December review.md","status":"remaining","detail":"The second task still needs implementation."}
    Blueprint workbook: {"path":".blueprint/design.md","status":"verified","detail":"Checked layout."}
    Blueprint workbook: {"path":".blueprint/design.md","status":"remaining","detail":"Conflicting declaration."}
    Blueprint workbook: {"path":".blueprint/other-project.md","status":"verified","detail":"Unsubmitted path."}
    Blueprint task result: incomplete
    """
    coverage.record(turn: "unrelated-turn", state: "completed", summary: coverageReport, evidenceAvailable: true)
    precondition(coverage.reportedCount == 0)
    coverage.record(turn: "fixture-turn", state: "completed", summary: coverageReport, evidenceAvailable: true)
    precondition(coverage.reportedCount == 2 && coverage.outstandingCount == coverage.entries.count - 1)
    precondition(coverage.entries.first(where: { $0.path == unindexed.path })?.status == .remaining)
    precondition(coverage.entries.first(where: { $0.path == ".blueprint/design.md" })?.status == nil)
    coverage.record(turn: "fixture-turn", state: "completed", summary: coverageReport.replacingOccurrences(of: "\n", with: "\r\n"), evidenceAvailable: true)
    precondition(coverage.reportedCount == 2 && coverage.entries.first(where: { $0.path == unindexed.path })?.status == .remaining)
    coverage.record(turn: "fixture-turn", state: "completed", summary: "", evidenceAvailable: false)
    precondition(coverage.reportedCount == 2)
    precondition(coverage.changedPaths(in: workbook) == [unindexed.path])
    let edited = Artifact(path: first.path, text: "Changed confirmed requirement", hash: "edited")
    var finalCoverage = WorkbookCoverage(artifacts: [first, second], revision: "initial")
    finalCoverage.turnID = "final-turn"
    finalCoverage.reconcileInventory(artifacts: [edited, unindexed], revision: "final", issue: nil)
    let finalReport = """
    Blueprint workbook: {"path":".blueprint/spec.md","status":"verified","detail":"Prior verification."}
    Blueprint workbook: {"path":".blueprint/other.md","status":"verified","detail":"Prior verification."}
    Blueprint workbook: {"path":".blueprint/audits/December review.md","status":"remaining","detail":"New outstanding requirement."}
    """
    finalCoverage.record(turn: "final-turn", state: "completed", summary: finalReport, evidenceAvailable: true)
    precondition(finalCoverage.deliveryOutcome == .incomplete && finalCoverage.outstandingCount == 3)
    precondition(finalCoverage.entries.first(where: { $0.path == first.path })?.status == .review)
    precondition(finalCoverage.entries.first(where: { $0.path == second.path })?.status == .review)
    precondition(finalCoverage.entries.first(where: { $0.path == unindexed.path })?.status == .remaining)
    let finalStatus = WorkbookStatusDocument.render(finalCoverage)
    precondition(finalStatus.contains("New outstanding requirement."))
    precondition(finalStatus.contains("[audits/December review.md](audits/December%20review.md)"))
    precondition(!finalStatus.contains("[other.md](other.md)"))
    precondition(ArtifactLinkDestination.resolve(URL(string: "audits/December%20review.md")!, root: "/fixture", originatingArtifact: WorkbookStatusDocument.path) == .artifact(unindexed.path))
    let matchingReport = finalReport.replacingOccurrences(of: "Prior verification.", with: "Matched final bytes.")
        .replacingOccurrences(of: "\"path\":\".blueprint/spec.md\"", with: "\"path\":\".blueprint/spec.md\",\"hash\":\"edited\"")
    finalCoverage.record(turn: "final-turn", state: "completed", summary: matchingReport, evidenceAvailable: true)
    precondition(finalCoverage.entries.first(where: { $0.path == first.path })?.status == .verified)
    precondition(finalCoverage.outstandingCount == 2)
    precondition(finalCoverage.changedPaths(in: [edited, unindexed]).isEmpty)
    precondition(finalCoverage.changedPaths(in: [first, unindexed]) == [first.path])
    let explicitDigestReport = matchingReport.replacingOccurrences(of: "\"hash\":\"edited\"", with: "\"sha256\":\"edited\"")
    finalCoverage.record(turn: "final-turn", state: "completed", summary: explicitDigestReport, evidenceAvailable: true)
    precondition(finalCoverage.entries.first(where: { $0.path == first.path })?.status == .verified)
    let conflictingDigestReport = explicitDigestReport.replacingOccurrences(of: "\"sha256\":\"edited\"", with: "\"sha256\":\"edited\",\"hash\":\"conflicting\"")
    finalCoverage.record(turn: "final-turn", state: "completed", summary: conflictingDigestReport, evidenceAvailable: true)
    precondition(finalCoverage.entries.first(where: { $0.path == first.path })?.status == .review)
    var unavailableCoverage = WorkbookCoverage(artifacts: [first], revision: "initial")
    unavailableCoverage.turnID = "final-turn"
    unavailableCoverage.reconcileInventory(artifacts: [], revision: "initial", issue: "Unreadable workbook")
    unavailableCoverage.record(turn: "final-turn", state: "completed", summary: finalReport, evidenceAvailable: true)
    precondition(unavailableCoverage.deliveryOutcome == .incomplete && unavailableCoverage.summary.contains("Unreadable workbook"))
    let checklist = Artifact(path: ".blueprint/checklist.md", text: "# Confirmed requirements\n- [ ] **REQ-01: First feature**\n- [ ] **REQ-02: Second feature**\n\n```md\n- [ ] **EX-01: Example only**\n```\n\n## Historical proposal\n- [ ] **OLD-01: Deferred work**", hash: "checklist")
    let windowsChecklist = Artifact(path: checklist.path, text: checklist.text.replacingOccurrences(of: "\n", with: "\r\n"), hash: "windows-checklist")
    let windowsCoverage = WorkbookCoverage(artifacts: [windowsChecklist], revision: "windows")
    precondition(windowsCoverage.entries.first?.requiredCriterionIDs == ["REQ-01", "REQ-02"])
    let windowsRequirements = ProductTestRequirementEvidence(revision: "windows", artifacts: [windowsChecklist])
    precondition(windowsRequirements.confirms(path: checklist.path, section: ["Confirmed requirements"], quote: "- [ ] **REQ-01: First feature**\r\n- [ ] **REQ-02: Second feature**", revision: "windows"))
    precondition(!windowsRequirements.confirms(path: checklist.path, section: ["Confirmed requirements"], quote: "- [ ] **EX-01: Example only**", revision: "windows"))
    var criterionCoverage = WorkbookCoverage(artifacts: [checklist], revision: "criteria")
    criterionCoverage.turnID = "criterion-turn"
    let oneVerified = #"Blueprint workbook: {"path":".blueprint/checklist.md","status":"verified","detail":"First feature passed.","criteria":[{"id":"REQ-01","status":"verified","evidence":"Fixture verified."}]}"#
    criterionCoverage.record(turn: "criterion-turn", state: "completed", summary: oneVerified, evidenceAvailable: true)
    precondition(criterionCoverage.deliveryOutcome == .incomplete && criterionCoverage.outstandingCriterionCount == 1)
    precondition(criterionCoverage.entries.first?.criteria?.contains(where: { $0.id == "REQ-02" && $0.status == .review }) == true)
    precondition(WorkbookStatusDocument.render(criterionCoverage).contains("REQ-02"))
    precondition(criterionCoverage.entries.first?.openCriteria.map(\.id) == ["REQ-02"])
    precondition(WorkbookCoverage.criterionTitle("REQ-02", in: checklist) == "Second feature")
    precondition(WorkbookCoverage.criterionTitle("EX-01", in: checklist) == nil)
    let checkedChecklist = Artifact(path: checklist.path, text: checklist.text.replacingOccurrences(of: "[ ] **REQ-", with: "[x] **REQ-"), hash: "checked")
    var continuationCoverage = WorkbookCoverage(artifacts: [checkedChecklist], revision: "continuation", priorCoverage: criterionCoverage)
    continuationCoverage.turnID = "continuation-turn"
    precondition(continuationCoverage.entries.first?.requiredCriterionIDs == ["REQ-01", "REQ-02"])
    continuationCoverage.record(turn: "continuation-turn", state: "completed", summary: oneVerified, evidenceAvailable: true)
    precondition(continuationCoverage.deliveryOutcome == .incomplete && continuationCoverage.outstandingCriterionCount == 1)
    precondition(WorkbookCoverage.instruction([checkedChecklist], priorCoverage: criterionCoverage).contains("REQ-01, REQ-02"))
    let retired = Artifact(path: checklist.path, text: "# Historical proposal\n- [x] **REQ-01: First feature**\n- [x] **REQ-02: Second feature**", hash: "retired")
    precondition(WorkbookCoverage(artifacts: [retired], revision: "retired", priorCoverage: criterionCoverage).entries.first?.requiredCriterionIDs == nil)
    let allVerified = #"Blueprint workbook: {"path":".blueprint/checklist.md","status":"verified","detail":"Both features passed.","criteria":[{"id":"REQ-01","status":"verified","evidence":"Fixture verified."},{"id":"REQ-02","status":"verified","evidence":"Second fixture verified."}]}"#
    criterionCoverage.record(turn: "criterion-turn", state: "completed", summary: allVerified, evidenceAvailable: true)
    precondition(criterionCoverage.deliveryOutcome == .complete && criterionCoverage.outstandingCriterionCount == 0)
    criterionCoverage.record(turn: "criterion-turn", state: "completed", summary: "````\n```\n" + allVerified + "\n````", evidenceAvailable: true)
    precondition(criterionCoverage.deliveryOutcome == .unconfirmed && criterionCoverage.outstandingCriterionCount == 2)
    criterionCoverage.record(turn: "criterion-turn", state: "completed", summary: "```\n" + allVerified + "\n```\n" + allVerified, evidenceAvailable: true)
    precondition(criterionCoverage.deliveryOutcome == .complete)
    let conflictingUnchanged = allVerified.replacingOccurrences(of: "\"path\":\".blueprint/checklist.md\"", with: "\"path\":\".blueprint/checklist.md\",\"hash\":\"one\",\"sha256\":\"two\"")
    criterionCoverage.record(turn: "criterion-turn", state: "completed", summary: conflictingUnchanged, evidenceAvailable: true)
    precondition(criterionCoverage.deliveryOutcome == .incomplete)
    let duplicateCriterion = allVerified.replacingOccurrences(of: "REQ-02", with: "REQ-01")
    criterionCoverage.record(turn: "criterion-turn", state: "completed", summary: duplicateCriterion, evidenceAvailable: true)
    precondition(criterionCoverage.deliveryOutcome == .incomplete)
    let renderedCoverage = WorkbookStatusDocument.render(coverage)
    precondition(WorkbookStatusDocument.isManaged(renderedCoverage) && !WorkbookStatusDocument.isManaged(renderedCoverage + "User edit"))
    precondition(renderedCoverage.contains("Outstanding work and review") && renderedCoverage.contains("December review.md"))
    let statusArtifact = Artifact(path: WorkbookStatusDocument.path, text: "External edits", hash: "external")
    var statusCoverage = WorkbookCoverage(artifacts: [statusArtifact], revision: "submitted")
    statusCoverage.turnID = "fixture-turn"
    precondition(WorkbookStatusDocument.render(statusCoverage).contains("workbook-status.md · Not reported"))
    let statusPath = WorkbookStatusDocument.path
    for status in ["review", "reference"] {
        let report = """
        Blueprint workbook: {"path":"\(statusPath)","status":"\(status)","detail":"Checked coverage record ownership."}
        """
        statusCoverage.record(turn: "fixture-turn", state: "completed", summary: report, evidenceAvailable: true)
        let rendered = WorkbookStatusDocument.render(statusCoverage)
        precondition(rendered.contains("workbook-status.md ·") == (status == "review"))
        precondition(rendered.contains("Checked coverage record ownership.") == (status == "review"))
    }
    let validCoverage = #"Blueprint workbook: {"path":".blueprint/design.md","status":"verified","detail":"Checked layout."}"#
    let invalidCoverage = #"Blueprint workbook: {"path":".blueprint/design.md","status":"done","detail":"Conflicting status."}"#
    for report in [validCoverage + "\n" + invalidCoverage, invalidCoverage + "\n" + validCoverage] {
        coverage.record(turn: "fixture-turn", state: "completed", summary: report, evidenceAvailable: true)
        precondition(coverage.entries.first(where: { $0.path == ".blueprint/design.md" })?.status == nil)
    }
    var coverageProject = Project(name: "Coverage fixture", root: "/fixture")
    coverageProject.pendingWorkbookCoverage = WorkbookCoverage(artifacts: workbook, revision: "pending")
    coverageProject.buildSubmissionPending = true
    coverageProject.confirmBuildTurn("confirmed")
    precondition(coverageProject.workbookCoverage?.turnID == "confirmed" && coverageProject.pendingWorkbookCoverage == nil)
    let restoredCoverageProject = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(coverageProject))
    precondition(restoredCoverageProject.workbookCoverage == coverageProject.workbookCoverage)
    let largeReviewDocument = Artifact(path: ".blueprint/plans/audit.md", text: String(repeating: "é", count: 50001), hash: "audit")
    var reviewSession = WorkbookReviewSession(artifacts: [workbook[0], largeReviewDocument], revision: "review")
    precondition((try? reviewSession.inventory(offset: 0, limit: 1))?.contains("Next offset: 1") == true)
    _ = try reviewSession.inventory(offset: 1, limit: 1)
    do {
        try reviewSession.submit(summary: "Premature", issues: [])
        preconditionFailure("An unread workbook must not produce a review")
    } catch { }
    _ = try reviewSession.read(path: workbook[0].path, offset: 0, limit: 50000)
    _ = try reviewSession.read(path: largeReviewDocument.path, offset: 50000, limit: 1)
    do {
        _ = try reviewSession.stage(path: largeReviewDocument.path, text: nil, reason: "Unread sections")
        preconditionFailure("A gap in document coverage must prevent removal")
    } catch { }
    _ = try reviewSession.read(path: largeReviewDocument.path, offset: 0, limit: 50000)
    do {
        _ = try reviewSession.stage(path: ".blueprint/../source.md", text: "Forbidden", reason: "Invalid")
        preconditionFailure("Traversal must be rejected")
    } catch { }
    _ = try reviewSession.stage(path: largeReviewDocument.path, text: nil, reason: "Completed plan; preserved elsewhere")
    _ = try reviewSession.stage(path: workbook[0].path, text: "# Updated workbook", reason: "Consolidate evidence")
    try reviewSession.submit(summary: "Reviewed", issues: ["Native verification remains"])
    precondition(reviewSession.proposal?.changes.map(\.action) == ["Update", "Remove"])
    precondition(reviewSession.proposal?.matches([largeReviewDocument, workbook[0]]) == true)
    precondition(reviewSession.proposal?.matches([workbook[0]]) == false)
    let linkedIndex = Artifact(path: ".blueprint/index.md", text: "[Audit](plans/audit.md#work)\n`[sample](plans/absent.md)`", hash: "linked")
    var linkedReview = WorkbookReviewSession(artifacts: [linkedIndex, largeReviewDocument], revision: "linked")
    _ = try linkedReview.inventory(offset: 0, limit: 50)
    _ = try linkedReview.read(path: linkedIndex.path, offset: 0, limit: 50000)
    _ = try linkedReview.read(path: largeReviewDocument.path, offset: 0, limit: 50000)
    _ = try linkedReview.read(path: largeReviewDocument.path, offset: 50000, limit: 50000)
    _ = try linkedReview.stage(path: largeReviewDocument.path, text: nil, reason: "Consolidated")
    do {
        try linkedReview.submit(summary: "Would break the index", issues: [])
        preconditionFailure("Retiring a referenced plan must not break its live links")
    } catch { }
    _ = try linkedReview.stage(path: linkedIndex.path, text: "# Workbook\nCompleted plan evidence incorporated.", reason: "Update retired link")
    try linkedReview.submit(summary: "Consolidated", issues: [])
    precondition(linkedReview.proposal?.changes.count == 2)
    precondition(WorkbookLinkAudit.targets(in: "[Audit](../December%20review.MARKDOWN#work)", from: ".blueprint/plans/index.md") == [".blueprint/December review.MARKDOWN"])
    let headingDoc = Artifact(path: ".blueprint/audit.md", text: "# Work\n\n# Evidence", hash: "heading")
    let headingIndex = Artifact(path: ".blueprint/index.md", text: "[Work](audit.md#work)", hash: "heading-index")
    let renamedHeading = WorkbookReviewProposal.Change(path: headingDoc.path, expectedHash: headingDoc.hash, text: "# Renamed work", reason: "Restructure")
    let auditFindings = WorkbookLinkAudit.inspect(artifacts: [headingDoc, headingIndex], supportingFiles: [], changes: [renamedHeading])
    precondition(auditFindings.introduced == [".blueprint/index.md → .blueprint/audit.md#work"])
    let historyBatch = UUID()
    let historyRecords = [ArtifactChange(before: first, afterHash: "first-after"),
                          ArtifactChange(before: second, afterHash: "second-after"),
                          ArtifactChange(before: workbook[0], afterHash: "index-after", workbookBatchID: historyBatch),
                          ArtifactChange(before: workbook[1], afterHash: "state-after", workbookBatchID: historyBatch)]
    let historyReview = ArtifactHistoryRetentionReview.prepare(projectID: coverageProject.id, history: historyRecords, keepLatest: 1)
    precondition(historyReview.keptCount == 2 && historyReview.removeIDs == historyRecords.prefix(2).map(\.id))
    precondition(historyReview.payloadBytes == first.text.utf8.count + second.text.utf8.count)
    precondition(historyReview.matches(projectID: coverageProject.id, history: historyRecords))
    precondition(!historyReview.matches(projectID: coverageProject.id, history: Array(historyRecords.dropFirst())))
    let oldChat = [Message(role: "user", text: String(repeating: "Earlier discussion café. ", count: 4000))]
    var benchmarkProject = Project(name: "Workbook fixture", root: "/fixture")
    benchmarkProject.buildSummary = String(repeating: "Verified outcome ✅. ", count: 1000)
    let newChat = PlannerContext.conversation(oldChat)
    let newDevelopment = PlannerContext.currentDevelopment(benchmarkProject)
    precondition(newChat.utf8.count <= PlannerContext.chatBudget && newDevelopment.utf8.count <= PlannerContext.developmentBudget)
    let legacyOrdered = [workbook[2]] + workbook.filter { $0.path != workbook[2].path }
    var remaining = 100_000
    var legacyParts: [String] = []
    for document in legacyOrdered where remaining > 0 {
        let header = String((document.path + "\n").prefix(remaining)); remaining -= header.count
        let body = String(document.text.prefix(remaining)); remaining -= body.count
        legacyParts.append(header + body)
    }
    let legacyWorkbook = legacyParts.joined(separator: "\n\n")
    let before = PlannerContext.planningPrompt(name: benchmarkProject.name, revision: "fixture", workbook: legacyWorkbook, history: "user: " + String(oldChat[0].text.suffix(39_994)), development: "Latest build summary: " + String(benchmarkProject.buildSummary!.prefix(5000)), request: topic)
    let after = PlannerContext.planningPrompt(name: benchmarkProject.name, revision: "fixture", workbook: catalog + "\n" + routed.text, history: newChat, development: newDevelopment, request: topic)
    precondition(after.utf8.count < before.utf8.count / 4)
    print("Workbook prompt benchmark (same five documents, request and wrapper; former 100k document/40k chat/5k summary limits): \(before.count) characters / \(before.utf8.count) bytes -> \(after.count) characters / \(after.utf8.count) bytes")
    let history = PlannerContext.conversation([Message(role: "user", text: "Old"), Message(role: "assistant", text: String(repeating: "x", count: 1000) + "Final")], budget: 30)
    precondition(history.hasSuffix("Final") && history.utf8.count <= 30)
    precondition(PlannerContext.conversation([Message(role: "assistant", text: "Partial", status: "interrupted")]).contains("assistant (interrupted): Partial"))
    var evolving = Project(name: "Evolving project", root: "/sample")
    evolving.messages = [Message(role: "user", text: "Fix the old button")]
    evolving.recordDevelopmentUpdate(turnID: "button", title: "Button", state: "completed", summary: "Button fixed and interaction verified")
    for number in 0..<15 {
        evolving.recordDevelopmentUpdate(turnID: "later-\(number)", title: "Improvement \(number)", state: "completed", summary: "New work \(number)")
    }
    evolving.recordDevelopmentUpdate(turnID: "later-14", title: "Duplicate", state: "completed", summary: "Duplicate result")
    precondition(evolving.messages.filter { $0.role == "development" }.count == 16)
    let latestState = PlannerContext.currentDevelopment(evolving)
    precondition(latestState.contains("New work 14") && !latestState.contains("Fix the old button"))
    let olderResult = try PlannerContext.developmentHistory(evolving, query: "button", offset: 0, limit: 10)
    precondition(olderResult.contains("Button fixed and interaction verified"))
    let allResults = try PlannerContext.developmentHistory(evolving, query: "", offset: 0, limit: 2)
    precondition(allResults.contains("offset 2") && allResults.contains("New work 14"))
    precondition(QueuedDevelopmentTask.title(for: "Title: Welcome first-time hikers. Edit only the landing page.") == "Welcome first-time hikers")
    precondition(QueuedDevelopmentTask.title(for: String(repeating: "Long ", count: 80)).count <= 100)
    precondition(QueuedDevelopmentTask.title(for: "Complete the long scope", preferred: "Reviewed title") == "Reviewed title")
    let firstProposal = PreparedDevelopmentTask(brief: "First scope", requestedMessage: "First request", images: [])
    let secondProposal = PreparedDevelopmentTask(brief: "Second scope", requestedMessage: "Second request", images: [])
    evolving.addPreparedTask(firstProposal)
    evolving.addPreparedTask(secondProposal)
    evolving.developmentQueue = [QueuedDevelopmentTask(brief: "Approved scope", originalRequest: "Original request",
        images: [], includeRoutines: false, workItemID: nil, revision: "reviewed",
        referenceHashes: [:], approvedRoutines: [])]
    evolving.developmentQueuePaused = true
    let restoredQueue = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(evolving))
    precondition(restoredQueue.preparedTasks == [firstProposal, secondProposal])
    precondition(restoredQueue.developmentQueue == evolving.developmentQueue && restoredQueue.developmentQueuePaused == true)
    let concept = Artifact(path: ".blueprint/designs/preview.html", text: "<html></html>", hash: "html-one")
    let screenshot = Artifact(path: ArtifactRevision.snapshotPath(for: concept.path, viewport: "Mobile"), text: "", hash: "snapshot")
    let changedScreenshot = Artifact(path: screenshot.path, text: "", hash: "different-snapshot")
    let source = [concept]
    precondition(ArtifactRevision.full(source) != ArtifactRevision.full(source + [screenshot]))
    precondition(ArtifactRevision.queueScope(source) == ArtifactRevision.queueScope(source + [screenshot]))
    precondition(ArtifactRevision.queueScope(source + [screenshot]) == ArtifactRevision.queueScope(source + [changedScreenshot]))
    let changedConcept = Artifact(path: concept.path, text: "<html>Changed</html>", hash: "html-two")
    precondition(ArtifactRevision.queueScope([changedConcept, screenshot]) != ArtifactRevision.queueScope(source + [screenshot]))
    let authoredImage = Artifact(path: ".blueprint/assets/reference.png", text: "", hash: "reference")
    precondition(ArtifactRevision.queueScope(source + [authoredImage]) != ArtifactRevision.queueScope(source))
    precondition(ArtifactRevision.queueScope([screenshot]) != ArtifactRevision.queueScope([]))
    let taskPage = try PlannerContext.taskQueue(restoredQueue, offset: 0, limit: 1)
    precondition(taskPage.contains("Approved waiting: 1") && taskPage.contains("Unapproved drafts: 2") && taskPage.contains("Next offset: 1"))
    let queueDetail = try PlannerContext.taskQueue(restoredQueue, offset: 0, limit: 1, taskID: restoredQueue.developmentQueue![0].id.uuidString)
    precondition(queueDetail.contains("Approved scope") && queueDetail.contains("Original request"))
    let draftDetail = try PlannerContext.taskQueue(restoredQueue, offset: 0, limit: 1, taskID: secondProposal.id.uuidString)
    precondition(draftDetail.contains("Unapproved task draft") && draftDetail.contains("Second scope"))
    precondition((try? PlannerContext.taskQueue(restoredQueue, offset: 0, limit: 1, taskID: UUID().uuidString)) == nil)
    let queueContext = PlannerContext.currentDevelopment(restoredQueue)
    precondition(queueContext.contains("Approved development queue (paused, 1 total") &&
                 queueContext.contains("Approved scope (approved waiting)") &&
                 queueContext.contains("Task drafts awaiting approval (2 total") &&
                 queueContext.contains("First scope") && queueContext.contains("Second scope"))
    var priorQueue = restoredQueue
    priorQueue.developmentQueue?[0].brief = "Approved scope\n\nOriginal user request:\nOriginal request"
    priorQueue.restoreDevelopmentQueue()
    precondition(priorQueue.developmentQueue?.first?.brief == "Approved scope")
    precondition(priorQueue.developmentQueue?.first?.originalRequest == "Original request")
    var mixedQueue = restoredQueue
    let scoped = restoredQueue.developmentQueue![0]
    var general = scoped
    general.id = UUID()
    general.brief = nil
    general.reviewReason = "Specification changed since this task was approved."
    var lateScoped = scoped
    lateScoped.id = UUID()
    lateScoped.reviewReason = "Specification changed while preparing the queued task."
    var referenceReview = scoped
    referenceReview.id = UUID()
    referenceReview.reviewReason = "Reference images changed or are unavailable."
    mixedQueue.developmentQueue = [general, scoped, lateScoped, referenceReview]
    mixedQueue.restoreDevelopmentQueue()
    precondition(mixedQueue.developmentQueue?.map(\.id) == [scoped.id, lateScoped.id, referenceReview.id, general.id])
    precondition(mixedQueue.developmentQueue?.map(\.reviewReason) == [nil, nil, referenceReview.reviewReason, nil])
    precondition(mixedQueue.developmentQueuePaused == true)
    var preflight = restoredQueue
    let queuedID = preflight.developmentQueue![0].id
    preflight.developmentQueue?[0].dispatching = true
    preflight.developmentQueue?[0].submissionStarted = false
    preflight.restoreDevelopmentQueue()
    precondition(preflight.developmentQueue?.first?.dispatching == false && preflight.developmentQueuePaused == true)
    var uncertain = preflight
    uncertain.developmentQueue?[0].dispatching = true
    uncertain.developmentQueue?[0].submissionStarted = true
    uncertain.buildSubmissionPending = true
    uncertain.buildTurnID = "earlier"
    uncertain.developmentTaskRun = DevelopmentTaskRun(brief: "Approved scope", referenceImages: [], includeRoutines: false, queuedTaskID: queuedID)
    uncertain.restoreDevelopmentQueue()
    precondition(uncertain.developmentQueue?.first?.dispatching == true)
    uncertain.reconcileBuildTurn("earlier", status: "inProgress")
    precondition(uncertain.developmentQueue?.first?.id == queuedID && uncertain.buildSubmissionPending == true)
    uncertain.reconcileBuildTurn("acknowledged", status: "completed")
    precondition(uncertain.developmentQueue?.isEmpty == true && uncertain.developmentTaskRun?.turnID == "acknowledged")
    evolving.removePreparedTask(secondProposal.id)
    precondition(evolving.preparedTasks == [firstProposal])
    evolving.messages.append(Message(role: "user", text: "Current question", status: "pending"))
    evolving.recordDevelopmentUpdate(turnID: "concurrent", title: "Later fix", state: "completed", summary: "Fixed while planning")
    precondition(evolving.messages.last?.status == "pending")
    let excerpt = try PlannerContext.excerpt("abcdefghi", offset: 3, limit: 3)
    precondition(excerpt.contains("def") && excerpt.contains("offset 6"))
    let longDocument = String(repeating: "é", count: 100_000) + "Exact final requirement."
    let distantExcerpt = try PlannerContext.excerpt(longDocument, offset: 100_000, limit: 100)
    precondition(distantExcerpt.contains("Exact final requirement.") && distantExcerpt.contains("End of document"))
    precondition(PlannerContext.bounded(String(repeating: "🧭", count: 100), bytes: 13).utf8.count == 12)
    let discoveryArtifacts = (0..<150).map { number in
        Artifact(path: ".blueprint/\(number)-\(String(repeating: "catalog", count: 10)).md", text: "# Common heading \(number)", hash: "fixture")
    } + [Artifact(path: ".blueprint/東京.md", text: "# Résumé verification", hash: "unicode"),
         Artifact(path: ".blueprint/designs/concept.html", text: "<title>Mobile catalogue</title><h1>Design</h1>", hash: "html"),
         Artifact(path: "other/private.md", text: "# Résumé verification", hash: nil),
         Artifact(path: ".blueprint/../escape.md", text: "# Résumé verification", hash: nil),
         Artifact(path: ".blueprint/outside.html", text: "<h1>Résumé verification</h1>", hash: nil)]
    precondition(!PlannerContext.catalog(discoveryArtifacts).contains("東京.md"))
    let pageOne = try PlannerContext.discoverArtifacts(discoveryArtifacts, query: "", offset: 0, limit: 20)
    let pageTwo = try PlannerContext.discoverArtifacts(discoveryArtifacts, query: "", offset: 20, limit: 20)
    precondition(pageOne.contains("152") && pageOne.contains("next offset 20") && pageTwo.contains("next offset 40") && pageOne != pageTwo)
    precondition(pageOne.utf8.count <= 8000)
    let unicodePage = try PlannerContext.discoverArtifacts(discoveryArtifacts, query: "Résumé verification", offset: 0, limit: 10)
    precondition(unicodePage.contains("東京.md") && unicodePage.contains("Observed matching artifacts: 1"))
    precondition(!unicodePage.contains("private.md") && !unicodePage.contains("escape.md") && !unicodePage.contains("outside.html"))
    let htmlPage = try PlannerContext.discoverArtifacts(discoveryArtifacts, query: "Mobile catalogue", offset: 0, limit: 10)
    precondition(htmlPage.contains("concept.html"))
    var outcomeProject = Project(name: "Outcome fixture", root: "/fixture")
    outcomeProject.recordDevelopmentUpdate(turnID: "long-scope", title: "Task", state: "completed", summary: "Completed repair. Verification passed. " + String(repeating: "details ", count: 1500) + "Final signature verified.", scope: String(repeating: "Scope only. ", count: 2000))
    let previewBody = String(repeating: "Verified change. ", count: 64) + "\n**" + String(repeating: "Long heading", count: 24) + "**"
    let previewReport = Message(role: "development", text: String(repeating: "Exact full report. ", count: 100), developmentOutcome: previewBody)
    precondition(previewReport.developmentPreview?.hasSuffix("\n\n…") == true)
    precondition(previewReport.developmentPreview?.contains("**") == false && previewReport.developmentOutcome == previewBody)
    var presentationProject = Project(name: "Report presentation", root: "/fixture")
    for outcome in [DevelopmentTaskOutcome.complete, .incomplete, .blocked, .unconfirmed] {
        presentationProject.recordDevelopmentUpdate(turnID: "display-\(outcome.rawValue)", title: "Task: Review typography", state: "completed",
                                               summary: "**Changes**\n\n- Improved spacing", taskOutcome: outcome)
        let report = presentationProject.messages.last!
        let presentation = DevelopmentReportPresentation(message: report, preview: report.text)
        precondition(presentation?.title == "Task: Review typography" && presentation?.state == "Turn completed")
        precondition(presentation?.outcome == outcome && presentation?.narrative == "**Changes**\n\n- Improved spacing")
        precondition(DevelopmentReportPresentation(message: report, preview: "**A different message** · completed\n\nBody") == nil)
    }
    let boundedReport = outcomeProject.messages.first!
    let boundedPresentation = DevelopmentReportPresentation(message: boundedReport, preview: boundedReport.developmentPreview!)
    precondition(boundedPresentation?.title == "Task" && boundedPresentation?.state == "Completed" && boundedPresentation?.outcome == nil)
    precondition(boundedPresentation?.narrative.contains("Verification passed") == true && boundedPresentation?.narrative.hasSuffix("…") == true)
    presentationProject.recordDevelopmentUpdate(turnID: "display-named-task", title: "Development task: Review typography", state: "completed",
                                                summary: "Verified the selected typography.", taskOutcome: .complete)
    let namedReport = presentationProject.messages.last!
    precondition(DevelopmentReportPresentation(message: namedReport, preview: namedReport.text)?.title == "Review typography")
    var incremental = Project(name: "Incremental specification", root: "/fixture")
    incremental.buildStatus = "Completed"
    incremental.developmentTaskRun = DevelopmentTaskRun(brief: nil, referenceImages: [], includeRoutines: false, turnID: "incremental", outcome: .incomplete, observedWork: true)
    incremental.recordDevelopmentUpdate(turnID: "incremental", title: "Development task: Build current specification", state: "completed", summary: "Updated the workbook. Additional acceptance remains.", taskOutcome: .incomplete)
    precondition(incremental.taskOutcome == .incomplete && incremental.developmentDisplayStatus == "Work remaining")
    precondition(incremental.hasSpecificationWorkRemaining && !incremental.canRetryDevelopmentTask)
    let incrementalMessage = incremental.messages.last!
    let incrementalPresentation = DevelopmentReportPresentation(message: incrementalMessage, preview: incrementalMessage.text)!
    precondition(incrementalPresentation.deliveryLabel == "Work remaining" && incrementalPresentation.hasProgressRemaining)
    precondition(incrementalMessage.text.contains("Task incomplete") && incrementalMessage.developmentReaderText.contains("Work remaining"))
    var legacyIncremental = incrementalMessage
    legacyIncremental.developmentSpecificationBuild = nil
    legacyIncremental.developmentObservedWork = nil
    precondition(DevelopmentReportPresentation(message: legacyIncremental, preview: legacyIncremental.text)?.deliveryLabel == "Work remaining")
    var resolvedItem = ImprovementWorkItem(title: "Previously resolved finding", status: .completed)
    incremental.improvementWorkItems = [resolvedItem]
    incremental.developmentTaskRun = DevelopmentTaskRun(brief: "Implement the finding", referenceImages: [], includeRoutines: false, turnID: "scoped", outcome: .incomplete, observedWork: true, workItemID: resolvedItem.id)
    precondition(!incremental.canRetryDevelopmentTask)
    resolvedItem.status = .pending
    incremental.improvementWorkItems = [resolvedItem]
    precondition(incremental.canRetryDevelopmentTask && incremental.developmentDisplayStatus == "Work remaining")
    presentationProject.recordDevelopmentUpdate(turnID: "warned", title: "Review typography", state: "completed",
                                                summary: "Delivered", taskOutcome: .complete, activityWarning: true)
    presentationProject.recordDevelopmentUpdate(turnID: "warned", title: "Review typography", state: "completed",
                                                summary: "Recovered report", taskOutcome: .complete)
    presentationProject.recordDevelopmentUpdate(turnID: "later", title: "Later delivery", state: "completed",
                                                summary: "Delivered", taskOutcome: .complete)
    let reloaded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(presentationProject))
    let warned = reloaded.messages.first { $0.developmentTurnID == "warned" }!
    let warningPresentation = DevelopmentReportPresentation(message: warned, preview: warned.text)
    precondition(warningPresentation?.activityWarning == true && warningPresentation?.outcome == .complete)
    precondition(reloaded.messages.last?.developmentActivityWarning == nil)

    precondition(namedReport.text.hasPrefix("**Development task: Review typography** · "))
    var progress = DevelopmentProgress()
    progress.applyPlan(["plan": [["step": "Inspect", "status": "completed"], ["step": "Verify", "status": "inProgress"]]], redacting: { $0 })
    precondition(progress.steps.map(\.status) == [.completed, .inProgress])
    progress.applyPlan(["plan": [["step": "Inspect", "status": "pending"]]], redacting: { $0 })
    precondition(progress.steps.map(\.status) == [.pending])
    for index in 0..<6 { progress.recordUpdate("Milestone \(index)") }
    precondition(progress.updates.count == 4 && progress.updates.first == "Milestone 2")
    progress.recordActivity(["type": "fileChange", "status": "completed"], namedPaths: [".blueprint/index.md", ".blueprint/state.md"], failed: false)
    progress.recordActivity(["type": "fileChange", "status": "completed"], namedPaths: [".blueprint/index.md"], failed: false)
    progress.recordActivity(["type": "commandExecution", "status": "completed", "command": "./scripts/build.sh", "exitCode": 0], namedPaths: [], failed: false)
    progress.recordActivity(["type": "commandExecution", "status": "completed", "command": "./scripts/test.sh model", "exitCode": 1], namedPaths: [], failed: true)
    precondition(progress.observedWork?.changeEvents == 2 && progress.observedWork?.recentPaths == [".blueprint/state.md", ".blueprint/index.md"])
    precondition(progress.observedWork?.recognizedChecks == 2 && progress.observedWork?.confirmedChecks == 1 && progress.observedWork?.confirmedBuilds == 1 && progress.observedWork?.failures == 1)
    let beforeInspection = progress
    progress.recordActivity(["type": "commandExecution", "status": "completed", "command": "ls", "exitCode": 0], namedPaths: [], failed: false)
    precondition(progress == beforeInspection, "Routine inspection must not redraw the user-facing progress record")
    presentationProject.recordDevelopmentUpdate(turnID: "progress-turn", title: "Progress fixture", state: "interrupted", summary: "Stopped", progress: progress)
    let progressReport = presentationProject.messages.last!
    precondition(progressReport.id == progress.id && progressReport.developmentProgress == progress)
    let decodedProgress = try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(progressReport))
    precondition(decodedProgress.developmentProgress == progress)
    let malformedHeader = "** · completed\n\nBody"
    let malformedReport = Message(role: "development", text: malformedHeader, developmentOutcome: malformedHeader)
    precondition(DevelopmentReportPresentation(message: malformedReport, preview: malformedHeader) == nil)
    let legacyReport = Message(role: "development", text: "**Task** · completed\n\nBody")
    precondition(DevelopmentReportPresentation(message: legacyReport, preview: legacyReport.text) == nil)
    let contextOutcome = PlannerContext.currentDevelopment(outcomeProject)
    precondition(contextOutcome.utf8.count <= PlannerContext.developmentBudget && contextOutcome.contains("Verification passed") && contextOutcome.contains("Final signature verified") && !contextOutcome.contains("Scope only"))
    let encodedOutcome = try JSONEncoder().encode(outcomeProject)
    let decodedOutcome = try JSONDecoder().decode(Project.self, from: encodedOutcome)
    precondition(decodedOutcome.messages.first?.developmentOutcome?.contains("Final signature verified") == true)
    precondition(DevelopmentTaskOutcome.reported(in: "Diagnosis delivered.\nBlueprint task result: complete") == .complete)
    precondition(DevelopmentTaskOutcome.reported(in: "Example only.\n```\nBlueprint task result: complete") == .unconfirmed)
    precondition(DevelopmentTaskOutcome.reported(in: "```\nBlueprint task result: blocked\n```\nDiagnosis delivered.\nBlueprint task result: complete") == .complete)
    precondition(DevelopmentTaskOutcome.reported(in: "```\r\nBlueprint task result: blocked\r\n```\r\nDiagnosis delivered.\r\nBlueprint task result: complete") == .complete)
    precondition(Project.readableDevelopmentReport("```text\nBlueprint task result: blocked\n```\nDiagnosis delivered.\nBlueprint task result: complete").contains("Blueprint task result: blocked"))
    precondition(!Project.readableDevelopmentReport("Diagnosis delivered.\r\nBlueprint task result: complete").contains("Blueprint task result: complete"))
    precondition(DevelopmentTaskOutcome.reported(in: "Outstanding requirements.\nBlueprint task result: incomplete") == .incomplete)
    precondition(DevelopmentTaskOutcome.reported(in: "Access unavailable.\nBlueprint task result: blocked") == .blocked)
    for invalid in ["No work done.", "Blueprint task result: complete", "Report\nBlueprint task result: complete\nBlueprint task result: blocked", "Report\nBlueprint task result: complete\nRemaining work"] {
        precondition(DevelopmentTaskOutcome.reported(in: invalid) == .unconfirmed)
    }
    var taskProject = Project(name: "Task delivery", root: "/fixture")
    taskProject.buildStatus = "Completed"
    taskProject.events = ["Build requested · revision fixture\nOriginal scoped request"]
    precondition(taskProject.taskOutcome == .unconfirmed && taskProject.legacyRetryBrief == "Original scoped request")
    taskProject.developmentTaskRun = DevelopmentTaskRun(brief: "Original scoped request", referenceImages: ["/fixture/image.png"], includeRoutines: true)
    taskProject.buildSubmissionPending = true
    taskProject.confirmBuildTurn("primary")
    precondition(taskProject.recordTaskOutcome(turn: "primary", state: "completed", summary: "Still pending.\nBlueprint task result: incomplete") == .incomplete)
    precondition(taskProject.recordTaskOutcome(turn: "other", state: "completed", summary: "Delivered.\nBlueprint task result: complete") == nil)
    precondition(taskProject.taskOutcome == .incomplete)
    let restoredTask = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(taskProject))
    precondition(restoredTask.taskOutcome == .incomplete && restoredTask.developmentTaskRun?.referenceImages == ["/fixture/image.png"])
    precondition(PlannerContext.currentDevelopment(restoredTask).contains("Task delivery: Task incomplete"))
    precondition(taskProject.recordTaskOutcome(turn: "primary", state: "completed", summary: "Delivered.\nBlueprint task result: complete") == .unconfirmed)
    precondition(taskProject.developmentTaskRun?.outcome == .complete)
    taskProject.developmentTaskRun?.observedWork = true
    precondition(taskProject.taskOutcome == .complete)
    print("Task delivery declaration validation, legacy review, turn identity and private retry persistence passed")
    let legacyMessage = try JSONDecoder().decode(Message.self, from: Data("{\"role\":\"development\",\"text\":\"Legacy result\",\"id\":\"00000000-0000-0000-0000-000000000001\",\"images\":[]}".utf8))
    precondition(legacyMessage.developmentOutcome == nil)
    let reportPage = try PlannerContext.developmentHistory(decodedOutcome, query: "Final signature verified", offset: 0, limit: 1, reportOffset: 12000)
    precondition(reportPage.contains("Final signature verified"))
    let metadataRoot = FileManager.default.temporaryDirectory.appendingPathComponent("blueprint-metadata-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: metadataRoot) }
    let bundle = metadataRoot.appendingPathComponent("Blueprint.app")
    let date = "2026-12-22 21:07:09 UTC"
    for build in [16, 17] {
        let contents = bundle.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "local.blueprint.desktop",
            "CFBundleShortVersionString": "0.5.10",
            "CFBundleVersion": String(build),
            "BlueprintBuildDate": date
        ], format: .xml, options: 0)
        try info.write(to: contents.appendingPathComponent("Info.plist"), options: .atomic)
        let observed = try LocalUpdateMetadata.read(at: bundle)
        precondition(observed?.label == "0.5.10 build \(build) (\(date))")
        try FileManager.default.removeItem(at: bundle)
    }
    print("Paginated scoped discovery, outcome-first report history and same-path update metadata refresh passed")
    precondition(ArtifactLinkDestination.resolve(URL(string: "designs/concept%20one.html#preview")!, root: "/sample") == .artifact(".blueprint/designs/concept one.html"))
    let literalPath = ".blueprint/assets/a#b?c%20.png"
    var literalComponents = URLComponents()
    literalComponents.path = literalPath
    precondition(ArtifactLinkDestination.resolve(literalComponents.url!, root: "/sample") == .artifact(literalPath))
    precondition(ArtifactLinkDestination.resolve(URL(string: literalPath)!, root: "/sample") != .artifact(literalPath))
    precondition(ArtifactLinkDestination.resolve(URL(string: "https://example.com")!, root: "/sample") == .web)
    precondition(ArtifactLinkDestination.resolve(URL(string: "file:///private/example")!, root: "/sample") == .unsupported)
    precondition(ArtifactLinkDestination.resolve(URL(string: "file:///sample/index.html")!, root: "/sample") == .projectFile("index.html"))
    precondition(ArtifactLinkDestination.resolve(URL(string: "/sample/index.html")!, root: "/sample") == .projectFile("index.html"))
    precondition(ArtifactLinkDestination.relativeProjectFile(URL(string: "index.html")!) == "index.html")
    precondition(ArtifactLinkDestination.relativeProjectFile(URL(string: ".blueprint/spec.md")!) == nil)
    precondition(ArtifactLinkDestination.resolve(URL(string: "javascript:alert(1)")!, root: "/sample") == .unsupported)
    let linkedMarkdown = try AttributedString(markdown: "[Project document](.blueprint/spec.md) [Web](https://example.com) [Outside](file:///private/example)", options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    let linkedDestinations = linkedMarkdown.runs.compactMap(\.link).map { ArtifactLinkDestination.resolve($0, root: "/sample") }
    precondition(linkedDestinations == [.artifact(".blueprint/spec.md"), .web, .unsupported])
    precondition(ArtifactLinkDestination.resolve(URL(string: "../source.md")!, root: "/sample") == .unsupported)
    let linkRoot = FileManager.default.temporaryDirectory.appendingPathComponent("blueprint-links-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: linkRoot) }
    let selectedRoot = linkRoot.appendingPathComponent("Selected Project")
    let otherRoot = linkRoot.appendingPathComponent("Other Project")
    let candidate = selectedRoot.appendingPathComponent("dist/Blueprint.app")
    let otherCandidate = otherRoot.appendingPathComponent("dist/Blueprint.app")
    try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: otherCandidate, withIntermediateDirectories: true)
    let origin = ".blueprint/evidence/README.md"
    precondition(ArtifactLinkDestination.resolve(URL(string: "#finding")!, root: selectedRoot.path, originatingArtifact: origin) == .artifact(origin))
    precondition(ArtifactLinkDestination.resolve(URL(string: "../Project%20state.md#finding")!, root: selectedRoot.path, originatingArtifact: origin) == .artifact(".blueprint/Project state.md"))
    precondition(ArtifactLinkDestination.resolve(URL(string: "../../docs/getting-started.md")!, root: selectedRoot.path, originatingArtifact: origin) == .projectFile("docs/getting-started.md"))
    precondition(ArtifactLinkDestination.resolve(URL(string: "../../../outside.md")!, root: selectedRoot.path, originatingArtifact: origin) == .unsupported)
    precondition(ArtifactLinkDestination.resolve(URL(string: "../../dist/Blueprint.app")!, root: selectedRoot.path, originatingArtifact: origin) == .localBlueprintUpdate)
    let outsideAlias = selectedRoot.appendingPathComponent("outside")
    try FileManager.default.createSymbolicLink(at: outsideAlias, withDestinationURL: otherRoot)
    precondition(ArtifactLinkDestination.resolve(URL(string: "../../outside/dist/Blueprint.app")!, root: selectedRoot.path, originatingArtifact: origin) == .unsupported)
    precondition(ArtifactLinkDestination.resolve(URL(string: "dist/Blueprint.app")!, root: selectedRoot.path) == .localBlueprintUpdate)
    precondition(ArtifactLinkDestination.resolve(URL(string: "./dist/Blueprint.app")!, root: selectedRoot.path) == .localBlueprintUpdate)
    precondition(ArtifactLinkDestination.resolve(candidate, root: selectedRoot.path) == .localBlueprintUpdate)
    var absolute = URLComponents(); absolute.path = candidate.path
    precondition(ArtifactLinkDestination.resolve(absolute.url!, root: selectedRoot.path) == .localBlueprintUpdate)
    precondition(ArtifactLinkDestination.resolve(otherCandidate, root: selectedRoot.path) == .unsupported)
    precondition(ArtifactLinkDestination.resolve(URL(string: "dist/Other.app")!, root: selectedRoot.path) == .artifact(".blueprint/dist/Other.app"))
    precondition(ArtifactLinkDestination.resolve(URL(string: "dist/Blueprint.app/Contents/Info.plist")!, root: selectedRoot.path) != .localBlueprintUpdate)
    precondition(ArtifactLinkDestination.resolve(URL(string: "dist/../dist/Blueprint.app")!, root: selectedRoot.path) == .unsupported)
    precondition(ArtifactLinkDestination.resolve(URL(string: "dist/Blueprint.app.bak")!, root: selectedRoot.path) != .localBlueprintUpdate)
    let alias = selectedRoot.appendingPathComponent("Alias.app")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: candidate)
    precondition(ArtifactLinkDestination.resolve(alias, root: selectedRoot.path) != .localBlueprintUpdate)
    try FileManager.default.removeItem(at: candidate)
    try FileManager.default.createSymbolicLink(at: candidate, withDestinationURL: otherCandidate)
    precondition(ArtifactLinkDestination.resolve(URL(string: "dist/Blueprint.app")!, root: selectedRoot.path) == .unsupported)
    precondition(ArtifactLinkDestination.resolve(candidate, root: selectedRoot.path) == .unsupported)
    try FileManager.default.removeItem(at: candidate.deletingLastPathComponent())
    try FileManager.default.createSymbolicLink(at: candidate.deletingLastPathComponent(), withDestinationURL: otherCandidate.deletingLastPathComponent())
    precondition(ArtifactLinkDestination.resolve(URL(string: "dist/Blueprint.app")!, root: selectedRoot.path) == .unsupported)
    print("Exact local update links, ordinary project links and traversal/symlink rejection passed")
}

/// Reject unscoped and stale callbacks, including the planner's startup period.
func testPlanningToolAccess() {
    precondition(!PlanningToolAccess.permits([:], thread: nil, turn: nil))
    precondition(!PlanningToolAccess.permits(["threadId": "planner"], thread: nil, turn: nil))
    precondition(!PlanningToolAccess.permits(["threadId": "build", "turnId": "current"], thread: "planner", turn: "current"))
    precondition(!PlanningToolAccess.permits(["threadId": "planner", "turnId": "previous"], thread: "planner", turn: "current"))
    precondition(PlanningToolAccess.permits(["threadId": "planner", "turnId": "current"], thread: "planner", turn: "current"))
    precondition(!PlanningToolAccess.permits(["threadId": "planner", "turnId": "current"], thread: "planner", turn: nil))
    precondition(!PlanningToolAccess.permits(["threadId": "planner"], thread: "planner", turn: "current"))
    precondition(TurnRouting.accepts(["threadId": "planner", "turn": ["id": "new"]], thread: "planner", turn: nil, previous: "old", submitting: true))
    precondition(!TurnRouting.accepts(["threadId": "planner", "turnId": "old"], thread: "planner", turn: nil, previous: "old", submitting: true))
    precondition(!TurnRouting.accepts(["threadId": "planner", "turnId": "new"], thread: "planner", turn: nil, previous: "old", submitting: false))
    precondition(!TurnRouting.accepts(["threadId": "planner", "turnId": "other"], thread: "planner", turn: "new", previous: "old", submitting: true))
    precondition(TurnRouting.accepts(["threadId": "planner", "turnId": "new"], thread: "planner", turn: "new", previous: "old", submitting: true))
}

/// Verify idempotent recovery of persisted items, including legacy histories.
func testHistoryMerge() {
    var project = Project(name: "Example", root: "/sample")
    project.events = ["legacy result"]
    BuildHistory.recover([("turn/item1", "legacy result"), ("turn/item2", "command result"), ("turn/item2", "command result")], to: &project)
    precondition(project.events == ["legacy result", "command result"])
    precondition(project.recordedBuildItems == ["turn/item1", "turn/item2"])
    precondition(BuildHistory.append("command result", key: "new-turn/item2", to: &project))
    precondition(!BuildHistory.append("command result", key: "new-turn/item2", to: &project))
    BuildHistory.recover([("new-turn/item3", "command result"), ("new-turn/item2", "command result")], to: &project)
    precondition(project.events.count == 4)
    var retained = Project(name: "Retained", root: "/sample")
    retained.buildTurnID = "latest"
    retained.buildSummary = "Final summary"
    retained.recordedBuildItems = ["old/item"]
    for index in 0..<1_200 {
        BuildHistory.appendKnownNew("Record \(index)", key: "latest/item-\(index)", to: &retained)
    }
    precondition(BuildHistory.trim(&retained, to: BuildHistory.defaultRetention))
    precondition(retained.events.count == 500 && retained.events.first == "Record 700" && retained.events.last == "Record 1199")
    precondition(retained.buildHistoryTrimmed == true && retained.buildSummary == "Final summary")
    precondition(BuildHistory.retainLatestTurnIdentities(in: &retained))
    precondition(retained.recordedBuildItems?.count == 1_200)
    let trimmedEvents = retained.events
    BuildHistory.recover([("latest/item-0", "Record 0"), ("latest/item-1199", "Record 1199")], to: &retained)
    precondition(retained.events == trimmedEvents)
    retained.buildSubmissionPending = true
    retained.recordedBuildItems?.append("next/item")
    precondition(!BuildHistory.retainLatestTurnIdentities(in: &retained))
    retained.confirmBuildTurn("next")
    precondition(retained.recordedBuildItems == ["next/item"])
    var checkpoint = Project(name: "Checkpoint", root: "/sample")
    let batch = (0..<6).map { (text: "Record \($0)", key: "turn/item-\($0)") }
    BuildHistory.appendCheckpoint(Array(batch.prefix(2)), to: &checkpoint, limit: 2)
    precondition(checkpoint.events == ["Record 0", "Record 1"] && checkpoint.buildHistoryTrimmed != true)
    BuildHistory.appendCheckpoint([batch[2]], to: &checkpoint, limit: 2)
    precondition(checkpoint.events == ["Record 1", "Record 2"] && checkpoint.buildHistoryTrimmed == true)
    BuildHistory.appendCheckpoint(Array(batch.suffix(3)), to: &checkpoint, limit: 2)
    precondition(checkpoint.events == ["Record 4", "Record 5"])
    precondition(checkpoint.recordedBuildItems == batch.map(\.key))
    let directive = #"::browser-complete{title="Verified fixture"}"#
    precondition(ActivityText.agentNarrative(directive).isEmpty)
    precondition(ActivityText.agentNarrative("Verified.\n" + directive + "\nBlueprint task result: complete") == "Verified.\nBlueprint task result: complete")
    precondition(ActivityText.agentNarrative("Example: " + directive) == "Example: " + directive)
    let diagnostic = ActivityText.redacted(#"Authorization: Bearer abcdefghijklmnopqrstuvwxyz "api_key": "privatekey123456789" OPENAI_API_KEY=sk-1234567890123456789"#)
    precondition(!diagnostic.contains("abcdefghijklmnopqrstuvwxyz") && !diagnostic.contains("privatekey123456789") && !diagnostic.contains("sk-123"))
    let ordinary = String(repeating: "Checked example.swift: no issues 🚀\n", count: 250)
    precondition(ActivityText.redacted(ordinary) == ordinary)
    precondition(ActivityText.redacted("BEARER abcdefghijklmnopqrstuvwxyz") == "[redacted]")
    precondition(ActivityText.redacted("sk-1234567890123456789") == "[redacted]")
    precondition(ActivityText.redacted(ordinary + "APP_API_KEY=synthetic-value") == ordinary + "[redacted]")
    precondition(ActivityText.redacted("acceſſ_token: synthetic-value") == "[redacted]")
    precondition(ActivityText.redacted("Bearer unavailable; api_key documentation") == "Bearer unavailable; api_key documentation")
    let protected = ActivityText.redacted("a [redacted] private-token", protecting: ["a", "private-token"])
    precondition(protected == "[redacted] [redacted] [redacted]")
    precondition(ActivityText.redacted(protected, protecting: ["a", "private-token"]) == protected,
                 "Repeated diagnostic redaction must not expand a short secret inside its placeholder")
    precondition(ActivityText.redacted("prefix[redacted]suffix", protecting: ["prefix[redacted]suffix", "a"]) == "[redacted]")
    let output = "First line\n" + String(repeating: "output\n", count: 1000) + "fatal: fixture failed"
    let bounded = ActivityText.bounded(output, limit: 200)
    precondition(bounded.contains("First line") && bounded.contains("fatal: fixture failed") && bounded.contains("output omitted"))
    precondition(bounded.utf8.count <= 200)
    let multibyte = "Start\n" + String(repeating: "👨‍👩‍👧‍👦e\u{301}", count: 1000) + "\nFinal diagnostic"
    let multibyteBounded = ActivityText.bounded(multibyte, limit: 200)
    precondition(multibyteBounded.utf8.count <= 200)
    precondition(multibyteBounded.hasPrefix("Start\n") && multibyteBounded.hasSuffix("\nFinal diagnostic"))
    precondition(multibyteBounded.contains("output omitted") && !multibyteBounded.contains("\u{FFFD}"))
    precondition(ActivityText.bounded("👨‍👩‍👧‍👦", limit: 2).isEmpty)
    precondition(ActivityText.bounded("exact", limit: 5) == "exact")

}

/// Exercise permission grants, declines and input answers without a real permission expansion.
func testApprovals() throws {
    let computerForm: JSON = ["serverName": "cua_repl", "environmentId": "local", "mode": "form",
        "message": "Allow Computer Use to use \"Blueprint\"?", "requestedSchema": ["type": "object", "properties": [:] as JSON]]
    let computer = Approval.computerUse(requestID: 19, params: computerForm)!
    precondition(computer.computerApp == "Blueprint" && computer.allowDecisionAvailable && computer.declineDecisionLabel == "Decline")
    let acceptedComputer = try computer.response(allow: true, answers: [:])
    let declinedComputer = try computer.response(allow: false, answers: [:])
    precondition(acceptedComputer["action"] as? String == "accept" && (acceptedComputer["content"] as? JSON)?.isEmpty == true)
    precondition(declinedComputer["action"] as? String == "decline" && declinedComputer["content"] == nil)
    precondition(computer.historyMessage(for: acceptedComputer) == "Computer Use access approved")
    precondition(computer.historyMessage(for: declinedComputer) == "Computer Use access declined")
    precondition((try? computer.response(allow: true, answers: ["unexpected": "value"])) == nil)
    for (key, value) in [("serverName", "unrelated"), ("environmentId", "remote"), ("mode", "openai/userVerification"), ("message", "Allow any app?")] {
        var invalid = computerForm
        invalid[key] = value
        precondition(Approval.computerUse(requestID: 19, params: invalid) == nil)
    }
    var invalidComputer = computerForm
    invalidComputer["requestedSchema"] = ["type": "object", "properties": ["secret": ["type": "string"]]]
    precondition(Approval.computerUse(requestID: 19, params: invalidComputer) == nil)
    let permissions = Approval(requestID: 1, description: "Request", method: "item/permissions/requestApproval", permissions: ["network": ["enabled": true]])
    let deniedPermissions = try permissions.response(allow: false, answers: [:])
    let grantedPermissions = try permissions.response(allow: true, answers: [:])
    precondition((deniedPermissions["permissions"] as? JSON)?.isEmpty == true)
    precondition(permissions.permissionSummary == ["Network access requested"])
    precondition(permissions.permissionDetails?.contains("enabled") == true)
    let file = Approval(requestID: 9, description: "Read file", method: "item/permissions/requestApproval", permissions: ["fileSystem": ["entries": [["access": "write", "path": ["type": "special", "value": ["kind": "root"]]]]]])
    precondition(file.permissionSummary == ["Write access · Filesystem root (/)"])
    let pathPermission = Approval(requestID: 10, description: "Read file", method: "item/permissions/requestApproval",
                                  permissions: ["fileSystem": ["read": ["/fixture/project/reference.md"]]])
    let pathDetails = pathPermission.permissionDetails!
    precondition(pathDetails.contains("/fixture/project/reference.md"))
    let parsedDetails = try JSONSerialization.jsonObject(with: Data(pathDetails.utf8)) as? JSON
    precondition((parsedDetails?["fileSystem"] as? JSON)?["read"] as? [String] == ["/fixture/project/reference.md"])
    precondition((grantedPermissions["scope"] as? String) == "turn")
    let question = Approval(requestID: 2, description: "Question", method: "item/tool/requestUserInput", questions: [["id": "color", "question": "What color?"]])
    precondition(question.allowDecisionAvailable && question.declineDecisionLabel == "Cancel")
    let malformedQuestion = Approval(requestID: 12, description: "Question", method: "item/tool/requestUserInput", questions: [["question": "ID missing"]])
    precondition(!malformedQuestion.allowDecisionAvailable && malformedQuestion.declineDecisionLabel == "Cancel")
    let invalidQuestionShapes: [JSON] = [
        ["id": "choice"],
        ["id": "choice", "question": "   "],
        ["id": "choice", "question": "Pick one", "options": "A"],
        ["id": "choice", "question": "Pick one", "options": [["label": " "]]],
        ["id": "choice", "question": "Pick one", "options": [["label": "A"], ["label": " A "]]],
        ["id": "choice", "question": "Pick one", "options": [["label": "A", "description": 1]]],
        ["id": "choice", "question": "Enter a value", "isSecret": 1]
    ]
    for shape in invalidQuestionShapes {
        let invalid = Approval(requestID: 13, description: "Invalid question", method: "item/tool/requestUserInput", questions: [shape])
        precondition(!invalid.allowDecisionAvailable && invalid.declineDecisionLabel == "Cancel")
        precondition((try? invalid.response(allow: true, answers: ["choice": "A"])) == nil)
        let canceled = try invalid.response(allow: false, answers: [:])
        precondition((canceled["answers"] as? JSON)?.isEmpty == true)
    }
    let answered = try question.response(allow: true, answers: ["color": "blue"])
    let canceledQuestion = try question.response(allow: false, answers: ["color": "blue"])
    precondition(((answered["answers"] as? JSON)?["color"] as? JSON)?["answers"] as? [String] == ["blue"])
    precondition((canceledQuestion["answers"] as? JSON)?.isEmpty == true)
    precondition((try? question.response(allow: true, answers: [:])) == nil)
    precondition((try? question.response(allow: true, answers: ["color": "   "])) == nil)
    precondition((try? question.response(allow: true, answers: ["color": "blue", "stale": "private-answer"])) == nil)
    let choice = Approval(requestID: 5, description: "Choice", method: "item/tool/requestUserInput", questions: [
        ["id": "choice", "question": "Pick one", "options": [["label": "A"], ["label": "B"]]],
        ["id": "secret", "question": "Enter a secret", "isSecret": true]
    ])
    precondition((try? choice.response(allow: true, answers: ["choice": "C", "secret": "fixture-secret"])) == nil)
    precondition((try? choice.response(allow: true, answers: ["choice": "A"])) == nil)
    let acceptedChoice = try choice.response(allow: true, answers: ["choice": "A", "secret": " fixture-secret "])
    precondition(((acceptedChoice["answers"] as? JSON)?["secret"] as? JSON)?["answers"] as? [String] == [" fixture-secret "])
    precondition(choice.secretValues(in: ["choice": "A", "secret": " fixture-secret "]) == [" fixture-secret "])
    precondition(choice.historyMessage(for: acceptedChoice) == nil)
    let custom = Approval(requestID: 6, description: "Other", method: "item/tool/requestUserInput", questions: [["id": "choice", "question": "Choose an option or enter your own", "options": [["label": "A"]], "isOther": true]])
    precondition((try? custom.response(allow: true, answers: ["choice": "Custom"])) != nil)
    let command = Approval(requestID: 3, description: "Command", method: "item/commandExecution/requestApproval", decisions: ["decline", "cancel"])
    precondition(!command.allowDecisionAvailable && command.declineDecisionLabel == "Decline")
    precondition((try? command.response(allow: true, answers: [:])) == nil)
    let declinedCommand = try command.response(allow: false, answers: [:])
    precondition(declinedCommand["decision"] as? String == "decline")
    precondition(command.historyMessage(for: declinedCommand) == "Approval declined")
    precondition(permissions.historyMessage(for: deniedPermissions) == "Approval declined")
    precondition(permissions.historyMessage(for: grantedPermissions) == "Approval granted for this request")
    precondition(question.historyMessage(for: answered) == nil)
    let cancelOnly = Approval(requestID: 4, description: "Command", method: "item/commandExecution/requestApproval", decisions: ["cancel"])
    precondition(!cancelOnly.allowDecisionAvailable && cancelOnly.declineDecisionLabel == "Cancel")
    let canceled = try cancelOnly.response(allow: false, answers: [:])
    precondition(cancelOnly.historyMessage(for: canceled) == "Approval canceled")
    let unsupported = Approval(requestID: 7, description: "Command", method: "item/commandExecution/requestApproval", decisions: ["acceptForSession"])
    precondition(!unsupported.allowDecisionAvailable && unsupported.declineDecisionLabel == nil)
    precondition((try? unsupported.response(allow: true, answers: [:])) == nil)
    precondition((try? unsupported.response(allow: false, answers: [:])) == nil)
    let empty = Approval(requestID: 8, description: "File change", method: "item/fileChange/requestApproval", decisions: [])
    precondition(!empty.allowDecisionAvailable && empty.declineDecisionLabel == nil)
    precondition((try? empty.response(allow: false, answers: [:])) == nil)
    let acceptOnly = Approval(requestID: 10, description: "File change", method: "item/fileChange/requestApproval", decisions: ["accept"])
    precondition(acceptOnly.allowDecisionAvailable && acceptOnly.declineDecisionLabel == nil)
    precondition((try? acceptOnly.response(allow: false, answers: [:])) == nil)
    let legacy = Approval(requestID: 11, description: "Command", method: "item/commandExecution/requestApproval")
    precondition(legacy.allowDecisionAvailable && legacy.declineDecisionLabel == "Decline")
    let legacyAccepted = try legacy.response(allow: true, answers: [:])
    let legacyDeclined = try legacy.response(allow: false, answers: [:])
    precondition(legacyAccepted["decision"] as? String == "accept" && legacyDeclined["decision"] as? String == "decline")
}

testAccountAccess()
testSessionBoundaries()
try testPlanningContextAndLinks()
testPlanningToolAccess()
testHistoryMerge()
try testApprovals()
print("Account, approval and history recovery checks passed")


/// Decode genuine server PNG payloads and reject invalid or incomplete image events.
func testGeneratedImage() {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.setColor(.blue, atX: 0, y: 0)
    let data = bitmap.representation(using: .png, properties: [:])!
    let item: JSON = ["type": "imageGeneration", "status": "completed", "result": data.base64EncodedString()]
    precondition(GeneratedImage.png(item) != nil)
    let referenced: JSON = ["type": "imageGeneration", "id": "fixture-reference", "status": "completed", "result": "", "fileId": "fixture-file"]
    precondition(GeneratedImage.output(referenced)?.id == "fixture-reference" && GeneratedImage.output(referenced)?.inlineResult == nil)
    let deferred: JSON = ["type": "imageGeneration", "id": "fixture-deferred", "status": "completed", "imageRef": ["turnId": "fixture-turn", "itemId": "fixture-deferred", "index": 0, "sourceKey": "fixture-source"]]
    precondition(GeneratedImage.output(deferred)?.referencedTurn == "fixture-turn" && GeneratedImage.output(deferred)?.sourceKey == "fixture-source")
    let wrongReference: JSON = ["type": "imageGeneration", "id": "fixture-deferred", "status": "completed", "imageRef": ["turnId": "fixture-turn", "itemId": "other-item", "index": 0]]
    precondition(GeneratedImage.output(wrongReference) == nil)
    precondition(GeneratedImage.output(["type": "imageGeneration", "id": "fixture-path", "status": "completed", "savedPath": "/private/example.png"]) == nil)
    precondition(RasterImage.referenceURL(data.base64EncodedString())?.hasPrefix("data:image/png;base64,") == true)
    precondition(RasterImage.referenceURL("invalid") == nil)
    precondition(RasterImage.referencePath(URL(fileURLWithPath: "/sample/.blueprint/assets/reference.png"), root: "/sample") == ".blueprint/assets/reference.png")
    precondition(RasterImage.referencePath(URL(fileURLWithPath: "/sample/.blueprint/assets/../../private.png"), root: "/sample") == nil)
    precondition(RasterImage.referencePath(URL(fileURLWithPath: "/different/.blueprint/assets/reference.png"), root: "/sample") == nil)
    precondition(RasterImage.png(Data("invalid".utf8)) == nil)
    let aliasTestRoot = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
    let root = aliasTestRoot.standardizedFileURL
    defer { try? FileManager.default.removeItem(at: root) }
    let assets = root.appendingPathComponent(".blueprint/assets")
    try! FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    let image = assets.appendingPathComponent("reference.png")
    try! data.write(to: image)
    precondition(RasterImage.thumbnail(image, maximumPixels: 1, root: root.path)?.width == 1)
    let aliasRoot = aliasTestRoot.path
    let aliasImage = URL(fileURLWithPath: aliasRoot + "/.blueprint/assets/reference.png")
    precondition(aliasImage.standardizedFileURL.path == image.standardizedFileURL.path)
    precondition(RasterImage.thumbnail(aliasImage, maximumPixels: 1, root: aliasRoot)?.width == 1)
    let aliasTraversal = URL(fileURLWithPath: aliasRoot + "/.blueprint/assets/../assets/reference.png")
    precondition(RasterImage.thumbnail(aliasTraversal, maximumPixels: 1, root: aliasRoot) == nil)
    let outside = root.appendingPathComponent("private.png")
    try! data.write(to: outside)
    precondition(RasterImage.thumbnail(outside, maximumPixels: 64, root: root.path) == nil)
    let link = assets.appendingPathComponent("escaped.png")
    try! FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    precondition(RasterImage.thumbnail(link, maximumPixels: 64, root: root.path) == nil)
    precondition(RasterImage.thumbnail(URL(fileURLWithPath: aliasRoot + "/.blueprint/assets/escaped.png"), maximumPixels: 64, root: aliasRoot) == nil)
    let hardLink = assets.appendingPathComponent("hard-link.png")
    try! FileManager.default.linkItem(at: outside, to: hardLink)
    precondition(RasterImage.thumbnail(hardLink, maximumPixels: 64, root: root.path) == nil)
    precondition(RasterImage.thumbnail(URL(fileURLWithPath: aliasRoot + "/.blueprint/assets/hard-link.png"), maximumPixels: 64, root: aliasRoot) == nil)
    let ordinaryCopy = assets.appendingPathComponent("ordinary-copy.png")
    try! FileManager.default.copyItem(at: outside, to: ordinaryCopy)
    precondition(RasterImage.thumbnail(ordinaryCopy, maximumPixels: 1, root: root.path)?.width == 1)
    let insideLink = assets.appendingPathComponent("inside-link.png")
    try! FileManager.default.createSymbolicLink(at: insideLink, withDestinationURL: ordinaryCopy)
    precondition(RasterImage.thumbnail(insideLink, maximumPixels: 64, root: root.path) == nil)
    let directoryLink = assets.appendingPathComponent("directory-link")
    try! FileManager.default.createSymbolicLink(at: directoryLink, withDestinationURL: assets)
    precondition(RasterImage.thumbnail(directoryLink.appendingPathComponent("ordinary-copy.png"), maximumPixels: 64, root: root.path) == nil)
    // A gallery listing may be stale after an ordinary image is replaced by an alias.
    let stale = assets.appendingPathComponent("stale.png")
    try! data.write(to: stale)
    precondition(RasterImage.scopedViewerURL(stale, root: root.path) == stale)
    try! FileManager.default.removeItem(at: stale)
    try! FileManager.default.linkItem(at: outside, to: stale)
    let oldResolved = stale.resolvingSymlinksInPath()
    let oldScope = root.resolvingSymlinksInPath().appendingPathComponent(".blueprint")
    precondition(oldResolved.path.hasPrefix(oldScope.path + "/"))
    precondition(RasterImage.scopedViewerURL(stale, root: root.path) == nil)
    precondition(RasterImage.scopedViewerURL(insideLink, root: root.path) == nil)
    precondition(RasterImage.scopedViewerURL(directoryLink.appendingPathComponent("ordinary-copy.png"), root: root.path) == nil)
    precondition(RasterImage.scopedViewerURL(ordinaryCopy, root: root.path) == ordinaryCopy)
    precondition(GeneratedImage.png(["type": "imageGeneration", "status": "inProgress", "result": data.base64EncodedString()]) == nil)
    precondition(GeneratedImage.png(["type": "imageGeneration", "status": "completed", "result": "invalid"]) == nil)
}
testGeneratedImage()
print("Generated image payload checks passed")

/// Verify automatic and manual pass scheduling and scope preservation across persistence.
func testImprovementRoutines() throws {
    let standard = ImprovementRoutine.standard
    precondition(standard.passes == 2 && standard.automatic && standard.minimumSeconds == 0)
    precondition(standard.teamProfile?.agentLimit == 10)
    precondition(standard.teamProfile?.priority(.experience) == 5 && standard.teamProfile?.priority(.visualDesign) == 5)
    precondition(standard.teamProfile?.priority(.branding) == 3 && standard.teamProfile?.priority(.accessibility) == 1)
    precondition(standard.prompt.contains("Team and priorities") && standard.prompt.contains("Specialist skill: brand-identity") && standard.prompt.contains("Specialist skill: comprehensive-readme"))
    let previousURL = Bundle.main.url(forResource: "PreviousProductImprovement", withExtension: "md")!
    let previousPrompt = try String(contentsOf: previousURL, encoding: .utf8)
    let previous = ImprovementRoutine(id: standard.id, name: standard.name, prompt: previousPrompt, automatic: false, passes: 3, minimumWorkingMinutes: 75)
    let upgraded = previous.upgradingBundledPrompt()
    precondition(upgraded.prompt == standard.prompt && upgraded.teamProfile == standard.teamProfile)
    precondition(upgraded.id == previous.id && !upgraded.automatic && upgraded.passes == 3 && upgraded.minimumWorkingMinutes == 75)
    var edited = previous
    edited.prompt += "\nProject-specific instructions."
    precondition(edited.upgradingBundledPrompt() == edited)
    var customized = previous
    customized.teamProfile = TeamProfile(weights: [:], targetAgents: 2)
    precondition(customized.upgradingBundledPrompt() == customized)
    let previousV02URL = Bundle.main.url(forResource: "PreviousProductImprovementV02", withExtension: "md")!
    let previousV02Prompt = try String(contentsOf: previousV02URL, encoding: .utf8)
    let previousV02 = ImprovementRoutine(id: standard.id, name: "My hour-long routine", prompt: previousV02Prompt,
                                         automatic: true, passes: 2, teamProfile: standard.teamProfile, minimumWorkingMinutes: 60)
    let upgradedV02 = previousV02.upgradingBundledPrompt()
    precondition(upgradedV02.prompt == standard.prompt && upgradedV02.minimumWorkingMinutes == 60)
    precondition(upgradedV02.name == previousV02.name && upgradedV02.automatic && upgradedV02.passes == 2)
    var editedV02 = previousV02
    editedV02.prompt += "\nKeep my customization."
    precondition(editedV02.upgradingBundledPrompt() == editedV02)
    var customV02 = previousV02
    customV02.teamProfile = TeamProfile(weights: [:], targetAgents: 3)
    precondition(customV02.upgradingBundledPrompt() == customV02)
    let previousV03URL = Bundle.main.url(forResource: "PreviousProductImprovementV03", withExtension: "md")!
    var previousV03 = previousV02
    previousV03.prompt = try String(contentsOf: previousV03URL, encoding: .utf8)
    let upgradedV03 = previousV03.upgradingBundledPrompt()
    precondition(upgradedV03.prompt == standard.prompt && upgradedV03.minimumWorkingMinutes == 60)
    precondition(upgradedV03.name == previousV03.name && upgradedV03.teamProfile == previousV03.teamProfile)
    previousV03.prompt += "\nPreserve my custom instructions."
    precondition(previousV03.upgradingBundledPrompt() == previousV03)
    precondition(standard.prompt.contains("70% implementation"))
    var bundledPass = ImprovementPass(routine: upgradedV02, number: 2, total: 2)
    precondition(bundledPass.instruction(scope: "Only settings").contains(standard.prompt))
    let secondPass = bundledPass.instruction(scope: "Only settings", reuseBundledMission: true)
    precondition(!secondPass.contains(standard.prompt))
    precondition(secondPass.contains(DevelopmentWorkPolicy.instructions))
    bundledPass.continuation = 1
    let followup = bundledPass.instruction(scope: "Only settings", reuseBundledMission: true)
    precondition(bundledPass.instruction(scope: "Only settings").contains(standard.prompt), "Restore the full mission after context compaction")
    precondition(followup.contains("Only settings") && followup.contains("original bundled product-improvement mission"))
    precondition(!followup.contains(standard.prompt), "Bundle continuations should avoid resending the complete original mission")
    let customizedPass = ImprovementPass(routine: editedV02, number: 2, total: 2, continuation: 1)
    precondition(customizedPass.instruction(scope: "Only settings", reuseBundledMission: true).contains(editedV02.prompt))
    var previousProject = Project(name: "Previous default", root: "/sample")
    previousProject.improvementRoutines = [previous, edited]
    precondition(previousProject.upgradingBundledRoutine().routines == [upgraded, edited])
    let automatic = ImprovementRoutine(name: "UX", prompt: "Use the app and fix issues", passes: 2)
    let manual = ImprovementRoutine(name: "Docs", prompt: "Improve README", automatic: false, passes: 3)
    let invalid = ImprovementRoutine(name: "Blank", prompt: " ")
    let queue = ImprovementPass.queue([automatic, manual, invalid], automatic: true)
    precondition(queue.map(\.number) == [1, 2])
    precondition(queue.allSatisfy { $0.routine.id == automatic.id })
    precondition(ImprovementPass.queue([manual], automatic: false).count == 3)
    precondition(queue[0].instruction(scope: "Only settings").contains("Only settings"))
    precondition(queue[0].instruction(scope: "Only settings").contains(automatic.prompt))
    var project = Project(name: "Routines", root: "/sample")
    precondition(project.routines.count == 1 && project.routines.first?.automatic == true)
    project.improvementRoutines = [automatic, manual]
    project.improvementProgress = "Second pass"
    project.buildTurnID = "last-turn"
    project.improvementSequenceStatus = "Paused"
    let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
    precondition(decoded.routines == [automatic, manual])
    precondition(decoded.improvementProgress == "Second pass")
    precondition(decoded.reconciledBuildStatus(turn: "last-turn", status: "completed") == "Paused")
    precondition(decoded.reconciledBuildStatus(turn: "last-turn", status: "inProgress").contains("still active"))
    precondition(decoded.reconciledBuildStatus(turn: "other-turn", status: "completed") == "Completed")
    // State from older releases still carries the sequence outcome in its progress text.
    var legacy = decoded
    legacy.improvementSequenceStatus = nil
    legacy.improvementProgress = "Improvement sequence paused · 1 unstarted"
    let restoredLegacy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(legacy))
    precondition(restoredLegacy.reconciledBuildStatus(turn: "last-turn", status: "completed") == "Paused")
    precondition(restoredLegacy.reconciledBuildStatus(turn: "last-turn", status: "inProgress").contains("still active"))
    legacy.reconcileBuildTurn("other-turn", status: "completed")
    precondition(legacy.buildStatus == "Completed" && legacy.buildTurnID == "other-turn")
    precondition(legacy.improvementProgress == nil && legacy.improvementSequenceStatus == nil)

    // A continuation may have been accepted before the connection reported its new identifier.
    var recovering = decoded
    recovering.buildSubmissionPending = true
    recovering.improvementSequenceStatus = "Interrupted"
    recovering.improvementProgress = "Previous sequence interrupted · remaining passes were not restarted"
    let timing = "Sustained · 8m 20s active / 15m 0s minimum · 6m 40s remaining · last recorded time before interruption; not restarted"
    recovering.improvementTiming = timing
    var restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(recovering))
    restored.reconcileBuildTurn("confirmed-continuation", status: "inProgress")
    precondition(restored.buildStatus.contains("still active"))
    precondition(restored.buildTurnID == "confirmed-continuation" && restored.buildSubmissionPending == nil)
    precondition(restored.improvementTiming == timing && restored.improvementSequenceStatus == "Interrupted")
    restored.reconcileBuildTurn("confirmed-continuation", status: "completed")
    precondition(restored.buildStatus == "Interrupted" && restored.improvementTiming == timing)
    restored.reconcileBuildTurn("unrelated-turn", status: "completed")
    precondition(restored.buildStatus == "Completed" && restored.improvementTiming == nil && restored.improvementSequenceStatus == nil)
    var pendingHandoff = Project(name: "Handoff", root: "/sample")
    pendingHandoff.buildRevision = "confirmed-revision"
    pendingHandoff.buildTurnID = "confirmed-turn"
    pendingHandoff.buildSummary = "Confirmed turn result"
    pendingHandoff.buildSubmissionPending = true
    pendingHandoff.pendingBuildRevision = "prepared-revision"
    var persistedHandoff = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(pendingHandoff))
    persistedHandoff.reconcileBuildTurn("confirmed-turn", status: "inProgress")
    precondition(persistedHandoff.buildRevision == "confirmed-revision" && persistedHandoff.pendingBuildRevision == "prepared-revision" && persistedHandoff.buildSubmissionPending == true)
    precondition(persistedHandoff.buildSummary == "Confirmed turn result")
    persistedHandoff.reconcileBuildTurn("new-turn", status: "completed")
    precondition(persistedHandoff.buildRevision == "prepared-revision" && persistedHandoff.pendingBuildRevision == nil && persistedHandoff.buildSubmissionPending == nil)
    precondition(persistedHandoff.buildSummary == nil)
    persistedHandoff.buildSummary = "New turn result"
    persistedHandoff.confirmBuildTurn("new-turn")
    precondition(persistedHandoff.buildSummary == "New turn result")
    pendingHandoff.clearBuildSubmissionIntent()
    precondition(pendingHandoff.buildRevision == "confirmed-revision" && pendingHandoff.pendingBuildRevision == nil)
    project.improvementRoutines = []
    precondition(project.routines.isEmpty)
}
try testImprovementRoutines()
print("Improvement routine scheduling and persistence checks passed")

/// Exercise one invocation with a monotonic clock and synthetic active/idle intervals.
func testSustainedImprovementTiming() throws {
    var routine = ImprovementRoutine(name: "Sustained", prompt: "Improve", passes: 2)
    precondition(routine.minimumSeconds == 0)
    let legacy = try JSONDecoder().decode(ImprovementRoutine.self, from: JSONEncoder().encode(routine))
    precondition(legacy.minimumSeconds == 0)
    routine.minimumWorkingMinutes = 60
    let decoded = try JSONDecoder().decode(ImprovementRoutine.self, from: JSONEncoder().encode(routine))
    precondition(decoded.minimumSeconds == 3600)
    let passes = ImprovementPass.queue([decoded], automatic: true)
    var timing = ImprovementTiming(routine: decoded)
    let start = SuspendingClock().now
    timing.resume(at: start)
    precondition(timing.description(at: start.advanced(by: .milliseconds(500))).contains("0m 0s active / 1h 0m 0s minimum · 1h 0m 0s remaining"))
    timing.pause(at: start.advanced(by: .seconds(100)))
    // An approval wait and the gap before the next pass do not count.
    precondition(timing.elapsed(at: start.advanced(by: .seconds(300))) == 100)
    precondition(timing.continuation(after: passes[0], at: start.advanced(by: .seconds(300))) == nil)
    timing.resume(at: start.advanced(by: .seconds(300)))
    timing.resume(at: start.advanced(by: .seconds(310)))
    timing.finishTurn(at: start.advanced(by: .seconds(500)))
    // A delayed turn-start notification after completion must not count idle time.
    timing.resume(at: start.advanced(by: .seconds(550)))
    precondition(timing.elapsed(at: start.advanced(by: .seconds(600))) == 300)
    let continuation = timing.continuation(after: passes[1], at: start.advanced(by: .seconds(600)))!
    precondition(continuation.continuation == 1 && continuation.routine.id == decoded.id)
    timing.prepareTurn(at: start.advanced(by: .seconds(600)))
    timing.resume(at: start.advanced(by: .seconds(600)))
    timing.finishTurn(at: start.advanced(by: .seconds(3899)))
    let resumed = start.advanced(by: .seconds(4000))
    precondition(timing.elapsed(at: resumed) == 3599)
    let finalContinuation = timing.continuation(after: continuation, at: resumed)!
    precondition(finalContinuation.continuation == 2 && finalContinuation.routine.id == decoded.id)
    timing.prepareTurn(at: resumed)
    timing.resume(at: resumed)
    let finished = resumed.advanced(by: .seconds(1))
    timing.finishTurn(at: finished)
    precondition(timing.elapsed(at: finished) == 3600)
    precondition(timing.continuation(after: finalContinuation, at: finished) == nil)
    precondition(timing.description(at: finished).contains("minimum reached"))
    var stalled = ImprovementTiming(routine: decoded)
    var observed = ImprovementTurnEvidence()
    observed.record(["type": "commandExecution", "status": "completed", "command": "swift test", "exitCode": 0])
    precondition(stalled.stopReason(summary: "Blueprint routine result: no progress", evidence: observed) == nil)
    precondition(stalled.stopReason(summary: "Blueprint routine result: no progress", evidence: observed) != nil)
    precondition(stalled.stopReason(summary: "No remaining fixes.\nBlueprint routine result: exhausted", evidence: ImprovementTurnEvidence())?.contains("exhausted") == true)
    // Reaching the minimum does not justify pointless remaining configured passes.
    precondition(timing.stopReason(summary: "No remaining fixes.\nBlueprint routine result: exhausted", evidence: observed)?.contains("exhausted") == true)

    // Tool failures and delegation activity alone do not justify consuming more allowance.
    var empty = ImprovementTurnEvidence()
    empty.record(["type": "collabAgentToolCall", "status": "completed"])
    empty.record(["type": "commandExecution", "status": "completed", "command": "swift test", "exitCode": 1])
    empty.record(["type": "mcpToolCall", "status": "completed", "result": ["isError": true]])
    empty.record(["type": "mcpToolCall", "status": "completed", "error": ["message": "Computer interaction unavailable"]])
    empty.record(["type": "mcpToolCall", "status": "completed", "error": ["message": ""]])
    empty.record(["type": "mcpToolCall", "status": "failed"])
    empty.record(["type": "dynamicToolCall", "status": "completed", "success": false])
    empty.record(["type": "dynamicToolCall", "status": "failed", "success": true])
    empty.record(["type": "dynamicToolCall", "success": 1])
    empty.record(["type": "webSearch", "results": []])
    precondition(empty.successfulActions == 0 && !empty.hasConcreteChanges)
    var noEvidence = ImprovementTiming(routine: decoded)
    let unsupported = "Claimed progress.\nBlueprint routine result: progress\n"
    precondition(noEvidence.stopReason(summary: unsupported, evidence: empty) == nil)
    precondition(noEvidence.stopReason(summary: unsupported, evidence: empty) != nil)

    // A review-only routine can advance with a substantive report and successful verification.
    var review = ImprovementTiming(routine: decoded)
    observed.record(["type": "imageView", "path": "fixture.png"])
    observed.record(["type": "webSearch", "results": [["title": "Fixture result"]]])
    observed.record(["type": "dynamicToolCall", "status": "completed", "success": true])
    observed.record(["type": "dynamicToolCall", "success": true])
    precondition(observed.successfulActions == 5)
    for _ in 0..<3 {
        precondition(review.stopReason(summary: "A reproducible finding.\nBlueprint routine result: progress", evidence: observed) == nil)
    }
    precondition(review.stopReason(summary: "Read code without a report", evidence: observed) == nil)
    precondition(review.stopReason(summary: "Blueprint routine result: progress\n  ", evidence: observed) != nil)
    var changes = ImprovementTurnEvidence()
    changes.record(["type": "fileChange", "status": "completed", "changes": [["path": "Sources/app.swift"]]])
    precondition(changes.changedFiles == 1 && changes.hasConcreteChanges)
    precondition(review.stopReason(summary: "Changed a file", evidence: changes) == nil)
    var artwork = ImprovementTurnEvidence()
    artwork.record(["type": "imageGeneration", "id": "inline", "status": "completed", "result": "cG5n"])
    artwork.record(["type": "imageGeneration", "id": "referenced", "status": "completed", "fileId": "fixture-file"])
    artwork.record(["type": "imageGeneration", "id": "failed", "status": "completed", "fileId": "fixture-failed", "failure": ["message": "Failed"]])
    precondition(artwork.generatedImages == 2 && artwork.changedFiles == 0 && artwork.hasConcreteChanges)

    var bundled = ImprovementRoutine.standard
    bundled.minimumWorkingMinutes = 60
    var bundledTiming = ImprovementTiming(routine: bundled)
    var reconnaissance = ImprovementTurnEvidence()
    reconnaissance.record(["type": "commandExecution", "status": "completed", "command": "cat AGENTS.md", "exitCode": 0])
    precondition(reconnaissance.successfulActions == 1 && reconnaissance.verificationActions == 0)
    let report = "Read the same specification.\nBlueprint routine result: progress"
    precondition(bundledTiming.stopReason(summary: report, evidence: reconnaissance) == nil)
    precondition(bundledTiming.stopReason(summary: report, evidence: reconnaissance) != nil)
    var verified = ImprovementTurnEvidence()
    verified.record(["type": "commandExecution", "status": "completed", "command": "npm run test", "exitCode": 0])
    verified.record(["type": "mcpToolCall", "status": "completed", "server": "cua_repl", "tool": "js"])
    verified.record(["type": "commandExecution", "status": "completed", "command": "python3 scripts/smoke_check.py", "exitCode": 0])
    verified.record(["type": "commandExecution", "status": "completed", "command": "python3 Tests/testFixture.py", "exitCode": 0])
    precondition(verified.verificationActions == 4)
    let loggedCheck = "./scripts/test.sh model > '/private/tmp/Blueprint test.log' 2>&1"
    let signature = "/usr/bin/codesign --verify --deep --strict"
    for exitCode in [0, 1, nil] as [Int?] {
        for target in ["Candidate.app", #""$candidate""#] {
            let command = signature + " " + target
            let evidence = VerificationCommandKind.evidence(command, exitCode: exitCode)
            precondition(
                evidence.recognized && evidence.confirmed == (exitCode == 0),
                "Unexpected signature evidence for \(command), exit \(String(describing: exitCode)): \(evidence)"
            )
        }
    }
    for command in [
        #""$executable" --verify --deep --strict Candidate.app"#,
        #"/usr/bin/codesign "$action" --deep --strict Candidate.app"#,
        #"/usr/bin/codesign --verify "$flag" Candidate.app"#,
        signature + #" "$(resolve_candidate)""#,
        signature + #" "${candidate}""#,
        signature + #" "$candidate".app"#,
        signature + #" "prefix/$candidate""#,
        signature + #" "$candidate" > "$log""#,
        #"./scripts/test.sh "$suite""#,
    ] {
        let evidence = VerificationCommandKind.evidence(command, exitCode: 0)
        precondition(!evidence.recognized && !evidence.confirmed, command)
    }
    let maskedSignature = VerificationCommandKind.evidence(signature + #" "$candidate" || true"#, exitCode: 0)
    precondition(maskedSignature.recognized && !maskedSignature.confirmed)
    precondition(VerificationCommandKind.recognize(loggedCheck) == .tests)
    precondition(VerificationCommandKind.confirmed(loggedCheck, exitCode: 0))
    precondition(VerificationCommandKind.confirmed("./scripts/build.sh >> /private/tmp/build.log", exitCode: 0))
    precondition(!VerificationCommandKind.confirmed(loggedCheck, exitCode: 1))
    precondition(!VerificationCommandKind.confirmed(loggedCheck + " || true", exitCode: 0))
    precondition(!VerificationCommandKind.confirmed(loggedCheck + "; tail /private/tmp/build.log", exitCode: 0))
    precondition(!VerificationCommandKind.confirmed("./scripts/test.sh model > ", exitCode: 0))
    precondition(!VerificationCommandKind.confirmed("./scripts/test.sh model > >(tee log)", exitCode: 0))
    precondition(VerificationCommandKind.recognize("pytest --help") == nil)
    precondition(VerificationCommandKind.recognize("pytest --collect-only") == nil)
    precondition(!VerificationCommandKind.confirmed("python3 -m pytest --co > collection.log", exitCode: 0))
    precondition(VerificationCommandKind.recognize("swift test list") == nil)
    precondition(VerificationCommandKind.recognize("swift test --list-tests") == nil)
    precondition(VerificationCommandKind.recognize("cargo test --no-run") == .compilation)
    precondition(VerificationCommandKind.recognize("cargo test -- --list") == nil)
    precondition(VerificationCommandKind.recognize("cargo test -- --nocapture") == .tests)
    precondition(VerificationCommandKind.recognize("python3 -m unittest discover") == .tests)
    precondition(VerificationCommandKind.recognize("cargo test --help") == nil)
    precondition(VerificationCommandKind.recognize("tidy -v") == nil)
    precondition(VerificationCommandKind.recognize("python3 test_fixture.py.backup") == nil)
    precondition(bundledTiming.stopReason(summary: "Verified the changed interface.\nBlueprint routine result: progress", evidence: verified) == nil)
    var repeated = ImprovementTiming(routine: bundled)
    let repeatedReport = "Verified the unchanged checks.\nBlueprint routine result: progress"
    precondition(repeated.stopReason(summary: repeatedReport, evidence: verified) == nil)
    precondition(repeated.stopReason(summary: "  VERIFIED   the unchanged checks.\nBlueprint routine result: progress", evidence: verified) == nil)
    precondition(repeated.stopReason(summary: repeatedReport, evidence: verified)?.contains("verification-only report repeated") == true)

    let citationFooter = """

    <oai-mem-citation>
    <citation_entries>
    MEMORY.md:1-2|note=[fixture]
    </citation_entries>
    <rollout_ids>
    019c6e27-e55b-73d1-87d8-4e01f1f75043
    </rollout_ids>
    </oai-mem-citation>
    """
    let citedReport = repeatedReport + "\n" + citationFooter
    precondition(ImprovementTiming.marker(in: citedReport) == "progress")
    precondition(ImprovementTiming.marker(in: citedReport.replacingOccurrences(of: "\n", with: "\r\n")) == "progress")
    precondition(ImprovementTiming.marker(in: "Example only.\n```\nBlueprint routine result: progress") == nil)
    precondition(ImprovementTiming.marker(in: "Example only.\n```\nBlueprint routine result: progress\n" + citationFooter) == nil)
    precondition(DevelopmentTaskOutcome.reported(in: "Delivered.\nBlueprint task result: complete\n" + citationFooter) == .complete)
    precondition(DevelopmentTaskOutcome.reported(in: "Delivered.\nBlueprint task result: complete\n" + citationFooter + "\nExtra text") == .unconfirmed)
    let spacedCitedReport = repeatedReport + "\n \t\n" + citationFooter
    precondition(ImprovementTiming.marker(in: spacedCitedReport) == "progress")
    precondition(verified.description(summary: spacedCitedReport).hasSuffix("agent reported progress"))
    precondition(ImprovementTiming.marker(in: " \t\n" + citationFooter) == nil)
    precondition(verified.description(summary: citedReport).hasSuffix("agent reported progress"))
    precondition(ImprovementTiming.marker(in: citedReport + "\nAdditional report text") == nil)
    let duplicateClosingTag = citedReport.replacingOccurrences(
        of: "</rollout_ids>", with: "</rollout_ids>\nAdditional report text\n</rollout_ids>"
    )
    precondition(ImprovementTiming.marker(in: duplicateClosingTag) == nil)
    let emptyRolloutIDs = citedReport.replacingOccurrences(of: "019c6e27-e55b-73d1-87d8-4e01f1f75043\n", with: "")
    precondition(ImprovementTiming.marker(in: emptyRolloutIDs) == "progress")
    precondition(ImprovementTiming.marker(in: citedReport.replacingOccurrences(of: "</rollout_ids>\n", with: "")) == nil)
    var citationOnly = ImprovementTiming(routine: bundled)
    let noFindingReport = "Blueprint routine result: progress\n" + citationFooter
    precondition(citationOnly.stopReason(summary: noFindingReport, evidence: verified) == nil)
    precondition(citationOnly.stopReason(summary: noFindingReport, evidence: verified)?.contains("lacked observable") == true)
    var citedTiming = ImprovementTiming(routine: bundled)
    precondition(citedTiming.stopReason(summary: citedReport, evidence: verified) == nil)
    precondition(citedTiming.stopReason(summary: repeatedReport, evidence: verified) == nil)
    let changedCitation = citedReport.replacingOccurrences(of: "MEMORY.md:1-2", with: "MEMORY.md:3-4")
    precondition(citedTiming.stopReason(summary: changedCitation, evidence: verified)?.contains("verification-only report repeated") == true)
    precondition(citedTiming.stopReason(summary: "No remaining fixes.\nBlueprint routine result: exhausted\n" + citationFooter,
                                       evidence: verified)?.contains("exhausted") == true)

    var distinct = ImprovementTiming(routine: bundled)
    for finding in ["Verified the first interaction.", "Identified a second reproducible issue.", "Verified a different build path."] {
        precondition(distinct.stopReason(summary: finding + "\nBlueprint routine result: progress", evidence: verified) == nil)
    }
    precondition(distinct.stopReason(summary: repeatedReport, evidence: verified) == nil)
    precondition(distinct.stopReason(summary: repeatedReport, evidence: artwork) == nil,
                 "Actual newly recorded artwork should not be discounted by a repeated report")

    var profile = TeamProfile()
    let generated = ImprovementRoutine(name: "Team-selected work", prompt: profile.prompt, teamProfile: profile, minimumWorkingMinutes: 60)
    var generatedTiming = ImprovementTiming(routine: generated)
    precondition(generated.requiresImplementationEvidence)
    precondition(generatedTiming.stopReason(summary: report, evidence: reconnaissance) == nil)
    precondition(generatedTiming.stopReason(summary: report, evidence: reconnaissance) != nil)
    profile.additionalInstructions = "Review only; report findings without implementing changes."
    let customReview = ImprovementRoutine(name: "Review", prompt: profile.prompt, teamProfile: profile, minimumWorkingMinutes: 60)
    precondition(!customReview.requiresImplementationEvidence)
}
try testSustainedImprovementTiming()
print("Sustained improvement duration checks passed")

/// Verify exclusive focus, normalized weights, runtime limits and saved prompt configurations.
func testTeamPromptGenerator() throws {
    var profile = TeamProfile()
    precondition(profile.active.count == TeamDiscipline.allCases.count)
    precondition(profile.prompt.contains(DevelopmentWorkPolicy.instructions))
    precondition(profile.shares.values.reduce(0, +) == 100)
    for preset in TeamPreset.allCases {
        profile.weights = preset.weights
        precondition(profile.isValid && profile.shares.values.reduce(0, +) == 100)
    }
    profile.weights = TeamPreset.branding.weights
    profile.targetAgents = 12
    profile.additionalInstructions = "Retain cobalt and ivory identity."
    precondition(profile.active == [.branding])
    precondition(profile.shares == [.branding: 100])
    precondition(profile.prompt.contains("Branding & product copy** (priority 5/5, approximately 100%"))
    precondition(profile.prompt.contains("up to 12 concurrently open specialist agents"))
    precondition(profile.prompt.contains("Disabled elective disciplines"))
    precondition(!profile.prompt.contains(TeamDiscipline.reliability.responsibility))
    precondition(profile.prompt.contains("Retain cobalt and ivory identity."))
    let routine = ImprovementRoutine(name: "Brand", prompt: profile.prompt, automatic: false, passes: 1, teamProfile: profile)
    let decoded = try JSONDecoder().decode(ImprovementRoutine.self, from: JSONEncoder().encode(routine))
    precondition(decoded == routine)
    precondition(decoded.teamProfile?.prompt == decoded.prompt)
    let queued = ImprovementPass.queue([decoded], automatic: false)
    precondition(queued.count == 1 && queued[0].instruction(scope: "Brand only").contains(profile.prompt))
    let originalPrompt = profile.prompt
    precondition(decoded.teamProfile?.workflow == nil)
    profile.workflow = .continuousSwarm
    precondition(profile.prompt.contains("### Concurrent operating roles"))
    precondition(profile.prompt.contains("Review and verification: independently inspect completed changes"))
    precondition(profile.prompt.contains("up to 12 concurrently open specialist agents"))
    precondition(!profile.prompt.contains(TeamDiscipline.reliability.responsibility))
    precondition(profile.shares == [.branding: 100])
    let restored = try JSONDecoder().decode(TeamProfile.self, from: JSONEncoder().encode(profile))
    precondition(restored == profile && restored.prompt == profile.prompt)
    profile.workflow = nil
    precondition(profile.prompt == originalPrompt)
    profile.setPriority(0, for: .branding)
    precondition(!profile.isValid && profile.shares.isEmpty)
    profile.setPriority(20, for: .reliability)
    profile.setPriority(2, for: .testing)
    profile.setPriority(-1, for: .branding)
    profile.targetAgents = 100
    precondition(profile.priority(.reliability) == 5 && profile.priority(.branding) == 0)
    precondition(profile.shares == [.reliability: 71, .testing: 29])
    precondition(profile.agentLimit == 24)
}
try testTeamPromptGenerator()
print("Team priority allocation, generated prompt and persistence checks passed")

/// Ensure README guidance is selectable independently and included only for enabled specialists.
func testReadmeSkill() throws {
    var profile = TeamProfile(weights: TeamPreset.readmeShowcase.weights)
    precondition(profile.active == [.readmeShowcase])
    precondition(profile.shares == [.readmeShowcase: 100])
    precondition(ReadmeSkill.instructions.contains("Capture authentic application evidence"))
    precondition(profile.prompt.contains(ReadmeSkill.instructions))
    precondition(profile.prompt.contains("Give the README specialist the complete following skill instructions"))
    profile.weights = TeamPreset.branding.weights
    precondition(!profile.prompt.contains(ReadmeSkill.instructions))
    profile.weights = TeamPreset.documentation.weights
    precondition(!profile.prompt.contains(ReadmeSkill.instructions))
    profile.setPriority(3, for: .readmeShowcase)
    precondition(profile.prompt.contains(ReadmeSkill.instructions))
    let routine = ImprovementRoutine(name: "README showcase", prompt: profile.prompt, automatic: false, passes: 1, teamProfile: profile)
    let decoded = try JSONDecoder().decode(ImprovementRoutine.self, from: JSONEncoder().encode(routine))
    precondition(decoded.teamProfile?.priority(.readmeShowcase) == 3)
    precondition(decoded.prompt.contains(ReadmeSkill.instructions))
}
try testReadmeSkill()
print("Comprehensive README skill selection and prompt integration checks passed")

/// Ensure brand identity guidance follows branding priorities and works alongside README presentation.
func testBrandIdentitySkill() throws {
    var profile = TeamProfile(weights: TeamPreset.branding.weights)
    precondition(profile.active == [.branding])
    precondition(profile.shares == [.branding: 100])
    precondition(BrandIdentitySkill.instructions.contains("Create original visual assets"))
    precondition(BrandIdentitySkill.instructions.contains("native image-generation tool"))
    precondition(profile.prompt.contains(BrandIdentitySkill.instructions))
    precondition(!profile.prompt.contains(ReadmeSkill.instructions))
    profile.setPriority(3, for: .readmeShowcase)
    precondition(profile.prompt.contains(BrandIdentitySkill.instructions))
    precondition(profile.prompt.contains(ReadmeSkill.instructions))
    profile.setPriority(0, for: .branding)
    precondition(!profile.prompt.contains(BrandIdentitySkill.instructions))
    precondition(profile.prompt.contains(ReadmeSkill.instructions))
    profile.weights = TeamPreset.bugs.weights
    precondition(!profile.prompt.contains(BrandIdentitySkill.instructions))
    let routine = ImprovementRoutine(name: "Brand identity", prompt: TeamProfile(weights: TeamPreset.branding.weights).prompt, automatic: false, passes: 1, teamProfile: TeamProfile(weights: TeamPreset.branding.weights))
    let decoded = try JSONDecoder().decode(ImprovementRoutine.self, from: JSONEncoder().encode(routine))
    precondition(decoded.prompt.contains(BrandIdentitySkill.instructions) && decoded.teamProfile?.priority(.branding) == 5)
}
try testBrandIdentitySkill()
print("Brand identity skill selection and prompt integration checks passed")

/// Verify private idea migration, exact large imports and exclusive, recoverable promotion.
func testIdeaStudioPromotion() throws {
    let manager = FileManager.default
    let parent = manager.temporaryDirectory.appendingPathComponent("blueprint-idea-\(UUID().uuidString)")
    try manager.createDirectory(at: parent, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: parent) }
    let canonical = parent.resolvingSymlinksInPath().path
    let ordinary = Project(name: "Old project", root: parent.path)
    let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(ordinary))
    precondition(!decoded.isIdea)
    let original = "   # Weather requirements\n" + String(repeating: "Forecast, météo, ☀️, accessibility.\n", count: 4_000) + "\nExact ending.  "
    let proposal = IdeaProposal(name: "Weather App", summary: "An accessible local-first forecast", specification: "# Weather App\n\n- Offline forecasts\n- Accessible contrast\n")
    var renamed = proposal
    renamed.rename(to: "Weather Desk")
    precondition(renamed.name == "Weather Desk" && renamed.specification == "# Weather Desk\n\n- Offline forecasts\n- Accessible contrast\n")
    let document = Artifact(path: ".blueprint/designs/forecast.html", text: "<!doctype html><h1>Forecast</h1>", hash: nil)
    var idea = Project(name: "Untitled idea", root: "")
    idea.messages = [Message(role: "user", text: original), Message(role: "assistant", text: "Let's build Weather App.")]
    idea.draft = ProjectDraft(text: "A further question", images: [])
    idea.ideaStudio = IdeaStudioState(proposal: proposal, documents: [document], importedPrompts: [original])
    let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(idea))
    precondition(saved.isIdea && saved.root.isEmpty)
    precondition(saved.ideaStudio?.importedPrompts.first == original && saved.messages.first?.text == original && saved.draft == idea.draft)
    var importState = saved.ideaStudio!
    importState.setImportSuperseded(0, superseded: false)
    precondition(importState.importsAwaitingReview == [0] && !importState.canCreateProject)
    var pendingDraft = IdeaStudioState(proposal: IdeaProposal(name: "Existing Idea", summary: "Reviewed", specification: "# Existing Idea"))
    precondition(pendingDraft.canCreateProject)
    pendingDraft.importingSpecification = true
    precondition(!pendingDraft.canCreateProject)
    pendingDraft.importingSpecification = false
    precondition(pendingDraft.canCreateProject)
    importState.setImportSuperseded(0, superseded: true)
    precondition(importState.importsAwaitingReview.isEmpty && importState.supersededImports == [0] && importState.importedPrompts == [original])
    precondition(IdeaCreationIntent.suggestedFolder("Weather App") == "WeatherApp")
    var coverage = DocumentReadCoverage(total: 100, initial: 20)
    coverage.include(offset: 80, length: 20)
    precondition(coverage.nextOffset == 20)
    coverage.include(offset: 20, length: 60)
    precondition(coverage.nextOffset == nil)
    precondition(IdeaCreationIntent.suggestedFolder("  météo • café ") == "MétéoCafé")
    for invalid in ["", "..", ".hidden", "a/b", "a:b", "a\\b", "a\n", " name", "name "] {
        precondition(!IdeaCreationIntent.validFolder(invalid))
    }
    precondition(!IdeaStudioState.permitsDocument(".blueprint/../outside.md"))
    precondition(!IdeaStudioState.permitsDocument(".blueprint/product.md") && !IdeaStudioState.permitsDocument(".blueprint/imported-specification-1.md"))
    precondition(IdeaStudioState.permitsDocument(".blueprint/decisions.md") && IdeaStudioState.permitsDocument(document.path))
    let intent = IdeaCreationIntent(parent: canonical, folder: "WeatherApp", proposal: proposal)
    precondition(!manager.fileExists(atPath: intent.destination.path) && !intent.wasPublished())
    try intent.create(studio: idea.ideaStudio!)
    precondition(intent.wasPublished())
    let imported = try String(contentsOf: intent.destination.appendingPathComponent(".blueprint/imported-specification-1.md"), encoding: .utf8)
    precondition(imported == original)
    let spec = try String(contentsOf: intent.destination.appendingPathComponent(".blueprint/product.md"), encoding: .utf8)
    precondition(spec == proposal.specification)
    precondition(manager.fileExists(atPath: intent.destination.appendingPathComponent(document.path).path))
    precondition(manager.fileExists(atPath: intent.destination.appendingPathComponent("AGENTS.md").path))
    let index = try String(contentsOf: intent.destination.appendingPathComponent(".blueprint/index.md"), encoding: .utf8)
    precondition(index.contains("designs/forecast.html") && index.contains("imported-specification-1.md"))
    do { try intent.create(studio: idea.ideaStudio!); preconditionFailure("Existing project overwritten") } catch {}
    let unrelated = IdeaCreationIntent(parent: canonical, folder: "WeatherApp", proposal: proposal)
    precondition(!unrelated.wasPublished())
    let pending = IdeaCreationIntent(parent: canonical, folder: "Unpublished", proposal: proposal)
    let stage = URL(fileURLWithPath: canonical).appendingPathComponent(".blueprint-create-\(pending.id.uuidString)/.blueprint")
    try manager.createDirectory(at: stage, withIntermediateDirectories: true)
    try pending.id.uuidString.write(to: stage.appendingPathComponent(".idea-creation"), atomically: true, encoding: .utf8)
    precondition(!pending.wasPublished())
    pending.discardUnpublishedStaging()
    precondition(!manager.fileExists(atPath: stage.deletingLastPathComponent().path) && !manager.fileExists(atPath: pending.destination.path))
    let raceA = IdeaCreationIntent(parent: canonical, folder: "Race", proposal: proposal)
    let raceB = IdeaCreationIntent(parent: canonical, folder: "Race", proposal: renamed)
    let raceStudio = idea.ideaStudio!
    DispatchQueue.concurrentPerform(iterations: 2) { index in
        try? (index == 0 ? raceA : raceB).create(studio: raceStudio)
    }
    precondition(raceA.wasPublished() != raceB.wasPublished())
    let victor = raceA.wasPublished() ? proposal : renamed
    let raceProduct = try String(contentsOf: raceA.destination.appendingPathComponent(".blueprint/product.md"), encoding: .utf8)
    precondition(raceProduct == victor.specification)
    let collision = URL(fileURLWithPath: canonical).appendingPathComponent("ExistingLink")
    try manager.createSymbolicLink(at: collision, withDestinationURL: intent.destination)
    do { try IdeaCreationIntent(parent: canonical, folder: "ExistingLink", proposal: proposal).validate(); preconditionFailure("Symlink accepted") } catch {}
    let id = idea.id, messages = idea.messages.map(\.id)
    idea.promoteIdea(intent)
    precondition(!idea.isIdea && idea.id == id && idea.messages.map(\.id) == messages && idea.name == "Weather App")
    precondition(idea.root == intent.destination.path && idea.buildThread == nil && idea.buildStatus == "Not built")
}
try testIdeaStudioPromotion()
print("Idea Studio persisted conversation, exact large imports, safe folder naming and exclusive promotion checks passed")

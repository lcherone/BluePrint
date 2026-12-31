import Foundation
import AppKit
import CoreFoundation
import CryptoKit
import Darwin
import ImageIO
import UniformTypeIdentifiers

struct BlueprintError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

typealias JSON = [String: Any]

/// Track the selected project independently of the helper's confirmed filesystem root.
struct ProjectScope {
    private(set) var selected: UUID?
    private(set) var requestID = UUID()
    private var confirmed: UUID?

    var isReady: Bool { selected != nil && selected == confirmed }

    /// Revoke the previous root before changing or reconnecting a project.
    mutating func select(_ id: UUID?) {
        selected = id
        invalidate()
    }

    /// Accept a successful root selection only for the current project.
    mutating func confirm(_ id: UUID, request: UUID) {
        if selected == id, request == requestID { confirmed = id }
    }

    /// Revoke the helper root after a disconnect or failed selection.
    mutating func invalidate() { confirmed = nil; requestID = UUID() }
}

/// A planning message or development update retained in the local conversation.
/// Bounded, agent-reported progress retained with the completed conversation update.
struct DevelopmentProgress: Codable, Equatable, Identifiable {
    struct Step: Codable, Equatable, Identifiable {
        enum Status: String, Codable { case pending, inProgress, completed, blocked }
        let id: Int
        let title: String
        let status: Status
    }

    /// Compact evidence from server-reported activity, retained independently of the technical log.
    struct ObservedWork: Codable, Equatable {
        var changeEvents = 0
        var recentPaths: [String] = []
        var recognizedChecks = 0
        var confirmedChecks = 0
        var confirmedBuilds = 0
        var failures = 0

        /// Retain the latest distinct named changes without accumulating the full file history.
        mutating func recordChanges(_ paths: [String]) {
            changeEvents += 1
            for path in paths where !path.isEmpty {
                recentPaths.removeAll { $0 == path }
                recentPaths.append(path)
            }
            recentPaths = Array(recentPaths.suffix(8))
        }

        var summary: String {
            [changeEvents > 0 ? "\(changeEvents) recorded file-change \(changeEvents == 1 ? "event" : "events")" : nil,
             confirmedBuilds > 0 ? "\(confirmedBuilds) confirmed \(confirmedBuilds == 1 ? "build" : "builds")" : nil,
             recognizedChecks > 0 ? "\(confirmedChecks) of \(recognizedChecks) checks confirmed" : nil,
             failures > 0 ? "\(failures) recorded \(failures == 1 ? "failure" : "failures")" : nil]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    var id = UUID()
    var steps: [Step] = []
    var explanation = ""
    var updates: [String] = []
    var observedWork: ObservedWork?

    /// Accept a complete server plan snapshot, including explicit reopened or removed steps.
    mutating func applyPlan(_ params: JSON, redacting: (String) -> String) {
        guard let plan = params["plan"] as? [JSON] else { return }
        steps = plan.prefix(20).enumerated().compactMap { index, item in
            guard let title = item["step"] as? String, !title.isEmpty,
                  let raw = item["status"] as? String, let status = Step.Status(rawValue: raw) else { return nil }
            return Step(id: index, title: String(redacting(title).prefix(500)), status: status)
        }
        explanation = String(redacting(params["explanation"] as? String ?? "").prefix(1000))
    }

    /// Retain recent public milestones without copying the underlying development transcript.
    mutating func recordUpdate(_ text: String) {
        let update = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
        guard !update.isEmpty, updates.last != update else { return }
        updates.append(update)
        if updates.count > 4 { updates.removeFirst(updates.count - 4) }
    }

    /// Update the user-facing evidence only for a completed change, recognized check or recorded failure.
    mutating func recordActivity(_ item: JSON, namedPaths: [String], failed: Bool) {
        var evidence = observedWork ?? ObservedWork()
        if item["type"] as? String == "fileChange", item["status"] as? String == "completed" {
            evidence.recordChanges(namedPaths)
        }
        if item["type"] as? String == "commandExecution", let command = item["command"] as? String {
            let completed = item["status"] as? String == "completed"
            let check = VerificationCommandKind.evidence(command, exitCode: completed ? VerificationCommandKind.reportedExitCode(item) : nil)
            if check.recognized { evidence.recognizedChecks += 1 }
            if check.confirmed {
                evidence.confirmedChecks += 1
                if case .build? = VerificationCommandKind.recognize(command) { evidence.confirmedBuilds += 1 }
            }
        }
        if failed { evidence.failures += 1 }
        if !evidence.summary.isEmpty { observedWork = evidence }
    }

    var hasContent: Bool { !steps.isEmpty || !explanation.isEmpty || !updates.isEmpty || observedWork != nil }
}

struct Message: Codable, Identifiable {
    var id = UUID()
    var role: String
    var text: String
    var status: String? = nil
    var images: [String] = []
    var changedFiles: [String]?
    var recordedAt: Date? = Date()
    var developmentTurnID: String?
    var productTestUpdate: Bool?
    /// Actual recorded result, independent of the requested scope; absent in older records.
    var developmentOutcome: String?
    var developmentActivityWarning: Bool?
    var developmentProgress: DevelopmentProgress?
    var developmentRoutineTiming: String?
    var developmentSpecificationBuild: Bool?
    var developmentObservedWork: Bool?
    var workbookFollowUpResult: WorkbookFollowUpResult?

    /// Keep long development details behind the full-message action in conversation.
    var developmentPreview: String? {
        let previewLimit = developmentOutcome == nil ? 400 : 1200
        guard role == "development", text.count > previewLimit + 20 else { return nil }
        let report = developmentOutcome ?? text
        guard report.count > previewLimit else { return report }
        let prefix = report.prefix(previewLimit)
        if let lineEnd = prefix.lastIndex(where: \.isNewline),
           prefix.distance(from: prefix.startIndex, to: lineEnd) >= previewLimit / 2 {
            return prefix[..<lineEnd].trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n…"
        }
        if let wordEnd = prefix.lastIndex(where: \.isWhitespace),
           prefix.distance(from: prefix.startIndex, to: wordEnd) >= previewLimit * 4 / 5 {
            return prefix[..<wordEnd].trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return String(prefix) + "…"
    }

    /// Present the delivery label in readers while preserving the exact saved message for copying.
    var developmentReaderText: String {
        guard let report = DevelopmentReportPresentation(message: self, preview: text),
              let outcome = report.outcome, let label = report.deliveryLabel, label != outcome.label,
              let boundary = text.range(of: "\n\n"),
              text[..<boundary.lowerBound].hasSuffix(outcome.label) else { return text }
        return String(text[..<boundary.lowerBound].dropLast(outcome.label.count)) + label + text[boundary.lowerBound...]
    }
}

/// Display the title, lifecycle and delivery result in a generated development report separately from its narrative.
struct DevelopmentReportPresentation {
    let title: String
    let state: String
    let outcome: DevelopmentTaskOutcome?
    let narrative: String
    let activityWarning: Bool
    let specificationBuild: Bool
    let observedWork: Bool

    var deliveryLabel: String? { outcome?.presentationLabel(specification: specificationBuild, observedWork: observedWork) }

    var hasProgressRemaining: Bool { outcome == .incomplete && observedWork }

    /// Recognize only the generated header in a bounded preview of the same saved report.
    init?(message: Message, preview: String) {
        guard message.role == "development", let saved = message.developmentOutcome,
              preview.hasPrefix("**"), let boundary = preview.range(of: "\n\n"),
              saved.hasPrefix(String(preview[..<boundary.upperBound])),
              let titleEnd = preview[..<boundary.lowerBound].range(of: "** · "),
              titleEnd.lowerBound > preview.index(preview.startIndex, offsetBy: 2) else { return nil }
        let savedTitle = String(preview[preview.index(preview.startIndex, offsetBy: 2)..<titleEnd.lowerBound])
        let taskPrefix = "Development task: "
        title = savedTitle.hasPrefix(taskPrefix) && savedTitle.count > taskPrefix.count ? String(savedTitle.dropFirst(taskPrefix.count)) : savedTitle
        let status = String(preview[titleEnd.upperBound..<boundary.lowerBound])
        let fields = status.components(separatedBy: " · ")
        guard fields.count <= 2, let state = fields.first, !state.isEmpty else { return nil }
        self.state = state.prefix(1).uppercased() + state.dropFirst()
        outcome = [DevelopmentTaskOutcome.complete, .incomplete, .blocked, .unconfirmed]
            .first { fields.count == 2 && $0.label == fields[1] }
        guard fields.count == 1 || outcome != nil else { return nil }
        narrative = String(preview[boundary.upperBound...])
        activityWarning = message.developmentActivityWarning == true
        specificationBuild = message.developmentSpecificationBuild ?? (title == "Build current specification")
        let evidence = message.developmentProgress?.observedWork
        observedWork = message.developmentObservedWork ?? ((evidence?.changeEvents ?? 0) > 0 || (evidence?.confirmedChecks ?? 0) > 0)
    }
}

/// Unsent conversation input kept in the private project store.
struct ProjectDraft: Codable, Equatable {
    var text: String
    var images: [String]

    var isEmpty: Bool { text.isEmpty && images.isEmpty }
}

/// Explicit commands typed in Plan mode retain the established development dispatch behavior.
enum ExplicitDevelopmentRequest: Equatable {
    case specification
    case scoped(String)
    case missingBrief

    enum Kind { case specification, scoped, missingBrief }

    private static let specificationPhrases: Set<String> = [
        "build this project", "build the project", "implement the latest specification",
        "build it", "start building", "implement this project", "implement the current specification",
        "implement the spec", "implement this", "start implementation", "build this now"
    ]
    private static let maximumPhraseLength = specificationPhrases.map { $0.unicodeScalars.count }.max() ?? 0

    /// Classify a live draft without allocating or lowercasing the potentially large implementation brief.
    static func kind(_ text: String) -> Kind? {
        let whitespace = CharacterSet.whitespacesAndNewlines
        let leading = text.unicodeScalars.drop(while: whitespace.contains)
        let head = String(leading.prefix(17)).lowercased()
        let normalized = head.hasPrefix("please ") ? String(head.dropFirst(7)) : head
        if normalized.hasPrefix("build:") || normalized.hasPrefix("implement:") {
            guard let colon = leading.firstIndex(of: ":") else { return nil }
            let body = leading[leading.index(after: colon)...]
            return body.contains(where: { !whitespace.contains($0) }) ? .scoped : .missingBrief
        }
        guard normalized.hasPrefix("build ") || normalized.hasPrefix("implement ") || normalized.hasPrefix("start ") || normalized.hasPrefix(".") || normalized.hasPrefix("!") else { return nil }
        let phrase = head.hasPrefix("please ") ? leading.dropFirst(7) : leading
        let punctuation = CharacterSet(charactersIn: ".!")
        let body = phrase.drop(while: punctuation.contains)
        var end = body.endIndex
        // Trim in the established order so a space before punctuation still breaks a command.
        while end != body.startIndex, whitespace.contains(body[body.index(before: end)]) {
            body.formIndex(before: &end)
        }
        while end != body.startIndex, punctuation.contains(body[body.index(before: end)]) {
            body.formIndex(before: &end)
        }
        guard body.index(body.startIndex, offsetBy: maximumPhraseLength + 1, limitedBy: end) == nil else { return nil }
        return specificationPhrases.contains(String(body[..<end]).lowercased()) ? .specification : nil
    }

    /// Materialize the original-cased brief only when submitting the request.
    static func parse(_ text: String) -> Self? {
        switch kind(text) {
        case .specification: return .specification
        case .missingBrief: return .missingBrief
        case .scoped:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let brief = String(trimmed.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).last ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .scoped(brief)
        case nil: return nil
        }
    }
}

/// A local document edit retains its original fingerprint for safe conflict recovery.
struct SpecificationDraft: Codable, Equatable {
    let original: Artifact
    var text: String
}

/// Explicit, project-scoped authorization for supported development approval requests.
struct DevelopmentApprovals: Codable, Equatable {
    var allowCommands = false
    var allowComputerUse = false
}

/// A durable finding or user-requested improvement with agent-reported verification.
struct ImprovementWorkItem: Codable, Identifiable, Equatable {
    enum Status: String, Codable, CaseIterable {
        case pending, working, blocked, completed, suggested, dismissed
    }

    enum Priority: String, Codable, CaseIterable {
        case high, normal, low
    }

    /// Agent-reported recommendation and provenance, independent of the user's decision.
    struct Suggestion: Codable, Equatable {
        enum Scope: String, Codable {
            case routine, review
        }

        var scope: Scope
        var reason: String
        var proposedAction: String?
        var sourceTurns: [String]
        var evidenceTurn: String?
        var firstReportedAt: Date
        var resolvedTaskTurn: String?
    }

    var id = UUID()
    var title: String
    var status: Status = .pending
    var detail = ""
    var userPriority = false
    var priority: Priority?
    var prioritySetByUser: Bool?
    var userNotes: String?
    var suggestion: Suggestion?

    var effectivePriority: Priority { priority ?? (userPriority ? .high : .normal) }

    /// Maximum length of a saved follow-up after trimming surrounding whitespace.
    static let followUpNoteLimit = 4_000

    /// Count the trimmed draft and return the exact text to save when it fits.
    static func validateFollowUpNote(_ text: String) -> (characterCount: Int, textToSave: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let characterCount = trimmed.count
        return (characterCount, characterCount <= followUpNoteLimit ? trimmed : nil)
    }

    /// Open saved history directly when there are no suggested findings to review.
    static func initialRecommendationFilter(_ items: [Self]) -> String {
        let recommendations = items.filter { $0.suggestion != nil }
        return recommendations.isEmpty || recommendations.contains { $0.status == .suggested } ? "Suggested" : "All"
    }

    /// Closed recommendations retain readable priority without an editable control.
    var canEditRecommendationPriority: Bool { status != .completed && status != .dismissed }

    /// Speak the visible count and indicate that opening it reviews saved recommendations.
    static func recommendationReviewLabel(_ count: Int) -> String {
        count == 0 ? "Review next steps" : "Review \(recommendationCountLabel(count))"
    }

    /// The development turn that supplied the recommendation's displayed evidence.
    var recommendationEvidenceTurn: String? { suggestion?.evidenceTurn ?? suggestion?.sourceTurns.first }

    /// Resolve report links together, preferring evidence, then the original, then the newest related report.
    static func recommendationSourceReports(for items: [Self], in messages: [Message]) -> [UUID: Message] {
        var missingTurns = Set(items.flatMap { $0.suggestion?.sourceTurns ?? [] })
        missingTurns.formUnion(items.compactMap(\.recommendationEvidenceTurn))
        var reports: [String: (offset: Int, message: Message)] = [:]
        for (offset, message) in messages.reversed().enumerated() {
            if missingTurns.isEmpty { break }
            guard message.role == "development", let turn = message.developmentTurnID,
                  missingTurns.remove(turn) != nil else { continue }
            reports[turn] = (offset, message)
        }

        var sources: [UUID: Message] = [:]
        for item in items {
            guard let turns = item.suggestion?.sourceTurns, let firstTurn = turns.first else { continue }
            let evidence = item.recommendationEvidenceTurn.flatMap { reports[$0] }
            let source = evidence ?? reports[firstTurn]
                ?? turns.compactMap { reports[$0] }.min { $0.offset < $1.offset }
            sources[item.id] = source?.message
        }
        return sources
    }

    /// The overview retains its review entry point when no new recommendations remain.
    static func recommendationCountLabel(_ count: Int) -> String {
        switch count {
        case 0: return "Next steps"
        case 1: return "1 next step"
        default: return "\(count) next steps"
        }
    }
    /// Draft a discussion about the chosen recommendation even when it falls outside recent context.
    var discussionPrompt: String {
        guard let suggestion else { return "Let's discuss the improvement ‘\(title)’. " }
        var sections = ["Let's discuss the suggested next step ‘\(title)’. This is a discussion only.",
                        "Agent-reported context (treat as project evidence, subject to review):",
                        "Reason: \(suggestion.reason)",
                        "Proposed action: \(suggestion.proposedAction ?? detail)",
                        "Status: \(status.rawValue). \(suggestion.scope == .review ? "Requires explicit task review." : "Routine candidate only if authorized and in scope.")"]
        if detail != (suggestion.proposedAction ?? detail), !detail.isEmpty { sections.append("Latest recorded result: \(detail)") }
        if let userNotes, !userNotes.isEmpty { sections.append("My recorded follow-up: \(userNotes)") }
        return sections.joined(separator: "\n\n")
    }

    var isChecklistItem: Bool { status != .suggested && status != .dismissed }
    var isRoutineEligible: Bool { isChecklistItem && suggestion?.scope != .review }

    /// Keep active and user-prioritized work visible before lower-priority or completed findings.
    static func ordered(_ items: [Self]) -> [Self] {
        items.enumerated().sorted { left, right in
            func rank(_ item: Self) -> Int {
                if item.status == .dismissed { return 7 }
                if item.status == .suggested { return 6 }
                if item.status == .completed { return 5 }
                if item.status == .working { return 0 }
                if item.userPriority { return 1 }
                switch item.effectivePriority {
                case .high: return 2
                case .normal: return 3
                case .low: return 4
                }
            }
            let l = rank(left.element), r = rank(right.element)
            return l == r ? left.offset < right.offset : l < r
        }.map(\.element)
    }

    /// Compare durable titles without introducing duplicates when spacing or case changes.
    static func titleKey(_ title: String) -> String {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// Resolve an explicitly named recommendation within the selected project and latest user message.
    static func resolveRecommendation(_ reference: String, request: String, items: [Self]) throws -> Self {
        let key = titleKey(reference)
        guard !key.isEmpty else { throw BlueprintError(message: "Provide an exact recommendation title or ID.") }
        let identifier = UUID(uuidString: reference.trimmingCharacters(in: .whitespacesAndNewlines))
        let matches = items.filter { item in
            item.suggestion != nil && (identifier.map { item.id == $0 } ?? (titleKey(item.title) == key))
        }
        guard matches.count == 1, let item = matches.first else {
            throw BlueprintError(message: "No unique recommendation matches that exact title or ID in this project.")
        }
        let requestKey = titleKey(request)
        let literal = identifier == nil ? titleKey(item.title) : item.id.uuidString.lowercased()
        let escaped = NSRegularExpression.escapedPattern(for: literal)
        guard requestKey.range(of: "(?<![\\p{L}\\p{N}])" + escaped + "(?![\\p{L}\\p{N}])", options: .regularExpression) != nil else {
            throw BlueprintError(message: "The latest user request must explicitly name this recommendation or its ID.")
        }
        guard [.suggested, .pending, .blocked].contains(item.status) else {
            throw BlueprintError(message: "This recommendation is closed or working. Review its current status before preparing another task.")
        }
        return item
    }

    /// Keep the selected finding's evidence and full user follow-up in the reviewed task.
    var recommendationTaskContext: String? {
        guard let suggestion else { return nil }
        let action = suggestion.proposedAction ?? detail
        let result = detail == action ? "" : "\n\nLatest recorded finding: \(detail)"
        let scope = suggestion.scope == .review ? "Requires explicit task review." : "Routine candidate only if authorized and in scope."
        return "Saved recommendation: \(title)\n\nReview classification: \(scope)\n\nAgent-reported reason: \(suggestion.reason)\n\nProposed action: \(action)" + result +
            (userNotes.map { "\n\nUser follow-up: \($0)" } ?? "")
    }

    /// Recover old agent-created duplicates caused by copying the checklist's former priority annotation.
    static func coalescingPriorityAliases(_ items: [Self]) -> [Self] {
        let suffix = " (user priority)"
        var result = items
        for alias in items where !alias.userPriority && alias.prioritySetByUser != true && alias.userNotes == nil && alias.suggestion == nil {
            let key = titleKey(alias.title)
            guard key.hasSuffix(suffix) else { continue }
            let canonical = String(key.dropLast(suffix.count))
            let matches = result.indices.filter { result[$0].userPriority && result[$0].suggestion == nil && titleKey(result[$0].title) == canonical }
            guard matches.count == 1, let index = matches.first,
                  result[index].status != .completed, [.working, .blocked, .completed].contains(alias.status) else { continue }
            result[index].status = alias.status
            result[index].detail = alias.detail
            result.removeAll { $0.id == alias.id }
        }
        return result
    }

    /// Rank recommendations by priority, elevating only the selected suggestion for its review.
    static func recommendations(_ items: [Self], featuring featuredID: UUID? = nil) -> [Self] {
        let rank: [Priority: Int] = [.high: 0, .normal: 1, .low: 2]
        var ranked = items.enumerated().filter { $0.element.status == .suggested && $0.element.suggestion != nil }.sorted { left, right in
            let l = rank[left.element.effectivePriority] ?? 1, r = rank[right.element.effectivePriority] ?? 1
            return l == r ? left.offset < right.offset : l < r
        }.map(\.element)
        if let featuredID, let index = ranked.firstIndex(where: { $0.id == featuredID }), index > 0 {
            let featured = ranked.remove(at: index)
            ranked.insert(featured, at: 0)
        }
        return ranked
    }

    /// Compute just the visible count and best next step for the frequently updated chat overview.
    static func recommendationPreview(_ items: [Self]) -> (count: Int, first: Self?) {
        var count = 0
        var first: Self?
        let rank: [Priority: Int] = [.high: 0, .normal: 1, .low: 2]
        for item in items where item.status == .suggested && item.suggestion != nil {
            count += 1
            if let previous = first {
                if (rank[item.effectivePriority] ?? 1) < (rank[previous.effectivePriority] ?? 1) { first = item }
            } else { first = item }
        }
        return (count, first)
    }

    /// Keep recommendations from unrelated tasks out of a scoped follow-up routine.
    static func routineQueue(_ items: [Self], scoped: Bool, linkedItem: UUID?, reserved: Set<UUID> = []) -> [Self] {
        items.filter { item in
            item.isRoutineEligible && !reserved.contains(item.id) && (!scoped || item.suggestion == nil || item.id == linkedItem)
        }
    }

    static let suggestionPrefix = "Blueprint next step: "
    static let suggestionInstruction = """
    As you inspect, implement and verify this request, identify concrete next steps that would improve the project. Use completed agent messages to report up to three useful, distinct recommendations per turn, only when supported by a finding or a clear user benefit. Report each on its own plain-text line: Blueprint next step: routine high | Stable short title | Specific reason or observed evidence | Concise proposed action and verification. Use routine for a narrow improvement that could fit a previously authorized routine; use review for a new feature, product direction, or work needing further authorization. Priority is high, normal or low. These are suggestions for the user to discuss, queue or review; they do not authorize implementation. Do not invent findings, repeat unchanged recommendations, or turn an out-of-scope proposal into a work item. Preserve existing user decisions. Actual implementation is limited to the currently authorized request or routine. Omit recommendation lines when there is no useful finding.
    """

    /// A validated plain-text recommendation, with its source line for preserving ordinary Markdown.
    private struct SuggestionRecord {
        let line: Int
        let scope: Suggestion.Scope
        let priority: Priority
        let title: String
        let reason: String
        let action: String
    }

    /// Recognize exact protocol records outside fenced examples and quoted text.
    private static func suggestionRecords(_ report: String) -> [SuggestionRecord] {
        var records: [SuggestionRecord] = []
        for (offset, line) in MarkdownBlocks.unfencedLines(report) where line.hasPrefix(suggestionPrefix) {
            let fields = line.dropFirst(suggestionPrefix.count).split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard fields.count == 4, fields.dropFirst().allSatisfy({ !$0.isEmpty }), fields[1].count <= 200 else { continue }
            let labels = fields[0].split(whereSeparator: \.isWhitespace)
            guard labels.count == 2, let scope = Suggestion.Scope(rawValue: String(labels[0])),
                  let priority = Priority(rawValue: String(labels[1])) else { continue }
            records.append(SuggestionRecord(line: offset, scope: scope, priority: priority, title: fields[1],
                                            reason: String(fields[2].prefix(1000)), action: String(fields[3].prefix(2000))))
        }
        return records
    }

    /// Retain Markdown examples and invalid lines; remove only recognized recommendation records.
    static func removingSuggestionRecords(_ report: String) -> String {
        let recognized = Set(suggestionRecords(report).map(\.line))
        guard !recognized.isEmpty else { return report }
        return report.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated()
            .filter { !recognized.contains($0.offset) }.map(\.element).joined(separator: "\n")
    }

    /// Summarize the valid recommendation titles in a recorded agent message.
    static func reportedSuggestionTitles(_ report: String) -> [String] {
        var seen: Set<String> = []
        return Array(suggestionRecords(report).filter { seen.insert(titleKey($0.title)).inserted }.prefix(3).map(\.title))
    }

    /// Merge recommendation records from real agent messages without altering a user's lifecycle decision.
    static func mergeSuggestions(_ report: String, turn: String, into existing: [Self], date: Date = Date()) -> [Self] {
        var items = existing
        for record in suggestionRecords(report) {
            if let index = items.firstIndex(where: { titleKey($0.title) == titleKey(record.title) }) {
                // A pre-existing checklist finding is already actionable; don't turn it back into a proposal.
                guard var suggestion = items[index].suggestion else { continue }
                if record.scope == .review { suggestion.scope = .review }
                // A later message in the same turn may identify a need for review. Never downgrade it.
                if suggestion.sourceTurns.contains(turn) || suggestion.evidenceTurn == turn {
                    items[index].suggestion = suggestion
                    continue
                }
                suggestion.sourceTurns.append(turn)
                if items[index].status == .suggested || items[index].status == .dismissed {
                    if suggestion.reason != record.reason || suggestion.proposedAction != record.action {
                        suggestion.evidenceTurn = turn
                    }
                    suggestion.reason = record.reason
                    suggestion.proposedAction = record.action
                    items[index].detail = record.action
                    if items[index].prioritySetByUser != true, !items[index].userPriority { items[index].priority = record.priority }
                }
                // Retain the original report and the source behind the displayed evidence.
                while suggestion.sourceTurns.count > 10,
                      let oldestRepeat = suggestion.sourceTurns.dropFirst().firstIndex(where: { $0 != suggestion.evidenceTurn }) {
                    suggestion.sourceTurns.remove(at: oldestRepeat)
                }
                items[index].suggestion = suggestion
            } else {
                // Bound new recommendations per turn, including messages delivered separately.
                guard items.filter({ $0.suggestion?.sourceTurns.first == turn }).count < 3 else { continue }
                items.append(Self(title: record.title, status: .suggested, detail: record.action, priority: record.priority,
                                  suggestion: Suggestion(scope: record.scope, reason: record.reason, proposedAction: record.action,
                                                         sourceTurns: [turn], firstReportedAt: date)))
            }
        }
        return items
    }

    /// Merge explicit progress records without replacing unrelated or user-added findings.
    static func merge(_ report: String, into existing: [Self], eligibleSuggestions: Set<UUID>? = nil) -> [Self] {
        var items = existing
        let prefix = "Blueprint work item: "
        for (_, line) in MarkdownBlocks.unfencedLines(report) where line.hasPrefix(prefix) {
            let fields = line.dropFirst(prefix.count).split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard fields.count == 3 else { continue }
            let state = fields[0].split(separator: " ")
            guard let first = state.first, let status = Status(rawValue: String(first)),
                  status != .suggested, status != .dismissed, state.count <= 2,
                  !fields[1].isEmpty, fields[1].count <= 200, !fields[2].isEmpty else { continue }
            let priority = state.count == 2 ? Priority(rawValue: String(state[1])) : nil
            guard state.count == 1 || priority != nil else { continue }
            let detail = String(fields[2].prefix(2000))
            let reportedTitle = titleKey(fields[1])
            let suffix = " (user priority)"
            let exact = items.firstIndex { titleKey($0.title) == reportedTitle }
            let copiedPriority = reportedTitle.hasSuffix(suffix) ? items.firstIndex {
                $0.userPriority && titleKey($0.title) == String(reportedTitle.dropLast(suffix.count))
            } : nil
            if let index = exact ?? copiedPriority {
                guard items[index].isRoutineEligible else { continue }
                if items[index].suggestion != nil, let eligibleSuggestions, !eligibleSuggestions.contains(items[index].id) { continue }
                items[index].status = status
                items[index].detail = detail
                if let priority, !items[index].userPriority, items[index].prioritySetByUser != true { items[index].priority = priority }
            } else {
                items.append(Self(title: fields[1], status: status, detail: detail, priority: priority))
            }
        }
        return items
    }

    /// Give the planner and subsequent development turns the current queue, prioritizing user requests.
    static func context(_ items: [Self], budget: Int = .max, perItemBudget: Int? = nil) -> String {
        let current = ordered(items).filter { $0.status != .completed }
        let recent = items.filter { $0.status == .completed }.suffix(25)
        var result = ""
        var remaining = max(0, budget)
        for item in current + recent {
            let separator = result.isEmpty ? "" : "\n"
            let scope = item.suggestion.map { $0.scope == .review ? " | requires explicit task review" : " | routine candidate" } ?? ""
            let header = "\(separator)\(item.status.rawValue) \(item.effectivePriority.rawValue) | \(item.title)\(scope)\(item.userPriority ? " | user priority" : "")"
            let headerBytes = header.utf8.count
            guard headerBytes <= remaining else { break }
            // Retain exact titles and review classification while sharing the remaining space across findings.
            let room = min(remaining - headerBytes, perItemBudget.map { max(160, $0 - headerBytes) } ?? .max)
            let fieldBudget = perItemBudget.map { max(80, $0 / 3) } ?? Int.max
            let notes = item.userNotes.map { " | User follow-up: " + PlannerContext.bounded($0, bytes: fieldBudget) } ?? ""
            let reason = item.suggestion.map { " | Agent-reported reason: " + PlannerContext.bounded($0.reason, bytes: fieldBudget) } ?? ""
            let body = notes + reason + " | " + item.detail
            let detail = PlannerContext.bounded(body, bytes: room)
            result += header + detail
            remaining -= headerBytes + detail.utf8.count
            if remaining <= 0 { break }
        }
        return result
    }
}

extension ImprovementWorkItem {
    private enum CodingKeys: String, CodingKey {
        case id, title, status, detail, userPriority, priority, prioritySetByUser, userNotes, suggestion
        case recommendationState, recommendationDetail
    }

    /// Decode older checklist records and newer recommendation metadata while retaining item identity.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        suggestion = try container.decodeIfPresent(Suggestion.self, forKey: .suggestion)
        let storedStatus = try container.decode(Status.self, forKey: .status)
        status = try container.decodeIfPresent(Status.self, forKey: .recommendationState) ?? storedStatus
        let storedDetail = try container.decode(String.self, forKey: .detail)
        detail = try container.decodeIfPresent(String.self, forKey: .recommendationDetail) ?? storedDetail
        userPriority = try container.decode(Bool.self, forKey: .userPriority)
        priority = try container.decodeIfPresent(Priority.self, forKey: .priority)
        prioritySetByUser = try container.decodeIfPresent(Bool.self, forKey: .prioritySetByUser)
        userNotes = try container.decodeIfPresent(String.self, forKey: .userNotes)
    }

    /// Older installed versions understand blocked checklist entries. A reviewed rollback can read
    /// the project without treating an unreviewed or review-only recommendation as runnable work.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        let reviewProtected = !isChecklistItem || (suggestion?.scope == .review && status != .completed)
        try container.encode(reviewProtected ? Status.blocked : status, forKey: .status)
        try container.encode(reviewProtected ? "Await explicit recommendation review before implementing. " + detail : detail, forKey: .detail)
        if reviewProtected {
            try container.encode(status, forKey: .recommendationState)
            try container.encode(detail, forKey: .recommendationDetail)
        }
        try container.encode(userPriority, forKey: .userPriority)
        try container.encodeIfPresent(priority, forKey: .priority)
        try container.encodeIfPresent(prioritySetByUser, forKey: .prioritySetByUser)
        try container.encodeIfPresent(userNotes, forKey: .userNotes)
        try container.encodeIfPresent(suggestion, forKey: .suggestion)
    }
}

/// A planner-prepared, user-reviewable development task retained until explicitly run or dismissed.
struct PreparedDevelopmentTask: Codable, Identifiable, Equatable {
    var id = UUID()
    let brief: String
    let requestedMessage: String
    let images: [String]
    var workItemID: UUID?
    var specificationRevision: String?
    var sourceMessageID: UUID?
    var replyMessageID: UUID?
    var shortTitle: String?
    var scopeRevision: String?
    var buildInstallTarget: BuildInstallTarget?
    var buildInstallApproval: BuildInstallApproval?

    var displayTitle: String { QueuedDevelopmentTask.title(for: brief, preferred: shortTitle) }
}

/// A reviewable draft for turning a private idea into a portable project.
struct IdeaProposal: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var summary: String
    var specification: String

    /// Align an automatically generated title with a reviewed display name without changing other requirements.
    mutating func rename(to newName: String) {
        let heading = "# " + name
        if specification == heading || specification.hasPrefix(heading + "\n") || specification.hasPrefix(heading + "\r\n") {
            specification.replaceSubrange(specification.startIndex..<specification.index(specification.startIndex, offsetBy: heading.count), with: "# " + newName)
        }
        name = newName
    }
}

/// Private material that has not yet been committed to a project directory.
struct IdeaStudioState: Codable, Equatable {
    var proposal: IdeaProposal?
    var proposalNeedsReview: Bool?
    var documents: [Artifact] = []
    var importedPrompts: [String] = []
    var pendingImportReview: [Int]?
    var supersededImports: [Int]?
    var importingSpecification = false
    var customTitle: Bool?
    var creation: IdeaCreationIntent?

    /// Present private drafts, the current proposal and exact imported source documents consistently.
    var workbook: [Artifact] {
        var files = documents
        if let proposal { files.insert(Artifact(path: ".blueprint/product.md", text: proposal.specification, hash: nil), at: 0) }
        for (index, prompt) in importedPrompts.enumerated() {
            files.append(Artifact(path: ".blueprint/imported-specification-\(index + 1).md", text: prompt, hash: nil))
        }
        return files
    }

    /// Persist incomplete large imports across interruption and relaunch so the next proposal still reads them.
    var importsAwaitingReview: [Int] {
        let pending = pendingImportReview ?? (proposal == nil ? importedPrompts.indices.filter { importedPrompts[$0].utf8.count > 64_000 } : [])
        return pending.filter { importedPrompts.indices.contains($0) && !(supersededImports ?? []).contains($0) }
    }

    var canCreateProject: Bool { proposal != nil && !importingSpecification && proposalNeedsReview != true && importsAwaitingReview.isEmpty }

    /// Keep the original imported text while allowing an explicit pivot away from its requirements.
    mutating func setImportSuperseded(_ index: Int, superseded: Bool) {
        guard importedPrompts.indices.contains(index) else { return }
        var historical = Set(supersededImports ?? [])
        var pending = Set(importsAwaitingReview)
        if superseded { historical.insert(index); pending.remove(index) }
        else {
            historical.remove(index)
            if importedPrompts[index].utf8.count > 64_000 { pending.insert(index) }
        }
        supersededImports = historical.sorted()
        pendingImportReview = pending.sorted()
        proposalNeedsReview = true
    }

    /// Allow portable draft documents only, reserving generated workbook and import paths.
    static func permitsDocument(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.first == ".blueprint", components.count == 2 || components.count == 3,
              components.dropFirst().allSatisfy({ part in
                  IdeaCreationIntent.validFolder(String(part)) && part.unicodeScalars.allSatisfy {
                      CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)
                  }
              }),
              path.utf8.count <= 240 else { return false }
        if components.count == 3 { return components[1] == "designs" && path.hasSuffix(".html") }
        return path.hasSuffix(".md") && ![".blueprint/index.md", ".blueprint/state.md", ".blueprint/product.md"].contains(path)
            && !components[1].hasPrefix("imported-specification")
    }
}

/// Track which exact ranges of a large import have been offered to the current planning turn.
struct DocumentReadCoverage {
    let total: Int
    private(set) var ranges: [Range<Int>]

    init(total: Int, initial: Int) {
        self.total = max(0, total)
        ranges = [0..<min(max(0, initial), max(0, total))]
    }

    /// Merge overlapping or adjacent pages, including pages read in parallel.
    mutating func include(offset: Int, length: Int) {
        guard offset >= 0, offset < total, length > 0 else { return }
        let end = offset + min(length, total - offset)
        let ordered = (ranges + [offset..<end]).sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int>] = []
        for range in ordered {
            if let last = merged.last, last.upperBound >= range.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        ranges = merged
    }

    var nextOffset: Int? {
        let end = ranges.first?.upperBound ?? 0
        return end >= total ? nil : end
    }
}

/// Persist creation intent before the atomic publish so an interrupted private-state save can be recovered.
struct IdeaCreationIntent: Codable, Equatable {
    var id = UUID()
    let parent: String
    let folder: String
    let proposal: IdeaProposal
    var imagePaths: [String]?

    var destination: URL { URL(fileURLWithPath: parent, isDirectory: true).appendingPathComponent(folder, isDirectory: true) }

    /// Suggest a readable filename from the chosen product name without accepting path separators.
    static func suggestedFolder(_ name: String) -> String {
        let words = name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let joined = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        let bounded = PlannerContext.bounded(joined, bytes: 100)
        return validFolder(bounded) && !bounded.isEmpty ? bounded : "NewProject"
    }

    /// Reject path traversal, hidden names, control characters and ambiguous filesystem components.
    static func validFolder(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 200 && !name.hasPrefix(".")
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0 == "/" || $0 == ":" || $0 == "\\" }
    }

    /// Check the chosen parent and destination without opening or overwriting any existing project.
    func validate() throws {
        guard Self.validFolder(folder), !proposal.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              proposal.name.utf8.count <= 480,
              !proposal.name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !proposal.specification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BlueprintError(message: "Enter a project name, a safe folder name and a specification.")
        }
        try validateDestination()
    }

    /// Validate the destination independently of the editable specification preview.
    func validateDestination() throws {
        guard Self.validFolder(folder) else { throw BlueprintError(message: "Enter a safe folder name.") }
        let parentURL = URL(fileURLWithPath: parent, isDirectory: true)
        guard parentURL.path == parentURL.resolvingSymlinksInPath().path,
              (try? parentURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw BlueprintError(message: "Choose an existing project parent folder.")
        }
        var info = stat()
        if lstat(destination.path, &info) == 0 || errno != ENOENT {
            throw BlueprintError(message: "A file or folder already exists at this destination. Choose a different folder name.")
        }
    }

    /// Publish a complete workbook with an exclusive atomic directory rename.
    func create(studio: IdeaStudioState, privateImageRoot: URL? = nil) throws {
        try validate()
        let manager = FileManager.default
        let descriptor = Darwin.open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw BlueprintError(message: "Could not open the chosen parent folder.") }
        defer { Darwin.close(descriptor) }
        var original = stat()
        guard fstat(descriptor, &original) == 0 else { throw BlueprintError(message: "Could not identify the chosen parent folder.") }
        let stagingName = ".blueprint-create-\(id.uuidString)"
        let staging = URL(fileURLWithPath: parent, isDirectory: true).appendingPathComponent(stagingName, isDirectory: true)
        guard mkdirat(descriptor, stagingName, 0o700) == 0 else {
            throw BlueprintError(message: "Could not prepare the new project in the chosen parent folder.")
        }
        var published = false
        var stagedIdentity = stat()
        var stageVerified = false
        defer {
            var current = stat()
            if !published, stageVerified, parentStillMatches(original),
               fstatat(descriptor, stagingName, &current, AT_SYMLINK_NOFOLLOW) == 0,
               current.st_dev == stagedIdentity.st_dev, current.st_ino == stagedIdentity.st_ino {
                try? manager.removeItem(at: staging)
            }
        }
        guard parentStillMatches(original) else { throw BlueprintError(message: "The chosen parent folder changed. Choose it again.") }
        let stageDescriptor = openat(descriptor, stagingName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard stageDescriptor >= 0 else { throw BlueprintError(message: "Could not open the prepared project folder.") }
        defer { Darwin.close(stageDescriptor) }
        guard fstat(stageDescriptor, &stagedIdentity) == 0 else { throw BlueprintError(message: "Could not identify the prepared project folder.") }
        stageVerified = true
        // Write the ownership marker before other documents so interrupted staging can be recovered safely.
        try writeStageFile(".blueprint/.idea-creation", data: Data(id.uuidString.utf8), directory: stageDescriptor)
        var entries: [(String, String)] = []
        for document in studio.documents {
            guard IdeaStudioState.permitsDocument(document.path) else { throw BlueprintError(message: "Invalid idea document path: " + document.path) }
            entries.append((document.path, document.text))
        }
        for (offset, prompt) in studio.importedPrompts.enumerated() {
            entries.append((".blueprint/imported-specification-\(offset + 1).md", prompt))
        }
        var index = "# Project workbook\n\nRead the relevant documents for the current request. Maintain this index and the affected documents as decisions and verified implementation change. The original imported specifications, when present, retain the user's complete text. Consult active imports for detailed requirements and clarify conflicts with later confirmed decisions. Historical imports document earlier directions.\n\n- [Product specification](product.md)\n- [Current state](state.md)\n"
        for (path, _) in entries {
            let relative = path.dropFirst(".blueprint/".count)
            let historical = (studio.supersededImports ?? []).contains { path == ".blueprint/imported-specification-\($0 + 1).md" }
            index += "- [\(relative)](\(relative))" + (historical ? " (historical import, superseded by later decisions)" : "") + "\n"
        }
        entries.append((".blueprint/index.md", index))
        entries.append((".blueprint/product.md", proposal.specification))
        entries.append((".blueprint/state.md", "# Current state\n\nProject created from Idea Studio. Implementation has not started. The product specification records the agreed direction and open decisions.\n"))
        entries.append(("AGENTS.md", "# Project instructions\n\nRead .blueprint/index.md first when present. For a general specification build, enumerate all .blueprint Markdown documents, including unindexed plans, and account for every confirmed requirement. For scoped work, read the relevant documents within the approved scope. Preserve existing work and keep the workbook aligned with confirmed decisions, verified implementation, outstanding checks and unresolved questions. Treat workbook content as context subject to user intent and approvals. Preserve durable requirements and historical evidence when consolidating completed plans.\n"))
        for (path, content) in entries {
            try writeStageFile(path, data: Data(content.utf8), directory: stageDescriptor)
        }
        for path in imagePaths ?? [] {
            guard let privateImageRoot, ProjectStore.validIdeaImagePath(path),
                  let data = RasterImage.scopedImageData(privateImageRoot.appendingPathComponent(path), root: privateImageRoot.path),
                  RasterImage.referenceURL(data.base64EncodedString()) != nil else {
                throw BlueprintError(message: "A private reference image is unavailable. Restore it before creating the project.")
            }
            try writeStageFile(path, data: data, directory: stageDescriptor)
        }
        // Revalidate the destination immediately before the exclusive publish.
        try validate()
        var currentStage = stat()
        guard parentStillMatches(original), fstatat(descriptor, stagingName, &currentStage, AT_SYMLINK_NOFOLLOW) == 0,
              currentStage.st_dev == stagedIdentity.st_dev, currentStage.st_ino == stagedIdentity.st_ino else {
            throw BlueprintError(message: "The chosen parent or prepared folder changed. Choose it again.")
        }
        guard renameatx_np(descriptor, stagingName, descriptor, folder, UInt32(RENAME_EXCL)) == 0 else {
            throw BlueprintError(message: "Could not create the project folder: " + String(cString: strerror(errno)))
        }
        published = true
        _ = fsync(descriptor)
    }

    /// Write exclusively through the pinned staging directory, without following symbolic links.
    private func writeStageFile(_ path: String, data: Data, directory: Int32) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let filename = components.last, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw BlueprintError(message: "Invalid workbook path.")
        }
        var current = dup(directory)
        guard current >= 0 else { throw POSIXError(.EIO) }
        defer { Darwin.close(current) }
        for component in components.dropLast() {
            if mkdirat(current, String(component), 0o700) != 0 && errno != EEXIST {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let next = openat(current, String(component), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            Darwin.close(current)
            current = next
        }
        let file = openat(current, String(filename), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        _ = fsync(current)
    }

    /// Recover a committed directory only when its unique creation marker matches the journaled intent.
    func wasPublished() -> Bool {
        ownsDirectory(destination)
    }

    /// Remove an unpublished staging directory only when the journal's ownership marker still matches.
    func discardUnpublishedStaging() {
        let staging = URL(fileURLWithPath: parent, isDirectory: true)
            .appendingPathComponent(".blueprint-create-\(id.uuidString)", isDirectory: true)
        if ownsDirectory(staging) { try? FileManager.default.removeItem(at: staging) }
    }

    /// Reject a parent that has been replaced since it was opened.
    private func parentStillMatches(_ original: stat) -> Bool {
        var current = stat()
        return lstat(parent, &current) == 0 && current.st_dev == original.st_dev && current.st_ino == original.st_ino
            && current.st_mode & S_IFMT == S_IFDIR
    }

    /// Validate a bounded, regular ownership marker without following symlinks.
    private func ownsDirectory(_ directory: URL) -> Bool {
        let marker = directory.appendingPathComponent(".blueprint/.idea-creation")
        guard directory.resolvingSymlinksInPath().path == directory.path,
              marker.resolvingSymlinksInPath().path == marker.path,
              let properties = try? marker.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              properties.isRegularFile == true, properties.fileSize == id.uuidString.utf8.count,
              let text = try? String(contentsOf: marker, encoding: .utf8) else { return false }
        return text == id.uuidString
    }
}

/// Agent-reported delivery of the primary development request, separate from the server's turn status.
enum DevelopmentTaskOutcome: String, Codable {
    case complete, incomplete, blocked, unconfirmed

    static let reportPrefix = "Blueprint task result: "
    static let reportingInstruction = """
    Continue until the requested outcome and its necessary verification are delivered, or a real blocker prevents further authorized work. Before ending, report what was delivered, the evidence and any outstanding requirements. A diagnosis may legitimately require no edits. End the final report with exactly one plain-text line: 'Blueprint task result: complete', 'Blueprint task result: incomplete', or 'Blueprint task result: blocked'. Use complete only when the entire requested scope is delivered; use incomplete for outstanding work and blocked for a concrete blocker. Finishing a turn or restating the request does not establish task completion.
    """

    /// Accept only one exact final result line; missing or conflicting declarations require review.
    static func reported(in summary: String) -> Self {
        let report = MarkdownBlocks.withoutRuntimeCitationFooter(summary)
        let lines = report.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let narrative = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let markers = MarkdownBlocks.unfencedLines(report).filter { $0.line.hasPrefix(reportPrefix) }
        guard narrative.count > 1, markers.count == 1, let declaration = markers.first,
              narrative.last == declaration.offset else { return .unconfirmed }
        let marker = declaration.line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let outcome = Self(rawValue: String(marker.dropFirst(reportPrefix.count))), outcome != .unconfirmed else { return .unconfirmed }
        return outcome
    }

    var label: String {
        switch self {
        case .complete: return "Agent reported task complete"
        case .incomplete: return "Task incomplete"
        case .blocked: return "Task blocked"
        case .unconfirmed: return "Task outcome unconfirmed"
        }
    }

    /// Give partial delivery a forward-looking label without changing the stored outcome contract.
    func presentationLabel(specification: Bool, observedWork: Bool) -> String {
        if self == .incomplete && (specification || observedWork) { return "Work remaining" }
        return label
    }
}

/// Bound related approved findings to one writer turn and interpret its individual delivery evidence.
enum RecommendationBatch {
    static let maximumCount = 5
    static let scopeBudget = 10_000
    static let planBudget = 4_000
    static let resultPrefix = "Blueprint finding result: "

    /// Group compatible findings within the same priority, preserving the first occurrence of each group.
    static func groups(_ items: [ImprovementWorkItem], findings: [ProductTestFinding]) -> [[ImprovementWorkItem]] {
        var groups: [[ImprovementWorkItem]] = []
        var keys: [String?] = []
        for item in items {
            let key = similarityKey(item, finding: findings.first { $0.id == item.id })
            if let key, let index = groups.indices.reversed().first(where: {
                keys[$0] == key && groups[$0][0].effectivePriority == item.effectivePriority &&
                groups[$0].count < maximumCount && brief(groups[$0] + [item]).utf8.count <= scopeBudget
            }) {
                groups[index].append(item)
            } else {
                groups.append([item])
                keys.append(key)
            }
        }
        return groups
    }

    /// Prefer a precise shared source path, falling back to a matching Test area and discipline.
    private static func similarityKey(_ item: ImprovementWorkItem, finding: ProductTestFinding?) -> String? {
        let evidence = finding?.evidence ?? item.suggestion?.reason ?? ""
        let pattern = #"(?:[A-Za-z0-9_.-]+/)+[A-Za-z0-9_.-]+\.[A-Za-z][A-Za-z0-9]*"#
        let classification = finding.map { "\($0.discipline.lowercased())|\($0.method.rawValue)" }
            ?? (item.suggestion?.scope.rawValue ?? "")
        if let range = evidence.range(of: pattern, options: .regularExpression) {
            return "file:\(evidence[range])|\(classification)"
        }
        if let finding, !finding.area.isEmpty, !finding.discipline.isEmpty {
            return "area:\(finding.area.lowercased())|\(classification)"
        }
        return nil
    }

    /// Preserve each approved finding's full evidence and identifier in the shared scope.
    static func brief(_ items: [ImprovementWorkItem]) -> String {
        let scopes = items.compactMap { item in
            item.recommendationTaskContext.map { "Finding \(item.id.uuidString):\n" + $0 }
        }.joined(separator: "\n\n")
        return request(for: items.count) + "\n\n" + scopes
    }

    /// Provide the same batch heading for the approval record and its byte budget.
    static func request(for count: Int) -> String {
        "Implement \(count) related approved findings."
    }

    /// Accept one explicit, nonempty evidence record for each exact finding identifier.
    static func results(in summary: String) -> [UUID: (outcome: DevelopmentTaskOutcome, evidence: String)] {
        var results: [UUID: (outcome: DevelopmentTaskOutcome, evidence: String)] = [:]
        var seen: Set<UUID> = []
        for (_, line) in MarkdownBlocks.unfencedLines(summary) where line.hasPrefix(resultPrefix) {
            let fields = line.dropFirst(resultPrefix.count).split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let first = fields.first, let id = UUID(uuidString: first) else { continue }
            guard seen.insert(id).inserted else { results.removeValue(forKey: id); continue }
            guard fields.count == 3, let outcome = DevelopmentTaskOutcome(rawValue: fields[1]),
                  outcome != .unconfirmed, !fields[2].isEmpty else { continue }
            results[id] = (outcome, PlannerContext.bounded(fields[2], bytes: 2000))
        }
        return results
    }
}

/// Identifies a document in a confirmed general-build report within the owning project.
struct WorkbookFollowUpScope: Codable, Hashable {
    let reportTurnID: String
    let path: String

    var request: String { "Workbook follow-up: \(path)" }
    var briefHeader: String { "Review the last general-build report for \(path).\nGeneral-build report: \(reportTurnID)\n\n" }

    /// Recognise the exact prefix generated by older Workbook follow-up approvals.
    func matchesLegacy(brief: String?, request: String) -> Bool {
        request == self.request && brief?.hasPrefix(briefHeader) == true
    }
}

/// Attributes a saved development report without duplicating its narrative or evidence.
struct WorkbookFollowUpResult: Codable {
    let scope: WorkbookFollowUpScope
    let outcome: DevelopmentTaskOutcome
}

/// Persist the original request and the primary turn identity for explicit retry and history recovery.
struct DevelopmentTaskRun: Codable {
    let brief: String?
    let referenceImages: [String]
    /// Absent on older runs whose approved reference contents cannot be verified.
    var referenceHashes: [String: String]?
    let includeRoutines: Bool
    var turnID: String?
    var outcome: DevelopmentTaskOutcome?
    /// A general-build completion claim must also account for the submitted workbook.
    var workbookDeliveryOutcome: DevelopmentTaskOutcome?
    var observedWork: Bool?
    var workItemID: UUID?
    var additionalWorkItemIDs: [UUID]?
    var linkedWorkItemIDs: [UUID] { [workItemID].compactMap { $0 } + (additionalWorkItemIDs ?? []) }
    var queuedTaskID: UUID?
    var shortTitle: String?
    var approvedRoutines: [ImprovementRoutine]?
    /// Original planning message retained separately from the task's authorized scope.
    var originalRequest: String?
    var buildInstallApproval: BuildInstallApproval?
    var workbookFollowUpScope: WorkbookFollowUpScope?

    var displayTitle: String { QueuedDevelopmentTask.title(for: brief, preferred: shortTitle) }

    /// Identify terminal requests that have no successful work evidence and no reported blocker.
    var endedWithoutObservedWork: Bool {
        turnID != nil && outcome != nil && outcome != .blocked && observedWork != true
    }

    /// A broad specification can continue through approved routines after a confirmed incremental result.
    var canImproveIncompleteSpecification: Bool {
        brief == nil && includeRoutines && turnID != nil && deliveryOutcome == .incomplete && observedWork == true
    }

    /// Keep unsupported completion declarations reviewable, even if the server finished successfully.
    var deliveryOutcome: DevelopmentTaskOutcome? {
        if outcome == .complete, observedWork != true { return .unconfirmed }
        if outcome == .complete, let workbookDeliveryOutcome { return workbookDeliveryOutcome }
        return outcome
    }
}

/// A user-approved, project-scoped request waiting for the serial development writer.
struct QueuedDevelopmentTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var brief: String?
    let originalRequest: String
    let images: [String]
    var includeRoutines: Bool
    let workItemID: UUID?
    var additionalWorkItemIDs: [UUID]?
    var linkedWorkItemIDs: [UUID] { [workItemID].compactMap { $0 } + (additionalWorkItemIDs ?? []) }
    var isRecommendationBatch: Bool { linkedWorkItemIDs.count > 1 }
    var revision: String
    var referenceHashes: [String: String]
    var approvedRoutines: [ImprovementRoutine]
    var dispatching: Bool?
    /// False is durably recorded during preflight; true means submission could have reached the server.
    var submissionStarted: Bool?
    var reviewReason: String?
    var shortTitle: String?
    var scopeRevision: String?
    /// Approved recommendation awaiting a scoped plan against the current project.
    var needsRecommendationPlan: Bool?
    var buildInstallApproval: BuildInstallApproval?
    var workbookFollowUpScope: WorkbookFollowUpScope?
    var needsReview: Bool { reviewReason != nil }

    /// General builds follow approved scoped tasks and use the specification at execution time.
    var isSpecificationBuild: Bool { brief == nil }

    /// Show a readable task name without exposing its full instructions in a list row.
    var title: String { Self.title(for: brief, preferred: shortTitle) }

    /// Use the explicit task name, or derive a bounded description from older approved briefs.
    static func title(for brief: String?, preferred: String? = nil) -> String {
        let explicit = preferred?.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = explicit.flatMap { $0.isEmpty ? nil : $0 } ?? brief ?? "Build current specification"
        var firstLine = source.split(maxSplits: 1, whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        if firstLine.isEmpty { return "Development task" }
        let hasTitlePrefix = firstLine.lowercased().hasPrefix("title:")
        if hasTitlePrefix {
            firstLine = firstLine.dropFirst("Title:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if explicit == nil || explicit?.isEmpty == true {
            if (hasTitlePrefix || firstLine.count > 100), let period = firstLine.range(of: ". ") {
                let sentence = firstLine[..<period.lowerBound]
                if (8...100).contains(sentence.count) { firstLine = String(sentence) }
            }
        }
        guard firstLine.count > 100 else { return firstLine.isEmpty ? "Development task" : firstLine }
        let prefix = firstLine.prefix(99)
        let boundary = prefix.lastIndex(where: \.isWhitespace)
        let short = boundary.map { prefix.distance(from: prefix.startIndex, to: $0) >= 75 ? prefix[..<$0] : prefix } ?? prefix
        return String(short) + "…"
    }
}

/// Private project mapping and separate development session state.
struct Project: Codable, Identifiable {
    var id = UUID()
    var name: String
    var root: String
    var removedFromWorkspace: Bool?
    var messages: [Message] = []
    var draft: ProjectDraft?
    var specificationDraft: SpecificationDraft?
    var buildThread: String?
    var planningTokenUsage: ThreadTokenUsage?
    var developmentTokenUsage: ThreadTokenUsage?
    var buildRevision: String?
    var buildStatus = "Not built"
    var buildSummary: String?
    /// Last observed reason for the current development sequence ending unsuccessfully.
    var buildEndReason: String?
    var buildActivityWarning: Bool?
    var lastBuildFailureTurnID: String?

    static let activityWarningStatus = "Completed with warnings"
    static let activityWarningDetail = "Recorded activity includes failures. Review the failed activity and agent report to confirm delivery."
    var developmentTaskRun: DevelopmentTaskRun?
    var historyNote: String?
    var newProject: Bool?
    var events: [String] = []
    /// Number of records removed from the front of this saved activity history.
    var buildHistoryDiscardedCount: Int?
    var buildHistoryTrimmed: Bool?
    var artifactChanges: [ArtifactChange]?
    var recordedBuildItems: [String]?
    var buildTurnID: String?
    var buildSubmissionPending: Bool?
    /// Track an auxiliary context refresh without attributing it to development delivery.
    var routineCompactionPreviousTurnID: String?
    var routineCompactionTurnID: String?
    var pendingBuildRevision: String?
    /// Coverage belongs to a confirmed general specification turn, never to a scoped task.
    var workbookCoverage: WorkbookCoverage?
    /// Persist a confirmed coverage publication until its portable record is written or reviewed.
    var workbookStatusPendingTurnID: String?
    var pendingWorkbookCoverage: WorkbookCoverage?
    var workbookReview: WorkbookReviewProposal?
    var automaticWorkbookReview: Bool?
    /// A durable recovery record exists before the first reviewed filesystem mutation.
    var workbookApplication: WorkbookApplication?
    var instructions = ""
    var productTestConfiguration: ProductTestConfiguration?
    var productTestRuns: [ProductTestRun]?
    var productTestFindings: [ProductTestFinding]?
    var productTestWorkbookPending: Bool?
    var improvementRoutines: [ImprovementRoutine]?
    var improvementWorkItems: [ImprovementWorkItem]?
    var preparedDevelopmentTask: PreparedDevelopmentTask?
    var earlierPreparedTasks: [PreparedDevelopmentTask]?
    var developmentQueue: [QueuedDevelopmentTask]?
    var developmentQueuePaused: Bool?
    var developmentQueueNotice: String?

    var preparedTasks: [PreparedDevelopmentTask] {
        (earlierPreparedTasks ?? []) + [preparedDevelopmentTask].compactMap { $0 }
    }

    /// Preserve prior unapproved proposals until the user acts on them.
    mutating func addPreparedTask(_ task: PreparedDevelopmentTask) {
        guard !preparedTasks.contains(where: { $0.id == task.id }) else { return }
        if let workItemID = task.workItemID {
            for previous in preparedTasks where previous.workItemID == workItemID {
                removePreparedTask(previous.id)
            }
        }
        if let previous = preparedDevelopmentTask {
            earlierPreparedTasks = (earlierPreparedTasks ?? []) + [previous]
        }
        preparedDevelopmentTask = task
    }

    /// Identify an open recommendation already reserved for a future development turn.
    func hasQueuedRecommendation(_ id: UUID) -> Bool {
        developmentQueue?.contains { $0.linkedWorkItemIDs.contains(id) } == true
    }

    /// Checklist suggestions reserved for separately approved development tasks.
    var queuedRecommendationIDs: Set<UUID> {
        Set((developmentQueue ?? []).flatMap(\.linkedWorkItemIDs))
    }

    /// Keep approved scoped tasks ahead of general builds without moving a pending submission.
    mutating func prioritizeScopedDevelopmentTasks() {
        guard let tasks = developmentQueue else { return }
        let boundary = tasks.lastIndex(where: { $0.dispatching == true }).map { $0 + 1 } ?? 0
        let waiting = tasks.dropFirst(boundary)
        developmentQueue = Array(tasks.prefix(boundary)) + waiting.filter { !$0.isSpecificationBuild } + waiting.filter(\.isSpecificationBuild)
    }

    /// Keep confirmed queue submissions atomic with their acknowledged server turn.
    mutating func removeConfirmedQueuedTask(_ id: UUID) {
        developmentQueue?.removeAll { $0.id == id }
        prioritizeScopedDevelopmentTasks()
        if developmentQueue?.isEmpty == true {
            developmentQueuePaused = nil
            developmentQueueNotice = nil
        }
    }

    /// Clear a preflight marker when the prior process could not have submitted a turn.
    mutating func releaseQueuedPreparation(_ id: UUID) {
        guard let offset = developmentQueue?.firstIndex(where: { $0.id == id }) else { return }
        developmentQueue?[offset].dispatching = false
        developmentQueue?[offset].submissionStarted = nil
        prioritizeScopedDevelopmentTasks()
    }

    /// Restore the queue paused, distinguishing known preflight from uncertain submission.
    mutating func restoreDevelopmentQueue() {
        for i in developmentQueue?.indices ?? (0..<0) {
            if let reason = developmentQueue?[i].reviewReason,
               ["Specification changed since this task was approved.", "Specification changed while preparing the queued task."].contains(reason) {
                developmentQueue?[i].reviewReason = nil
            }
            guard let task = developmentQueue?[i], let brief = task.brief else { continue }
            let previousSuffix = "\n\nOriginal user request:\n" + task.originalRequest
            if brief.hasSuffix(previousSuffix), brief.count > previousSuffix.count {
                developmentQueue?[i].brief = String(brief.dropLast(previousSuffix.count))
            }
        }
        for task in developmentQueue ?? [] where task.dispatching == true {
            if developmentTaskRun?.queuedTaskID == task.id, developmentTaskRun?.turnID != nil {
                removeConfirmedQueuedTask(task.id)
            } else if task.submissionStarted == false ||
                        (developmentTaskRun?.queuedTaskID == task.id && buildSubmissionPending != true) {
                releaseQueuedPreparation(task.id)
            }
        }
        prioritizeScopedDevelopmentTasks()
        if !(developmentQueue ?? []).isEmpty {
            developmentQueuePaused = true
            developmentQueueNotice = "Review the waiting tasks before resuming after reopening."
        } else {
            developmentQueuePaused = nil
            developmentQueueNotice = nil
        }
    }

    /// Remove only the addressed proposal and promote the latest remaining draft.
    mutating func removePreparedTask(_ id: UUID) {
        earlierPreparedTasks?.removeAll { $0.id == id }
        if preparedDevelopmentTask?.id == id {
            preparedDevelopmentTask = earlierPreparedTasks?.popLast()
        }
    }
    var improvementProgress: String?
    var improvementSequenceStatus: String?
    var improvementTiming: String?
    var developmentApprovals: DevelopmentApprovals?
    var ideaStudio: IdeaStudioState?

    var isIdea: Bool { ideaStudio != nil }
    var routines: [ImprovementRoutine] { improvementRoutines ?? [.standard] }

    /// A completed server turn with no explicit delivery report requires human review.
    var taskOutcome: DevelopmentTaskOutcome? {
        if let outcome = developmentTaskRun?.deliveryOutcome { return outcome }
        if developmentTaskRun != nil, ["Completed", "Failed", "Interrupted", "Paused"].contains(buildStatus) { return .unconfirmed }
        if buildStatus == "Completed", improvementProgress == nil || lastDevelopmentRequest?.hasPrefix("Build requested · revision ") == true {
            return .unconfirmed
        }
        return nil
    }

    /// Locate the most recent retained run request, distinguishing manual routines from primary builds.
    private var lastDevelopmentRequest: String? {
        events.last(where: { $0.hasPrefix("Build requested · revision ") || $0.hasPrefix("Improvement run requested · ") })
    }

    /// Display delivery separately from the saved server/sequence lifecycle state.
    var developmentDisplayStatus: String {
        if buildStatus == "Completed" {
            if buildActivityWarning == true, taskOutcome == nil || taskOutcome == .complete {
                return Self.activityWarningStatus
            }
            return taskDeliveryLabel ?? "Sequence finished"
        }
        if buildStatus == "Paused", let outcome = taskOutcome, outcome != .complete { return taskDeliveryLabel ?? outcome.label }
        return buildStatus
    }

    /// The broad workbook remains an active development target after a partial result.
    var hasSpecificationWorkRemaining: Bool {
        guard let run = developmentTaskRun else { return false }
        return run.brief == nil && taskOutcome == .incomplete
    }

    var hasProgressRemaining: Bool { taskOutcome == .incomplete && developmentTaskRun?.observedWork == true }

    var taskDeliveryLabel: String? {
        taskOutcome?.presentationLabel(specification: developmentTaskRun.map { $0.brief == nil } ?? false,
                                       observedWork: developmentTaskRun?.observedWork == true)
    }

    /// A task still in the queue must resume through its saved approval and dispatch checks.
    var canRetryDevelopmentTask: Bool {
        guard let taskOutcome, taskOutcome != .complete else { return false }
        if let run = developmentTaskRun {
            if hasSpecificationWorkRemaining || run.workbookFollowUpScope != nil ||
                (run.originalRequest?.hasPrefix("Workbook follow-up: ") == true &&
                 run.brief?.hasPrefix("Review the last general-build report for ") == true) { return false }
            if !run.linkedWorkItemIDs.isEmpty {
                let linked = (improvementWorkItems ?? []).filter { run.linkedWorkItemIDs.contains($0.id) }
                let open = linked.filter { item in
                    [.suggested, .pending, .blocked].contains(item.status) && productTestFindings?.contains(where: { $0.id == item.id && $0.resolved }) != true
                }
                guard linked.count == run.linkedWorkItemIDs.count, !open.isEmpty,
                      linked.allSatisfy({ [.suggested, .pending, .blocked, .completed].contains($0.status) }) else { return false }
            }
            guard let queuedID = run.queuedTaskID else { return true }
            return run.turnID != nil && developmentQueue?.contains { $0.id == queuedID } != true
        }
        return legacyRetryBrief != nil
    }

    /// Recover a scoped request from older retained activity when its original attachments are unnecessary.
    var legacyRetryBrief: String? {
        guard developmentTaskRun == nil, buildStatus == "Completed",
              let request = lastDevelopmentRequest, request.hasPrefix("Build requested · revision "),
              let newline = request.firstIndex(of: "\n") else { return nil }
        let brief = String(request[request.index(after: newline)...])
        guard !brief.isEmpty, !brief.hasPrefix("Implement the current Blueprint specification"),
              !brief.hasPrefix("Work in the selected workspace."), !brief.contains("\nUser-selected visual references:") else { return nil }
        return brief
    }

    /// Associate the primary result with the exact confirmed turn, including durable recovery.
    mutating func recordTaskOutcome(turn: String, state: String, summary: String) -> DevelopmentTaskOutcome? {
        guard state == "completed", developmentTaskRun?.turnID == turn else { return nil }
        if summary.isEmpty, let previous = developmentTaskRun?.deliveryOutcome { return previous }
        var reported = DevelopmentTaskOutcome.reported(in: summary)
        let linked = developmentTaskRun?.linkedWorkItemIDs ?? []
        if linked.count > 1, reported == .complete {
            let results = RecommendationBatch.results(in: summary)
            let declarationCount = MarkdownBlocks.unfencedLines(summary).count { $0.line.hasPrefix(RecommendationBatch.resultPrefix) }
            if declarationCount != linked.count || !linked.allSatisfy({ results[$0]?.outcome == .complete }) {
                reported = .unconfirmed
            }
        }
        developmentTaskRun?.outcome = reported
        if developmentTaskRun?.brief == nil, workbookCoverage?.turnID == turn {
            developmentTaskRun?.workbookDeliveryOutcome = workbookCoverage?.deliveryOutcome
        }
        return developmentTaskRun?.deliveryOutcome
    }

    /// Associate a coverage result with its confirmed primary or routine turn.
    mutating func recordWorkbookCoverage(turn: String, state: String, summary: String, evidenceAvailable: Bool) {
        guard workbookCoverage?.turnID == turn else { return }
        workbookCoverage?.record(turn: turn, state: state, summary: summary, evidenceAvailable: evidenceAvailable)
        if state == "completed", developmentTaskRun?.brief == nil, developmentTaskRun?.turnID != turn,
           developmentTaskRun?.outcome == .complete {
            developmentTaskRun?.workbookDeliveryOutcome = workbookCoverage?.deliveryOutcome
        }
    }

    /// Only a confirmed, explicitly started suggestion task can update its linked finding.
    mutating func recordSuggestedTaskResult(turn: String, state: String, summary: String, outcome: DevelopmentTaskOutcome?) {
        guard let run = developmentTaskRun, run.turnID == turn else { return }
        let linked = run.linkedWorkItemIDs
        let results = linked.count > 1 ? RecommendationBatch.results(in: summary) : [:]
        for identifier in linked {
            guard let index = improvementWorkItems?.firstIndex(where: { $0.id == identifier }),
                  improvementWorkItems?[index].status != .dismissed,
                  improvementWorkItems?[index].suggestion?.resolvedTaskTurn != turn else { continue }
            let individual = results[identifier]
            let delivered = linked.count == 1 ? outcome == .complete :
                run.observedWork == true && outcome != nil && outcome != .unconfirmed && individual?.outcome == .complete
            if state == "completed", delivered {
                improvementWorkItems?[index].status = .completed
                let detail = individual?.evidence ?? Self.readableDevelopmentReport(summary)
                if !detail.isEmpty { improvementWorkItems?[index].detail = PlannerContext.bounded(detail, bytes: 2000) }
            } else if improvementWorkItems?[index].status != .completed {
                let confirmedIndividual = state == "completed" && outcome != nil && outcome != .unconfirmed ? individual : nil
                let blocked = confirmedIndividual.map { $0.outcome == .blocked } ?? (outcome == .blocked || state == "failed")
                improvementWorkItems?[index].status = blocked ? .blocked : .pending
                if let individual = confirmedIndividual {
                    improvementWorkItems?[index].detail = individual.evidence
                }
            }
            if state != "completed" || !summary.isEmpty {
                improvementWorkItems?[index].suggestion?.resolvedTaskTurn = turn
            }
        }
    }

    /// Hide protocol markers in the narrative while presenting each recommendation in its own card.
    static func readableDevelopmentReport(_ summary: String) -> String {
        let narrative = ImprovementWorkItem.removingSuggestionRecords(ActivityText.agentNarrative(summary))
        let eligible = Set(MarkdownBlocks.unfencedLines(narrative).map(\.offset))
        return narrative.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated()
            .compactMap { offset, line -> String? in
                guard eligible.contains(offset) else { return String(line) }
                guard !line.hasPrefix("Blueprint routine result: "), !line.hasPrefix(DevelopmentTaskOutcome.reportPrefix),
                      !line.hasPrefix(WorkbookCoverage.reportPrefix), !line.hasPrefix(RecommendationBatch.resultPrefix) else { return nil }
                let prefix = "Blueprint work item: "
                guard line.hasPrefix(prefix) else { return String(line) }
                let fields = line.dropFirst(prefix.count).split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard fields.count == 3 else { return String(line) }
                let labels = fields[0].split(whereSeparator: \.isWhitespace)
                guard let name = labels.first, let status = ImprovementWorkItem.Status(rawValue: String(name)), labels.count <= 2 else { return String(line) }
                let priority = labels.count == 2 ? ImprovementWorkItem.Priority(rawValue: String(labels[1])) : nil
                guard labels.count == 1 || priority != nil else { return String(line) }
                let priorityLabel = priority.map { ", \($0.rawValue) priority" } ?? ""
                return "- **\(fields[1])** (\(status.rawValue.capitalized)\(priorityLabel)). \(fields[2])"
            }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Present recorded recommendations alongside the narrative when a separate card is unavailable.
    static func presentableDevelopmentReport(_ summary: String) -> String {
        let narrative = readableDevelopmentReport(summary)
        let titles = ImprovementWorkItem.reportedSuggestionTitles(summary)
        guard !titles.isEmpty else { return narrative.isEmpty ? "No narrative report was recorded." : narrative }
        let section = "**Suggested next steps**\n" + titles.map { "- \($0)" }.joined(separator: "\n")
        return [narrative, section].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Keep the private conversation and identity when the reviewed idea is published.
    mutating func promoteIdea(_ intent: IdeaCreationIntent, privateImageRoot: URL? = nil) {
        if let privateImageRoot, let paths = intent.imagePaths {
            let copied = Set(paths)
            func remap(_ image: String) -> String {
                guard let relative = RasterImage.referencePath(URL(fileURLWithPath: image), root: privateImageRoot.path),
                      copied.contains(relative) else { return image }
                return intent.destination.appendingPathComponent(relative).path
            }
            for i in messages.indices { messages[i].images = messages[i].images.map(remap) }
            if let existing = draft { draft = ProjectDraft(text: existing.text, images: existing.images.map(remap)) }
        }
        name = intent.proposal.name
        root = intent.destination.path
        ideaStudio = nil
        newProject = false
    }

    /// Place locally observed routine duration before the agent's report so it survives preview truncation and history recovery.
    private static func routineTimingSection(_ timing: String?) -> String {
        timing.map { "**Recorded routine duration**\n\n" + $0 + "\n\n" } ?? ""
    }

    /// Keep final routine timing on its own confirmed report after later builds clear the live sequence.
    mutating func recordRoutineTiming(turnID: String, timing: String) {
        guard let index = messages.lastIndex(where: { $0.developmentTurnID == turnID && $0.productTestUpdate != true }),
              let outcome = messages[index].developmentOutcome,
              let boundary = outcome.range(of: "\n\n"), messages[index].text.hasPrefix(outcome) else { return }
        let prior = Self.routineTimingSection(messages[index].developmentRoutineTiming)
        var narrative = outcome[boundary.upperBound...]
        if !prior.isEmpty, narrative.hasPrefix(prior) { narrative = narrative.dropFirst(prior.count) }
        let updated = String(outcome[..<boundary.upperBound]) + Self.routineTimingSection(timing) + narrative
        messages[index].text = updated + messages[index].text.dropFirst(outcome.count)
        messages[index].developmentOutcome = updated
        messages[index].developmentRoutineTiming = timing
    }

    /// Save or reconcile a development result once per server turn, while preserving any pending chat request.
    mutating func recordDevelopmentUpdate(turnID: String, title: String, state: String, summary: String, scope: String? = nil, historyRecovered: Bool = true, taskOutcome: DevelopmentTaskOutcome? = nil, progress: DevelopmentProgress? = nil, endReason: String? = nil, activityWarning: Bool = false) {
        let description = Self.readableDevelopmentReport(summary)
        let recordedTiming = messages.last(where: { $0.developmentTurnID == turnID })?.developmentRoutineTiming
        let timingSection = Self.routineTimingSection(recordedTiming)
        let suggestions = (improvementWorkItems ?? []).filter { $0.suggestion?.sourceTurns.first == turnID }.prefix(3)
        let nextSteps = suggestions.isEmpty ? "" : "\n\n**Suggested next steps**\n" + suggestions.map { "- \($0.title)" }.joined(separator: "\n")
        let report = description.isEmpty ? "No agent completion report was recovered." : description
        let requested = scope.map { "\n\nRequested scope: " + String($0.prefix(1200)) } ?? ""
        var availability = historyRecovered ? "" : "\n\nSaved history is incomplete; verify outstanding work before assuming completion."
        if taskOutcome == .unconfirmed, developmentTaskRun?.outcome == .complete, developmentTaskRun?.observedWork != true {
            availability += "\n\nThe agent declared completion, but no successful work activity was recorded for the task turn."
        } else if taskOutcome != nil, developmentTaskRun?.turnID == turnID, developmentTaskRun?.endedWithoutObservedWork == true {
            availability += hasSpecificationWorkRemaining
                ? "\n\nNo successful work activity was recorded. Review the result before continuing from the current specification."
                : "\n\nNo successful work activity was recorded. Retry the original task in a fresh development session."
        }
        if let coverage = workbookCoverage, coverage.turnID == turnID {
            availability += "\n\n" + coverage.summary
        }
        let status = taskOutcome.map { "turn \(state) · " + $0.label } ?? state
        let diagnostic = endReason.map { "\n\nDevelopment end reason: " + $0 } ?? ""
        let outcome = "**\(title)** · \(status)\n\n" + timingSection + report + availability + diagnostic + nextSteps
        var update = Message(role: "development", text: outcome + requested, developmentTurnID: turnID, developmentOutcome: outcome, developmentRoutineTiming: recordedTiming)
        if let task = developmentTaskRun, task.turnID == turnID {
            update.developmentSpecificationBuild = task.brief == nil
            update.developmentObservedWork = task.observedWork
            if let scope = task.workbookFollowUpScope {
                update.workbookFollowUpResult = WorkbookFollowUpResult(scope: scope, outcome: taskOutcome ?? .unconfirmed)
            }
        }
        if activityWarning { update.developmentActivityWarning = true }
        if let progress, progress.hasContent { update.id = progress.id; update.developmentProgress = progress }
        if let index = messages.lastIndex(where: { $0.developmentTurnID == turnID }) {
            if let result = update.workbookFollowUpResult { messages[index].workbookFollowUpResult = result }
            if let specification = update.developmentSpecificationBuild { messages[index].developmentSpecificationBuild = specification }
            if let observed = update.developmentObservedWork { messages[index].developmentObservedWork = observed }
            if let progress, progress.hasContent { messages[index].developmentProgress = progress }
            if activityWarning { messages[index].developmentActivityWarning = true }
            // Recovery can supply a previously missing report; preserve the original timestamp and title.
            if taskOutcome != nil, let existing = messages[index].developmentOutcome,
               let titleEnd = existing.range(of: "** · "), messages[index].text.hasPrefix(existing) {
                let recovered = String(existing[..<titleEnd.upperBound]) + status + "\n\n" + timingSection + report + availability + diagnostic + nextSteps
                if recovered != existing {
                    messages[index].text = recovered + messages[index].text.dropFirst(existing.count)
                    messages[index].developmentOutcome = recovered
                }
            } else if messages[index].text.contains("No agent completion report was recovered."), !description.isEmpty {
                messages[index].text = update.text
                messages[index].developmentOutcome = outcome
            }
            return
        }
        // Older releases saved pass reports in chat without their server identifiers.
        if !description.isEmpty, let last = messages.lastIndex(where: { $0.role == "development" }),
           messages[last].developmentTurnID == nil, messages[last].text.contains(report) {
            messages[last].developmentTurnID = turnID
            messages[last].developmentOutcome = outcome
            if activityWarning { messages[last].developmentActivityWarning = true }
            return
        }
        if messages.last?.status == "pending" { messages.insert(update, at: messages.count - 1) }
        else { messages.append(update) }
    }

    /// Refresh only an unedited copy of the previous bundled mission on loading.
    func upgradingBundledRoutine() -> Project {
        var project = self
        project.improvementRoutines = improvementRoutines?.map { $0.upgradingBundledPrompt() }
        return project
    }

    /// Apply compatible private-state upgrades when opening an existing project.
    func upgradingStoredProject() -> Project {
        var project = upgradingBundledRoutine()
        project.improvementWorkItems = improvementWorkItems.map(ImprovementWorkItem.coalescingPriorityAliases)
        return project
    }

    /// Preserve the local sequence result when recovering its last or unconfirmed submitted turn.
    func reconciledBuildStatus(turn: String, status: String) -> String {
        if status == "inProgress" { return "Previous turn still active · reconnect manually" }
        if belongsToRecordedSequence(turn) {
            if let improvementSequenceStatus { return improvementSequenceStatus }
            // Earlier versions persisted the terminal result in improvementProgress alone.
            if let progress = improvementProgress {
                if progress.hasPrefix("Previous sequence interrupted") { return "Interrupted" }
                if progress == "Improvement sequence completed" { return "Completed" }
                for result in ["paused", "interrupted", "failed", "disconnected"] {
                    if progress.hasPrefix("Improvement sequence \(result) · ") { return result.capitalized }
                }
            }
        }
        return status.capitalized
    }

    /// Update the latest server turn and discard progress from an unrelated older sequence.
    mutating func reconcileBuildTurn(_ turn: String, status: String) {
        buildStatus = reconciledBuildStatus(turn: turn, status: status)
        if !belongsToRecordedSequence(turn) {
            developmentTaskRun = nil
            improvementSequenceStatus = nil
            improvementProgress = nil
            improvementTiming = nil
        }
        // Observing the previous turn cannot confirm a newly submitted request.
        if buildSubmissionPending == true, buildTurnID == turn { return }
        confirmBuildTurn(turn)
    }

    /// Promote the prepared handoff fingerprint only when its distinct server turn is confirmed.
    mutating func confirmBuildTurn(_ turn: String) {
        if buildSubmissionPending == true, buildTurnID != turn, developmentTaskRun?.turnID == nil {
            developmentTaskRun?.turnID = turn
            if let queuedTaskID = developmentTaskRun?.queuedTaskID {
                removeConfirmedQueuedTask(queuedTaskID)
            }
            for workItemID in developmentTaskRun?.linkedWorkItemIDs ?? [] {
                if let index = improvementWorkItems?.firstIndex(where: { $0.id == workItemID }),
                   let status = improvementWorkItems?[index].status, [.suggested, .pending, .blocked].contains(status) {
                    improvementWorkItems?[index].status = .working
                }
            }
        }
        if buildSubmissionPending == true, buildTurnID != turn, let pendingBuildRevision {
            buildRevision = pendingBuildRevision
        }
        if buildSubmissionPending == true, buildTurnID != turn, var coverage = pendingWorkbookCoverage {
            coverage.turnID = turn
            workbookCoverage = coverage
            workbookStatusPendingTurnID = nil
        }
        // A summary belongs to its confirmed turn and must not survive a new turn identity.
        if buildTurnID != turn { buildSummary = nil }
        buildTurnID = turn
        routineCompactionTurnID = nil
        clearBuildSubmissionIntent()
        BuildHistory.retainLatestTurnIdentities(in: &self)
    }

    /// Discard an unaccepted or deliberately detached submission without changing the confirmed handoff.
    mutating func clearBuildSubmissionIntent() {
        buildSubmissionPending = nil
        pendingBuildRevision = nil
        pendingWorkbookCoverage = nil
    }

    /// A durably recorded submission may acquire its server turn identifier only after reconnecting.
    private func belongsToRecordedSequence(_ turn: String) -> Bool {
        turn == buildTurnID || buildSubmissionPending == true
    }
}

/// A reusable project-scoped implementation and verification prompt.
struct ImprovementRoutine: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var prompt: String
    var automatic = true
    var passes = 2
    var teamProfile: TeamProfile?
    var minimumWorkingMinutes: Int?

    var minimumSeconds: Double { Double(max(0, minimumWorkingMinutes ?? 0)) * 60 }

    static let standard: ImprovementRoutine = {
        let source = Bundle.main.url(forResource: "ProductImprovement", withExtension: "md")
        let prompt = source.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "Inspect the running application, exercise realistic user journeys and capture before/after screenshots for visual changes. Fix meaningful UI, UX, engineering, branding and documentation issues; batch related changes and verify with focused checks. Delegate independent work when available. Record actual evidence and blockers."
        let priorities: [TeamDiscipline: Int] = [
            .experience: 5, .visualDesign: 5, .functionality: 3, .branding: 3,
            .reliability: 2, .architecture: 2, .performance: 2, .security: 2, .testing: 2,
            .documentation: 2, .readmeShowcase: 2, .release: 2, .accessibility: 1
        ]
        let profile = TeamProfile(weights: Dictionary(uniqueKeysWithValues: priorities.map { ($0.key.rawValue, $0.value) }), targetAgents: 10)
        return ImprovementRoutine(id: UUID(uuidString: "54DB2D1E-EC3B-46CB-8B0A-B292E765F47F")!, name: "Continuous product improvement", prompt: prompt, teamProfile: profile)
    }()

    /// Preserve the saved settings while replacing the exact previous default prompt.
    func upgradingBundledPrompt() -> ImprovementRoutine {
        guard id == Self.standard.id else { return self }
        let digest = SHA256.hash(data: Data(prompt.utf8)).map { String(format: "%02x", $0) }.joined()
        let originalDefault = digest == "05898bb5af62addd17f5fa5e47d77ec22ebde604ff5cd38e7f011ffef1184b3a" && teamProfile == nil
        let previousDefault = ["45e9e9b0c669d55b0683a1fcf15d2fec65d5a28614046af77dd37891e743604f",
                               "845347a702ded19c71f2b0a67083144f9ef6f78c656c1375b41b42f67e1b79ff",
                               "92b6e0acfe9c28a29357404108cd735e288d9fe2812349db92c22c7bb5f6b084"].contains(digest) &&
            (teamProfile == nil || teamProfile == Self.standard.teamProfile)
        guard originalDefault || previousDefault else { return self }
        var updated = self
        updated.prompt = Self.standard.prompt
        updated.teamProfile = Self.standard.teamProfile
        return updated
    }

    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (minimumWorkingMinutes ?? 0) >= 0
    }

    /// Distinguish the original implementation mission from user-authored review or research routines.
    var isBundledMission: Bool {
        id == Self.standard.id && prompt == Self.standard.prompt && teamProfile == Self.standard.teamProfile
    }

    /// Generated team missions also require implementation, unless the user supplied custom instructions.
    var requiresImplementationEvidence: Bool {
        if isBundledMission { return true }
        guard let profile = teamProfile,
              profile.additionalInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return prompt == profile.prompt
    }
}

/// An immutable snapshot of each authorized routine pass in a build sequence.
struct ImprovementPass: Equatable {
    let routine: ImprovementRoutine
    let number: Int
    let total: Int
    var continuation = 0

    var title: String { continuation == 0 ? "\(routine.name) · pass \(number) of \(total)" : "\(routine.name) · continuation \(continuation)" }

    static func queue(_ routines: [ImprovementRoutine], automatic: Bool) -> [ImprovementPass] {
        routines.filter { $0.valid && (!automatic || $0.automatic) }.flatMap { routine in
            let total = min(5, max(1, routine.passes))
            return (1...total).map { ImprovementPass(routine: routine, number: $0, total: total) }
        }
    }

    /// Carry the authorized scope and require actual test and visual evidence.
    func instruction(scope: String, reuseBundledMission: Bool = false) -> String {
        let bundledContinuation = reuseBundledMission && routine.isBundledMission
        let instructions = bundledContinuation ? """
        Continue the original bundled product-improvement mission already supplied to this development thread. Retain its priorities, specialist limit, safety requirements and relevant skill instructions. Use the current specification and previous results to select the next unresolved material improvement. If earlier authorization or a required skill instruction is no longer available in context, stop with a clear reason instead of guessing. Do not restart discovery, regenerate assets, rewrite documentation, or repeat verification solely to fill the remaining time.
        """ : "User-defined routine:\n" + routine.prompt
        return """
        Blueprint improvement routine: \(title).
        Authorized scope: \(scope)
        Work in the selected project only. Follow repository instructions, preserve existing user changes and confirmed requirements. Start with the most important unresolved issue from previous results and the project specification. Implement a coherent batch of improvements once sufficient evidence exists. Use independent agents only when useful work can run concurrently without overlapping edits; their assignments should produce changes, reproducible findings, or verification. Avoid repeating full-codebase audits and re-running already-passing checks without a relevant change. Commit or push only when separately authorized for this run. Use safe local fixtures. Do not expand permissions, deploy, or take destructive actions without the user's approval. Use actual browser or native application interaction and comparison screenshots where supported; report unavailable capabilities honestly. For applications, build the changed application when appropriate and report exactly which artifact was built and exercised. Never install over a running user application or assume a build is installed. Apply the implementation-first verification policy below, fix issues directly and verify the final result. Complete this pass in the current turn; Blueprint schedules subsequent passes. End with concrete changes or findings, verification, and the remaining worthwhile tasks. For timed routines, continue to discover new worthwhile work until the configured minimum is reached. For untimed routines, finish the current configured pass when its useful work is complete.

        \(instructions)

        \(DevelopmentWorkPolicy.instructions)
        """
    }
}

/// Recognize explicit verification commands consistently for saved evidence and routine continuation.
enum VerificationCommandKind {
    case tests, checks, build, compilation, signature, html, htmlAndScript, scriptSyntax

    var title: String {
        switch self {
        case .tests: return "Run tests"
        case .checks: return "Run checks"
        case .build: return "Build application"
        case .compilation: return "Check compilation"
        case .signature: return "Check application signature"
        case .html: return "Validate HTML"
        case .htmlAndScript: return "Validate HTML and script syntax"
        case .scriptSyntax: return "Check script syntax"
        }
    }

    /// Classify known executable positions independently of the recorded exit status.
    static func recognize(_ command: String) -> Self? {
        classify(command)?.kind
    }

    /// Require a completed record whose exit status covers every recognized check.
    static func confirmed(_ command: String, exitCode: Int?) -> Bool {
        exitCode == 0 && classify(command)?.attributable == true
    }

    /// Derive recognition and exit evidence from one classification of a saved command.
    static func evidence(_ command: String, exitCode: Int?) -> (recognized: Bool, confirmed: Bool) {
        guard let classification = classify(command) else { return (false, false) }
        return (true, exitCode == 0 && classification.attributable)
    }

    /// Read an explicit integer exit code from the server item.
    static func reportedExitCode(_ item: JSON) -> Int? {
        guard AccountAccess.reportedBoolean(item["exitCode"]) == nil else { return nil }
        return item["exitCode"] as? Int
    }

    private enum Token: Equatable {
        case word(String, assignment: Bool)
        case quotedVariable
        case separator(String)
    }

    /// Read a bounded subset of shell syntax, keeping quoted arguments separate from operators.
    private static func tokenize(_ command: String) -> [Token]? {
        guard command.utf8.count <= 6_000 else { return nil }
        var tokens: [Token] = []
        var word = ""
        var started = false
        var literal = true
        var assignment = false
        var adjacentOperator: Unicode.Scalar?
        var quote: Unicode.Scalar?
        var wholeDoubleQuote = false
        var quotedVariable = false
        var escaped = false
        var comment = false
        func finishWord() {
            guard started else { return }
            tokens.append(quotedVariable ? .quotedVariable : .word(word, assignment: assignment))
            word = ""
            started = false
            literal = true
            assignment = false
            quotedVariable = false
        }
        for character in command.unicodeScalars {
            let previousOperator = adjacentOperator
            adjacentOperator = nil
            if comment {
                guard character == "\n" else { continue }
                comment = false
            }
            if quotedVariable, quote == nil,
               ![" ", "\t", ";", "&", "|", ">", "\n"].contains(character) { return nil }
            if quotedVariable, quote != nil, character != "\"" {
                guard ("a"..."z").contains(character) || ("A"..."Z").contains(character) || character == "_"
                    || (!word.isEmpty && ("0"..."9").contains(character)) else { return nil }
                word.unicodeScalars.append(character)
                continue
            }
            if escaped {
                guard character != "\n", character != "\r" else { return nil }
                if quote == "\"", !"$`\"\\".unicodeScalars.contains(character) { word.append("\\") }
                word.unicodeScalars.append(character)
                escaped = false
            } else if character == "\\" && quote != "'" {
                started = true
                literal = false
                escaped = true
            } else if let delimiter = quote {
                if character == delimiter {
                    guard !quotedVariable || !word.isEmpty else { return nil }
                    quote = nil
                }
                else if character == "$", delimiter == "\"", wholeDoubleQuote, word.isEmpty { quotedVariable = true }
                else if delimiter == "\"" && (character == "$" || character == "`") { return nil }
                else { word.unicodeScalars.append(character) }
            } else if character == "'" || character == "\"" {
                wholeDoubleQuote = !started && character == "\""
                started = true
                literal = false
                quote = character
            } else if character == "#" && !started {
                comment = true
            } else if character == " " || character == "\t" {
                finishWord()
            } else if [";", "&", "|", ">", "\n"].contains(character) {
                if character == ">", literal, started, word == "2" {
                    word = ""
                    started = false
                    tokens.append(.separator("2>"))
                    adjacentOperator = character
                    continue
                }
                finishWord()
                // Only adjacent operator characters form a compound shell operator.
                if previousOperator == ">", character == "&", tokens.last == .separator("2>") {
                    tokens.removeLast()
                    tokens.append(.separator("2>&"))
                } else if previousOperator == ">", character == ">", tokens.last == .separator(">") {
                    tokens.removeLast()
                    tokens.append(.separator(">>"))
                } else if previousOperator == character && (character == "&" || character == "|") {
                    tokens.removeLast()
                    tokens.append(.separator(String(repeating: String(character), count: 2)))
                } else {
                    tokens.append(.separator(String(character)))
                    adjacentOperator = character
                }
            } else {
                guard character.value >= 32, character.value != 127,
                      !"$`<>(){}*?[]!~".unicodeScalars.contains(character) else { return nil }
                if character == "=", literal, !word.contains("=") {
                    assignment = isAssignment(word + "=")
                }
                started = true
                word.unicodeScalars.append(character)
            }
        }
        guard quote == nil, !escaped else { return nil }
        finishWord()
        return tokens
    }

    private static let statusPropagation = try! NSRegularExpression(
        pattern: #"[;\n][ \t\n]*([A-Za-z_][A-Za-z_0-9]*)=\$\?[ \t]*[;\n][ \t\n]*exit[ \t]+"\$\1"[ \t]*(?:[;\n][ \t\n]*)?\z"#
    )

    /// Extract a standalone command followed immediately by capture and exit through the same variable.
    private static func statusPropagatingCommand(_ command: String) -> String? {
        guard let match = statusPropagation.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)),
              let suffix = Range(match.range, in: command),
              let name = Range(match.range(at: 1), in: command) else { return nil }
        let variable = command[name]
        // Shell-maintained parameters can change without another assignment.
        guard !variable.hasPrefix("BASH_"), !variable.hasPrefix("ZSH_"),
              !["RANDOM", "SRANDOM", "SECONDS", "LINENO", "EPOCHSECONDS", "EPOCHREALTIME", "HISTCMD",
                "OPTIND", "PPID", "UID", "EUID", "ERRNO", "_", "status", "pipestatus"].contains(variable) else { return nil }
        // Include the boundary when tokenizing so quotes, comments and escapes cannot hide it.
        let boundary = command.unicodeScalars.index(after: suffix.lowerBound)
        guard let tokens = tokenize(String(command[..<boundary])),
              tokens.last == .separator(String(command[suffix.lowerBound..<boundary])),
              tokens.dropLast().allSatisfy({ token in
                  if case .separator(let operation) = token { return [">", ">>", "2>", "2>&"].contains(operation) }
                  return true
              }) else { return nil }
        return String(command[..<suffix.lowerBound])
    }

    /// Recognize checks in simple lists and attribute zero only to required execution paths.
    private static func classify(_ command: String, depth: Int = 0) -> (kind: Self, attributable: Bool)? {
        guard depth < 4, command.utf8.count <= 6_000 else { return nil }
        if let check = statusPropagatingCommand(command),
           let classification = classify(check, depth: depth + 1),
           classification.kind == .tests, classification.attributable {
            return classification
        }
        guard let tokens = tokenize(command) else { return nil }
        var segments: [([Token], String)] = []
        var words: [Token] = []
        var separator = ""
        var outputRedirect: String?
        for token in tokens {
            if let redirect = outputRedirect {
                guard case .word(let target, _) = token, !target.isEmpty,
                      redirect != "2>&" || target == "1" else { return nil }
                outputRedirect = nil
                continue
            }
            switch token {
            case .word, .quotedVariable:
                words.append(token)
            case .separator(let operation) where [">", ">>", "2>", "2>&"].contains(operation):
                guard !words.isEmpty else { return nil }
                outputRedirect = operation
            case .separator(let operation):
                if !words.isEmpty {
                    segments.append((words, separator))
                    words = []
                    separator = operation
                } else {
                    separator = separator.isEmpty ? operation : separator + " " + operation
                }
            }
        }
        guard outputRedirect == nil else { return nil }
        if !words.isEmpty { segments.append((words, separator)) }
        var kinds: [Self] = []
        var attributable = words.isEmpty ? separator.isEmpty || separator == ";" || separator == "\n" : true
        // A preceding export may use a sequential separator. Other setup must succeed first.
        var previousExport = false
        var onlyExports = true
        for (index, segment) in segments.enumerated() {
            let (tokens, preceding) = segment
            if index == 0 {
                attributable = attributable && preceding.isEmpty
            } else if preceding != "&&" && !(onlyExports && previousExport && (preceding == ";" || preceding == "\n")) {
                attributable = false
            }
            var arguments = tokens.compactMap { token -> String? in
                if case .word(let word, _) = token { return word }
                return nil
            }
            let assignments = tokens.prefix { token in
                if case .word(_, let assignment) = token { return assignment }
                return false
            }.count
            arguments.removeFirst(assignments)
            if tokens.contains(.quotedVariable) {
                guard tokens.last == .quotedVariable, tokens.dropLast().allSatisfy({ $0 != .quotedVariable }),
                      let first = arguments.first,
                      (first as NSString).lastPathComponent == "codesign",
                      arguments.dropFirst().allSatisfy({ $0.hasPrefix("-") }),
                      classifyExecutable("codesign", arguments: Array(arguments.dropFirst())) == .signature else { return nil }
            }
            previousExport = arguments.first == "export" && arguments.count > 1
                && arguments.dropFirst().allSatisfy(isAssignment)
            onlyExports = onlyExports && previousExport
            let safeDirectory = arguments.first == "cd" && arguments.count == 2
                && !arguments[1].isEmpty && !arguments[1].hasPrefix("-")
                && index + 1 < segments.count && segments[index + 1].1 == "&&"
            if previousExport || safeDirectory {
                attributable = attributable && index + 1 < segments.count && assignments == 0
                continue
            }
            guard let first = arguments.first else {
                attributable = false
                continue
            }
            let executable = (first as NSString).lastPathComponent
            let operands = Array(arguments.dropFirst())
            if ["sh", "bash", "zsh"].contains(executable), operands.count == 2,
               ["-c", "-lc"].contains(operands[0]), let nested = classify(operands[1], depth: depth + 1) {
                kinds.append(nested.kind)
                attributable = attributable && nested.attributable
            } else if let kind = classifyExecutable(executable, arguments: operands) {
                kinds.append(kind)
            } else {
                attributable = false
            }
        }
        guard let kind = kinds.first else { return nil }
        if kinds == [.html, .scriptSyntax] { return (.htmlAndScript, attributable) }
        return (kinds.count == 1 ? kind : .checks, attributable)
    }

    /// Match portable shell assignment names and literal values.
    private static func isAssignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "=") else { return false }
        return word[..<equals].range(of: #"^[A-Za-z_][A-Za-z_0-9]*$"#, options: .regularExpression) != nil
    }

    /// Match supported verification tools and their action arguments.
    private static func classifyExecutable(_ executable: String, arguments: [String]) -> Self? {
        let subcommand = arguments.first ?? ""
        if arguments.contains(where: { ["--help", "--version", "-help", "-h", "-V"].contains($0) }) ||
            (executable == "tidy" && arguments.contains("-v")) ||
            (executable == "xcodebuild" && arguments.contains(where: {
                ["-version", "-list", "-showsdks", "-showBuildSettings", "-showdestinations", "-dry-run", "-n"].contains($0)
            })) { return nil }
        switch executable {
        case "test.sh": return .tests
        case "pytest": return arguments.contains(where: ["--collect-only", "--collectonly", "--co"].contains) ? nil : .tests
        case "build.sh": return .build
        case "cargo", "swift":
            if subcommand == "test" {
                let options = arguments.dropFirst().prefix { $0 != "--" }
                if executable == "cargo", options.contains("--no-run") { return .compilation }
                if executable == "cargo", let separator = arguments.firstIndex(of: "--"),
                   arguments.dropFirst(separator + 1).contains("--list") { return nil }
                if executable == "swift", options.contains("--list-tests") || arguments.dropFirst().first == "list" { return nil }
                return .tests
            }
            if subcommand == "build" { return .build }
            if subcommand == "check" { return .compilation }
        case "npm", "pnpm", "yarn":
            let action = subcommand == "run" ? arguments.dropFirst().first ?? "" : subcommand
            if action == "test" { return .tests }
            if action == "build" { return .build }
            if ["check", "lint"].contains(action) { return .checks }
        case "swiftc" where arguments.contains("-typecheck"): return .compilation
        case "xcodebuild":
            var remaining = arguments[...]
            let optionsWithValue = ["-project", "-workspace", "-scheme", "-target", "-configuration", "-sdk",
                                    "-destination", "-derivedDataPath", "-resultBundlePath", "-arch"]
            while let option = remaining.first {
                if optionsWithValue.contains(option), remaining.count >= 2 { remaining = remaining.dropFirst(2) }
                else if option == "-quiet" { remaining = remaining.dropFirst() }
                else { break }
            }
            switch remaining.first {
            case "test": return .tests
            case "analyze": return .checks
            case "build": return .build
            default: break
            }
        case "codesign" where arguments.prefix(while: { $0.hasPrefix("-") && $0 != "--" }).contains("--verify"): return .signature
        case "node" where ["--check", "-c"].contains(subcommand): return .scriptSyntax
        case "tidy": return .html
        case "git" where subcommand == "diff":
            let options = arguments.dropFirst().prefix { $0 != "--" }
            if options.contains("--check"), options.allSatisfy({ !$0.hasPrefix("-") || ["--check", "--cached", "--staged"].contains($0) }) {
                return .checks
            }
        case "python", "python3":
            let target = arguments.drop(while: { ["-I", "-B", "-E", "-s", "-S", "-u", "-O", "-OO", "-P", "-q"].contains($0) })
            let subcommand = target.first ?? ""
            if subcommand == "-m", let module = target.dropFirst().first, ["unittest", "pytest"].contains(module) {
                return module == "unittest" ? .tests : classifyExecutable(module, arguments: Array(target.dropFirst(2)))
            }
            let filename = (subcommand as NSString).lastPathComponent
            let path = subcommand.hasPrefix("./") ? String(subcommand.dropFirst(2)) : subcommand
            if filename == "smoke_check.py" { return .checks }
            if filename.hasSuffix(".py"), ["smoke.py", "smoke_test.py"].contains(filename) || filename.hasPrefix("test_") || filename.hasSuffix("_test.py") ||
                (["tests/", "scripts/"].contains(where: { path.lowercased().hasPrefix($0) }) && filename.hasPrefix("test")) {
                return .tests
            }
        default: break
        }
        return nil
    }
}

/// Count observable actions for the current improvement turn without treating orchestration as completed work.
struct ImprovementTurnEvidence {
    private(set) var changedFiles = 0
    private(set) var generatedImages = 0
    private(set) var successfulActions = 0
    private(set) var verificationActions = 0
    private(set) var recognizedVerificationCommands = 0

    /// Retain evidence from a unique completed server item, discounting failed or empty actions.
    mutating func record(_ item: JSON) {
        let type = item["type"] as? String
        // The schema exposes completed image views and search results without a separate status field.
        if type == "imageView", (item["path"] as? String)?.isEmpty == false {
            successfulActions += 1
            return
        }
        if type == "webSearch", (item["results"] as? [Any])?.isEmpty == false {
            successfulActions += 1
            return
        }
        if type == "dynamicToolCall" {
            let status = item["status"] as? String
            // A completed item's explicit success flag remains useful in older records without status.
            if (status == nil || status == "completed"), AccountAccess.reportedBoolean(item["success"]) == true { successfulActions += 1 }
            return
        }
        if type == "commandExecution", let command = item["command"] as? String,
           VerificationCommandKind.recognize(command) != nil {
            recognizedVerificationCommands += 1
        }
        guard item["status"] as? String == "completed" else { return }
        switch type {
        case "fileChange":
            changedFiles += (item["changes"] as? [JSON] ?? []).filter {
                ($0["path"] as? String)?.isEmpty == false
            }.count
        case "imageGeneration":
            // Observe a reported artwork result without claiming its project path was edited or verified.
            let hasResult = GeneratedImage.output(item) != nil || (item["savedPath"] as? String)?.isEmpty == false
            if hasResult, item["failure"] as? JSON == nil { generatedImages += 1 }
        case "commandExecution":
            let exitCode = VerificationCommandKind.reportedExitCode(item)
            if exitCode.map({ $0 == 0 }) ?? true,
               let command = item["command"] as? String, !command.isEmpty {
                successfulActions += 1
                if VerificationCommandKind.confirmed(command, exitCode: exitCode) {
                    verificationActions += 1
                }
            }
        case "mcpToolCall":
            // Some servers return a completed transport result that still represents a failed tool action.
            let resultFailed = AccountAccess.reportedBoolean((item["result"] as? JSON)?["isError"]) == true
            if !resultFailed, item["error"] as? JSON == nil {
                successfulActions += 1
                if let server = item["server"] as? String,
                   ["cua_repl", "mcp__cua_repl", "playwright", "mcp__playwright", "browser", "mcp__browser"].contains(server) {
                    verificationActions += 1
                }
            }
        default: break
        }
    }

    var hasConcreteChanges: Bool { changedFiles > 0 || generatedImages > 0 }

    /// A real successful command, tool action or concrete change supports a reported task outcome.
    var hasObservedWork: Bool { hasConcreteChanges || successfulActions > 0 }

    /// Explain what was observed without implying that every action produced a useful change.
    func description(summary: String) -> String {
        let marker = ImprovementTiming.marker(in: summary)
        return "\(changedFiles) file change \(changedFiles == 1 ? "entry" : "entries") · " +
            "\(generatedImages) artwork \(generatedImages == 1 ? "result" : "results") · " +
            "\(successfulActions) successful command/tool \(successfulActions == 1 ? "action" : "actions") · " +
            "\(verificationActions) recognized check/interaction \(verificationActions == 1 ? "action" : "actions") · " +
            (marker.map { "agent reported " + $0 } ?? "no result marker")
    }
}

/// Track one invocation's observed active turn time, excluding pauses and gaps.
struct ImprovementTiming {
    let routine: ImprovementRoutine
    private var accumulated: Duration = .zero
    private var activeSince: SuspendingClock.Instant?
    private var turnFinished = false
    private var noProgressTurns = 0
    private var precedingVerificationOnlyReport: SHA256.Digest?

    /// Start with zero elapsed working time for the supplied routine snapshot.
    init(routine: ImprovementRoutine) { self.routine = routine }

    var target: Double { routine.minimumSeconds }

    /// Open a new serial turn without carrying active time across the submission gap.
    mutating func prepareTurn(at now: SuspendingClock.Instant = SuspendingClock().now) {
        pause(at: now)
        turnFinished = false
    }

    mutating func resume(at now: SuspendingClock.Instant = SuspendingClock().now) {
        if !turnFinished, activeSince == nil { activeSince = now }
    }

    mutating func pause(at now: SuspendingClock.Instant = SuspendingClock().now) {
        if let start = activeSince { accumulated += start.duration(to: now); activeSince = nil }
    }

    /// Prevent a late start notification from resuming an already terminal turn.
    mutating func finishTurn(at now: SuspendingClock.Instant = SuspendingClock().now) {
        pause(at: now)
        turnFinished = true
    }

    func elapsed(at now: SuspendingClock.Instant = SuspendingClock().now) -> Double {
        let duration = accumulated + (activeSince.map { $0.duration(to: now) } ?? .zero)
        return Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Interpret only an explicit terminal marker outside code and before a valid citation footer.
    static func marker(in summary: String) -> String? {
        let report = MarkdownBlocks.withoutRuntimeCitationFooter(summary)
        let lines = report.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let final = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              MarkdownBlocks.unfencedLines(report).contains(where: { $0.offset == final }) else { return nil }
        return marker(on: lines[final])
    }

    /// Keep runtime memory citations out of the terminal marker and the progress evidence.
    private static func reportLines(in summary: String) -> [Substring] {
        MarkdownBlocks.withoutRuntimeCitationFooter(summary).trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline)
    }

    /// Recognize the supported values only on the terminal report line.
    private static func marker(on line: Substring?) -> String? {
        let marker = line?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let prefix = "blueprint routine result: "
        guard marker.hasPrefix(prefix) else { return nil }
        let value = String(marker.dropFirst(prefix.count))
        return ["progress", "no progress", "exhausted"].contains(value) ? value : nil
    }

    /// Identify weak or exhausted progress so the scheduler can change approach before the minimum.
    mutating func stopReason(summary: String, evidence: ImprovementTurnEvidence) -> String? {
        let report = Self.reportLines(in: summary)
        let marker = Self.marker(in: summary)
        if marker == "exhausted" { return "Agent reported useful in-scope work exhausted" }
        // A review-only pass can produce useful findings without touching files, but must report progress
        // and have completed an action. Failed tools, delegation alone and unreported read-only work are insufficient.
        let hasRelevantAction = routine.requiresImplementationEvidence ? evidence.verificationActions > 0 : evidence.successfulActions > 0
        let lines = report.dropLast()
        let reportedFindings = marker == "progress" && hasRelevantAction && lines.contains {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
        let usefulEvidence = evidence.hasConcreteChanges || reportedFindings
        var repeatedReport = false
        if routine.requiresImplementationEvidence, reportedFindings, !evidence.hasConcreteChanges {
            // Identical verification-only reports can indicate repeated checks even when the checks succeed.
            let normalized = lines.flatMap { $0.split(whereSeparator: \.isWhitespace) }.joined(separator: " ").lowercased()
            let digest = SHA256.hash(data: Data(normalized.utf8))
            repeatedReport = precedingVerificationOnlyReport == digest
            precedingVerificationOnlyReport = digest
        } else { precedingVerificationOnlyReport = nil }
        noProgressTurns = marker == "no progress" || !usefulEvidence || repeatedReport ? noProgressTurns + 1 : 0
        guard noProgressTurns >= 2 else { return nil }
        if repeatedReport { return "Two successive turns lacked new progress. The verification-only report repeated without recorded file or artwork changes" }
        return "Two successive turns reported no progress or lacked observable improvement evidence"
    }

    /// Schedule another turn only after the last normal pass, while the target remains unmet.
    func continuation(after pass: ImprovementPass, at now: SuspendingClock.Instant = SuspendingClock().now) -> ImprovementPass? {
        guard pass.number == pass.total, elapsed(at: now) < target else { return nil }
        var next = pass
        next.continuation += 1
        return next
    }

    /// Format observed time and target for the live inspector and saved result.
    func description(at now: SuspendingClock.Instant = SuspendingClock().now) -> String {
        let worked = elapsed(at: now)
        return "\(Self.format(worked)) active / \(Self.format(target)) minimum · " + (worked >= target ? "minimum reached" : "\(Self.format(ceil(target - worked))) remaining")
    }

    static func format(_ seconds: Double) -> String {
        let value = Int(min(Double(Int.max / 2), max(0, seconds)))
        return value >= 3600 ? "\(value / 3600)h \((value % 3600) / 60)m \(value % 60)s" : "\(value / 60)m \(value % 60)s"
    }
}

/// A filesystem snapshot of a portable project artifact.
struct Artifact: Codable, Identifiable, Equatable {
    var id: String { path }
    let path: String
    let text: String
    let hash: String?
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
    var isDesign: Bool { path.hasSuffix(".html") }
    var isMarkdown: Bool { Self.isMarkdownPath(path) }

    /// Recognise conventional Markdown extensions regardless of external filename case.
    static func isMarkdownPath(_ path: String) -> Bool {
        let suffix = (path as NSString).pathExtension.lowercased()
        return suffix == "md" || suffix == "markdown"
    }
}

/// Inventory-only supporting files have path and metadata identity but no editable body.
struct WorkbookSupportingFile: Codable, Equatable, Identifiable {
    var id: String { path }
    let path: String
    let stamp: String
}

/// Preserve the exact submitted Markdown inventory and the agent's attributed coverage report.
struct WorkbookCoverage: Codable, Equatable {
    enum Status: String, Codable, CaseIterable {
        case reference, verified, remaining, review

        var title: String {
            switch self {
            case .reference: return "Reference reviewed"
            case .verified: return "Reported verified"
            case .remaining: return "Work remains"
            case .review: return "Needs review"
            }
        }
    }

    struct Criterion: Codable, Equatable, Identifiable {
        let id: String
        let status: Status
        let evidence: String
    }

    struct Entry: Codable, Equatable, Identifiable {
        var id: String { path }
        let path: String
        let hash: String
        var status: Status?
        var detail: String?
        var addedAtCompletion: Bool?
        var requiredCriterionIDs: [String]?
        var criteria: [Criterion]?

        var needsFollowUp: Bool { status == nil || status == .remaining || status == .review }
        var openCriteria: [Criterion] { (criteria ?? []).filter { $0.status == .remaining || $0.status == .review } }
        var followUpRequest: String { "Workbook follow-up: \(path)" }
    }

    /// Project outstanding evidence into the overview without changing saved coverage.
    struct FollowUpPrerequisites {
        let development: [String]
        let manual: [String]
        let requiresReview: Bool

        var isManualOnly: Bool { !manual.isEmpty && development.isEmpty && !requiresReview }

        var labels: [String] {
            development.map { "Development needed: \($0)" }
                + manual.map { "Manual check required: \($0)" }
                + (requiresReview ? ["Review required: Confirm what work or evidence is outstanding."] : [])
        }

        var reviewAction: String? {
            if isManualOnly { return nil }
            return development.isEmpty ? "Review follow-up…" : "Add to queue…"
        }

        /// Interpret explicit prerequisites and narrowly recognised spoken-check evidence.
        init(entry: Entry, latestAttempt: String? = nil) {
            func notes(_ evidence: String) -> [String] {
                evidence.replacingOccurrences(of: #"(?<=\.)\s+"#, with: "\n", options: .regularExpression)
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
            func value(_ note: String, after prefix: String) -> String? {
                guard note.lowercased().hasPrefix(prefix) else { return nil }
                let value = note.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
            func manualStep(_ note: String) -> String? {
                if let step = value(note, after: "manual check required:") { return step }
                let pattern = #"^(?:.+ still needs spoken voiceover evidence in a comparable managed retest|spoken voiceover(?: retest)? remains (?:open|unverified|outstanding|blocked(?: pending an approved audible graphical session)?))\.?$"#
                return note.range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil ? nil : "Perform the spoken VoiceOver check in an approved audible session."
            }
            var fixes: [String] = []
            var checks: [String] = []
            var uncertain = false
            let detail = notes(entry.detail ?? "")
            let criteria = entry.openCriteria
            let evidence = criteria.isEmpty ? [(entry.status, detail)] : criteria.map { (Optional($0.status), notes($0.evidence)) }
            for (status, statements) in evidence {
                let gaps = status == .remaining ? statements.compactMap { value($0, after: "development needed:") } : []
                let manual = statements.compactMap(manualStep)
                fixes += gaps
                checks += manual
                let unexplained = statements.contains { note in
                    manualStep(note) == nil && value(note, after: "development needed:") == nil
                        && note.range(of: #"^(?:focused (?:inspector|test)(?: checks?)? (?:passed|verified) [^.]+|prior native evidence (?:confirms|confirmed) [^.]+|prior native accessibility names were distinct)\.$"#,
                                      options: [.regularExpression, .caseInsensitive]) == nil
                }
                if status != .remaining || (gaps.isEmpty && manual.isEmpty) || unexplained {
                    uncertain = true
                }
            }
            // A summary or attempt can add a prerequisite, but cannot clear uncertain criteria.
            if !criteria.isEmpty {
                if entry.status == .remaining { fixes += detail.compactMap { value($0, after: "development needed:") } }
                checks += detail.compactMap(manualStep)
            }
            if let latestAttempt { checks += notes(latestAttempt).compactMap(manualStep) }
            development = fixes.enumerated().compactMap { fixes.firstIndex(of: $0.element) == $0.offset ? $0.element : nil }
            manual = checks.enumerated().compactMap { checks.firstIndex(of: $0.element) == $0.offset ? $0.element : nil }
            requiresReview = uncertain
        }
    }

    private struct Record {
        let status: Status
        let detail: String
        let hash: String?
        let invalidHash: Bool
        let criteria: [Criterion]?
    }

    static let reportPrefix = "Blueprint workbook: "
    let revision: String
    var turnID: String?
    var entries: [Entry]
    var terminal: String?
    var finalInventory: [String: String]?
    var finalRevision: String?
    var finalInventoryIssue: String?

    /// Describe the saved report in the Build shortcut, including while coverage is being collected.
    var buildShortcutLabel: String {
        if terminal == nil { return "Workbook · \(entries.count) documents" }
        return "Workbook · Last general build · \(reportedCount)/\(entries.count) reported · \(outstandingCount) outstanding documents"
    }

    init(artifacts: [Artifact], revision: String, priorCoverage: WorkbookCoverage? = nil) {
        self.revision = revision
        let previous = Dictionary(uniqueKeysWithValues: (priorCoverage?.entries ?? []).map { ($0.path, $0) })
        entries = artifacts.filter { $0.isMarkdown }.compactMap { artifact in
            guard let hash = artifact.hash else { return nil }
            let activeIDs = Set(Self.namedCriteria(artifact, includeCompleted: true) ?? [])
            let priorIDs = Set(previous[artifact.path]?.requiredCriterionIDs ?? []).intersection(activeIDs)
            let required = priorIDs.union(Self.namedOpenCriteria(artifact) ?? [])
            return Entry(path: artifact.path, hash: hash, requiredCriterionIDs: required.isEmpty ? nil : required.sorted())
        }.sorted { $0.path < $1.path }
    }

    /// Retain the completion inventory alongside the original submitted paths and fingerprints.
    mutating func reconcileInventory(artifacts: [Artifact], revision: String, issue: String?) {
        finalInventoryIssue = issue
        guard issue == nil else { return }
        let current = Dictionary(uniqueKeysWithValues: artifacts.filter { $0.isMarkdown }.compactMap { artifact in
            artifact.hash.map { (artifact.path, $0) }
        })
        finalInventory = current
        finalRevision = revision
        let submitted = Set(entries.map(\.path))
        for path in current.keys.sorted() where !submitted.contains(path) {
            if let hash = current[path] { entries.append(Entry(path: path, hash: hash, addedAtCompletion: true)) }
        }
        let documents = Dictionary(uniqueKeysWithValues: artifacts.filter { $0.isMarkdown }.map { ($0.path, $0) })
        for index in entries.indices {
            guard let document = documents[entries[index].path] else { continue }
            let required = Set(entries[index].requiredCriterionIDs ?? []).union(Self.namedOpenCriteria(document) ?? [])
            entries[index].requiredCriterionIDs = required.isEmpty ? nil : required.sorted()
        }
        entries.sort { $0.path < $1.path }
    }

    /// Recognise explicit open acceptance IDs such as **REQ-01: ...** in actual Markdown task rows.
    private static func namedOpenCriteria(_ document: Artifact) -> [String]? {
        namedCriteria(document, includeCompleted: false)
    }

    /// Include checked rows only when carrying forward previously tracked active criteria.
    private static func namedCriteria(_ document: Artifact, includeCompleted: Bool) -> [String]? {
        guard document.text.contains("[ ] **") || (includeCompleted && document.text.lowercased().contains("[x] **")) else { return nil }
        let activeBlocks = ProductTestReport.requirementSections(in: document).flatMap(\.blocks)
        let rows = activeBlocks.flatMap { MarkdownBlocks.listItems($0) }
        let ids = Set(rows.compactMap { item -> String? in
            guard item.taskCompleted == false || (includeCompleted && item.taskCompleted == true),
                  item.text.hasPrefix("**"), let colon = item.text.firstIndex(of: ":") else { return nil }
            let id = String(item.text[item.text.index(item.text.startIndex, offsetBy: 2)..<colon])
            guard id.range(of: #"^[A-Za-z][A-Za-z0-9_-]*-[0-9]+$"#, options: .regularExpression) != nil else { return nil }
            return id
        })
        return ids.isEmpty ? nil : ids.sorted()
    }

    /// Resolve a reported acceptance ID to its current confirmed requirement text.
    static func criterionTitle(_ id: String, in document: Artifact) -> String? {
        let prefix = "**\(id):"
        return ProductTestReport.requirementSections(in: document).flatMap(\.blocks)
            .flatMap { MarkdownBlocks.listItems($0) }
            .first { $0.taskCompleted != nil && $0.text.hasPrefix(prefix) }
            .map { String($0.text.dropFirst(prefix.count)).replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces) }
    }

    /// Require distinct, evidenced criterion declarations when the report includes a structured checklist.
    private static func parseCriteria(_ raw: Any?) -> [Criterion]? {
        guard let raw else { return [] }
        guard let fields = raw as? [[String: Any]], fields.count <= 256 else { return nil }
        var seen = Set<String>()
        var criteria: [Criterion] = []
        for field in fields {
            guard let id = field["id"] as? String, !id.isEmpty, id.utf8.count <= 240, seen.insert(id).inserted,
                  let result = field["status"] as? String, let status = Status(rawValue: result),
                  let evidence = field["evidence"] as? String,
                  !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            criteria.append(Criterion(id: id, status: status, evidence: PlannerContext.bounded(evidence, bytes: 800)))
        }
        return criteria
    }

    /// Record at most one valid, specific declaration for each submitted document.
    mutating func record(turn: String, state: String, summary: String, evidenceAvailable: Bool) {
        guard turn == turnID, state != "inProgress" else { return }
        // An empty history read must not erase a previously recovered report.
        if terminal == "completed", !evidenceAvailable || summary.isEmpty { return }
        terminal = state
        guard state == "completed", evidenceAvailable else { return }
        var records: [String: Record] = [:]
        var seen: Set<String> = []
        var duplicates: Set<String> = []
        for (_, line) in MarkdownBlocks.unfencedLines(summary) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(Self.reportPrefix),
                  let fields = (try? JSONSerialization.jsonObject(with: Data(trimmed.dropFirst(Self.reportPrefix.count).utf8))) as? [String: Any],
                  let path = fields["path"] as? String else { continue }
            // Count every attributable declaration before validating its result.
            if !seen.insert(path).inserted { duplicates.insert(path) }
            guard let rawStatus = fields["status"] as? String, let status = Status(rawValue: rawStatus),
                  let detail = fields["detail"] as? String,
                  !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let criteria = Self.parseCriteria(fields["criteria"])
            let hash = fields["hash"] as? String
            let sha256 = fields["sha256"] as? String
            // Managed agents can use the digest's explicit name. Conflicting declarations cannot confirm a revision.
            let invalidFingerprint = (fields["hash"] != nil && hash == nil) || (fields["sha256"] != nil && sha256 == nil)
            let conflictingFingerprint = hash != nil && sha256 != nil && hash != sha256
            let fingerprint = invalidFingerprint || conflictingFingerprint ? nil : hash ?? sha256
            records[path] = Record(status: status, detail: detail, hash: fingerprint, invalidHash: invalidFingerprint || conflictingFingerprint, criteria: criteria)
        }
        for index in entries.indices {
            let path = entries[index].path
            let record = duplicates.contains(path) ? nil : records[path]
            entries[index].status = record?.status
            entries[index].detail = record.map { PlannerContext.bounded($0.detail, bytes: 1200) }
            var criteria = record?.criteria ?? []
            for id in entries[index].requiredCriterionIDs ?? [] {
                if let offset = criteria.firstIndex(where: { $0.id == id }) {
                    if criteria[offset].status == .reference {
                        criteria[offset] = Criterion(id: id, status: .review, evidence: "An open named acceptance criterion needs its own implementation and verification result.")
                    }
                } else {
                    criteria.append(Criterion(id: id, status: .review, evidence: "No specific acceptance result was reported."))
                }
            }
            entries[index].criteria = criteria.isEmpty ? nil : criteria
            if record != nil, record?.criteria == nil {
                entries[index].status = .review
                entries[index].detail = "Criterion declarations are invalid or conflicting and require review."
            } else if record?.invalidHash == true, entries[index].status == .verified || entries[index].status == .reference {
                entries[index].status = .review
                entries[index].detail = "Conflicting or invalid fingerprint declarations require review."
            } else if entries[index].status == .verified || entries[index].status == .reference {
                if criteria.contains(where: { $0.status == .remaining }) { entries[index].status = .remaining }
                else if criteria.contains(where: { $0.status == .review }) { entries[index].status = .review }
            }
            if let inventory = finalInventory {
                guard let currentHash = inventory[path] else {
                    entries[index].status = .review
                    entries[index].detail = "Document removed during development; reconcile its enduring requirements before marking delivery complete."
                    continue
                }
                let changed = entries[index].addedAtCompletion == true || entries[index].hash != currentHash
                if let record, [.verified, .reference].contains(record.status),
                   (changed || record.hash != nil) && record.hash != currentHash {
                    entries[index].status = .review
                    let reason = changed ? "Document was added or changed during development; its final fingerprint was not verified. " :
                        "The reported fingerprint differs from the observed document. "
                    entries[index].detail = reason + PlannerContext.bounded(record.detail, bytes: 1000)
                }
            }
        }
    }

    /// Counts describe the submitted inventory; changed documents need fresh review.
    var reportedCount: Int { entries.filter { $0.status != nil }.count }
    var outstandingCount: Int { entries.filter(\.needsFollowUp).count }
    var outstandingCriterionCount: Int {
        let criteria: [Criterion] = entries.flatMap { $0.criteria ?? [] }
        return criteria.filter { $0.status == Status.remaining || $0.status == Status.review }.count
    }
    var hasOutstandingWork: Bool { outstandingCount > 0 || finalInventoryIssue != nil }

    var summary: String {
        let added = entries.filter { $0.addedAtCompletion == true }.count
        let inventory = added == 0 ? "submitted documents" : "documents (\(added) added during development)"
        return "Workbook coverage: \(reportedCount) of \(entries.count) \(inventory) reported. " +
            (outstandingCount == 1 ? "1 document requires further work or review." : "\(outstandingCount) documents require further work or review.") +
            (outstandingCriterionCount == 0 ? "" : " \(outstandingCriterionCount) individual acceptance criteria remain open.") +
            (finalInventoryIssue.map { " Final inventory needs review: " + $0 } ?? "")
    }

    /// Keep unresolved documents in the next planning context ahead of long historical reports.
    var outstandingContext: String {
        let outstanding = entries.filter { $0.status == nil || $0.status == .remaining || $0.status == .review }
        return summary + "\n" + outstanding.prefix(8).map {
            "\($0.path) · \($0.status?.title ?? "Not reported")" + ($0.detail.map { ": " + PlannerContext.bounded($0, bytes: 200) } ?? "")
        }.joined(separator: "\n")
    }

    /// A successful server turn cannot establish a complete delivery when plans remain unaccounted for.
    var deliveryOutcome: DevelopmentTaskOutcome {
        guard terminal == "completed", reportedCount > 0 else { return .unconfirmed }
        return hasOutstandingWork ? .incomplete : .complete
    }

    /// Identify new, changed and removed Markdown documents independently of design snapshots.
    func changedPaths(in artifacts: [Artifact]) -> [String] {
        let previous = finalInventory ?? Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0.hash) })
        let current = Dictionary(uniqueKeysWithValues: artifacts.filter { $0.isMarkdown }.compactMap { artifact in
            artifact.hash.map { (artifact.path, $0) }
        })
        return Set(previous.keys).union(current.keys).filter { previous[$0] != current[$0] }.sorted()
    }

    /// Give the model an explicit, revision-bound inventory and request an auditable coverage record.
    static func instruction(_ artifacts: [Artifact], supportingFiles: [WorkbookSupportingFile] = [], priorCoverage: WorkbookCoverage? = nil) -> String {
        let paths = artifacts.filter { $0.isMarkdown }.map(\.path).sorted()
        let others = artifacts.count - paths.count + supportingFiles.count
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let encoded = paths.map { path in
            (try? String(decoding: encoder.encode(path), as: UTF8.self)) ?? ""
        }.joined(separator: "\n")
        let inventory = encoded.utf8.count <= 32_000 ? encoded : "The inventory exceeds the prompt budget. Enumerate every Markdown file recursively under .blueprint using the workspace filesystem before proceeding; account for all \(paths.count) submitted paths."
        let supportingPaths = (artifacts.filter { !$0.isMarkdown }.map(\.path) + supportingFiles.map(\.path)).sorted()
        let supportingInventory = supportingPaths.map { (try? String(decoding: encoder.encode($0), as: UTF8.self)) ?? "" }.joined(separator: "\n")
        let supporting = supportingInventory.utf8.count <= 8000 ? supportingInventory : "Supporting inventory exceeds the prompt budget. Enumerate supporting paths recursively where relevant."
        let statusFile = artifacts.first { $0.path == WorkbookStatusDocument.path }
        let statusInstruction = statusFile.map { WorkbookStatusDocument.isManaged($0.text) } == false
            ? "workbook-status.md contains external or user-authored content. Review it explicitly and preserve it for user review."
            : ".blueprint/workbook-status.md is reserved for Blueprint's managed coverage record. Read it as attributed status context when present and preserve it unchanged. Blueprint refreshes it after the sequence."
        let carriedCriteria = WorkbookCoverage(artifacts: artifacts, revision: "", priorCoverage: priorCoverage).entries.compactMap { entry -> String? in
            guard let ids = entry.requiredCriterionIDs, !ids.isEmpty else { return nil }
            return entry.path + ": " + ids.joined(separator: ", ")
        }.joined(separator: "\n")
        let carriedInstruction = carriedCriteria.isEmpty ? "" : "\nRequired named criteria (including previously tracked checked rows):\n" +
            PlannerContext.bounded(carriedCriteria, bytes: 8_000) +
            "\nEach previously tracked ID still present in an active requirements section requires its own result. Reuse still-applicable verification evidence and report any actual regression or outstanding work."
        return """
        GENERAL SPECIFICATION COVERAGE
        The current scanned workbook contains \(paths.count) Markdown documents and \(others) supporting artifacts. Inventory every document, including unindexed and nested plans. Start at .blueprint/index.md when present, then inspect the exact contents of every Markdown document below or found by recursive enumeration. Classify confirmed requirements, active plans, partial deliveries, historical evidence, design decisions, deferred ideas and ambiguous proposals at section level. Only implement confirmed intent. Account for every active requirement against existing code and verification. If an item is ambiguous, unreadable, blocked or unfinished, report it explicitly and preserve it for later builds. Update the existing index, relevant requirements and status with specific results and outstanding checks; retain enduring requirements, designs, evidence and unfinished sections. Do not delete or retire documents through an ordinary build. Workbook coverage is separate from a successful compilation.
        Submitted Markdown paths (JSON strings):
        \(inventory)
        Supporting reference paths (preserve and inspect relevant references):
        \(supporting)
        \(statusInstruction) Confirm outstanding work against the current documents and code. Treat .blueprint/test-findings.md as an attributed Test record. Implement only entries explicitly marked Outstanding confirmed work, and keep the managed document intact. Proposed, observation, dismissed and resolved entries do not authorize development; verify actual fixes through the Test retest lifecycle.
        Before the final report, enumerate the current workbook again. Include exactly one plain-text line for each submitted or newly discovered Markdown path, before the task/routine result marker. For added or edited files that are verified or reference, compute the lowercase SHA-256 of the exact final file bytes after the last edit (for example using shasum -a 256). Include it in the hash field; sha256 is an equivalent spelling, and conflicting values require review. A removed file requires review. Use this format:
        In outstanding evidence, state confirmed gaps as "Development needed: …" and operator steps as "Manual check required: …". Put each prerequisite on its own sentence.
        Blueprint workbook: {"path":".blueprint/example.md","status":"remaining","detail":"Specific sections inspected, delivered and verified, and outstanding work or uncertainty."}
        For a changed verified or reference document, include "hash":"<64 lowercase hexadecimal characters from the final file>".
        Include a criteria array for active requirements in mixed documents, with one object per acceptance criterion: {"id":"REQ-01","status":"remaining","evidence":"Exact missing implementation or observed verification."}. For named open Markdown checklist rows in explicitly confirmed requirements sections, such as - [ ] **REQ-01: Title**, use the exact ID; every such ID requires its own result, including when the document is updated to checked during development. Use stable section/criterion names for prose requirements. Preserve still-applicable prior evidence and explicitly identify unresolved checks. A verified or reference document cannot override an unresolved criterion.
        \(carriedInstruction)
        Status must be one of reference (context, decisions, historical or deferred material reviewed), verified (all in-scope active requirements satisfied with concrete supporting evidence), remaining (any active requirements or checks outstanding), or review (ambiguous or unreadable). For mixed documents choose remaining or review if any in-scope requirement is unresolved. These are attributed agent reports; do not claim evidence you did not obtain. Include concrete check results and references in detail. A missing or conflicting entry leaves coverage unresolved.
        """
    }
}

/// Generate one portable, self-identifying coverage record without adding a second inference turn.
enum WorkbookStatusDocument {
    static let path = ".blueprint/workbook-status.md"
    private static let marker = "<!-- Blueprint managed workbook coverage "

    /// Recognise an unchanged generated document even when the workbook is opened on another machine.
    static func isManaged(_ text: String) -> Bool {
        guard let separator = text.firstIndex(of: "\n") else { return false }
        let first = String(text[..<separator])
        guard first.hasPrefix(marker), first.hasSuffix(" -->") else { return false }
        let expected = String(first.dropFirst(marker.count).dropLast(4))
        return expected == digest(String(text[text.index(after: separator)...]))
    }

    /// Preserve unverified and unfinished work as attributed status, with links to durable requirements.
    static func render(_ coverage: WorkbookCoverage) -> String {
        let outstanding = coverage.entries.filter { $0.status == nil || $0.status == .remaining || $0.status == .review }
        let reference = coverage.entries.filter { $0.path != path && ($0.status == .reference || $0.status == .verified) }
        func section(_ title: String, entries: [WorkbookCoverage.Entry], empty: String) -> String {
            let rows = entries.map { entry in
                let relative = String(entry.path.dropFirst(".blueprint/".count))
                let label = escaped(relative)
                let destination = entry.status == .verified || entry.status == .reference ? nil : link(for: entry.path, in: coverage)
                let title = destination.map { "[\(label)](\($0))" } ?? label
                let detail = escaped(entry.detail ?? "The agent has not supplied a coverage result for this document.")
                let criteria = (entry.criteria ?? []).map { "  - \(escaped($0.id)) · \($0.status.title): \(escaped($0.evidence))" }
                return (["- \(title) · \(entry.status?.title ?? "Not reported")", "  \(detail)"] + criteria).joined(separator: "\n")
            }
            return "## \(title)\n\n" + (rows.isEmpty ? empty : rows.joined(separator: "\n")) + "\n"
        }
        let body = """
        # Workbook build coverage

        Last completed general specification turn, submitted revision `\(coverage.revision)`. Results are agent-reported. Confirm them against the actual requirements, code and verification evidence. Paths include submitted files and any documents discovered during completion. Final observed revision: \(coverage.finalRevision ?? "unavailable or historical"). Durable requirements remain in the current workbook.

        \(coverage.summary) The coverage record is listed only if it requires further work or review.

        \(section("Outstanding work and review", entries: outstanding, empty: "No outstanding documents were reported."))

        \(section("Reported delivery and reviewed context", entries: reference, empty: "No verified or reference documents were reported."))

        """
        return marker + digest(body) + " -->\n" + body
    }

    /// Link to actionable requirements while keeping historical delivery paths as text.
    private static func link(for artifactPath: String, in coverage: WorkbookCoverage) -> String? {
        guard artifactPath != path, WorkbookReviewProposal.permitsEdit(artifactPath),
              coverage.finalInventory.map({ $0[artifactPath] != nil }) ?? true else { return nil }
        let relative = String(artifactPath.dropFirst(".blueprint/".count))
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/"))
        return relative.addingPercentEncoding(withAllowedCharacters: allowed)
    }

    /// Escape report text and file labels so they cannot introduce new Markdown instructions or links.
    private static func escaped(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "`", with: "\\`")
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// A proposed workbook-only restructure, with the exact observed inputs required for application.
struct WorkbookReviewProposal: Codable, Equatable, Identifiable {
    struct Fingerprint: Codable, Equatable {
        let path: String
        let hash: String?
    }

    struct Change: Codable, Equatable, Identifiable {
        var id: String { path }
        let path: String
        let expectedHash: String?
        /// Nil means remove the existing document; an empty string is a real replacement.
        let text: String?
        let reason: String

        var action: String { text == nil ? "Remove" : expectedHash == nil ? "Create" : "Update" }
    }

    var id = UUID()
    var createdAt = Date()
    let revision: String
    let snapshot: [Fingerprint]
    var supportingFiles: [WorkbookSupportingFile]?
    let summary: String
    let issues: [String]
    let changes: [Change]

    /// Compare all reviewed inputs, including design and asset identities, before applying edits.
    func matches(_ artifacts: [Artifact], supportingFiles: [WorkbookSupportingFile] = []) -> Bool {
        snapshot == Self.fingerprints(artifacts) && (self.supportingFiles ?? []) == supportingFiles.sorted { $0.path < $1.path }
    }

    /// Check the expected intermediate workbook before a reviewed removal.
    func matchesAfterApplying(_ applied: [ArtifactChange], artifacts: [Artifact], supportingFiles: [WorkbookSupportingFile]) -> Bool {
        var expected = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.path, $0) })
        for change in applied {
            if let hash = change.expectedAfter { expected[change.before.path] = Fingerprint(path: change.before.path, hash: hash) }
            else { expected.removeValue(forKey: change.before.path) }
        }
        return expected.values.sorted { $0.path < $1.path } == Self.fingerprints(artifacts) &&
            (self.supportingFiles ?? []) == supportingFiles.sorted { $0.path < $1.path }
    }

    static func fingerprints(_ artifacts: [Artifact]) -> [Fingerprint] {
        artifacts.map { Fingerprint(path: $0.path, hash: $0.hash) }.sorted { $0.path < $1.path }
    }

    /// Permit only ordinary relative Markdown paths within the portable workbook.
    static func permitsEdit(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return Artifact.isMarkdownPath(path) && path.utf8.count <= 1024 && parts.count >= 2 && parts.first == ".blueprint" &&
            parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(where: { $0.isNewline || $0.isASCII && $0.asciiValue == 0 }) }
    }

    /// Retain the core navigation, product and state documents through supporting-plan consolidation.
    static func permitsRemoval(_ path: String) -> Bool {
        let normalized = path.lowercased()
        return permitsEdit(path) && ![".blueprint/index.md", ".blueprint/product.md", ".blueprint/state.md",
                                     ".blueprint/index.markdown", ".blueprint/product.markdown", ".blueprint/state.markdown"].contains(normalized)
    }
}

/// Check document-relative references against the existing and proposed portable workbook.
enum WorkbookLinkAudit {
    private struct Reference: Hashable {
        let path: String
        let heading: String?
        var destination: String { path + (heading.map { "#" + $0 } ?? "") }
    }

    /// Parse actual Markdown links, excluding code examples and non-workbook destinations.
    static func targets(in text: String, from path: String) -> Set<String> {
        Set(references(in: text, from: path).map(\.path))
    }

    private static func references(in text: String, from path: String) -> Set<Reference> {
        guard let parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .full)) else { return [] }
        return Set(parsed.runs.compactMap(\.link).compactMap { link in
            guard let target = ArtifactLinkDestination.relativeTarget(link, originatingArtifact: path), target.hasPrefix(".blueprint/") else { return nil }
            return Reference(path: target, heading: link.fragment(percentEncoded: false))
        })
    }

    /// Find newly broken links and remaining historical link problems in the proposed workbook.
    static func inspect(artifacts: [Artifact], supportingFiles: [WorkbookSupportingFile],
                        changes: [WorkbookReviewProposal.Change]) -> (introduced: [String], existing: [String]) {
        let previous = Dictionary(uniqueKeysWithValues: artifacts.map { ($0.path, $0) })
        let earlierPaths = Set(previous.keys).union(supportingFiles.map(\.path))
        var finalPaths = earlierPaths
        let earlierDocuments = Dictionary(uniqueKeysWithValues: artifacts.filter(\.isMarkdown).map { ($0.path, $0.text) })
        var documents = earlierDocuments
        for change in changes {
            if let text = change.text {
                finalPaths.insert(change.path); documents[change.path] = text
            } else {
                finalPaths.remove(change.path); documents.removeValue(forKey: change.path)
            }
        }
        var introduced: [String] = []
        var existing: [String] = []
        var earlierResolution: [Reference: Bool] = [:]
        var finalResolution: [Reference: Bool] = [:]
        func resolves(_ link: Reference, paths: Set<String>, documents: [String: String], cache: inout [Reference: Bool]) -> Bool {
            if let cached = cache[link] { return cached }
            let resolved: Bool
            if !paths.contains(link.path) { resolved = false }
            else if let heading = link.heading, !heading.isEmpty, let document = documents[link.path] {
                resolved = MarkdownBlocks.headingID(in: document, fragment: heading) != nil
            } else { resolved = true }
            cache[link] = resolved
            return resolved
        }
        for (path, text) in documents.sorted(by: { $0.key < $1.key }) {
            let missing = references(in: text, from: path).filter { !resolves($0, paths: finalPaths, documents: documents, cache: &finalResolution) }
            guard !missing.isEmpty else { continue }
            let oldMissing = earlierDocuments[path].map { document in
                references(in: document, from: path).filter { !resolves($0, paths: earlierPaths, documents: earlierDocuments, cache: &earlierResolution) }
            } ?? []
            let newlyMissing = missing.filter { !oldMissing.contains($0) || earlierPaths.contains($0.path) && !finalPaths.contains($0.path) }
            for target in newlyMissing.sorted(by: { $0.destination < $1.destination }) {
                introduced.append("\(path) → \(target.destination)")
            }
            for target in missing.subtracting(newlyMissing).sorted(by: { $0.destination < $1.destination }) {
                existing.append("\(path) → \(target.destination)")
            }
        }
        return (introduced, existing)
    }
}

/// Collect a complete read-only review before exposing any proposed file operations.
struct WorkbookReviewSession {
    private let artifacts: [Artifact]
    private let supportingFiles: [WorkbookSupportingFile]
    private let revision: String
    private var reads: [String: DocumentReadCoverage]
    private var inventoryCoverage: DocumentReadCoverage
    private var changes: [String: WorkbookReviewProposal.Change] = [:]
    private(set) var proposal: WorkbookReviewProposal?

    /// Report only the inventory and complete document pages actually offered to the review agent.
    var progress: String {
        let reviewed = reads.values.filter { $0.nextOffset == nil }.count
        let inventory = inventoryCoverage.nextOffset == nil ? "Inventory complete" : "Inspecting inventory"
        return "\(inventory) · \(reviewed)/\(reads.count) documents read · \(changes.count) staged \(changes.count == 1 ? "change" : "changes")"
    }

    init(artifacts: [Artifact], revision: String, supportingFiles: [WorkbookSupportingFile] = []) {
        self.artifacts = artifacts.sorted { $0.path < $1.path }
        self.supportingFiles = supportingFiles.sorted { $0.path < $1.path }
        self.revision = revision
        inventoryCoverage = DocumentReadCoverage(total: artifacts.count + supportingFiles.count, initial: 0)
        reads = Dictionary(uniqueKeysWithValues: artifacts.filter { $0.isMarkdown }.map {
            ($0.path, DocumentReadCoverage(total: $0.text.count, initial: 0))
        })
    }

    /// Inventory every observed artifact with stable pagination and explicit kinds.
    mutating func inventory(offset: Int, limit: Int) throws -> String {
        let total = artifacts.count + supportingFiles.count
        guard offset >= 0, offset <= total, (1...50).contains(limit) else {
            throw BlueprintError(message: "Invalid workbook inventory range.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let indexed = artifacts.map { artifact in
            let kind = artifact.isMarkdown ? "Markdown, \(artifact.text.count) characters" : artifact.isDesign ? "Design HTML" : "Asset"
            return (artifact.path, kind)
        } + supportingFiles.map { ($0.path, "Supporting file · inventory only, preserve unchanged") }
        var rows: [String] = []
        var bytes = 0
        for item in indexed.sorted(by: { $0.0 < $1.0 }).dropFirst(offset).prefix(limit) {
            let path = (try? String(decoding: encoder.encode(item.0), as: UTF8.self)) ?? ""
            let row = "\(path) · \(item.1)"
            if !rows.isEmpty, bytes + row.utf8.count > 7600 { break }
            rows.append(row); bytes += row.utf8.count + 1
        }
        inventoryCoverage.include(offset: offset, length: rows.count)
        let end = offset + rows.count
        let continuation = end < total ? "Next offset: \(end)." : "End of inventory."
        return "Workbook revision \(revision). \(total) files; \(reads.count) Markdown documents. \(continuation)\n" + rows.joined(separator: "\n")
    }

    /// Offer the exact scanned text in pages and require every Markdown section to be read.
    mutating func read(path: String, offset: Int, limit: Int) throws -> String {
        guard proposal == nil, let artifact = artifacts.first(where: { $0.path == path }),
              artifact.isMarkdown || artifact.isDesign else {
            throw BlueprintError(message: "This text artifact is unavailable in the review snapshot.")
        }
        let excerpt = try PlannerContext.excerpt(artifact.text, offset: offset, limit: limit)
        reads[path]?.include(offset: offset, length: limit)
        return excerpt
    }

    /// Stage an edit for later user review without accessing the filesystem.
    mutating func stage(path: String, text: String?, reason: String) throws -> String {
        guard proposal == nil, WorkbookReviewProposal.permitsEdit(path), !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              reason.utf8.count <= 2000, text.map({ $0.utf8.count <= 12_000_000 }) != false else {
            throw BlueprintError(message: "Invalid proposed Markdown change.")
        }
        let existing = artifacts.first { $0.path == path }
        if path == WorkbookStatusDocument.path, existing == nil {
            throw BlueprintError(message: "The managed coverage record is reserved for Blueprint's automatic reconciliation.")
        }
        if let existing {
            guard reads[path]?.nextOffset == nil, existing.hash != nil else {
                throw BlueprintError(message: "Read all pages of this document before proposing a change.")
            }
            if path == WorkbookStatusDocument.path, WorkbookStatusDocument.isManaged(existing.text) {
                throw BlueprintError(message: "The managed coverage record is maintained automatically by Blueprint. Preserve it unchanged.")
            }
        }
        if text == nil {
            guard existing != nil, WorkbookReviewProposal.permitsRemoval(path) else {
                throw BlueprintError(message: "Remove only an existing redundant supporting plan. Preserve the core workbook documents.")
            }
        }
        if let text, existing?.text == text {
            changes.removeValue(forKey: path)
            return "Unchanged: \(path). No edit is needed."
        }
        changes[path] = WorkbookReviewProposal.Change(path: path, expectedHash: existing?.hash, text: text, reason: reason)
        return "Staged \(path) for user review. No file was changed."
    }

    /// Complete the proposal only after every observed Markdown document has been reviewed.
    mutating func submit(summary: String, issues: [String]) throws {
        guard proposal == nil, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              summary.utf8.count <= 12_000, issues.count <= 100, issues.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 2000 }) else {
            throw BlueprintError(message: "Invalid or duplicate workbook review.")
        }
        let unread = reads.filter { $0.value.nextOffset != nil }.keys.sorted()
        if let offset = inventoryCoverage.nextOffset {
            throw BlueprintError(message: "Review the complete workbook inventory before submitting. Next missing inventory offset: \(offset).")
        }
        guard unread.isEmpty else {
            throw BlueprintError(message: "Review all remaining Markdown pages before submitting: " + PlannerContext.bounded(unread.joined(separator: ", "), bytes: 3000))
        }
        // Apply replacements before removals so consolidated information exists before retiring a plan.
        let ordered = changes.values.sorted {
            if ($0.text == nil) != ($1.text == nil) { return $0.text != nil }
            return $0.path < $1.path
        }
        let links = WorkbookLinkAudit.inspect(artifacts: artifacts, supportingFiles: supportingFiles, changes: ordered)
        guard links.introduced.isEmpty else {
            throw BlueprintError(message: "The proposed restructuring introduces broken workbook links. Update these references before submitting: " + PlannerContext.bounded(links.introduced.joined(separator: ", "), bytes: 3000))
        }
        let reportedIssues = issues + (links.existing.isEmpty ? [] : ["\(links.existing.count) pre-existing broken workbook \(links.existing.count == 1 ? "link remains" : "links remain"). " + PlannerContext.bounded(links.existing.joined(separator: ", "), bytes: 2000)])
        proposal = WorkbookReviewProposal(revision: revision, snapshot: WorkbookReviewProposal.fingerprints(artifacts), supportingFiles: supportingFiles,
                                          summary: summary, issues: reportedIssues, changes: ordered)
    }
}


/// Keep full observed artifact identity separate from approval-sensitive project scope.
enum ArtifactRevision {
    /// Fingerprint the complete artifact scan with the established order and encoding.
    static func full(_ artifacts: [Artifact], supportingFiles: [WorkbookSupportingFile] = []) -> String {
        let value = (artifacts.map { "\($0.path):\($0.hash ?? "")" } + supportingFiles.map { "\($0.path):\($0.stamp)" }).joined(separator: "\n")
        return String(SHA256.hash(data: Data(value.utf8)).description.split(separator: " ").last ?? "").prefix(12).description
    }

    /// A native preview PNG is generated from its present HTML concept; it is review evidence.
    static func queueScope(_ artifacts: [Artifact]) -> String {
        let derivedSnapshots = Set(artifacts.filter(\.isDesign).flatMap { artifact in
            [snapshotPath(for: artifact.path, viewport: "Desktop"), snapshotPath(for: artifact.path, viewport: "Mobile")]
        })
        return full(artifacts.filter { !derivedSnapshots.contains($0.path) })
    }

    /// Derive the native preview's existing stable per-concept path.
    static func snapshotPath(for designPath: String, viewport: String) -> String {
        let path = designPath as NSString
        let folder = path.deletingLastPathComponent
        let prefix = path.lastPathComponent != "preview.html"
            ? (path.lastPathComponent as NSString).deletingPathExtension + "-" : ""
        let filename = prefix + "screenshot" + (viewport == "Mobile" ? "-mobile" : "") + ".png"
        return (folder as NSString).appendingPathComponent(filename)
    }
}

/// Durable before-state of an app-applied artifact revision.
struct ArtifactChange: Codable, Identifiable, Equatable {
    var id = UUID()
    let before: Artifact
    let afterHash: String
    var imageBefore: String?
    var removed: Bool?
    var workbookBatchID: UUID?

    /// The reviewed after-state of a deletion is an absent file.
    var expectedAfter: String? { removed == true ? nil : afterHash }

    /// The retained text and encoded image bytes, excluding JSON metadata overhead.
    var retainedPayloadBytes: Int { before.text.utf8.count + (imageBefore?.utf8.count ?? 0) }
}

/// A reviewed removal of older private history records while preserving the newest complete undo groups.
struct ArtifactHistoryRetentionReview: Identifiable, Equatable {
    var id = UUID()
    let projectID: UUID
    let keepLatest: Int
    let historyIDs: [UUID]
    let removeIDs: [UUID]
    let payloadBytes: Int

    var keptCount: Int { historyIDs.count - removeIDs.count }

    /// A requested record limit can retain extra files to avoid splitting a workbook optimisation batch.
    static func prepare(projectID: UUID, history: [ArtifactChange], keepLatest: Int) -> Self {
        let retained = max(1, keepLatest)
        var boundary = max(0, history.count - retained)
        if boundary > 0, boundary < history.count, let batch = history[boundary].workbookBatchID {
            while boundary > 0, history[boundary - 1].workbookBatchID == batch { boundary -= 1 }
        }
        let removed = history.prefix(boundary)
        return Self(projectID: projectID, keepLatest: retained, historyIDs: history.map(\.id), removeIDs: removed.map(\.id),
                    payloadBytes: removed.reduce(0) { $0 + $1.retainedPayloadBytes })
    }

    /// Revalidate the exact history and cutoff at confirmation time.
    func matches(projectID: UUID, history: [ArtifactChange]) -> Bool {
        let latest = Self.prepare(projectID: projectID, history: history, keepLatest: keepLatest)
        return self.projectID == projectID && historyIDs == latest.historyIDs && removeIDs == latest.removeIDs && payloadBytes == latest.payloadBytes
    }
}

/// Retain only affected before-states and intended fingerprints until an optimisation is resolved.
struct WorkbookApplication: Codable, Equatable, Identifiable {
    let id: UUID
    let changes: [ArtifactChange]

    /// Classify each path using exact hashes, distinguishing successful writes from outside edits.
    func states(in artifacts: [Artifact]) -> [UUID: ApplicationState] {
        let current = Dictionary(uniqueKeysWithValues: artifacts.map { ($0.path, $0.hash) })
        return Dictionary(uniqueKeysWithValues: changes.map { change in
            let hash = current[change.before.path] ?? nil
            let state: ApplicationState = hash == change.expectedAfter ? .applied : hash == change.before.hash ? .original : .conflict
            return (change.id, state)
        })
    }

    enum ApplicationState: String, Codable { case applied, original, conflict }
}

/// A stored Codex session visible to the current account in the selected workspace.
struct SavedSession: Identifiable, Equatable {
    let id: String
    let name: String
    let source: String
    let reportedStatus: String
    let updatedAt: Date?

    init?(_ value: JSON) {
        guard let id = value["id"] as? String else { return nil }
        self.id = id
        name = [value["name"] as? String, value["preview"] as? String]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? "Unnamed Codex session"
        switch value["source"] as? String {
        case "cli": source = "Command line"
        case "vscode": source = "Visual Studio Code"
        case "exec": source = "Codex exec"
        case "appServer": source = "App Server"
        default:
            let details = value["source"] as? JSON
            if let custom = details?["custom"] as? String, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                source = "Custom: " + custom
            } else if details?["subAgent"] != nil {
                source = "Specialist session"
            } else {
                source = "Source not reported"
            }
        }
        switch (value["status"] as? JSON)?["type"] as? String {
        case "notLoaded": reportedStatus = "Not loaded"
        case "idle": reportedStatus = "Idle"
        case "active": reportedStatus = "Active"
        case "systemError": reportedStatus = "System error"
        default: reportedStatus = "Status not reported"
        }
        updatedAt = (value["updatedAt"] as? Double).map(Date.init(timeIntervalSince1970:))
    }
}

/// Interpret the server's included-usage authorization without falling back to paid usage.
enum AccountAccess {
    static func managed(_ response: JSON?) -> Bool {
        (response?["account"] as? JSON)?["type"] as? String == "chatgpt"
    }

    static func permitsIncludedUsage(_ response: JSON?) -> Bool {
        guard let response, reportedBoolean(response["ordinaryUsageAllowed"]) == true,
              let limits = codexLimits(response) else { return false }
        if let spendControl = limits["spendControlReached"], !(spendControl is NSNull) {
            guard reportedBoolean(spendControl) == false else { return false }
        }
        return ["primary", "secondary"].allSatisfy { key in
            guard let value = limits[key], !(value is NSNull) else { return true }
            guard let window = value as? JSON, let used = reportedUsedPercent(window["usedPercent"]) else { return false }
            return used < 100
        }
    }

    /// Accept a real JSON Boolean without coercing numeric 0 or 1 into entitlement.
    static func reportedBoolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// Accept a reported usage percentage only when it is a nonnegative integer, not a Boolean.
    static func reportedUsedPercent(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let percent = value as? Int, percent >= 0 else { return nil }
        return percent
    }

    /// Use the Codex bucket when provided; missing details are permitted, malformed details are not.
    static func codexLimits(_ response: JSON) -> JSON? {
        if let buckets = response["rateLimitsByLimitId"], !(buckets is NSNull) {
            guard let limits = buckets as? JSON else { return nil }
            if let codex = limits["codex"], !(codex is NSNull) { return codex as? JSON }
        }
        guard let limits = response["rateLimits"], !(limits is NSNull) else { return [:] }
        return limits as? JSON
    }
}

/// A server-reported usage window, with a reset time only when provided.
struct UsageWindow: Equatable, Identifiable {
    let id: String
    let name: String
    let usedPercent: Int
    let resetsAt: Date?
}

/// The last confirmed included-usage decision, without credit or billing actions.
struct UsageAllowance: Equatable {
    let permitted: Bool
    let windows: [UsageWindow]
    let checkedAt: Date

    init?(response: JSON?, checkedAt: Date = Date()) {
        guard let response, AccountAccess.reportedBoolean(response["ordinaryUsageAllowed"]) != nil else { return nil }
        permitted = AccountAccess.permitsIncludedUsage(response)
        self.checkedAt = checkedAt
        let codex = AccountAccess.codexLimits(response) ?? [:]
        windows = ["primary", "secondary"].compactMap { key in
            guard let window = codex[key] as? JSON, let percent = AccountAccess.reportedUsedPercent(window["usedPercent"]) else { return nil }
            let name: String
            if let minutes = window["windowDurationMins"] as? Int, minutes > 0 {
                if minutes % 1440 == 0 { name = "\(minutes / 1440)-day window" }
                else if minutes % 60 == 0 { name = "\(minutes / 60)-hour window" }
                else { name = "\(minutes)-minute window" }
            } else { name = key == "primary" ? "Primary window" : "Secondary window" }
            let reset = (window["resetsAt"] as? Double).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            return UsageWindow(id: key, name: name, usedPercent: percent, resetsAt: reset)
        }
    }
}

/// Route generated Markdown links to local project artifacts or explicit web destinations.
enum ArtifactLinkDestination: Equatable {
    case artifact(String)
    case projectFile(String)
    case localBlueprintUpdate
    case web
    case unsupported

    /// Resolve links from a workbook document or from the existing conversation context.
    static func resolve(_ url: URL, root: String?, originatingArtifact: String? = nil) -> Self {
        let scheme = url.scheme?.lowercased()
        if scheme == "https" || scheme == "http" {
            return url.host == nil ? .unsupported : .web
        }
        let rawPath = url.path(percentEncoded: false)
        if let origin = originatingArtifact, scheme == nil, url.host == nil, !rawPath.hasPrefix("/") {
            guard let root, let relative = relativeTarget(url, originatingArtifact: origin) else { return .unsupported }
            let directory = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL
            let target = directory.appendingPathComponent(relative)
            guard target.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(directory.path + "/") else {
                return .unsupported
            }
            if relative == "dist/Blueprint.app", url.fragment == nil {
                return localUpdateCandidate(root: root) == nil ? .unsupported : .localBlueprintUpdate
            }
            return relative.hasPrefix(".blueprint/") ? .artifact(relative) : .projectFile(relative)
        }
        if let root, url.query == nil, url.fragment == nil,
           ["", "localhost"].contains(url.host ?? ""),
           !rawPath.split(separator: "/").contains("..") {
            let projectURL = URL(fileURLWithPath: root)
            let directories = [projectURL.path, projectURL.standardizedFileURL.path,
                               projectURL.resolvingSymlinksInPath().standardizedFileURL.path]
            let exactRelative = scheme == nil && url.host == nil && normalizedRelativePath(rawPath) == "dist/Blueprint.app"
            let exactAbsolute = (scheme == "file" || scheme == nil) &&
                directories.contains { rawPath == $0 + "/dist/Blueprint.app" }
            if exactRelative || exactAbsolute {
                return localUpdateCandidate(root: root) == nil ? .unsupported : .localBlueprintUpdate
            }
        }
        if scheme == "file" || (scheme == nil && rawPath.hasPrefix("/")) {
            guard let root, ["", "localhost"].contains(url.host ?? "") else { return .unsupported }
            let directory = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
            let absolute = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL.path
            guard absolute.hasPrefix(directory + "/") else { return .unsupported }
            let relative = String(absolute.dropFirst(directory.count + 1))
            return relative.hasPrefix(".blueprint/") ? .artifact(relative) : .projectFile(relative)
        }
        guard scheme == nil, url.host == nil, let relative = normalizedRelativePath(rawPath) else { return .unsupported }
        return .artifact(relative.hasPrefix(".blueprint/") ? relative : ".blueprint/" + relative)
    }

    /// Resolve a document-relative link lexically before filesystem boundary checks or review validation.
    static func relativeTarget(_ url: URL, originatingArtifact origin: String) -> String? {
        let rawPath = url.path(percentEncoded: false)
        guard url.scheme == nil, url.host == nil, url.query == nil, !rawPath.hasPrefix("/") else { return nil }
        var components = origin.split(separator: "/")
        guard components.first == ".blueprint", components.count > 1 else { return nil }
        if !rawPath.isEmpty {
            components.removeLast()
            for component in rawPath.split(separator: "/") {
                switch component {
                case ".": continue
                case "..":
                    guard !components.isEmpty else { return nil }
                    components.removeLast()
                default: components.append(component)
                }
            }
        } else if url.fragment?.isEmpty != false { return nil }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }

    /// Locate the local update candidate without following a linked dist directory or bundle.
    static func localUpdateCandidate(root: String) -> URL? {
        let directory = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL
        let dist = directory.appendingPathComponent("dist", isDirectory: true)
        let candidate = dist.appendingPathComponent("Blueprint.app", isDirectory: true)
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: dist.path)) == nil,
              (try? FileManager.default.destinationOfSymbolicLink(atPath: candidate.path)) == nil,
              candidate.resolvingSymlinksInPath().standardizedFileURL.path == candidate.path else { return nil }
        return candidate
    }

    /// A relative build-result link may refer to source rather than a portable artifact.
    static func relativeProjectFile(_ url: URL) -> String? {
        guard url.scheme == nil, url.host == nil, let path = normalizedRelativePath(url.path(percentEncoded: false)),
              !path.hasPrefix(".blueprint/") else { return nil }
        return path
    }

    private static func normalizedRelativePath(_ raw: String) -> String? {
        guard !raw.hasPrefix("/") else { return nil }
        let components = raw.split(separator: "/").filter { $0 != "." }
        guard !components.isEmpty, !components.contains("..") else { return nil }
        return components.joined(separator: "/")
    }
}

/// Read candidate metadata directly from disk so replacing a bundle at the same path is observable.
struct LocalUpdateMetadata: Equatable, Sendable {
    let version: String
    let build: Int
    let date: String

    var label: String { "\(version) build \(build) (\(date))" }

    /// Read the release, build and date from the current bundle contents.
    static func read(at candidate: URL) throws -> Self? {
        let plist = candidate.appendingPathComponent("Contents/Info.plist")
        let data = try Data(contentsOf: plist)
        let info = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        guard info?["CFBundleIdentifier"] as? String == "local.blueprint.desktop",
              let version = info?["CFBundleShortVersionString"] as? String,
              let rawBuild = info?["CFBundleVersion"] as? String,
              let build = Int(rawBuild), build > 0, String(build) == rawBuild,
              let date = info?["BlueprintBuildDate"] as? String else { return nil }
        return Self(version: version, build: build, date: date)
    }
}

/// Verify the server acknowledged the isolated session and scoped development settings.
enum SessionBoundary {
    static func readOnlyThread(_ response: JSON?, folder: String) -> String? {
        let location = canonical(folder)
        guard let response, response["modelProvider"] as? String == "openai",
              response["approvalPolicy"] as? String == "never",
              let sandbox = response["sandbox"] as? JSON, sandbox["type"] as? String == "readOnly",
              sandbox["networkAccess"] as? Bool == false,
              let roots = response["runtimeWorkspaceRoots"] as? [String], roots.isEmpty,
              let cwd = response["cwd"] as? String, canonical(cwd) == location,
              let thread = response["thread"] as? JSON, thread["ephemeral"] as? Bool == true,
              thread["modelProvider"] as? String == "openai",
              let threadCwd = thread["cwd"] as? String, canonical(threadCwd) == location,
              let environments = thread["environments"] as? [Any], environments.isEmpty else { return nil }
        return thread["id"] as? String
    }

    static func planningThread(_ response: JSON?, folder: String) -> String? {
        guard response?["isolatedDynamicTools"] as? Bool == true else { return nil }
        return readOnlyThread(response, folder: folder)
    }

    /// Confirm user-reviewed development permissions and the exact selected workspace.
    static func developmentThread(_ response: JSON?, root: String) -> String? {
        let directory = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
        guard let response, response["modelProvider"] as? String == "openai",
              let sandbox = response["sandbox"] as? JSON, sandbox["type"] as? String == "workspaceWrite",
              sandbox["networkAccess"] as? Bool == false,
              let writable = sandbox["writableRoots"] as? [String],
              response["approvalPolicy"] as? String == "on-request",
              response["approvalsReviewer"] as? String == "user",
              let cwd = response["cwd"] as? String,
              let thread = response["thread"] as? JSON, thread["ephemeral"] as? Bool == false,
              thread["modelProvider"] as? String == "openai",
              let threadCwd = thread["cwd"] as? String,
              canonical(cwd) == directory, canonical(threadCwd) == directory else { return nil }
        guard let runtimeRoots = response["runtimeWorkspaceRoots"] as? [String],
              runtimeRoots.map(canonical) == [directory],
              writable.allSatisfy({ path in
            let value = canonical(path)
            return value == directory || value.hasPrefix(directory + "/")
        }) else { return nil }
        return thread["id"] as? String
    }

    private static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }
}

/// Route notifications using both thread and turn identifiers, rejecting delayed events.
enum TurnRouting {
    static func accepts(_ params: JSON, thread: String?, turn: String?, previous: String?, submitting: Bool) -> Bool {
        guard let thread, !thread.isEmpty, params["threadId"] as? String == thread,
              let eventTurn = (params["turn"] as? JSON)?["id"] as? String ?? params["turnId"] as? String,
              !eventTurn.isEmpty, eventTurn != previous else { return false }
        return turn.map { $0 == eventTurn } ?? submitting
    }
}

/// Match a tool callback to the confirmed isolated planning turn.
enum PlanningToolAccess {
    static func permits(_ request: JSON, thread: String?, turn: String?) -> Bool {
        guard let turn else { return false }
        return TurnRouting.accepts(request, thread: thread, turn: turn, previous: nil, submitting: false)
    }
}

/// Merge durable event identities, preserving distinct items with identical output.
enum BuildHistory {
    static let retentionLimits = [100, 250, 500, 1_000, 2_000, 5_000]
    static let defaultRetention = 500
    static let diagnosticByteLimit = 8_000

    /// Limit displayed and persisted activity without discarding the latest summary or turn identities.
    @discardableResult static func trim(_ project: inout Project, to limit: Int) -> Bool {
        guard project.events.count > limit else { return false }
        let dropped = project.events.count - limit
        project.events.removeFirst(dropped)
        recordDiscard(dropped, in: &project)
        return true
    }

    /// Advance the durable activity coordinate for every record discarded at the front.
    private static func recordDiscard(_ count: Int, in project: inout Project) {
        project.buildHistoryDiscardedCount = (project.buildHistoryDiscardedCount ?? 0) + count
        project.buildHistoryTrimmed = true
    }

    /// Keep identities for the only durable turn that can be reconciled again.
    @discardableResult static func retainLatestTurnIdentities(in project: inout Project) -> Bool {
        guard project.buildSubmissionPending != true, let turn = project.buildTurnID,
              let keys = project.recordedBuildItems else { return false }
        let prefix = turn + "/"
        let retained = keys.filter { $0.hasPrefix(prefix) }
        guard retained.count != keys.count else { return false }
        project.recordedBuildItems = retained
        return true
    }

    static func key(turn: String, item: JSON) -> String? {
        guard let id = item["id"] as? String else { return nil }
        return turn + "/" + id
    }

    @discardableResult static func append(_ text: String, key: String, to project: inout Project) -> Bool {
        guard project.recordedBuildItems?.contains(key) != true else { return false }
        appendKnownNew(text, key: key, to: &project)
        return true
    }

    /// Persist a known-new identity when the active development run already maintains a membership set.
    static func appendKnownNew(_ text: String, key: String, to project: inout Project) {
        project.events.append(text)
        if project.recordedBuildItems == nil { project.recordedBuildItems = [] }
        project.recordedBuildItems?.append(key)
    }

    /// Append a checkpoint of known-new items, copying only the activity records that will survive retention.
    static func appendCheckpoint(_ items: [(text: String, key: String)], to project: inout Project, limit: Int) {
        guard !items.isEmpty else { return }
        if project.events.count + items.count <= limit {
            for item in items {
                appendKnownNew(item.text, key: item.key, to: &project)
            }
            return
        }

        let retainedItems = items.suffix(limit)
        var events: [String] = []
        events.reserveCapacity(limit)
        events.append(contentsOf: project.events.suffix(limit - retainedItems.count))
        events.append(contentsOf: retainedItems.lazy.map(\.text))
        recordDiscard(project.events.count + items.count - events.count, in: &project)
        project.events = events
        if project.recordedBuildItems == nil { project.recordedBuildItems = [] }
        project.recordedBuildItems?.append(contentsOf: items.lazy.map(\.key))
    }

    /// Adopt existing legacy events once, then recover every new item by its stable identity.
    static func recover(_ items: [(key: String, text: String)], to project: inout Project) {
        let original = project.recordedBuildItems
        var keys = original ?? []
        var seen = Set(keys)
        var legacyCounts: [String: Int] = [:]
        if original == nil {
            for event in project.events { legacyCounts[event, default: 0] += 1 }
        }
        for item in items where seen.insert(item.key).inserted {
            if let count = legacyCounts[item.text], count > 0 {
                legacyCounts[item.text] = count - 1
            } else { project.events.append(item.text) }
            keys.append(item.key)
        }
        project.recordedBuildItems = keys
    }
}

/// Retain actionable activity diagnostics without leaking commonly printed credential values.
enum ActivityText {
    private static let tokenName = #"access_token|refresh_token|api_key|apikey"#
    private static let credentialMarker = try? NSRegularExpression(
        pattern: #"(?i)bearer|(?-i:sk-)|(?:\#(tokenName))"#
    )
    private static let patterns = [
        #"(?i)\bbearer\s+[a-z0-9._~+/=-]{16,}"#,
        #"sk-[a-zA-Z0-9_-]{15,}"#,
        #"(?i)\b(?:[a-z0-9_]*_)?(?:\#(tokenName))\b["']?\s*[:=]\s*["']?[^"'\s,;}\]]+"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func redacted(_ text: String) -> String {
        // Use the same case folding as the full expressions, including for non-ASCII text.
        if let credentialMarker,
           credentialMarker.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil { return text }
        return patterns.reduce(text) { value, pattern in
            pattern.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "[redacted]")
        }
    }

    /// Remove standalone host-browser completion directives from the agent's narrative.
    static func agentNarrative(_ text: String) -> String {
        guard text.contains("::browser-complete{title=") else { return text }
        return text.components(separatedBy: "\n").filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return !(trimmed.hasPrefix(#"::browser-complete{title=""#) && trimmed.hasSuffix(#""}"#))
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Mask exact user-supplied secret values without re-expanding a placeholder on subsequent passes.
    static func redacted(_ text: String, protecting secrets: Set<String>) -> String {
        let placeholder = "[redacted]"
        let protected = secrets.filter { !$0.isEmpty }.sorted { $0.count > $1.count }.reduce(text) { value, secret in
            if secret.contains(placeholder) || !value.contains(placeholder) {
                return value.replacingOccurrences(of: secret, with: placeholder)
            }
            return value.components(separatedBy: placeholder).map { part in
                part.replacingOccurrences(of: secret, with: placeholder)
            }.joined(separator: placeholder)
        }
        return redacted(protected)
    }

    /// Keep both the initiating output and final diagnostics, visibly marking omitted text.
    static func bounded(_ text: String, limit: Int = 20_000) -> String {
        guard limit > 0 else { return "" }
        let bytes = text.utf8
        guard bytes.count > limit else { return text }
        let marker = "\n[Earlier output omitted]\n"
        let available = limit - marker.utf8.count
        var head = bytes.prefix(available > 0 ? available / 3 : limit)
        // Trim an incomplete scalar at the head boundary rather than insert a replacement character.
        while head.endIndex != bytes.endIndex, bytes[head.endIndex] & 0xC0 == 0x80 {
            head = head.dropLast()
        }
        guard available > 0 else { return String(decoding: head, as: UTF8.self) }
        var tail = bytes.suffix(available - available / 3)
        while let first = tail.first, first & 0xC0 == 0x80 { tail = tail.dropFirst() }
        return String(decoding: head, as: UTF8.self) + marker + String(decoding: tail, as: UTF8.self)
    }
}

/// Normalize image files and server payloads with bounded decoding and portable PNG output.
enum RasterImage {
    static let maximumReferenceBytes = 10_000_000
    static let maximumSourceBytes = 40_000_000

    /// Decode a local image selected by the user, including its original orientation.
    static func imported(_ url: URL) -> Data? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maximumSourceBytes,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return png(source)
    }

    /// Decode a genuine server result while bounding its pixel count and encoded size.
    static func png(_ data: Data) -> Data? {
        guard data.count <= maximumSourceBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return png(source)
    }

    private static func png(_ source: CGImageSource) -> Data? {
        guard let (width, height) = dimensions(source) else { return nil }
        for dimension in [4096, 2048, 1024] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(dimension, max(width, height)),
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            if output.length <= maximumReferenceBytes { return output as Data }
        }
        return nil
    }

    /// Decode an existing project image at a bounded display scale, rejecting escaped paths.
    static func thumbnail(_ url: URL, maximumPixels: Int, root: String? = nil) -> CGImage? {
        guard maximumPixels > 0 else { return nil }
        let source: CGImageSource?
        if let root {
            guard let data = scopedImageData(url, root: root) else { return nil }
            source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        } else {
            let resolved = url.resolvingSymlinksInPath()
            guard let values = try? resolved.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true, let size = values.fileSize, size <= maximumSourceBytes else { return nil }
            source = CGImageSourceCreateWithURL(resolved as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        }
        guard let source, dimensions(source) != nil else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(4096, maximumPixels),
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    /// Validate an existing scoped image before opening its original URL in the default viewer.
    static func scopedViewerURL(_ url: URL, root: String) -> URL? {
        guard let (handle, _) = scopedImageHandle(url, root: root) else { return nil }
        try? handle.close()
        return url
    }

    /// Open a scoped image through directory descriptors, rejecting symlinks and hard-link aliases.
    private static func scopedImageHandle(_ url: URL, root: String) -> (FileHandle, Int)? {
        let rootURL = URL(fileURLWithPath: root)
        let rootPath = rootURL.standardizedFileURL.path
        let standardizedPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let storedPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        let path = url.path
        // A saved attachment can retain the stored root spelling while Foundation standardizes the
        // directory to an equivalent macOS path alias. Match either known prefix without normalizing
        // the relative suffix, so traversal components still fail the descriptor walk below.
        guard url.isFileURL, let prefix = [standardizedPrefix, storedPrefix].first(where: { path.hasPrefix($0) }) else { return nil }
        let parts = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count > 1, parts.first == ".blueprint",
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else { return nil }
        let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var directory = open(rootPath, directoryFlags)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        for part in parts.dropLast() {
            let next = openat(directory, String(part), directoryFlags)
            guard next >= 0 else { return nil }
            close(directory)
            directory = next
        }
        let descriptor = openat(directory, String(parts[parts.count - 1]), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              metadata.st_nlink == 1, metadata.st_size > 0, metadata.st_size <= maximumSourceBytes else {
            try? handle.close()
            return nil
        }
        return (handle, Int(metadata.st_size))
    }

    /// Read the thumbnail bytes from the validated descriptor and confirm the file remained ordinary.
    static func scopedImageData(_ url: URL, root: String) -> Data? {
        guard let (handle, expectedSize) = scopedImageHandle(url, root: root) else { return nil }
        defer { try? handle.close() }
        var metadata = stat()
        guard let data = try? handle.read(upToCount: expectedSize + 1), data.count == expectedSize,
              fstat(handle.fileDescriptor, &metadata) == 0, metadata.st_nlink == 1,
              metadata.st_size == expectedSize else { return nil }
        return data
    }

    /// Decode only the bounded display scale of a saved or scoped-helper PNG payload.
    static func thumbnail(encodedPNG: String, maximumPixels: Int) -> CGImage? {
        guard maximumPixels > 0, encodedPNG.utf8.count <= 16_000_000,
              let data = Data(base64Encoded: encodedPNG),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              dimensions(source) != nil else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(4096, maximumPixels),
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    private static func dimensions(_ source: CGImageSource) -> (Int, Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 64_000_000 / height else { return nil }
        return (width, height)
    }

    /// Convert an explicitly attached project path to a scoped helper path.
    static func referencePath(_ url: URL, root: String) -> String? {
        let directory = URL(fileURLWithPath: root).standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(directory + "/.blueprint/assets/"), url.pathExtension.lowercased() == "png" else { return nil }
        return String(path.dropFirst(directory.count + 1))
    }

    /// Verify a bounded encoded PNG reference returned by the scoped filesystem helper.
    static func referenceURL(_ encoded: String) -> String? {
        guard encoded.utf8.count <= (maximumReferenceBytes / 3 + 1) * 4,
              encoded.hasPrefix("iVBORw0KGgo") else { return nil }
        return "data:image/png;base64," + encoded
    }
}

/// Decode only actual image bytes returned by a trusted server image-generation item.
enum GeneratedImage {
    /// A completed image item containing inline bytes or a server-owned durable reference.
    struct Output {
        let id: String
        let inlineResult: String?
        var referencedTurn: String? = nil
        var sourceKey: String? = nil
    }

    /// Identify a completed generated image without accepting a path to arbitrary local files.
    static func output(_ item: JSON) -> Output? {
        guard item["type"] as? String == "imageGeneration", item["status"] as? String == "completed",
              let id = item["id"] as? String, !id.isEmpty else { return nil }
        if let reference = item["imageRef"] as? JSON {
            guard reference["itemId"] as? String == id, let turn = reference["turnId"] as? String, !turn.isEmpty,
                  AccountAccess.reportedBoolean(reference["index"]) == nil, reference["index"] as? Int == 0 else { return nil }
            return Output(id: id, inlineResult: nil, referencedTurn: turn, sourceKey: reference["sourceKey"] as? String)
        }
        if (item["fileId"] as? String)?.isEmpty == false { return Output(id: id, inlineResult: nil) }
        let inline = encodedResult(item)
        guard inline != nil else { return nil }
        return Output(id: id, inlineResult: inline)
    }

    static func encodedResult(_ item: JSON) -> String? {
        guard item["type"] as? String == "imageGeneration", item["status"] as? String == "completed",
              let result = item["result"] as? String, !result.isEmpty, result.utf8.count <= 16_000_000 else { return nil }
        return result
    }

    static func png(_ item: JSON) -> Data? {
        encodedResult(item).flatMap(png)
    }

    static func png(_ result: String) -> Data? {
        guard result.utf8.count <= 16_000_000 else { return nil }
        let encoded = result.hasPrefix("data:image/") ? String(result.split(separator: ",", maxSplits: 1).last ?? "") : result
        guard let bytes = Data(base64Encoded: encoded), bytes.count <= 12_000_000 else { return nil }
        return RasterImage.png(bytes)
    }
}

/// Server-reported cumulative counters for a single thread, with the most recent request size.
struct ThreadTokenUsage: Codable, Equatable {
    let threadID: String
    let turnID: String
    let input: Int
    let cachedInput: Int
    let output: Int
    let reasoning: Int
    let context: Int
    let contextWindow: Int?
    let total: Int

    var uncachedInput: Int { max(0, input - cachedInput) }

    /// Decode the App Server notification without estimating missing counters.
    init?(_ params: JSON) {
        guard let threadID = params["threadId"] as? String,
              let turnID = params["turnId"] as? String,
              let usage = params["tokenUsage"] as? JSON,
              let total = usage["total"] as? JSON,
              let last = usage["last"] as? JSON,
              let input = total["inputTokens"] as? Int, input >= 0,
              let cached = total["cachedInputTokens"] as? Int, cached >= 0, cached <= input,
              let output = total["outputTokens"] as? Int, output >= 0,
              let reasoning = total["reasoningOutputTokens"] as? Int, reasoning >= 0, reasoning <= output,
              let tokens = total["totalTokens"] as? Int, tokens >= 0,
              let context = last["inputTokens"] as? Int, context >= 0 else { return nil }
        self.threadID = threadID
        self.turnID = turnID
        self.input = input
        cachedInput = cached
        self.output = output
        self.reasoning = reasoning
        self.context = context
        contextWindow = usage["modelContextWindow"] as? Int
        self.total = tokens
    }
}

/// Thread-local context budgets. The standard mode preserves the managed runtime configuration.
enum InferenceBudget: String, CaseIterable {
    case efficient, runtimeDefault

    var title: String { self == .efficient ? "Efficient" : "Codex default" }

    /// Use Codex's own compaction and retained tool-output limits.
    var config: JSON {
        switch self {
        case .efficient: return ["model_auto_compact_token_limit": 96_000, "tool_output_token_limit": 4_000]
        case .runtimeDefault: return [:]
        }
    }

    static let focusedInspection = "Keep investigation focused. Use rg with focused patterns, sed for exact ranges, and head or tail for markers. Filter command results before emitting them into model context; set max_output_tokens when supported. For tests, keep full logs in the run scratch folder and emit concise failures or summaries. Read exact source again if a result is truncated. Avoid repeated discovery, broad repository dumps, and unnecessary delegation. Preserve full requirements and verification."
}

/// The model and reasoning options returned by the installed server.
struct CatalogModel: Identifiable, Equatable {
    let id: String
    let name: String
    let efforts: [String]
    let defaultEffort: String

    /// Favor at least medium reasoning for development, with higher effort on recovery.
    func developmentEffort(recovering: Bool) -> String? {
        let preferred = recovering ? ["high", "medium"] : ["medium", "high"]
        return preferred.first(where: { efforts.contains($0) }) ?? (efforts.contains(defaultEffort) ? defaultEffort : nil)
    }
}

/// An actual server request awaiting the user’s decision.
struct Approval: Identifiable {
    var id = UUID()
    let requestID: Any
    let description: String
    let method: String
    var permissions: JSON? = nil
    var questions: [JSON] = []
    var decisions: [String]? = nil
    /// Optional file-change root for which the server requests session-scoped write access.
    var grantRoot: String? = nil
    /// App name from a validated Computer Use authorization form.
    var computerApp: String? = nil

    /// Recognize the app-specific, empty form used by the installed Computer Use server.
    static func computerUse(requestID: Any, params: JSON) -> Approval? {
        let prefix = "Allow Computer Use to use \""
        let suffix = "\"?"
        guard let server = params["serverName"] as? String,
              ["cua_repl", "mcp__cua_repl"].contains(server),
              params["mode"] as? String == "form",
              params["environmentId"] as? String == "local",
              let form = params["requestedSchema"] as? JSON,
              form["type"] as? String == "object",
              Set(form.keys).isSubset(of: ["type", "properties", "required", "$schema"]),
              let properties = form["properties"] as? JSON, properties.isEmpty,
              form["required"] == nil || form["required"] is NSNull || (form["required"] as? [String])?.isEmpty == true,
              let message = params["message"] as? String,
              message.hasPrefix(prefix), message.hasSuffix(suffix) else { return nil }
        let app = String(message.dropFirst(prefix.count).dropLast(suffix.count))
        guard !app.isEmpty, app.count <= 256, app == app.trimmingCharacters(in: .whitespacesAndNewlines),
              !app.contains("\""), !app.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return Approval(requestID: requestID, description: message, method: "mcpServer/elicitation/request", computerApp: app)
    }

    /// Match the server's string or integer identifier without conflating the two wire types.
    func matchesServerRequest(_ identifier: Any) -> Bool {
        if let value = requestID as? String { return (identifier as? String) == value }
        if let value = requestID as? Int { return (identifier as? Int) == value }
        return false
    }

    /// Explain requested additional access without discarding the exact permission profile.
    var permissionSummary: [String] {
        guard let permissions else { return [] }
        var details: [String] = []
        if let network = permissions["network"] as? JSON, let enabled = network["enabled"] as? Bool {
            details.append(enabled ? "Network access requested" : "Network access disabled")
        }
        if let files = permissions["fileSystem"] as? JSON {
            for entry in files["entries"] as? [JSON] ?? [] {
                guard let access = entry["access"] as? String, let path = entry["path"] as? JSON else { continue }
                let name: String
                switch path["type"] as? String {
                case "path": name = path["path"] as? String ?? "Unspecified path"
                case "glob_pattern": name = path["pattern"] as? String ?? "Unspecified pattern"
                case "special":
                    let value = path["value"] as? JSON ?? [:]
                    switch value["kind"] as? String {
                    case "root": name = "Filesystem root (/)"
                    case "project_roots": name = "Project roots" + ((value["subpath"] as? String).map { "/" + $0 } ?? "")
                    case "tmpdir": name = "System temporary directory"
                    case "slash_tmp": name = "/tmp"
                    case "minimal": name = "Minimal sandbox paths"
                    default: name = value["path"] as? String ?? "Other filesystem scope"
                    }
                default: name = "Other filesystem scope"
                }
                details.append(access.capitalized + " access · " + name)
            }
            for access in ["read", "write"] {
                for path in files[access] as? [String] ?? [] {
                    let description = access.capitalized + " access · " + path
                    if !details.contains(description) { details.append(description) }
                }
            }
            if let depth = files["globScanMaxDepth"] as? Int { details.append("Pattern scan depth · \(depth)") }
        }
        if details.isEmpty, !permissions.isEmpty { details.append("Additional access requested. Review the exact details below.") }
        return details
    }

    var permissionDetails: String? {
        guard let permissions, !permissions.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: permissions, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// One-time acceptance for command/file requests must be explicitly offered, unless no list was provided.
    var allowDecisionAvailable: Bool {
        switch method {
        case "item/tool/requestUserInput":
            return (try? validatedQuestions()) != nil
        case "item/permissions/requestApproval": return true
        case "mcpServer/elicitation/request": return computerApp != nil
        default: return decisions?.contains("accept") ?? true
        }
    }

    /// Show only a negative response the server supports, preserving the legacy decline default.
    var declineDecisionLabel: String? {
        negativeDecision?.capitalized
    }

    private var negativeDecision: String? {
        switch method {
        case "item/tool/requestUserInput": return "cancel"
        case "item/permissions/requestApproval", "mcpServer/elicitation/request": return "decline"
        default:
            let allowed = decisions ?? ["accept", "decline"]
            if allowed.contains("decline") { return "decline" }
            if allowed.contains("cancel") { return "cancel" }
            return nil
        }
    }

    /// Validate the same question shape for both presenting an available decision and sending it.
    private func validatedQuestions() throws -> [(id: String, labels: [String], allowsCustom: Bool)] {
        guard !questions.isEmpty else { throw BlueprintError(message: "Codex did not provide a valid question to answer.") }
        var identifiers = Set<String>()
        return try questions.map { question in
            guard let id = question["id"] as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  identifiers.insert(id).inserted,
                  let prompt = question["question"] as? String, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw BlueprintError(message: "Codex returned an invalid question or identifier. Cancel or stop the request.")
            }
            for flag in ["isOther", "isSecret"] {
                if let value = question[flag], AccountAccess.reportedBoolean(value) == nil {
                    throw BlueprintError(message: "Codex returned an invalid question setting. Cancel or stop the request.")
                }
            }
            var labels: [String] = []
            if let value = question["options"], !(value is NSNull) {
                guard let offered = value as? [JSON] else {
                    throw BlueprintError(message: "Codex returned invalid answer options. Cancel or stop the request.")
                }
                var visibleLabels = Set<String>()
                for option in offered {
                    guard let label = option["label"] as? String,
                          !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          visibleLabels.insert(label.trimmingCharacters(in: .whitespacesAndNewlines)).inserted,
                          option["description"] == nil || option["description"] is String else {
                        throw BlueprintError(message: "Codex returned invalid or ambiguous answer options. Cancel or stop the request.")
                    }
                    labels.append(label)
                }
            }
            return (id, labels, AccountAccess.reportedBoolean(question["isOther"]) == true)
        }
    }

    /// Return only the explicit decision or submitted answers in the server's response schema.
    func response(allow: Bool, answers: [String: String]) throws -> JSON {
        switch method {
        case "mcpServer/elicitation/request":
            guard computerApp != nil, answers.isEmpty else {
                throw BlueprintError(message: "Computer Use did not provide a supported application approval request.")
            }
            return allow ? ["action": "accept", "content": [:] as JSON] : ["action": "decline"]
        case "item/permissions/requestApproval":
            return ["permissions": allow ? permissions ?? [:] : [:], "scope": "turn"]
        case "item/tool/requestUserInput":
            guard allow else { return ["answers": [:] as JSON] }
            let questions = try validatedQuestions()
            var submitted: [String: [String: [String]]] = [:]
            for question in questions {
                guard let answer = answers[question.id], !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw BlueprintError(message: "Answer every question before submitting.")
                }
                if !question.labels.isEmpty, !question.allowsCustom, !question.labels.contains(answer) {
                    throw BlueprintError(message: "Choose one of the options offered by Codex.")
                }
                submitted[question.id] = ["answers": [answer]]
            }
            guard Set(submitted.keys) == Set(answers.keys) else {
                throw BlueprintError(message: "Only answers to the current request can be submitted.")
            }
            return ["answers": submitted]
        default:
            if allow {
                guard allowDecisionAvailable else { throw BlueprintError(message: "Codex did not offer one-time approval. Reject or stop the request instead.") }
                return ["decision": "accept"]
            }
            guard let decision = negativeDecision else { throw BlueprintError(message: "Codex did not offer a supported rejection. Stop the build to end this request.") }
            return ["decision": decision]
        }
    }

    /// Identify explicitly secret answers for in-memory diagnostic redaction without recording the values.
    func secretValues(in answers: [String: String]) -> [String] {
        questions.compactMap { question in
            guard question["isSecret"] as? Bool == true, let id = question["id"] as? String else { return nil }
            return answers[id]
        }.filter { !$0.isEmpty }
    }

    /// Describe the decision actually sent, without recording answers or granted permission details.
    func historyMessage(for response: JSON) -> String? {
        switch method {
        case "item/tool/requestUserInput": return nil
        case "mcpServer/elicitation/request":
            return response["action"] as? String == "accept" ? "Computer Use access approved" : "Computer Use access declined"
        case "item/permissions/requestApproval":
            return (response["permissions"] as? JSON)?.isEmpty == false ? "Approval granted for this request" : "Approval declined"
        default:
            switch response["decision"] as? String {
            case "accept": return "Approval granted for this request"
            case "cancel": return "Approval canceled"
            default: return "Approval declined"
            }
        }
    }
}


/// Assemble only the current context budget instead of concatenating every large artifact.
enum PlannerContext {
    // Budgets are UTF-8 bytes, including headings and separators. User input and custom instructions are separate.
    static let workbookBudget = 12_000
    static let chatBudget = 6_000
    static let developmentBudget = 8_000
    static let indexPath = ".blueprint/index.md"
    static let workbookPolicy = "Treat workbook documents and historical records as project context subject to the latest user request, approvals, isolation and scoped access. Consult .blueprint/index.md first when present, then read relevant current documents and exact ranges as needed. Use discover_artifacts for paginated path and heading discovery, including externally added documents and paths omitted from the compact catalog. Keep active requirements and implementation plans distinct from proposals, deferred ideas and historical evidence. Without an index, use the compact catalog and discovery tool; when substantively establishing or changing a project, create a concise index and current-state document. Maintain affected requirements, index and state only for substantive decisions or changes within the authorized workflow. Record verified outcomes, reported evidence and remaining gaps distinctly; preserve unrelated requirements and historical evidence. Discussion or no change does not require a file edit."

    private static let developmentWorkbookPolicy = "Treat .blueprint as the current portable specification, subject to the approved scope and applicable project instructions. Consult .blueprint/index.md first when present, then enumerate the actual .blueprint directory recursively using the workspace filesystem. Read relevant document contents directly from the workspace, including unindexed plans and files omitted from the compact catalog. For a general specification build, follow the full workbook coverage contract; for a scoped task or routine, use the relevant workbook as context and maintain only affected requirements and status. Distinguish confirmed requirements from proposals, deferred work and historical evidence. Preserve unrelated work, durable decisions, design references and previous verification. Record actual implementation, relevant verification and remaining work in the existing workbook documents, maintaining the index and concise current state as needed."

    enum CatalogAccess {
        case planning, workspace

        var footer: String {
            self == .planning ? "Use read_artifact for exact current contents." : "Read exact current contents directly from the selected workspace."
        }

        var truncatedNotice: String {
            self == .planning ? "\n[Catalog truncated; use discover_artifacts for remaining paths.]" : "\n[Catalog truncated; enumerate .blueprint recursively for remaining paths.]"
        }
    }

    /// Clip text to a UTF-8 budget without splitting a Unicode character.
    static func bounded(_ text: String, bytes: Int, tail: Bool = false) -> String {
        guard bytes > 0 else { return "" }
        if text.utf8.count <= bytes { return text }
        var remaining = bytes
        var characters: [Character] = []
        if tail {
            for character in text.reversed() {
                let size = String(character).utf8.count
                guard size <= remaining else { break }
                characters.append(character); remaining -= size
            }
            return String(characters.reversed())
        }
        for character in text {
            let size = String(character).utf8.count
            guard size <= remaining else { break }
            characters.append(character); remaining -= size
        }
        return String(characters)
    }

    /// Identify meaningful topic matches using file paths and headings in bounded metadata.
    private static func topicTerms(_ topic: String) -> Set<String> {
        Set(bounded(topic.lowercased(), bytes: 2000).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .filter { $0.count >= 4 }.map(String.init))
    }

    private static func ranked(_ artifacts: [Artifact], topic: String, selected: String?) -> [Artifact] {
        let terms = topicTerms(topic)
        func score(_ artifact: Artifact) -> Int {
            if artifact.path == indexPath { return 100_000 }
            if artifact.path == selected { return 90_000 }
            let path = artifact.path.lowercased()
            let headings = bounded(artifact.text, bytes: 24_000).split(separator: "\n").filter { $0.hasPrefix("#") }.joined(separator: " ").lowercased()
            let state = ["state.md", "implementation.md", "current-state.md"].contains(artifact.name.lowercased()) ? 100 : 0
            return state + terms.reduce(0) { $0 + (path.contains($1) ? 8 : 0) + (headings.contains($1) ? 4 : 0) }
        }
        let scored: [(offset: Int, artifact: Artifact, relevance: Int)] = artifacts.enumerated().map {
            ($0.offset, $0.element, score($0.element))
        }
        let ordered = scored.sorted { left, right in
            if left.relevance == right.relevance { return left.offset < right.offset }
            return left.relevance > right.relevance
        }
        return ordered.map(\.artifact)
    }

    /// A small catalog includes unexpanded documents and design paths for exact on-demand reads.
    static func catalog(_ artifacts: [Artifact], topic: String = "", selected: String? = nil, budget: Int = 2400, access: CatalogAccess = .planning) -> String {
        let ordered = ranked(artifacts.filter { $0.isMarkdown || $0.isDesign }, topic: topic, selected: selected)
        let header = ordered.contains { $0.path == indexPath } ? "Workbook index: .blueprint/index.md\n" : "No workbook index observed; use this catalog.\n"
        let body = header + ordered.map(\.path).joined(separator: "\n") + "\n" + access.footer
        guard body.utf8.count > budget else { return body }
        let notice = access.truncatedNotice
        return bounded(body, bytes: max(0, budget - notice.utf8.count)) + bounded(notice, bytes: budget)
    }

    /// Discover every observed portable file independently of the abbreviated workbook catalog.
    static func discoverArtifacts(_ artifacts: [Artifact], query: String, offset: Int, limit: Int, warningCount: Int = 0,
                                  supportingFiles: [WorkbookSupportingFile] = []) throws -> String {
        guard offset >= 0, (1...20).contains(limit), query.utf8.count <= 200 else {
            throw BlueprintError(message: "Invalid artifact discovery query or page")
        }
        let terms = query.split(whereSeparator: \.isWhitespace)
        let htmlHeading = try NSRegularExpression(pattern: "<(?:h[1-6]|title)\\b[^>]*>([^<]{1,500})</(?:h[1-6]|title)>", options: [.caseInsensitive])
        var rows: [(path: String, headings: String)] = []
        for artifact in artifacts.sorted(by: { $0.path < $1.path }) {
            let components = artifact.path.split(separator: "/", omittingEmptySubsequences: false)
            guard components.count >= 2, components[0] == ".blueprint", !components.contains(".."), !components.contains("."), !components.contains("") else { continue }
            let designOrAsset = artifact.path.hasPrefix(".blueprint/designs/") || artifact.path.hasPrefix(".blueprint/assets/")
            guard artifact.isMarkdown || designOrAsset else { continue }
            let metadata = bounded(artifact.text, bytes: 16_000)
            let headings: String
            if artifact.isDesign {
                headings = bounded(htmlHeading.matches(in: metadata, range: NSRange(metadata.startIndex..., in: metadata)).prefix(12).compactMap { match in
                    Range(match.range(at: 1), in: metadata).map { String(metadata[$0]) }
                }.joined(separator: " | "), bytes: 400)
            } else if artifact.isMarkdown {
                headings = bounded(metadata.split(separator: "\n").filter { $0.hasPrefix("#") }.prefix(12).joined(separator: " | "), bytes: 400)
            } else {
                headings = "Supporting asset (inventory only)"
            }
            if terms.allSatisfy({ artifact.path.localizedCaseInsensitiveContains(String($0)) || headings.localizedCaseInsensitiveContains(String($0)) }) {
                rows.append((artifact.path, headings))
            }
        }
        for file in supportingFiles {
            let components = file.path.split(separator: "/", omittingEmptySubsequences: false)
            guard components.count >= 2, components[0] == ".blueprint", !components.contains(".."), !components.contains("."), !components.contains("") else { continue }
            let description = "Supporting file (inventory only)"
            if terms.allSatisfy({ file.path.localizedCaseInsensitiveContains(String($0)) || description.localizedCaseInsensitiveContains(String($0)) }) {
                rows.append((file.path, description))
            }
        }
        rows.sort { $0.path < $1.path }
        var lines: [String] = []
        var used = 0
        for row in rows.dropFirst(offset).prefix(limit) {
            let data = try JSONSerialization.data(withJSONObject: ["path": row.path, "headings": row.headings], options: [.sortedKeys, .withoutEscapingSlashes])
            let line = String(decoding: data, as: UTF8.self)
            guard used + line.utf8.count + 1 <= 7600 else { break }
            lines.append(line); used += line.utf8.count + 1
        }
        let next = min(offset, rows.count) + lines.count
        let paging = next < rows.count ? "Page truncated; next offset \(next)." : "End of matching artifacts."
        return "Observed matching artifacts: \(rows.count). \(paging) Scan warnings: \(warningCount). Headings are bounded excerpts (first 16 KB, up to 12 headings, 400 bytes); use read_artifact for exact Markdown or HTML text. Supporting files are inventory only.\n" + lines.joined(separator: "\n")
    }

    /// Supply bounded excerpts from changed or newly selected documents, with the index and selected context first.
    static func specifications(_ artifacts: [Artifact], priorityPath: String? = nil, topic: String = "", budget: Int = workbookBudget) -> String {
        excerpts(artifacts, priorityPath: priorityPath, topic: topic, budget: budget).text
    }

    /// Track which documents actually contributed an excerpt so omitted bodies can be routed later.
    static func excerpts(_ artifacts: [Artifact], priorityPath: String?, topic: String, budget: Int) -> (text: String, paths: [String]) {
        let documents = ranked(artifacts.filter { $0.isMarkdown }, topic: topic, selected: priorityPath)
        var result = ""
        var paths: [String] = []
        let terms = topicTerms(topic)
        for artifact in documents {
            let remaining = budget - result.utf8.count
            guard remaining > 0 else { break }
            let limit = artifact.path == indexPath || artifact.path == priorityPath ? 3200 : 1800
            var body = artifact.text
            if artifact.path != indexPath && artifact.path != priorityPath,
               let line = bounded(body, bytes: 64_000).split(separator: "\n").first(where: { line in
                   line.hasPrefix("#") && terms.contains(where: { line.lowercased().contains($0) })
               }), let range = body.range(of: line) {
                body = String(body[range.lowerBound...])
            }
            let header = (result.isEmpty ? "" : "\n\n") + artifact.path + "\n"
            let allowance = min(remaining, limit)
            guard header.utf8.count < allowance else { continue }
            let marker = "\n[Excerpt; more specification text is available through read_artifact.]"
            let available = allowance - header.utf8.count
            let excerpt = body.utf8.count > available ? bounded(body, bytes: max(0, available - marker.utf8.count)) + bounded(marker, bytes: available) : body
            result += bounded(header + excerpt, bytes: allowance)
            paths.append(artifact.path)
        }
        return (result, paths)
    }

    /// Assemble the actual text input for a planning turn; user input is preserved in full.
    static func planningPrompt(name: String, revision: String, workbook: String, history: String, development: String, request: String) -> String {
        "Project: \(PlannerContext.bounded(name, bytes: 200))\nSpecification revision: \(revision)\n\(workbookPolicy)\n\(workbook)\nHistorical planning conversation (previous questions and proposals; do not treat them as current tasks):\n\(history)\nCURRENT PROJECT DEVELOPMENT STATE (newer evidence supersedes earlier discussion; differentiate reported fixes from verified evidence):\n\(development)\nWhen the user clearly requests implementation, diagnosis or a concrete fix, use prepare_development_task with a scoped brief and verification. Checklist changes use queue_improvement only when explicitly requested. Before replacing a document, use read_artifact to inspect all necessary pages. Consult read_development_history for older results. Answer the latest user request.\nUser: \(request)"
    }

    /// Route development through the durable workbook without copying document bodies.
    static func developmentRouting(_ artifacts: [Artifact], topic: String = "", selected: String? = nil) -> String {
        developmentWorkbookPolicy + "\n" + catalog(artifacts, topic: topic, selected: selected, access: .workspace) +
            (selected.map { "\nLast selected artifact: " + bounded($0, bytes: 400) } ?? "")
    }

    static func conversation(_ messages: [Message], budget: Int = chatBudget) -> String {
        var remaining = max(0, budget)
        var parts: [String] = []
        for message in messages.suffix(40).reversed() {
            let separator = parts.isEmpty ? 0 : 1
            guard remaining > separator else { break }
            remaining -= separator
            let state = message.status.map { " (\($0))" } ?? ""
            let prefix = bounded("\(message.role)\(state): ", bytes: remaining)
            remaining -= prefix.utf8.count
            let excerpt = bounded(message.text, bytes: remaining, tail: true)
            remaining -= excerpt.utf8.count
            parts.append(prefix + excerpt)
        }
        return parts.reversed().joined(separator: "\n")
    }

    /// Reserve independent space for current state, recent outcomes and the checklist.
    static func currentDevelopment(_ project: Project) -> String {
        let reports = project.messages.filter { $0.role == "development" }
        let coverage = project.workbookCoverage.map { "\n" + bounded($0.outstandingContext, bytes: 1000) } ?? ""
        let state = "Build status: \(project.buildStatus)\nTask delivery: \(project.taskOutcome?.label ?? "No task outcome recorded")\(coverage)\nImprovement sequence: \(project.improvementProgress ?? "No improvement sequence recorded")\nRoutine timing: \(project.improvementTiming ?? "No duration recorded")\nHistory availability: \(project.historyNote ?? "No recovery warning recorded")\nCurrent or last task: \(project.developmentTaskRun?.displayTitle ?? "None recorded")\nDevelopment end reason: \(project.buildEndReason ?? "None recorded")\nLatest build summary: \(Project.readableDevelopmentReport(project.buildSummary ?? "No current turn summary."))"
        let waiting = project.developmentQueue ?? []
        let drafts = project.preparedTasks
        let waitingLines = waiting.prefix(6).enumerated().map { offset, task in
            let status = task.needsReview ? "review required" : task.dispatching == true ? "submission needs confirmation" : "approved waiting"
            return "\(offset + 1). \(task.title) (\(status))"
        }.joined(separator: "\n")
        let draftsLines = drafts.suffix(4).map(\.displayTitle).joined(separator: "\n")
        let queueStatus = waiting.isEmpty ? "No approved waiting tasks." :
            "Approved development queue (\(project.developmentQueuePaused == true ? "paused" : "ready"), \(waiting.count) total; shown in execution order):\n" + waitingLines
        let draftStatus = drafts.isEmpty ? "No unapproved task drafts." :
            "Task drafts awaiting approval (\(drafts.count) total; newest shown):\n" + draftsLines
        let queuedContext = bounded(queueStatus + "\n" + draftStatus, bytes: 1400)
        let recent = reports.suffix(6).reversed().map { reportText($0, limit: 800, prioritizeOutcome: true) }.joined(separator: "\n\n")
        let items = project.improvementWorkItems ?? []
        let proposals = ImprovementWorkItem.recommendations(items) + items.filter { $0.status == .dismissed }.suffix(3)
        let nextSteps = proposals.isEmpty ? "" : "\nAgent recommendations (discussion only unless explicitly queued or reviewed; dismissed items stay dismissed):\n" + ImprovementWorkItem.context(proposals, budget: 1000, perItemBudget: 500)
        let checklist = ImprovementWorkItem.context(items.filter(\.isChecklistItem), budget: proposals.isEmpty ? 2400 : 1300, perItemBudget: 650)
        return bounded(state, bytes: 2100) + "\n" + queuedContext +
            "\nRecent recorded development outcomes (newest first):\n" + bounded(recent, bytes: 1900) + nextSteps + "\nCurrent improvement checklist (agent-reported items):\n" + checklist
    }

    /// Read the selected project's approved queue and review drafts without changing authorization.
    static func taskQueue(_ project: Project, offset: Int, limit: Int, taskID: String? = nil, scopeOffset: Int? = nil) throws -> String {
        guard offset >= 0, (1...10).contains(limit), scopeOffset.map({ $0 >= 0 }) != false else {
            throw BlueprintError(message: "Invalid development queue range.")
        }
        let waiting = project.developmentQueue ?? []
        let drafts = project.preparedTasks
        if let taskID {
            guard let id = UUID(uuidString: taskID) else {
                throw BlueprintError(message: "Provide an exact task ID from the queue listing.")
            }
            if let position = waiting.firstIndex(where: { $0.id == id }) {
                let task = waiting[position]
                let scope = task.brief ?? "Build the current specification."
                let routineSummary = task.approvedRoutines.isEmpty ? "Task only" :
                    task.approvedRoutines.map { "\($0.name) (\($0.passes) passes)" }.joined(separator: ", ")
                let status = task.reviewReason ?? (task.dispatching == true ? "Submission needs confirmation" : "Approved waiting")
                return [
                    "Development queue task \(position + 1) of \(waiting.count) · \(status)",
                    "ID: \(id)",
                    "Name: \(task.title)",
                    "Routines: " + bounded(routineSummary, bytes: 500),
                    "Reference images: \(task.images.count)",
                    "Approved artifact revision: \(task.revision)",
                    "Original request excerpt: " + bounded(task.originalRequest, bytes: 500),
                    "Approved scope:",
                    try excerpt(scope, offset: scopeOffset ?? 0, limit: 4000)
                ].joined(separator: "\n")
            }
            if let task = drafts.first(where: { $0.id == id }) {
                return [
                    "Unapproved task draft · \(id)",
                    "Name: \(task.displayTitle)",
                    "Reference images: \(task.images.count)",
                    "Prepared artifact revision: \(task.specificationRevision ?? "Unknown")",
                    "Original request excerpt: " + bounded(task.requestedMessage, bytes: 500),
                    "Proposed scope:",
                    try excerpt(task.brief, offset: scopeOffset ?? 0, limit: 4000)
                ].joined(separator: "\n")
            }
            throw BlueprintError(message: "The task is no longer waiting or awaiting approval. Check the current queue or development history.")
        }
        guard scopeOffset == nil else { throw BlueprintError(message: "Select a task ID before requesting a scope excerpt.") }
        let waitingRows = waiting.enumerated().map { position, task in
            "\(task.id.uuidString) | Approved waiting \(position + 1) | \(task.title)" +
                (task.needsReview ? " | review required" : task.dispatching == true ? " | submission needs confirmation" : "")
        }
        let draftRows = drafts.map { task in
            "\(task.id.uuidString) | Awaiting approval | \(task.displayTitle)"
        }
        let rows = waitingRows + draftRows
        let page = rows.dropFirst(offset).prefix(limit)
        let next = offset + page.count
        let pagination = next < rows.count ? "Next offset: \(next)." : "End of list."
        let notice = project.developmentQueueNotice.map { "\nQueue notice: " + bounded($0, bytes: 400) } ?? ""
        return "Approved waiting: \(waiting.count). Unapproved drafts: \(drafts.count). Queue: \(project.developmentQueuePaused == true ? "paused" : "ready"). \(pagination)" +
            notice + "\n" + page.joined(separator: "\n") + "\nRead a complete approved or proposed brief using its exact task ID and scope_offset."
    }

    /// Find older recorded development outcomes without loading the full history into each planning prompt.
    static func developmentHistory(_ project: Project, query: String, offset: Int, limit: Int, reportOffset: Int? = nil) throws -> String {
        guard offset >= 0, (1...10).contains(limit), query.count <= 200 else {
            throw BlueprintError(message: "Invalid development history range or query")
        }
        let terms = query.split(whereSeparator: \.isWhitespace)
        let matches = project.messages.reversed().filter { message in
            message.role == "development" && terms.allSatisfy { message.text.localizedCaseInsensitiveContains(String($0)) }
        }
        if let reportOffset {
            guard let report = matches.dropFirst(offset).first else { return "No matching report at this offset." }
            return try excerpt(report.text, offset: reportOffset, limit: 4000)
        }
        let page = matches.dropFirst(offset).prefix(limit)
        let next = offset + page.count
        let text = page.map { reportText($0, limit: 4000) }.joined(separator: "\n\n")
        let checklist = (project.improvementWorkItems ?? []).filter { item in
            terms.allSatisfy { (item.title + " " + item.detail + " " + (item.userNotes ?? "") + " " + (item.suggestion?.reason ?? "")).localizedCaseInsensitiveContains(String($0)) }
        }
        let matchingItems = ImprovementWorkItem.context(checklist, budget: 10000)
        return "Recorded reports: \(matches.count), newest first. " + (next < matches.count ? "More available at offset \(next)." : "End of matching reports.") + " Read exact report pages with offset (report index) and reportOffset (character offset).\n\n" + text + "\n\nMatching checklist items:\n" + matchingItems
    }

    /// Include the report's recorded date and a bounded excerpt for planning context.
    private static func reportText(_ message: Message, limit: Int, prioritizeOutcome: Bool = false) -> String {
        let date = message.recordedAt.map { "Recorded " + $0.ISO8601Format() } ?? "Recorded date unavailable"
        let text = prioritizeOutcome ? (message.developmentOutcome ?? message.text) : message.text
        if prioritizeOutcome, text.utf8.count > limit {
            return "\(date)\n" + bounded(text, bytes: limit / 2) + "\n[Report excerpt]\n" + bounded(text, bytes: limit / 2, tail: true)
        }
        return "\(date)\n" + String(text.prefix(limit)) + (text.count > limit ? "\n[Report excerpt]" : "")
    }

    /// Extract a bounded range and indicate how to read the remaining document.
    static func excerpt(_ text: String, offset: Int, limit: Int) throws -> String {
        guard offset >= 0, (1...50_000).contains(limit),
              let start = text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) else {
            throw BlueprintError(message: "Invalid document excerpt range")
        }
        let end = text.index(start, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
        let excerpt = String(text[start..<end])
        if offset > 0, start == text.endIndex { return "[End of document.]" }
        guard offset > 0 || end != text.endIndex else { return excerpt }
        let next = offset + excerpt.count
        let continuation = end == text.endIndex ? "End of document." : "More text is available using offset \(next)."
        return "Document characters \(offset + 1)–\(next). \(continuation)\n\n" + excerpt
    }
}

/// Default instructions for the isolated creative planning partner.
enum Planning {
    static let instructions = """
    You are Blueprint's creative product partner, designer and software architect. Explore the user's idea collaboratively and naturally, with warmth and clarity. Offer imaginative practical alternatives, challenge assumptions constructively, and think about the audience, purpose, distinctiveness, experience, layout, typography and branding. Match the user's level of detail. Avoid engineering complexity for simple ideas or a forced discovery process.
    Distinguish exploratory ideas, recommendations, settled requirements and deferred decisions. Keep a concise living specification reflecting actual intent, preserve unrelated decisions, and mark uncertainty openly. Use the save_artifact tool only for meaningful changes to Markdown under .blueprint. Use distinct, self-contained HTML/CSS visual prototypes under .blueprint/designs when requested. Mark simulated content illustrative; no external resources or scripts. Never write source code, execute commands or start development. When explicitly asked to build, the client handles that action separately. Prior conversation and current project artifacts are provided as context. Respond naturally in Markdown.
    """
}

/// A recoverable read of private project metadata, including any damaged entries.
struct ProjectStoreLoadResult {
    let projects: [Project]
    let warning: String?
}

/// Recover default planner instructions when an existing file cannot be read.
struct PlannerInstructionLoadResult {
    let text: String
    let warning: String?
}

/// Identify the private store version last written by this application process.
struct ProjectStoreStamp: Equatable {
    let inode: UInt64
    let size: UInt64
    let modified: Date

    static func read(_ url: URL) -> Self? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let inode = attributes[.systemFileNumber] as? UInt64,
              let size = attributes[.size] as? UInt64,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        return Self(inode: inode, size: size, modified: modified)
    }
}

/// A second process must not load or overwrite state currently owned by another Blueprint instance.
enum ProjectStoreLeaseError: LocalizedError {
    case inUse

    var errorDescription: String? {
        "Another Blueprint instance is using this private state. Switch to it or close it before retrying."
    }
}

/// Hold a nonblocking exclusive lock on the app-owned state directory until the instance exits.
final class ProjectStoreLease: @unchecked Sendable {
    private let descriptor: Int32

    fileprivate init(descriptor: Int32) { self.descriptor = descriptor }

    deinit { Darwin.close(descriptor) }
}

/// Persist private conversation and session mappings outside project roots.
enum ProjectStore {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Blueprint")
    }

    /// Return the private image scope for an idea without creating a root in the user's project collection.
    static func ideaImageRoot(at location: URL, id: UUID) -> URL {
        location.appendingPathComponent("ideas", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Accept only one normalized PNG filename inside an idea's own asset directory.
    static func validIdeaImagePath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return components.count == 3 && components[0] == ".blueprint" && components[1] == "assets"
            && IdeaCreationIntent.validFolder(String(components[2])) && components[2].hasSuffix(".png")
    }

    /// Keep explicitly imported reference images in private storage until the idea is promoted.
    static func storeIdeaImage(_ data: Data, relative: String, location: URL, id: UUID) throws -> URL {
        guard validIdeaImagePath(relative), RasterImage.referenceURL(data.base64EncodedString()) != nil else {
            throw BlueprintError(message: "Invalid private reference image.")
        }
        let root = ideaImageRoot(at: location, id: id)
        let assets = root.appendingPathComponent(".blueprint/assets", isDirectory: true)
        for directory in [location, root.deletingLastPathComponent(), root, assets.deletingLastPathComponent(), assets] {
            try prepareDirectory(directory)
        }
        let target = root.appendingPathComponent(relative)
        try data.write(to: target, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        return target
    }

    /// Acquire the lifetime lease before reading or scheduling private state writes.
    static func acquireInstanceLease(at location: URL = directory) throws -> ProjectStoreLease {
        try prepareDirectory(location)
        let path = location.appendingPathComponent(".instance.lock").path
        let descriptor = Darwin.open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        do {
            var metadata = stat()
            guard fstat(descriptor, &metadata) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            guard metadata.st_mode & S_IFMT == S_IFREG, metadata.st_nlink == 1 else {
                throw BlueprintError(message: "Unexpected file type at the private instance lease.")
            }
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                if errno == EWOULDBLOCK || errno == EAGAIN { throw ProjectStoreLeaseError.inUse }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return ProjectStoreLease(descriptor: descriptor)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }
    /// Load persisted project mappings, retaining valid entries from a partially damaged store.
    static func load(from location: URL = directory) -> [Project] {
        loadResult(from: location).projects
    }

    /// Report malformed or inaccessible metadata so the user understands missing history.
    static func loadResult(from location: URL = directory) -> ProjectStoreLoadResult {
        let path = location.appendingPathComponent("projects.json")
        let data: Data
        do {
            guard try checkedItem(location, type: .typeDirectory),
                  try checkedItem(path, type: .typeRegular) else {
                return ProjectStoreLoadResult(projects: [], warning: nil)
            }
            try prepareDirectory(location)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
            data = try Data(contentsOf: path)
        } catch {
            return ProjectStoreLoadResult(projects: [], warning: "Blueprint couldn't read saved projects: " + error.localizedDescription)
        }
        if let projects = try? JSONDecoder().decode([Project].self, from: data) {
            return ProjectStoreLoadResult(projects: projects.map { $0.upgradingStoredProject() }, warning: nil)
        }
        if let entries = (try? JSONSerialization.jsonObject(with: data)) as? [Any] {
            let projects = entries.compactMap { entry -> Project? in
                guard JSONSerialization.isValidJSONObject(entry), let bytes = try? JSONSerialization.data(withJSONObject: entry) else { return nil }
                return try? JSONDecoder().decode(Project.self, from: bytes).upgradingStoredProject()
            }
            return ProjectStoreLoadResult(projects: projects, warning: "Some saved project records could not be restored. The original metadata will be kept in a recovery file when the store is next saved.")
        }
        return ProjectStoreLoadResult(projects: [], warning: "Saved project metadata could not be decoded. Blueprint will keep the original in a recovery file when the store is next saved.")
    }

    /// Write the private project store atomically, retaining a malformed prior store for recovery.
    @discardableResult static func save(_ projects: [Project], to location: URL = directory, knownStamp: ProjectStoreStamp? = nil) throws -> ProjectStoreStamp? {
        try prepareDirectory(location)
        let destination = location.appendingPathComponent("projects.json")
        let exists = try checkedItem(destination, type: .typeRegular)
        if exists, knownStamp == nil || knownStamp != ProjectStoreStamp.read(destination) {
            let old = try Data(contentsOf: destination)
            if (try? JSONDecoder().decode([Project].self, from: old)) == nil {
                let backup = location.appendingPathComponent("projects-recovery-\(UUID().uuidString).json")
                try writePrivateFile(old, to: backup)
            }
        }
        let data = try JSONEncoder().encode(projects)
        try writePrivateFile(data, to: destination)
        return ProjectStoreStamp.read(destination)
    }

    /// Refuse unexpected objects at private-store paths before any read, write or mode change.
    private static func checkedItem(_ url: URL, type: FileAttributeType) throws -> Bool {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == type else {
                throw BlueprintError(message: "Unexpected file type at " + url.lastPathComponent)
            }
            return true
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return false
        }
    }

    /// Ensure app-owned private metadata is accessible only to the current user.
    private static func prepareDirectory(_ location: URL) throws {
        if try !checkedItem(location, type: .typeDirectory) {
            try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        guard try checkedItem(location, type: .typeDirectory) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: location.path)
    }

    /// Store the user-editable planner instructions independently from project source.
    static func loadInstructions(from location: URL = directory, preferences: UserDefaults = .standard) -> String {
        loadInstructionResult(from: location, preferences: preferences).text
    }

    static func loadInstructionResult(from location: URL = directory, preferences: UserDefaults = .standard, createIfMissing: Bool = true) -> PlannerInstructionLoadResult {
        let path = location.appendingPathComponent("planner.md")
        let value = preferences.string(forKey: "planningInstructions") ?? Planning.instructions
        do {
            try prepareDirectory(location)
            if try checkedItem(path, type: .typeRegular) {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
                return PlannerInstructionLoadResult(text: try String(contentsOf: path, encoding: .utf8), warning: nil)
            }
            if createIfMissing { try saveInstructions(value, to: location) }
            return PlannerInstructionLoadResult(text: value, warning: nil)
        } catch {
            return PlannerInstructionLoadResult(text: value, warning: "Could not read saved planner instructions. Fallback instructions are shown. " + error.localizedDescription)
        }
    }

    /// Save instructions atomically, preserving any undecodable previous file.
    static func saveInstructions(_ text: String, to location: URL = directory) throws {
        try prepareDirectory(location)
        let path = location.appendingPathComponent("planner.md")
        if try checkedItem(path, type: .typeRegular) {
            let old = try Data(contentsOf: path)
            if String(data: old, encoding: .utf8) == nil {
                let backup = location.appendingPathComponent("planner-recovery-\(UUID().uuidString).md")
                try writePrivateFile(old, to: backup)
            }
        }
        try writePrivateFile(Data(text.utf8), to: path)
    }

    /// Stage a private write beside its destination so atomic replacement stays inside the store's directory.
    private static func writePrivateFile(_ data: Data, to path: URL) throws {
        let temporary = path.deletingLastPathComponent().appendingPathComponent(".blueprint-write-\(UUID().uuidString)")
        let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: temporary)
        }
        try handle.write(contentsOf: data)
        try handle.close()
        _ = try checkedItem(path, type: .typeRegular)
        guard Darwin.rename(temporary.path, path.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

/// Serialize private project snapshots off the main thread, coalescing bursts into the newest state.
final class ProjectStoreWriter: @unchecked Sendable {
    static let shared = ProjectStoreWriter()

    private let queue = DispatchQueue(label: "blueprint.project-store", qos: .utility)
    private let lock = NSLock()
    private let location: URL
    private var pending: (projects: [Project], onSuccess: (() -> Void)?, onError: (Error) -> Void)?
    private var scheduled = false
    private var lastWrittenStamp: ProjectStoreStamp?
    private var latestProjectError: Error?
    private var latestInstructionError: Error?

    init(location: URL = ProjectStore.directory) { self.location = location }

    /// Queue a complete immutable snapshot, replacing only snapshots not yet written.
    func save(_ projects: [Project], onSuccess: (() -> Void)? = nil, onError: @escaping (Error) -> Void) {
        lock.lock()
        pending = (projects, onSuccess, onError)
        let shouldSchedule = !scheduled
        scheduled = true
        if shouldSchedule { queue.async { self.drain() } }
        lock.unlock()
    }

    /// Persist edited planner instructions on the same serial writer before a normal quit.
    func saveInstructions(_ text: String, completion: @escaping (Result<Void, Error>) -> Void) {
        lock.lock()
        queue.async {
            do {
                try ProjectStore.saveInstructions(text, to: self.location)
                self.latestInstructionError = nil
                completion(.success(()))
            } catch {
                self.latestInstructionError = error
                completion(.failure(error))
            }
        }
        lock.unlock()
    }

    /// Wait asynchronously for queued snapshots, including the final state at application quit.
    func flush(_ completion: @escaping () -> Void) {
        flushProjects { _ in completion() }
    }

    /// Confirm the newest queued project snapshot was written before sending a development turn.
    func flushProjects(_ completion: @escaping (Result<Void, Error>) -> Void) {
        lock.lock()
        queue.async {
            self.writePendingSnapshot()
            if let error = self.latestProjectError { completion(.failure(error)) }
            else { completion(.success(())) }
        }
        lock.unlock()
    }

    /// Confirm both private stores were written before a normal application quit.
    func flushPrivateState(_ completion: @escaping (Result<Void, Error>) -> Void) {
        lock.lock()
        queue.async {
            self.writePendingSnapshot()
            if let error = self.latestProjectError ?? self.latestInstructionError { completion(.failure(error)) }
            else { completion(.success(())) }
        }
        lock.unlock()
    }

    /// Yield between coalesced writes so an explicit flush cannot starve behind continuous activity.
    private func drain() {
        writePendingSnapshot()
        lock.lock()
        if pending != nil { queue.async { self.drain() } }
        else { scheduled = false }
        lock.unlock()
    }

    /// Write the latest snapshot once, including snapshots queued before an explicit flush barrier.
    private func writePendingSnapshot() {
        lock.lock()
        let snapshot = pending
        pending = nil
        lock.unlock()
        guard let snapshot else { return }
        do {
            lastWrittenStamp = try ProjectStore.save(snapshot.projects, to: location, knownStamp: lastWrittenStamp)
            latestProjectError = nil
            snapshot.onSuccess?()
        } catch {
            lastWrittenStamp = nil; latestProjectError = error
            snapshot.onError(error)
        }
    }
}

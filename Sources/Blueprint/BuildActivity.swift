import Foundation
import os

/// Emit content-free Build timing markers only during an explicitly enabled capture.
@MainActor enum BuildTimingTrace {
    /// Stable labels identify writes, evaluations and callbacks independently.
    enum Marker: String {
        case returnInput = "state.Build.visible"
        case returnEnd = "state.Build.hidden"
        case rowMeasureBegin = "layout.Build.rows.measure.begin"
        case rowMeasureEnd = "layout.Build.rows.measure.end"
        case rowPlaceBegin = "layout.Build.rows.place.begin"
        case rowPlaceEnd = "layout.Build.rows.place.end"
        case automaticScrollRequested = "navigation.BuildInspector.activityScroll.automatic"
        case activityScrollLiveCatchUp = "navigation.BuildInspector.activityScroll.refresh.liveCatchUp"
        case activityScrollNewRun = "navigation.BuildInspector.activityScroll.refresh.newRun"
        case activityScrollCompleted = "navigation.BuildInspector.activityScroll.refresh.completed"
        case projectWrite = "source.projects.write"
        case buildingWrite = "source.building.write"
        case startingBuildWrite = "source.startingBuild.write"
        case usageWrite = "source.developmentUsage.write"
        case specialistsWrite = "source.specialists.write"
        case progressWrite = "source.developmentProgress.write"
        case activityCheckpoint = "source.activityCheckpoint"
        case rowPublication = "source.activityRows.publish"
        case followLatestWrite = "source.followLatest.write"
        case inspectorBuildEvaluation = "evaluation.Inspector.build"
        case buildBodyEvaluation = "evaluation.BuildInspector.body"
        case activityFeedEvaluation = "evaluation.BuildInspector.activityFeed"
        case activityFeedAppearance = "lifecycle.BuildInspector.activityFeed.appear"
        case activityScrollRequested = "navigation.BuildInspector.activityScroll.request"
        case activityScrollToLatest = "navigation.BuildInspector.activityScroll.latest"
        case activityScrollToSummary = "navigation.BuildInspector.activityScroll.summary"
        case savedCountEvaluation = "evaluation.BuildSavedActivityCount.body"
        case scrollTracking = "phase.tracking"
        case scrollInteracting = "phase.interacting"
        case scrollDecelerating = "phase.decelerating"
        case scrollAnimating = "phase.animating"
        case scrollIdle = "phase.idle"
    }

    private static let signpostsEnabled = ProcessInfo.processInfo.environment["BLUEPRINT_TRACE_BUILD"] == "1"
    private static let log = OSLog(subsystem: "local.blueprint.desktop", category: "BuildTiming")

    /// A disposable fixture can collect the same markers on its own monotonic timeline.
    static var capture: ((Marker, UInt64) -> Void)?

    private static var nextReturnID: UInt64 = 0
    private(set) static var returnID: UInt64 = 0
    private static var visibleProject: UUID?

    /// Allow fixtures to collect return and geometry events without enabling system logging.
    static var reentryCapture: ((UInt64, Marker, UInt64) -> Void)?
    static var viewportCapture: ((UInt64, UInt64, Double, Double, Double, Double) -> Void)?

    /// Enable layout probes only for an opted-in trace or a disposable fixture.
    static var tracesReentry: Bool { signpostsEnabled || reentryCapture != nil }

    /// Correlate layout with the effective Build pane before the workspace evaluates its children.
    static func observeVisibleBuild(project: UUID?) {
        guard tracesReentry, project != visibleProject else { return }
        if returnID != 0 {
            mark(.returnEnd)
            returnID = 0
        }
        visibleProject = project
        if project != nil {
            nextReturnID += 1
            returnID = nextReturnID
            mark(.returnInput)
        }
    }

    /// Record viewport geometry in points when SwiftUI reports an observation.
    static func viewport(previousY: Double, currentY: Double, viewportBottom: Double, contentHeight: Double) {
        guard returnID != 0 else { return }
        let timestamp = DispatchTime.now().uptimeNanoseconds
        viewportCapture?(returnID, timestamp, previousY, currentY, viewportBottom, contentHeight)
        if signpostsEnabled {
            os_signpost(.event, log: log, name: "Build viewport",
                        "return=%{public}llu uptime=%{public}llu previous=%{public}f current=%{public}f bottom=%{public}f height=%{public}f",
                        returnID, timestamp, previousY, currentY, viewportBottom, contentHeight)
        }
    }

    /// Timestamp inline without observing state, scheduling work or formatting project data.
    static func mark(_ marker: Marker) {
        guard capture != nil || tracesReentry else { return }
        let timestamp = DispatchTime.now().uptimeNanoseconds
        capture?(marker, timestamp)
        if returnID != 0 {
            reentryCapture?(returnID, marker, timestamp)
        }
        if signpostsEnabled {
            os_signpost(.event, log: log, name: "Build timing", "return=%{public}llu uptime=%{public}llu %{public}@", returnID, timestamp, marker.rawValue)
        }
    }
}

/// Latest reported specialist information for the current development run.
struct SpecialistActivity: Identifiable, Equatable {
    let id: String
    var name = "Specialist"
    var objective = ""
    var status = "Unknown"
    var update = ""
    var updated = Date()

    var active: Bool { ["Starting", "Working", "Active"].contains(status) }

    /// Apply only identities and states explicitly reported by the installed App Server.
    static func apply(_ item: JSON, to agents: inout [SpecialistActivity], redacting: (String) -> String) {
        let type = item["type"] as? String
        let lifecycle = type == "subAgentActivity"
        guard lifecycle || type == "collabAgentToolCall" else { return }
        let states = item["agentsStates"] as? [String: JSON] ?? [:]
        let ids = lifecycle ? [item["agentThreadId"] as? String].compactMap { $0 }
            : Array(Set((item["receiverThreadIds"] as? [String] ?? []) + Array(states.keys))).sorted()
        let statuses = ["pendingInit": "Starting", "running": "Working", "interrupted": "Interrupted",
                        "completed": "Completed", "errored": "Failed", "shutdown": "Closed", "notFound": "Unavailable"]
        let kinds = ["started": "Active", "interacted": "Active", "interrupted": "Interrupted", "completed": "Completed"]
        let tool = item["tool"] as? String ?? ""
        let succeeded = item["status"] as? String == "completed"
        for id in ids where !id.isEmpty {
            let index = agents.firstIndex { $0.id == id }
            guard index != nil || agents.count < 100 else { continue }
            var agent = index.map { agents[$0] } ?? SpecialistActivity(id: id, name: "Specialist " + String(id.prefix(8)))
            let previous = agent
            if lifecycle {
                if let path = item["agentPath"] as? String, !path.isEmpty {
                    agent.name = ActivityText.bounded(redacting(path), limit: 256)
                }
                if let kind = item["kind"] as? String, let state = kinds[kind], kind != "interacted" || agent.active || index == nil {
                    agent.status = state
                }
            } else {
                if let state = states[id] {
                    if let status = state["status"] as? String { agent.status = statuses[status] ?? "Unknown" }
                    if let message = state["message"] as? String, !message.isEmpty {
                        agent.update = ActivityText.bounded(redacting(message), limit: 2000)
                    }
                } else if succeeded && tool == "spawnAgent" && index == nil { agent.status = "Starting" }
                if succeeded, ["spawnAgent", "followupTask", "sendInput"].contains(tool),
                   let prompt = item["prompt"] as? String, !prompt.isEmpty {
                    agent.objective = ActivityText.bounded(redacting(prompt), limit: 2000)
                }
            }
            guard index == nil || agent != previous else { continue }
            agent.updated = Date()
            if let index { agents[index] = agent } else { agents.append(agent) }
        }
    }
}

/// Interpret the existing stored activity format without changing saved history or inventing details.
struct BuildActivity: Sendable {
    let raw: String
    let title: String
    let detail: String?
    let icon: String
    let result: String?
    let failureDetail: String?
    private(set) var message = false

    /// Extract named paths and whether the recorded operation removed each path.
    /// Unified diff content starts with a diff marker, so only explicit operation headers are considered.
    private var recordedFileChanges: [(path: String, deleted: Bool)] {
        guard raw.hasPrefix("File changes · completed\n") else { return [] }
        var remaining = raw.utf8.drop(while: { $0 != 10 }).dropFirst()
        let summaryEnd = remaining.firstIndex(of: 10) ?? remaining.endIndex
        let summary = raw[remaining.startIndex..<summaryEnd]
        remaining = remaining[summaryEnd...].dropFirst()
        let prefixes = ["Add · ", "Update · ", "Modify · ", "Change · ", "Move to · "]
        let removedPrefixes = ["Delete · ", "Move from · "]
        var changes: [(path: String, deleted: Bool)] = []
        while !remaining.isEmpty {
            let end = remaining.firstIndex(of: 10) ?? remaining.endIndex
            let line = raw[remaining.startIndex..<end]
            remaining = remaining[end...].dropFirst()
            if let prefix = removedPrefixes.first(where: { line.hasPrefix($0) }) {
                let path = String(line.dropFirst(prefix.count))
                if Self.usablePath(path) { changes.append((path, true)) }
            } else if let prefix = prefixes.first(where: { line.hasPrefix($0) }) {
                let path = String(line.dropFirst(prefix.count))
                if Self.usablePath(path) { changes.append((path, false)) }
            }
        }
        if changes.isEmpty, !summary.contains(" · "), !summary.contains(" → ") {
            let path = String(summary)
            if Self.usablePath(path) { changes.append((path, false)) }
        }
        return changes
    }

    /// Offer only surviving, explicitly named paths as scoped editor links.
    var changedFilePaths: [String] {
        let changes = recordedFileChanges
        var latest: [String: Bool] = [:]
        var pathOrder: [String] = []
        for change in changes {
            if latest[change.path] == nil { pathOrder.append(change.path) }
            latest[change.path] = change.deleted
        }
        return Array(pathOrder.filter { latest[$0] == false }.prefix(8))
    }

    /// Expose every named path recorded in the evidence, including deletions and repeated edits.
    var namedPaths: [String] {
        recordedFileChanges.map(\.path)
    }

    /// Do not mistake a serialization placeholder, redacted value or malformed text for a file path.
    private static func usablePath(_ path: String) -> Bool {
        !path.isEmpty && path != "Unknown file" && !path.hasPrefix("[Path unavailable")
            && !path.hasPrefix("[Additional file") && !path.hasPrefix("[Earlier output")
            && !path.contains("[redacted]")
            && !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    init(_ raw: String) {
        self.init(raw, commandRecord: Self.commandRecord(in: raw))
    }

    /// Prepare a row using the command already decoded by the feed.
    fileprivate init(_ raw: String, commandRecord decodedCommand: CommandRecord?) {
        self.raw = raw
        let firstLine = Self.headerPrefix(raw)
        let first = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        // Most agent updates have no secondary detail. Only scan past their preview when needed.
        var tail: String? {
            let remainder = raw[firstLine.endIndex...].drop(while: { !$0.isNewline }).drop(while: { $0.isWhitespace })
            return remainder.isEmpty ? nil : String(remainder.prefix(1_200).prefix(while: { !$0.isNewline }))
        }
        let parts = first.components(separatedBy: " · ")
        let knownStatus = Self.status(first, parts: parts)
        result = knownStatus
        let isCommand = first.hasPrefix("Command · ")
        let commandRecord = isCommand ? decodedCommand : nil
        let failureLines = isCommand ? 2 : 1
        let toolFailure = ["failed", "errored"].contains(knownStatus ?? "") && parts.count >= 3
            && !isCommand
            && !first.hasPrefix("Agent ") && !first.hasPrefix("Improvement ")
        if ["failed", "errored"].contains(knownStatus ?? ""), first.hasPrefix("Image generation · ") {
            // Image generation stores a separate path and reported failure message.
            failureDetail = Self.imageFailureReason(in: raw) ?? Self.missingToolError
        } else if toolFailure {
            failureDetail = tail ?? Self.missingToolError
        } else {
            let failed = ["failed", "errored"].contains(knownStatus ?? "")
            let preview = failed ? Self.failurePreview(commandRecord?.output ?? raw[...],
                                                       skipping: commandRecord == nil ? failureLines : 0,
                                                       recordedExitCode: commandRecord?.exitCode) : nil
            let boundedPreview = preview.map(Self.boundedPreview)
            failureDetail = failed && (isCommand || first.hasPrefix("Agent · "))
                ? boundedPreview ?? Self.missingToolError : boundedPreview
        }
        if isCommand {
            let command = Self.nonemptyCommand(commandRecord?.command)
            let preview = command.map(Self.commandPreview)
            title = Self.commandTitle(for: command, preview: preview); icon = "terminal"
            detail = preview.map(Self.boundedPreview)
        } else if first.hasPrefix("File changes · ") {
            title = "File changes"; icon = "doc.badge.gearshape"; detail = tail?.hasPrefix("[") == true ? nil : tail
        } else if Self.isSpecialistLifecycle(parts), let path = parts.first {
            let agent = String(path.dropFirst("Agent ".count))
            title = "Specialist · " + (agent.split(separator: "/").last.map(String.init) ?? agent)
            icon = "person.2"
            detail = knownStatus == nil ? [parts.last?.capitalized, tail].compactMap { $0 }.joined(separator: " · ") : tail
        } else if Self.isSpecialistCoordination(parts) {
            let tool = parts[1]
            title = Self.specialistActions[tool] ?? "Coordinate specialists"
            icon = "person.2"; detail = tail
        } else if first.hasPrefix("Image generation · ") {
            title = "Image generation"; icon = "photo"
            let path = raw.utf8.drop(while: { $0 != 10 }).dropFirst().prefix(while: { $0 != 10 })
            detail = path.isEmpty ? nil : String(String(decoding: path, as: UTF8.self).prefix(1_200))
        } else if first.hasPrefix("imageView") {
            title = "Viewed image"; icon = "photo"; detail = tail
        } else if first == "Web search" || first == "webSearch" {
            title = "Web search"; icon = "globe"; detail = tail
        } else if Self.storedApproval[first] != nil {
            title = first; icon = "exclamationmark.shield"; detail = tail
        } else if first == "Automatic improvement routines skipped for this request" {
            title = first; icon = "arrow.triangle.2.circlepath"; detail = nil
        } else if first.hasPrefix("Build requested") {
            title = "Build requested"; icon = "arrow.triangle.2.circlepath"; detail = nil
        } else if first.hasPrefix("Improvement evidence · ") {
            title = "Improvement evidence"; icon = "list.bullet.clipboard"
            detail = String(first.dropFirst("Improvement evidence · ".count))
        } else if first.hasPrefix("Improvement ") {
            title = first; icon = "arrow.triangle.2.circlepath"; detail = nil
        } else if parts.count > 1 && knownStatus != nil {
            title = ["cua_repl", "mcp__cua_repl"].contains(parts.first ?? "") ? "Computer interaction" : parts.dropLast().joined(separator: " · ")
            icon = "wrench.and.screwdriver"; detail = toolFailure ? nil : tail
        } else {
            let narrativeTitle = first.hasPrefix("::browser-complete{title=")
                ? Self.headerPrefix(ActivityText.agentNarrative(raw)).trimmingCharacters(in: .whitespacesAndNewlines) : first
            if narrativeTitle.hasPrefix(ImprovementWorkItem.suggestionPrefix) {
                title = "Suggested next steps"
            } else if narrativeTitle.hasPrefix("Blueprint work item: ") {
                title = "Improvement checklist update"
            } else {
                title = narrativeTitle.isEmpty ? "Agent update" : narrativeTitle
            }
            icon = "text.bubble"; detail = nil; message = true
        }
    }

    /// Explain how to retry a recorded environment-dependent failure without changing permissions or the recorded outcome.
    var recoveryGuidance: String? {
        guard let failureDetail else { return nil }
        if title == "Computer interaction", failureDetail.localizedCaseInsensitiveContains("Computer Use was not approved to use") {
            return "Computer Use denied access to the requested app. Review any separate Computer Use approval prompt for that app, then retry the interaction. Command approval alone does not authorize computer interaction."
        }
        if title == "Computer interaction", failureDetail.localizedCaseInsensitiveContains("input_required did not complete within") {
            return "Computer Use exhausted its repeated input-request interaction limit. Blueprint pauses the working timer and checks whether the turn can safely recover. If the tool session reset, reinitialize its application handle before attempting a fresh interaction."
        }
        if raw.hasPrefix("Command · "), raw.suffix(40_000).contains("Native WebKit checks failed (exit ") {
            return "Native rendering and isolation remain unverified. Retry the native test in an authorized local macOS session; review the exact renderer or sandbox diagnostic if it still fails."
        }
        return nil
    }

    /// Bound classification to the visible activity header, independent of command output length.
    private static func headerPrefix(_ raw: String) -> Substring {
        var remaining = 1_200
        return raw.prefix { character in
            guard remaining > 0, !character.isNewline else { return false }
            remaining -= 1
            return true
        }
    }

    private static let storedApproval: [String: String] = [
        "Approval granted for this request": "completed",
        "Approval declined": "declined",
        "Approval canceled": "cancelled",
        "Computer Use access approved": "completed",
        "Computer Use access declined": "declined"
    ]

    /// Share status interpretation between feed navigation and rendered activity rows.
    private static func status(_ first: String, parts: [String]) -> String? {
        let routineStatus = first.hasPrefix("Improvement ") && parts.count > 1
            ? parts.first.map { String($0.dropFirst("Improvement ".count)).lowercased() } : nil
        let structured = parts.count >= 3 || (parts.count == 2
            && (["Command", "File changes", "Image generation"].contains(parts[0]) || isSpecialistLifecycle(parts)))
        let status = storedApproval[first] ?? routineStatus ?? (structured ? parts.last?.lowercased() : nil)
        if status == "canceled" { return "cancelled" }
        return ["completed", "failed", "inprogress", "interrupted", "declined", "cancelled", "errored"].contains(status ?? "") ? status : nil
    }

    /// Read the first nonblank diagnostic after the image record's header and path.
    private static func imageFailureReason(in raw: String) -> String? {
        var remaining = raw.utf8.drop(while: { $0 != 10 }).dropFirst()
        remaining = remaining.drop(while: { $0 != 10 }).dropFirst()
        while !remaining.isEmpty {
            let end = remaining.firstIndex(of: 10) ?? remaining.endIndex
            let line = String(decoding: remaining[..<end], as: UTF8.self)
            if !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return String(line.prefix(1_200))
            }
            remaining = remaining[end...].dropFirst()
        }
        return nil
    }

    /// Determine whether an activity row has an explicit failure without inspecting its diagnostics.
    static func isFailure(_ raw: String) -> Bool {
        let first = headerPrefix(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return ["failed", "errored"].contains(status(first, parts: first.components(separatedBy: " · ")) ?? "")
    }

    /// Frame the command separately from diagnostics so multiline commands replay exactly.
    static func commandActivity(command: String, status: String, exitCode: Int?, output: String) -> String {
        let code = exitCode.map(String.init) ?? "unknown"
        return "Command · \(command.utf8.count) · \(code) · \(status)\n\(command)\n\(output)"
    }

    /// The decoded header, command text and output of a saved command.
    fileprivate typealias CommandRecord = (command: String, status: String, exitCode: Int?, output: Substring)

    /// Read current records and retain the command preview from legacy single-line records.
    fileprivate static func commandRecord(in raw: String) -> CommandRecord? {
        guard raw.hasPrefix("Command · "), let end = raw.firstIndex(of: "\n") else { return nil }
        let header = raw[..<end].components(separatedBy: " · ")
        let body = raw[raw.index(after: end)...]
        if header.count == 4, let length = Int(header[1]), (0...6_000).contains(length) {
            let bytes = body.utf8
            guard let boundary = bytes.index(bytes.startIndex, offsetBy: length, limitedBy: bytes.endIndex),
                  boundary < bytes.endIndex, bytes[boundary] == 10,
                  let command = String(bytes: bytes[..<boundary], encoding: .utf8) else { return nil }
            let output = body[bytes.index(after: boundary)...]
            return (command, header[3], Int(header[2]), output)
        }
        guard header.count == 2 else { return nil }
        let command = body.prefix(while: { !$0.isNewline })
        return (String(command), header[1], nil, body[command.endIndex...].dropFirst())
    }

    /// Return the saved command independently from its completion status.
    static func recordedCommand(in raw: String) -> String? {
        nonemptyCommand(commandRecord(in: raw)?.command)
    }

    /// Resolve searchable command titles without scanning output for failure details.
    fileprivate static func searchTitle(in raw: String) -> String {
        guard headerPrefix(raw).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("Command · ") else {
            return Self(raw).title
        }
        let command = recordedCommand(in: raw)
        return commandTitle(for: command, preview: command.map(commandPreview))
    }

    /// Treat whitespace-only command records as missing commands.
    fileprivate static func nonemptyCommand(_ command: String?) -> String? {
        guard let command,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return command
    }

    /// Use the same verification classifier as routine continuation evidence.
    static func verificationKind(in raw: String) -> VerificationCommandKind? {
        recordedCommand(in: raw).flatMap(VerificationCommandKind.recognize)
    }

    /// Recognize a completed command even if its exit code was absent.
    static func completedCommand(in raw: String) -> Bool {
        guard let record = commandRecord(in: raw), record.status == "completed" else { return false }
        return !record.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Count successful checks only from records that explicitly retained their exit status.
    static func confirmedVerification(in raw: String) -> Bool {
        guard let record = commandRecord(in: raw), record.status == "completed" else { return false }
        return VerificationCommandKind.confirmed(record.command, exitCode: record.exitCode)
    }

    /// Recognize the saved collaboration and specialist activity record formats.
    static func isSpecialistRecord(_ raw: String) -> Bool {
        guard raw.hasPrefix("Agent ") else { return false }
        let parts = headerPrefix(raw).components(separatedBy: " · ")
        return isSpecialistLifecycle(parts) || isSpecialistCoordination(parts)
    }

    private static let specialistActions = [
        "spawnAgent": "Start specialist",
        "sendInput": "Provide specialist input",
        "resumeAgent": "Resume specialist",
        "wait": "Wait for specialists",
        "closeAgent": "Close specialist",
        "sendMessage": "Message specialist",
        "followupTask": "Assign follow-up task",
        "interruptAgent": "Interrupt specialist",
        "listAgents": "List specialists",
        "Delegation": "Coordinate specialists"
    ]

    /// The native record carries a named specialist and reported lifecycle kind, independent of slash syntax.
    private static func isSpecialistLifecycle(_ parts: [String]) -> Bool {
        parts.count == 2 && parts[0].hasPrefix("Agent ") && parts[0].count > "Agent ".count
            && ["started", "interacted", "interrupted", "completed", "failed", "errored", "activity"].contains(parts[1].lowercased())
    }

    /// Classify the installed collaboration tools and their legacy fallback from the saved record.
    private static func isSpecialistCoordination(_ parts: [String]) -> Bool {
        parts.count == 3 && parts[0] == "Agent" && specialistActions[parts[1]] != nil
            && ["inprogress", "completed", "failed", "interrupted", "errored", "unknown"].contains(parts[2].lowercased())
    }

    /// Describe an actual started item without suggesting an outcome or guessing its purpose.
    static func liveLabel(item: JSON, redacting: (String) -> String = ActivityText.redacted) -> String? {
        func visible(_ value: String?) -> String? {
            guard let value, value.utf8.count <= 8_192 else { return nil }
            let label = redacting(value).components(separatedBy: .newlines).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? nil : String(label.prefix(120))
        }
        switch item["type"] as? String {
        case "commandExecution":
            guard let command = item["command"] as? String else { return "Running command" }
            // Only a fixed classification is displayed, never the command itself. Bound the classification
            // without redacting or traversing a potentially huge shell payload on the interface thread.
            let prefix = command.prefix(1_201)
            let title = prefix.count <= 1_200 ? VerificationCommandKind.recognize(String(prefix))?.title : nil
            switch title {
            case "Run tests": return "Running tests"
            case "Run checks": return "Running project checks"
            case "Build application": return "Building application"
            case "Check compilation": return "Checking compilation"
            case "Check application signature": return "Verifying application signature"
            case "Validate HTML", "Validate HTML and script syntax", "Check script syntax": return "Validating application content"
            default:
                let inspection = prefix.count <= 1_200 && !prefix.contains(where: \.isNewline)
                    && BuildActivityGroup.isInspection("Command · completed\n" + String(prefix))
                return inspection ? "Inspecting project files" : "Running command"
            }
        case "fileChange":
            let paths = (item["changes"] as? [JSON] ?? []).compactMap { $0["path"] as? String }
            if paths.count == 1, let path = paths.first, let name = visible((path as NSString).lastPathComponent) {
                return "Editing \(name)"
            }
            return paths.isEmpty ? "Editing project files" : "Editing \(paths.count) files"
        case "mcpToolCall":
            let server = item["server"] as? String
            if ["cua_repl", "mcp__cua_repl"].contains(server ?? "") { return "Using computer interaction" }
            if let server = visible(server) { return "Using \(server)" }
            return "Using application tool"
        case "dynamicToolCall":
            if let tool = visible(item["tool"] as? String) { return "Using \(tool)" }
            return "Using application tool"
        case "collabAgentToolCall":
            return item["tool"] as? String == "wait" ? "Waiting for specialists" : "Coordinating specialists"
        case "subAgentActivity":
            if let path = item["agentPath"] as? String, let name = visible(path.split(separator: "/").last.map(String.init)) {
                return "Specialist: \(name)"
            }
            return "Specialist activity"
        case "imageGeneration": return "Generating image"
        case "imageView": return "Viewing image"
        case "webSearch": return "Searching the web"
        case "reasoning": return "Thinking through the implementation"
        default: return nil
        }
    }

    private static let missingToolError = "No additional error details were provided"

    /// Recognize a Computer Use authorization loop from the actual failed tool result.
    static func computerUseInteractionLimit(_ item: JSON) -> Bool {
        guard item["type"] as? String == "mcpToolCall",
              ["cua_repl", "mcp__cua_repl"].contains(item["server"] as? String ?? "") else { return false }
        let event = toolEvent(item)
        let status = event.split(separator: "\n").first ?? ""
        return (status.hasSuffix(" · failed") || status.hasSuffix(" · errored"))
            && event.localizedCaseInsensitiveContains("input_required did not complete within")
            && event.localizedCaseInsensitiveContains("MRTR rounds")
    }

    /// Normalize completed MCP call failures from the installed App Server's error and result fields.
    static func toolEvent(_ item: JSON, redacting: (String) -> String = ActivityText.redacted) -> String {
        func label(_ value: String) -> String {
            ActivityText.bounded(redacting(value), limit: 256)
                .components(separatedBy: .newlines).joined(separator: " ")
        }
        let server = label(item["server"] as? String ?? "Tool")
        let tool = label(item["tool"] as? String ?? "")
        let reportedStatus = item["status"] as? String ?? ""
        let result = item["result"] as? JSON
        let error = item["error"] as? JSON
        let errorMessage = error?["message"] as? String
        let explicitlyFailed = AccountAccess.reportedBoolean(result?["isError"]) == true
            || error != nil
        let known = ["inProgress", "completed", "failed", "errored", "interrupted", "cancelled", "canceled", "declined"].contains(reportedStatus)
        let status = explicitlyFailed && (!known || reportedStatus == "completed") ? "failed"
            : known ? reportedStatus : "unknown"
        let header = "\(server) · \(tool) · \(status)"
        // Successful tool output can contain arbitrary user data; keep only its activity header.
        guard status == "failed" || status == "errored" else { return header }
        var diagnostics = ""
        func appendDiagnostic(_ value: String?) {
            guard let value else { return }
            let text = redacting(value).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !diagnostics.contains(text) else { return }
            let bounded = ActivityText.bounded(text)
            diagnostics = ActivityText.bounded(diagnostics.isEmpty ? bounded : diagnostics + "\n" + bounded)
        }
        // Prefer the explicit structured error as the leading diagnosis when both forms are present.
        appendDiagnostic(errorMessage)
        for content in result?["content"] as? [Any] ?? [] {
            guard let textContent = content as? JSON, textContent["type"] as? String == "text" else { continue }
            appendDiagnostic(textContent["text"] as? String)
        }
        return header + "\n" + (diagnostics.isEmpty ? missingToolError : diagnostics)
    }

    /// Prefer the verification title and only resolve the fallback preview when needed.
    private static func commandTitle(for command: String?, preview: @autoclosure () -> String?) -> String {
        command.flatMap(VerificationCommandKind.recognize)?.title ?? commandTitle(preview())
    }

    /// Describe commands only from their actual executable or explicit test invocation.
    private static func commandTitle(_ command: String?) -> String {
        guard let command else { return "Command" }
        let tokens = command.split(maxSplits: 2, whereSeparator: \.isWhitespace)
        guard let executable = tokens.first.map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: ";")) }) else { return "Command" }
        let subcommand = tokens.dropFirst().first.map(String.init)
        if executable == "git" && ["status", "diff"].contains(subcommand ?? "") { return "Inspect source changes" }
        switch executable {
        case "cat":
            let redirectsOutput = command.split(whereSeparator: \.isWhitespace).dropFirst().contains { token in
                token.hasPrefix(">") || token.hasPrefix("1>")
            }
            return redirectsOutput ? "Write file content" : "Read file content"
        case "sed":
            return subcommand?.hasPrefix("-i") == true ? "Edit file content" : "Read file content"
        case "tee": return "Write file content"
        case "head", "tail": return "Read file content"
        case "pwd", "ls", "find", "rg": return "Inspect workspace"
        case "python", "python3": return "Run Python"
        case "node": return "Run Node.js"
        case "command", "which": return "Check available tools"
        case "codesign": return "Run code signing tool"
        default: return "Command"
        }
    }

    /// Prefer explicit diagnostics; a successful test summary is not evidence of command failure.
    private static func failurePreview(_ output: Substring, skipping headerLines: Int, recordedExitCode: Int?) -> String? {
        var remaining = output.utf8[...]
        var skipped = 0
        var exitStatus: String?
        if let recordedExitCode, recordedExitCode != 0 {
            exitStatus = "Exit code: \(recordedExitCode)"
        }
        var failedLine: String?
        while !remaining.isEmpty {
            let end = remaining.firstIndex(of: 10) ?? remaining.endIndex
            let bytes = remaining[..<end]
            remaining = remaining[end...].dropFirst()
            if skipped < headerLines {
                skipped += 1
                continue
            }
            let lineBytes = bytes.last == 13 ? bytes.dropLast() : bytes
            let line = String(decoding: lineBytes, as: UTF8.self)
            let value = line.lowercased()
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("error:") || trimmed.hasPrefix("fatal:") || trimmed.contains("exception:")
                || trimmed.contains(": error:") || trimmed.contains("error: ") {
                return line
            }
            if exitStatus == nil, trimmed.hasPrefix("exit code:") || trimmed.hasPrefix("exit status:"),
               let code = trimmed.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).last
                .flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), code != 0 {
                exitStatus = line
            }
            if failedLine == nil, value.contains("failed"), !value.contains("test result: ok"),
               value.range(of: #"\b0 failed\b"#, options: .regularExpression) == nil {
                failedLine = line
            }
        }
        return exitStatus ?? failedLine
    }

    /// Cap display previews at a character boundary without counting the entire string.
    private static func boundedPreview(_ text: String) -> String {
        guard let boundary = text.index(text.startIndex, offsetBy: 1_200, limitedBy: text.endIndex),
              boundary < text.endIndex else { return text }
        return String(text[..<boundary]) + "…"
    }

    /// Drop the shell launch prefix from the displayed preview while retaining the original output.
    private static func commandPreview(_ line: String) -> String {
        let prefixes = ["/bin/zsh -lc ", "/bin/bash -lc ", "/bin/sh -c "]
        guard let prefix = prefixes.first(where: { line.hasPrefix($0) }) else { return line }
        return String(line.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }
}

/// Adjacent recorded inspection steps retain their original row offsets and complete available details.
struct BuildActivityGroup: Identifiable, Equatable, Sendable {
    let inspection: Bool
    var entries: [(offset: Int, element: String)]
    var id: Int { entries[0].offset }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.inspection == rhs.inspection && lhs.entries.elementsEqual(rhs.entries) {
            $0.offset == $1.offset && $0.element == $1.element
        }
    }

    /// Group adjacent uncomplicated inspections without changing event identity or order.
    static func group(_ entries: [(offset: Int, element: String)]) -> [Self] {
        var groups: [Self] = []
        for entry in entries { append(entry, to: &groups) }
        return groups
    }

    /// Preserve a group's first row identity when subsequent inspections arrive.
    static func append(_ entry: (offset: Int, element: String), to groups: inout [Self]) {
        append(entry, inspection: isInspection(entry.element), to: &groups)
    }

    /// Reuse the classification of an unchanged retained activity record.
    fileprivate static func append(_ entry: (offset: Int, element: String), inspection: Bool, to groups: inout [Self]) {
        if inspection, groups.last?.inspection == true {
            groups[groups.count - 1].entries.append(entry)
        } else {
            groups.append(Self(inspection: inspection, entries: [entry]))
        }
    }

    static func isInspection(_ raw: String) -> Bool {
        isInspection(BuildActivity.commandRecord(in: raw))
    }

    /// Classify an already decoded command for compact grouping.
    fileprivate static func isInspection(_ commandRecord: BuildActivity.CommandRecord?) -> Bool {
        guard let record = commandRecord, record.status == "completed",
              var command = BuildActivity.nonemptyCommand(record.command),
              command.index(command.startIndex, offsetBy: 1_201, limitedBy: command.endIndex) == nil,
              !command.contains(where: \.isNewline) else { return false }
        if let prefix = ["/bin/zsh -lc ", "/bin/bash -lc ", "/bin/sh -c "].first(where: { command.hasPrefix($0) }) {
            let payload = command.dropFirst(prefix.count)
            guard let quote = payload.first, ["\"", "'"].contains(quote), payload.last == quote else { return false }
            let script = payload.dropFirst().dropLast()
            guard !script.contains(quote) else { return false }
            command = String(script)
        }
        guard let words = inspectionWords(command), let executable = words.first else { return false }
        if ["cat", "head", "tail", "ls", "pwd", "wc", "nl"].contains(executable) { return true }
        if executable == "rg" {
            // A later "--" may be the value of an option, such as "-e --".
            return words.dropFirst().first == "--" || !words.contains { $0.hasPrefix("--pre") }
        }
        if executable == "git" { return words.dropFirst().first == "status" }
        if executable == "sed", words.count >= 4, words[1] == "-n" {
            // Restrict sed to numeric line display; scripts can execute commands or write files.
            return words[2].range(of: #"^[0-9]+(,[0-9]+)?p$"#, options: .regularExpression) != nil
                && words.dropFirst(3).allSatisfy { !$0.hasPrefix("-") }
        }
        return false
    }

    /// Recognize literal shell words without evaluating expansions or treating chained commands as inspections.
    private static func inspectionWords(_ command: String) -> [String]? {
        var words: [String] = []
        var word = ""
        var hasWord = false
        var quote: Character?
        for character in command {
            if character == "\\" || character == "`" || character == "$" { return nil }
            if let current = quote {
                if character == current { quote = nil }
                else { word.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                hasWord = true
            } else if ";&|<>(){}*?[".contains(character) || (character == "#" && !hasWord) {
                return nil
            } else if character == " " || character == "\t" {
                if hasWord {
                    words.append(word)
                    word = ""
                    hasWord = false
                }
            } else {
                word.append(character)
                hasWord = true
            }
        }
        guard quote == nil else { return nil }
        if hasWord { words.append(word) }
        return words
    }
}

/// A stable row and its displacement from the top of the unfiltered viewport.
struct BuildActivityReadingAnchor: Equatable {
    let id: BuildActivityDisplayRow.ID
    let offset: CGFloat
    let precedingRows: Int

    /// Capture the first intersecting row, including a partially clipped row.
    static func capture(frames: [BuildActivityDisplayRow.ID: CGRect], viewport: CGRect) -> Self? {
        guard !viewport.isEmpty, let (id, frame) = frames.lazy.filter({
            $0.value.maxY > viewport.minY && $0.value.minY < viewport.maxY
        }).min(by: { $0.value.minY < $1.value.minY }) else { return nil }
        let precedingRows = frames.values.count { $0.minY < frame.minY }
            + frames.prefix(while: { $0.key != id }).count { $0.value.minY == frame.minY }
        return Self(id: id, offset: frame.minY - viewport.minY, precedingRows: precedingRows)
    }

    /// Translate the retained row's new position into the desired viewport origin.
    func scrollOffset(in frames: [BuildActivityDisplayRow.ID: CGRect]) -> CGFloat? {
        frames[id].map { max(0, $0.minY - offset) }
    }
}

/// Represent an inspection disclosure and its expanded events as separate windowed rows.
enum BuildActivityDisplayRow: Equatable, Identifiable, Sendable {
    enum ID: Hashable, Sendable {
        case inspection(Int), event(Int)

        /// Translate saved offsets into the timeline's presentation coordinates.
        func shifted(by base: Int) -> Self {
            switch self {
            case let .inspection(offset): return .inspection(base + offset)
            case let .event(offset): return .event(base + offset)
            }
        }
    }

    case inspection(offset: Int, count: Int)
    case event(offset: Int, raw: String)

    var id: ID {
        switch self {
        case let .inspection(offset, _): return .inspection(offset)
        case let .event(offset, _): return .event(offset)
        }
    }

    /// Flatten visible groups so a large expanded inspection has one layout target per event.
    static func rows(_ groups: ArraySlice<BuildActivityGroup>, compact: Bool, expanded: Set<Int>) -> [Self] {
        var result: [Self] = []
        for group in groups {
            if compact && group.inspection {
                result.append(.inspection(offset: group.id, count: group.entries.count))
                guard expanded.contains(group.id) else { continue }
            }
            for entry in group.entries {
                result.append(.event(offset: entry.offset, raw: entry.element))
            }
        }
        return result
    }
}

/// Keep command disclosures tied to retained occurrences in the published project history.
struct BuildActivityDisclosures: Equatable {
    private(set) var entries: Set<BuildActivityDisplayRow.ID> = []

    /// Apply a row action only if that occurrence is still present in the displayed history.
    mutating func setExpanded(_ expanded: Bool, for id: BuildActivityDisplayRow.ID, in feed: BuildActivityFeed) {
        guard feed.eventOffset(for: id) != nil else { return }
        if expanded { entries.insert(id) }
        else { entries.remove(id) }
    }

    /// Drop evicted disclosures and clear them when the project history changes.
    mutating func reconcile(from previous: BuildActivityFeed, to feed: BuildActivityFeed) {
        guard previous.projectID == feed.projectID else {
            entries.removeAll()
            return
        }
        entries = entries.filter { feed.eventOffset(for: $0) != nil }
    }
}

/// Incrementally project a single saved history into visible groups and failure navigation.
struct BuildActivityFeed: Sendable {
    /// Saved metadata identifies the records even when successive snapshots have identical text.
    struct History: Sendable {
        let projectID: UUID
        let discardedCount: Int
    }

    /// Offset-independent classifications survive retention shifts without reparsing command output.
    private struct Record: Sendable {
        let inspection: Bool
        let activity: BuildActivity
        let evidence: BuildRunEvidence

        init(_ raw: String) {
            let commandRecord = BuildActivity.commandRecord(in: raw)
            inspection = BuildActivityGroup.isInspection(commandRecord)
            activity = BuildActivity(raw, commandRecord: commandRecord)
            var evidence = BuildRunEvidence()
            evidence.record(raw, offset: 0, parsed: activity, commandRecord: commandRecord)
            self.evidence = evidence
        }
    }

    private var source: [String] = []
    private var records: [String: Record] = [:]
    private var rowActivities: [Int: BuildActivity] = [:]
    private var omittedSummaryOffset: Int?
    private var omittedSummary: String?
    private var presentationBase = 0
    private(set) var projectID: UUID?
    private var allRows: [BuildActivityDisplayRow] = []
    private var compactRows: [BuildActivityDisplayRow] = []
    private struct InspectionRows: Sendable {
        let header: Int
        let events: Range<Int>
    }
    private var inspectionRows: [Int: InspectionRows] = [:]
    private var earlierAllCount = 0
    private var earlierCompactCount = 0
    private(set) var groups: [BuildActivityGroup] = []
    private(set) var lastFailureOffset: Int?
    private(set) var currentRunGroupIndex: Int = 0
    private(set) var evidence = BuildRunEvidence()
    private(set) var currentRunStartOffset: Int?
    var hasRunBoundary: Bool { currentRunStartOffset != nil }

    /// Identify whether the prepared evidence has caught up to the current saved terminal history.
    func matchesSnapshot(_ events: [String], summary: String?, history: History) -> Bool {
        projectID == history.projectID && presentationBase == history.discardedCount &&
            source.count == events.count && source.last == events.last && omittedSummary == summary
    }

    /// Distinguish the latest run from previous saved history without discarding any events.
    var currentGroups: ArraySlice<BuildActivityGroup> { groups.dropFirst(currentRunGroupIndex) }
    var earlierGroups: ArraySlice<BuildActivityGroup> { groups.prefix(currentRunGroupIndex) }

    /// Retrieve presentation details prepared with the same snapshot as the row offsets.
    func activity(at offset: Int) -> BuildActivity? { rowActivities[offset] }

    /// Read prepared rows without rebuilding the saved timeline during view updates.
    func displayRows(compact: Bool, includingEarlier: Bool, expanded: Set<Int>) -> ArraySlice<BuildActivityDisplayRow> {
        if !compact { return allRows.dropFirst(includingEarlier ? 0 : earlierAllCount) }
        let start = includingEarlier ? 0 : earlierCompactCount
        guard !expanded.isEmpty else { return compactRows.dropFirst(start) }
        var extraRows = 0
        var inspections = expanded.compactMap { id -> InspectionRows? in
            guard let inspection = inspectionRows[id], inspection.header >= start else { return nil }
            extraRows += inspection.events.count
            return inspection
        }
        guard !inspections.isEmpty else { return compactRows.dropFirst(start) }
        inspections.sort { $0.header < $1.header }
        var result: [BuildActivityDisplayRow] = []
        result.reserveCapacity(compactRows.count - start + extraRows)
        var cursor = start
        for inspection in inspections {
            result.append(contentsOf: compactRows[cursor...inspection.header])
            result.append(contentsOf: allRows[inspection.events])
            cursor = inspection.header + 1
        }
        result.append(contentsOf: compactRows[cursor...])
        return result[...]
    }

    /// Count the rows in earlier runs for a jump to the most recent earlier record.
    func earlierRowCount(compact: Bool, expanded: Set<Int>) -> Int {
        if !compact { return earlierAllCount }
        return expanded.reduce(earlierCompactCount) { count, id in
            guard let inspection = inspectionRows[id], inspection.header < earlierCompactCount else { return count }
            return count + inspection.events.count
        }
    }

    /// Keep retained rows identified by their original position as the saved history drops its oldest records.
    func presentationID(for id: BuildActivityDisplayRow.ID) -> BuildActivityDisplayRow.ID {
        id.shifted(by: presentationBase)
    }

    /// Resolve an action from a rendered row against the currently displayed snapshot.
    func eventOffset(for id: BuildActivityDisplayRow.ID) -> Int? {
        guard case let .event(offset) = id.shifted(by: -presentationBase),
              rowActivities[offset] != nil else { return nil }
        return offset
    }

    /// Keep an open inspection group reachable when trimming changes its first member.
    func retainedInspectionOffsets(_ expanded: Set<Int>, from previous: Self) -> Set<Int> {
        guard !expanded.isEmpty, projectID == previous.projectID else { return [] }
        return Set(expanded.compactMap { id in
            guard let index = previous.inspectionRows[id]?.events.last,
                  let offset = eventOffset(for: previous.presentationID(for: previous.allRows[index].id)) else { return nil }

            // The offset is visible in this feed, so the last group starting at or before it owns it.
            var lower = 0
            var upper = groups.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if groups[middle].id <= offset { lower = middle + 1 }
                else { upper = middle }
            }
            guard lower > 0, groups[lower - 1].inspection else { return nil }
            return groups[lower - 1].id
        })
    }

    /// Rebuild when history was replaced or its omitted summary changed; report invalidated event offsets.
    @discardableResult mutating func refresh(_ events: [String], excludingSummary summary: String?) -> Bool {
        rebuild(events, excludingSummary: summary, shouldStop: { false }) ?? false
    }

    /// Prepare a complete, cancellable replacement from a value snapshot away from the main actor.
    func projected(_ events: [String], excludingSummary summary: String?,
                   history: History? = nil) async -> (feed: Self, offsetsChanged: Bool)? {
        guard !Task.isCancelled else { return nil }
        let worker = Task.detached(priority: .userInitiated) { () -> (feed: Self, offsetsChanged: Bool)? in
            let contextChanged = self.projectID != history?.projectID
            var feed = contextChanged ? Self() : self
            feed.projectID = history?.projectID
            let offsetsChanged = feed.rebuild(events, excludingSummary: summary,
                                              savedBase: history?.discardedCount, shouldStop: { Task.isCancelled })
            guard offsetsChanged != nil || contextChanged,
                  !Task.isCancelled else { return nil }
            return (feed, contextChanged || offsetsChanged == true)
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    /// Classify records and recompute offsets against one consistent saved history.
    private mutating func rebuild(_ events: [String], excludingSummary summary: String?, savedBase: Int? = nil,
                                  shouldStop: () -> Bool) -> Bool? {
        guard !shouldStop() else { return nil }
        let baseChanged = savedBase.map { $0 != presentationBase } ?? false
        let sameHistory = !baseChanged && events.count == source.count && events == source
        if sameHistory, summary == omittedSummary { return nil }
        let existingOffsetsMatch = sameHistory || (!baseChanged && events.count > source.count
            && events.prefix(source.count).elementsEqual(source))
        let excluded = summary.flatMap { summary in
            if existingOffsetsMatch, summary == omittedSummary {
                return events[source.count...].lastIndex(of: summary) ?? omittedSummaryOffset
            }
            return events.lastIndex(of: summary)
        }
        let appendOnly = excluded == omittedSummaryOffset && existingOffsetsMatch
        if let savedBase {
            presentationBase = savedBase
        } else if !existingOffsetsMatch {
            // Only reuse identities for an exact retained suffix. Give a replaced history a fresh range.
            let firstRetained = events.first.flatMap { first in
                source.indices.dropFirst(max(0, source.count - events.count)).first { index in
                    source[index] == first && source[index...].elementsEqual(events.prefix(source.count - index))
                }
            }
            presentationBase += firstRetained ?? source.count
        }
        let previousRecords = appendOnly ? [:] : records
        if !appendOnly {
            records = [:]
            rowActivities.removeAll(keepingCapacity: true)
            groups = []
            lastFailureOffset = nil
            currentRunGroupIndex = 0
            evidence = BuildRunEvidence()
            currentRunStartOffset = nil
        }
        let start = appendOnly ? source.count : 0
        let lastBoundary = events[start..<events.count].lastIndex(where: Self.isRunBoundary)
        let evidenceStart = lastBoundary ?? start
        let previousVisibleCount = rowActivities.count
        let previousGroupCount = groups.count
        let previousTailCount = groups.last?.entries.count ?? 0
        for index in start..<events.count {
            if shouldStop() { return nil }
            let event = events[index]
            // Only the latest boundary determines the current run's rows and evidence.
            if index == lastBoundary {
                lastFailureOffset = nil
                currentRunGroupIndex = groups.count
                evidence = BuildRunEvidence()
                currentRunStartOffset = index
            }
            guard index != excluded else { continue }
            let record: Record
            if let cached = records[event] {
                record = cached
            } else {
                if let cached = previousRecords[event] {
                    record = cached
                } else {
                    guard Self.isVisible(event) else { continue }
                    record = Record(event)
                }
                records[event] = record
            }
            rowActivities[index] = record.activity
            BuildActivityGroup.append((index, event), inspection: record.inspection, to: &groups)
            if index >= evidenceStart, evidence.append(record.evidence, offset: index) { lastFailureOffset = index }
        }
        guard !shouldStop() else { return nil }
        source = events
        omittedSummaryOffset = excluded
        omittedSummary = summary
        if appendOnly, lastBoundary == nil, rowActivities.count == previousVisibleCount {
            return false
        }
        let firstUpdatedGroup = appendOnly ? previousGroupCount : 0
        if appendOnly {
            // Extend the existing inspection projection before adding any new groups.
            if let group = groups.prefix(previousGroupCount).last,
               group.entries.count > previousTailCount,
               let inspection = inspectionRows[group.id] {
                compactRows[inspection.header] = .inspection(offset: group.id, count: group.entries.count)
                for entry in group.entries.dropFirst(previousTailCount) {
                    if shouldStop() { return nil }
                    allRows.append(.event(offset: entry.offset, raw: entry.element))
                }
                inspectionRows[group.id] = InspectionRows(
                    header: inspection.header, events: inspection.events.lowerBound..<allRows.count
                )
            }
        } else {
            allRows = []
            compactRows = []
            inspectionRows = [:]
        }
        allRows.reserveCapacity(rowActivities.count)
        for groupIndex in firstUpdatedGroup..<groups.count {
            if shouldStop() { return nil }
            let group = groups[groupIndex]
            if groupIndex == currentRunGroupIndex {
                earlierAllCount = allRows.count
                earlierCompactCount = compactRows.count
            }
            let events = allRows.count..<(allRows.count + group.entries.count)
            if group.inspection {
                inspectionRows[group.id] = InspectionRows(header: compactRows.count, events: events)
                compactRows.append(.inspection(offset: group.id, count: events.count))
            }
            for entry in group.entries {
                let row = BuildActivityDisplayRow.event(offset: entry.offset, raw: entry.element)
                allRows.append(row)
                if !group.inspection { compactRows.append(row) }
            }
        }
        if currentRunGroupIndex == groups.count {
            earlierAllCount = allRows.count
            earlierCompactCount = compactRows.count
        }
        return !existingOffsetsMatch
    }

    /// Check for visible activity before displaying the initial empty state.
    static func hasVisibleEvents(_ events: [String], excludingSummary summary: String?) -> Bool {
        var summaryToSkip = summary
        for event in events.reversed() {
            if event == summaryToSkip {
                summaryToSkip = nil
            } else if isVisible(event) {
                return true
            }
        }
        return false
    }

    /// Search saved event text and readable row titles, keeping the original event identity.
    static func search(_ events: [String], excludingSummary summary: String?, query: String,
                       filter: BuildActivityFilter, allRuns: Bool) -> [BuildActivitySearchMatch] {
        guard !Task.isCancelled else { return [] }
        let start = allRuns ? 0 : events.lastIndex(where: Self.isRunBoundary) ?? 0
        let scope = events[start...]
        var summaryToSkip = summary
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var matches: [BuildActivitySearchMatch] = []
        for offset in scope.indices.reversed() {
            if Task.isCancelled { return [] }
            let raw = events[offset]
            if let candidate = summaryToSkip, raw == candidate {
                summaryToSkip = nil
                continue
            }
            guard isVisible(raw), filter.includes(raw) else { continue }
            if term.isEmpty || raw.localizedStandardContains(term)
                || BuildActivity.searchTitle(in: raw).localizedStandardContains(term) {
                matches.append(BuildActivitySearchMatch(offset: offset, raw: raw))
            }
        }
        matches.reverse()
        return matches
    }

    private static func isVisible(_ event: String) -> Bool {
        guard !event.hasPrefix("Started:") && !event.hasPrefix("reasoning:") && !event.hasPrefix("userMessage:") else { return false }
        // A directive-only record must begin with that directive after whitespace. Avoid
        // searching the output of every command again when retained activity is projected.
        let start = event.unicodeScalars.drop(while: CharacterSet.whitespacesAndNewlines.contains).startIndex
        return !event[start...].hasPrefix("::browser-complete{title=") || !ActivityText.agentNarrative(event).isEmpty
    }

    /// Find request boundaries in the saved event stream.
    private static func isRunBoundary(_ event: String) -> Bool {
        event.hasPrefix("Build requested · revision ") || event.hasPrefix("Improvement run requested · ")
    }
}

/// Filter recorded activity while retaining exact evidence counter semantics for edits, checks and failures.
enum BuildActivityFilter: String, CaseIterable {
    case all = "All events"
    case edits = "File changes"
    case commands = "Completed commands"
    case checks = "Checks"
    case failures = "Failures"
    case specialists = "Specialists"

    func includes(_ raw: String) -> Bool {
        switch self {
        case .all: return true
        case .edits: return raw.hasPrefix("File changes · completed\n")
        case .commands: return BuildRunEvidence.isCompletedCommand(raw)
        case .checks: return BuildRunEvidence.isCompletedCheck(raw)
        case .failures: return BuildActivity.isFailure(raw)
        case .specialists: return BuildActivity.isSpecialistRecord(raw)
        }
    }
}

struct BuildActivitySearchMatch: Identifiable {
    let offset: Int
    let raw: String
    var id: Int { offset }
}

/// Summarize recorded outcomes since the latest explicit request. Counts are events, not unique files or productive time.
struct BuildRunEvidence: Sendable {
    private(set) var changeRecords = 0
    private(set) var completedCommands = 0
    private(set) var recognizedChecks = 0
    private(set) var completedChecks = 0
    private(set) var failedSteps = 0
    private(set) var lastChangeOffset: Int?
    private(set) var lastCommandOffset: Int?
    private(set) var lastCheckOffset: Int?
    private(set) var lastChangeDetail: String?
    private(set) var namedPaths = Set<String>()
    private(set) var skippedAutomaticRoutines = false
    private(set) var routineOnly = false

    /// Describe the checks shown in the Build inspector when verification was attempted.
    var verificationSummary: String? {
        guard recognizedChecks > 0 else { return nil }
        return "\(completedChecks) of \(recognizedChecks) checks confirmed"
    }

    /// Count completed command records that contain an actual command.
    static func isCompletedCommand(_ raw: String) -> Bool {
        BuildActivity.completedCommand(in: raw)
    }

    /// Recognize completed verification commands without equating arbitrary command success with a test.
    static func isCompletedCheck(_ raw: String) -> Bool {
        BuildActivity.confirmedVerification(in: raw)
    }

    /// Count explicit file-change, command, recognized verification and failure records independently.
    @discardableResult mutating func record(_ raw: String, offset: Int) -> Bool {
        record(raw, offset: offset, parsed: nil, commandRecord: BuildActivity.commandRecord(in: raw))
    }

    /// Count evidence using the command and row already prepared by the caller.
    @discardableResult fileprivate mutating func record(
        _ raw: String, offset: Int, parsed: BuildActivity?, commandRecord: BuildActivity.CommandRecord?
    ) -> Bool {
        if raw == "Automatic improvement routines skipped for this request" { skippedAutomaticRoutines = true }
        if raw.hasPrefix("Improvement run requested · ") { routineOnly = true }
        let failed = parsed.map { $0.result == "failed" || $0.result == "errored" } ?? BuildActivity.isFailure(raw)
        if failed { failedSteps += 1 }
        if raw.hasPrefix("File changes · completed\n") {
            changeRecords += 1
            lastChangeOffset = offset
            let activity = parsed ?? BuildActivity(raw)
            lastChangeDetail = activity.detail
            namedPaths.formUnion(activity.namedPaths)
        }
        if let record = commandRecord,
           let command = BuildActivity.nonemptyCommand(record.command) {
            let completed = record.status == "completed"
            if completed {
                completedCommands += 1
                lastCommandOffset = offset
            }
            let check = VerificationCommandKind.evidence(command, exitCode: completed ? record.exitCode : nil)
            if check.recognized { recognizedChecks += 1 }
            if check.confirmed {
                completedChecks += 1
                lastCheckOffset = offset
            }
        }
        return failed
    }

    /// Accumulate one previously classified record at its current retained offset.
    @discardableResult fileprivate mutating func append(_ record: Self, offset: Int) -> Bool {
        changeRecords += record.changeRecords
        completedCommands += record.completedCommands
        recognizedChecks += record.recognizedChecks
        completedChecks += record.completedChecks
        failedSteps += record.failedSteps
        if record.changeRecords > 0 {
            lastChangeOffset = offset
            lastChangeDetail = record.lastChangeDetail
            namedPaths.formUnion(record.namedPaths)
        }
        if record.completedCommands > 0 { lastCommandOffset = offset }
        if record.completedChecks > 0 { lastCheckOffset = offset }
        skippedAutomaticRoutines = skippedAutomaticRoutines || record.skippedAutomaticRoutines
        routineOnly = routineOnly || record.routineOnly
        return record.failedSteps > 0
    }
}

/// Calculate which currently retained records a lower local history limit would remove.
struct BuildActivityRetentionImpact {
    let counts: (projects: Int, events: Int)

    init(eventCounts: [Int], limit: Int) {
        let affected = eventCounts.map { max(0, $0 - limit) }.filter { $0 > 0 }
        counts = (affected.count, affected.reduce(0, +))
    }
}

/// Describe the configured automatic workload, with a duration target counted once per routine invocation.
struct BuildAutomaticPlan {
    let passes: Int
    let minimumMinutes: Int

    init(_ routines: [ImprovementRoutine]) {
        let automatic = routines.filter { $0.valid && $0.automatic }
        passes = ImprovementPass.queue(automatic, automatic: true).count
        let minutes = automatic.reduce(0.0) { $0 + ($1.minimumSeconds / 60) }
        minimumMinutes = Int(min(Double(Int.max / 2), minutes))
    }

    /// Display the actual pass count and summed active-time targets without multiplying by passes.
    var summary: String {
        guard passes > 0 else { return "Manual routines only" }
        let passesLabel = "\(passes) automatic \(passes == 1 ? "pass" : "passes")"
        guard minimumMinutes > 0 else { return passesLabel }
        let hours = minimumMinutes / 60
        let minutes = minimumMinutes % 60
        let duration = hours == 0 ? "\(minutes)m" : minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
        return "\(passesLabel) · \(duration) minimum"
    }
}

/// Present a saved completion using only the recorded status, agent text and routine outcomes.
struct BuildCompletionReport {
    private static let terminalStatuses: Set<String> = ["completed", "failed", "interrupted", "paused", "disconnected", "errored", "cancelled", "canceled"]
    private static let timingMarkerPrefix = Data(" · minimum ".utf8)
    let status: String
    let taskOutcome: DevelopmentTaskOutcome?
    let deliveryLabel: String?
    let hasSpecificationWorkRemaining: Bool
    let hasProgressRemaining: Bool
    let activityWarning: Bool
    let unsupportedCompletionClaim: Bool
    let noWorkRecorded: Bool
    let summary: String?
    let routineResults: [String]
    let timing: String?
    let turnCounts: String?
    let historyUnconfirmed: Bool
    let endReason: String?

    /// Check whether the report can be displayed without walking saved activity.
    static func isAvailable(for project: Project) -> Bool {
        terminalStatuses.contains(project.buildStatus.lowercased()) || project.buildSummary?.isEmpty == false
    }

    init?(_ project: Project) {
        guard Self.isAvailable(for: project) else { return nil }
        status = project.buildStatus
        endReason = project.buildEndReason
        taskOutcome = project.taskOutcome
        deliveryLabel = project.taskDeliveryLabel
        hasSpecificationWorkRemaining = project.hasSpecificationWorkRemaining
        hasProgressRemaining = project.hasProgressRemaining
        activityWarning = project.buildActivityWarning == true
        unsupportedCompletionClaim = project.developmentTaskRun?.outcome == .complete && project.developmentTaskRun?.observedWork != true
        noWorkRecorded = project.developmentTaskRun?.endedWithoutObservedWork == true
        summary = project.buildSummary.flatMap { $0.isEmpty ? nil : $0 }
        historyUnconfirmed = project.buildStatus == "History unavailable" || project.buildStatus.contains("still active")
            || project.buildStatus.lowercased().hasPrefix("disconnected") || project.buildSubmissionPending == true
        let start = project.improvementProgress == nil ? nil : project.events.lastIndex {
            $0.hasPrefix("Build requested · revision ") || $0.hasPrefix("Improvement run requested · ")
        }
        if project.improvementProgress != nil, start != nil || project.buildHistoryTrimmed == true {
            let states = ["completed", "failed", "interrupted", "cancelled", "canceled", "errored"]
            var outcomes: [String] = []
            var counts: [String: Int] = [:]
            for event in project.events.dropFirst(start.map { $0 + 1 } ?? 0) {
                if let state = states.first(where: { event.hasPrefix("Improvement \($0) · ") }) {
                    outcomes.append(event)
                    counts[state, default: 0] += 1
                } else if event.hasPrefix("Improvement evidence · ") || Self.containsTimingMarker(event) {
                    outcomes.append(event)
                }
            }
            routineResults = outcomes
            let labels = states.compactMap { state in counts[state].map { "\($0) \(state)" } }
            turnCounts = labels.isEmpty ? nil : labels.joined(separator: " · ")
        } else {
            routineResults = []
            turnCounts = nil
        }
        if let recordedTiming = project.improvementTiming, !routineResults.contains(recordedTiming) {
            timing = recordedTiming
        } else { timing = nil }
    }

    /// Most activity contains large diagnostics with no timing marker. Reject those using
    /// a byte search before applying the original character-level match to the rare hits.
    private static func containsTimingMarker(_ event: String) -> Bool {
        Data(event.utf8).range(of: timingMarkerPrefix) != nil
            && (event.contains(" · minimum met · ") || event.contains(" · minimum unmet · "))
    }

    /// Copy the same status and recorded details shown in the report, including the exact agent summary.
    var clipboardText: String {
        var sections = ["Development status: \(status)"]
        if let endReason { sections.append("Development end reason: " + endReason) }
        if let deliveryLabel { sections.append("Task delivery: " + deliveryLabel) }
        if activityWarning { sections.append(Project.activityWarningDetail) }
        if unsupportedCompletionClaim { sections.append("The agent declared completion, but no successful work activity was recorded for the task turn.") }
        if noWorkRecorded, !unsupportedCompletionClaim {
            sections.append(hasSpecificationWorkRemaining ? "No successful work activity was recorded. Review the report before continuing development from the current specification." : "No successful work activity was recorded. Retry the original task in a fresh development session.")
        }
        if historyUnconfirmed { sections.append("Current development history is unconfirmed.") }
        if let turnCounts { sections.append("Recorded improvement turns: " + turnCounts) }
        if let timing { sections.append(timing) }
        if !routineResults.isEmpty { sections.append(routineResults.joined(separator: "\n")) }
        sections.append(summary ?? "No agent summary was recorded.")
        return sections.joined(separator: "\n\n")
    }
}

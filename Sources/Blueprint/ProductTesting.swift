import Foundation
import CryptoKit

/// User-selected scope for a dedicated product review.
struct ProductTestConfiguration: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case full = "Full product review"
        case focused = "Focused review"
        case retest = "Retest"
        var id: String { rawValue }
    }

    var mode: Mode = .full
    var focus = ""
    var instructions = ""
    var environment = ""
    var specialists = 10
    var minutes = 0
    var agentLimit: Int { min(24, max(1, specialists)) }
    var valid: Bool { mode != .focused || !focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// One discovered, independently reportable coverage item.
struct ProductTestCheck: Codable, Identifiable, Equatable {
    enum Status: String, Codable, CaseIterable {
        case pending, passed, issue, blocked, inapplicable
        var label: String {
            switch self {
            case .pending: return "Outstanding"
            case .passed: return "Passed"
            case .issue: return "Issue found"
            case .blocked: return "Blocked"
            case .inapplicable: return "Inapplicable"
            }
        }
    }
    enum Method: String, Codable, CaseIterable {
        case runtime, automated, source, observation
        var label: String { rawValue.capitalized }
    }

    var id: String
    var title: String
    var status: Status = .pending
    var method: Method?
    var evidence = ""

    /// Initial disciplines for full reviews; the lead expands this list as it discovers the project.
    static let disciplines: [Self] = [
        .init(id: "product", title: "Product and feature completeness"),
        .init(id: "experience", title: "User experience and usability"),
        .init(id: "visual", title: "Visual design and layout"),
        .init(id: "branding", title: "Branding and content"),
        .init(id: "accessibility", title: "Accessibility and inclusion"),
        .init(id: "functionality", title: "Functionality and reliability"),
        .init(id: "performance", title: "Performance and efficiency"),
        .init(id: "security", title: "Security and privacy"),
        .init(id: "engineering", title: "Engineering and regression"),
        .init(id: "delivery", title: "Documentation and delivery")
    ]
}

/// A consolidated test finding linked to the existing recommendation lifecycle.
struct ProductTestFinding: Codable, Identifiable, Equatable {
    enum Category: String, Codable, CaseIterable {
        case defect, incomplete, improvement, feature, observation
        var label: String {
            switch self {
            case .defect: return "Defect"
            case .incomplete: return "Incomplete requirement"
            case .improvement: return "Improvement"
            case .feature: return "New feature"
            case .observation: return "Needs investigation"
            }
        }
    }

    var id = UUID()
    var key: String
    var title: String
    var discipline: String
    var area: String
    var category: Category
    var priority: ImprovementWorkItem.Priority
    var method: ProductTestCheck.Method
    var observed: String
    var expected: String
    var evidence: String
    var action: String
    var acceptance: String
    var requirementPath: String?
    var requirementQuote: String?
    var confirmedRequirement: Bool = false
    var approved: Bool = false
    var resolved: Bool = false
    var runID: UUID
    var revision: String
    var sourceTurn: String
    var previousEvidence: [String] = []

    /// Use the exact finding evidence in the reviewed development task.
    var reason: String {
        "\(area) · \(category.label) · \(method.label)\nObserved: \(observed)\nExpected: \(expected)\nEvidence: \(evidence)"
    }
    var proposedAction: String { "\(action)\nAcceptance: \(acceptance)" }
    var canImplement: Bool { category != .observation }
}

/// Durable record of a dedicated test turn and its attributed coverage.
struct ProductTestRun: Codable, Identifiable, Equatable {
    enum Status: String, Codable {
        case preparing, running, completed, partial, interrupted, failed, uncertain
        var label: String { rawValue.capitalized }
        var inProgress: Bool { self == .preparing || self == .running }
    }

    var id = UUID()
    var configuration: ProductTestConfiguration
    var revision: String
    var startedAt = Date()
    var finishedAt: Date?
    var status: Status = .preparing
    var threadID: String?
    var turnID: String?
    var submissionPending = false
    var baseline = ""
    var checks: [ProductTestCheck]
    var summary = ""
    var findingIDs: [UUID] = []
    var diagnostics: [String] = []
    var recordedItems: [String] = []

    init(configuration: ProductTestConfiguration, revision: String, findings: [ProductTestFinding], continuing: [ProductTestCheck]? = nil) {
        self.configuration = configuration
        self.revision = revision
        if let continuing { checks = continuing }
        else {
            switch configuration.mode {
            case .full: checks = ProductTestCheck.disciplines
            case .focused: checks = [.init(id: "focus", title: configuration.focus)]
            case .retest: checks = findings.filter { !$0.resolved }.map { .init(id: "retest-" + $0.key, title: $0.title) }
            }
        }
    }

    var checkedCount: Int { checks.filter { [.passed, .issue, .inapplicable].contains($0.status) }.count }
    var coverageComplete: Bool { !checks.isEmpty && checkedCount == checks.count && !baseline.isEmpty }
    var coverageLabel: String { "\(checkedCount) of \(checks.count) checks covered" }
}

/// Validate completed public agent reports before treating them as coverage or findings.
enum ProductTestReport {
    static let checkPrefix = "Blueprint test check: "
    static let findingPrefix = "Blueprint test finding: "
    static let baselinePrefix = "Blueprint test baseline: "
    static let retestPrefix = "Blueprint test retest: "

    struct Check: Decodable {
        let id: String
        let title: String
        let status: ProductTestCheck.Status
        let method: ProductTestCheck.Method?
        let evidence: String?
    }
    struct Finding: Decodable {
        let key: String
        let title: String
        let discipline: String
        let area: String
        let category: ProductTestFinding.Category
        let priority: ImprovementWorkItem.Priority
        let method: ProductTestCheck.Method
        let observed: String
        let expected: String
        let evidence: String
        let action: String
        let acceptance: String
        let requirementPath: String?
        let requirementQuote: String?
    }
    struct Retest: Decodable {
        let key: String
        let result: String
        let method: ProductTestCheck.Method
        let evidence: String
    }
    enum Record {
        case check(Check), finding(Finding), baseline(String), retest(Retest)
    }

    /// Limit structured records and ignore quoted or fenced protocol examples.
    static func parse(_ text: String) -> (records: [Record], narrative: String) {
        var records: [Record] = []
        var narrative: [String] = []
        var fence: Character?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if fence == nil { fence = trimmed.first }
                else if fence == trimmed.first { fence = nil }
                narrative.append(line)
                continue
            }
            guard fence == nil, records.count < 500, line.utf8.count < 24_000 else { narrative.append(line); continue }
            if let check: Check = decode(line, prefix: checkPrefix), validKey(check.id), valid(check.title, limit: 200),
               check.status == .pending || (check.method != nil && valid(check.evidence ?? "", limit: 4000)) {
                records.append(.check(check))
            } else if let finding: Finding = decode(line, prefix: findingPrefix), validKey(finding.key),
                      valid(finding.title, limit: 200), valid(finding.discipline, limit: 100), valid(finding.area, limit: 300),
                      [finding.observed, finding.expected, finding.evidence, finding.action, finding.acceptance].allSatisfy({ valid($0, limit: 4000) }),
                      (finding.requirementPath?.count ?? 0) <= 500, (finding.requirementQuote?.count ?? 0) <= 2000 {
                records.append(.finding(finding))
            } else if let baseline: String = decode(line, prefix: baselinePrefix), valid(baseline, limit: 4000) {
                records.append(.baseline(baseline))
            } else if let retest: Retest = decode(line, prefix: retestPrefix), validKey(retest.key),
                      ["resolved", "open", "blocked"].contains(retest.result), valid(retest.evidence, limit: 4000) {
                records.append(.retest(retest))
            } else { narrative.append(line) }
        }
        return (records, narrative.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func decode<T: Decodable>(_ line: String, prefix: String) -> T? {
        guard line.hasPrefix(prefix) else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(line.dropFirst(prefix.count).utf8))
    }

    private static func valid(_ value: String, limit: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= limit
    }

    private static func validKey(_ key: String) -> Bool {
        key.range(of: "^[a-z0-9][a-z0-9_-]{0,119}$", options: .regularExpression) != nil
    }

    /// Generate the testing mission independently of the implementation-oriented team prompt.
    static func prompt(run: ProductTestRun, findings: [ProductTestFinding], instructions: String) -> String {
        let checklist = run.checks.map { "- \($0.id) | \($0.title) | \($0.status.rawValue)" }.joined(separator: "\n")
        let known = findings.filter { !$0.resolved }.map { "- \($0.key) | \($0.title) | \($0.reason) | \($0.proposedAction)" }.joined(separator: "\n")
        return """
        BLUEPRINT PRODUCT TEST REVIEW
        Act as the lead product-testing agent. This is a dedicated review of the isolated project snapshot in your current workspace. The user has authorized testing and reporting. Do not implement fixes or edit application source, workbook, or confirmed requirements. Build and run disposable fixtures inside this snapshot only; never install over an existing app, use live user data, access external systems, deploy, send external messages, or modify the original project. Follow repository instructions and use synthetic data. If required dependencies or safe launch methods are unavailable, record blocked coverage. Do not disclose secrets or private data in findings.

        Review mode: \(run.configuration.mode.rawValue)
        Focus: \(run.configuration.focus)
        Environment / launch instructions: \(run.configuration.environment)
        Additional review instructions: \(run.configuration.instructions)
        Project instructions: \(instructions)
        Tested workbook revision: \(run.revision)
        Time budget in minutes: \(run.configuration.minutes == 0 ? "No limit" : String(run.configuration.minutes))

        Coordinate up to \(run.configuration.agentLimit) concurrent specialist agents, subject to available runtime capacity. Delegate separate investigations early, reuse capacity and finish all applicable check assignments. If delegation is unavailable, exercise the same disciplines sequentially and report the limitation. Assign one owner of shared desktop input and mutable fixtures at a time. Use real browser or native app interaction where supported, documented checks and source inspection. Inspect the complete workbook and discovered product inventory, main and secondary workflows, roles, states, supported devices, sizes, appearances, accessibility, realistic data, errors and recovery. Compare actual layouts, spacing, typography, visual identity, branding and usability to the selected designs. Test performance, reliability, security, engineering, documentation and feature completeness. For CLI tools/libraries, discover public interfaces and representative consumers. Expand the checklist with concrete screen, route, requirement and journey checks; record all outstanding and blocked coverage. Reuse the provided stable finding keys for the same underlying issue. During a continued review, recheck evidence against the new snapshot and account for prior coverage. Do not fabricate evidence or treat source inspection as runtime interaction.

        Initial checklist (add discovered items):
        \(checklist)

        Existing findings (use these stable keys for retests or recurring issues):
        \(known.isEmpty ? "None" : known)

        Report structured records in completed messages as single-line JSON, without fences, as checks are discovered and completed. The lead consolidates specialist evidence and emits these records. Include an actual baseline that identifies the running artifact, environment, build/source identity, and fixtures used, or explicitly describes unavailable runtime access.
        Blueprint test baseline: "Actual inspected and exercised artifact, version, environment and fixtures"
        Blueprint test check: {"id":"visual","title":"Visual design and layout","status":"pending"}
        Blueprint test check: {"id":"visual","title":"Visual design and layout","status":"passed","method":"runtime","evidence":"Concrete observed behavior and conditions"}
        Check status must be pending, passed, issue, blocked, or inapplicable. Method must be runtime, automated, source, or observation. Every terminal result needs concrete evidence. Use stable lowercase identifiers, including the seeded checklist identifiers. A blocked or untested check remains outstanding. Record missing runtime coverage explicitly; do not pass a runtime-required check on source evidence alone.
        Blueprint test finding: {"key":"stable-unique-key","title":"Specific short title","discipline":"Visual design","area":"Affected screen or requirement","category":"improvement","priority":"normal","method":"runtime","observed":"Actual observation","expected":"Expected behavior","evidence":"Reproduction steps and sanitized evidence references","action":"Proposed change","acceptance":"Concrete retest criterion","requirementPath":".blueprint/interface.md","requirementQuote":"Exact confirmed requirement text when applicable"}
        Category must be defect, incomplete, improvement, feature, or observation. Priority must be high, normal, or low. Omit requirementPath and requirementQuote unless a confirmed requirement explicitly specifies the expected behavior; quote the exact active requirement. Unconfirmed hypotheses use observation. Propose useful new functionality as feature. A finding is a report, not permission to implement.
        Blueprint test retest: {"key":"existing-finding-key","result":"resolved","method":"runtime","evidence":"Actual new artifact and reproduced acceptance check result"}
        Retest result is resolved, open, or blocked. Only report resolved when actual runtime or automated evidence verifies the acceptance check on the tested artifact. Use open when a previously resolved issue is reproduced again. Finalize with a concise human-readable report of checked, passed, issue, blocked, inapplicable and outstanding work, baseline and actual specialist participation. If the requested scope cannot be completed, leave the unresolved checks visible.
        """
    }
}

/// A revision-checked portable findings document, separate from bounded private Test history.
enum ProductTestWorkbook {
    static let path = ".blueprint/test-findings.md"
    private static let marker = "<!-- Blueprint managed test findings "

    static func isManaged(_ text: String) -> Bool {
        guard let end = text.firstIndex(of: "\n") else { return false }
        let first = String(text[..<end])
        guard first.hasPrefix(marker), first.hasSuffix(" -->") else { return false }
        return String(first.dropFirst(marker.count).dropLast(4)) == digest(String(text[text.index(after: end)...]))
    }

    /// Retain stable identifiers and label proposals separately from outstanding confirmed work.
    static func render(_ findings: [ProductTestFinding], items: [ImprovementWorkItem]) -> String {
        let statuses = Dictionary(items.map { ($0.id, $0.status) }, uniquingKeysWith: { first, _ in first })
        let rows = findings.map { finding in
            let status: String
            if statuses[finding.id] == .dismissed { status = "Dismissed" }
            else if finding.resolved { status = "Resolved by reported retest" }
            else if statuses[finding.id] == .completed { status = "Development reported complete; retest outstanding" }
            else if !finding.canImplement { status = "Needs investigation" }
            else if finding.confirmedRequirement || finding.approved { status = "Outstanding confirmed work" }
            else { status = "Proposed; requires product approval" }
            let requirement = [finding.requirementPath, finding.requirementQuote].compactMap { $0 }.joined(separator: " · ")
            return """
            ## \(escaped(finding.title))

            - ID: `\(finding.id.uuidString)` · \(finding.category.label) · \(finding.priority.rawValue.capitalized)
            - Status: \(status)
            - Area: \(escaped(finding.area)) · \(escaped(finding.discipline))
            - Tested workbook revision: `\(escaped(finding.revision))`
            - Verification method: \(finding.method.label) (agent-reported)
            - Requirement: \(requirement.isEmpty ? "No confirmed requirement cited" : escaped(requirement))
            - Observed: \(escaped(finding.observed))
            - Expected: \(escaped(finding.expected))
            - Evidence: \(escaped(finding.evidence))
            - Proposed change: \(escaped(finding.action))
            - Acceptance check: \(escaped(finding.acceptance))
            """
        }
        let body = "# Test findings\n\nRecorded product-review evidence. Outstanding confirmed work is eligible for the usual specification build. Proposed improvements and features require explicit approval; observations need investigation. Resolved and dismissed records are historical. All test results are attributed to the reviewing agents.\n\n" + rows.joined(separator: "\n\n") + "\n"
        return marker + digest(body) + " -->\n" + body
    }

    private static func digest(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).description }

    private static func escaped(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "`", with: "\\`")
    }
}

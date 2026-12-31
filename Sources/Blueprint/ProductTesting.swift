import Foundation
import CryptoKit
import Darwin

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
    var snapshotExclusions: String?
    var specialists = 10
    var minutes = 0
    var agentLimit: Int { min(24, max(1, specialists)) }
    var exclusions: [String] {
        (snapshotExclusions ?? "").split(whereSeparator: \.isNewline).map(String.init)
    }
    var exclusionError: String? {
        guard exclusions.count <= 100, exclusions.allSatisfy({ path in
            path.utf8.count <= 1024 && !path.contains("\0") && !path.hasPrefix("~") &&
                !path.contains("\\") && path.range(of: "^[A-Za-z]:", options: .regularExpression) == nil &&
                path.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        }) else {
            return "Enter up to 100 literal project-relative paths, one per line, without leading or trailing slashes or dot components."
        }
        return nil
    }

    /// Count unresolved findings whose known artifact cannot be compared under these exclusions.
    func retestExclusionMismatchCount(findings: [ProductTestFinding]) -> Int {
        let current = Set(exclusions.map { $0.lowercased() })
        return findings.filter { finding in
            !finding.resolved && finding.observedArtifact.map { $0.exclusions != current } == true
        }.count
    }

    var valid: Bool {
        (mode != .focused || !focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && exclusionError == nil
    }
}

/// A disposable copy whose permitted paths and contents were recorded before copying.
struct ProductTestSnapshot: Sendable {
    let folder: URL
    let fingerprint: String
    let artifactFingerprint: String?
    let files: Int

    private static let omittedNames: Set<String> = [
        ".git", ".build", "node_modules", "target", ".env", ".ds_store", ".ssh", ".aws",
        ".netrc", ".npmrc", ".pypirc", "credentials.json", "secrets.json", "secrets.yml", "secrets.yaml",
    ]
    private static let omittedSuffixes = [".pem", ".key", ".p12", ".pfx", ".keychain"]

    private struct Entry {
        let path: String
        let directory: Bool
    }

    /// Copy only preflighted entries, using a null-delimited literal file list with recursion disabled.
    static func prepare(source: URL, scratch: URL, exclusions: [String]) throws -> Self {
        let source = source.resolvingSymlinksInPath().standardizedFileURL
        let folder = scratch.appendingPathComponent("project", isDirectory: true)
        guard source.path != "/", !folder.path.hasPrefix(source.path + "/") else {
            throw BlueprintError(message: "The selected project contains the isolated test directory. Choose a narrower project folder.")
        }
        let manager = FileManager.default
        do {
            let inventory = try inventory(at: source, exclusions: Set(exclusions.map { $0.lowercased() }))
            let fingerprints = try digest(inventory, at: source)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let list = scratch.appendingPathComponent("snapshot-files")
            defer { try? manager.removeItem(at: list) }
            try Data(inventory.flatMap { Array($0.path.utf8) + [0] }).write(to: list)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/rsync")
            process.arguments = ["-dtp", "--from0", "--files-from=" + list.path, "--", source.path + "/", folder.path + "/"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw BlueprintError(message: "The disposable copy failed. Check that the project files are readable and retry.")
            }
            return Self(folder: folder, fingerprint: fingerprints.snapshot, artifactFingerprint: fingerprints.artifact, files: inventory.filter { !$0.directory }.count)
        } catch {
            try? manager.removeItem(at: folder)
            throw (error as? BlueprintError) ?? BlueprintError(message: "Could not read or stage the test files. Check project permissions and retry.")
        }
    }

    /// Compare the complete staged tree with the preflight inventory immediately before handoff.
    func verify() throws {
        do {
            let staged = try Self.digest(Self.inventory(at: folder, exclusions: nil), at: folder)
            guard staged.snapshot == fingerprint, staged.artifact == artifactFingerprint else {
                throw BlueprintError(message: "The staged files differ from the permitted inventory.")
            }
        } catch {
            throw BlueprintError(message: "Test snapshot verification failed. Retry with a stable, readable project and disposable staging area.")
        }
    }

    /// Prune excluded subtrees during source discovery and reject filesystem aliases before reading files.
    private static func inventory(at root: URL, exclusions: Set<String>?) throws -> [Entry] {
        var rootInfo = stat()
        guard lstat(root.path, &rootInfo) == 0, rootInfo.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileReadNoPermission)
        }
        var entries: [Entry] = []
        /// Visit only directories admitted by the snapshot policy.
        func walk(_ directory: URL, prefix: String) throws {
            for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                let name = url.lastPathComponent
                let path = prefix + name
                if let exclusions {
                    let folded = name.lowercased()
                    if exclusions.contains(path.lowercased()) || omittedNames.contains(folded) ||
                        folded.hasPrefix(".env.") || omittedSuffixes.contains(where: { folded.hasSuffix($0) }) {
                        continue
                    }
                }
                var info = stat()
                guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadNoPermission) }
                let type = info.st_mode & S_IFMT
                guard info.st_dev == rootInfo.st_dev,
                      type == S_IFDIR || (type == S_IFREG && info.st_nlink == 1) else {
                    throw BlueprintError(message: "The test project contains a link, mounted volume or special file. Add its project-relative path to the snapshot exclusions and retry.")
                }
                entries.append(Entry(path: path, directory: type == S_IFDIR))
                if type == S_IFDIR { try walk(url, prefix: path + "/") }
            }
        }
        try walk(root, prefix: "")
        return entries.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
    }

    /// Hash the full snapshot and the product files separately, reading each file once.
    private static func digest(_ entries: [Entry], at root: URL) throws -> (snapshot: String, artifact: String?) {
        var snapshot = SHA256()
        var artifact = SHA256()
        var hasProductFiles = false
        for entry in entries {
            var record = Data(entry.path.utf8)
            record.append(contentsOf: [0, entry.directory ? 1 : 2])
            if !entry.directory {
                let descriptor = open(root.appendingPathComponent(entry.path).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
                guard descriptor >= 0 else { throw CocoaError(.fileReadNoPermission) }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                defer { try? handle.close() }
                var info = stat()
                guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
                    throw CocoaError(.fileReadNoPermission)
                }
                var content = SHA256()
                while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty { content.update(data: chunk) }
                record.append(contentsOf: content.finalize())
            }
            snapshot.update(data: record)
            let path = entry.path.lowercased()
            if !entry.directory, !path.hasPrefix(".blueprint/") {
                artifact.update(data: record)
                hasProductFiles = true
            }
        }
        return (snapshot.finalize().description, hasProductFiles ? artifact.finalize().map { String(format: "%02x", $0) }.joined() : nil)
    }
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
    var artifactFingerprint: String?
    var acceptance: String?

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

/// Content identity and the exclusion policy under which it was computed.
struct ProductTestArtifactIdentity: Codable, Equatable {
    let fingerprint: String
    let exclusions: Set<String>

    /// Accept the canonical digest or CryptoKit's historical display representation of the same digest.
    static func canonicalFingerprint(_ value: String?) -> String? {
        guard let value else { return nil }
        let prefix = "SHA256 digest: "
        let digest = value.hasPrefix(prefix) ? String(value.dropFirst(prefix.count)).lowercased() : value.lowercased()
        guard digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return digest
    }

    /// Compare the digest bytes without accepting malformed or missing identities.
    func matchesFingerprint(_ value: String?) -> Bool {
        guard let own = Self.canonicalFingerprint(fingerprint) else { return false }
        return own == Self.canonicalFingerprint(value)
    }

    /// An observed artifact must have the same exclusions and a distinct, valid digest.
    func isChange(from previous: Self) -> Bool {
        guard let current = Self.canonicalFingerprint(fingerprint), let original = Self.canonicalFingerprint(previous.fingerprint) else { return false }
        return exclusions == previous.exclusions && current != original
    }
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
    var requirementSection: [String]? = nil
    var requirementQuote: String?
    var confirmedRequirement: Bool = false
    var approved: Bool = false
    var resolved: Bool = false
    var runID: UUID
    var revision: String
    var sourceTurn: String
    var previousEvidence: [String] = []
    var screenshotPath: String?
    var snapshotScreenshot: String?
    var snapshotScreenshotRun: UUID?
    var reviewedScreenshotDigest: String?
    var snapshotFingerprint: String?
    var observedArtifact: ProductTestArtifactIdentity?
    var resolvedArtifactFingerprint: String?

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
    var snapshotFingerprint: String?
    var artifactFingerprint: String?

    var artifactIdentity: ProductTestArtifactIdentity? {
        ProductTestArtifactIdentity.canonicalFingerprint(artifactFingerprint).map {
            ProductTestArtifactIdentity(fingerprint: $0, exclusions: Set(configuration.exclusions.map { $0.lowercased() }))
        }
    }

    /// Find resolution records rejected by import so their saved evidence can be reviewed again.
    var rejectedRetestKeys: Set<String> {
        Set(checks.filter { $0.status == .blocked && $0.id.hasPrefix("retest-") &&
            $0.evidence.contains(ProductTestReport.retestRejectionPrefix) }.map { String($0.id.dropFirst("retest-".count)) })
    }
    /// Identify rejected resolutions whose saved artifact can still satisfy the original finding.
    func reapplicableRetestKeys(findings: [ProductTestFinding]) -> Set<String> {
        guard !baseline.isEmpty, let artifact = artifactIdentity, threadID != nil, turnID != nil else { return [] }
        let rejected = rejectedRetestKeys
        return Set(findings.compactMap { finding in
            guard rejected.contains(finding.key), !finding.resolved, finding.runID != id,
                  finding.observedArtifact.map({ artifact.isChange(from: $0) }) ?? true else { return nil }
            return finding.key
        })
    }
    var copiedFiles: Int?
    var specialistCount: Int?
    var requirementHashes: [String: String]?
    var requirementEvidence: ProductTestRequirementEvidence?
    var pendingRetests: [ProductTestReport.Retest]?
    var checks: [ProductTestCheck]
    var summary = ""
    var findingIDs: [UUID] = []
    var diagnostics: [String] = []
    var recordedItems: [String] = []

    init(configuration: ProductTestConfiguration, revision: String, findings: [ProductTestFinding], continuing: [ProductTestCheck]? = nil) {
        self.configuration = configuration
        self.revision = revision
        if let continuing {
            checks = continuing.map { check in
                check.id.hasPrefix("retest-") ? ProductTestCheck(id: check.id, title: check.title) : check
            }
        }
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

    /// Report all check states so the breakdown accounts for the displayed total.
    var coverageBreakdownLabel: String {
        let passed = checks.filter { $0.status == .passed }.count
        let issues = checks.filter { $0.status == .issue }.count
        let blocked = checks.filter { $0.status == .blocked }.count
        let pending = checks.filter { $0.status == .pending }.count
        let inapplicable = checks.filter { $0.status == .inapplicable }.count
        return "\(passed) passed · \(issues) with issues · \(blocked) blocked · \(pending) outstanding · \(inapplicable) inapplicable"
    }
}

/// Resolves the selected report and its history label from the same stored run.
struct ProductTestReviewSelection {
    let run: ProductTestRun
    let isHistorical: Bool

    var heading: String { isHistorical ? "Historical report" : "Latest report" }

    /// Fall back to the latest run if the selected record is no longer available.
    init?(runs: [ProductTestRun], selectedID: UUID?) {
        guard let latest = runs.last else { return nil }
        run = runs.first { $0.id == selectedID } ?? latest
        isHistorical = run.id != latest.id
    }
}

/// Citable requirements and approved design decisions from the tested workbook revision.
struct ProductTestRequirementEvidence: Codable, Equatable {
    /// A uniquely identified active section, with literal blocks and an optional exact design decision.
    struct Section: Codable, Equatable {
        let path: String
        let headings: [String]
        let blocks: [String]
        let selection: String?
    }

    static let byteLimit = 512 * 1024
    let revision: String
    private(set) var sections: [Section] = []

    /// Retain complete citable sections within a fixed per-run encoded budget.
    init(revision: String, artifacts: [Artifact]) {
        self.revision = revision
        let encoder = JSONEncoder()
        guard let overhead = try? encoder.encode(self).count else { return }
        var remaining = Self.byteLimit - overhead
        for artifact in artifacts.sorted(by: { $0.path < $1.path }) {
            for section in ProductTestReport.requirementSections(in: artifact) {
                guard let size = try? encoder.encode(section).count, size + 1 <= remaining else { continue }
                sections.append(section)
                remaining -= size + 1
            }
        }
    }

    /// Require literal evidence from the saved revision and exact heading ancestry.
    func confirms(path: String, section: [String], quote: String, revision: String) -> Bool {
        guard self.revision == revision, quote.contains(where: { !$0.isWhitespace }) else { return false }
        return sections.contains { source in
            source.path == path && source.headings == section &&
                (source.selection == quote || source.blocks.contains { $0.range(of: quote, options: .literal) != nil })
        }
    }
}

/// Validate completed public agent reports before treating them as coverage or findings.
enum ProductTestReport {
    static let checkPrefix = "Blueprint test check: "
    static let findingPrefix = "Blueprint test finding: "
    static let baselinePrefix = "Blueprint test baseline: "
    static let retestPrefix = "Blueprint test retest: "
    static let retestRejectionPrefix = "Retest resolution was not applied because"

    struct Check: Decodable {
        let id: String
        let title: String
        let status: ProductTestCheck.Status
        let method: ProductTestCheck.Method?
        let evidence: String?
        let artifactFingerprint: String?
        let acceptance: String?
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
        let requirementSection: [String]?
        let requirementQuote: String?
        let screenshot: String?
        let artifactFingerprint: String?
    }
    struct Retest: Codable, Equatable {
        let key: String
        let result: String
        let method: ProductTestCheck.Method
        let evidence: String
        let artifactFingerprint: String?
    }
    enum Record {
        case check(Check), finding(Finding), baseline(String), retest(Retest)
    }

    /// Explain which required part of an attributed retest could not be verified.
    static func retestValidationIssue(run: ProductTestRun, finding: ProductTestFinding, report: Retest, check: ProductTestCheck?) -> String? {
        guard !run.baseline.isEmpty else { return "the run has no recorded baseline." }
        guard let tested = run.artifactIdentity else { return "the tested artifact fingerprint is unavailable." }
        if report.result == "resolved", let original = finding.observedArtifact {
            guard tested.exclusions == original.exclusions else {
                return "the snapshot exclusions differ from the original finding. Review the exclusion policy before retesting."
            }
            guard tested.isChange(from: original) else {
                return "the original and tested artifacts are unchanged or the original fingerprint is invalid."
            }
        }
        guard tested.matchesFingerprint(report.artifactFingerprint) else {
            return "the retest report does not identify the current artifact."
        }
        guard let check else { return "the matching acceptance check is missing." }
        guard tested.matchesFingerprint(check.artifactFingerprint) else {
            return "the acceptance check does not identify the current artifact."
        }
        guard check.acceptance == finding.acceptance else {
            return "the acceptance criterion does not match the original finding."
        }
        guard report.method == .runtime || report.method == .automated, check.method == report.method else {
            return "the report and check need the same runtime or automated verification method."
        }
        let expected: ProductTestCheck.Status = report.result == "resolved" ? .passed : .issue
        guard check.status == expected else { return "the acceptance check did not report the required result." }
        return nil
    }

    /// Limit structured records and ignore quoted or fenced protocol examples.
    static func parse(_ text: String) -> (records: [Record], narrative: String) {
        var records: [Record] = []
        var narrative: [String] = []
        let eligible = Set(MarkdownBlocks.unfencedLines(text).map(\.offset))
        for (offset, raw) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = String(raw)
            guard eligible.contains(offset), records.count < 500, line.utf8.count < 24_000 else { narrative.append(line); continue }
            if let check: Check = decode(line, prefix: checkPrefix), validKey(check.id), valid(check.title, limit: 200),
               check.status == .pending || (check.method != nil && valid(check.evidence ?? "", limit: 4000)) {
                records.append(.check(check))
            } else if let finding: Finding = decode(line, prefix: findingPrefix), validKey(finding.key),
                      valid(finding.title, limit: 200), valid(finding.discipline, limit: 100), valid(finding.area, limit: 300),
                      [finding.observed, finding.expected, finding.evidence, finding.action, finding.acceptance].allSatisfy({ valid($0, limit: 4000) }),
                      (finding.requirementPath?.count ?? 0) <= 500, (finding.requirementQuote?.count ?? 0) <= 2000, (finding.screenshot?.count ?? 0) <= 400 {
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

    /// A heading and its own citable Markdown blocks, indexed separately from its descendants.
    private struct RequirementSection {
        let title: String
        let depth: Int
        let parents: [Int]
        var active = false
        var inactive = false
        var blocks: [String] = []
    }

    /// Confirm an exact quotation in one explicitly active section of the cited workbook document.
    static func confirmsRequirement(path: String, section: [String], quote: String, artifacts: [Artifact]) -> Bool {
        let sources = artifacts.filter { $0.path == path && $0.isMarkdown }
        guard sources.count == 1, let source = sources.first else { return false }
        return ProductTestRequirementEvidence(revision: "", artifacts: [source])
            .confirms(path: path, section: section, quote: quote, revision: "")
    }

    /// Project the existing authority rules onto citable evidence, omitting inactive and ambiguous sections.
    static func requirementSections(in source: Artifact) -> [ProductTestRequirementEvidence.Section] {
        guard source.isMarkdown, source.path.hasPrefix(".blueprint/"), source.path != ProductTestWorkbook.path,
              !source.path.hasPrefix(ProductTestWorkbook.externalEditsPrefix) else { return [] }

        let inactiveLabels = #"\b(histor(?:y|ical)|superseded|retired|archived|deferred|propos(?:al|als|ed)|draft|exploratory|examples?|open (questions|decisions)|implementation (snapshot|evidence|and verification)|verification evidence|previous results)\b"#
        let activeTitles: Set<String> = [
            "requirements", "active requirements", "confirmed requirements", "critical constraints",
            "approved design decision", "approved design decisions", "confirmed design decisions",
        ]
        let activeStatuses: Set<String> = [
            "active", "confirmed", "active requirement", "confirmed requirement",
            "active requirements", "confirmed requirements", "approved design decision",
        ]
        let markdown = source.text.replacingOccurrences(of: #"(?s)<!--.*?(?:-->|\z)"#, with: "\n", options: .regularExpression)
        var sections = [RequirementSection(title: "", depth: 0, parents: [])]
        var ancestry: [Int] = [0]
        var lastSelection: (section: Int, text: String)?
        for block in MarkdownBlocks.parse(markdown) {
            if block.kind == "heading" {
                let depth = block.body.prefix { $0 == "#" }.count
                let title = block.body.dropFirst(depth).trimmingCharacters(in: .whitespaces)
                while let last = ancestry.last, sections[last].depth >= depth { ancestry.removeLast() }
                let label = title.lowercased().replacingOccurrences(of: #"^\d+\.\s+"#, with: "", options: .regularExpression)
                let current = RequirementSection(title: title, depth: depth, parents: ancestry,
                    active: activeTitles.contains(label),
                    inactive: label.range(of: inactiveLabels, options: .regularExpression) != nil)
                ancestry.append(sections.count)
                sections.append(current)
            } else if ["prose", "list", "table"].contains(block.kind), let current = ancestry.last {
                sections[current].blocks.append(block.body)
                for line in block.body.split(whereSeparator: \.isNewline) {
                    let label = line.trimmingCharacters(in: .whitespaces)
                    if block.kind == "prose", label.hasPrefix("Selected design: ["), label.contains("](") {
                        lastSelection = (current, label)
                    }
                    let status = label.replacingOccurrences(of: "**", with: "").lowercased()
                    guard status.hasPrefix("status:") else { continue }
                    let value = status.dropFirst("status:".count).trimmingCharacters(in: .whitespaces)
                    if activeStatuses.contains(value) { sections[current].active = true }
                    if value.range(of: inactiveLabels, options: .regularExpression) != nil { sections[current].inactive = true }
                }
            }
        }
        let headings = sections.map { current in
            current.parents.dropFirst().map { sections[$0].title } + [current.title]
        }
        let counts = Dictionary(grouping: headings, by: { $0 }).mapValues(\.count)
        return sections.indices.dropFirst().compactMap { index in
            let lineage = sections[index].parents + [index]
            guard counts[headings[index]] == 1, !lineage.contains(where: { sections[$0].inactive }) else { return nil }
            let selection = lastSelection.flatMap { selection in
                selection.section == index && source.text.range(of: selection.text, options: .literal) != nil ? selection.text : nil
            }
            let blocks = lineage.contains(where: { sections[$0].active })
                ? sections[index].blocks.filter { source.text.range(of: $0, options: .literal) != nil } : []
            guard selection != nil || !blocks.isEmpty else { return nil }
            return .init(path: source.path, headings: headings[index], blocks: blocks, selection: selection)
        }
    }

    /// Generate the testing mission independently of the implementation-oriented team prompt.
    static func prompt(run: ProductTestRun, findings: [ProductTestFinding], instructions: String) -> String {
        let checklist = run.checks.map { "- \($0.id) | \($0.title) | \($0.status.rawValue)" }.joined(separator: "\n")
        let openFindings = findings.filter { !$0.resolved }
        let known = openFindings.map { finding in
            let original = ProductTestArtifactIdentity.canonicalFingerprint(finding.observedArtifact?.fingerprint) ?? "Unavailable (historical finding)"
            let comparable = finding.observedArtifact.map { prior in
                prior.exclusions == Set(run.configuration.exclusions.map { $0.lowercased() })
                    ? "matching snapshot exclusions" : "different snapshot exclusions; resolution cannot be applied"
            } ?? "original exclusions unavailable"
            return "- \(finding.key) | \(finding.title) | Original artifact: \(original) | \(comparable) | Acceptance: \(finding.acceptance)"
        }.joined(separator: "\n")
        let knownContext = known.utf8.count > 20_000 ? "\(PlannerContext.bounded(known, bytes: 20_000))\nRead the complete .blueprint/test-findings.md in the copied workbook for remaining finding IDs and full evidence." : known
        return """
        BLUEPRINT PRODUCT TEST REVIEW
        Act as the lead product-testing agent. This is a dedicated review of the isolated project snapshot in your current workspace. The user has authorized testing and reporting. Do not implement fixes or edit application source, workbook, or confirmed requirements. Build and run disposable fixtures inside this snapshot only; never install over an existing app, use live user data, access external systems, deploy, send external messages, or modify the original project. Follow repository instructions and use synthetic data. If required dependencies or safe launch methods are unavailable, record blocked coverage. Do not disclose secrets or private data in findings.

        Review mode: \(run.configuration.mode.rawValue)
        Focus: \(run.configuration.focus)
        Environment / launch instructions: \(run.configuration.environment)
        Additional review instructions: \(run.configuration.instructions)
        Project instructions: \(instructions)
        Tested workbook revision: \(run.revision)
        Snapshot content fingerprint: \(run.snapshotFingerprint ?? "Unavailable") (\(run.copiedFiles ?? 0) files). The snapshot excludes Git metadata, common build/dependency caches, environment-secret files and project-configured private paths. Review setup rejects unsafe links. Record any resulting verification gaps.
        Product artifact fingerprint (staged files outside .blueprint): \(run.artifactIdentity?.fingerprint ?? "Unavailable").
        Use the exact 64-character hexadecimal artifactFingerprint only for source inspected in this snapshot or for runtime or automated evidence actually exercised from these staged files. For a build, record the executable or test target, how it was produced from this snapshot, and the observed result. Omit the field when provenance is unavailable, including an installed or external build whose connection to this snapshot cannot be established. Copying the fingerprint into a report does not establish provenance.
        Time budget in minutes: \(run.configuration.minutes == 0 ? "No limit" : String(run.configuration.minutes))

        Coordinate up to \(run.configuration.agentLimit) concurrent specialist agents, subject to available runtime capacity. Delegate separate investigations early, reuse capacity and finish all applicable check assignments. If delegation is unavailable, exercise the same disciplines sequentially and report the limitation. Assign one owner of shared desktop input and mutable fixtures at a time. The lead should own actual desktop or browser interaction by default, obtain the usual explicit application approval, exercise the discovered journeys, and share sanitized captures and results for specialist inspection. Delegate independent direct application interaction only when the runtime supports user-reviewed access for that specialist. If a specialist cannot present an application-use approval in its own session and the user has not explicitly declined access, the lead should take over the interaction through its ordinary approval flow. Respect any explicit denial; record blocked coverage. Use real browser or native app interaction where supported, documented checks and source inspection. Inspect the complete workbook and discovered product inventory, main and secondary workflows, roles, states, supported devices, sizes, appearances, accessibility, realistic data, errors and recovery. Compare actual layouts, spacing, typography, visual identity, branding and usability to the selected designs. Test performance, reliability, security, engineering, documentation and feature completeness. For CLI tools/libraries, discover public interfaces and representative consumers. Expand the checklist with concrete screen, route, requirement and journey checks; record all outstanding and blocked coverage. Reuse the provided stable finding keys for the same underlying issue. During a continued review, recheck evidence against the new snapshot and account for prior coverage. Do not fabricate evidence or treat source inspection as runtime interaction.

        Initial checklist (add discovered items):
        \(checklist)

        Existing findings (use these stable keys for retests or recurring issues):
        \(known.isEmpty ? "None" : knownContext)

        Report structured records in completed messages as single-line JSON, without fences, as checks are discovered and completed. The lead consolidates specialist evidence and emits these records. Include an actual baseline that identifies the running artifact, environment, build/source identity, and fixtures used, or explicitly describes unavailable runtime access.
        Blueprint test baseline: "Actual inspected and exercised artifact, version, environment and fixtures"
        Blueprint test check: {"id":"visual","title":"Visual design and layout","status":"pending"}
        Blueprint test check: {"id":"visual","title":"Visual design and layout","status":"passed","method":"runtime","evidence":"Concrete observed behavior and conditions"}
        Check status must be pending, passed, issue, blocked, or inapplicable. Method must be runtime, automated, source, or observation. Every terminal result needs concrete evidence. Use stable lowercase identifiers, including the seeded checklist identifiers. A blocked or untested check remains outstanding. Record missing runtime coverage explicitly; do not pass a runtime-required check on source evidence alone.
        Blueprint test finding: {"key":"stable-unique-key","title":"Specific short title","discipline":"Visual design","area":"Affected screen or requirement","category":"improvement","priority":"normal","method":"runtime","observed":"Actual observation","expected":"Expected behavior","evidence":"Reproduction steps and sanitized evidence references","action":"Proposed change","acceptance":"Concrete retest criterion","artifactFingerprint":"observed product artifact fingerprint","requirementPath":".blueprint/interface.md","requirementSection":["Interface","Confirmed requirements"],"requirementQuote":"Exact confirmed requirement text when applicable"}
        Reuse an existing key only when the evidence identifies the same underlying issue. Keep that key when revising its title. Assign distinct keys to independent issues, even when they have the same title. If two existing keys appear to describe one issue, report both keys and the supporting evidence for review.
        Optional screenshot field: a PNG path relative to the snapshot under .blueprint/assets/test-evidence/ containing only sanitized disposable fixture visuals, never credentials, personal information or unrelated windows. Blueprint holds the capture privately until the user reviews and approves its pixels for the portable workbook. Omit sensitive screenshots and never include private screenshot paths or contents in textual evidence.
        Category must be defect, incomplete, improvement, feature, or observation. Priority must be high, normal, or low. Cite a confirmed requirement or explicitly approved design using all three requirement fields. Supply the exact workbook-relative path, every heading from the document root to the containing section (without Markdown heading markers), and a verbatim quote from that section’s own text. Use an explicitly active requirement section or the exact current Selected design line. Historical, superseded, deferred, exploratory and proposed sections are ineligible, including their descendants. Omit the citation when authority or provenance is unclear. Unconfirmed hypotheses use observation. Propose useful new functionality as feature. A finding is a report, not permission to implement.
        Blueprint test retest: {"key":"existing-finding-key","result":"resolved","method":"runtime","evidence":"Actual new artifact and reproduced acceptance check result","artifactFingerprint":"tested product artifact fingerprint"}
        Blueprint test check: {"id":"retest-existing-finding-key","title":"Verify the finding","status":"passed","method":"runtime","artifactFingerprint":"tested product artifact fingerprint","acceptance":"Full recorded acceptance criterion","evidence":"Reproduction steps, tested target and observed passing result"}
        Retest result is resolved, open, or blocked. Only report resolved when actual runtime or automated evidence verifies the acceptance check on the tested artifact. First report the baseline and a passed check with ID retest-<finding key>, using the same verification method and artifactFingerprint. In the check's acceptance field quote the finding's full acceptance criterion verbatim. In evidence describe how the recorded reproduction steps were exercised, the tested target and the observed passing result. If the original finding has an observed artifact identity, a resolved retest must exercise a comparable changed artifact. For an older finding without that identity, verify the full recorded acceptance criterion on the identified current artifact and report resolved if it passes; disclose that the original artifact identity is unavailable and do not claim a before-and-after reproduction. For existing findings, report the retest record and matching check instead of emitting a new finding record when the acceptance check passed or was blocked. Report open only when the issue is actually observed on the tested artifact. To reopen a resolved finding, report the baseline and a matching retest-<finding key> check with status issue, the exact acceptance criterion, and the same runtime or automated method and verified artifact fingerprint as the retest record. Use blocked when verification is unavailable. Finalize with a concise human-readable report of checked, passed, issue, blocked, inapplicable and outstanding work, baseline and actual specialist participation. If the requested scope cannot be completed, leave the unresolved checks visible.
        """
    }
}

/// A revision-checked portable findings document, separate from bounded private Test history.
enum ProductTestWorkbook {
    static let path = ".blueprint/test-findings.md"
    static let externalEditsPrefix = ".blueprint/test-findings-external-edits-"
    static let externalEditNotice = "test-findings.md contains external edits. Preserve them before retrying; findings are saved privately."
    private static let marker = "<!-- Blueprint managed test findings "

    static func isManaged(_ text: String) -> Bool {
        guard let end = text.firstIndex(of: "\n") else { return false }
        let first = String(text[..<end])
        guard first.hasPrefix(marker), first.hasSuffix(" -->") else { return false }
        return String(first.dropFirst(marker.count).dropLast(4)) == digest(String(text[text.index(after: end)...]))
    }

    /// Address a preserved external version by its exact content, allowing safe retries.
    static func externalEditsPath(_ text: String) -> String {
        let fingerprint = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(externalEditsPrefix)\(fingerprint).md"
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
            let requirement = [finding.requirementPath, finding.requirementSection?.joined(separator: " → "), finding.requirementQuote].compactMap { $0 }.joined(separator: " · ")
            let screenshot = finding.screenshotPath.map { "\n- [Screenshot](" + String($0.dropFirst(".blueprint/".count)) + ")" } ?? ""
            return """
            ## \(escaped(finding.title))

            - ID: `\(finding.id.uuidString)` · Key: `\(finding.key)` · \(finding.category.label) · \(finding.priority.rawValue.capitalized)
            - Status: \(status)
            - Area: \(escaped(finding.area)) · \(escaped(finding.discipline))
            - Tested workbook revision: `\(escaped(finding.revision))`
            - Verification method: \(finding.method.label) (agent-reported)
            - Requirement: \(requirement.isEmpty ? "No confirmed requirement cited" : escaped(requirement))
            - Observed: \(escaped(finding.observed))
            - Expected: \(escaped(finding.expected))
            - Evidence: \(escaped(finding.evidence))
            - Proposed change: \(escaped(finding.action))
            - Acceptance check: \(escaped(finding.acceptance))\(screenshot)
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

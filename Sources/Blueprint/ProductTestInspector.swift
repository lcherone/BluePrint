import SwiftUI

/// The dedicated product review inspector, using real coverage and specialist lifecycle records.
struct ProductTestInspector: View {
    @Environment(Workspace.self) private var ws
    var onDiscuss: ((ImprovementWorkItem) -> Void)?
    var onViewFinding: ((ProductTestFinding) -> Void)?
    @State private var configuration = ProductTestConfiguration()
    @State private var configure = false
    @State private var history = false
    @State private var selectedRun: UUID?
    @State private var showAllFindings = false
    @State private var showCoverage = false
    @State private var expanded: Set<UUID> = []
    @State private var confirmApproval = false
    @State private var approvalIDs: [UUID] = []
    @State private var screenshotReview: Workspace.ProductTestScreenshotReview?
    @State private var loadingScreenshot = false
    @State private var unavailableScreenshot = false

    private var runs: [ProductTestRun] { ws.project?.productTestRuns ?? [] }
    private var recommendations: [UUID: ImprovementWorkItem] {
        Dictionary((ws.project?.improvementWorkItems ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
    private var findings: [ProductTestFinding] {
        ws.productTestFindings.filter { showAllFindings || $0.snapshotScreenshotRun != nil || (!$0.resolved && recommendations[$0.id]?.status != .dismissed) }
            .sorted { rank($0.priority) < rank($1.priority) }
    }
    private var eligible: [UUID] {
        findings.filter { finding in
            !finding.resolved && finding.canImplement && recommendations[finding.id].map(ws.canQueueRecommendationForAutomaticPlanning) == true
        }.map(\.id)
    }
    private var ready: Bool { ws.canStartProductTest && configuration.valid && (configuration.mode != .retest || ws.productTestFindings.contains { !$0.resolved }) }

    var body: some View {
        let review = ProductTestReviewSelection(runs: runs, selectedID: selectedRun)
        return VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !ws.testingProduct {
                        reviewSetup
                        Divider()
                    }
                    if let notice = ws.productTestNotice { noticeView(notice) }
                    if ws.project?.productTestWorkbookPending == true {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Findings saved privately; specification update pending", systemImage: "doc.badge.clock")
                                .font(.caption).foregroundStyle(.secondary)
                            if ws.productTestNotice == ProductTestWorkbook.externalEditNotice {
                                Button("Preserve edits and retry") { Task { await ws.syncProductTestWorkbook(preservingExternalEdits: true) } }
                                    .buttonStyle(.borderless).disabled(ws.building || !ws.connected)
                            } else {
                                Button("Retry") { Task { await ws.syncProductTestWorkbook() } }
                                    .buttonStyle(.borderless).disabled(ws.building || !ws.connected)
                            }
                        }
                    }
                    if !ws.productTestFindings.isEmpty {
                        findingList(viewingHistory: review?.isHistorical == true)
                        Divider()
                    }
                    if let review {
                        runEvidence(review)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(systemName: "checklist").font(.title2).foregroundStyle(BlueprintForm.accent)
                            Text("Explore your product").font(.headline)
                            Text("Specialist agents examine the running app, check its features and design, and record improvements in your specification.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }.padding(.vertical, 16)
                    }
                }.padding(14)
            }
            if !runs.isEmpty {
                Divider()
                HStack {
                    Button("Previous runs") { history.toggle() }.buttonStyle(.borderless)
                        .popover(isPresented: $history) { historyList }
                    Spacer()
                    if ws.artifacts.contains(where: { $0.path == ProductTestWorkbook.path }) {
                        Button("Specification") { ws.revealProductTestFindings() }.buttonStyle(.borderless)
                    }
                }.font(.caption).padding(12)
            }
        }
        .onAppear { restoreConfiguration() }
        .onChange(of: ws.selected) { _, _ in restoreConfiguration() }
        .onChange(of: configuration) { _, value in ws.saveProductTestConfiguration(value) }
        .onChange(of: ws.latestProductTest?.id) { _, _ in selectedRun = nil; showCoverage = true }
        .onChange(of: ws.testingProduct) { _, active in if !active && !ws.productTestFindings.isEmpty { showCoverage = false } }
        .sheet(item: $screenshotReview) { review in
            screenshotReviewSheet(review)
        }
        .alert("Screenshot unavailable", isPresented: $unavailableScreenshot) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The private capture is missing or invalid. Discard it or collect a new capture in Test.")
        }
        .confirmationDialog("Add \(approvalIDs.count) current project findings to the development queue?", isPresented: $confirmApproval, titleVisibility: .visible) {
            Button("Add to development queue") { ws.approveProductTestFindings(approvalIDs) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(approvalIDs.compactMap { id in ws.productTestFindings.first { $0.id == id }?.title }.joined(separator: "\n") + "\n\nRelated findings may run together in batches of up to five. Approved findings may start automatically when development is idle.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("Product testing").font(.headline)
                Spacer()
                if ws.testingProduct {
                    Button(ws.stoppingProductTest ? "Stop requested" : "Stop", role: .destructive) { Task { await ws.stopProductTest() } }
                        .buttonStyle(.bordered)
                } else if ws.latestProductTest?.status == .uncertain {
                    Button("Check status") { Task { await ws.recoverProductTest() } }.buttonStyle(.bordered)
                } else {
                    Button("Run test") { Task { await ws.startProductTest(configuration) } }
                        .blueprintPrimaryAction().disabled(!ready)
                }
            }
            if ws.testingProduct {
                HStack(alignment: .top, spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(ws.productTestActivity).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
        }.padding(14)
    }

    /// Keep lengthy review setup inside the same scrolling surface as results, with Run and Stop pinned above it.
    private var reviewSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Current project · isolated snapshot · up to \(configuration.agentLimit) specialists").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ws.building || ws.startingBuild { Text("Wait for the current build to finish before testing.").font(.caption).foregroundStyle(.secondary) }
            Picker("Review mode", selection: $configuration.mode) {
                ForEach(ProductTestConfiguration.Mode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }.labelsHidden().accessibilityLabel("Review mode")
            if configuration.mode == .focused {
                TextField("Screen, journey or discipline", text: $configuration.focus)
            }
            if configuration.mode == .retest {
                let mismatches = configuration.retestExclusionMismatchCount(findings: ws.productTestFindings)
                if mismatches > 0 {
                    Label(mismatches == 1
                          ? "One finding has different original snapshot exclusions."
                          : "\(mismatches) findings have different original snapshot exclusions.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(BlueprintForm.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Review the exclusions in Configure review. These findings cannot be resolved until a comparable artifact is tested.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let run = ws.latestProductTest, !run.rejectedRetestKeys.isEmpty {
                let reapplicable = run.reapplicableRetestKeys(findings: ws.productTestFindings)
                if !reapplicable.isEmpty {
                    Button("Reapply saved retests") { Task { await ws.reapplyProductTestRetests() } }
                        .buttonStyle(.bordered).disabled(!ws.canReapplyProductTestRetests)
                }
                let fresh = run.rejectedRetestKeys.count - reapplicable.count
                if fresh > 0 {
                    Text(fresh == 1 ? "One rejected resolution needs a new comparable review." : "\(fresh) rejected resolutions need a new comparable review.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let run = ws.latestProductTest, [.partial, .interrupted, .failed].contains(run.status), !run.checks.isEmpty {
                Button("Continue remaining checks") { Task {
                    var continued = run.configuration
                    continued.snapshotExclusions = configuration.snapshotExclusions
                    await ws.startProductTest(continued, continuing: true)
                } }
                    .buttonStyle(.borderless).disabled(!ws.canStartProductTest || configuration.exclusionError != nil)
            }
            DisclosureGroup("Configure review", isExpanded: $configure) {
                VStack(alignment: .leading, spacing: 10) {
                    Stepper("Up to \(configuration.agentLimit) specialists", value: $configuration.specialists, in: 1...24)
                    Picker("Time budget", selection: $configuration.minutes) {
                        Text("No limit").tag(0)
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                        Text("1 hour").tag(60)
                        Text("2 hours").tag(120)
                    }
                    Text("Test environment and launch instructions").font(.caption).foregroundStyle(.secondary)
                    BlueprintEditor(text: $configuration.environment, placeholder: "Safe fixture, launch command or local test environment…")
                        .frame(height: 70).accessibilityLabel("Test environment and launch instructions")
                    Text("Exclude local-only files or folders").font(.caption).foregroundStyle(.secondary)
                    BlueprintEditor(text: Binding(get: { configuration.snapshotExclusions ?? "" }, set: { configuration.snapshotExclusions = $0 }), placeholder: "One project-relative path per line")
                        .frame(height: 60).accessibilityLabel("Test snapshot exclusions")
                    Text("List each credential or private folder before starting. Folder paths cover everything inside. Unlisted custom secrets may be copied.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let error = configuration.exclusionError {
                        Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Additional instructions").font(.caption).foregroundStyle(.secondary)
                    BlueprintEditor(text: $configuration.instructions, placeholder: "Specific scenarios or constraints…")
                        .frame(height: 70).accessibilityLabel("Additional review instructions")
                }.padding(.top, 8)
            }.font(.caption)
        }
    }

    /// Present all evidence together for the resolved run.
    private func runEvidence(_ review: ProductTestReviewSelection) -> some View {
        let run = review.run
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(review.heading).font(.headline)
                Text(run.startedAt.formatted())
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            coverageSummary(run)
            if !review.isHistorical, ws.testingProduct, !ws.productTestSpecialists.isEmpty { specialists }
            DisclosureGroup("Coverage checklist", isExpanded: $showCoverage) {
                coverageChecks(run).padding(.top, 8)
            }.font(.callout.weight(.medium))
            if !run.baseline.isEmpty { section("Tested environment", text: run.baseline) }
            if !run.summary.isEmpty {
                Text(run.summary).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !run.diagnostics.isEmpty {
                DisclosureGroup("Technical activity") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(run.diagnostics.enumerated()), id: \.offset) { _, detail in
                            Text(detail).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.top, 8)
                }.font(.callout)
            }
        }.accessibilityElement(children: .contain)
    }

    /// Show actual completed and outstanding coverage without estimating a percentage from agent activity.
    private func coverageSummary(_ run: ProductTestRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Coverage").font(.headline)
                Spacer()
                Text(run.status.label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            Text(run.coverageLabel).font(.subheadline).foregroundStyle(.secondary)
            ProgressView(value: Double(run.checkedCount), total: Double(max(1, run.checks.count)))
                .accessibilityLabel(run.coverageLabel)
            Text(run.coverageBreakdownLabel).font(.caption).foregroundStyle(.secondary)
            if let count = run.specialistCount { Text("\(count) reported \(count == 1 ? "specialist" : "specialists")").font(.caption).foregroundStyle(.secondary) }
            if let previous = runs.dropLast().last, run.id == runs.last?.id {
                Text("Previous review: \(previous.coverageLabel), \(previous.findingIDs.count) findings").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Expand the detailed check list without pushing the actionable findings below the initial viewport.
    private func coverageChecks(_ run: ProductTestRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(run.checks) { check in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: icon(check.status)).foregroundStyle(color(check.status)).frame(width: 16)
                        Text(check.title).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(check.status.label).font(.caption).foregroundStyle(.secondary)
                    }
                    if !check.evidence.isEmpty {
                        DisclosureGroup(check.method?.label ?? "Evidence") {
                            Text(check.evidence).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.font(.caption).padding(.leading, 23)
                    }
                }.accessibilityElement(children: .contain)
            }
        }
    }

    private var specialists: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Specialists · \(ws.productTestSpecialists.filter(\.active).count) active").font(.headline)
            ForEach(ws.productTestSpecialists) { specialist in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(specialist.name).font(.callout.weight(.medium))
                        Spacer()
                        Text(specialist.status).font(.caption).foregroundStyle(.secondary)
                    }
                    if !specialist.objective.isEmpty { Text(specialist.objective).font(.caption).foregroundStyle(.secondary).lineLimit(4) }
                    if !specialist.update.isEmpty { Text(specialist.update).font(.caption).lineLimit(4) }
                }
            }
        }
    }

    /// Group actions with the current project records they affect.
    private func findingList(viewingHistory: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Findings to review · \(findings.count)").font(.headline)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Spacer()
                Toggle("Include closed", isOn: $showAllFindings).toggleStyle(.checkbox).font(.caption)
            }
            if viewingHistory {
                Text("Approvals apply to current project findings. The historical report is read-only.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text(eligible.isEmpty ? "No findings currently ready to add to development. Expand a finding to see its status and next steps." : "\(eligible.count) findings ready to add to development. Expand each finding to review the evidence and proposed change.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !eligible.isEmpty {
                Button("Add \(eligible.count) \(eligible.count == 1 ? "finding" : "findings") to queue…") { approvalIDs = eligible; confirmApproval = true }
                    .buttonStyle(.bordered).disabled(!ws.canApproveRecommendations)
            }
            if findings.contains(where: { !$0.resolved && recommendations[$0.id]?.status == .completed }) {
                Button("Prepare retest of completed work") { configuration.mode = .retest }
                    .buttonStyle(.borderless).font(.caption)
                Text("Run a retest to confirm whether completed development resolved the findings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(findings) { finding in
                let recommendation = recommendations[finding.id]
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(finding.id) }, set: { value in
                    if value { expanded.insert(finding.id) } else { expanded.remove(finding.id) }
                })) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(finding.category.label + " · " + finding.method.label).font(.caption).foregroundStyle(.secondary)
                        section("Observed", text: finding.observed)
                        section("Expected", text: finding.expected)
                        section("Evidence", text: finding.evidence)
                        if let path = finding.screenshotPath, let root = ws.project?.root {
                            Button("View screenshot") {
                                let file = URL(fileURLWithPath: root).appendingPathComponent(path)
                                _ = ws.openArtifactLink(file)
                            }.buttonStyle(.link).font(.caption)
                        }
                        if finding.snapshotScreenshotRun != nil, let projectID = ws.selected {
                            Text(finding.reviewedScreenshotDigest == nil ? "Private screenshot awaiting review" : "Reviewed screenshot awaiting publication")
                                .font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button("Review screenshot…") {
                                    loadingScreenshot = true
                                    Task {
                                        let review = await ws.reviewProductTestScreenshot(finding.id)
                                        loadingScreenshot = false
                                        guard ws.selected == projectID else { return }
                                        if let review { screenshotReview = review }
                                        else { unavailableScreenshot = true }
                                    }
                                }
                                .disabled(loadingScreenshot)
                                Button("Discard capture", role: .destructive) {
                                    ws.discardProductTestScreenshot(finding, projectID: projectID)
                                }
                                .disabled(!ws.canDecideProductTestScreenshot)
                            }.buttonStyle(.borderless).font(.caption)
                        }
                        section("Proposed change", text: finding.action)
                        section("Acceptance check", text: finding.acceptance)
                        if let path = finding.requirementPath { Text(path).font(.caption).foregroundStyle(.secondary) }
                        if let onViewFinding, ws.artifacts.contains(where: { $0.path == ProductTestWorkbook.path }) {
                            Button("View in specification") { onViewFinding(finding) }.buttonStyle(.link).font(.caption)
                        }
                        if let recommendation {
                            HStack(spacing: 8) {
                                if let onDiscuss { Button("Discuss") { onDiscuss(recommendation) }.buttonStyle(.borderless) }
                                Spacer(minLength: 0)
                                if recommendation.status == .dismissed {
                                    Button("Reopen") { ws.dismissProductTestFinding(finding.id, dismissed: false) }.buttonStyle(.borderless)
                                } else if !finding.resolved, ws.canQueueRecommendationForAutomaticPlanning(recommendation) {
                                    Button("Dismiss") { ws.dismissProductTestFinding(finding.id, dismissed: true) }.buttonStyle(.borderless)
                                    Button("Add to queue…") { approvalIDs = [finding.id]; confirmApproval = true }
                                        .blueprintPrimaryAction().disabled(!ws.canApproveRecommendations)
                                        .accessibilityLabel("Add current project finding to queue: \(finding.title)")
                                }
                            }.font(.caption)
                        }
                    }.padding(.top, 8)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(finding.title).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        Text(findingState(finding, recommendation: recommendation)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Divider()
            }
        }.accessibilityElement(children: .contain)
    }

    /// Show the normalized capture at pixel size so small details can be inspected before publication.
    private func screenshotReviewSheet(_ review: Workspace.ProductTestScreenshotReview) -> some View {
        let image = RasterImage.thumbnail(encodedPNG: review.data.base64EncodedString(), maximumPixels: 4096)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Review private screenshot").font(.headline)
            Text("Scroll to inspect the entire capture. Publish only if it contains no credentials, personal information, or unrelated windows.")
                .font(.callout)
            if let image {
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: image, scale: 1)
                        .accessibilityLabel("Private screenshot preview")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            HStack {
                Spacer()
                Button("Keep private") { screenshotReview = nil }.keyboardShortcut(.cancelAction)
                Button("Publish reviewed screenshot") {
                    ws.approveProductTestScreenshot(review)
                    screenshotReview = nil
                }
                .disabled(image == nil || !ws.canDecideProductTestScreenshot || ws.selected != review.projectID)
            }
        }.padding(16).frame(width: 640, height: 480)
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Test runs").font(.headline)
            ForEach(runs.reversed()) { run in
                Button {
                    selectedRun = run.id; history = false
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(run.configuration.mode.rawValue + " · " + run.status.label).font(.callout.weight(.medium))
                        if run.id == runs.last?.id { Text("Latest run").font(.caption).foregroundStyle(.secondary) }
                        Text(run.startedAt.formatted() + " · " + run.coverageLabel).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
                Divider()
            }
        }.padding(14).frame(width: 320)
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func noticeView(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func restoreConfiguration() {
        configuration = ws.project?.productTestConfiguration ?? ProductTestConfiguration()
        screenshotReview = nil; selectedRun = nil; expanded = []; showAllFindings = false; showCoverage = ws.testingProduct || ws.productTestFindings.isEmpty
    }

    private func findingState(_ finding: ProductTestFinding, recommendation: ImprovementWorkItem?) -> String {
        let state: String
        if recommendation?.status == .dismissed { state = "Dismissed" }
        else if finding.resolved { state = "Resolved by retest" }
        else if recommendation?.status == .completed { state = "Development complete · retest needed" }
        else if ws.isRecommendationReserved(finding.id) { state = "Development queued" }
        else if finding.confirmedRequirement || finding.approved { state = "Confirmed work · ready for review" }
        else { state = finding.category.label }
        return finding.priority.rawValue.capitalized + " · " + state
    }

    private func rank(_ priority: ImprovementWorkItem.Priority) -> Int {
        switch priority { case .high: return 0; case .normal: return 1; case .low: return 2 }
    }
    private func icon(_ status: ProductTestCheck.Status) -> String {
        switch status {
        case .pending: return "circle"
        case .passed: return "checkmark.circle.fill"
        case .issue: return "exclamationmark.circle.fill"
        case .blocked: return "exclamationmark.triangle"
        case .inapplicable: return "minus.circle"
        }
    }
    private func color(_ status: ProductTestCheck.Status) -> Color {
        switch status { case .passed: return .green; case .issue, .blocked: return .orange; default: return .secondary }
    }
}

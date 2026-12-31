import AppKit
import SwiftUI
import WebKit
import Network

/// Exercise inspector logic and the actual isolated WebKit preview independently.
@main struct InspectorChecks {
    @MainActor static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.isEmpty || arguments == ["--pure"] || arguments == ["--webkit"] else {
            throw NSError(domain: "BlueprintInspectorTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Usage: inspector-checks [--pure | --webkit]"])
        }
        if arguments != ["--webkit"] {
            checkDesignSelection()
            checkDesignPickerLabels()
            checkProductTestCoverageSummary()
            checkWorkbookShortcutLabel()
            checkWorkbookFollowUpPrerequisites()
            checkBuildActivity()
            checkBuildVisibilityTrace()
            checkBuildActivityFeed()
            checkBuildVerificationSummary()
            await checkBackgroundActivityProjection()
            try await checkRetainedActivityDisclosures()
            await checkActivityReadingAnchor()
        checkBuildCompletionReport()
            checkSnapshotPaths()
            try await checkSnapshotTimeout()
            checkHistoryImageDecode()
            checkScreenshotAnnotation()
            try checkScreenSelectionCancellation()
            checkSavedSessionMetadata()
            if arguments == ["--pure"] { return }
        }
        try await checkWebKit()
    }

    /// Verify the shared inspector totals and the independent failure jump target.
    private static func checkBuildVerificationSummary() {
        let failed = BuildActivity.commandActivity(command: "./scripts/test.sh", status: "failed", exitCode: 1, output: "Fixture failure")
        let passed = BuildActivity.commandActivity(command: "./scripts/test.sh", status: "completed", exitCode: 0, output: "")
        let inspection = BuildActivity.commandActivity(command: "ls", status: "completed", exitCode: 0, output: "")
        let fixtures: [(records: [String], summary: String?, failures: Int, failureOffset: Int?)] = [
            ([failed], "0 of 1 checks confirmed", 1, 1),
            ([inspection], nil, 0, nil),
            ([passed, failed, inspection], "1 of 2 checks confirmed", 1, 2)
        ]
        for fixture in fixtures {
            var feed = BuildActivityFeed()
            feed.refresh(["Build requested · verification fixture"] + fixture.records, excludingSummary: nil)
            precondition(feed.evidence.verificationSummary == fixture.summary)
            precondition(feed.evidence.failedSteps == fixture.failures)
            precondition(feed.lastFailureOffset == fixture.failureOffset)
            if let offset = fixture.failureOffset {
                let row = feed.currentGroups.flatMap(\.entries).first { $0.offset == offset }
                precondition(row?.element == failed)
            }
        }
        print("Verified Build totals and failure rows for failed-only, inspection-only and mixed activity")
    }

    /// Exercise the visible prerequisite text and available review actions.
    private static func checkWorkbookFollowUpPrerequisites() {
        var entry = WorkbookCoverage.Entry(path: ".blueprint/example.md", hash: "fixture", status: .remaining,
            detail: "Focused inspector verified distinct labels. Spoken VoiceOver remains open.")
        var prerequisites = WorkbookCoverage.FollowUpPrerequisites(entry: entry)
        let spoken = "Manual check required: Perform the spoken VoiceOver check in an approved audible session."
        precondition(prerequisites.labels == [spoken] && prerequisites.reviewAction == nil)
        entry.criteria = [
            .init(id: "FIX", status: .remaining, evidence: "Development needed: Repair focus return."),
            .init(id: "CHECK", status: .remaining, evidence: "Spoken VoiceOver remains unverified."),
            .init(id: "PASSED", status: .verified, evidence: "Manual check required: Already verified.")
        ]
        prerequisites = .init(entry: entry)
        precondition(prerequisites.labels == ["Development needed: Repair focus return.", spoken])
        precondition(prerequisites.reviewAction == "Add to queue…")
        entry.criteria = [.init(id: "UNKNOWN", status: .review, evidence: "No specific acceptance result was reported.")]
        prerequisites = .init(entry: entry)
        precondition(prerequisites.labels.count == 2 && prerequisites.requiresReview)
        precondition(prerequisites.reviewAction == "Review follow-up…")
        entry.criteria = nil
        entry.detail = "A possible gap still needs clarification."
        prerequisites = .init(entry: entry, latestAttempt: "Automated check passed. Spoken VoiceOver remains blocked.")
        precondition(prerequisites.manual.count == 1 && prerequisites.requiresReview && !prerequisites.isManualOnly)
        entry.detail = "Focus return still fails. Spoken VoiceOver remains open."
        precondition(WorkbookCoverage.FollowUpPrerequisites(entry: entry).requiresReview)
    }

    /// Check that the Build shortcut attributes saved counts and preserves its pending label.
    private static func checkWorkbookShortcutLabel() {
        var coverage = WorkbookCoverage(artifacts: [], revision: "fixture")
        coverage.entries = (0..<25).map {
            .init(path: ".blueprint/fixture-\($0).md", hash: "fixture", status: $0 < 13 ? .remaining : .verified)
        }
        precondition(coverage.buildShortcutLabel == "Workbook · 25 documents")
        coverage.terminal = "completed"
        precondition(coverage.buildShortcutLabel == "Workbook · Last general build · 25/25 reported · 13 outstanding documents")
    }

    /// Check normalized title collisions against distinct preview paths and a separate explicit selection.
    private static func checkDesignPickerLabels() {
        let alpha = Artifact(path: ".blueprint/designs/alpha/shared/preview.html", text: "<h1>Alpha concept</h1>", hash: nil)
        let beta = Artifact(path: ".blueprint/designs/beta/shared/preview.html", text: "<h1>Beta concept</h1>", hash: nil)
        let selected = Artifact(path: ".blueprint/designs/brand-board/preview.html", text: "<h1>Brand board</h1>", hash: nil)
        let designs = [alpha, beta, selected]
        let specification = "Selected design: [Brand Board](designs/brand-board/preview.html)."
        let associations = DesignSelection.associations(in: specification)
        let options = DesignPickerOption.options(for: designs)

        precondition(options.map(\.path) == designs.map(\.path))
        precondition(options.map(\.label) == [
            "Shared (designs/alpha/shared/preview.html)",
            "Shared (designs/beta/shared/preview.html)",
            "Brand Board"
        ])
        let previews = Dictionary(uniqueKeysWithValues: designs.map { ($0.path, $0.text) })
        let tags = Dictionary(uniqueKeysWithValues: options.map { ($0.label, $0.path) })
        precondition(tags["Shared (designs/alpha/shared/preview.html)"].flatMap { previews[$0] } == "<h1>Alpha concept</h1>")
        precondition(tags["Shared (designs/beta/shared/preview.html)"].flatMap { previews[$0] } == "<h1>Beta concept</h1>")
        precondition(associations.preferredPath(designs.map(\.path)) == selected.path)
        print("Verified duplicate design picker labels, preview paths and separate explicit selection")
    }

    /// Verify the overview accounts for every check and follows the selected report.
    private static func checkProductTestCoverageSummary() {
        var historical = ProductTestRun(configuration: .init(), revision: "historical", findings: [])
        historical.checks = ProductTestCheck.Status.allCases.map { status in
            ProductTestCheck(id: status.rawValue, title: status.label, status: status)
        }
        var latest = ProductTestRun(configuration: .init(), revision: "latest", findings: [])
        latest.checks = historical.checks.filter { $0.status != .inapplicable }
        let runs = [historical, latest]

        let historicalReport = ProductTestReviewSelection(runs: runs, selectedID: historical.id)!.run
        let breakdown = historicalReport.coverageBreakdownLabel
        precondition(historicalReport.coverageLabel == "3 of 5 checks covered")
        precondition(breakdown == "1 passed · 1 with issues · 1 blocked · 1 outstanding · 1 inapplicable")
        let counts = breakdown.components(separatedBy: " · ").compactMap {
            $0.split(separator: " ").first.flatMap { Int($0) }
        }
        precondition(counts.count == 5 && counts.reduce(0, +) == historicalReport.checks.count)

        let latestReport = ProductTestReviewSelection(runs: runs, selectedID: latest.id)!.run
        precondition(latestReport.coverageLabel == "2 of 4 checks covered")
        precondition(latestReport.coverageBreakdownLabel == "1 passed · 1 with issues · 1 blocked · 1 outstanding · 0 inapplicable")
        print("Test overview accounts for every check in historical and latest reports")
    }

    /// Verify partially clipped anchors survive append and retention and fail closed when removed.
    @MainActor private static func checkActivityReadingAnchor() async {
        let project = UUID()
        let events = (0..<24).map { "Command · completed\nfixture row \($0)" }
        let initial = await BuildActivityFeed().projected(events, excludingSummary: nil,
                                                          history: .init(projectID: project, discardedCount: 0))!.feed
        precondition(initial.matchesSnapshot(events, summary: nil, history: .init(projectID: project, discardedCount: 0)))
        precondition(!initial.matchesSnapshot(events + ["Failed tool"], summary: nil, history: .init(projectID: project, discardedCount: 0)))
        precondition(!initial.matchesSnapshot(events, summary: "Final report", history: .init(projectID: project, discardedCount: 0)))
        precondition(!initial.matchesSnapshot(events, summary: nil, history: .init(projectID: project, discardedCount: 1)))
        precondition(!initial.matchesSnapshot(events, summary: nil, history: .init(projectID: UUID(), discardedCount: 0)))
        let rows = initial.displayRows(compact: false, includingEarlier: true, expanded: [])
        let frames = Dictionary(uniqueKeysWithValues: rows.enumerated().map { index, row in
            (initial.presentationID(for: row.id), CGRect(x: 0, y: index * 40, width: 300, height: 40))
        })
        let viewport = CGRect(x: 0, y: 247, width: 300, height: 200)
        guard let anchor = BuildActivityReadingAnchor.capture(frames: frames, viewport: viewport) else {
            preconditionFailure("Expected the partially visible activity row")
        }
        precondition(anchor.id == .event(6) && anchor.offset == -7 && anchor.precedingRows == 6)
        precondition(anchor.scrollOffset(in: frames) == 247)
        let updated = await initial.projected(Array(events.dropFirst(3)) + ["Command · completed\nappended"], excludingSummary: nil,
                                              history: .init(projectID: project, discardedCount: 3))!.feed
        let retained = updated.displayRows(compact: false, includingEarlier: true, expanded: [])
        let index = retained.firstIndex { updated.presentationID(for: $0.id) == anchor.id }!
        var window = ConversationWindow(capacity: 16)
        window.restore(index - retained.startIndex, precedingRows: anchor.precedingRows, total: retained.count)
        precondition(window.range(total: retained.count) == 0..<16)
        precondition(window.range(total: retained.count + 4) == 0..<16)
        precondition(anchor.scrollOffset(in: [anchor.id: CGRect(x: 0, y: 120, width: 300, height: 40)]) == 127)

        let trimmed = await updated.projected(Array(events.dropFirst(7)), excludingSummary: nil,
                                               history: .init(projectID: project, discardedCount: 7))!.feed
        precondition(!trimmed.displayRows(compact: false, includingEarlier: true, expanded: [])
            .contains { trimmed.presentationID(for: $0.id) == anchor.id })
        precondition(anchor.scrollOffset(in: [:]) == nil)
        precondition(BuildActivityReadingAnchor.capture(frames: frames, viewport: .zero) == nil)
        print("Build activity reading anchor passed")
    }

    /// Verify trace IDs survive reevaluation and change on reopening or switching projects.
    @MainActor private static func checkBuildVisibilityTrace() {
        var markers: [BuildTimingTrace.Marker] = []
        var ids: [UInt64] = []
        BuildTimingTrace.reentryCapture = { id, marker, _ in
            markers.append(marker)
            ids.append(id)
        }
        defer {
            BuildTimingTrace.observeVisibleBuild(project: nil)
            BuildTimingTrace.reentryCapture = nil
        }
        let project = UUID()
        // Toolbar opens Build, and reevaluation preserves the visible interval.
        BuildTimingTrace.observeVisibleBuild(project: project)
        let first = BuildTimingTrace.returnID
        BuildTimingTrace.observeVisibleBuild(project: project)
        precondition(first != 0 && BuildTimingTrace.returnID == first)
        BuildTimingTrace.mark(.buildBodyEvaluation)
        // Picker leaves Build and returns to the same project.
        BuildTimingTrace.observeVisibleBuild(project: nil)
        precondition(BuildTimingTrace.returnID == 0)
        BuildTimingTrace.mark(.activityCheckpoint)
        BuildTimingTrace.observeVisibleBuild(project: project)
        let returned = BuildTimingTrace.returnID
        precondition(returned > first)
        // Closing and reopening the inspector keeps Build selected.
        var expectedMarkers: [BuildTimingTrace.Marker] = [.returnInput, .buildBodyEvaluation, .returnEnd, .returnInput]
        var expectedIDs = [first, first, first, returned]
        for _ in 0..<2 {
            let closing = BuildTimingTrace.returnID
            BuildTimingTrace.observeVisibleBuild(project: nil)
            BuildTimingTrace.observeVisibleBuild(project: nil)
            precondition(BuildTimingTrace.returnID == 0)
            BuildTimingTrace.mark(.activityCheckpoint)
            BuildTimingTrace.observeVisibleBuild(project: project)
            let reopened = BuildTimingTrace.returnID
            precondition(reopened > closing)
            expectedMarkers += [.returnEnd, .returnInput]
            expectedIDs += [closing, reopened]
        }
        let previous = BuildTimingTrace.returnID
        BuildTimingTrace.observeVisibleBuild(project: UUID())
        let switched = BuildTimingTrace.returnID
        precondition(switched > previous)
        BuildTimingTrace.observeVisibleBuild(project: nil)
        precondition(markers == expectedMarkers + [.returnEnd, .returnInput, .returnEnd])
        precondition(ids == expectedIDs + [previous, switched, switched])
        print("Verified Build visibility marker order, fresh return IDs and hidden activity isolation")
    }

    /// Cancel both a pending screen selector and a running process without leaving a child alive.
    private static func checkScreenSelectionCancellation() throws {
        let pending = ScreenRegionCapture.SelectionProcess()
        let neverStarted = Process()
        neverStarted.executableURL = URL(fileURLWithPath: "/bin/sleep")
        neverStarted.arguments = ["30"]
        pending.cancel()
        let launchedAfterCancel = try pending.run(neverStarted)
        precondition(!launchedAfterCancel)
        precondition(!neverStarted.isRunning && pending.wasCancelled)

        let active = ScreenRegionCapture.SelectionProcess()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        let launched = try active.run(process)
        precondition(launched)
        precondition(process.isRunning)
        active.cancel()
        process.waitUntilExit()
        precondition(active.wasCancelled && !process.isRunning)
        print("Screen capture cancellation prevents launch and terminates a running selector")
    }

    /// Verify the selected region and annotations are flattened into the same image at its native dimensions.
    @MainActor private static func checkScreenshotAnnotation() {
        let bitmap = CGContext(data: nil, width: 160, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
        let image = bitmap.makeImage()!
        let mark = ScreenshotMark(kind: .highlight, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.4, y: 0.4))
        let arrow = ScreenshotMark(kind: .arrow, start: CGPoint(x: 0.5, y: 0.7), end: CGPoint(x: 0.9, y: 0.7))
        let png = ScreenshotMark.render(image: image, marks: [mark, arrow])!
        let decoded = NSBitmapImageRep(data: png)!
        precondition(decoded.pixelsWide == 160 && decoded.pixelsHigh == 100)
        let highlighted = decoded.colorAt(x: 40, y: 25)!.usingColorSpace(.deviceRGB)!
        let untouched = decoded.colorAt(x: 100, y: 25)!.usingColorSpace(.deviceRGB)!
        precondition(highlighted.blueComponent < untouched.blueComponent - 0.1)
        precondition(untouched.blueComponent > 0.95)
        let arrowPixel = decoded.colorAt(x: 108, y: 70)!.usingColorSpace(.deviceRGB)!
        precondition(arrowPixel.redComponent > 0.9 && arrowPixel.greenComponent < 0.6)
        precondition(ScreenshotMark.normalized(CGPoint(x: -20, y: 120), in: CGSize(width: 160, height: 100)) == CGPoint(x: 0, y: 1))

        let renderer = ImageRenderer(content: ScreenshotMark.preview(marks: [mark, arrow], imageSize: CGSize(width: 160, height: 100))
            .frame(width: 640, height: 400).background(Color.white))
        let preview = NSBitmapImageRep(cgImage: renderer.cgImage!)
        precondition(preview.pixelsWide == 640 && preview.pixelsHigh == 400)
        let scaledArrowPixel = preview.colorAt(x: 432, y: 282)!.usingColorSpace(.deviceRGB)!
        let outsideArrow = preview.colorAt(x: 432, y: 286)!.usingColorSpace(.deviceRGB)!
        precondition(scaledArrowPixel.redComponent > 0.9 && scaledArrowPixel.greenComponent < 0.6)
        precondition(outsideArrow.greenComponent > 0.95)
        print("Screenshot highlights and arrows flatten at the correct coordinates and preserve image dimensions")
        print("Screenshot annotation preview preserves the exported stroke width when enlarged fourfold")
    }

    /// Decode a real PNG fixture into a bounded comparison image; reject invalid and non-PNG data.
    private static func checkHistoryImageDecode() {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 24,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.bitmapData!.initialize(repeating: 0xFF, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        let png = bitmap.representation(using: .png, properties: [:])!
        let image = RasterImage.thumbnail(encodedPNG: png.base64EncodedString(), maximumPixels: 12)
        precondition(image?.width == 12 && image?.height == 6)
        precondition(RasterImage.thumbnail(encodedPNG: png.base64EncodedString(), maximumPixels: 0) == nil)
        let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
        precondition(RasterImage.thumbnail(encodedPNG: jpeg.base64EncodedString(), maximumPixels: 12) == nil)
        precondition(RasterImage.thumbnail(encodedPNG: "Invalid image", maximumPixels: 12) == nil)
        print("Verified bounded PNG history thumbnails and invalid/non-PNG rejection")
    }

    /// Interpret the installed ThreadListResponse's tagged source and runtime status without inventing defaults.
    private static func checkSavedSessionMetadata() {
        let listed = SavedSession(["id": "one", "name": " ", "preview": "A saved session", "source": "vscode",
                                   "status": ["type": "active", "activeFlags": []], "updatedAt": 100.0])!
        precondition(listed.name == "A saved session" && listed.source == "Visual Studio Code")
        precondition(listed.reportedStatus == "Active" && listed.updatedAt == Date(timeIntervalSince1970: 100))
        let custom = SavedSession(["id": "two", "source": ["custom": "Local client"], "status": ["type": "notLoaded"]])!
        precondition(custom.source == "Custom: Local client" && custom.reportedStatus == "Not loaded" && custom.updatedAt == nil)
        let specialist = SavedSession(["id": "three", "source": ["subAgent": "review"], "status": ["type": "idle"]])!
        precondition(specialist.source == "Specialist session" && specialist.reportedStatus == "Idle")
        let unknown = SavedSession(["id": "four", "source": "unknown", "status": ["type": "unrecognized"]])!
        precondition(unknown.source == "Source not reported" && unknown.reportedStatus == "Status not reported" && unknown.updatedAt == nil)
        let absent = SavedSession(["id": "five"])!
        precondition(absent.name == "Unnamed Codex session" && absent.source == "Source not reported" && absent.reportedStatus == "Status not reported")
        print("Verified saved session names, reported source/status and missing update metadata")
    }

    /// Run real rendering and network-isolation assertions in the native fixture.
    @MainActor private static func checkWebKit() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let coordinator = DesignPreview.Coordinator()
        let view = DesignPreview.isolatedView(coordinator: coordinator)
        let frame = NSRect(x: 0, y: 0, width: 500, height: 280)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.close() }

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let canary = try NWListener(using: parameters)
        canary.newConnectionHandler = { connection in
            connection.cancel()
            preconditionFailure("The isolated preview attempted a network connection")
        }
        canary.start(queue: DispatchQueue(label: "blueprint.preview-test"))
        defer { canary.cancel() }
        let deadline = Date().addingTimeInterval(4)
        while canary.port == nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let port = canary.port else { preconditionFailure("Local network canary could not start") }
        let target = "http://127.0.0.1:\(port.rawValue)/preview-canary"

        let html = """
        <!doctype html><html><head><style>@import url('\(target)/import.css'); body { background: lime }
        @media(max-width: 500px) { body { background: orange } }</style>
        <link rel="stylesheet" href="\(target)/style.css">
        <link rel="preconnect" href="http://127.0.0.1:\(port.rawValue)">
        <link rel="dns-prefetch" href="//127.0.0.1:\(port.rawValue)">
        <link rel="prefetch" href="\(target)/prefetch">
        <meta http-equiv="refresh" content="0;url=\(target)/refresh"></head>
        <body><h1>Viewport check</h1><script>document.title = "Script ran"</script>
        <img src="\(target)/image.png"><iframe src="\(target)/frame" style="display:none"></iframe><div style="background-image: url('\(target)/background.png');height:1600px"></div></body></html>
        """
        coordinator.updateDocument(html, width: 1024, in: view)
        try await waitForLoad(coordinator)
        precondition(coordinator.rulesReady && !coordinator.loadFailed)
        _ = try await view.evaluateJavaScript("document.body.setAttribute('data-review-marker', 'retained')")
        for (width, color) in [(1024, "rgb(0, 255, 0)"), (390, "rgb(255, 165, 0)")] {
            coordinator.updateDocument(html, width: width, in: view)
            try await waitForLoad(coordinator)
            let result = try await view.evaluateJavaScript("[window.innerWidth, document.compatMode, getComputedStyle(document.body).backgroundColor, document.title, document.documentElement.scrollHeight > window.innerHeight, document.body.getAttribute('data-review-marker')]")
            guard let values = result as? [Any], let actual = values[0] as? Int else { preconditionFailure("Invalid preview result") }
            precondition(abs(actual - width) < 5, "Responsive width mismatch")
            precondition(values[1] as? String == "CSS1Compat", "Preview is in quirks mode")
            precondition(values[2] as? String == color, "Responsive media queries do not match the selected viewport")
            precondition(values[3] as? String != "Script ran", "Authored script executed")
            precondition(values[4] as? Bool == true, "Fixture must extend beyond the visible viewport")
            precondition(values[5] as? String == "retained", "Changing viewport must retain the loaded document")
            let snapshot = try await view.takeSnapshot(configuration: DesignPreview.snapshotConfiguration(bounds: view.bounds))
            guard let captured = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                preconditionFailure("Could not capture the preview bitmap")
            }
            let actualAspect = CGFloat(captured.width) / CGFloat(captured.height)
            precondition(abs(actualAspect - (view.bounds.width / view.bounds.height)) < 0.02, "Snapshot must represent the visible viewport, not the full document")
            let encoded = await Task.detached { DesignPreview.pngData(captured) }.value
            guard let png = encoded, let bitmap = NSBitmapImageRep(data: png),
                  let pixel = bitmap.colorAt(x: bitmap.pixelsWide * 4 / 5, y: bitmap.pixelsHigh * 4 / 5)?.usingColorSpace(.deviceRGB) else {
                preconditionFailure("Could not decode the captured preview")
            }
            if width == 390 {
                precondition(pixel.redComponent > 0.8 && pixel.greenComponent > 0.4 && pixel.greenComponent < pixel.redComponent - 0.15)
            } else {
                precondition(pixel.greenComponent > 0.8 && pixel.redComponent < 0.15)
            }
            precondition(pixel.blueComponent < 0.15)
            print("Verified \(width)-pixel viewport, rendered snapshot, standards mode and script isolation")
        }
        // Trigger a would-be navigation from test code. The preview delegate must cancel it.
        _ = try? await view.evaluateJavaScript("window.location.href = '\(target)/navigate'")
        try await Task.sleep(for: .milliseconds(500))
        precondition(view.url?.absoluteString == "about:blank")
        print("Verified loopback network canary and external navigation remained blocked")

        let stalled = DesignPreview.Coordinator()
        let stalledView = DesignPreview.isolatedView(coordinator: stalled)
        stalled.monitorLoad(in: stalledView, message: "Fixture load timed out", timeout: 0.02)
        try await Task.sleep(for: .milliseconds(100))
        precondition(stalled.state == .unavailable("Fixture load timed out"))
        print("Verified stalled preview transitions to an unavailable state")
    }

    /// Snapshot paths preserve the default convention and identify all other concepts and viewports independently.
    private static func checkSnapshotPaths() {
        precondition(DesignPreview.viewportWidth("Desktop") == 1024)
        precondition(DesignPreview.viewportWidth("Mobile") == 390)
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 280)
        precondition(DesignPreview.snapshotConfiguration(bounds: bounds).rect == bounds)
        let journal = ".blueprint/designs/journal.html"
        let other = ".blueprint/designs/another concept.html"
        let preview = ".blueprint/designs/studio/preview.html"
        precondition(DesignPreview.snapshotPath(for: journal, viewport: "Desktop") == ".blueprint/designs/journal-screenshot.png")
        precondition(DesignPreview.snapshotPath(for: journal, viewport: "Mobile") == ".blueprint/designs/journal-screenshot-mobile.png")
        precondition(DesignPreview.snapshotPath(for: other, viewport: "Desktop") == ".blueprint/designs/another concept-screenshot.png")
        precondition(DesignPreview.snapshotPath(for: preview, viewport: "Desktop") == ".blueprint/designs/studio/screenshot.png")
        let siblings = [journal, other, ".blueprint/designs/preview.html"]
        let destinations = siblings.flatMap { path in ["Desktop", "Mobile"].map { DesignPreview.snapshotPath(for: path, viewport: $0) } }
        precondition(Set(destinations).count == 6)
        print("Verified stable, separate desktop/mobile snapshot destinations for default and named concepts")
    }

    /// A stalled capture must unlock its caller, and late native callbacks must not save another image.
    @MainActor private static func checkSnapshotTimeout() async throws {
        var results: [Result<Data, Error>] = []
        let capture = DesignPreview.SnapshotCapture(timeout: 0.02) { results.append($0) }
        try await Task.sleep(for: .milliseconds(100))
        precondition(results.count == 1)
        if case .failure = results[0] {} else { preconditionFailure("Expected snapshot timeout") }
        capture.finish(.success(Data([1])))
        precondition(results.count == 1)
        let success = DesignPreview.SnapshotCapture(timeout: 0.02) { results.append($0) }
        success.finish(.success(Data([2])))
        try await Task.sleep(for: .milliseconds(100))
        precondition(results.count == 2)
        let received = try results[1].get()
        precondition(received == Data([2]))
        _ = DesignPreview.SnapshotCapture(timeout: 0.02) { results.append($0) }
        try await Task.sleep(for: .milliseconds(100))
        precondition(results.count == 3)
        if case .failure = results[2] {} else { preconditionFailure("Expected abandoned snapshot timeout") }
        print("Verified stalled snapshot recovery and suppression of duplicate results")
    }

    /// Replay identical command records through routine evidence and the saved Build feed.
    private static func checkVerificationEvidence() {
        let wrapper = #"./scripts/test.sh inspector; result=$?; exit "$result""#
        let cases: [(String, VerificationCommandKind?, Int?, Bool)] = [
            ("./scripts/test.sh workspace", .tests, 0, true),
            ("/bin/zsh -lc 'cd /tmp/project && ./scripts/test.sh workspace'", .tests, 0, true),
            ("git diff --check", .checks, 0, true),
            ("./scripts/test.sh workspace || true", .tests, 0, false),
            ("/bin/zsh -lc 'export TMPDIR=/tmp/fixture; ./scripts/test.sh model'", .tests, 0, true),
            ("python3 -I scripts/test-relay.py", .tests, 0, true),
            ("TMPDIR='/tmp/example folder' pytest # || true", .tests, 0, true),
            ("  bash -c 'cd \"/tmp/fixture folder\" && pytest'  ", .tests, 0, true),
            ("printf 'pytest && git diff --check'", nil, 0, false),
            ("pytest 'value || true'", .tests, 0, true),
            ("# pytest", nil, 0, false),
            ("zsh -lc 'pytest --help'", nil, 0, false),
            ("python3 -I --version scripts/test-relay.py", nil, 0, false),
            ("node fixture.js --check", nil, 0, false),
            ("xcodebuild -scheme test", nil, 0, false),
            ("git diff -- --check", nil, 0, false),
            ("pytest-helper", nil, 0, false),
            ("pytest | cat", .tests, 0, false),
            ("pytest; true", .tests, 0, false),
            ("pytest && export TMPDIR=/tmp; git diff --check", .checks, 0, false),
            ("true || pytest", .tests, 0, false),
            ("pytest & & true", .tests, 0, false),
            ("pytest\ntrue", .tests, 0, false),
            ("pytest", .tests, nil, false),
            ("pytest", .tests, 1, false),
            ("pytest || false", .tests, 1, false),
            (wrapper, .tests, 0, true),
            (wrapper, .tests, 1, false),
            (wrapper, .tests, nil, false),
            ("pytest\ncode=$?\nexit \"$code\"", .tests, 0, true),
            (#"pytest || true; result=$?; exit "$result""#, nil, 0, false),
            (#"pytest; result=$?; result=0; exit "$result""#, nil, 0, false),
            (#"pytest; result=$?; exit "$other""#, nil, 0, false),
            (#"pytest; true; result=$?; exit "$result""#, nil, 0, false),
            (#"pytest; result=$?; exit "$result"; true"#, nil, 0, false),
            (#"pytest \; result=$?; exit "$result""#, nil, 0, false),
            (#"printf 'pytest; result=$?; exit "$result"'"#, nil, 0, false),
            (#"pytest; RANDOM=$?; exit "$RANDOM""#, nil, 0, false),
            (#"pytest; BASH_SUBSHELL=$?; exit "$BASH_SUBSHELL""#, nil, 0, false),
        ]
        var events = ["Build requested · verification fixture"]
        var items: [JSON] = []
        var routine = ImprovementTurnEvidence()
        let records = cases.map { ($0.0, $0.1, $0.2, $0.3, $0.2 == 1 ? "failed" : "completed") }
            + [(wrapper, .tests, 0, false, "inProgress")]
        for (command, kind, exitCode, confirmed, status) in records {
            let raw = BuildActivity.commandActivity(command: command, status: status, exitCode: exitCode, output: "fixture")
            precondition(VerificationCommandKind.recognize(command) == kind, command)
            precondition(BuildActivity.verificationKind(in: raw) == kind, command)
            precondition(BuildActivity.recordedCommand(in: raw) == command, command)
            precondition(BuildRunEvidence.isCompletedCheck(raw) == confirmed, command)
            var item: JSON = ["type": "commandExecution", "command": command, "status": status]
            if let exitCode { item["exitCode"] = exitCode }
            items.append(item)
            let before = routine.verificationActions
            let recognizedBefore = routine.recognizedVerificationCommands
            routine.record(item)
            precondition(routine.verificationActions - before == (confirmed ? 1 : 0), command)
            precondition(routine.recognizedVerificationCommands - recognizedBefore == (kind == nil ? 0 : 1), command)
            events.append(raw)
        }
        var feed = BuildActivityFeed()
        feed.refresh(events, excludingSummary: nil)
        precondition(feed.evidence.recognizedChecks == records.filter { $0.1 != nil }.count)
        precondition(feed.evidence.completedChecks == records.filter { $0.3 }.count)
        let saved = try! JSONEncoder().encode(events)
        let restored = try! JSONDecoder().decode([String].self, from: saved)
        var restoredFeed = BuildActivityFeed()
        restoredFeed.refresh(restored, excludingSummary: nil)
        let savedItems = try! JSONSerialization.data(withJSONObject: items)
        let restoredItems = try! JSONSerialization.jsonObject(with: savedItems) as! [JSON]
        var restoredRoutine = ImprovementTurnEvidence()
        for item in restoredItems { restoredRoutine.record(item) }
        precondition(restoredFeed.evidence.recognizedChecks == restoredRoutine.recognizedVerificationCommands)
        precondition(restoredFeed.evidence.completedChecks == restoredRoutine.verificationActions)
        precondition(restoredRoutine.recognizedVerificationCommands == routine.recognizedVerificationCommands)
        precondition(restoredRoutine.verificationActions == routine.verificationActions)
        print("Verified recognition and confirmed exit evidence across routine and saved Build records")
    }

    /// Preserve accurate activity summaries, real failure details and bounded previews.
    private static func checkBuildActivity() {
        let command = BuildActivity("Command · failed\n/bin/zsh -lc './scripts/test.sh && ./scripts/build.sh'\nTests.swift:10: error: expected output")
        precondition(command.title == "Run checks" && command.result == "failed")
        precondition(command.failureDetail == "Tests.swift:10: error: expected output")
        precondition(command.raw.contains("./scripts/build.sh"))
        precondition(BuildActivity("Command · failed\npython3 fixture.py\nExit code: 3").failureDetail == "Exit code: 3")
        let legacyWindowsOutput = BuildActivity("Command · failed\npython3 fixture.py\nExit code: 3\r\n")
        precondition(legacyWindowsOutput.failureDetail == "Exit code: 3")
        let malformedExitLine = BuildActivity("Command · failed\npython3 fixture.py\nExit status: unknown: 7\nExit status: 3")
        precondition(malformedExitLine.failureDetail == "Exit status: 3")
        let recordedWindowsOutput = BuildActivity.commandActivity(command: "python3 fixture.py",
            status: "failed", exitCode: 3, output: "Error: missing résumé\r\nOther output\r\n")
        precondition(BuildActivity(recordedWindowsOutput).failureDetail == "Error: missing résumé")
        let quietFailure = BuildActivity.commandActivity(command: "python3 fixture.py",
            status: "failed", exitCode: 3, output: "")
        precondition(BuildActivity(quietFailure).failureDetail == "Exit code: 3")
        let summarizedFailure = BuildActivity.commandActivity(command: "./scripts/test.sh",
            status: "failed", exitCode: nil, output: "10 failed")
        precondition(BuildActivity(summarizedFailure).failureDetail == "10 failed")
        let testFailure = BuildActivity("Command · failed\n./scripts/test.sh\n42 passed, 0 failed\n32 passed, 10 failed")
        precondition(testFailure.failureDetail == "32 passed, 10 failed")
        let framedFailure = BuildActivity.commandActivity(command: "printf 'error: example'\n./scripts/test.sh",
            status: "failed", exitCode: 3, output: "One step failed\nExit code: 3\nerror: actual diagnostic")
        precondition(BuildActivity(framedFailure).failureDetail == "error: actual diagnostic",
                     "A recorded diagnostic takes priority over the command text, failure summary and exit status.")
        precondition(BuildActivity("Command · failed\npython3 fixture.py").failureDetail == "No additional error details were provided")
        let verboseFailure = "Command · failed\npython3 fixture.py\nError: " + String(repeating: "x", count: 8_000)
        precondition((BuildActivity(verboseFailure).failureDetail?.count ?? 0) <= 1_201)
        precondition(BuildActivity(verboseFailure).raw == verboseFailure)
        let exactDiagnostic = "Error: " + String(repeating: "x", count: 1_192) + "👩🏽‍💻"
        let failureHeader = "Command · failed\npython3 fixture.py\n"
        precondition(BuildActivity(failureHeader + exactDiagnostic).failureDetail == exactDiagnostic)
        precondition(BuildActivity(failureHeader + exactDiagnostic + "!").failureDetail == exactDiagnostic + "…")
        precondition(!BuildActivity.isFailure("Failed"), "A terse agent update cannot establish a recorded tool failure.")
        precondition(!BuildActivity.isFailure("The previous approach · failed"), "Narrative two-part updates cannot establish a tool failure.")
        let source = BuildActivity("Command · completed\n/bin/bash -lc 'git diff'\n")
        precondition(source.title == "Inspect source changes" && source.result == "completed")
        let similar = BuildActivity("Command · completed\n./scripts/test.sh.backup\n")
        precondition(similar.title == "Command")
        precondition(BuildActivity("Command · completed\npython3 tests/smoke.py").title == "Run tests")
        precondition(BuildActivity("Command · completed\npython3 smoke_check.py").title == "Run checks")
        precondition(BuildActivity("Command · completed\npython3 scripts/smoke_test.py").title == "Run tests")
        precondition(BuildActivity("Command · completed\npython3 smoke_check.py.backup").title == "Run Python")
        precondition(BuildActivity("Command · completed\npnpm run lint").title == "Run checks")
        precondition(BuildActivity("Command · completed\nyarn build").title == "Build application")
        precondition(!BuildRunEvidence.isCompletedCheck("Command · completed\nyarn build"))
        precondition(BuildRunEvidence.isCompletedCheck(BuildActivity.commandActivity(
            command: "yarn build", status: "completed", exitCode: 0, output: "")))
        precondition(BuildActivity("Command · completed\n\npytest appeared in output").title == "Command")
        precondition(!BuildRunEvidence.isCompletedCheck("Command · completed\n\npytest appeared in output"))
        precondition(BuildRunEvidence.isCompletedCommand("Command · completed\nprintf B > job-b.txt && cmp job-a.txt job-b.txt"))
        precondition(!BuildRunEvidence.isCompletedCheck("Command · completed\nprintf B > job-b.txt && cmp job-a.txt job-b.txt"))
        precondition(!BuildRunEvidence.isCompletedCommand("Command · completed\n\npytest appeared in output"))
        precondition(!BuildRunEvidence.isCompletedCommand("Command · failed\nls"))
        precondition(!BuildRunEvidence.isCompletedCommand("Command · inProgress\nls"))
        precondition(BuildActivity("Command · completed\npython3 -m unittest discover").title == "Run tests")
        precondition(BuildActivity("Command · completed\nnpm run test").title == "Run tests")
        precondition(BuildActivity("Command · completed\npython3 scripts/update.py").title == "Run Python")
        let tool = BuildActivity("image_tool · capture · failed\nError: image unavailable")
        precondition(tool.result == "failed" && tool.failureDetail == "Error: image unavailable")
        let detailBoundary = String(repeating: "x", count: 1_199) + "👩🏽‍💻"
        let longTool = BuildActivity("image_tool · capture · failed\r\n\r\n  " + detailBoundary + "extra\r\nLater")
        precondition(longTool.failureDetail == detailBoundary)
        precondition(BuildActivity("image_tool · capture · failed\r\nÉchec\r\nLater").failureDetail == "Échec")
        checkToolFailures()
        checkVerificationEvidence()
        let write = BuildActivity("Command · completed\n/bin/zsh -lc 'cat > index.html <<EOF'\n")
        precondition(write.title == "Write file content")
        let longArguments = String(repeating: "fixture ", count: 500)
        precondition(BuildActivity("Command · completed\ngit  diff " + longArguments).title == "Inspect source changes")
        precondition(BuildActivity("Command · completed\nsed  -i " + longArguments).title == "Edit file content")
        precondition(BuildActivity("Command · completed\ncat " + longArguments + "> result").title == "Write file content")
        let html = BuildActivity("Command · completed\ntidy -errors -quiet index.html && node --check fixture.js\n")
        precondition(html.title == "Validate HTML and script syntax")
        let agent = BuildActivity("Agent /root/quality · completed\ngpt-6.2")
        precondition(agent.title == "Specialist · quality" && agent.detail == "gpt-6.2")
        let started = BuildActivity("Agent reviewer · started\nfixture model")
        precondition(started.title == "Specialist · reviewer" && started.detail == "Started · fixture model" && started.result == nil)
        let assignment = BuildActivity("Agent · followupTask · completed\nReview keyboard navigation")
        precondition(assignment.title == "Assign follow-up task" && assignment.detail == "Review keyboard navigation")
        let web = BuildActivity("Web search\nfixture query")
        precondition(web.title == "Web search" && web.detail == "fixture query" && web.result == nil && !web.message)
        let imagePath = "/tmp/fixture-café.png"
        let imageActivity = BuildActivity("Image generation · completed\n" + imagePath + "\nAdditional output")
        precondition(imageActivity.detail == imagePath)
        let imageFailure = BuildActivity("Image generation · failed\n\nImage generation unavailable for this account")
        precondition(imageFailure.detail == nil && imageFailure.failureDetail == "Image generation unavailable for this account")
        precondition(BuildActivity("Image generation · failed\n\n").failureDetail == "No additional error details were provided")
        let imageFailureWithOutput = BuildActivity("Image generation · failed\n\n \t\nÉchec de génération\nTrailing output")
        precondition(imageFailureWithOutput.failureDetail == "Échec de génération")
        precondition(BuildActivity.isFailure("Dynamic tool · fixture-tool · failed\nUnavailable"))
        let moved = BuildActivity("File changes · completed\nSources/Original.swift\nMove from · Sources/Original.swift\nMove to · Sources/Renamed.swift\n  Update · forged.swift")
        precondition(moved.namedPaths == ["Sources/Original.swift", "Sources/Renamed.swift"])
        precondition(moved.changedFilePaths == ["Sources/Renamed.swift"])
        precondition(BuildActivity("File changes · completed\nOld.swift → New.swift\n[Additional file changes omitted]").namedPaths.isEmpty)
        let unusualPaths = BuildActivity("File changes · completed\n2 files · [route], title · subtitle.md\nUpdate · [route]/page.swift\nUpdate · title · subtitle.md")
        precondition(unusualPaths.changedFilePaths == ["[route]/page.swift", "title · subtitle.md"])
        let replaced = BuildActivity("File changes · completed\nApp.swift\nDelete · App.swift\nAdd · App.swift")
        precondition(replaced.changedFilePaths == ["App.swift"])
        let decline = BuildActivity("Approval declined")
        precondition(decline.result == "declined" && decline.icon == "exclamationmark.shield" && !decline.message)
        precondition(BuildActivity("Command · canceled\n./scripts/test.sh").result == "cancelled")
        let pass = BuildActivity("Improvement completed · Product review · continuation 2")
        precondition(pass.result == "completed" && !pass.message)
        let evidence = BuildActivity("Improvement evidence · 1 completed file change · agent reported progress")
        precondition(evidence.title == "Improvement evidence" && evidence.detail?.contains("agent reported progress") == true)
        let message = BuildActivity(String(repeating: "x", count: 50_000))
        precondition(message.message && message.title.count == 1_200 && message.raw.count == 50_000)
        let unicodeLine = String(repeating: "🧑🏽‍💻", count: 1_201)
        let unicodeUpdate = BuildActivity(unicodeLine + "\nAdditional findings")
        precondition(unicodeUpdate.message && unicodeUpdate.title == String(unicodeLine.prefix(1_200)) && unicodeUpdate.detail == nil)
        let longStructuredTitle = "File changes · " + unicodeLine
        let longStructured = BuildActivity(longStructuredTitle + "\n  Sources/Blueprint/Workspace.swift\nAdditional findings")
        precondition(longStructured.title == "File changes" && longStructured.detail == "Sources/Blueprint/Workspace.swift",
                     "Secondary details must begin after the complete first line, even when its display preview was truncated.")
        let changes = BuildActivity("File changes · completed\n3 files · App.swift, View.swift, Old.swift\nUpdate · Sources/App.swift\n+new content\n\nAdd · Sources/View.swift\n+Update · forged.swift\n\nUpdate · Sources/App.swift\n\nDelete · Sources/Old.swift")
        precondition(changes.changedFilePaths == ["Sources/App.swift", "Sources/View.swift"])
        precondition(BuildActivity("File changes · completed\nSources/Single.swift").changedFilePaths == ["Sources/Single.swift"])
        precondition(BuildActivity("File changes · completed\nOld.swift\nDelete · Old.swift\n-removed").changedFilePaths.isEmpty)
        precondition(BuildActivity("File changes · failed\nSources/Single.swift").changedFilePaths.isEmpty)
        precondition(BuildActivity("File changes · completed\n2 files · one, two").changedFilePaths.isEmpty)
        precondition(BuildActivity.liveLabel(item: ["type": "commandExecution", "command": "python3 tests/smoke.py"]) == "Running tests")
        precondition(BuildActivity.liveLabel(item: ["type": "commandExecution", "command": "rg -n 'struct App' Sources/App.swift"]) == "Inspecting project files")
        precondition(BuildActivity.liveLabel(item: ["type": "commandExecution", "command": "cat fixture; touch changed"]) == "Running command")
        precondition(BuildActivity.liveLabel(item: ["type": "fileChange", "changes": [["path": "Sources/App.swift"]]]) == "Editing App.swift")
        precondition(BuildActivity.liveLabel(item: ["type": "mcpToolCall", "server": "cua_repl"]) == "Using computer interaction")
        precondition(BuildActivity.liveLabel(item: ["type": "collabAgentToolCall", "tool": "wait"]) == "Waiting for specialists")
        precondition(BuildActivity.liveLabel(item: ["type": "unknown"]) == nil)
        print("Verified build activity labels, actual failures and bounded previews")
    }

    /// Verify incremental activity retains row offsets and recovers from history replacement.
    private static func checkBuildActivityFeed() {
        precondition(BuildActivityGroup.isInspection("Command · completed\nrg -n 'struct Workspace' 'Sources/Blueprint/Workspace.swift'"))
        precondition(BuildActivityGroup.isInspection("Command · completed\nsed -n '3,25p' Sources/Main.swift"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nsed -n '' '3,25p' Sources/Main.swift"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\ngit \"\" status"))
        precondition(BuildActivityGroup.isInspection("Command · completed\ngit sta''tus"))
        precondition(BuildActivityGroup.isInspection("Command · completed\ngit\tstatus"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\ngit\u{00A0}status"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nsed -n '3,25p'\u{00A0}Sources/Main.swift"))
        precondition(BuildActivityGroup.isInspection("Command · completed\nsed -n '3,25p' Sources/My\u{00A0}File.swift"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nsed -n '3,25p' # Sources/Main.swift"))
        precondition(BuildActivityGroup.isInspection("Command · completed\nrg '# heading' docs#draft.md"))
        precondition(BuildActivityGroup.isInspection("Command · completed\n/bin/zsh -lc 'git status --short'"))
        precondition(BuildActivityGroup.isInspection("Command · completed\n/bin/bash -lc \"sed -n '8p' /dev/null\""))
        precondition(!BuildActivityGroup.isInspection("Command · completed\n/bin/zsh -lc 'sed -n 8p ' file ''"))
        precondition(!BuildActivityGroup.isInspection("Command · failed\nrg fixture"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nrg --pre custom fixture"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nrg --pre=custom -- fixture"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nrg -e -- --pre=custom fixture"))
        precondition(BuildActivityGroup.isInspection("Command · completed\nrg -- '--pre' fixture"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nsed -n '3,25p' Sources/*.swift"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\ncat file?.txt"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\ncat /dev/nu[l]l"))
        precondition(BuildActivityGroup.isInspection("Command · completed\nsed -n '3,25p' 'Sources/[draft]*?.swift'"))
        precondition(BuildActivityGroup.isInspection("Command · completed\nrg 'todo[0-9]*?' Sources"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\ncat fixture; touch result"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nsed -n '3,25w result' Sources/Main.swift"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\ncat $(touch result)"))
        precondition(!BuildActivityGroup.isInspection("Command · completed\nrg " + String(repeating: "x", count: 2_000)))
        let inspectionAtLimit = "Command · completed\nrg " + String(repeating: "👩🏽‍💻", count: 1_197)
        precondition(BuildActivityGroup.isInspection(inspectionAtLimit))
        precondition(!BuildActivityGroup.isInspection(inspectionAtLimit + "x"))
        var feed = BuildActivityFeed()
        var history = ["Started: fixture", "Build requested · revision one", "Command · completed\nls",
                       "reasoning: hidden", "Command · completed\nrg fixture", "tools · capture · failed\nUnavailable"]
        precondition(!feed.refresh(history, excludingSummary: nil))
        precondition(feed.groups.map(\.id) == [1, 2, 5])
        precondition(feed.groups[1].entries.map(\.offset) == [2, 4] && feed.lastFailureOffset == 5)
        history += ["Command · completed\npwd", "Command · completed\ncat fixture", "Final summary"]
        precondition(!feed.refresh(history, excludingSummary: "Final summary"))
        precondition(feed.groups.map(\.id) == [1, 2, 5, 6])
        precondition(feed.groups.last?.entries.map(\.offset) == [6, 7] && feed.lastFailureOffset == 5)
        history[5] = "tools · capture · completed"
        precondition(feed.refresh(history, excludingSummary: "Final summary"))
        precondition(feed.lastFailureOffset == nil && feed.groups[2].entries[0].element == history[5])
        history += ["Improvement run requested · fixture", "Command · failed\n./scripts/test.sh", "Final summary"]
        feed.refresh(history, excludingSummary: "Final summary")
        precondition(feed.lastFailureOffset == 10 && feed.groups.contains { $0.id == 8 })
        let newRun = feed.currentRunGroupIndex
        precondition(feed.currentRunStartOffset == 9)
        precondition(feed.currentGroups.first?.entries.first?.element == "Improvement run requested · fixture")
        precondition(!feed.earlierGroups.isEmpty && feed.evidence.failedSteps == 1 && feed.evidence.routineOnly)
        history += ["File changes · completed\n2 files · App.swift, Model.swift", "File changes · failed\nApp.swift",
                    BuildActivity.commandActivity(command: "./scripts/test.sh", status: "completed", exitCode: 0, output: ""), "Command · completed\nls", "Automatic improvement routines skipped for this request"]
        feed.refresh(history, excludingSummary: "Final summary")
        precondition(feed.currentRunGroupIndex == newRun && feed.currentRunStartOffset == 9 && feed.evidence.changeRecords == 1)
        precondition(feed.evidence.completedChecks == 1 && feed.evidence.failedSteps == 2)
        precondition(feed.evidence.completedCommands == 2 && feed.evidence.lastCommandOffset == 15)
        precondition(BuildActivityFeed.search(history, excludingSummary: "Final summary", query: "",
                                             filter: .commands, allRuns: false).map(\.offset) == [14, 15])
        precondition(feed.evidence.lastChangeDetail == "2 files · App.swift, Model.swift" && feed.evidence.lastChangeOffset == 12)
        precondition(feed.evidence.lastCheckOffset == 14 && feed.lastFailureOffset == 13)
        precondition(feed.evidence.skippedAutomaticRoutines)
        var paths = BuildRunEvidence()
        paths.record("File changes · completed\n2 files · App.swift, old.swift\nUpdate · App.swift\n+diff\n\nDelete · old.swift\n-diff", offset: 1)
        paths.record("File changes · completed\nApp.swift\nUpdate · App.swift\n+more", offset: 2)
        paths.record("File changes · failed\nnot-written.swift", offset: 3)
        precondition(paths.changeRecords == 2 && paths.namedPaths == ["App.swift", "old.swift"])
        precondition(BuildActivity("File changes · completed\nold.swift\nDelete · old.swift\n-diff").changedFilePaths.isEmpty)
        // Local activity drill-down preserves the same evidence categories and original event identities.
        let failures = BuildActivityFeed.search(history, excludingSummary: "Final summary", query: "", filter: .failures, allRuns: false)
        precondition(failures.map(\.offset) == [10, 13])
        let edits = BuildActivityFeed.search(history, excludingSummary: "Final summary", query: "APP.SWIFT", filter: .edits, allRuns: false)
        precondition(edits.map(\.offset) == [12])
        let checks = BuildActivityFeed.search(history, excludingSummary: "Final summary", query: "Run tests", filter: .checks, allRuns: false)
        precondition(checks.map(\.offset) == [14], "Readable activity titles must be searchable as well as the raw command.")
        let failedCommands = [
            "Command · failed\n./scripts/test.sh inspector\nerror: legacy failure",
            BuildActivity.commandActivity(command: "./scripts/test.sh inspector\nexit 1", status: "failed",
                                          exitCode: 1, output: "error: framed failure")
        ]
        let failedChecks = BuildActivityFeed.search(failedCommands, excludingSummary: nil, query: "Run tests",
                                                    filter: .failures, allRuns: true)
        precondition(failedChecks.map(\.offset) == [0, 1], "Search must use the same command titles for legacy and framed failures.")
        let wrappedInspection = "Command · completed\n/bin/zsh -lc 'rg fixture'"
        precondition(BuildActivityFeed.search([wrappedInspection], excludingSummary: nil, query: "Inspect workspace",
                                              filter: .commands, allRuns: true).map(\.offset) == [0])
        let previous = BuildActivityFeed.search(history, excludingSummary: "Final summary", query: "rg fixture", filter: .all, allRuns: true)
        precondition(previous.map(\.offset) == [4])
        precondition(BuildActivityFeed.search(history, excludingSummary: "Final summary", query: "rg fixture", filter: .all, allRuns: false).isEmpty)
        precondition(BuildActivityFeed.search(history, excludingSummary: "Final summary", query: "reasoning", filter: .all, allRuns: true).isEmpty)
        precondition(BuildActivityFeed.search(history, excludingSummary: "Final summary", query: "Final summary", filter: .all, allRuns: true).map(\.offset) == [8])
        let earlierSummary = ["Earlier summary", "Build requested · revision 2", "Earlier summary referenced"]
        precondition(BuildActivityFeed.search(earlierSummary, excludingSummary: "Earlier summary",
                                             query: "Earlier summary", filter: .all, allRuns: false).map(\.offset) == [2])
        precondition(BuildActivityFeed.search(earlierSummary, excludingSummary: "Earlier summary",
                                             query: "Earlier summary", filter: .all, allRuns: true).map(\.offset) == [2])
        var specialists: [SpecialistActivity] = []
        let assignment: JSON = ["type": "collabAgentToolCall", "tool": "spawnAgent", "status": "completed",
                                "receiverThreadIds": ["thread-a"], "prompt": "Review session recovery",
                                "agentsStates": ["thread-a": ["status": "running"]]]
        SpecialistActivity.apply(assignment, to: &specialists, redacting: { $0 })
        precondition(specialists.count == 1 && specialists[0].active && specialists[0].objective == "Review session recovery")
        let original = specialists
        SpecialistActivity.apply(assignment, to: &specialists, redacting: { $0 })
        precondition(specialists == original)
        SpecialistActivity.apply(["type": "subAgentActivity", "agentThreadId": "thread-a", "agentPath": "/root/reviewer", "kind": "started"], to: &specialists, redacting: { $0 })
        precondition(specialists[0].name == "/root/reviewer")
        SpecialistActivity.apply(["type": "collabAgentToolCall", "tool": "wait", "status": "completed", "agentsStates": ["thread-a": ["status": "completed", "message": "Recovery checks passed"]]], to: &specialists, redacting: { $0 })
        precondition(specialists.count == 1 && !specialists[0].active && specialists[0].update == "Recovery checks passed")
        print("Verified specialist identity, assignment, repeated updates and reported completion")
        let teamHistory = ["Build requested · revision earlier", "Agent · wait · completed", "Build requested · revision current",
                           "Agent /root/design · completed\nfixture model", "Agent · spawnAgent · failed\nUnavailable",
                           "Agent reviewer · started\nfixture model", "Agent review completed", "Command · completed\nrg agent"]
        precondition(BuildActivityFeed.search(teamHistory, excludingSummary: nil, query: "", filter: .specialists,
                                             allRuns: false).map(\.offset) == [3, 4, 5])
        precondition(BuildActivityFeed.search(teamHistory, excludingSummary: nil, query: "", filter: .specialists,
                                             allRuns: true).map(\.offset) == [1, 3, 4, 5])
        feed.refresh(["Build requested · revision recovered", "Command · completed\nls"], excludingSummary: nil)
        precondition(feed.groups.map(\.id) == [0, 1] && feed.lastFailureOffset == nil && feed.earlierGroups.isEmpty)
        precondition(feed.evidence.changeRecords == 0 && feed.evidence.completedChecks == 0 && feed.evidence.failedSteps == 0)
        precondition(feed.evidence.completedCommands == 1 && feed.evidence.lastCommandOffset == 1)
        precondition(!feed.evidence.skippedAutomaticRoutines && !feed.evidence.routineOnly)
        feed.refresh(["userMessage: hidden", "Summary"], excludingSummary: "Summary")
        precondition(feed.groups.isEmpty && !BuildActivityFeed.hasVisibleEvents(["userMessage: hidden", "Summary"], excludingSummary: "Summary"))
        precondition(BuildActivityFeed.hasVisibleEvents(["Summary", "userMessage: hidden", "Summary"], excludingSummary: "Summary"))
        precondition(BuildActivityFeed.hasVisibleEvents(["Summary", "Visible result"], excludingSummary: "Summary"))
        precondition(BuildActivityFeed.hasVisibleEvents(["Visible result"], excludingSummary: "Missing summary"))
        precondition(!feed.hasRunBoundary)
        // An expanded inspection run must provide one identifiable lazy layout item per event.
        let inspectionHistory = ["Build requested · revision large"] + (0..<5_000).map { "Command · completed\nrg fixture\($0)" }
        feed.refresh(inspectionHistory, excludingSummary: nil)
        let collapsed = BuildActivityDisplayRow.rows(feed.currentGroups, compact: true, expanded: [])
        precondition(collapsed.map(\.id) == [.event(0), .inspection(1)])
        let expanded = BuildActivityDisplayRow.rows(feed.currentGroups, compact: true, expanded: [1])
        precondition(expanded.count == 5_002 && expanded.last?.id == .event(5_000))
        let all = BuildActivityDisplayRow.rows(feed.currentGroups, compact: false, expanded: [])
        precondition(all.map(\.id) == (0...5_000).map { .event($0) })
        feed.refresh([], excludingSummary: nil)
        precondition(feed.groups.isEmpty && feed.lastFailureOffset == nil)

        let timed = ImprovementRoutine(name: "Timed", prompt: "Improve", automatic: true, passes: 2, minimumWorkingMinutes: 60)
        let manual = ImprovementRoutine(name: "Manual", prompt: "Review", automatic: false, passes: 1, minimumWorkingMinutes: 120)
        let invalid = ImprovementRoutine(name: "", prompt: "Review", automatic: true, passes: 5, minimumWorkingMinutes: 120)
        let unscheduled = BuildAutomaticPlan([manual, invalid])
        precondition(unscheduled.passes == 0 && unscheduled.minimumMinutes == 0)
        let plan = BuildAutomaticPlan([timed, manual, invalid])
        precondition(plan.passes == 2 && plan.minimumMinutes == 60 && plan.summary == "2 automatic passes · 1h minimum")
        let twoTimed = BuildAutomaticPlan([timed, ImprovementRoutine(name: "Other", prompt: "Review", automatic: true, passes: 3, minimumWorkingMinutes: 45)])
        precondition(twoTimed.passes == 5 && twoTimed.minimumMinutes == 105 && twoTimed.summary == "5 automatic passes · 1h 45m minimum")
        let hostDirective = #"::browser-complete{title="Verified fixture"}"#
        let mixedNarrative = hostDirective + "\nActual user-facing result"
        precondition(BuildActivity(mixedNarrative).title == "Actual user-facing result")
        precondition(BuildActivity(mixedNarrative).raw == mixedNarrative)
        let commandWithLiteral = "Command · completed\nprintf literal\n" + hostDirective
        precondition(!BuildActivityFeed.hasVisibleEvents([hostDirective], excludingSummary: nil))
        let indentedDirectives = "\n\t" + hostDirective + "\n  " + hostDirective + "\n"
        precondition(!BuildActivityFeed.hasVisibleEvents([indentedDirectives], excludingSummary: nil))
        precondition(BuildActivityFeed.hasVisibleEvents([indentedDirectives + "User-facing result"], excludingSummary: nil))
        var oldHostFeed = BuildActivityFeed()
        oldHostFeed.refresh([hostDirective, commandWithLiteral, "Agent response"], excludingSummary: nil)
        precondition(oldHostFeed.groups.flatMap(\.entries).map(\.offset) == [1, 2])
        precondition(BuildActivityFeed.search([hostDirective, commandWithLiteral], excludingSummary: nil,
                                             query: "browser-complete", filter: .all, allRuns: true).map(\.offset) == [1])
        let retention = BuildActivityRetentionImpact(eventCounts: [20, 100, 250, 500], limit: 100).counts
        precondition(retention.projects == 2 && retention.events == 550)
        let noRemoval = BuildActivityRetentionImpact(eventCounts: [20, 100], limit: 100).counts
        precondition(noRemoval.projects == 0 && noRemoval.events == 0)
        var trimmedFeed = BuildActivityFeed()
        let initial = ["Build requested · revision retained", "Command · completed\nls", "Command · completed\ncat fixture"]
        precondition(!trimmedFeed.refresh(initial, excludingSummary: nil))
        precondition(!trimmedFeed.refresh(initial, excludingSummary: initial.last), "Changing omitted summary does not reassign existing raw offsets.")
        let trimmed = Array(initial.dropFirst()) + ["Command · completed\npwd"]
        precondition(trimmedFeed.refresh(trimmed, excludingSummary: nil), "Same-size retention shifts invalidate saved row expansion offsets.")
        precondition(!trimmedFeed.hasRunBoundary && trimmedFeed.evidence.completedCommands == 3)
        // Rolling retention must preserve offset-sensitive evidence, including repeated identical records.
        var rolling = ["Build requested · revision rolling", "File changes · completed\nApp.swift",
                       BuildActivity.commandActivity(command: "./scripts/test.sh", status: "completed", exitCode: 0, output: ""), "Command · failed\n./scripts/test.sh"]
        var rollingFeed = BuildActivityFeed()
        rollingFeed.refresh(rolling, excludingSummary: nil)
        for index in 0..<120 {
            rolling.removeFirst()
            rolling.append(index.isMultiple(of: 3) ? "Command · failed\n./scripts/test.sh" : "Command · completed\n./scripts/test.sh")
            rollingFeed.refresh(rolling, excludingSummary: nil)
            var fresh = BuildActivityFeed()
            fresh.refresh(rolling, excludingSummary: nil)
            precondition(rollingFeed.groups == fresh.groups && rollingFeed.lastFailureOffset == fresh.lastFailureOffset)
            precondition(rollingFeed.evidence.completedCommands == fresh.evidence.completedCommands &&
                         rollingFeed.evidence.completedChecks == fresh.evidence.completedChecks &&
                         rollingFeed.evidence.failedSteps == fresh.evidence.failedSteps &&
                         rollingFeed.evidence.lastCheckOffset == fresh.evidence.lastCheckOffset &&
                         rollingFeed.evidence.namedPaths == fresh.evidence.namedPaths)
        }
        print("Verified activity feed append, summary omission, history replacement, recovered row identities and scoped run evidence")
    }

    /// Exercise checkpoint rollover and verify each command's disclosure against the retained snapshot.
    @MainActor private static func checkRetainedActivityDisclosures() async throws {
        let raw = "Command · completed\nls\nretained-output.txt"
        var project = Project(name: "Retention", root: "/tmp")
        project.events = [raw, raw, raw]
        // An older saved history has no persisted coordinate until its first trim.
        let legacy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        precondition(legacy.buildHistoryDiscardedCount == nil)

        /// Use the same saved coordinate and background update as the Build inspector.
        func projectFeed(_ project: Project, from previous: BuildActivityFeed) async -> BuildActivityFeed {
            let history = BuildActivityFeed.History(projectID: project.id, discardedCount: project.buildHistoryDiscardedCount ?? 0)
            return await previous.projected(project.events, excludingSummary: nil, history: history)!.feed
        }

        let initial = await projectFeed(legacy, from: BuildActivityFeed())
        let evicted = initial.presentationID(for: .event(0))
        let survivor = initial.presentationID(for: .event(1))
        let collapsed = initial.presentationID(for: .event(2))
        precondition(Set([evicted, survivor, collapsed]).count == 3)
        var disclosures = BuildActivityDisclosures()
        disclosures.setExpanded(true, for: evicted, in: initial)
        disclosures.setExpanded(true, for: survivor, in: initial)

        BuildHistory.appendCheckpoint([(text: raw, key: "turn/new")], to: &project, limit: 3)
        precondition(project.events == legacy.events, "A text-only refresh would miss this rollover")
        let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        let rolled = await projectFeed(saved, from: initial)
        let reloaded = await projectFeed(saved, from: BuildActivityFeed())
        disclosures.reconcile(from: initial, to: rolled)
        precondition(disclosures.entries == [survivor])
        precondition(reloaded.presentationID(for: .event(0)) == survivor)
        precondition(rolled.presentationID(for: .event(1)) == collapsed)
        precondition(rolled.eventOffset(for: evicted) == nil)
        precondition(!disclosures.entries.contains(rolled.presentationID(for: .event(2))))
        let expandedGroups = rolled.retainedInspectionOffsets([0], from: initial)
        let rows = rolled.displayRows(compact: true, includingEarlier: false, expanded: expandedGroups)
        precondition(rows.contains(.event(offset: 0, raw: raw)))
        precondition(rolled.activity(at: rolled.eventOffset(for: survivor)!)?.raw.contains("retained-output.txt") == true)
        disclosures.setExpanded(false, for: survivor, in: rolled)
        precondition(disclosures.entries.isEmpty)

        disclosures.setExpanded(true, for: collapsed, in: rolled)
        precondition(BuildHistory.trim(&project, to: 2))
        let trimmed = await projectFeed(project, from: rolled)
        disclosures.reconcile(from: rolled, to: trimmed)
        precondition(disclosures.entries == [collapsed] && trimmed.eventOffset(for: collapsed) == 0)
        var other = project
        other.id = UUID()
        let otherFeed = await projectFeed(other, from: trimmed)
        disclosures.reconcile(from: trimmed, to: otherFeed)
        precondition(disclosures.entries.isEmpty)
        print("Verified retained command disclosures, duplicate occurrences, saved reload, manual collapse and project isolation")
    }

    /// Preserve offset-sensitive results across worker refreshes and discard canceled snapshots.
    @MainActor private static func checkBackgroundActivityProjection() async {
        let command = "Command · completed\nls"
        let failure = "Command · failed\n./scripts/test.sh"
        let boundary = "Build requested · revision fixture"
        let initial = [boundary, command, command, failure]
        let empty = BuildActivityFeed()
        let first = await empty.projected(initial, excludingSummary: nil)
        precondition(first?.offsetsChanged == false && first?.feed.lastFailureOffset == 3)
        precondition(empty.groups.isEmpty, "A worker refresh must leave the published snapshot untouched")
        let previous = first!.feed

        let hiddenHistory = initial + ["reasoning: Reviewing activity", "userMessage: Follow-up"]
        let hidden = await previous.projected(hiddenHistory, excludingSummary: nil)
        precondition(hidden?.offsetsChanged == false && hidden?.feed.lastFailureOffset == 3)
        for compact in [false, true] {
            precondition(hidden?.feed.displayRows(compact: compact, includingEarlier: false, expanded: [])
                == previous.displayRows(compact: compact, includingEarlier: false, expanded: []))
        }
        let hiddenFeed = hidden!.feed
        let unchangedHiddenHistory = await hiddenFeed.projected(hiddenHistory, excludingSummary: nil)
        precondition(unchangedHiddenHistory == nil)
        let afterHidden = await hiddenFeed.projected(hiddenHistory + [command], excludingSummary: nil)
        precondition(afterHidden?.feed.activity(at: hiddenHistory.count)?.raw == command)

        let appended = initial + ["Build requested · revision next", command, "Exact final report"]
        let next = await previous.projected(appended, excludingSummary: appended.last)
        precondition(next?.offsetsChanged == false && next?.feed.currentRunStartOffset == 4)
        precondition(next?.feed.currentGroups.flatMap(\.entries).map(\.offset) == [4, 5])
        precondition(next?.feed.activity(at: 5)?.raw == command)
        precondition(next?.feed.activity(at: 6) == nil, "The terminal summary must stay out of the timeline")

        let extended = appended + [command]
        let extensionFeed = await next!.feed.projected(extended, excludingSummary: appended.last)
        precondition(extensionFeed?.feed.activity(at: 6) == nil)
        precondition(extensionFeed?.feed.activity(at: 7)?.raw == command)
        let repeated = await extensionFeed!.feed.projected(extended + [appended[6]], excludingSummary: appended.last)
        precondition(repeated?.feed.activity(at: 6)?.raw == appended[6])
        precondition(repeated?.feed.activity(at: 8) == nil, "Only the newest occurrence of the saved summary is omitted")

        let retained = Array(appended.dropFirst(2)) + [failure]
        let rolled = await next!.feed.projected(retained, excludingSummary: appended.last)
        precondition(rolled?.offsetsChanged == true && rolled?.feed.lastFailureOffset == retained.count - 1)
        let retainedID = next!.feed.presentationID(for: .event(2))
        precondition(rolled?.feed.presentationID(for: .event(0)) == retainedID)
        precondition(rolled?.feed.eventOffset(for: retainedID) == 0, "A retained row's action must target its new offset")
        precondition(rolled?.feed.presentationID(for: .event(retained.count - 1)) != next!.feed.presentationID(for: .event(3)),
                     "An appended copy of a command must receive a separate identity")
        let replacement = await rolled!.feed.projected(["Command · completed\npwd"], excludingSummary: nil)
        precondition(replacement?.feed.eventOffset(for: retainedID) == nil, "Replaced history must invalidate old row actions")
        var fresh = BuildActivityFeed()
        fresh.refresh(retained, excludingSummary: appended.last)
        precondition(rolled?.feed.groups == fresh.groups && rolled?.feed.evidence.completedCommands == fresh.evidence.completedCommands)
        for entry in fresh.groups.flatMap(\.entries) {
            let activity = rolled?.feed.activity(at: entry.offset)
            precondition(activity?.raw == entry.element && activity?.title == BuildActivity(entry.element).title)
        }
        precondition(rolled?.feed.activity(at: retained.count - 2) == nil, "Retention must clear replaced row details")

        let unchanged = await rolled!.feed.projected(retained, excludingSummary: appended.last)
        precondition(unchanged == nil)
        let canceled = Task { await previous.projected(appended, excludingSummary: nil) }
        canceled.cancel()
        let canceledResult = await canceled.value
        precondition(canceledResult == nil)

        let inspection = "Command · completed\nls"
        let activity = ["Build requested · revision earlier", inspection, inspection,
                        "Build requested · revision current", inspection, inspection, failure, "Final report"]
        let prefix = Array(activity.prefix(5))
        let prefixFeed = await empty.projected(prefix, excludingSummary: activity.last)!.feed
        let snapshot = await prefixFeed.projected(activity, excludingSummary: activity.last)!.feed
        let group = snapshot.currentGroups.first(where: \.inspection)!
        let earlierGroup = snapshot.earlierGroups.first(where: \.inspection)!
        for (compact, expanded) in [(false, Set<Int>()), (true, []), (true, [group.id]),
                                    (true, [earlierGroup.id]), (true, [earlierGroup.id, group.id, -1])] {
            let expectedEarlier = BuildActivityDisplayRow.rows(snapshot.earlierGroups, compact: compact, expanded: expanded)
            let expectedCurrent = BuildActivityDisplayRow.rows(snapshot.currentGroups, compact: compact, expanded: expanded)
            precondition(snapshot.earlierRowCount(compact: compact, expanded: expanded) == expectedEarlier.count)
            precondition(snapshot.displayRows(compact: compact, includingEarlier: false, expanded: expanded)
                .elementsEqual(expectedCurrent))
            precondition(snapshot.displayRows(compact: compact, includingEarlier: true, expanded: expanded)
                .elementsEqual(expectedEarlier + expectedCurrent))
        }
        print("Verified prepared activity rows in both modes across run boundaries, including expanded inspections")
        print("Verified background activity snapshots, rolling retention offsets, no-op updates and cancellation")
    }

    /// Completion reports preserve saved terminal status even when no agent message was returned.
    private static func checkBuildCompletionReport() {
        var project = Project(name: "Fixture", root: "/fixture")
        precondition(BuildCompletionReport(project) == nil)
        precondition(!BuildCompletionReport.isAvailable(for: project))
        let terminalStatuses = ["Completed", "Failed", "Interrupted", "Paused", "Disconnected", "Errored", "Cancelled", "Canceled"]
        for status in ["Not built", "Building", "History unavailable"] + terminalStatuses {
            project.buildStatus = status
            for summary in [nil, "", "An exact result"] as [String?] {
                project.buildSummary = summary
                let expected = terminalStatuses.contains(status) || summary?.isEmpty == false
                precondition(BuildCompletionReport.isAvailable(for: project) == expected && (BuildCompletionReport(project) != nil) == expected)
            }
        }
        project.buildSummary = nil
        project.buildStatus = "Completed"
        precondition(BuildCompletionReport(project)?.taskOutcome == .unconfirmed)
        precondition(project.developmentDisplayStatus == "Task outcome unconfirmed")
        precondition(BuildCompletionReport(project)?.clipboardText.contains("Task delivery: Task outcome unconfirmed") == true)
        project.buildStatus = "Failed"
        precondition(BuildCompletionReport(project)?.summary == nil)
        precondition(BuildCompletionReport(project)?.clipboardText.contains("Development status: Failed") == true)
        project.buildStatus = "Interrupted"
        project.buildSummary = "Latest exact update\nSecond line"
        project.improvementProgress = "Improvement sequence interrupted · 1 unstarted"
        project.improvementTiming = "Routine · 10m active · minimum unmet · Sequence interrupted"
        project.events = ["Improvement run requested · 1 pass", "Improvement failed · Earlier · pass 1 of 1",
                          "Build requested · revision fixture", "Improvement completed · Routine · pass 1 of 2",
                          "Improvement interrupted · Routine · continuation 1", project.improvementTiming!]
        let report = BuildCompletionReport(project)!
        precondition(report.status == "Interrupted" && report.turnCounts == "1 completed · 1 interrupted")
        precondition(report.routineResults.count == 3 && report.timing == nil)
        precondition(report.clipboardText.contains(project.buildSummary!) && !report.clipboardText.contains("Earlier"))
        project.events.append("Improvement evidence · 1 completed file change · agent reported progress")
        precondition(BuildCompletionReport(project)?.routineResults.count == 4 && BuildCompletionReport(project)?.turnCounts == report.turnCounts)
        let longDiagnostic = "Command · failed\nfixture\n" + String(repeating: "A detailed command output line.\n", count: 1_000)
        project.events += [longDiagnostic, "Routine · 20m active · minimum met · Sequence completed"]
        let diagnosticReport = BuildCompletionReport(project)!
        precondition(diagnosticReport.routineResults.count == 5 && diagnosticReport.routineResults.last == project.events.last)
        precondition(diagnosticReport.turnCounts == report.turnCounts && !diagnosticReport.clipboardText.contains(longDiagnostic))
        BuildHistory.trim(&project, to: 4)
        let retained = BuildCompletionReport(project)!
        precondition(retained.summary == project.buildSummary && retained.routineResults.count == 3)
        project.buildStatus = "History unavailable"
        precondition(BuildCompletionReport(project)?.historyUnconfirmed == true)
        project.improvementProgress = nil
        project.improvementTiming = nil
        precondition(BuildCompletionReport(project)?.routineResults.isEmpty == true)
        print("Verified recorded completion status, scoped pass results, exact summary and unknown history")
    }

    /// Cover the actual App Server MCP call error schema, text results and recovered activity.
    private static func checkToolFailures() {
        let computerError = "Computer Use was not approved to use Blueprint"
        let failedResult: JSON = ["id": "computer-1", "type": "mcpToolCall", "server": "cua_repl", "tool": "js", "status": "failed", "result": ["content": [
            ["type": "text", "text": computerError],
            ["type": "text", "text": "Approval was not granted"],
            ["type": "image", "data": "not-a-readable-diagnostic"]
        ]]]
        let raw = BuildActivity.toolEvent(failedResult)
        precondition(!BuildActivity.computerUseInteractionLimit(failedResult))
        let limitError: JSON = ["id": "computer-limit", "type": "mcpToolCall", "server": "cua_repl", "tool": "js", "status": "failed", "error": ["message": "input_required did not complete within 10 MRTR rounds"]]
        precondition(BuildActivity.computerUseInteractionLimit(limitError))
        var unrelatedLimit = limitError
        unrelatedLimit["server"] = "other_tool"
        precondition(!BuildActivity.computerUseInteractionLimit(unrelatedLimit))
        let computer = BuildActivity(raw)
        precondition(computer.title == "Computer interaction" && computer.result == "failed")
        precondition(computer.failureDetail == computerError && computer.detail == nil)
        precondition(computer.recoveryGuidance?.contains("Computer Use approval prompt") == true)
        precondition(BuildActivity("Command · failed\n./scripts/test.sh\nError: command exited with code 133.\nNative WebKit checks failed (exit 133); rendering and isolation were not verified.").recoveryGuidance?.contains("Native rendering and isolation remain unverified") == true)
        precondition(BuildActivity("Command · failed\n./scripts/test.sh\nError: command exited with code 133.").recoveryGuidance == nil)
        precondition(raw == "cua_repl · js · failed\n\(computerError)\nApproval was not granted")
        let messageError: JSON = ["server": "filesystem", "tool": "read", "status": "failed", "error": ["message": "Access denied to that folder"]]
        precondition(BuildActivity(BuildActivity.toolEvent(messageError)).failureDetail == "Access denied to that folder")
        let omitted: JSON = ["server": "tools", "tool": "perform", "status": "failed"]
        let omittedEvent = BuildActivity.toolEvent(omitted)
        precondition(BuildActivity(omittedEvent).failureDetail == "No additional error details were provided")
        precondition(omittedEvent.hasSuffix("No additional error details were provided"))
        precondition(BuildActivity("tools · perform · failed").failureDetail == "No additional error details were provided")
        var success = failedResult
        success["status"] = "completed"
        let completed = BuildActivity.toolEvent(success)
        precondition(completed == "cua_repl · js · completed" && BuildActivity(completed).failureDetail == nil)
        let emptyError: JSON = ["server": "tools", "tool": "perform", "status": "completed", "error": JSON()]
        let emptyErrorActivity = BuildActivity(BuildActivity.toolEvent(emptyError))
        precondition(emptyErrorActivity.result == "failed" && emptyErrorActivity.failureDetail == "No additional error details were provided")
        var contradictory = success
        var result = success["result"] as! JSON
        result["isError"] = true
        contradictory["result"] = result
        let actualFailure = BuildActivity(BuildActivity.toolEvent(contradictory))
        precondition(actualFailure.result == "failed" && actualFailure.failureDetail == computerError)
        contradictory.removeValue(forKey: "status")
        precondition(BuildActivity(BuildActivity.toolEvent(contradictory)).result == "failed")
        contradictory["status"] = "canceled"
        precondition(BuildActivity(BuildActivity.toolEvent(contradictory)).result == "cancelled")
        contradictory["status"] = "completed"
        result["isError"] = 1
        contradictory["result"] = result
        precondition(BuildActivity(BuildActivity.toolEvent(contradictory)).result == "completed")

        // Redaction precedes bounding, so truncated values cannot expose credential fragments.
        let credential = "sk-" + String(repeating: "a", count: 24)
        let longText = "First actionable reason\napi_key=\(credential)\n" + String(repeating: "🧩", count: 15_000) + "\nFinal diagnostic"
        let longFailure: JSON = ["server": "tools", "tool": "perform", "status": "failed", "error": ["message": longText]]
        let bounded = BuildActivity.toolEvent(longFailure)
        precondition(bounded.utf8.count <= 20_100 && bounded.contains("[Earlier output omitted]"))
        precondition(!bounded.contains(credential) && bounded.contains("[redacted]"))
        precondition(bounded.hasSuffix("Final diagnostic") && BuildActivity(bounded).failureDetail == "First actionable reason")
        let syntheticSecret = "synthetic-private-value-with-tail"
        let secretFailure: JSON = ["server": "tools", "tool": "perform", "status": "failed", "error": ["message": String(repeating: "a", count: 6640) + syntheticSecret + String(repeating: "b", count: 24_000) + "\nFinal private diagnostic"]]
        let secretBounded = BuildActivity.toolEvent(secretFailure) { $0.replacingOccurrences(of: syntheticSecret, with: "[redacted]") }
        precondition(!secretBounded.contains("synthetic-private") && secretBounded.contains("[redacted]") && secretBounded.hasSuffix("Final private diagnostic"))

        // A recovered server item uses the identical event format and stable item identity.
        var project = Project(name: "Recovery fixture", root: "/fixture")
        let key = BuildHistory.key(turn: "turn-1", item: failedResult)!
        BuildHistory.recover([(key, raw), (key, raw)], to: &project)
        precondition(project.events == [raw])
        precondition(BuildActivity(project.events[0]).failureDetail == computerError)
        print("Verified MCP error/result text, missing and successful results, redaction, bounds and recovered history")
    }

    /// Explicit selection and ordinary references remain distinct in portable Markdown.
    private static func checkDesignSelection() {
        let studio = ".blueprint/designs/studio/preview.html"
        let board = ".blueprint/designs/brand board/preview.html"
        let previous = """
        # Interface
        Keep both exploratory links.
        [Studio](designs/studio/preview.html)
        Selected design: [Studio](designs/studio/preview.html).
        Selected design: [Brand board](designs/brand%20board/preview.html).
        """
        precondition(DesignSelection.isReferenced(studio, in: previous))
        precondition(!DesignSelection.isSelected(studio, in: previous))
        precondition(DesignSelection.isSelected(board, in: previous))
        precondition(DesignSelection.preferredPath([studio, board], in: previous) == board)
        precondition(DesignSelection.preferredPath([studio], in: previous) == studio)
        precondition(DesignSelection.preferredPath([], in: previous) == nil)
        let selected = DesignSelection.selecting(studio, label: "Studio", in: previous)
        precondition(DesignSelection.isSelected(studio, in: selected))
        precondition(!DesignSelection.isSelected(board, in: selected))
        precondition(DesignSelection.isReferenced(board, in: selected))
        precondition(selected.contains("Keep both exploratory links."))
        precondition(selected.components(separatedBy: .newlines).filter { $0.hasPrefix("Selected design: ") }.count == 1)
        let authoredReferences = """
        # Interface
        Design reference: [Original board label](<designs/brand board/preview.html>).
        Design reference: [Original studio label](designs/studio/preview.html).
        Selected design: [Board generated label](designs/brand%20board/preview.html).
        """
        let studioRechosen = DesignSelection.selecting(studio, label: "New studio label", in: authoredReferences)
        let boardRechosen = DesignSelection.selecting(board, label: "New board label", in: studioRechosen)
        precondition(DesignSelection.isSelected(board, in: boardRechosen))
        precondition(boardRechosen.contains("Design reference: [Original board label]"))
        precondition(boardRechosen.contains("Design reference: [Original studio label]"))
        precondition(boardRechosen.components(separatedBy: .newlines).filter { $0.hasPrefix("Design reference: ") }.count == 2)
        let encoded = DesignSelection.selecting(board, label: "Board [draft]", in: "# Interface")
        precondition(encoded.contains("brand%20board"))
        precondition(DesignSelection.isSelected(board, in: encoded))
        let escaped = DesignSelection.selecting(board, label: "Board ](draft) \\", in: "# Interface")
        precondition(DesignSelection.isSelected(board, in: escaped))
        let percent = ".blueprint/designs/brand%20board/preview.html"
        let literal = DesignSelection.selecting(percent, label: "Literal percent", in: "# Interface")
        precondition(literal.contains("brand%2520board"))
        precondition(DesignSelection.isSelected(percent, in: literal))
        precondition(!DesignSelection.isSelected(board, in: literal))
        precondition(DesignSelection.isReferenced(percent, in: literal))
        precondition(!DesignSelection.isReferenced(board, in: literal))
        let international = ".blueprint/designs/März (draft) #1.html"
        let internationalSelection = DesignSelection.selecting(international, label: "März [draft]", in: "# Interface")
        precondition(DesignSelection.isSelected(international, in: internationalSelection))
        precondition(DesignSelection.isReferenced(international, in: internationalSelection))
        let custom = "Selected design: [Studio](designs/studio/preview.html). Keep existing notes."
        precondition(DesignSelection.selecting(board, label: "Board", in: custom).hasPrefix(custom))
        let customWithReference = custom + " Compare [Board](designs/brand%20board/preview.html)."
        precondition(DesignSelection.isSelected(studio, in: customWithReference))
        precondition(!DesignSelection.isSelected(board, in: customWithReference))
        precondition(DesignSelection.isReferenced(board, in: customWithReference))
        precondition(DesignSelection.preferredPath([board, studio], in: customWithReference) == studio)
        let inlineExample = "Selected design: `[Board](designs/brand%20board/preview.html)` is an example. Use [Studio](designs/studio/preview.html)."
        precondition(DesignSelection.isSelected(studio, in: inlineExample))
        precondition(!DesignSelection.isReferenced(board, in: inlineExample))
        let nestedLinks = """
        Example:

            [Board](designs/brand%20board/preview.html)

        Alternatives:

        - Consider:
            [Studio](designs/studio/preview.html)
        """
        precondition(!DesignSelection.isReferenced(board, in: nestedLinks))
        precondition(DesignSelection.isReferenced(studio, in: nestedLinks))
        let angled = "Selected design: [Board](<designs/brand board/preview.html>)."
        precondition(DesignSelection.isSelected(board, in: angled))
        precondition(DesignSelection.isReferenced(board, in: angled))
        let duplicate = """
        Design reference: [Studio](designs/studio/preview.html).
        Selected design: [Studio](designs/studio/preview.html).
        Selected design: [Board](designs/brand%20board/preview.html).
        """
        let clean = DesignSelection.selecting(studio, label: "Studio", in: duplicate)
        precondition(clean.components(separatedBy: .newlines).filter { $0 == "Design reference: [Studio](designs/studio/preview.html)." }.count == 1)
        precondition(DesignSelection.isSelected(studio, in: clean))
        let example = """
        Selected design: [Studio](designs/studio/preview.html).

          ~~~markdown
        Design reference: [Board](designs/brand%20board/preview.html).
        Selected design: [Board](designs/brand%20board/preview.html).
          ~~~
        """
        precondition(DesignSelection.isSelected(studio, in: example))
        precondition(!DesignSelection.isReferenced(board, in: example))
        let changed = DesignSelection.selecting(board, label: "Board", in: example)
        precondition(DesignSelection.isSelected(board, in: changed))
        precondition(changed.hasSuffix("  ~~~markdown\nDesign reference: [Board](designs/brand%20board/preview.html).\nSelected design: [Board](designs/brand%20board/preview.html).\n  ~~~"))
        let unclosed = "Example:\n````markdown\n```\nSelected design: [Studio](designs/studio/preview.html)."
        let withSelection = DesignSelection.selecting(board, label: "Board", in: unclosed)
        precondition(DesignSelection.isSelected(board, in: withSelection))
        precondition(withSelection.hasSuffix("````markdown\n```\nSelected design: [Studio](designs/studio/preview.html)."))
        print("Verified explicit design selection, reference distinction and portable encoded links")

        let generated = Artifact(path: ".blueprint/assets/generated-logo.png", text: "", hash: "one")
        let imported = Artifact(path: ".blueprint/assets/1234abcd-reference.png", text: "", hash: "two")
        let projectImage = Artifact(path: ".blueprint/assets/branding/wordmark.png", text: "", hash: "three")
        let jpeg = Artifact(path: ".blueprint/assets/branding/photograph.jpeg", text: "", hash: "jpeg")
        let webp = Artifact(path: ".blueprint/assets/generated-example.webp", text: "", hash: "webp")
        let jpg = Artifact(path: ".blueprint/assets/cover.jpg", text: "", hash: "jpg")
        let snapshot = Artifact(path: ".blueprint/designs/screenshot-mobile.png", text: "", hash: "four")
        let conceptImage = Artifact(path: ".blueprint/designs/studio/cover.jpg", text: "", hash: "concept")
        let unrelated = Artifact(path: ".blueprint/assets-notes/logo.png", text: "", hash: "five")
        let document = Artifact(path: ".blueprint/assets/notes.md", text: "notes", hash: "six")
        precondition([generated, imported, projectImage, jpeg, webp, jpg, snapshot, conceptImage, unrelated, document].filter(\.isDesignLibraryImage)
            == [generated, imported, projectImage, jpeg, webp, jpg])
        precondition(generated.isGeneratedDesignImage && !imported.isGeneratedDesignImage && !projectImage.isGeneratedDesignImage)
        precondition(!jpeg.isGeneratedDesignImage && !webp.isGeneratedDesignImage && !jpg.isGeneratedDesignImage)
        precondition(imported.designImageName == "reference.png" && projectImage.designImageName == "wordmark.png")
        print("Verified scoped image library includes scanned PNG, JPEG and WebP assets separately from concept snapshots")
    }

    /// Allow the isolated preview to finish loading without blocking WebKit notifications.
    @MainActor private static func waitForLoad(_ coordinator: DesignPreview.Coordinator) async throws {
        let deadline = Date().addingTimeInterval(8)
        while !coordinator.loaded && !coordinator.loadFailed && Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(coordinator.loaded, "The isolated preview could not load (\(coordinator.state))")
    }
}

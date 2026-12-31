import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// A user-selected screenshot kept in memory until explicitly attached to its originating project.
struct ScreenCaptureDraft: Identifiable {
    let id = UUID()
    let projectID: UUID
    let image: CGImage
}

/// Use macOS's interactive region selector and remove the private temporary image after decoding it.
enum ScreenRegionCapture {
    /// Cancel the native selector and wait until its private capture directory has been removed.
    static func select(projectID: UUID) async throws -> ScreenCaptureDraft? {
        let selection = SelectionProcess()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("blueprint-capture-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                defer { try? FileManager.default.removeItem(at: directory) }
                let file = directory.appendingPathComponent("Capture.png")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-i", "-s", "-x", "-t", "png", file.path]
                process.standardOutput = FileHandle.nullDevice
                let diagnostics = Pipe()
                process.standardError = diagnostics
                guard try selection.run(process) else { return nil }
                process.waitUntilExit()
                if selection.wasCancelled { return nil }
                let errorData = diagnostics.fileHandleForReading.readDataToEndOfFile()
                guard FileManager.default.fileExists(atPath: file.path) else {
                    if process.terminationStatus == 0 || errorData.isEmpty { return nil }
                    throw BlueprintError(message: "Screen capture could not start. Check Screen Recording access for Blueprint in System Settings, then try again.")
                }
                guard process.terminationStatus == 0, let data = RasterImage.imported(file),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    throw BlueprintError(message: "The selected screenshot could not be read. Try capturing a smaller area.")
                }
                return ScreenCaptureDraft(projectID: projectID, image: image)
            }.value
        } onCancel: {
            selection.cancel()
        }
    }

    /// Synchronize cancellation with launch so a cancelled task cannot leave a selector running.
    final class SelectionProcess: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        var wasCancelled: Bool {
            lock.withLock { cancelled }
        }

        /// Launch only while the selection is still active.
        func run(_ process: Process) throws -> Bool {
            try lock.withLock {
                guard !cancelled else { return false }
                try process.run()
                self.process = process
                return true
            }
        }

        /// Terminate the launched process or prevent a pending launch.
        func cancel() {
            lock.withLock {
                cancelled = true
                if let process, process.isRunning { process.terminate() }
            }
        }
    }
}

/// Store annotation endpoints as fractions of the screenshot so the preview and exported pixels agree.
struct ScreenshotMark {
    enum Kind: String, CaseIterable { case highlight = "Highlight", arrow = "Arrow" }
    let kind: Kind
    let start: CGPoint
    let end: CGPoint

    static let stroke = CGColor(red: 1, green: 0.27, blue: 0.04, alpha: 1)
    static let fill = CGColor(red: 1, green: 0.78, blue: 0.08, alpha: 0.23)

    /// Constrain drawing to the image bounds, including a gesture that ends outside the preview.
    static func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: max(0, min(1, point.x / max(1, size.width))), y: max(0, min(1, point.y / max(1, size.height))))
    }

    static func lineWidth(in size: CGSize) -> CGFloat { max(2, min(size.width, size.height) * 0.006) }

    /// Scale the same pixel-space paths and stroke widths used in the exported image.
    static func preview(marks: [ScreenshotMark], imageSize: CGSize) -> some View {
        Canvas { context, size in
            var context = context
            context.scaleBy(x: size.width / imageSize.width, y: size.height / imageSize.height)
            for mark in marks {
                let path = Path(mark.path(in: imageSize))
                if mark.kind == .highlight { context.fill(path, with: .color(Color(cgColor: fill))) }
                context.stroke(path, with: .color(Color(cgColor: stroke)),
                               style: StrokeStyle(lineWidth: lineWidth(in: imageSize), lineCap: .round, lineJoin: .round))
            }
        }
    }

    /// Draw a highlight rectangle or a directional arrow in top-left image coordinates.
    func path(in size: CGSize) -> CGPath {
        let a = CGPoint(x: start.x * size.width, y: start.y * size.height)
        let b = CGPoint(x: end.x * size.width, y: end.y * size.height)
        let path = CGMutablePath()
        switch kind {
        case .highlight:
            path.addRect(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)))
        case .arrow:
            let angle = atan2(b.y - a.y, b.x - a.x)
            let length = min(hypot(b.x - a.x, b.y - a.y) * 0.45, Self.lineWidth(in: size) * 5)
            path.move(to: a); path.addLine(to: b)
            path.move(to: CGPoint(x: b.x - length * cos(angle - .pi / 6), y: b.y - length * sin(angle - .pi / 6)))
            path.addLine(to: b)
            path.addLine(to: CGPoint(x: b.x - length * cos(angle + .pi / 6), y: b.y - length * sin(angle + .pi / 6)))
        }
        return path
    }

    /// Flatten the screenshot and the same annotation paths into a portable PNG of the original dimensions.
    static func render(image: CGImage, marks: [ScreenshotMark]) -> Data? {
        let size = CGSize(width: image.width, height: image.height)
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.setStrokeColor(stroke)
        context.setFillColor(fill)
        context.setLineWidth(lineWidth(in: size))
        context.setLineCap(.round); context.setLineJoin(.round)
        for mark in marks {
            context.addPath(mark.path(in: size))
            context.drawPath(using: mark.kind == .highlight ? .fillStroke : .stroke)
        }
        guard let result = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, result, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return RasterImage.png(output as Data)
    }
}

/// Review a capture before attaching it, with optional highlights and arrows drawn directly over the image.
struct CaptureAnnotationView: View {
    let draft: ScreenCaptureDraft
    let saving: Bool
    let error: String?
    let onCancel: () -> Void
    let onAttach: ([ScreenshotMark]) -> Void
    @State private var kind: ScreenshotMark.Kind = .highlight
    @State private var marks: [ScreenshotMark] = []
    @State private var active: ScreenshotMark?
    @State private var edits: [AnnotationEdit] = []

    /// A clear operation retains its marks so it can be undone like an individual annotation.
    private enum AnnotationEdit {
        case draw
        case clear([ScreenshotMark])
    }

    private var drawingInstruction: String {
        kind == .highlight ? "Drag across an area to highlight it." : "Drag from the arrow’s tail to its tip."
    }

    private var annotationCount: String {
        if marks.isEmpty { return "No annotations" }
        return marks.count == 1 ? "1 annotation" : "\(marks.count.formatted()) annotations"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Annotate screenshot").font(.title2.weight(.semibold))
            HStack(spacing: 10) {
                Picker("Annotation", selection: $kind) {
                    ForEach(ScreenshotMark.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Text(drawingInstruction).font(.callout).foregroundStyle(BlueprintForm.secondaryText)
                Spacer()
                Button(action: undo) { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(edits.isEmpty).keyboardShortcut("z", modifiers: .command)
                    .help("Undo the last annotation edit (⌘Z)")
                Button("Clear marks", action: clearMarks).disabled(marks.isEmpty)
                    .help("Remove all annotations. Undo restores them.")
            }
            GeometryReader { geometry in
                let imageSize = CGSize(width: draft.image.width, height: draft.image.height)
                let scale = min(geometry.size.width / imageSize.width, geometry.size.height / imageSize.height)
                let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
                ZStack {
                    Image(decorative: draft.image, scale: 1).resizable()
                    ScreenshotMark.preview(marks: marks + (active.map { [$0] } ?? []), imageSize: imageSize)
                        .allowsHitTesting(false)
                }.frame(width: size.width, height: size.height).clipped().contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 3).onChanged { value in
                        active = ScreenshotMark(kind: kind, start: ScreenshotMark.normalized(value.startLocation, in: size),
                                                end: ScreenshotMark.normalized(value.location, in: size))
                    }.onEnded { value in
                        let mark = ScreenshotMark(kind: kind, start: ScreenshotMark.normalized(value.startLocation, in: size),
                                                  end: ScreenshotMark.normalized(value.location, in: size))
                        marks.append(mark); edits.append(.draw); active = nil
                    })
                    .accessibilityLabel("Screenshot annotation canvas")
                    .accessibilityHint(drawingInstruction)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(minHeight: 260).background(Color(nsColor: .underPageBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(BlueprintForm.border.opacity(0.35)).allowsHitTesting(false) }
            if let error { Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(BlueprintForm.failure) }
            HStack {
                if saving { ProgressView().controlSize(.small).accessibilityLabel("Attaching screenshot") }
                VStack(alignment: .leading, spacing: 2) {
                    Text(annotationCount).font(.caption.weight(.medium)).foregroundStyle(.primary)
                    Text("\(draft.image.width) × \(draft.image.height) pixels").font(.caption).foregroundStyle(BlueprintForm.secondaryText)
                }.accessibilityElement(children: .combine)
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button(saving ? "Attaching…" : "Attach screenshot") { onAttach(marks) }.blueprintPrimaryAction().keyboardShortcut(.defaultAction)
            }
        }.disabled(saving).padding(20).frame(minWidth: 620, idealWidth: 800, minHeight: 420, idealHeight: 590)
    }

    /// Remove an individual mark or restore a cleared set without changing the screenshot.
    private func undo() {
        guard let edit = edits.popLast() else { return }
        switch edit {
        case .draw: marks.removeLast()
        case .clear(let previous): marks = previous
        }
    }

    /// Save the current marks in the undo history before displaying an empty canvas.
    private func clearMarks() {
        guard !marks.isEmpty else { return }
        edits.append(.clear(marks))
        marks.removeAll()
    }
}

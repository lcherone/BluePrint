import SwiftUI
import Accessibility
import Combine

/// Shared form palette and dimensions for the native Blueprint interface.
enum BlueprintForm {
    static let accent = Color(red: 36.0 / 255, green: 84.0 / 255, blue: 214.0 / 255)
    static let focusColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 136.0 / 255, green: 164.0 / 255, blue: 1, alpha: 1)
            : NSColor(srgbRed: 36.0 / 255, green: 84.0 / 255, blue: 214.0 / 255, alpha: 1)
    }
    static let successColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemGreen
            : NSColor(srgbRed: 23.0 / 255, green: 106.0 / 255, blue: 56.0 / 255, alpha: 1)
    }
    static let warningColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemOrange
            : NSColor(srgbRed: 164.0 / 255, green: 74.0 / 255, blue: 9.0 / 255, alpha: 1)
    }
    static let failureColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemRed
            : NSColor(srgbRed: 164.0 / 255, green: 39.0 / 255, blue: 44.0 / 255, alpha: 1)
    }
    static let focus = Color(nsColor: focusColor)
    static let success = Color(nsColor: successColor)
    static let warning = Color(nsColor: warningColor)
    static let failure = Color(nsColor: failureColor)
    static let surface = Color(nsColor: .textBackgroundColor)
    /// Comfortable unselected boundaries keep the native surface readable in both appearances.
    static let borderColor = NSColor(name: nil) { appearance in
        switch appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua]) {
        case .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua:
            return .secondaryLabelColor
        case .darkAqua:
            return NSColor(srgbRed: 124.0 / 255, green: 124.0 / 255, blue: 124.0 / 255, alpha: 1)
        default:
            return NSColor(srgbRed: 145.0 / 255, green: 145.0 / 255, blue: 145.0 / 255, alpha: 1)
        }
    }
    /// Placeholder instructions remain legible independently of the disabled-control palette.
    static let placeholderColor = NSColor(name: nil) { appearance in
        switch appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua]) {
        case .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua:
            return .labelColor
        case .darkAqua:
            return NSColor(srgbRed: 170.0 / 255, green: 170.0 / 255, blue: 170.0 / 255, alpha: 1)
        default:
            return NSColor(srgbRed: 105.0 / 255, green: 105.0 / 255, blue: 105.0 / 255, alpha: 1)
        }
    }
    /// Keep explanatory text readable on both native control and window surfaces.
    static let secondaryText = Color(nsColor: placeholderColor)
    static let border = Color(nsColor: borderColor)
    static let radius: CGFloat = 8
    static let spacing: CGFloat = 10
    static let controlHeight: CGFloat = 32
}

/// Measure the body-font composer with AppKit's native line layout without touching the editor.
enum BlueprintComposerMetrics {
    static let minimumHeight: CGFloat = 44
    static let maximumHeight: CGFloat = 150
    private static let measurementLimit = 4096

    /// Choose a single native picker layout before creating the controls.
    enum PlanningOptionsLayout: Equatable {
        case inlineRegular, inlineSmall, separateRow, separateStacked

        var separate: Bool { self == .separateRow || self == .separateStacked }
    }

    /// Keep lengthy model and effort labels usable without creating competing native picker hierarchies.
    static func planningOptionsLayout(width: CGFloat, modelNames: [String], efforts: [String],
                                      primaryControlsWidth: CGFloat) -> PlanningOptionsLayout {
        guard !modelNames.isEmpty else { return .inlineRegular }
        let smallWidth = planningOptionsWidth(modelNames: modelNames, efforts: efforts, controlSize: .small)
        if width < max(485, primaryControlsWidth + smallWidth) {
            return width < smallWidth + 12 ? .separateStacked : .separateRow
        }
        let regularWidth = planningOptionsWidth(modelNames: modelNames, efforts: efforts, controlSize: .regular)
        return width >= primaryControlsWidth + regularWidth ? .inlineRegular : .inlineSmall
    }

    /// Estimate the widest native menu label with its indicator and insets.
    private static func planningOptionsWidth(modelNames: [String], efforts: [String], controlSize: ControlSize) -> CGFloat {
        let fontSize = controlSize == .regular ? NSFont.systemFontSize : NSFont.smallSystemFontSize
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize)]
        let modelWidth = modelNames.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
        let effortWidth = efforts.map { ("\($0.capitalized) effort" as NSString).size(withAttributes: attributes).width }.max()
        return ceil(modelWidth) + 32 + (effortWidth.map { ceil($0) + 40 } ?? 0)
    }

    /// Return a bounded editor height for the available outer width, including its SwiftUI padding.
    static func height(for text: String, width: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return minimumHeight }
        let units = text.utf16.prefix(measurementLimit + 1)
        guard units.count <= measurementLimit else { return maximumHeight }

        // The editor's outer horizontal padding is 5 points per side. TextKit also
        // reserves its native line-fragment padding inside the remaining width.
        let availableWidth = width.isFinite ? max(20, width - 10) : 350
        let font = NSFont.preferredFont(forTextStyle: .body)
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let layout = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: availableWidth, height: .greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)

        // TextKit reports the final empty line separately after a trailing newline.
        let contentHeight = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
        let paddedHeight = ceil(contentHeight) + 18
        return min(maximumHeight, max(minimumHeight, paddedHeight))
    }
}

/// Give editable surfaces the same padding, border and active focus treatment.
private struct BlueprintInputSurface: ViewModifier {
    let focused: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(BlueprintForm.surface, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(focused ? BlueprintForm.focus : BlueprintForm.border,
                                  lineWidth: focused ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
    }
}

/// A native single-line field retains its keyboard, secure-entry and selection behavior.
private struct BlueprintFieldStyle: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .labelsHidden()
            .multilineTextAlignment(.leading)
            .focused($focused)
            .padding(.horizontal, 10)
            .frame(minHeight: BlueprintForm.controlHeight)
            .blueprintInputSurface(focused: focused)
    }
}

extension View {
    /// Apply Blueprint's standard editable surface without changing control behavior.
    func blueprintInputSurface(focused: Bool = false, radius: CGFloat = BlueprintForm.radius) -> some View {
        modifier(BlueprintInputSurface(focused: focused, radius: radius))
    }

    /// Use the native prominent action with a cobalt fill in either appearance.
    func blueprintPrimaryAction() -> some View {
        buttonStyle(.borderedProminent).tint(BlueprintForm.accent)
    }

    /// Apply the shared single-line input style to a text or secure field.
    func blueprintField() -> some View {
        modifier(BlueprintFieldStyle())
    }
}

/// Multiline text using the same native editor geometry for the placeholder and entered text.
struct BlueprintEditor: View {
    @Binding var text: String
    var placeholder = ""
    var font: Font = .body
    var focus: FocusState<Bool>.Binding? = nil
    var bordered = true
    @FocusState private var localFocus: Bool

    var body: some View {
        let activeFocus = focus ?? $localFocus
        ZStack {
            if text.isEmpty && !placeholder.isEmpty {
                // Native text layout matches the live editor at every font size and window width.
                TextEditor(text: .constant(placeholder))
                    .font(font)
                    .foregroundStyle(Color(nsColor: BlueprintForm.placeholderColor))
                    .scrollContentBackground(.hidden)
                    .allowsHitTesting(false)
                    .focusable(false)
                    .accessibilityHidden(true)
            }
            TextEditor(text: $text)
                .font(font)
                .scrollContentBackground(.hidden)
                .focused(activeFocus)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 7)
        .modifier(EditorSurface(bordered: bordered, focused: activeFocus.wrappedValue))
    }
}

/// Keep send availability inside a fixed-size native control rather than relaying text changes through the window layout.
struct NativeComposerSendButton: NSViewRepresentable {
    let contentChanges: AnyPublisher<Bool, Never>
    let available: Bool
    let symbol: String
    let label: String
    let help: String
    let action: () -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = ComposerSendNativeButton(frame: .zero)
        button.cell = ComposerSendNativeButtonCell(imageCell: NSImage())
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.wantsLayer = true
        button.layer?.cornerRadius = 9
        button.layer?.backgroundColor = NSColor(srgbRed: 36.0 / 255, green: 84.0 / 255, blue: 214.0 / 255, alpha: 1).cgColor
        button.contentTintColor = .white
        button.target = context.coordinator
        button.action = #selector(Coordinator.submit)
        context.coordinator.button = button
        context.coordinator.parent = self
        context.coordinator.subscription = contentChanges.sink { [weak coordinator = context.coordinator] hasContent in
            coordinator?.hasContent = hasContent
            coordinator?.updateAvailability()
        }
        return button
    }

    /// Reconcile model readiness and the command icon while retaining the same native button.
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.symbol != symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
            context.coordinator.symbol = symbol
        }
        button.setAccessibilityLabel(label)
        button.setAccessibilityHelp(help)
        button.toolTip = help
        context.coordinator.updateAvailability()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    /// Own the direct content subscription for as long as the native control is mounted.
    @MainActor final class Coordinator: NSObject {
        var parent: NativeComposerSendButton
        weak var button: NSButton?
        var subscription: AnyCancellable?
        var hasContent = false
        var symbol: String?

        init(parent: NativeComposerSendButton) { self.parent = parent }

        /// Update the enabled appearance without changing the native control's dimensions.
        func updateAvailability() {
            guard let button else { return }
            let enabled = parent.available && hasContent
            if button.isEnabled != enabled { button.isEnabled = enabled }
            if button.isAccessibilityEnabled() != enabled { button.setAccessibilityEnabled(enabled) }
            button.alphaValue = enabled ? 1 : 0.40
        }

        /// Apply the same native and accessibility guard to every activation path.
        @objc func submit() {
            guard parent.available && hasContent else { return }
            parent.action()
        }
    }
}

/// Preserve the existing square control size even when AppKit changes button cell appearance.
private final class ComposerSendNativeButton: NSButton {
    override var intrinsicContentSize: NSSize {
        NSSize(width: BlueprintForm.controlHeight, height: BlueprintForm.controlHeight)
    }
}

/// Avoid AppKit's simulated press animation running a nested event loop during accessibility activation.
private final class ComposerSendNativeButtonCell: NSButtonCell {
    override func performClick(_ sender: Any?) {
        guard isEnabled, let control = controlView as? NSControl else { return }
        control.sendAction(control.action, to: control.target)
    }
}

/// A persistent AppKit composer that keeps the native text storage, undo stack and layout manager alive.
struct NativeComposerEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    @Binding var focused: Bool
    var submitOnReturn = true
    var inputLabel = "Message Blueprint"
    let onHeightChanged: (CGFloat) -> Void
    let onSubmit: () -> Void

    private var inputHelp: String {
        submitOnReturn ? "Press Return to send, or Shift Return for a newline" :
            "Press Return for a newline, or Command Return to submit"
    }

    /// Construct a single native multiline editor, including its scroll view and text container.
    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = true
        let editor = ComposerNativeTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 30), textContainer: container)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.font = NSFont.preferredFont(forTextStyle: .body)
        editor.textColor = .labelColor
        editor.insertionPointColor = .labelColor
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 0, height: 2)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = [.width]
        editor.submitOnReturn = submitOnReturn
        editor.setAccessibilityLabel(inputLabel)
        editor.setAccessibilityHelp(inputHelp)
        editor.delegate = context.coordinator
        editor.onFocusChanged = { [weak coordinator = context.coordinator] value in coordinator?.focusChanged(value) }
        editor.onWidthChanged = { [weak coordinator = context.coordinator] in coordinator?.scheduleMeasurement() }
        editor.onSubmit = { [weak coordinator = context.coordinator] in coordinator?.parent.onSubmit() }
        context.coordinator.editor = editor
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = editor
        context.coordinator.scheduleMeasurement()
        return scroll
    }

    /// Reconcile external draft changes without replacing the text or selection on normal keystrokes.
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let editor = coordinator.editor else { return }
        if editor.submitOnReturn != submitOnReturn {
            editor.submitOnReturn = submitOnReturn
            editor.setAccessibilityHelp(inputHelp)
        }
        if editor.accessibilityLabel() != inputLabel { editor.setAccessibilityLabel(inputLabel) }
        editor.placeholder = placeholder
        if editor.string != text {
            let selection = editor.selectedRange()
            editor.string = text
            editor.refreshPlaceholderVisibility(isEmpty: text.isEmpty)
            let length = (text as NSString).length
            let location = min(selection.location, length)
            editor.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
            editor.undoManager?.removeAllActions()
            coordinator.scheduleMeasurement()
        }
        if focused != coordinator.lastRequestedFocus {
            coordinator.lastRequestedFocus = focused
            if focused {
                DispatchQueue.main.async { [weak editor, weak coordinator] in
                    guard let editor, coordinator?.parent.focused == true else { return }
                    if editor.window?.firstResponder !== editor { editor.window?.makeFirstResponder(editor) }
                }
            }
        }
    }

    /// Bridge edit and focus callbacks to SwiftUI without allocating a second editor or text layout.
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    /// Keep native edit transitions synchronous and publish only a changed composer height.
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeComposerEditor
        weak var editor: ComposerNativeTextView?
        var lastRequestedFocus = false
        private var measurementPending = false
        private var lastHeight: CGFloat?

        init(parent: NativeComposerEditor) { self.parent = parent }

        /// Keep the draft in sync immediately while the native editor retains the caret and undo history.
        func textDidChange(_ notification: Notification) {
            guard let editor else { return }
            let contents = editor.string
            if parent.text != contents { parent.text = contents }
            editor.refreshPlaceholderVisibility(isEmpty: contents.isEmpty)
            scheduleMeasurement()
        }

        /// Publish focus after the responder transition, outside AppKit's layout pass.
        func focusChanged(_ focused: Bool) {
            DispatchQueue.main.async { [weak self] in
                guard let self, let editor = self.editor else { return }
                let actualFocus = editor.window?.firstResponder === editor
                guard actualFocus == focused else { return }
                self.lastRequestedFocus = focused
                if self.parent.focused != focused { self.parent.focused = focused }
            }
        }

        /// Coalesce edit and resize callbacks, reusing TextKit's actual existing layout.
        func scheduleMeasurement() {
            guard !measurementPending else { return }
            measurementPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.measurementPending = false
                guard let editor = self.editor, let layout = editor.layoutManager,
                      let container = editor.textContainer else { return }
                let height: CGFloat
                if editor.string.isEmpty {
                    height = BlueprintComposerMetrics.minimumHeight
                } else if editor.string.utf16.prefix(4097).count > 4096 {
                    height = BlueprintComposerMetrics.maximumHeight
                } else {
                    layout.ensureLayout(for: container)
                    let used = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
                    height = min(BlueprintComposerMetrics.maximumHeight, max(BlueprintComposerMetrics.minimumHeight, ceil(used) + 18))
                }
                if self.lastHeight != height {
                    self.lastHeight = height
                    self.parent.onHeightChanged(height)
                }
            }
        }
    }
}

/// Draw a noninteractive placeholder and retain AppKit's native text input, selection and deletion behavior.
final class ComposerNativeTextView: NSTextView {
    private let composerUndoManager = UndoManager()
    private var placeholderVisible = false
    override var undoManager: UndoManager? { composerUndoManager }

    var placeholder = "" {
        didSet {
            if oldValue != placeholder {
                refreshPlaceholderVisibility(isEmpty: string.isEmpty, textChanged: true)
            }
        }
    }
    var onFocusChanged: ((Bool) -> Void)?
    var onWidthChanged: (() -> Void)?
    var onSubmit: (() -> Void)?
    var submitOnReturn = true

    /// Invalidate the placeholder when its visibility or displayed text changes.
    func refreshPlaceholderVisibility(isEmpty: Bool, textChanged: Bool = false) {
        let visible = isEmpty && !placeholder.isEmpty
        if placeholderVisible != visible || (visible && textChanged) { needsDisplay = true }
        placeholderVisible = visible
    }

    /// Report focus from the actual first responder rather than maintaining a second SwiftUI editor.
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { onFocusChanged?(true) }
        return result
    }

    /// Clear the composer focus when another native control takes the first responder.
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { onFocusChanged?(false) }
        return result
    }

    /// Re-measure only when the native scroll view actually changes the available text width.
    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(frame.width - newSize.width) > 1
        super.setFrameSize(newSize)
        if widthChanged { onWidthChanged?() }
    }

    /// Respect the current editor’s Return policy, retaining native marked text and unrelated shortcuts.
    override func keyDown(with event: NSEvent) {
        guard !hasMarkedText(), event.keyCode == 36 || event.keyCode == 76 else {
            super.keyDown(with: event)
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command || (modifiers.isEmpty && submitOnReturn) {
            if !event.isARepeat { onSubmit?() }
        } else if modifiers.isEmpty || modifiers == .shift {
            insertNewline(self)
        } else {
            super.keyDown(with: event)
        }
    }

    /// Retain Command Return for the focused composer without dispatching a window-wide action.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if window?.firstResponder === self, !hasMarkedText(), modifiers == .command,
           event.keyCode == 36 || event.keyCode == 76 {
            if !event.isARepeat { onSubmit?() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Draw the placeholder directly in the empty native text view.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let padding = textContainer?.lineFragmentPadding ?? 5
        let origin = textContainerOrigin
        let rect = NSRect(x: origin.x + padding, y: origin.y,
                          width: max(1, bounds.width - 2 * (origin.x + padding)), height: bounds.height)
        (placeholder as NSString).draw(in: rect, withAttributes: [
            .font: font ?? NSFont.preferredFont(forTextStyle: .body),
            .foregroundColor: BlueprintForm.placeholderColor
        ])
    }
}

/// Allow a multiline editor to sit inside an enclosing composer surface.
private struct EditorSurface: ViewModifier {
    let bordered: Bool
    let focused: Bool

    func body(content: Content) -> some View {
        if bordered { content.blueprintInputSurface(focused: focused) }
        else { content }
    }
}

/// A native clipboard action that briefly confirms successful copying without opening a dialog.
struct BlueprintCopyButton: View {
    let title: String
    let text: String
    var iconOnly = false
    @State private var copied = false
    @State private var feedbackTask: Task<Void, Never>?

    var body: some View {
        Button { copy() } label: {
            if iconOnly {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            } else {
                ZStack(alignment: .leading) {
                    Label(title, systemImage: "doc.on.doc").opacity(copied ? 0 : 1)
                    Label("Copied", systemImage: "checkmark").opacity(copied ? 1 : 0)
                }.accessibilityElement(children: .ignore)
            }
        }
        .foregroundStyle(copied ? BlueprintForm.success : BlueprintForm.focus)
        .help(copied ? "Copied to clipboard" : title)
        .accessibilityLabel(title)
        .accessibilityValue(copied ? "Copied to clipboard" : "")
        .onDisappear { clearFeedback() }
        .onChange(of: text) { _, _ in clearFeedback() }
    }

    /// Clear stale feedback when content changes or this button is removed.
    private func clearFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        copied = false
    }

    /// Copy the exact source text and cancel any superseded feedback timer.
    private func copy() {
        clearFeedback()
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(text, forType: .string)
        guard copied else { return }
        AccessibilityNotification.Announcement("Copied to clipboard").post()
        feedbackTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(1500)) }
            catch { return }
            copied = false
            feedbackTask = nil
        }
    }
}

/// Distinguish moving through a scroll view from content reflow during layout.
enum BlueprintScrollFollow {
    /// The visible position includes a small tolerance for native scrolling and trailing padding.
    static func nearEnd(_ geometry: ScrollGeometry) -> Bool {
        geometry.contentSize.height - geometry.visibleRect.maxY < 44
    }

    /// Follow direct scrolling immediately and recognize keyboard or accessibility movement even when the scroll phase stays idle.
    static func update(from previous: ScrollGeometry, to current: ScrollGeometry,
                       following: Bool, userScrolling: Bool) -> Bool {
        if userScrolling { return nearEnd(current) }
        guard abs(previous.contentSize.height - current.contentSize.height) < 1,
              abs(previous.containerSize.height - current.containerSize.height) < 1,
              abs(previous.containerSize.width - current.containerSize.width) < 1 else {
            return following
        }
        let movement = current.visibleRect.minY - previous.visibleRect.minY
        if following, movement < -8, !nearEnd(current) { return false }
        if !following, movement > 8, nearEnd(current) { return true }
        return following
    }
}

/// Bound mounted history while retaining overlapping navigation.
struct ConversationWindow {
    static let capacity = 24
    private let capacity: Int
    private var step: Int { capacity / 2 }
    private var end: Int?

    /// Use the default conversation window size or a smaller window for a secondary reader.
    init(capacity: Int = Self.capacity) {
        precondition(capacity >= 2)
        self.capacity = capacity
    }

    /// Resolve the loaded rows against the current history without allocating another message array.
    func range(total: Int) -> Range<Int> {
        let upper = min(end ?? total, total)
        return max(0, upper - capacity)..<upper
    }

    /// Move toward earlier or newer history and return a retained row to restore at the viewport edge.
    mutating func slide(older: Bool, total: Int) -> Int? {
        let previous = range(total: total)
        if older {
            guard previous.lowerBound > 0 else { return nil }
            end = max(capacity, previous.upperBound - step)
            return previous.lowerBound
        }
        guard previous.upperBound < total else { return nil }
        let next = min(total, previous.upperBound + step)
        end = next == total ? nil : next
        return previous.upperBound - 1
    }

    /// Bring a search result into a bounded window; recent results retain the latest window.
    mutating func reveal(_ offset: Int, total: Int) {
        guard offset >= 0, offset < total, !range(total: total).contains(offset) else { return }
        let upper = min(total, max(capacity, offset + step + 1))
        end = upper == total ? nil : upper
    }

    /// Keep the retained anchor in the same part of the bounded window after history changes.
    mutating func restore(_ index: Int, precedingRows: Int, total: Int) {
        end = min(total, max(0, index - precedingRows) + capacity)
    }

    /// Hold the current window while the reader is reviewing history as new messages arrive.
    mutating func freeze(total: Int) {
        if end == nil { end = total }
    }

    /// Restore the live tail, including subsequently appended messages.
    mutating func latest() { end = nil }
}

/// Search already saved conversation text locally without submitting another model turn.
enum ConversationSearch {
    /// Keep expensive matching cancellable when the user changes a query or leaves the project.
    static func matchingIDs(in messages: [(UUID, String, [String])], query: String) -> [UUID] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        var matches: [UUID] = []
        for (id, text, paths) in messages {
            if Task.isCancelled { return [] }
            if text.localizedStandardContains(term) || paths.contains(where: { $0.localizedStandardContains(term) }) {
                matches.append(id)
            }
        }
        return matches
    }
}

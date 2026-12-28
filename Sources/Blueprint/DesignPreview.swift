import SwiftUI
import WebKit
import ImageIO
import UniformTypeIdentifiers

/// Keep responsive media queries tied to the chosen viewport while fitting the native preview.
final class ResponsivePreviewWebView: WKWebView {
    var viewportWidth: CGFloat = 1024 {
        didSet { updatePreviewScale() }
    }

    override func layout() {
        super.layout()
        updatePreviewScale()
    }

    /// Browser zoom changes the CSS-pixel viewport as the surrounding native view resizes.
    private func updatePreviewScale() {
        guard bounds.width > 0 else { return }
        let scale = bounds.width / viewportWidth
        if abs(pageZoom - scale) > 0.001 { pageZoom = scale }
    }
}

/// Render untrusted self-contained concepts with no scripts, external requests or navigation.
struct DesignPreview: NSViewRepresentable, Equatable {
    enum LoadState: Equatable {
        case loading
        case ready
        case unavailable(String)
    }

    let html: String
    let viewport: String
    var snapshotRequest: UUID? = nil
    var onLoadState: ((LoadState) -> Void)? = nil
    var onSnapshot: ((Result<Data, Error>) -> Void)? = nil

    /// Avoid reloading the native preview on unrelated streamed Workspace updates.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.html == rhs.html && lhs.viewport == rhs.viewport && lhs.snapshotRequest == rhs.snapshotRequest
            && (lhs.onLoadState == nil) == (rhs.onLoadState == nil)
            && (lhs.onSnapshot == nil) == (rhs.onSnapshot == nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private var lastHTML: String?
        var lastSnapshot: UUID?
        var rulesReady = false
        var pendingHTML: String?
        private(set) var state: LoadState = .loading
        var loaded: Bool { state == .ready }
        var loadFailed: Bool {
            if case .unavailable = state { return true }
            return false
        }
        var onLoadState: ((LoadState) -> Void)?
        private var currentNavigation: WKNavigation?
        private var allowInitialNavigation = false
        private var loadWatchdog: DispatchWorkItem?

        /// Resize the existing responsive document; navigate only when the authored HTML changes.
        func updateDocument(_ html: String, width: Int, in webView: ResponsivePreviewWebView) {
            webView.viewportWidth = CGFloat(width)
            guard lastHTML != html else { return }
            lastHTML = html
            let content = DesignPreview.document(html, width: width)
            if rulesReady {
                render(content, in: webView)
            } else {
                pendingHTML = content
            }
        }

        /// Release pending HTML and callbacks when the corresponding native canvas leaves the view tree.
        func dismantle() {
            loadWatchdog?.cancel()
            loadWatchdog = nil
            currentNavigation = nil
            allowInitialNavigation = false
            state = .unavailable("Preview closed.")
            pendingHTML = nil
            lastHTML = nil
            onLoadState = nil
        }

        /// Bound a stalled content-rule setup or renderer load so the UI can recover and retry.
        func monitorLoad(in webView: WKWebView, message: String, timeout: TimeInterval = 15) {
            loadWatchdog?.cancel()
            let watchdog = DispatchWorkItem { [weak self, weak webView] in
                guard let self, let webView, self.state == .loading else { return }
                self.unavailable(message, in: webView)
            }
            loadWatchdog = watchdog
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: watchdog)
        }

        /// Publish native presentation state only if it still describes the active load.
        private func setState(_ value: LoadState) {
            if value != .loading {
                loadWatchdog?.cancel()
                loadWatchdog = nil
            }
            guard value != state else { return }
            state = value
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state == value else { return }
                self.onLoadState?(value)
            }
        }

        /// Authorize only the next client-initiated, isolated document load.
        func render(_ html: String, in webView: WKWebView) {
            setState(.loading)
            monitorLoad(in: webView, message: "The preview took too long to load. Reopen the design to retry.")
            allowInitialNavigation = true
            currentNavigation = webView.loadHTMLString(html, baseURL: nil)
            if currentNavigation == nil { unavailable("Unable to start the preview. Reopen the design to retry.", in: webView) }
        }

        /// Track the specific completed load so a discarded navigation cannot mark a new preview ready.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let currentNavigation, navigation === currentNavigation, rulesReady { setState(.ready) }
        }

        /// Surface a failed main-frame navigation without mislabeling a superseded load.
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if let currentNavigation, navigation === currentNavigation {
                unavailable("Unable to load the preview. Reopen the design to retry.", in: webView)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if let currentNavigation, navigation === currentNavigation {
                unavailable("Unable to load the preview. Reopen the design to retry.", in: webView)
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            unavailable("The preview renderer stopped. Reopen the design to retry.", in: webView, showPlaceholder: false)
        }

        /// Keep a failed preview unavailable for snapshots; the static placeholder contains no authored content.
        func unavailable(_ message: String, in webView: WKWebView, showPlaceholder: Bool = true) {
            currentNavigation = nil
            allowInitialNavigation = false
            pendingHTML = nil
            setState(.unavailable(message))
            webView.stopLoading()
            if showPlaceholder {
                allowInitialNavigation = true
                webView.loadHTMLString("<p>Preview unavailable. Reopen the design to retry.</p>", baseURL: nil)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let allowed = allowInitialNavigation && navigationAction.navigationType == .other
                && navigationAction.request.url?.absoluteString == "about:blank"
                && navigationAction.targetFrame?.isMainFrame == true
            if allowed { allowInitialNavigation = false }
            decisionHandler(allowed ? .allow : .cancel)
        }
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.onLoadState = onLoadState
        return coordinator
    }

    func makeNSView(context: Context) -> ResponsivePreviewWebView {
        Self.isolatedView(coordinator: context.coordinator)
    }

    /// Prepare an offline web view before allowing any authored HTML to load.
    static func isolatedView(coordinator: Coordinator) -> ResponsivePreviewWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = ResponsivePreviewWebView(frame: .zero, configuration: config)
        view.navigationDelegate = coordinator; view.uiDelegate = coordinator
        coordinator.monitorLoad(in: view, message: "The isolated preview took too long to initialize. Reopen the design to retry.")
        let rules = #" [{"trigger":{"url-filter":"^https:"},"action":{"type":"block"}},{"trigger":{"url-filter":"^http:"},"action":{"type":"block"}},{"trigger":{"url-filter":"^file:"},"action":{"type":"block"}},{"trigger":{"url-filter":"^ftp:"},"action":{"type":"block"}},{"trigger":{"url-filter":"^ws:"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss:"},"action":{"type":"block"}}] "#
        let store = WKContentRuleListStore.default()
        let identifier = "blueprint-preview-offline-v2"
        let apply: (WKContentRuleList?, Error?) -> Void = { [weak view, weak coordinator] list, error in
            DispatchQueue.main.async {
                guard let view, let coordinator, !coordinator.loadFailed else { return }
                if let list, error == nil {
                    view.configuration.userContentController.add(list)
                    coordinator.rulesReady = true
                    if let pending = coordinator.pendingHTML {
                        coordinator.pendingHTML = nil
                        coordinator.render(pending, in: view)
                    }
                } else {
                    coordinator.unavailable("Unable to establish the isolated preview. Reopen the design to retry.", in: view)
                }
            }
        }
        if let store {
            store.lookUpContentRuleList(forIdentifier: identifier) { list, error in
                if let list, error == nil { apply(list, nil) }
                else { store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rules, completionHandler: apply) }
            }
        } else {
            apply(nil, BlueprintError(message: "Preview content rules are unavailable."))
        }
        return view
    }

    /// Stop discarded previews immediately so hidden designs do not retain renderer documents.
    static func dismantleNSView(_ view: ResponsivePreviewWebView, coordinator: Coordinator) {
        coordinator.dismantle()
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.configuration.userContentController.removeAllContentRuleLists()
    }

    /// Prefix the offline policy with a doctype to keep normal HTML standards-mode layout.
    static func document(_ html: String, width: Int) -> String {
        "<!doctype html><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none'\"><meta name=\"viewport\" content=\"width=\(width)\">" + html
    }

    /// Use the same CSS width in the renderer and its visible mode label.
    static func viewportWidth(_ viewport: String) -> Int { viewport == "Mobile" ? 390 : 1024 }

    /// Capture the visible web-view bounds, not the full document or offscreen content.
    static func snapshotConfiguration(bounds: CGRect) -> WKSnapshotConfiguration {
        let configuration = WKSnapshotConfiguration()
        configuration.rect = bounds
        configuration.afterScreenUpdates = true
        return configuration
    }

    /// Deliver a single capture result, including a recoverable failure if the native renderer stalls.
    @MainActor
    final class SnapshotCapture {
        private var completion: ((Result<Data, Error>) -> Void)?
        private var watchdog: DispatchWorkItem?

        /// Start a bounded capture, retaining the pending result until its callback or deadline.
        init(timeout: TimeInterval = 15, completion: @escaping (Result<Data, Error>) -> Void) {
            self.completion = completion
            // Retain the pending capture until completion or the deadline even if WebKit drops its callback.
            let watchdog = DispatchWorkItem {
                self.finish(.failure(BlueprintError(message: "The snapshot took too long. Retry after the preview is ready.")))
            }
            self.watchdog = watchdog
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: watchdog)
        }

        /// Cancel the timer and discard subsequent results from a delayed renderer callback.
        func finish(_ result: Result<Data, Error>) {
            guard let completion else { return }
            self.completion = nil
            watchdog?.cancel()
            watchdog = nil
            completion(result)
        }
    }

    /// Derive a stable per-concept destination, even as concepts are added to or removed from a folder.
    static func snapshotPath(for designPath: String, viewport: String) -> String {
        ArtifactRevision.snapshotPath(for: designPath, viewport: viewport)
    }

    /// Convert an already captured bitmap to PNG without AppKit encoding work.
    nonisolated static func pngData(_ bitmap: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, bitmap, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    func updateNSView(_ view: ResponsivePreviewWebView, context: Context) {
        context.coordinator.onLoadState = onLoadState
        let width = Self.viewportWidth(viewport)
        context.coordinator.updateDocument(html, width: width, in: view)
        if context.coordinator.lastSnapshot != snapshotRequest {
            let previous = context.coordinator.lastSnapshot
            context.coordinator.lastSnapshot = snapshotRequest
            if previous != nil, let onSnapshot {
                guard context.coordinator.loaded, !view.isLoading else {
                    let reason: String
                    if case .unavailable(let message) = context.coordinator.state { reason = message }
                    else { reason = "The preview is not ready. Try again after it loads." }
                    DispatchQueue.main.async { onSnapshot(.failure(BlueprintError(message: reason))) }
                    return
                }
                guard !view.bounds.isEmpty else {
                    DispatchQueue.main.async { onSnapshot(.failure(BlueprintError(message: "The preview has no visible area to capture."))) }
                    return
                }
                let capture = SnapshotCapture(completion: onSnapshot)
                view.takeSnapshot(with: Self.snapshotConfiguration(bounds: view.bounds)) { image, error in
                    if let error { capture.finish(.failure(error)); return }
                    guard let bitmap = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                        capture.finish(.failure(BlueprintError(message: "Could not capture the preview.")))
                        return
                    }
                    Task { @MainActor in
                        let data = await Task.detached(priority: .userInitiated) { Self.pngData(bitmap) }.value
                        if let data { capture.finish(.success(data)) }
                        else { capture.finish(.failure(BlueprintError(message: "Could not encode the captured preview."))) }
                    }
                }
            }
        }
    }
}

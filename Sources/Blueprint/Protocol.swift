import Foundation
import AppKit
import Darwin

/// Decode complete newline-delimited frames incrementally, scanning only new bytes.
struct RelayFrameDecoder {
    private var buffer = Data()
    private var scanned = 0

    mutating func consume(_ bytes: Data) -> [JSON] {
        buffer.append(bytes)
        var frameStart = buffer.startIndex
        var searchStart = buffer.startIndex + scanned
        var messages: [JSON] = []
        while searchStart < buffer.endIndex, let end = buffer[searchStart...].firstIndex(of: 10) {
            let message: JSON? = autoreleasepool {
                (try? JSONSerialization.jsonObject(with: buffer[frameStart..<end])) as? JSON
            }
            if let message { messages.append(message) }
            frameStart = end + 1
            searchStart = frameStart
        }
        if frameStart == buffer.endIndex {
            // Drop the backing allocation after a large complete frame instead of keeping it for the next notification.
            buffer = Data()
        } else if frameStart != buffer.startIndex {
            let consumed = frameStart - buffer.startIndex
            let remaining = buffer.endIndex - frameStart
            if consumed >= 1_048_576 && consumed >= remaining {
                buffer = buffer[frameStart...].withUnsafeBytes { Data($0) }
            } else {
                buffer.removeSubrange(buffer.startIndex..<frameStart)
            }
        }
        scanned = buffer.count
        return messages
    }
}

/// Keep ordered, cancellable pipe writes off the interface thread, including backpressure.
final class RelayWriter: @unchecked Sendable {
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "blueprint.relay.write", qos: .userInitiated)
    private let lock = NSLock()
    private var closed = false
    private let timeout: TimeInterval

    init(handle: FileHandle, timeout: TimeInterval = 45) throws {
        self.handle = handle
        self.timeout = timeout
        let fd = handle.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) >= 0,
              fcntl(fd, F_SETNOSIGPIPE, 1) >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Queue serialization and writing in submission order.
    func enqueue(_ message: JSON, completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async {
            do {
                guard !self.isClosed else { throw BlueprintError(message: "Server disconnected") }
                var data = try JSONSerialization.data(withJSONObject: message)
                data.append(10)
                try self.write(data)
                completion(.success(()))
            } catch { completion(.failure(error)) }
        }
    }

    /// Await an actual write without blocking the caller's actor.
    func send(_ message: JSON) async throws {
        try await withCheckedThrowingContinuation { continuation in
            enqueue(message) { continuation.resume(with: $0) }
        }
    }

    /// Close this connection promptly even when an outgoing frame is waiting for space.
    func close() {
        lock.lock()
        let wasClosed = closed
        closed = true
        lock.unlock()
        if !wasClosed { queue.async { try? self.handle.close() } }
    }

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    /// Write a complete frame or fail the connection; partial frames are never retried.
    private func write(_ data: Data) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let fd = handle.fileDescriptor
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                guard !isClosed else { throw BlueprintError(message: "Server disconnected") }
                guard ProcessInfo.processInfo.systemUptime < deadline else {
                    throw BlueprintError(message: "Server input stopped responding. Reconnect and retry deliberately.")
                }
                let written = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
                if written > 0 { offset += written; continue }
                let failure = errno
                if written < 0 && failure == EINTR { continue }
                guard written < 0 && (failure == EAGAIN || failure == EWOULDBLOCK) else {
                    throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
                }
                var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let result = poll(&descriptor, 1, 100)
                if result < 0 && errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
        }
    }
}

/// Read and decode one pipe chunk at a time, pausing until the main actor drains its frames.
private final class RelayReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "blueprint.relay.read", qos: .userInitiated)
    private let source: DispatchSourceRead
    private let deliver: ([JSON], Bool) -> Void
    private var decoder = RelayFrameDecoder()
    private var paused = false

    init(handle: FileHandle, deliver: @escaping ([JSON], Bool) -> Void) {
        self.deliver = deliver
        let descriptor = handle.fileDescriptor
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setCancelHandler { try? handle.close() }
        source.setEventHandler { [weak self] in self?.read(from: descriptor) }
        source.activate()
    }

    deinit { cancel() }

    /// Resume reading only when all frames from the previous chunk have been routed.
    func resume() {
        queue.async {
            guard self.paused, !self.source.isCancelled else { return }
            self.paused = false
            self.source.resume()
        }
    }

    /// Release the pipe on its reader queue without waiting on the main actor.
    func close() {
        queue.async { self.cancel() }
    }

    /// Balance suspension even when a connection closes while a batch is pending.
    private func cancel() {
        source.cancel()
        if paused {
            paused = false
            source.resume()
        }
    }

    /// Bound read-ahead to one chunk plus the decoder's one unfinished frame.
    private func read(from descriptor: Int32) {
        var bytes = Data(count: 64 * 1024)
        let count = bytes.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
        if count < 0 && errno == EINTR { return }
        let eof = count <= 0
        bytes.count = max(0, count)
        let messages = decoder.consume(bytes)
        guard !messages.isEmpty || eof else { return }
        paused = true
        source.suspend()
        deliver(messages, eof)
    }
}

/// Owns the bundled helper and routes its asynchronous replies and notifications.
@MainActor final class Relay {
    private enum TimeoutPolicy {
        case disconnect
        case abandonRead(String)
    }

    private struct PendingRequest {
        let continuation: CheckedContinuation<Any, Error>
        let timeout: Task<Void, Never>
    }

    private enum Incoming {
        case message(JSON)
        case ended
    }

    private let helperOverride: URL?
    private let codexOverride: String?
    private let requestTimeout: Duration
    private var process: Process?
    private(set) var connectionID: UUID?
    private var writer: RelayWriter?
    private var reader: RelayReader?
    private var pending: [Int: PendingRequest] = [:]
    private var next = 0
    private var incoming: ArraySlice<Incoming> = []
    private var draining = false
    /// Frames waiting to be routed, excluding the frame currently in its callback.
    var queuedFrameCount: Int { incoming.count }
    var onEvent: ((JSON) -> Void)?

    /// Use the bundled helper by default; tests can supply an isolated transport executable.
    init(helper: URL? = nil, codex: String? = nil, requestTimeout: Duration = .seconds(45)) {
        helperOverride = helper
        codexOverride = codex
        self.requestTimeout = requestTimeout
    }

    /// Resolve Codex from an explicit setting or standard installed locations.
    static func codexPath(configured: String? = UserDefaults.standard.string(forKey: "codexPath")) throws -> String {
        if let custom = configured, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            let resolved = URL(fileURLWithPath: expanded).resolvingSymlinksInPath()
            guard expanded.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: expanded),
                  (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw BlueprintError(message: "The configured Codex executable is unavailable. Choose an executable file or clear the path in Settings to use automatic discovery.")
            }
            return expanded
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex",
                          home.appendingPathComponent(".local/bin/codex").path]
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        let extensions = home.appendingPathComponent(".vscode/extensions")
        let dirs = (try? FileManager.default.contentsOfDirectory(at: extensions, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) where dir.lastPathComponent.hasPrefix("openai.chatgpt-") {
            let path = dir.appendingPathComponent("bin/macos-aarch64/codex").path
            if FileManager.default.isExecutableFile(atPath: path) { return path }
            let intel = dir.appendingPathComponent("bin/macos-x86_64/codex").path
            if FileManager.default.isExecutableFile(atPath: intel) { return intel }
        }
        throw BlueprintError(message: "Codex was not found. Install Codex or choose its executable in Settings.")
    }

    /// Launch an owned local process and establish the documented handshake.
    func start() async throws {
        stop()
        guard let helper = helperOverride ?? Bundle.main.resourceURL?.appendingPathComponent("blueprint-engine") else {
            throw BlueprintError(message: "Blueprint's local helper was not found.")
        }
        let p = Process()
        p.executableURL = helper
        p.arguments = [try codexOverride ?? Self.codexPath()]
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = FileHandle.nullDevice
        writer = try RelayWriter(handle: stdin.fileHandleForWriting)
        process = p
        connectionID = UUID()
        reader = RelayReader(handle: stdout.fileHandleForReading) { [weak self] messages, eof in
            DispatchQueue.main.async {
                guard let self, self.process === p else { return }
                self.incoming.append(contentsOf: messages.map(Incoming.message))
                if eof { self.incoming.append(.ended) }
                self.scheduleDrain(for: p)
            }
        }
        do {
            try p.run()
            _ = try await request("initialize", ["clientInfo": ["name": "blueprint", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"], "capabilities": ["experimentalApi": true]])
            try await send(["method": "initialized"])
        } catch { if process === p { stop() }; throw error }
    }

    /// Request an App Server operation.
    func request(_ method: String, _ params: JSON = [:], timeout: Duration? = nil) async throws -> Any {
        // These queries cannot submit a turn or grant permission. Even a managed auth
        // refresh must fail its own preflight without severing an unrelated active turn.
        let readMethods = ["thread/list", "thread/turns/list", "thread/items/list", "thread/images/read", "config/read", "model/list", "account/rateLimits/read", "account/read"]
        let readOnly = readMethods.contains(method)
        let policy: TimeoutPolicy = readOnly
            ? .abandonRead("Server read timed out. The development connection remains available; refresh to retry.")
            : .disconnect
        return try await call(["method": method, "params": params], idKey: "id", timeoutPolicy: policy, timeout: timeout)
    }

    /// Request a scoped filesystem operation.
    func local(_ method: String, _ params: JSON = [:]) async throws -> Any {
        var payload = params
        payload["local"] = method
        let policy: TimeoutPolicy = ["list", "read"].contains(method)
            ? .abandonRead("Local artifact read timed out. The development connection remains available.")
            : .disconnect
        return try await call(payload, idKey: "localId", timeoutPolicy: policy)
    }

    /// Register a reply before queuing the frame and disconnect on uncertain timeout.
    private func call(_ payload: JSON, idKey: String, timeoutPolicy: TimeoutPolicy = .disconnect, timeout: Duration? = nil) async throws -> Any {
        guard let writer, let process else { throw BlueprintError(message: "Server disconnected") }
        next += 1
        let id = next
        var message = payload
        message[idKey] = id
        return try await withCheckedThrowingContinuation { continuation in
            let duration = timeout.map { min(requestTimeout, $0) } ?? requestTimeout
            let timeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: duration) } catch { return }
                guard let self, self.process === process, let request = self.pending.removeValue(forKey: id) else { return }
                switch timeoutPolicy {
                case .disconnect:
                    request.continuation.resume(throwing: BlueprintError(message: "Server request timed out. Reconnect and retry deliberately."))
                    self.ended()
                case .abandonRead(let message):
                    request.continuation.resume(throwing: BlueprintError(message: message))
                }
            }
            pending[id] = PendingRequest(continuation: continuation, timeout: timeout)
            writer.enqueue(message) { [weak self] result in
                if case .failure(let error) = result {
                    DispatchQueue.main.async {
                        guard let self, self.process === process else { return }
                        if let request = self.pending.removeValue(forKey: id) {
                            request.timeout.cancel(); request.continuation.resume(throwing: error)
                        }
                        self.ended()
                    }
                }
            }
        }
    }

    /// Return a response to an App Server request without blocking the main actor.
    func send(_ message: JSON, connectionID expected: UUID? = nil) async throws {
        guard let writer, let process, expected == nil || expected == connectionID else { throw BlueprintError(message: "Server disconnected") }
        do { try await writer.send(message) }
        catch { if self.process === process { ended() }; throw error }
        guard self.process === process else { throw BlueprintError(message: "Server disconnected") }
    }

    /// Process ordered notifications in short batches so a burst cannot monopolize the interface.
    private func scheduleDrain(for owner: Process) {
        guard !draining else { return }
        draining = true
        DispatchQueue.main.async { [weak self] in self?.drain(for: owner) }
    }

    private func drain(for owner: Process) {
        guard process === owner else { return }
        let start = ProcessInfo.processInfo.systemUptime
        var count = 0
        while let frame = incoming.popFirst() {
            switch frame {
            case .ended: ended(); return
            case .message(let message):
                if message["localEvent"] as? String == "serverExited" {
                    stop(reason: message["reason"] as? String ?? "Server disconnected")
                    onEvent?(message)
                    return
                } else if let id = (message["localId"] ?? message["id"]) as? Int, message["method"] == nil {
                    // A late reply to an abandoned read is not a live notification.
                    if let request = pending.removeValue(forKey: id) {
                        request.timeout.cancel()
                        if let error = message["error"] {
                            request.continuation.resume(throwing: BlueprintError(message: (error as? JSON)?["message"] as? String ?? String(describing: error)))
                        } else { request.continuation.resume(returning: message["result"] ?? NSNull()) }
                    }
                } else { onEvent?(message) }
            }
            guard process === owner else { return }
            count += 1
            if count >= 24 || ProcessInfo.processInfo.systemUptime - start > 0.008 { break }
        }
        if incoming.isEmpty {
            incoming = []
            draining = false
            reader?.resume()
        } else {
            Self.compactConsumedFrames(&incoming)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1)) { [weak self] in self?.drain(for: owner) }
        }
    }

    /// Release retained frames once the consumed prefix is substantial and at least as large as the remaining queue.
    nonisolated static func compactConsumedFrames<Element>(_ frames: inout ArraySlice<Element>) {
        if frames.startIndex >= max(128, frames.count) {
            frames = ArraySlice(Array(frames))
        }
    }

    /// Release owned handles and fail outstanding requests after the process exits.
    private func ended() {
        let reason: String
        if let process, !process.isRunning {
            let kind = process.terminationReason == .uncaughtSignal ? "signal" : "exit status"
            reason = "Blueprint's local helper ended with \(kind) \(process.terminationStatus)."
        } else {
            reason = "Blueprint's local helper connection closed unexpectedly."
        }
        stop(reason: reason)
        onEvent?(["localEvent": "serverExited", "reason": reason])
    }

    /// Close the helper's input so it can shut down its owned child.
    func stop(reason: String = "Server disconnected") {
        writer?.close()
        reader?.close()
        reader = nil
        writer = nil
        process = nil
        connectionID = nil
        incoming = []; draining = false
        let requests = pending
        pending.removeAll()
        for request in requests.values {
            request.timeout.cancel()
            request.continuation.resume(throwing: BlueprintError(message: reason))
        }
    }
}

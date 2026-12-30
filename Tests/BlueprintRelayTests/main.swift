import Foundation

@main struct RelayResponsivenessChecks {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--sustained-only") {
            try await checkSustainedDelivery()
            return
        }
        try await checkSustainedDelivery()
        let explicit = try Relay.codexPath(configured: "/usr/bin/true")
        precondition(explicit == "/usr/bin/true")
        for invalid in ["/", "/tmp/blueprint-nonexistent-codex-\(UUID())", "relative-executable"] {
            do {
                _ = try Relay.codexPath(configured: invalid)
                preconditionFailure("An invalid explicit executable must not silently fall back to another installation")
            } catch {
                precondition(error.localizedDescription.contains("configured Codex executable is unavailable"))
            }
        }
        print("Explicit Codex paths resolve or report actionable validation errors")
        var decoder = RelayFrameDecoder()
        precondition(decoder.consume(Data("{\"id\":1,\"result\":\"par".utf8)).isEmpty)
        let completed = decoder.consume(Data("tial\"}\n{\"id\":2,\"result\":true}\n{\"id\":".utf8))
        precondition(completed.count == 2 && completed[0]["result"] as? String == "partial" && completed[1]["id"] as? Int == 2)
        precondition(decoder.consume(Data("3}\n".utf8)).first?["id"] as? Int == 3)
        print("Split and ordered JSON frame checks passed")

        final class Frame {
            let id: Int
            init(id: Int) { self.id = id }
        }
        var backlog = ArraySlice((0..<5_000).map { Frame(id: $0) })
        weak var consumedFrame: Frame?
        consumedFrame = backlog.first
        for _ in 0..<4_900 { _ = backlog.popFirst() }
        precondition(consumedFrame != nil, "ArraySlice retains the consumed prefix until its backing storage is released")
        Relay.compactConsumedFrames(&backlog)
        precondition(consumedFrame == nil, "A nonempty backlog must release previously consumed frame payloads")
        precondition(backlog.map(\.id) == Array(4_900..<5_000), "Compaction must preserve pending frame order")
        print("Backlogged relay released 4,900 consumed frames while retaining 100 ordered pending frames")

        let pipe = Pipe()
        let writer = try RelayWriter(handle: pipe.fileHandleForWriting, timeout: 3)
        let payload = String(repeating: "x", count: 2_000_000)
        let started = ProcessInfo.processInfo.systemUptime
        let reader = Task.detached { () -> Data in
            // Simulate a helper that stops reading while the app continues handling UI input.
            try? await Task.sleep(for: .milliseconds(700))
            var bytes = Data()
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                bytes.append(chunk)
                if bytes.last == 10 { break }
            }
            return bytes
        }
        let sending = Task { try await writer.send(["id": 9, "text": payload]) }
        try await Task.sleep(for: .milliseconds(70))
        let heartbeat = ProcessInfo.processInfo.systemUptime - started
        precondition(heartbeat < 0.6, "Main actor stalled under pipe backpressure for \(heartbeat)s")
        try await sending.value
        let received = await reader.value
        let decoded = try JSONSerialization.jsonObject(with: received) as? JSON
        precondition(decoded?["text"] as? String == payload)
        writer.close()
        print("Large queued write remained responsive (main actor heartbeat \(Int(heartbeat * 1000)) ms, reader delayed 700 ms)")

        let stalled = Pipe()
        let expiringWriter = try RelayWriter(handle: stalled.fileHandleForWriting, timeout: 0.2)
        do {
            try await expiringWriter.send(["text": payload])
            preconditionFailure("Expected stalled peer to time out")
        } catch { precondition(error.localizedDescription.contains("stopped responding")) }
        expiringWriter.close()
        print("Stalled pipe timeout check passed")

        let helperFolder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: helperFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: helperFolder) }
        let helper = helperFolder.appendingPathComponent("mock-helper")
        let fixture = """
        #!/usr/bin/env python3
        import json, sys, threading, time
        def delayed_reply(identifier):
            time.sleep(.75)
            print(json.dumps({"id":identifier,"result":"late read"}),flush=True)
        for line in sys.stdin:
            request=json.loads(line)
            if request.get("method") in ("initialize", "ping"):
                print(json.dumps({"id":request["id"],"result":"ok"}),flush=True)
            elif request.get("method") == "thread/items/list":
                threading.Thread(target=delayed_reply,args=(request["id"],),daemon=True).start()
            elif request.get("method") == "fail":
                print(json.dumps({"localEvent":"serverExited","reason":"Fixture transport stopped for a known reason"}),flush=True)
                break
        """
        try fixture.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let relay = Relay(helper: helper, codex: "fixture", requestTimeout: .milliseconds(500))
        try await relay.start()
        let connection = relay.connectionID
        var orphanedReply = false
        relay.onEvent = { orphanedReply = orphanedReply || $0["result"] as? String == "late read" }
        do {
            _ = try await relay.local("list")
            preconditionFailure("Expected read-only request timeout")
        } catch { precondition(error.localizedDescription.contains("Local artifact read timed out")) }
        precondition(relay.connectionID == connection)
        for method in ["thread/list", "thread/turns/list", "thread/items/list", "thread/images/read", "account/rateLimits/read"] {
            do {
                _ = try await relay.request(method)
                preconditionFailure("Expected read-only server request timeout")
            } catch { precondition(error.localizedDescription.contains("Server read timed out")) }
            precondition(relay.connectionID == connection)
        }
        for refreshToken in [false, true] {
            do {
                _ = try await relay.request("account/read", ["refreshToken": refreshToken])
                preconditionFailure("Expected account request timeout")
            } catch { precondition(error.localizedDescription.contains("Server read timed out")) }
            precondition(relay.connectionID == connection)
        }
        precondition(!orphanedReply, "A late response must not appear as a notification")
        let ping = try await relay.request("ping") as? String
        precondition(ping == "ok")
        do {
            _ = try await relay.local("write")
            preconditionFailure("Expected uncertain local write timeout")
        } catch { precondition(relay.connectionID == nil) }
        print("Read-only local/server timeouts preserved development connection; uncertain write disconnected")
        try await relay.start()
        do {
            _ = try await relay.request("turn/start")
            preconditionFailure("Expected uncertain development submission timeout")
        } catch { precondition(relay.connectionID == nil) }
        try await relay.start()
        var reason: String?
        relay.onEvent = { reason = $0["reason"] as? String }
        do {
            _ = try await relay.request("fail")
            preconditionFailure("Expected helper failure")
        } catch {
            precondition(error.localizedDescription.contains("Fixture transport stopped for a known reason"))
        }
        precondition(relay.connectionID == nil && reason == "Fixture transport stopped for a known reason")
        print("Explicit helper failure reaches the pending request and connection status")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProjectStoreWriter(location: directory)
        var project = Project(name: "Snapshot", root: directory.path)
        for index in 0..<100 {
            project.events.append("Event \(index)")
            store.save([project]) { error in preconditionFailure(error.localizedDescription) }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.flush { continuation.resume() }
        }
        precondition(ProjectStore.load(from: directory).first?.events == project.events)
        let firstPumped = DispatchSemaphore(value: 0)
        let releasePump = DispatchSemaphore(value: 0)
        let pumpFinished = DispatchSemaphore(value: 0)
        let pumpCount = 80
        var completedPumpWrites = 0
        func pumpSnapshot(_ number: Int) {
            var snapshot = project
            snapshot.name = "Pumped snapshot \(number)"
            store.save([snapshot], onSuccess: {
                completedPumpWrites += 1
                if number == 0 {
                    firstPumped.signal()
                    _ = releasePump.wait(timeout: .now() + 5)
                }
                if number + 1 < pumpCount { pumpSnapshot(number + 1) }
                else { pumpFinished.signal() }
            }) { error in preconditionFailure(error.localizedDescription) }
        }
        pumpSnapshot(0)
        let pumpReady = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: firstPumped.wait(timeout: .now() + 5) == .success)
            }
        }
        precondition(pumpReady)
        let writesAtFlush = await withCheckedContinuation { (continuation: CheckedContinuation<Int, Never>) in
            store.flushProjects { result in
                if case .failure(let error) = result { preconditionFailure(error.localizedDescription) }
                continuation.resume(returning: completedPumpWrites)
            }
            releasePump.signal()
        }
        precondition(writesAtFlush < pumpCount, "Explicit flush starved behind every continuously queued snapshot")
        let pumpDone = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: pumpFinished.wait(timeout: .now() + 10) == .success)
            }
        }
        precondition(pumpDone)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in store.flush { continuation.resume() } }
        precondition(ProjectStore.load(from: directory).first?.name == "Pumped snapshot \(pumpCount - 1)")
        print("Private-state flush completed after \(writesAtFlush) writes while another producer queued \(pumpCount) snapshots")
        let blocked = directory.appendingPathComponent("blocked-store")
        try Data("not a directory".utf8).write(to: blocked)
        let failingWriter = ProjectStoreWriter(location: blocked)
        failingWriter.save([project]) { _ in }
        let failed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            failingWriter.flushProjects { result in
                if case .failure = result { continuation.resume(returning: true) }
                else { continuation.resume(returning: false) }
            }
        }
        precondition(failed, "A failed durable write must prevent development submission")
        print("Coalesced project-store ordering and final flush checks passed")
    }

    /// Drive a real pipe faster than a deliberately busy event consumer can drain it.
    @MainActor static func checkSustainedDelivery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let helper = directory.appendingPathComponent("sustained-helper")
        let fixture = """
        #!/usr/bin/env python3
        import json, sys, time
        def emit(**frame):
            print(json.dumps(frame), flush=True)
        for line in sys.stdin:
            request = json.loads(line)
            method = request.get("method")
            if method == "initialize":
                emit(id=request["id"], result="ok")
            elif method == "burst":
                for index in range(24000):
                    if index == 12000:
                        emit(id=700, method="item/commandExecution/requestApproval")
                        emit(id=request["id"], result="accepted")
                    emit(method="fixture/event", sequence=index, payload="x" * 4096)
                    if index % 24 == 23:
                        time.sleep(.004)
                emit(method="turn/completed", sent=time.clock_gettime(time.CLOCK_MONOTONIC))
                break
        """
        try fixture.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let relay = Relay(helper: helper, codex: "fixture")
        defer {
            relay.onEvent = nil
            relay.stop()
        }
        try await relay.start()
        var received = 0
        var approvals = 0
        var terminals = 0
        var exits = 0
        var peakIncoming = 0
        var terminalLatency = 0.0
        var maximumHeartbeat = 0.0
        relay.onEvent = { event in
            peakIncoming = max(peakIncoming, relay.queuedFrameCount + 1)
            switch event["method"] as? String {
            case "fixture/event":
                precondition(event["sequence"] as? Int == received)
                received += 1
                let deadline = ProcessInfo.processInfo.systemUptime + 0.0005
                while ProcessInfo.processInfo.systemUptime < deadline {}
            case "item/commandExecution/requestApproval":
                precondition(received == 12000 && event["id"] as? Int == 700)
                approvals += 1
            case "turn/completed":
                precondition(received == 24000 && approvals == 1)
                terminals += 1
                terminalLatency = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000 - (event["sent"] as! Double)
            default:
                precondition(event["localEvent"] as? String == "serverExited" && terminals == 1)
                exits += 1
            }
        }
        let start = ProcessInfo.processInfo.systemUptime
        let heartbeat = Task {
            var previous = start
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(10)) }
                catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                maximumHeartbeat = max(maximumHeartbeat, now - previous)
                previous = now
            }
        }
        defer { heartbeat.cancel() }
        let reply = try await relay.request("burst") as? String
        precondition(reply == "accepted" && received >= 12000 && terminals == 0)
        while exits == 0 && ProcessInfo.processInfo.systemUptime - start < 40 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(received == 24000 && approvals == 1 && terminals == 1 && exits == 1)
        precondition(peakIncoming <= 20, "Sustained pipe reads queued more than one fixture batch")
        print(String(format: "Sustained relay: %d ordered events, peak queue %d, terminal %.1f ms, max heartbeat %.1f ms, total %.2f s",
                     received, peakIncoming, terminalLatency * 1000, maximumHeartbeat * 1000,
                     ProcessInfo.processInfo.systemUptime - start))
    }

}

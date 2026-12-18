// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import MessengerCore
import RNSKit
import Testing

/// A process of `tools/propagation_e2e_peer.py` that speaks JSON lines.
private final class HarnessProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let lock = NSLock()
    private var events: [[String: Any]] = []
    private var buffer = Data()

    /// Starts the harness with `arguments` after the script path.
    init(python: String, arguments: [String]) throws {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/propagation_e2e_peer.py")
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [script.path] + arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self, !chunk.isEmpty else { return }
            self.lock.withLock {
                self.buffer.append(chunk)
                while let newline = self.buffer.firstIndex(of: 0x0A) {
                    let line = self.buffer[self.buffer.startIndex ..< newline]
                    self.buffer.removeSubrange(self.buffer.startIndex ... newline)
                    if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                        self.events.append(object)
                    }
                }
            }
        }
        try process.run()
    }

    /// Sends one command.
    func send(_ command: [String: Any]) throws {
        var line = try JSONSerialization.data(withJSONObject: command)
        line.append(0x0A)
        input.fileHandleForWriting.write(line)
    }

    /// The events named `name` received so far.
    func all(_ name: String) -> [[String: Any]] {
        lock.withLock { events.filter { ($0["event"] as? String) == name } }
    }

    /// Waits for the first event named `name` that matches, and removes it.
    func next(_ name: String, timeout: TimeInterval = 90, where matches: @escaping ([String: Any]) -> Bool = { _ in true }) async throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let found: [String: Any]? = lock.withLock {
                guard let index = events.firstIndex(where: { ($0["event"] as? String) == name && matches($0) }) else { return nil }
                return events.remove(at: index)
            }
            if let found { return found }
            if let error = lock.withLock({ events.first { ($0["event"] as? String) == "error" } }) {
                Issue.record("harness error: \(error["message"] ?? "")")
                lock.withLock { events.removeAll { ($0["event"] as? String) == "error" } }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw HarnessError.timeout(name)
    }

    /// Asks the harness to quit and waits for it.
    func quit() {
        try? send(["cmd": "quit"])
        try? input.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(15)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if process.isRunning {
            process.terminate()
        }
    }

    enum HarnessError: Error {
        case timeout(String)
    }
}

/// Numbered lines truncated to `size` bytes, as the harness builds them.
private func harnessText(_ size: Int) -> String {
    var text = ""
    var index = 0
    while text.utf8.count < size {
        text += String(format: "%05d The quick brown fox jumps over the lazy dog on Reticulum.\n", index)
        index += 1
    }
    return String(decoding: Data(text.utf8).prefix(size), as: UTF8.self)
}

/// Hexadecimal SHA-256 of a text.
private func sha256(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}

/// Offline delivery against a real propagation node (`lxmd`, LXMF 1.3.2) and a Python LXMF
/// peer. Runs when `RNSKIT_INTEROP_PYTHON` names a Python with RNS 1.6.2 and LXMF 1.3.2 whose
/// directory also holds `lxmd`.
@Suite("Offline delivery against lxmd", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RNSKIT_INTEROP_PYTHON"] != nil))
struct PropagationInteropTests {
    @Test("Deposits, downloads and long DIRECT messages work with lxmd and a Python peer", .timeLimit(.minutes(25)))
    func endToEnd() async throws {
        let python = try #require(ProcessInfo.processInfo.environment["RNSKIT_INTEROP_PYTHON"])
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("rnskit-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer {
            if ProcessInfo.processInfo.environment["E2E_KEEP"] == nil {
                try? FileManager.default.removeItem(at: work)
            } else {
                print("E2E work directory: \(work.path)")
            }
        }
        let port = UInt16.random(in: 42_000 ... 48_000)
        let identityFile = work.appendingPathComponent("peer-identity").path

        // The propagation node; it announces itself 10 s after it starts.
        let node = try HarnessProcess(python: python, arguments: ["node", "--port", "\(port)", "--dir", work.appendingPathComponent("node").path])
        defer { node.quit() }
        let nodeHash = try #require((try await node.next("ready", timeout: 60))["node"] as? String)
        let relay = try #require(Data(hex: nodeHash))

        var configuration = EngineConfiguration()
        configuration.announceDelay = 0.5
        configuration.proofTimeout = 3
        configuration.pathTimeout = 15
        configuration.pathRequestRetryTimes = [15, 3 * 15]
        configuration.pathRequestBackoff = 4 * 15
        configuration.pathRequestGate = 15
        configuration.linkEstablishmentTimeout = 5
        configuration.syncBatchSize = 2
        configuration.silenceTimeout = 0
        let logHandler: (@Sendable (String) -> Void)?
        if ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil {
            logHandler = { line in print("LOG \(line)") }
        } else {
            logHandler = nil
        }
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, logHandler: logHandler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Swift E2E", knownPeers: [])
        defer { Task { await engine.stop() } }
        // lxmd announces once its deferred start-up jobs ran and its destination stamp is
        // generated in Python, which takes a few minutes.
        #expect(await eventually(timeout: 360) { events.relaysHeard.contains { $0.destination == relay } })
        #expect(await eventually { events.relaySelections.last??.destination == relay })

        // The Python peer comes online and announces.
        var peer = try HarnessProcess(python: python, arguments: [
            "peer", "--port", "\(port)", "--dir", work.appendingPathComponent("peer").path,
            "--identity", identityFile, "--node", nodeHash,
        ])
        let ready = try await peer.next("ready", timeout: 60)
        let peerHash = try #require((ready["lxmf_hash"] as? String).flatMap { Data(hex: $0) })
        try peer.send(["cmd": "announce"])
        // The Python peer first generates its destination stamp, which takes minutes while lxmd
        // generates its own on the same machine.
        try #require(await eventually(timeout: 480) { events.peers.contains { $0.destination == peerHash } })
        // The peer started after our first announce: announce again so it can check our signatures.
        await engine.announce()
        try await Task.sleep(for: .seconds(3))

        // 1. A long DIRECT message from the engine to the peer.
        let longOut = harnessText(6000)
        let directID = UUID()
        await engine.send(id: directID, to: peerHash, content: longOut)
        #expect(await eventually(timeout: 60) { events.outbound(directID).contains(where: isDelivered) })
        let directIn = try await peer.next("lxmf_received") { ($0["content_sha256"] as? String) == sha256(longOut) }
        #expect(directIn["method"] as? String == "direct")
        #expect(directIn["signature_validated"] as? Bool == true)

        // 2. A long DIRECT message from the peer to the engine.
        try peer.send(["cmd": "send", "destination": TestKeys.engine.destinationHash(for: .lxmfDelivery).hex, "content_length": 7000, "method": "direct"])
        let longIn = harnessText(7000)
        #expect(await eventually(timeout: 90) { events.received.contains { $0.content == longIn } })
        let receivedDirect = events.received.first { $0.content == longIn }
        #expect(receivedDirect?.route == .direct)
        #expect(receivedDirect?.signature == .valid)

        // 3. The peer deposits two messages for the engine on the node; the engine downloads
        // them in batches of two and leaves nothing behind.
        try peer.send(["cmd": "send", "destination": TestKeys.engine.destinationHash(for: .lxmfDelivery).hex, "content_length": 300, "method": "propagated"])
        try peer.send(["cmd": "send", "destination": TestKeys.engine.destinationHash(for: .lxmfDelivery).hex, "content_length": 2500, "method": "propagated"])
        let shortProp = harnessText(300)
        let longProp = harnessText(2500)
        var found = false
        for _ in 0 ..< 12 where !found {
            try await Task.sleep(for: .seconds(5))
            await engine.checkForMessages()
            found = await eventually(timeout: 20) {
                let received = events.received
                return received.contains { $0.content == shortProp } && received.contains { $0.content == longProp }
            }
        }
        #expect(found)
        for content in [shortProp, longProp] {
            let message = events.received.first { $0.content == content }
            #expect(message?.route == .propagated)
            #expect(message?.signature == .valid)
        }
        // Let the check that brought them finish before counting.
        #expect(await eventually(timeout: 30) {
            if case .finished? = events.inboxSync.last { return true } else { return false }
        })
        let finishedBefore = events.inboxSync.filter { if case .finished = $0 { return true } else { return false } }.count
        await engine.checkForMessages()
        #expect(await eventually(timeout: 30) {
            events.inboxSync.filter { if case .finished = $0 { return true } else { return false } }.count > finishedBefore
        })
        if case .finished(_, let downloaded)? = events.inboxSync.last {
            #expect(downloaded == 0)
        } else {
            Issue.record("expected a finished check, got \(String(describing: events.inboxSync.last))")
        }

        // 4. The peer goes offline; the engine stores a short and a long message on the node.
        peer.quit()
        let shortOff = "Stored for you while you were away."
        let longOff = harnessText(5000)
        let shortID = UUID()
        let longID = UUID()
        await engine.send(id: shortID, to: peerHash, content: shortOff)
        await engine.send(id: longID, to: peerHash, content: longOff)
        #expect(await eventually(timeout: 180) {
            events.outbound(shortID).contains(where: isStored) && events.outbound(longID).contains(where: isStored)
        })
        #expect(events.outbound(longID).contains(.sendingToRelay(node: relay)))

        // 5. The peer comes back, with its storage (and its ratchet keys), and downloads both.
        peer = try HarnessProcess(python: python, arguments: [
            "peer", "--port", "\(port)", "--dir", work.appendingPathComponent("peer").path,
            "--identity", identityFile, "--node", nodeHash,
        ])
        defer { peer.quit() }
        _ = try await peer.next("ready", timeout: 60)
        try peer.send(["cmd": "sync"])
        let done = try await peer.next("sync_done", timeout: 150)
        #expect(done["result"] as? Int == 2)
        for content in [shortOff, longOff] {
            let message = try await peer.next("lxmf_received", timeout: 30) { ($0["content_sha256"] as? String) == sha256(content) }
            #expect(message["signature_validated"] as? Bool == true)
        }
        await engine.stop()
    }
}

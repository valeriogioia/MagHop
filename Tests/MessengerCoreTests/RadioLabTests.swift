// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

/// Our engine and radio driver against the Python reference with its own radio driver, in real time,
/// over the two radios of `tools/radio_lab.py`.
///
/// Runs when `RADIO_LAB_PYTHON` names a Python with RNS and LXMF. `RADIO_LAB` lists the cases as
/// spreading factor and percent of lost frames, "8:0,10:0,8:10,10:10" when it is not set.
@Suite("Radio against the Python reference", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RADIO_LAB_PYTHON"] != nil))
struct RadioLabTests {
    /// A program whose lines are kept.
    private final class Program: @unchecked Sendable {
        private let process = Process()
        private let lock = NSLock()
        private let name: String
        private let start = Date()
        private var text = ""

        /// Starts a script of `tools/`.
        init(_ python: String, _ script: String, _ arguments: [String]) throws {
            name = script
            let tools = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tools")
            process.executableURL = URL(fileURLWithPath: python)
            process.arguments = ["-B", tools.appendingPathComponent(script).path] + arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    // The program ended: without this the handler is called again and again.
                    handle.readabilityHandler = nil
                    return
                }
                guard let self else { return }
                lock.withLock { self.text += String(decoding: data, as: UTF8.self) }
            }
            try process.run()
        }

        /// The complete lines so far.
        var lines: [String] { lock.withLock { text.split(separator: "\n").map(String.init) } }

        /// Ends the program.
        func quit() {
            guard process.isRunning else { return }
            process.terminate()
            process.waitUntilExit()
        }
    }

    /// The cases to run.
    private static let cases: [(factor: UInt8, loss: Int)] = {
        (ProcessInfo.processInfo.environment["RADIO_LAB"] ?? "8:0,10:0,8:10,10:10").split(separator: ",").compactMap { part in
            let values = part.split(separator: ":").compactMap { Int($0) }
            return values.count == 2 ? (UInt8(values[0]), values[1]) : nil
        }
    }()

    /// Waits up to `seconds` for something, and says how long it took.
    private func wait(_ what: String, _ seconds: Double, until condition: () async -> Bool) async {
        let start = Date()
        while Date().timeIntervalSince(start) < seconds {
            if await condition() {
                print(String(format: "LAB %@ after %.1f s", what, Date().timeIntervalSince(start)))
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        print("LAB \(what) NEVER")
        Issue.record("\(what) did not happen within \(seconds) s")
    }

    /// Announces, short and long texts, files and their confirmations, both ways.
    @Test(arguments: cases) func talksToTheReference(factor: UInt8, loss: Int) async throws {
        let python = try #require(ProcessInfo.processInfo.environment["RADIO_LAB_PYTHON"])
        print("LAB case SF\(factor), \(loss) % of the frames lost")
        let work = try TemporaryDirectory()
        // 10 % of an hour, so that the airtime limit is not what is measured.
        let settings = RNodeSettings(frequency: 869_525_000, bandwidth: 125_000, txPower: 14, spreadingFactor: factor, codingRate: 5)
        let config = work.url.appendingPathComponent("rns")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try Data("""
        [reticulum]
          enable_transport = no
          share_instance = no
          panic_on_interface_error = no
        [interfaces]
          [[Radio]]
            type = RNodeInterface
            enabled = yes
            port = tcp://127.0.0.1
            frequency = \(settings.frequency)
            bandwidth = \(settings.bandwidth)
            txpower = \(settings.txPower)
            spreadingfactor = \(factor)
            codingrate = 5
        """.utf8).write(to: config.appendingPathComponent("config"))
        let commands = work.url.appendingPathComponent("commands")
        try Data().write(to: commands)
        let radios = try Program(python, "radio_lab.py", ["--loss", "\(loss)", "--seed", "\(factor)"])
        defer { radios.quit() }
        await wait("the radios are ready", 15) { radios.lines.contains { $0.contains("ready") } }
        let peer = try Program(python, "lxmf_test_peer.py", [
            "--rnsconfig", config.path, "--storage", work.url.appendingPathComponent("storage").path, "--commands", commands.path,
        ])
        defer {
            peer.quit()
            for line in peer.lines { print("PEER \(line)") }
            for line in radios.lines { print("AIR \(line)") }
        }

        // It must hear our announce, or it cannot check our first signature.
        await wait("their radio is on", 60) { peer.lines.contains { $0.contains("ANNOUNCED") } }

        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, logHandler: { print("LOG \($0)") }
        )
        let events = EventLog(engine.events())
        await engine.core.start(servers: [], displayName: "Radio", knownPeers: [])
        let radio = RadioConnection(settings: settings, transport: TCPRadioTransport(host: "127.0.0.1", port: 17_633))
        _ = await engine.core.useRadio(radio, store: RadioStore())
        await wait("our radio is on", 30) { await engine.core.isRadioReady }
        // The reference first works out a stamp for its announce, which takes up to some minutes.
        await wait("their announce arrives", 600) { !events.peers.isEmpty }
        let them = try #require(events.peers.first).destination
        await engine.setKnownContacts([them])
        let ours = TestKeys.engine.destinationHash(for: .lxmfDelivery)

        /// Gives the reference a command.
        func tell(_ line: String) throws {
            let handle = try FileHandle(forWritingTo: commands)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
            try handle.close()
        }
        /// Whether one of our messages was confirmed.
        func isDelivered(_ id: UUID) -> Bool {
            events.outbound(id).contains { if case .delivered = $0 { true } else { false } }
        }
        /// Lines of the reference with all of these words.
        func peerSaid(_ words: String...) -> Int {
            peer.lines.count { line in words.allSatisfy { line.contains($0) } }
        }
        let patience: Double = (factor > 8 ? 300 : 150) * (loss > 0 ? 2 : 1)
        /// Sends one of ours and waits for the confirmation.
        func send(_ what: String, _ text: String, _ file: Data? = nil) async {
            let id = UUID()
            let time = Date()
            if let file {
                await engine.setRadioChoice(settings, for: id)
                await engine.core.send(
                    id: id, to: them, content: text, sentAt: time, retryUntil: time.addingTimeInterval(7200),
                    attachments: LXMFAttachmentFields(files: [.init(name: "a.bin", data: file)])
                )
            } else {
                await engine.send(id: id, to: them, content: text, sentAt: time, retryUntil: time.addingTimeInterval(7200))
            }
            await wait("ours, \(what), is confirmed", patience) { isDelivered(id) }
            #expect(peerSaid("RECEIVED", text.prefix(20).description) >= 1)
            // Our announce can be lost too, and then the first signature cannot be checked yet.
            if loss == 0 { #expect(peerSaid("RECEIVED", "signature_validated=True", text.prefix(20).description) >= 1) }
        }

        await send("a short text", "Ours, short")
        try tell("send opportunistic \(ours.hex) Theirs, short")
        await wait("theirs, a short text, arrives", patience) { events.received.contains { $0.content == "Theirs, short" && $0.signature == .valid } }
        await wait("theirs, a short text, is confirmed", patience) { peerSaid("DELIVERED method=OPPORTUNISTIC") == 1 }

        await send("a long text", "Ours, long " + String((0 ..< 2000).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! }))
        let long = "Theirs, long " + String((0 ..< 1500).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        try tell("send direct \(ours.hex) \(long)")
        await wait("theirs, a long text, arrives", patience) { events.received.contains { $0.content == long && $0.signature == .valid } }
        await wait("theirs, a long text, is confirmed", patience) { peerSaid("DELIVERED method=DIRECT") == 1 }

        let file = Data((0 ..< 3000).map { _ in UInt8.random(in: 0 ... 255) })
        await send("a file of 3 KB", "Ours, a file", file)
        #expect(peerSaid("Ours, a file", "3000B") >= 1)
        let theirs = work.url.appendingPathComponent("b.bin")
        try file.write(to: theirs)
        // The long text may have failed where frames are lost.
        let confirmed = peerSaid("DELIVERED method=DIRECT")
        try tell("sendfile \(ours.hex) \(theirs.path)")
        await wait("theirs, a file of 3 KB, arrives", patience) { events.received.contains { $0.attachments.files.first?.data == file } }
        await wait("theirs, a file of 3 KB, is confirmed", patience) { peerSaid("DELIVERED method=DIRECT") > confirmed }
        await engine.stop()
    }
}

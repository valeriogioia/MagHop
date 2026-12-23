// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

/// The Python interpreter with RNS 1.6.2 and LXMF 1.3.2 that runs
/// `tools/link_interop_peer.py`, from the `RNSKIT_INTEROP_PYTHON` environment
/// variable. The interoperability tests run only when it is set.
let interopPython = ProcessInfo.processInfo.environment["RNSKIT_INTEROP_PYTHON"]

/// The data of a size and kind, as `make_data` in the Python peer makes it.
func interopData(size: Int, kind: String) -> Data {
    if kind == "text" {
        var text = Data()
        var index = 0
        while text.count < size {
            text.append(Data((String(format: "%05d", index) + " The quick brown fox jumps over the lazy dog on Reticulum.\n").utf8))
            index += 1
        }
        return text.prefix(size)
    }
    var out = Data()
    var counter = 0
    while out.count < size {
        out.append(Data(SHA256Digest.of(Data("interop:\(size):\(counter)".utf8))))
        counter += 1
    }
    return out.prefix(size)
}

/// SHA-256 without importing CryptoKit in every helper.
enum SHA256Digest {
    /// The digest of `data`.
    static func of(_ data: Data) -> Data {
        RNSHash.full(data)
    }
}

/// The Python peer: a child process that prints JSON events and reads JSON commands.
final class PythonPeer: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let lock = NSLock()
    private var events: [[String: Any]] = []
    private var buffer = Data()

    /// Starts the peer on a local TCP port, with extra command-line arguments.
    init(python: String, port: UInt16, arguments: [String] = []) throws {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/link_interop_peer.py")
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [script.path, "--port", String(port)] + arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self, !chunk.isEmpty else { return }
            self.lock.lock()
            self.buffer.append(chunk)
            while let newline = self.buffer.firstIndex(of: 0x0A) {
                let line = self.buffer[self.buffer.startIndex ..< newline]
                self.buffer.removeSubrange(self.buffer.startIndex ... newline)
                if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                    self.events.append(object)
                }
            }
            self.lock.unlock()
        }
        try process.run()
    }

    /// Sends one command.
    func send(_ command: [String: Any]) throws {
        var line = try JSONSerialization.data(withJSONObject: command)
        line.append(0x0A)
        input.fileHandleForWriting.write(line)
    }

    /// Removes and returns the first event that matches, and the first error event, if any.
    private func take(_ name: String, where matches: ([String: Any]) -> Bool) -> (event: [String: Any]?, error: String?) {
        lock.withLock {
            let error = events.first { ($0["event"] as? String) == "error" }?["message"] as? String
            guard let index = events.firstIndex(where: { ($0["event"] as? String) == name && matches($0) }) else {
                return (nil, error)
            }
            return (events.remove(at: index), error)
        }
    }

    /// Waits for an event that matches, and removes it from the queue.
    func next(_ name: String, timeout: TimeInterval = 60, where matches: @escaping ([String: Any]) -> Bool = { _ in true }) async throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(timeout)
        var reported = false
        while Date() < deadline {
            let (event, error) = take(name, where: matches)
            if let event { return event }
            if let error, !reported {
                Issue.record("Python peer error: \(error)")
                reported = true
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw InteropError.timeout("Python event \(name)")
    }

    /// Stops the peer.
    func stop() {
        try? send(["cmd": "quit"])
        output.fileHandleForReading.readabilityHandler = nil
        if process.isRunning {
            process.terminate()
        }
    }
}

/// Failures of the interoperability harness.
enum InteropError: Error, CustomStringConvertible {
    case timeout(String)
    case missing(String)

    var description: String {
        switch self {
        case .timeout(let what): return "timed out waiting for \(what)"
        case .missing(let what): return "missing \(what)"
        }
    }
}

/// Our end: outbound links, an LXMF delivery responder, and the TCP connection to the peer.
actor InteropNode {
    let interface: TCPClientInterface
    let identity: Identity
    var responder: LinkResponder
    var initiators: [Data: LinkInitiator] = [:]
    var initiatorEvents: [Data: [LinkInitiator.Event]] = [:]
    var responderEvents: [LinkResponder.Event] = []
    var responderTransfers: [LinkTransferEvent] = []
    /// Announces heard, in order.
    var announces: [Packet] = []
    var connected = false

    /// The MTU our links ask for, and the largest one our responder confirms.
    let mtu: Int

    init(port: UInt16, identity: Identity, mtu: Int = LinkRequest.defaultMTU) {
        interface = TCPClientInterface(host: "127.0.0.1", port: port)
        self.identity = identity
        self.mtu = mtu
        responder = LinkResponder(identity: identity, maximumMTU: mtu, rejectResources: false)
    }

    /// Connects and starts reading frames and running timers.
    func start() {
        let stream = interface.start()
        Task { [weak self] in
            for await event in stream {
                guard let self else { return }
                switch event {
                case .state(let state):
                    await self.setConnected(state == .connected)
                case .frame(let frame):
                    await self.handle(frame)
                }
            }
        }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self else { return }
                await self.tick()
            }
        }
    }

    /// Records the connection state.
    func setConnected(_ value: Bool) {
        connected = value
    }

    /// Sends raw packets in order.
    func transmit(_ packets: [Data]) async {
        for packet in packets {
            try? await interface.send(packet: packet)
        }
    }

    /// Handles one received frame.
    func handle(_ frame: Data) async {
        guard let packet = try? Packet(raw: frame) else { return }
        let now = Date()
        if packet.packetType == .announce {
            announces.append(packet)
            return
        }
        if packet.destinationType == .link, var link = initiators[packet.destinationHash] {
            let output = link.receive(packet, at: now)
            initiators[packet.destinationHash] = link
            initiatorEvents[packet.destinationHash, default: []] += output.events
            await transmit(output.packets)
            return
        }
        let output = responder.receive(packet, at: now)
        responderEvents += output.events
        responderTransfers += output.transfers
        await transmit(output.packets)
    }

    /// Runs the timers of every link.
    func tick() async {
        let now = Date()
        for (linkID, var link) in initiators {
            let output = link.tick(at: now)
            initiators[linkID] = link
            initiatorEvents[linkID, default: []] += output.events
            await transmit(output.packets)
        }
        let output = responder.tick(at: now)
        responderEvents += output.events
        responderTransfers += output.transfers
        await transmit(output.packets)
    }

    /// Opens a link and waits until it is established.
    func open(
        destinationHash: Data,
        publicKey: Data,
        nextHop: Data? = nil,
        configuration: LinkTransfers.Configuration = LinkTransfers.Configuration()
    ) async throws -> Data {
        let link = try await LinkInitiator.open(
            destinationHash: destinationHash, destinationPublicKey: publicKey, linkCost: nil,
            nextHop: nextHop, hops: nextHop == nil ? 1 : 2, mtu: mtu, configuration: configuration
        )
        initiators[link.linkID] = link
        await transmit([link.requestPacket])
        try await wait("link establishment") { node in
            node.initiators[link.linkID]?.isActive == true
        }
        return link.linkID
    }

    /// Runs an operation on an outbound link and sends its packets.
    func with<T: Sendable>(_ linkID: Data, _ body: (inout LinkInitiator) throws -> (T, LinkInitiator.Output)) async throws -> T {
        guard var link = initiators[linkID] else { throw InteropError.missing("link \(linkID.hex)") }
        let (value, output) = try body(&link)
        initiators[linkID] = link
        initiatorEvents[linkID, default: []] += output.events
        await transmit(output.packets)
        return value
    }

    /// Waits until a condition on the node holds.
    func wait(_ what: String, timeout: TimeInterval = 60, until condition: @Sendable (isolated InteropNode) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition(self) { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw InteropError.timeout(what)
    }

    /// The transfer events of an outbound link.
    func transfers(_ linkID: Data) -> [LinkTransfers.Event] {
        (initiatorEvents[linkID] ?? []).compactMap { event in
            if case .transfer(let inner) = event { return inner }
            return nil
        }
    }

    /// Stops the connection.
    func stop() {
        interface.stop()
    }
}

@Suite("Interoperability with Python RNS and LXMF", .serialized, .enabled(if: interopPython != nil))
struct LinkInteropTests {
    /// Starts the peer and our node, connected to each other, or both to a private rnsd.
    func start(throughRnsd: Bool = false, mtu: Int = LinkRequest.defaultMTU) async throws -> (PythonPeer, InteropNode, [String: Any]) {
        var port = UInt16.random(in: 42_000 ..< 52_000)
        // Leave 47300-47320 to other jobs that share the test Mac.
        while (47_300 ... 47_320).contains(port) { port = UInt16.random(in: 42_000 ..< 52_000) }
        let peer = try PythonPeer(python: try #require(interopPython), port: port, arguments: throughRnsd ? ["--rnsd"] : [])
        let ready = try await peer.next("ready", timeout: 30)
        let node = InteropNode(port: port, identity: Identity(), mtu: mtu)
        // The server may need a moment to listen.
        try await Task.sleep(nanoseconds: 500_000_000)
        await node.start()
        try await node.wait("TCP connection", timeout: 20) { $0.connected }
        return (peer, node, ready)
    }

    /// A hexadecimal field of an event.
    func hexField(_ event: [String: Any], _ key: String) throws -> Data {
        guard let text = event[key] as? String, let data = Data(hex: text) else { throw InteropError.missing(key) }
        return data
    }

    @Test("Link, requests, and responses in packets and resources", .timeLimit(.minutes(3)))
    func requests() async throws {
        let (peer, node, ready) = try await start()
        defer { peer.stop() }
        let linkID = try await node.open(destinationHash: hexField(ready, "destination_hash"), publicKey: hexField(ready, "public_key"))
        _ = try await peer.next("link_established") { ($0["link_id"] as? String) == linkID.hex }

        // A request and response in single packets.
        let data: MsgPackValue = .map([MsgPackPair(key: .string("hello"), value: .string("ciao")), MsgPackPair(key: .string("n"), value: .int(7))])
        let echoID = try await node.with(linkID) { link in
            let sent = try link.request(path: "/echo", data: data)
            return (sent.requestID, sent.output)
        }
        try await node.wait("echo response") { node in
            node.transfers(linkID).contains(.response(requestID: echoID, response: data, metadata: nil))
        }

        // Responses of 5 kB and 200 kB as resources, random and compressible.
        for (size, kind) in [(5_000, "random"), (200_000, "random"), (200_000, "text")] {
            let request: MsgPackValue = .map([MsgPackPair(key: .string("size"), value: .int(Int64(size))), MsgPackPair(key: .string("kind"), value: .string(kind))])
            let requestID = try await node.with(linkID) { link in
                let sent = try link.request(path: "/big", data: request, timeout: 120)
                return (sent.requestID, sent.output)
            }
            let expected = interopData(size: size, kind: kind)
            try await node.wait("response of \(size) bytes", timeout: 120) { node in
                node.transfers(linkID).contains(.response(requestID: requestID, response: .binary(expected), metadata: nil))
            }
        }

        // A request too large for one packet goes as a resource.
        let bigData = interopData(size: 3_000, kind: "random")
        let bigID = try await node.with(linkID) { link in
            let sent = try link.request(path: "/echo", data: .binary(bigData), timeout: 60)
            return (sent.requestID, sent.output)
        }
        try await node.wait("echo of a resource request") { node in
            node.transfers(linkID).contains(.response(requestID: bigID, response: .binary(bigData), metadata: nil))
        }

        // A data packet is proved by the peer.
        let packetHash = try await node.with(linkID) { link in
            let sent = try link.send(Data("ping".utf8))
            return (sent.packetHash, sent.output)
        }
        _ = try await peer.next("packet")
        try await node.wait("packet proof") { $0.transfers(linkID).contains(.packetDelivered(packetHash: packetHash)) }

        _ = try await node.with(linkID) { link in ((), link.close()) }
        _ = try await peer.next("link_closed") { ($0["link_id"] as? String) == linkID.hex }
        await node.stop()
    }

    @Test("Resources of 5 kB and 200 kB in both directions", .timeLimit(.minutes(3)))
    func resources() async throws {
        let (peer, node, ready) = try await start()
        defer { peer.stop() }
        let linkID = try await node.open(destinationHash: hexField(ready, "destination_hash"), publicKey: hexField(ready, "public_key"))
        _ = try await peer.next("link_established")

        for size in [5_000, 200_000] {
            // From us to Python.
            let data = interopData(size: size, kind: "random")
            let hash = try await node.with(linkID) { link in
                let sent = try link.sendResource(data, metadata: .map([MsgPackPair(key: .string("name"), value: .string("blob.bin"))]))
                return (sent.hash, sent.output)
            }
            let received = try await peer.next("resource_received", timeout: 120)
            #expect(received["sha256"] as? String == RNSHash.full(data).hex)
            #expect(received["size"] as? Int == size)
            #expect((received["metadata"] as? [String: Any])?["name"] as? String == "blob.bin")
            try await node.wait("proof of our resource", timeout: 30) { $0.transfers(linkID).contains(.resourceSent(hash: hash)) }

            // From Python to us.
            try peer.send(["cmd": "send_resource", "size": size, "kind": "random"])
            let sending = try await peer.next("resource_sending")
            #expect(sending["sha256"] as? String == RNSHash.full(data).hex)
            try await node.wait("Python's resource of \(size) bytes", timeout: 120) { node in
                node.transfers(linkID).contains { event in
                    if case .resourceReceived(let resource) = event { return resource.data == data }
                    return false
                }
            }
            let sent = try await peer.next("resource_sent", timeout: 30)
            #expect(sent["status"] as? Int == 6)
        }
        await node.stop()
    }

    @Test("Long LXMF messages delivered directly in both directions", .timeLimit(.minutes(3)),
          arguments: [LinkRequest.defaultMTU, LinkRequest.maximumMTU])
    func lxmfDirect(mtu: Int) async throws {
        let (peer, node, ready) = try await start(mtu: mtu)
        defer { peer.stop() }
        let identity = node.identity
        let ourHash = identity.destinationHash(for: .lxmfDelivery)

        // Announce our delivery destination, so Python knows our key and a path.
        let announce = try AnnounceBuilder.build(
            identity: identity, fullName: KnownAspect.lxmfDelivery.rawValue,
            appData: AnnounceBuilder.lxmfDeliveryAppData(displayName: "RNSKit interop"), stamp: nil
        )
        await node.transmit([announce])

        // From us to Python: a message too long for one packet.
        let content = String(decoding: interopData(size: 6_000, kind: "text"), as: UTF8.self)
        let message = LXMFMessage(destinationHash: try hexField(ready, "lxmf_hash"), sourceHash: ourHash, content: content)
        let packed = try message.pack(signer: identity)
        let linkID = try await node.open(destinationHash: hexField(ready, "lxmf_hash"), publicKey: hexField(ready, "lxmf_public_key"))
        let transfer = try await node.with(linkID) { link in
            let sent = try LXMFDirectTransfer.send(packed, on: &link)
            return (sent.transfer, sent.output)
        }
        #expect(transfer.representation == .resource)
        let received = try await peer.next("lxmf_received", timeout: 120)
        #expect(received["hash"] as? String == packed.hash.hex)
        #expect(received["content_length"] as? Int == content.utf8.count)
        #expect(received["signature_validated"] as? Bool == true)
        #expect(received["method"] as? String == "direct")
        try await node.wait("delivery proof", timeout: 30) { node in
            (node.initiatorEvents[linkID] ?? []).contains { transfer.outcome(of: $0) == .delivered }
        }

        // From Python to us: LXMF opens a link to our responder and sends a resource.
        try peer.send(["cmd": "send_lxmf", "destination": ourHash.hex, "content_length": 8_000])
        let sending = try await peer.next("lxmf_sending")
        let expectedHash = try hexField(sending, "hash")
        try await node.wait("Python's LXMF resource", timeout: 120) { node in
            node.responderTransfers.contains { if case .resourceReceived = $0.event { true } else { false } }
        }
        #expect(await node.responder.sessions.values.map(\.mtu) == [mtu])
        let resourceEvent = try #require(await node.responderTransfers.first { if case .resourceReceived = $0.event { true } else { false } })
        guard case .resourceReceived(let resource) = resourceEvent.event else { return }
        var receiver = LinkLXMFReceiver(destinationHash: ourHash)
        let result = receiver.receive(
            resource: resource, linkID: resourceEvent.linkID, linkIdentityPublicKey: try hexField(ready, "lxmf_public_key")
        )
        let delivery = try #require(result).get()
        #expect(delivery.message.hash == expectedHash)
        #expect(delivery.isForUs)
        #expect(delivery.signature == .valid)
        #expect(delivery.message.content == interopData(size: 8_000, kind: "text"))
        _ = try await peer.next("lxmf_delivered", timeout: 60)
        await node.stop()
    }

    @Test("Resources of 3 MB split into segments in both directions", .timeLimit(.minutes(10)),
          arguments: [false, true], [LinkRequest.defaultMTU, LinkRequest.maximumMTU])
    func segmentedResources(throughRnsd: Bool, mtu: Int) async throws {
        let (peer, node, ready) = try await start(throughRnsd: throughRnsd, mtu: mtu)
        defer { peer.stop() }
        let destinationHash = try hexField(ready, "destination_hash")
        var nextHop: Data?
        if throughRnsd {
            // The peer is behind the rnsd: learn the transport id of the rnsd from the announce it forwards.
            // The rnsd forwards stamped announces only, and the peer stamps its first announce in the background.
            let waitStart = Date()
            var heard: Packet?
            for _ in 0 ..< 15 where heard == nil {
                try? await node.wait("announce through rnsd", timeout: 20) { node in
                    node.announces.contains { $0.destinationHash == destinationHash }
                }
                heard = await node.announces.first { $0.destinationHash == destinationHash }
                if heard == nil {
                    try peer.send(["cmd": "announce_destination"])
                    _ = try await peer.next("announced_destination")
                }
            }
            print("INTEROP segments through rnsd: announce heard after \(String(format: "%.1f", Date().timeIntervalSince(waitStart))) s")
            let announce = try #require(heard)
            nextHop = try #require(announce.transportID)
        }
        let configuration = LinkTransfers.Configuration(maximumResourceSize: 4_000_000)
        let linkID = try await node.open(
            destinationHash: destinationHash, publicKey: hexField(ready, "public_key"), nextHop: nextHop, configuration: configuration
        )
        _ = try await peer.next("link_established")
        // The reference, and the rnsd between us, take the MTU we ask for.
        #expect(await node.initiators[linkID]?.mtu == mtu)
        let size = 3_000_000
        let data = interopData(size: size, kind: "random")
        let route = (throughRnsd ? "through rnsd" : "direct") + ", MTU \(mtu)"

        // From us to Python: three segments, joined by the reference.
        let sendStart = Date()
        let hash = try await node.with(linkID) { link in
            let sent = try link.sendResource(data, metadata: .map([MsgPackPair(key: .string("name"), value: .string("big.bin"))]))
            return (sent.hash, sent.output)
        }
        let received = try await peer.next("resource_received", timeout: 400)
        #expect(received["sha256"] as? String == RNSHash.full(data).hex)
        #expect(received["size"] as? Int == size)
        #expect(received["segments"] as? Int == 3)
        #expect((received["metadata"] as? [String: Any])?["name"] as? String == "big.bin")
        try await node.wait("proof of our last segment", timeout: 60) { $0.transfers(linkID).contains(.resourceSent(hash: hash)) }
        let sendSeconds = Date().timeIntervalSince(sendStart)
        print("INTEROP segments \(route): Swift -> Python \(size) B in \(String(format: "%.2f", sendSeconds)) s (Python saw \(received["seconds"] ?? "-") s)")

        // From Python to us: the reference splits, we join.
        let receiveStart = Date()
        try peer.send(["cmd": "send_resource", "size": size, "kind": "random"])
        _ = try await peer.next("resource_sending")
        try await node.wait("Python's resource of \(size) bytes", timeout: 400) { node in
            node.transfers(linkID).contains { event in
                if case .resourceReceived(let resource) = event { return resource.data == data }
                return false
            }
        }
        let receiveSeconds = Date().timeIntervalSince(receiveStart)
        let sent = try await peer.next("resource_sent", timeout: 60)
        #expect(sent["status"] as? Int == 6)
        #expect(sent["segments"] as? Int == 3)
        let progress = await node.transfers(linkID).compactMap { event -> Int? in
            if case .resourceProgress(_, let received, _) = event { return received }
            return nil
        }
        #expect(zip(progress, progress.dropFirst()).allSatisfy { $0 <= $1 })
        print("INTEROP segments \(route): Python -> Swift \(size) B in \(String(format: "%.2f", receiveSeconds)) s (Python saw \(sent["seconds"] ?? "-") s)")
        await node.stop()
    }
}

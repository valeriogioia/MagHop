// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import os
import RNSKit

// Drives the real messaging engine (and the app model) through the situations that decide how
// much traffic the app sends to a server: a fresh start with pending messages, a server that
// closes every connection, foreground and background cycles, background refreshes, relaunches,
// and several servers at once. The traffic itself is counted outside, by
// `tools/netrate_proxy.py` placed in front of each server; this tool only prints the engine's
// log with timestamps. See README.md ("Measuring the traffic to a server").

/// Prints one line with the time since the start, flushed at once.
@Sendable func say(_ line: String) {
    let elapsed = Date().timeIntervalSince(Harness.startedAt)
    print(String(format: "[%8.2f] %@", elapsed, line))
    fflush(stdout)
}

/// Command-line options shared by every command.
struct Options {
    /// The servers, with labels.
    var servers: [(label: String, server: ServerEndpoint)] = []
    /// How long the command runs, in minutes of real time.
    var minutes: Double = 10
    /// Time compression: the engine's long timings are divided by it.
    var scale: Double = 1
    /// Seconds between two cycles or launches.
    var every: Double = 10
    /// Number of cycles or launches; 0 for as many as fit in `minutes`.
    var count = 0
    /// Which cycle the `model` command runs.
    var cycle = "foreground"
    /// Whether pending messages are created.
    var messages = true
    /// Extra peers to generate (each needs a stamp search of a few seconds).
    var extraPeers = 2
    /// Whether to print every engine log line.
    var verbose = true
    /// A directory with the app's `peers.json` and `relays.json`, whose announces replace the
    /// built-in test peers and relays.
    var state: String?
    /// What the `transfer` command moves: `relay`, `direct`, `inbox` or `incoming`.
    var kind = "relay"
    /// Size of the file the `transfer` command moves, in bytes.
    var size = 16_000_000
    /// How many such files the `direct` kind of `transfer` sends, one after the other.
    var files = 1
    /// Seconds between two short messages to the `chat` peer of `tools/transfer_lab_peer.py`
    /// while the `transfer` command runs; 0 for none.
    var texts: Double = 0

    /// Whether the `reconnect` command names the recent contacts to the engine.
    var preparesPaths = true

    /// Whether the `reconnect` command checks the relay of `tools/transfer_lab_peer.py` for messages.
    var usesRelay = false
    /// Whether every engine of the `reconnect` command knows how fast earlier answers were.
    var keepsPacing = true

    /// Parses `arguments` (without the command).
    init(_ arguments: [String]) throws {
        var index = 0
        func value() throws -> String {
            index += 1
            guard index < arguments.count else { throw HarnessError.usage("missing value after \(arguments[index - 1])") }
            return arguments[index]
        }
        while index < arguments.count {
            switch arguments[index] {
            case "--server":
                // label=host:port
                let text = try value()
                let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, let colon = parts[1].lastIndex(of: ":"),
                      let port = UInt16(parts[1][parts[1].index(after: colon)...]) else {
                    throw HarnessError.usage("--server wants label=host:port, got \(text)")
                }
                let host = String(parts[1][..<colon])
                guard host == "127.0.0.1" || host == "localhost" else {
                    throw HarnessError.usage("only 127.0.0.1 is allowed")
                }
                servers.append((parts[0], ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: host, port: port))))
            case "--minutes": minutes = Double(try value()) ?? minutes
            case "--scale": scale = max(1, Double(try value()) ?? scale)
            case "--every": every = Double(try value()) ?? every
            case "--count": count = Int(try value()) ?? count
            case "--cycle": cycle = try value()
            case "--no-messages": messages = false
            case "--extra-peers": extraPeers = Int(try value()) ?? extraPeers
            case "--quiet": verbose = false
            case "--no-contact-paths": preparesPaths = false
            case "--relay": usesRelay = true
            case "--no-history": keepsPacing = false
            case "--state": state = try value()
            case "--kind": kind = try value()
            case "--size": size = Int(try value()) ?? size
            case "--files": files = max(1, Int(try value()) ?? files)
            case "--texts": texts = Double(try value()) ?? texts
            default: throw HarnessError.usage("unknown option \(arguments[index])")
            }
            index += 1
        }
        guard !servers.isEmpty else { throw HarnessError.usage("give at least one --server") }
    }

    /// The engine configuration of the app, with the long timings divided by `scale`.
    var configuration: EngineConfiguration {
        var configuration = EngineConfiguration()
        guard scale > 1 else { return configuration }
        configuration.announceInterval /= scale
        configuration.pathTimeout /= scale
        configuration.retryInterval /= scale
        configuration.maximumRetryInterval /= scale
        configuration.staleRouteWait /= scale
        configuration.deliveryWindow /= scale
        configuration.automaticSyncInterval /= scale
        configuration.relaySelection.failureBackoff /= scale
        configuration.relaySelection.maximumFailureBackoff /= scale
        configuration.relaySelection.preferredFailureBackoff /= scale
        configuration.relaySelection.preferredMaximumFailureBackoff /= scale
        return configuration
    }
}

/// Problems of the command line.
enum HarnessError: Error {
    case usage(String)
}

/// Keys and announces used by every command. Test material only: these keys protect nothing.
enum Harness {
    /// When the process started.
    nonisolated(unsafe) static var startedAt = Date()

    /// Our identity, with a destination stamp that a default node accepts.
    static let identity = try! Identity(privateKey: Data(hex:
        "480132ca6ae138e63e12890bdfa99630d94361198ec8251cc2ee899a7b5ccf75"
            + "c024fa2a07340015c9d829f3578ec37e5c6df359802b2291d9e4fd8347386d2e")!)
    /// Stamp of our `lxmf.delivery` destination.
    static let stamp = Data(hex: "a78067ec739e0006000000092eb7")!
    /// A peer that is known (its announce is stored) but offline.
    static let peer = try! Identity(privateKey: Data(hex:
        "b8a5e6a6dc7fb5cb4288d906b96817e66e0f3beedf2753b0929629d371c8b25f"
            + "dec06562e5cacf31baedd4cc49452c946943fdabccb97ca3f706ff3dba60b9af")!)
    /// Stamp of the peer's `lxmf.delivery` destination.
    static let peerStamp = Data(hex: "96d99f1c3d3d00050000002fd978")!
    /// Destination of the `chat` peer of `tools/transfer_lab_peer.py`.
    static let chat = Data(hex: "7bd6ef2f1c59da9f6c28066242f5d1cc")!
    /// Two propagation nodes that are known but never answer.
    static let relays: [(identity: Identity, stamp: Data, name: String)] = [
        (try! Identity(privateKey: Data(hex:
            "f0f7ce40bb4141336f8702228cac973ece1ad2bb6554aa67f8b13bc2907baba9"
                + "e273819c40ed6b5ee59f9ac7fd7645850fce48ec37e74fe94f107e679171a608")!),
         Data(hex: "750ec90f47a60200000000107218")!, "North Ridge"),
        (try! Identity(privateKey: Data(hex:
            "fa0249498c89bcfda6717ecf2368d76863ffb6026d7754a8c304fc8a965ca6e2"
                + "88b6a085f282347e648fc384b3519e2decdc5befc0e441833c1d8a5d58f2af12")!),
         Data(hex: "9b1b29a837410700000000080f1b")!, "South Valley"),
    ]
    /// Transport id of the node that seemingly relayed the stored announces.
    static let nodeTransportID = Data(repeating: 0x5A, count: 16)
    /// The destination nobody has heard of (the "Luca" case).
    static let unknownDestination = Data(repeating: 0x4C, count: 16)

    /// An announce as a transport node rebroadcasts it: HEADER_2 through `nodeTransportID`.
    static func relayed(_ announce: Data, hops: UInt8 = 1) -> Data {
        var raw = Data([announce[0] | 0x40 | 0x10, hops])
        raw.append(nodeTransportID)
        raw.append(announce.dropFirst(2))
        return raw
    }

    /// The application data of an enabled LXMF 1.3.2 propagation node.
    static func relayAppData(name: String) throws -> Data {
        let costs: MsgPackValue = .array([.double(6), .int(0), .int(16)])
        let metadata: MsgPackValue = .map([
            MsgPackPair(key: .int(0x00), value: .string("1.3.2")),
            MsgPackPair(key: .int(0x01), value: .binary(Data(name.utf8))),
            MsgPackPair(key: .int(0xFE), value: .string("lxmd")),
        ])
        return try MsgPack.encode(.array([
            .bool(false), .int(Int64(Date().timeIntervalSince1970)), .bool(true), .int(256), .int(10240),
            .array([.int(6), .int(0), .int(16)]), metadata, costs,
        ]))
    }

    /// The stored announces: the peer, the extra peers, and the two relays.
    static func knownAnnounces(extraPeers: [(Identity, Data)]) throws -> [Data] {
        var packets: [Data] = []
        let all = [(peer, peerStamp)] + extraPeers
        for (index, entry) in all.enumerated() {
            let announce = try LXMFDeliveryAnnounce.prepare(
                identity: entry.0, displayName: "Peer \(index + 1)", stamp: entry.1,
                linkCost: EngineConfiguration.lxmfDeliveryLinkCost, emitted: Date().addingTimeInterval(-600)
            ).packet
            packets.append(relayed(announce, hops: 2))
        }
        for relay in relays {
            let raw = try AnnounceBuilder.build(
                identity: relay.identity, fullName: KnownAspect.lxmfPropagation.rawValue,
                appData: try relayAppData(name: relay.name), stamp: relay.stamp,
                linkCost: EngineConfiguration.lxmfDeliveryLinkCost
            )
            packets.append(relayed(raw, hops: 1))
        }
        return packets
    }

    /// Generates `count` peers with destination stamps a default node accepts.
    static func makeExtraPeers(_ count: Int) async throws -> [(Identity, Data)] {
        var peers: [(Identity, Data)] = []
        for _ in 0 ..< count {
            let identity = Identity()
            let result = try await AnnounceBuilder.generateStamp(identity: identity, fullName: KnownAspect.lxmfDelivery.rawValue)
            peers.append((identity, result.stamp))
        }
        return peers
    }

    /// A new engine with our identity.
    static func makeEngine(_ options: Options, tag: String = "") -> LXMFMessengerEngine {
        let verbose = options.verbose
        return LXMFMessengerEngine(
            identity: identity, announceStamp: stamp, configuration: options.configuration,
            logHandler: { line in
                if verbose { say("\(tag)\(line)") }
            }
        )
    }
}

/// Prints the engine's connection events and returns the task that reads them.
func watch(_ engine: LXMFMessengerEngine, labels: [UUID: String], tag: String = "") -> Task<Void, Never> {
    let events = engine.events()
    return Task {
        for await event in events {
            switch event {
            case .serverStatus(let id, let status):
                say("\(tag)EVENT server \(labels[id] ?? id.uuidString): \(status)")
            case .outbound(let id, let status):
                say("\(tag)EVENT message \(id.uuidString.prefix(8)): \(status)")
            case .inboxSync(let state):
                say("\(tag)EVENT inbox: \(state)")
            default:
                break
            }
        }
    }
}

/// Sleeps `seconds` of real time.
func pause(_ seconds: Double) async {
    try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
}

/// The ids of the two pending messages, fixed so that relaunches resume the same messages.
let lucaMessageID = UUID(uuidString: "00000000-0000-4000-8000-00000000000A")!
let peerMessageID = UUID(uuidString: "00000000-0000-4000-8000-00000000000B")!

/// The known peer that the second pending message goes to: the stored peer named "Luca" when
/// a state is loaded, the built-in test peer otherwise.
nonisolated(unsafe) var pendingPeer = Harness.peer.destinationHash(for: .lxmfDelivery)

/// Hands the engine the two pending messages: one to the unknown destination, one to the
/// known but offline peer, both with the app's 24-hour window from `sentAt`.
func sendPending(_ engine: LXMFMessengerEngine, options: Options, sentAt: Date) async {
    guard options.messages else { return }
    let window = options.configuration.deliveryWindow
    await engine.send(id: lucaMessageID, to: Harness.unknownDestination, content: "Ciao Luca", sentAt: sentAt,
                      retryUntil: sentAt.addingTimeInterval(window))
    await engine.send(id: peerMessageID, to: pendingPeer, content: "Hello peer",
                      sentAt: sentAt, retryUntil: sentAt.addingTimeInterval(window))
}

/// Reads the announces stored by the app (`peers.json`, `relays.json` with base64
/// `announcePacket` fields) and picks the peer named "Luca" for the pending message.
func loadState(_ directory: String) throws -> [Data] {
    var packets: [Data] = []
    for file in ["peers.json", "relays.json"] {
        let url = URL(fileURLWithPath: directory).appendingPathComponent(file)
        let entries = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] ?? []
        for entry in entries {
            guard let text = entry["announcePacket"] as? String, let raw = Data(base64Encoded: text) else { continue }
            packets.append(raw)
            if file == "peers.json", entry["displayName"] as? String == "Luca",
               let destination = (entry["destination"] as? String).flatMap({ Data(base64Encoded: $0) }) {
                pendingPeer = destination
            }
        }
    }
    return packets
}

/// `engine`: one engine, started once, for `minutes`.
func runEngine(_ options: Options, known: [Data]) async {
    let engine = Harness.makeEngine(options)
    let labels = Dictionary(uniqueKeysWithValues: options.servers.map { ($0.server.id, $0.label) })
    let watcher = watch(engine, labels: labels)
    say("MARK start engine")
    await engine.start(servers: options.servers.map(\.server), displayName: "Netrate", knownPeers: known)
    await sendPending(engine, options: options, sentAt: Date())
    await pause(options.minutes * 60)
    say("MARK stop engine")
    await engine.stop()
    watcher.cancel()
}

/// `relaunch`: a new engine every `every` seconds with the same identity, like an app that is
/// killed and opened again. The previous engine is dropped without `stop()`, as a killed app.
func runRelaunch(_ options: Options, known: [Data]) async {
    let labels = Dictionary(uniqueKeysWithValues: options.servers.map { ($0.server.id, $0.label) })
    let launches = options.count > 0 ? options.count : max(1, Int(options.minutes * 60 / options.every))
    let sentAt = Date()
    for launch in 1 ... launches {
        say("MARK launch \(launch)")
        let tag = "#\(launch) "
        let engine = Harness.makeEngine(options, tag: tag)
        let watcher = watch(engine, labels: labels, tag: tag)
        await engine.start(servers: options.servers.map(\.server), displayName: "Netrate", knownPeers: known)
        await sendPending(engine, options: options, sentAt: sentAt)
        await pause(options.every)
        watcher.cancel()
        // The engine goes away like a killed app: its deinit closes the sockets.
    }
    await pause(2)
    say("MARK done")
}

/// `model`: the app model with its store, through repeated lifecycle cycles.
///
/// Cycles:
/// - `foreground`: the app goes to the background (scene and app delegate, Send on close)
///   and comes back after `every / 2` seconds, without being suspended;
/// - `suspend`: as `foreground`, but the engine is suspended in the background, as after a
///   background refresh, so every return starts it again;
/// - `refresh`: one `BackgroundRefresh` run every `every` seconds while in the background;
/// - `relaunch`: the app goes to the background and is killed, then opened again: a new engine
///   and a new model on the same store, every `every` seconds.
@MainActor
func runModel(_ options: Options, known: [Data]) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("netrate-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try MessengerStore(directory: directory)
    let entries = options.servers.map { ServerEntry(id: $0.server.id, name: $0.label, host: $0.server.endpoint.host, port: $0.server.endpoint.port) }
    store.updateSettings(AppSettings(servers: ServerList(servers: entries)!, displayName: "Netrate"))
    var launch = 1
    var model = MessengerModel(engine: Harness.makeEngine(options, tag: "#1 "), store: store)
    // The stored announces, as the app keeps them from earlier runs.
    for raw in known {
        guard let packet = try? Packet(raw: raw), let announce = try? Announce(packet: packet) else { continue }
        if announce.aspect == .lxmfPropagation {
            model.handle(.propagationNode(PropagationNodeAnnouncement(
                destination: announce.destinationHash, name: nil, heardAt: Date(), hops: 2, stampCost: 6,
                isEnabled: true, rawPacket: raw
            )))
        } else {
            model.handle(.peer(PeerAnnouncement(
                destination: announce.destinationHash, displayName: announce.displayName, identityHash: announce.identityHash,
                heardAt: Date(), hops: 2, rawPacket: raw
            )))
        }
    }
    model.saveNow()
    model.isInForeground = true
    say("MARK launch model")
    await model.launch()
    await model.sceneDidBecomeActive()
    if options.messages {
        _ = await model.send("Ciao Luca", to: Harness.unknownDestination)
        _ = await model.send("Hello peer", to: pendingPeer)
    }
    let end = Date().addingTimeInterval(options.minutes * 60)
    var cycle = 0
    // Let the first connection settle before cycling.
    await pause(min(options.every, 10))
    while Date() < end, options.count == 0 || cycle < options.count {
        cycle += 1
        switch options.cycle {
        case "foreground", "suspend":
            say("MARK cycle \(cycle): background (connection \(model.connection))")
            model.sceneDidEnterBackground()
            model.appDidEnterBackground()
            let sendOnClose = SendOnClose(host: model)
            let work = Task { @MainActor in
                await sendOnClose.run(until: sendOnClose.deadline(systemTimeRemaining: 30))
            }
            if options.cycle == "suspend" {
                // What the end of a background refresh does before the app is suspended.
                work.cancel()
                await model.suspendEngineForBackground()
            }
            await pause(options.every / 2)
            work.cancel()
            say("MARK cycle \(cycle): foreground (connection \(model.connection))")
            model.isInForeground = true
            await model.appDidBecomeActive()
            await model.sceneDidBecomeActive()
            await pause(options.every / 2)
        case "relaunch":
            say("MARK cycle \(cycle): background, then killed (connection \(model.connection))")
            model.sceneDidEnterBackground()
            model.appDidEnterBackground()
            model.saveNow()
            await pause(1)
            // The killed app's model and engine go away; the engine's deinit closes the sockets.
            launch += 1
            let reopened = try MessengerStore(directory: directory)
            model = MessengerModel(engine: Harness.makeEngine(options, tag: "#\(launch) "), store: reopened)
            model.isInForeground = true
            say("MARK cycle \(cycle): launch \(launch)")
            await model.launch()
            await model.sceneDidBecomeActive()
            await pause(max(0, options.every - 1))
        case "refresh":
            model.isInForeground = false
            say("MARK cycle \(cycle): background refresh (connection \(model.connection))")
            let outcome = await BackgroundRefresh(host: model).run(restartEngine: true)
            say("MARK cycle \(cycle): refresh ended: \(outcome)")
            await pause(options.every)
        default:
            throw HarnessError.usage("unknown cycle \(options.cycle)")
        }
    }
    say("MARK stop model")
    await model.disconnect()
    await pause(1)
}

/// The bytes of one transfer over time, as the engine reports them.
struct TransferRecord {
    /// When the first progress was reported, and the reports since.
    private var samples: [(at: Date, bytes: Int)] = []

    /// Takes one report of the bytes that crossed the link so far.
    mutating func add(_ bytes: Int) {
        samples.append((Date(), bytes))
    }

    /// The bytes at `date`, interpolated between two reports.
    private func bytes(at date: Date) -> Double {
        guard let after = samples.firstIndex(where: { $0.at >= date }), after > 0 else { return Double(samples.last?.bytes ?? 0) }
        let (from, to) = (samples[after - 1], samples[after])
        let share = date.timeIntervalSince(from.at) / max(0.001, to.at.timeIntervalSince(from.at))
        return Double(from.bytes) + share * Double(to.bytes - from.bytes)
    }

    /// The rate in the first minute, the rate after it, and the total time since `start`.
    func summary(from start: Date, to end: Date, size: Int) -> String {
        let total = end.timeIntervalSince(start)
        let minute = start.addingTimeInterval(60)
        guard total > 60 else {
            return String(format: "%.1f s, %.0f KB/s (under a minute)", total, Double(size) / total / 1000)
        }
        let first = bytes(at: minute)
        return String(format: "%.1f s, first minute %.0f KB/s, then %.0f KB/s, overall %.0f KB/s",
                      total, first / 60 / 1000, (Double(size) - first) / (total - 60) / 1000, Double(size) / total / 1000)
    }
}

/// `transfer`: moves one large file through the engine and prints how fast it went. The other
/// end is `tools/transfer_lab_peer.py`.
///
/// Kinds:
/// - `relay`: a message for an offline contact, deposited on the relay;
/// - `direct`: a message to the contact, over a link;
/// - `inbox`: a message the relay holds for us (`relay --send SIZE`);
/// - `incoming`: a message the contact sends us (`recipient --send SIZE`).
func runTransfer(_ options: Options) async throws {
    var configuration = options.configuration
    configuration.directLinkAttempts = 1
    let verbose = options.verbose
    let recipient = Harness.peer.destinationHash(for: .lxmfDelivery)
    let labels = options.servers.map { ($0.server.id.uuidString, $0.label) }
    let latestServer = OSAllocatedUnfairLock(initialState: "")
    let engine = LXMFMessengerEngine(
        identity: Harness.identity, announceStamp: Harness.stamp, configuration: configuration,
        logHandler: { line in
            if verbose { say(line) }
            // The engine names the server of a link when it opens one.
            if line.contains("LINK opening to \(recipient.hex)"), let label = labels.first(where: { line.contains($0.0) })?.1 {
                latestServer.withLock { $0 = label }
            }
        }
    )
    let events = engine.events()
    // The offline contact of `relay` is known from an earlier announce.
    let known = options.kind == "relay" ? [try Harness.knownAnnounces(extraPeers: [])[0]] : []
    await engine.start(servers: options.servers.map(\.server), displayName: "Netrate", knownPeers: known)
    var message = UUID()
    var filesSent = 0
    var sentAt = Date()
    var heard: Set<UUID> = []
    var record = TransferRecord()
    var start: Date?
    var requested = false
    let deadline = Task {
        await pause(options.minutes * 60)
        guard !Task.isCancelled else { return }
        say("TRANSFER \(options.kind) TIMED OUT")
        exit(1)
    }
    var texts: [UUID: Date] = [:]
    var textTimes: [Double] = []
    let ticks = Task {
        while !Task.isCancelled, options.texts > 0 {
            await pause(options.texts)
            guard !Task.isCancelled else { return }
            await engine.send(id: UUID(), to: Harness.chat, content: "Text", sentAt: Date(), retryUntil: Date().addingTimeInterval(600))
        }
    }
    /// Sends the file, once.
    func send() async {
        guard !requested else { return }
        requested = true
        var generator = SystemRandomNumberGenerator()
        var data = Data(capacity: options.size + 8)
        while data.count < options.size {
            withUnsafeBytes(of: generator.next()) { data.append(contentsOf: $0) }
        }
        say("MARK send \(options.size) B, \(options.kind)")
        sentAt = Date()
        filesSent += 1
        await engine.send(
            id: message, to: recipient, content: "Lab file",
            attachments: LXMFAttachmentFields(files: [.init(name: "lab.bin", data: data.prefix(options.size))]),
            directOnly: options.kind == "direct", sentAt: Date(), retryUntil: Date().addingTimeInterval(options.minutes * 60)
        )
    }
    /// Takes one report; the clock starts with the first one.
    func note(_ bytes: Int) {
        if start == nil {
            start = Date()
            say("MARK transfer starts")
        }
        record.add(bytes)
    }
    for await event in events {
        var done = false
        switch event {
        case .relay(.some) where options.kind == "relay":
            await send()
        case .relay(.some) where options.kind == "inbox" && !requested:
            requested = true
            await engine.checkForMessages()
        case .heard(let destination, let server, _) where options.kind == "direct" && destination == recipient:
            // With several servers, once all of them can reach the contact.
            heard.insert(server)
            if heard.count == options.servers.count { await send() }
        case .outboundTransfer(message, .progress(let progress)):
            note(progress.completed)
        case .outboundTransfer(message, .interrupted):
            say("TRANSFER INTERRUPTED")
        case .outbound(message, let status):
            say("EVENT message: \(status)")
            switch status {
            case .delivered, .storedForDelivery:
                let time = Date().timeIntervalSince(sentAt)
                say(String(format: "FILE \(filesSent), \(options.size) B: %.1f s, %.0f KB/s, through \(latestServer.withLock { $0 })",
                           time, Double(options.size) / time / 1000))
                done = filesSent >= options.files || options.kind != "direct"
                if !done {
                    await pause(2)
                    message = UUID()
                    requested = false
                    await send()
                }
            default: break
            }
        case .outbound(let id, let status):
            // A short message: report how long its proof took.
            if case .queued = status, texts[id] == nil {
                texts[id] = Date()
            } else if case .delivered = status, let sent = texts[id] {
                let time = Date().timeIntervalSince(sent)
                texts[id] = nil
                if start != nil { textTimes.append(time) }
                say(String(format: "TEXT to the chat peer proved after %.2f s", time))
            } else if status != .queued {
                say("TEXT \(id.uuidString.prefix(8)): \(status)")
            }
        case .inboxSync(let state):
            if case .transferring(_, _, _, let fraction) = state {
                note(Int(fraction * Double(options.size)))
            } else {
                say("EVENT inbox: \(state)")
            }
        case .inboundTransfer(let transfer):
            if case .receiving(let progress) = transfer.state { note(progress.completed) }
        case .received(let message) where message.source != Harness.chat:
            done = options.kind == "inbox" || options.kind == "incoming"
        default:
            break
        }
        if done { break }
    }
    deadline.cancel()
    ticks.cancel()
    let end = Date()
    if options.texts > 0 {
        let sorted = textTimes.sorted()
        let late = texts.values.map { end.timeIntervalSince($0) }.max() ?? 0
        say(String(format: "TEXTS to the chat peer during the transfer: %d proved, median %.2f s, longest %.2f s; %d open, oldest %.1f s",
                   sorted.count, sorted.isEmpty ? 0 : sorted[sorted.count / 2], sorted.last ?? 0, texts.count, late))
    }
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    say("TRANSFER \(options.kind) \(options.size) B: \(record.summary(from: start ?? end, to: end, size: options.size));"
        + " peak memory \(usage.ru_maxrss / 1_000_000) MB, CPU \(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) s")
    await engine.stop()
}

/// `reconnect`: opens the app again and again and measures the paths to five contacts and the first
/// message. The contacts are engines of this process on the last `--server`; ours is on the first.
///
/// Every cycle is a new engine with the peers and the pacing state of the one before, as after a
/// relaunch. It prints when the path to the most recent contact and to all five was known after the
/// connect, and how long the first message, sent `every` seconds after the connect, took to be
/// proved. With `--kind moved` the known route leads through a server that is not there, as after a
/// change of server; otherwise it is still right. `--no-contact-paths` gives the times without the
/// requests the engine sends on its own. With `--relay` every connect also checks the relay of
/// `tools/transfer_lab_peer.py relay` for messages, which goes first; otherwise there is no relay. With `--no-history` no engine knows how fast the answers
/// were before.
func runReconnect(_ options: Options) async throws {
    let identities = [(Harness.peer, Harness.peerStamp)] + (try await Harness.makeExtraPeers(ContactPathLimits.maximumContacts - 1))
    let destinations = identities.map { $0.0.destinationHash(for: .lxmfDelivery) }
    var others: [LXMFMessengerEngine] = []
    for (index, entry) in identities.enumerated() {
        let engine = LXMFMessengerEngine(identity: entry.0, announceStamp: entry.1, configuration: options.configuration)
        await engine.start(servers: [options.servers.last!.server], displayName: "Contact \(index + 1)", knownPeers: [])
        others.append(engine)
    }
    let relay = Harness.relays[0].identity.destinationHash(for: .lxmfPropagation)
    var known: [Data: Data] = [:]
    var pacing: EnginePacing?
    var results: [(first: Double?, all: Double?, message: Double?)] = []
    for cycle in 0 ... max(1, options.count) {
        // The first cycle hears the contacts and measures the route with one message to each.
        let isWarmUp = cycle == 0
        let engine = Harness.makeEngine(options, tag: "#\(cycle) ")
        let connectedAt = OSAllocatedUnfairLock<Date?>(initialState: nil)
        let delivered = OSAllocatedUnfairLock<[UUID: Date]>(initialState: [:])
        let heard = OSAllocatedUnfairLock<[Data: Data]>(initialState: [:])
        let events = engine.events()
        let watcher = Task {
            for await event in events {
                switch event {
                case .connection(.connected): connectedAt.withLock { $0 = $0 ?? Date() }
                case .peer(let peer): heard.withLock { $0[peer.destination] = peer.rawPacket }
                case .propagationNode(let node): heard.withLock { $0[node.destination] = node.rawPacket }
                case .outbound(let id, .delivered): delivered.withLock { $0[id] = Date() }
                default: break
                }
            }
        }
        if let pacing, options.keepsPacing { await engine.restorePacing(pacing) }
        await engine.setRelayChoice(options.usesRelay ? .specific(relay) : .off, previous: nil)
        await engine.start(servers: [options.servers[0].server], displayName: "Netrate", knownPeers: Array(known.values))
        while connectedAt.withLock({ $0 }) == nil { await pause(0.005) }
        let start = connectedAt.withLock { $0 }!
        say(String(format: "MARK cycle %d connected, epoch %.3f", cycle, start.timeIntervalSince1970))
        if isWarmUp {
            for destination in destinations {
                await engine.requestPath(for: destination)
                await engine.send(id: UUID(), to: destination, content: "Hello", sentAt: Date(), retryUntil: nil)
            }
            while delivered.withLock({ $0.count }) < destinations.count, Date().timeIntervalSince(start) < 60 { await pause(0.1) }
            say("MARK warm-up: \(delivered.withLock { $0.count }) of \(destinations.count) messages proved")
            // The server repeats the announces it just heard once more; later cycles must not hear that.
            await pause(20)
        } else {
            if options.preparesPaths { await engine.prepareContactPaths(recent: destinations, open: nil) }
            var found: [Data: Double] = [:]
            while Date().timeIntervalSince(start) < options.every {
                for destination in destinations where found[destination] == nil {
                    if case .known = await engine.deliveryPathReport(to: destination).path {
                        found[destination] = Date().timeIntervalSince(start)
                    }
                }
                await pause(0.02)
            }
            let id = UUID()
            let sentAt = Date()
            await engine.send(id: id, to: destinations[0], content: "First", sentAt: sentAt, retryUntil: nil)
            while delivered.withLock({ $0[id] }) == nil, Date().timeIntervalSince(sentAt) < 60 { await pause(0.005) }
            let result = (
                first: found[destinations[0]], all: found.count == destinations.count ? found.values.max() : nil,
                message: delivered.withLock { $0[id] }.map { $0.timeIntervalSince(sentAt) }
            )
            results.append(result)
            let text = { (value: Double?) in value.map { String(format: "%.2f s", $0) } ?? "never" }
            say("CYCLE \(cycle): path to the first contact \(text(result.first)), to all \(text(result.all)), first message \(text(result.message))")
        }
        pacing = await engine.currentPacing()
        await engine.stop()
        watcher.cancel()
        for (destination, raw) in heard.withLock({ $0 }) where destinations.contains(destination) || destination == relay {
            known[destination] = raw
        }
        if options.kind == "moved" {
            known = known.mapValues { raw in
                // The same announce as another server passed it on.
                raw[raw.startIndex] & 0x40 == 0 ? Harness.relayed(raw) : raw.prefix(2) + Harness.nodeTransportID + raw.dropFirst(18)
            }
        }
        // Longer than `returnSyncInterval`: the next connect counts as a return, and checks at once.
        await pause(options.configuration.returnSyncInterval + 1)
    }
    for (name, values) in [("path to the first contact", results.map(\.first)), ("path to all", results.map(\.all)), ("first message", results.map(\.message))] {
        let sorted = values.compactMap { $0 }.sorted()
        say(String(format: "RESULT %@: %d of %d, median %.2f s, %.2f to %.2f s", name, sorted.count, values.count,
                   sorted.isEmpty ? 0 : sorted[sorted.count / 2], sorted.first ?? 0, sorted.last ?? 0))
    }
    for engine in others { await engine.stop() }
}

/// Parses the command line and runs the command.
@MainActor
func main() async {
    var arguments = Array(CommandLine.arguments.dropFirst())
    guard let command = arguments.first else {
        print("usage: netrate engine|relaunch|model|transfer|reconnect --server label=127.0.0.1:port [...] [--minutes M] [--scale F] [--every S]"
            + " [--count N] [--cycle foreground|suspend|refresh|relaunch] [--no-messages] [--extra-peers N] [--quiet]"
            + " [--kind relay|direct|inbox|incoming|moved] [--size BYTES] [--texts S] [--files N] [--no-contact-paths] [--relay] [--no-history]")
        exit(2)
    }
    arguments.removeFirst()
    do {
        let options = try Options(arguments)
        Harness.startedAt = Date()
        say("MARK epoch \(String(format: "%.3f", Harness.startedAt.timeIntervalSince1970)) scale \(options.scale)")
        if command == "transfer" {
            try await runTransfer(options)
            exit(0)
        }
        if command == "reconnect" {
            try await runReconnect(options)
            exit(0)
        }
        let known: [Data]
        if let state = options.state {
            known = try loadState(state)
        } else {
            known = try Harness.knownAnnounces(extraPeers: try await Harness.makeExtraPeers(options.extraPeers))
        }
        say("MARK ready: \(known.count) stored announces, our destination \(Harness.identity.destinationHash(for: .lxmfDelivery).hex)")
        switch command {
        case "engine": await runEngine(options, known: known)
        case "relaunch": await runRelaunch(options, known: known)
        case "model": try await runModel(options, known: known)
        default: throw HarnessError.usage("unknown command \(command)")
        }
    } catch {
        print("netrate: \(error)")
        exit(1)
    }
    exit(0)
}

await main()

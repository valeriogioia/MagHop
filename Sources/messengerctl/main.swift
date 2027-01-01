// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit

/// Command-line options of the engine driver.
struct ControlOptions {
    var host: String
    var port: UInt16
    var identityPath: String
    var name = "RNSKit messenger"
    var seconds: Double?
    var stampPath: String?
    var quiet = false
    /// More servers used together with the first one (`--also HOST:PORT`).
    var extraServers: [NodeEndpoint] = []
    /// Where the hub guard state is kept (`--hub-guard FILE`); next to the identity by default.
    var hubGuardPath: String?
    /// Whether every server counts as a public hub (`--public-hubs`).
    var treatAsPublic = false
    /// The longest wait of public hubs before a socket (`--public-hub-delay N`, sets
    /// `publicHubMaximumDelay`); nil keeps the default.
    var publicHubDelay: Double?
    /// Where the pacing state is kept across runs (`--pacing FILE`), as the app keeps it; nil
    /// starts every run without one.
    var pacingPath: String?

    /// Whether no relay is used (`--no-relay`): messages go directly only, and no inbox is checked.
    var withoutRelay = false

    /// The hub guard file: `--hub-guard`, or `<identity>.hub-guard.json`.
    var resolvedHubGuardPath: String {
        hubGuardPath ?? identityPath + ".hub-guard.json"
    }

    /// Every server: the positional one first, then the `--also` ones.
    var servers: [ServerEndpoint] {
        let all = [NodeEndpoint(host: host, port: port)] + extraServers
        return all.enumerated().map { index, endpoint in
            ServerEndpoint(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index + 1))!, endpoint: endpoint)
        }
    }

    static let usage = """
        usage: messengerctl <host> <port> --identity <file> [--name NAME] [--seconds N]
                            [--stamp-file FILE] [--also HOST:PORT ...] [--quiet]
                            [--hub-guard FILE] [--public-hubs] [--public-hub-delay N]
                            [--pacing FILE] [--no-relay]
               messengerctl import-identity <key file> [--identity <file>]

        THIS TOOL TRANSMITS. It runs the messaging engine of the app: it keeps a
        connection to the node (reconnecting with backoff), announces our
        lxmf.delivery destination after every connect and every 15 minutes,
        answers link requests, proves the messages it receives, and sends the
        messages it is told to send.

          --identity FILE    identity file (64-byte private key of the reference
                             format); created with mode 0600 when missing
          --name NAME        display name to announce (default: RNSKit messenger)
          --seconds N        stop after N seconds (default: run until Ctrl-C or quit)
          --stamp-file FILE  keeps the announce stamp in FILE (hexadecimal), so that
                             later runs with the same identity skip generating it
          --also HOST:PORT   connect to this server too, at the same time (repeatable);
                             the servers are used together, like parallel interfaces
          --quiet            print events only, not the engine log
          --hub-guard FILE   keeps the record of open sockets, short sessions and hub
                             blocks in FILE (default: <identity file>.hub-guard.json), so
                             that a run killed with a socket open counts at the next run
          --public-hubs      treat every server as a public hub (stricter short-session
                             limit, connect delay), for benches against a local node
          --public-hub-delay N
                             longest wait of public hubs before a socket (default: 30)
          --pacing FILE      keeps the pacing state (announce times and rate records, relay
                             back-offs) in FILE, as the app does, so that the next run
                             behaves like a relaunch of the app
          --no-relay         use no relay at all: messages go directly only, and no
                             inbox is checked

        Commands, one per line on standard input:
          send <destination hash> <text>   send a text message
          sendfile <destination hash> <path> [caption]
                                           send a file (FIELD_FILE_ATTACHMENTS) with a caption
          sendimage <destination hash> <path> [caption]
                                           send an image (FIELD_IMAGE, format from the
                                           extension) with a caption
          announce                         announce now
          sync                             check the propagation node for messages
          path <destination hash>          ask every server for a path (learns a relay)
          server off|on <number>           remove a server from the list, or add it back
                                           (1 is the positional one, then the --also ones)
          name <text>                      change the display name, then announce
          stop                             disconnect and fail pending messages
          start                            connect again after stop
          quit                             stop and exit
        """

    /// Parses the arguments that follow the program name. Returns nil when they are not valid.
    static func parse(_ arguments: [String]) -> ControlOptions? {
        var positional: [String] = []
        var values: [String: String] = [:]
        var quiet = false
        var extra: [NodeEndpoint] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--quiet" {
                quiet = true
            } else if ["--public-hubs", "--no-relay"].contains(argument) {
                values[argument] = "1"
            } else if argument == "--also" {
                index += 1
                guard index < arguments.count else { return nil }
                let parts = arguments[index].split(separator: ":")
                guard parts.count == 2, let port = UInt16(parts[1]), port != 0 else { return nil }
                extra.append(NodeEndpoint(host: String(parts[0]), port: port))
            } else if ["--identity", "--name", "--seconds", "--stamp-file", "--hub-guard", "--public-hub-delay", "--pacing"].contains(argument) {
                index += 1
                guard index < arguments.count else { return nil }
                values[argument] = arguments[index]
            } else if argument.hasPrefix("--") {
                return nil
            } else {
                positional.append(argument)
            }
            index += 1
        }
        guard positional.count == 2, let port = UInt16(positional[1]), port != 0,
              let identityPath = values["--identity"], !identityPath.isEmpty else { return nil }
        var options = ControlOptions(host: positional[0], port: port, identityPath: identityPath)
        options.quiet = quiet
        options.extraServers = extra
        options.stampPath = values["--stamp-file"]
        options.hubGuardPath = values["--hub-guard"]
        options.pacingPath = values["--pacing"]
        options.treatAsPublic = values["--public-hubs"] != nil
        options.withoutRelay = values["--no-relay"] != nil
        if let text = values["--public-hub-delay"] {
            guard let delay = Double(text), delay.isFinite, delay >= 0 else { return nil }
            options.publicHubDelay = delay
        }
        if let name = values["--name"] {
            options.name = name
        }
        if let text = values["--seconds"] {
            guard let seconds = Double(text), seconds.isFinite, seconds > 0 else { return nil }
            options.seconds = seconds
        }
        return options
    }
}

/// Writes one line to standard output at once, even when it is piped.
func emit(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

/// Writes one line to standard error.
func emitError(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

/// Formats the current time for event lines.
func timestamp() -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter.string(from: Date())
}

/// One printable line for an engine event.
func describe(_ event: MessengerEvent) -> String {
    switch event {
    case .connection(let status):
        switch status {
        case .disconnected: return "CONNECTION disconnected"
        case .connecting: return "CONNECTION connecting"
        case .connected: return "CONNECTION connected"
        case .waitingToReconnect(let retryAt, let reason):
            return String(format: "CONNECTION waiting to reconnect in %.1f s (%@)", retryAt.timeIntervalSinceNow, reason)
        }
    case .serverStatus(let id, let status):
        let server = id.uuidString.suffix(2)
        switch status {
        case .disconnected: return "SERVER \(server) disconnected"
        case .connecting: return "SERVER \(server) connecting"
        case .connected: return "SERVER \(server) connected"
        case .waitingToReconnect(let retryAt, let reason):
            return String(format: "SERVER %@ waiting to reconnect in %.1f s (%@)", String(server), retryAt.timeIntervalSinceNow, reason)
        }
    case .heard(let destination, let id, _):
        return "HEARD \(destination.hex) on server \(id.uuidString.suffix(2))"
    case .pathFound(let destination, _):
        return "PATH to \(destination.hex) found"
    case .peer(let peer):
        return "PEER \(peer.destination.hex) name=\(peer.displayName.map { "\"\($0)\"" } ?? "-") hops=\(peer.hops)"
            + " identity=\(peer.identityHash.hex)"
    case .olderPublicStatus(let peer):
        return "PEER \(peer.destination.hex) public status of an older announce"
    case .statusClearAnnounced:
        return "STATUS CLEAR announced"
    case .received(let message):
        var line = "RECEIVED from=\(message.source.hex) signature=\(message.signature) hash=\(message.messageHash.hex)"
            + " title=\"\(message.title)\" content=\"\(message.content)\""
        let fields = message.attachments
        if let image = fields.image {
            line += " image=\(image.format):\(image.data.count)B:sha256=\(RNSHash.full(image.data).prefix(8).hex)"
        }
        for file in fields.files {
            line += " file=\"\(file.name)\":\(file.data.count)B:sha256=\(RNSHash.full(file.data).prefix(8).hex)"
        }
        if let audio = fields.audio {
            line += " audio=\(LXMFAudioMode.name(audio.mode)):\(audio.data.count)B"
        }
        return line
    case .signatureUpdated(let hash, let signature):
        return "SIGNATURE \(hash.hex) now \(signature)"
    case .outbound(let id, let status):
        let text: String
        switch status {
        case .queued: text = "queued"
        case .waitingForPath: text = "waiting for path"
        case .sent: text = "sent"
        case .delivered: text = "DELIVERED"
        case .failed(let reason): text = "FAILED: \(reason)"
        case .preparing: text = "preparing for offline delivery"
        case .sendingToRelay(let node): text = "sending to relay \(node.hex)"
        case .storedForDelivery(_, let node): text = "STORED on relay \(node.hex)"
        case .storageUnconfirmed(let node): text = "STORAGE UNCONFIRMED on relay \(node.hex)"
        case .relayFailed(let failure): text = "RELAY FAILED: \(failure)"
        case .retrying(let failure): text = "retrying (\(failure))"
        }
        return "OUTBOUND \(id.uuidString.prefix(8)) \(text)"
    case .propagationNode(let node):
        return "RELAY HEARD \(node.destination.hex) name=\(node.name.map { "\"\($0)\"" } ?? "-") hops=\(node.hops)"
            + String(format: " stamp cost=%.1f", node.stampCost) + (node.isEnabled ? "" : " (disabled)")
    case .relay(let selection):
        return "RELAY SELECTED " + (selection.map { "\($0.destination.hex) name=\($0.name.map { "\"\($0)\"" } ?? "-")" } ?? "none")
    case .inboxSync(let state):
        switch state {
        case .checking: return "INBOX checking"
        case .lookingForRelay(let until):
            return String(format: "INBOX looking for the chosen relay, %.0f s left", until.timeIntervalSinceNow)
        case .downloading(let completed, let total): return "INBOX downloading \(completed) of \(total)"
        case .transferring(let completed, let total, let batch, let fraction):
            return String(format: "INBOX downloading \(completed) of \(total), batch of \(batch) at %.0f %%", fraction * 100)
        case .finished(_, let downloaded): return "INBOX done, \(downloaded) new"
        case .failed(let failure): return "INBOX FAILED: \(failure)"
        case .relayUnreachable(let retryAt):
            return String(format: "INBOX RELAY UNREACHABLE, next check in %.0f s", retryAt.timeIntervalSinceNow)
        }
    case .outboundAttempt(let id, _):
        return "OUTBOUND \(id.uuidString.prefix(8)) attempt"
    case .outboundSchedule(let id, let state):
        let next: String
        switch state {
        case .reachingRecipient?: next = "now, reaching the recipient"
        case .waitingForLink?: next = "when a link is free"
        case .trying?: next = "now"
        case .scheduled(let at)?: next = String(format: "in %.0f s", at.timeIntervalSinceNow)
        case .waitingForConnection?: next = "when connected"
        case .waitingForServer?: next = "when a server is connected"
        case .waitingForContact?: next = "when the recipient is heard by radio"
        case .waitingForAirtime?: next = "when the radio may send again"
        case nil: next = "none scheduled"
        }
        return "OUTBOUND \(id.uuidString.prefix(8)) next attempt: \(next)"
    case .messagesAwaitingKey(let change):
        return "AWAITING KEY +\(change.added.count) -\(change.removed.count)"
    case .relayCopies(let change):
        return "RELAY COPIES +\(change.saved.count) -\(change.removed.count)"
    case .pacing(let pacing):
        return "PACING \(pacing.announces.count) announce times, \(pacing.relayBackoffs.count) relay back-offs"
    case .directLink(let destination, let isOpen):
        return "DIRECT LINK \(destination.hex) \(isOpen ? "open" : "closed")"
    case .outboundRoute(let id, let route):
        return "OUTBOUND \(id.uuidString.prefix(8)) route \(route.rawValue)"
    case .outboundMessage(let id, let hash, let requestsReceipt):
        return "OUTBOUND \(id.uuidString.prefix(8)) message \(hash.hex)\(requestsReceipt ? " (accepts receipts)" : "")"
    case .deliveryReceipt(let receipt):
        return "RECEIPT from=\(receipt.source.hex) for=\(receipt.messageHashes.map(\.hex).joined(separator: ","))"
    case .outboundTransfer(let id, let state):
        switch state {
        case .progress(let progress):
            return "OUTBOUND \(id.uuidString.prefix(8)) transfer \(progress.completed) of \(progress.total) B"
        case .interrupted:
            return "OUTBOUND \(id.uuidString.prefix(8)) transfer interrupted"
        }
    case .inboundTransfer(let transfer):
        let sender = transfer.sender?.hex ?? "unknown sender"
        switch transfer.state {
        case .receiving(let progress):
            return "INBOUND TRANSFER \(transfer.id.prefix(8).hex) from \(sender): \(progress.completed) of \(progress.total) B"
        case .refused(let size, let limit):
            return "INBOUND TRANSFER \(transfer.id.prefix(8).hex) from \(sender) REFUSED: \(size) B over the \(limit) B limit"
        case .interrupted:
            return "INBOUND TRANSFER \(transfer.id.prefix(8).hex) from \(sender) interrupted"
        case .cancelled:
            return "INBOUND TRANSFER \(transfer.id.prefix(8).hex) from \(sender) cancelled by the sender"
        case .completed:
            return "INBOUND TRANSFER \(transfer.id.prefix(8).hex) from \(sender) completed"
        }
    case .profileMessage(let message):
        switch message.payload {
        case .photo(let revision, let image):
            return "PROFILE from=\(message.source.hex) photo revision \(revision), \(image.count) B"
        case .invalidation(let revision):
            return "PROFILE from=\(message.source.hex) invalidation revision \(revision)"
        case .request(let held):
            return "PROFILE from=\(message.source.hex) request, holding revision \(held)"
        }
    case .statusMessage(let message):
        switch message.payload {
        case .status(let revision, let text, _):
            return "STATUS from=\(message.source.hex) status revision \(revision), \(text.utf8.count) B"
        case .removal(let revision):
            return "STATUS from=\(message.source.hex) removal revision \(revision)"
        case .request(let held):
            return "STATUS from=\(message.source.hex) request, holding revision \(held)"
        }
    case .relayActivity(let activity):
        return "RELAY \(activity.kind.rawValue) \(activity.node.hex)\(activity.isPreviousRelay ? " (previous relay)" : "")"
    case .reaction(let reaction):
        let change = reaction.emoji.map { "reacted \($0)" } ?? "removed a reaction"
        return "REACTION from=\(reaction.source.hex) \(change) to \(reaction.target.prefix(8).hex) signature=\(reaction.signature)"
    }
}

/// The servers turned off with `server off`, by their number in the list (1 is the first).
actor DisabledServers {
    private var numbers: Set<Int> = []

    /// Turns the server `number` on or off and returns the servers of `all` that stay on.
    func set(_ number: Int, on: Bool, in all: [ServerEndpoint]) -> [ServerEndpoint] {
        if on {
            numbers.remove(number)
        } else {
            numbers.insert(number)
        }
        return all.enumerated().filter { !numbers.contains($0.offset + 1) }.map(\.element)
    }
}

let disabledServers = DisabledServers()

/// Executes one command line. Returns false for `quit`.
func execute(_ line: String, engine: LXMFMessengerEngine, options: ControlOptions) async -> Bool {
    let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
    guard let command = parts.first else { return true }
    switch command {
    case "send":
        guard parts.count == 3, let destination = Data(hex: parts[1]), destination.count == 16 else {
            emitError("usage: send <destination hash> <text>")
            return true
        }
        let id = UUID()
        emit("\(timestamp()) COMMAND send \(id.uuidString.prefix(8)) to \(destination.hex)")
        await engine.send(id: id, to: destination, content: parts[2])
    case "sendfile", "sendimage":
        let arguments = parts.count == 3 ? parts[2].split(separator: " ", maxSplits: 1).map(String.init) : []
        guard parts.count == 3, let destination = Data(hex: parts[1]), destination.count == 16, let path = arguments.first,
              let data = FileManager.default.contents(atPath: path) else {
            emitError("usage: \(command) <destination hash> <path> [caption]")
            return true
        }
        let caption = arguments.count > 1 ? arguments[1] : ""
        let name = (path as NSString).lastPathComponent
        var fields = LXMFAttachmentFields()
        if command == "sendimage" {
            let format = (name as NSString).pathExtension.lowercased()
            fields.image = .init(format: format.isEmpty ? "jpg" : format, data: data)
        } else {
            fields.files = [.init(name: name, data: data)]
        }
        let id = UUID()
        emit("\(timestamp()) COMMAND \(command) \(id.uuidString.prefix(8)) to \(destination.hex): \(name), \(data.count) B")
        await engine.send(
            id: id, to: destination, content: caption, attachments: fields, directOnly: false, sentAt: Date(), retryUntil: nil
        )
    case "announce":
        await engine.announce()
    case "sync":
        await engine.checkForMessages()
    case "path":
        guard parts.count == 2, let destination = Data(hex: parts[1]), destination.count == 16 else {
            emitError("usage: path <destination hash>")
            return true
        }
        await engine.requestPath(for: destination)
    case "server":
        guard parts.count == 3, ["on", "off"].contains(parts[1]), let number = Int(parts[2]),
              (1 ... options.servers.count).contains(number) else {
            emitError("usage: server off|on <number>")
            return true
        }
        await engine.updateServers(await disabledServers.set(number, on: parts[1] == "on", in: options.servers))
    case "name":
        await engine.setDisplayName(parts.dropFirst().joined(separator: " "))
        await engine.announce()
    case "stop":
        await engine.stop()
    case "start":
        await engine.start(servers: options.servers, displayName: options.name, knownPeers: [])
    case "quit":
        return false
    default:
        emitError("unknown command: \(command)")
    }
    return true
}

/// Usage of `messengerctl import-identity`.
let importIdentityUsage = """
    usage: messengerctl import-identity <key file> [--identity <file>]

    Reads a Reticulum identity key made by another app (another LXMF client, the
    Python tools): the 64-byte private key of RNS.Identity.to_file, or the same
    bytes as hexadecimal, Base32 or Base64 text. Validates it as the app does and
    prints the identity hash and the lxmf.delivery address. Sends nothing.

      --identity FILE    also store the key in FILE, in the format of --identity
                         (mode 0600); an existing file is never overwritten
    """

/// Runs `messengerctl import-identity` with the arguments after the command name.
///
/// - Returns: The exit status.
func runImportIdentity(_ arguments: [String]) -> Int32 {
    var keyPath: String?
    var identityPath: String?
    var index = 0
    while index < arguments.count {
        let argument = arguments[index]
        if argument == "--identity" {
            index += 1
            guard index < arguments.count, identityPath == nil else { emitError(importIdentityUsage); return 2 }
            identityPath = arguments[index]
        } else if argument.hasPrefix("--") || keyPath != nil {
            emitError(importIdentityUsage)
            return 2
        } else {
            keyPath = argument
        }
        index += 1
    }
    guard let keyPath else {
        emitError(importIdentityUsage)
        return 2
    }
    let key: ImportedIdentityKey
    do {
        key = try IdentityKeyImport.read(contentsOf: URL(fileURLWithPath: keyPath))
    } catch {
        emitError("messengerctl: \(error)")
        return 3
    }
    emit("FORMAT \(key.encoding.rawValue)")
    emit("IDENTITY \(key.identity.hash.hex)")
    emit("LXMF \(key.identity.destinationHash(for: .lxmfDelivery).hex)")
    if let identityPath {
        do {
            try IdentityFile.save(key.identity, at: identityPath)
        } catch {
            emitError("messengerctl: \(error)")
            return 3
        }
        emit("SAVED \(identityPath)")
    }
    return 0
}

if CommandLine.arguments.dropFirst().first == "import-identity" {
    exit(runImportIdentity(Array(CommandLine.arguments.dropFirst(2))))
}

guard let options = ControlOptions.parse(Array(CommandLine.arguments.dropFirst())) else {
    emitError(ControlOptions.usage)
    exit(2)
}
let identity: Identity
do {
    identity = try IdentityFile.loadOrCreate(at: options.identityPath).0
} catch {
    emitError("messengerctl: \(error)")
    exit(3)
}
var savedStamp: Data?
if let path = options.stampPath, let text = try? String(contentsOfFile: path, encoding: .utf8) {
    savedStamp = Data(hex: text.trimmingCharacters(in: .whitespacesAndNewlines))
}
let logHandler: (@Sendable (String) -> Void)? = options.quiet ? nil : { @Sendable line in emit("LOG \(line)") }
var configuration = EngineConfiguration()
if options.treatAsPublic {
    configuration.hubScopePolicy = .allPublic
}
if let delay = options.publicHubDelay {
    configuration.publicHubMaximumDelay = delay
}
let hubGuard = HubGuardStore(file: URL(fileURLWithPath: options.resolvedHubGuardPath))
let engine = LXMFMessengerEngine(
    identity: identity, announceStamp: savedStamp, configuration: configuration, logHandler: logHandler, hubGuard: hubGuard
)
emit("Identity hash:              \(identity.hash.hex)")
emit("lxmf.delivery destination:  \(engine.ownDestination.hex)")
emit("THIS RUN TRANSMITS: announces, link-protocol packets, proofs, and the messages it is told to send")

let events = engine.events()
_ = Task { @Sendable in
    for await event in events {
        emit("\(timestamp()) \(describe(event))")
        if case .pacing(let pacing) = event, let path = options.pacingPath {
            try? JSONEncoder().encode(pacing).write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
let (finished, finish) = AsyncStream<Void>.makeStream()
let signalSources: [any DispatchSourceSignal] = [SIGINT, SIGTERM].map { number -> any DispatchSourceSignal in
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { finish.yield() }
    source.resume()
    return source
}
if let path = options.pacingPath, let data = FileManager.default.contents(atPath: path) {
    do {
        await engine.restorePacing(try JSONDecoder().decode(EnginePacing.self, from: data))
    } catch {
        emitError("messengerctl: pacing file not used: \(error)")
    }
}
if options.withoutRelay {
    await engine.setRelayChoice(.off, previous: nil)
}
await engine.start(servers: options.servers, displayName: options.name, knownPeers: [])
let commands = Task {
    do {
        for try await line in FileHandle.standardInput.bytes.lines {
            guard await execute(line, engine: engine, options: options) else {
                finish.yield()
                return
            }
        }
    } catch {
        emitError("messengerctl: standard input: \(error)")
    }
}
if let seconds = options.seconds {
    Task {
        try? await Task.sleep(for: .seconds(seconds))
        finish.yield()
    }
}
for await _ in finished {
    break
}
if let path = options.stampPath, let stamp = await engine.announceStamp() {
    try? (stamp.hex + "\n").write(toFile: path, atomically: true, encoding: .utf8)
}
await engine.stop()
try? await Task.sleep(for: .milliseconds(200))
commands.cancel()
signalSources.forEach { $0.cancel() }
// A socket younger than its minimum session duration is cut by the exit: its record stays and
// the next run counts it, as a backbone does.
hubGuard.flush()
emit("\(timestamp()) Exiting")
exit(0)

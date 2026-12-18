// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import os

/// Command-line options of the receive tool.
struct ReceiveOptions {
    var host: String
    var port: UInt16
    var identityPath: String
    var seconds: Double?
    var announce = false
    var displayName = "RNSKit test"
    var linkCost = Stamp.defaultLinkRequestCost
    /// Seconds between re-announces as given with `--announce-interval`, or nil
    /// when not given. Checked with `AnnounceSchedule.validated(interval:)` after parsing.
    var announceInterval: Double?

    /// Seconds between connecting and sending the optional announce.
    static let announceDelay: Double = 2

    static let usage = """
        usage: rnsreceive <host> <port> --identity <file> [--seconds N] [--announce]
                          [--announce-interval SECONDS] [--name NAME] [--link-cost N]

        THIS TOOL TRANSMITS link-protocol packets. It connects to a Reticulum node
        over TCP and answers the link requests for the lxmf.delivery destination
        of the identity: it sends link proofs, proofs of the packets it receives,
        keepalive answers, resource rejects, and link close packets. It prints
        every announce it hears and every LXMF message that arrives over a link.

          --identity FILE  identity file: the 64-byte private key of the reference
                           format (RNS.Identity.to_file). It must exist.
          --seconds N      stop after N seconds (default: run until Ctrl-C)
          --announce       send a stamped lxmf.delivery announce at start, then
                           again every --announce-interval seconds (default: off)
          --announce-interval SECONDS
                           seconds between re-announces with --announce
                           (default 900; 0 announces once; at least 600)
          --name NAME      display name of that announce (default: RNSKit test)
          --link-cost N    key stamp cost required on link requests; it must be
                           the link cost our announce carried (default: 12.5)
        """

    /// Reads the value of the option `name` at `index`, written either as
    /// `--name value` or as `--name=value`. Returns nil when the argument is
    /// another option, and `.some(nil)` when the value is missing.
    private static func value(of name: String, in arguments: [String], at index: inout Int) -> String?? {
        let argument = arguments[index]
        if argument == name {
            index += 1
            guard index < arguments.count else { return .some(nil) }
            return .some(arguments[index])
        }
        if argument.hasPrefix(name + "=") {
            return .some(String(argument.dropFirst(name.count + 1)))
        }
        return nil
    }

    /// Parses the arguments that follow the program name. Returns nil when they are not valid.
    static func parse(_ arguments: [String]) -> ReceiveOptions? {
        var positional: [String] = []
        var identityPath: String?
        var seconds: Double?
        var announce = false
        var displayName: String?
        var linkCost: Double?
        var announceInterval: Double?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--announce" {
                announce = true
            } else if let found = Self.value(of: "--identity", in: arguments, at: &index) {
                guard let found, !found.isEmpty else { return nil }
                identityPath = found
            } else if let found = Self.value(of: "--seconds", in: arguments, at: &index) {
                guard let found, let number = Double(found), number.isFinite, number > 0 else { return nil }
                seconds = number
            } else if let found = Self.value(of: "--announce-interval", in: arguments, at: &index) {
                guard let found, let number = Double(found) else { return nil }
                announceInterval = number
            } else if let found = Self.value(of: "--name", in: arguments, at: &index) {
                guard let found else { return nil }
                displayName = found
            } else if let found = Self.value(of: "--link-cost", in: arguments, at: &index) {
                guard let found, let number = Double(found), number.isFinite, number >= 0, number <= Stamp.linkCostCap else {
                    return nil
                }
                linkCost = number
            } else if argument.hasPrefix("--") {
                return nil
            } else {
                positional.append(argument)
            }
            index += 1
        }
        guard positional.count == 2, let port = UInt16(positional[1]), port != 0, let identityPath else { return nil }
        var options = ReceiveOptions(host: positional[0], port: port, identityPath: identityPath, seconds: seconds)
        options.announce = announce
        options.announceInterval = announceInterval
        if let displayName {
            options.displayName = displayName
        }
        if let linkCost {
            options.linkCost = linkCost
        }
        return options
    }
}

/// Writes a line to standard output.
func emit(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

/// Writes a line to standard error.
func emitError(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

/// What is needed to build fresh announces of our destination during the run.
struct AnnounceSource {
    /// Display name to announce.
    let displayName: String
    /// The stamp of our destination. It depends only on the destination, so
    /// it is generated once per run and reused by every announce.
    let stamp: Data
    /// Seconds between re-announces, or nil to announce once.
    let interval: TimeInterval?
}

/// Counters printed in the summary.
struct ReceiveSummary {
    var announcesHeard = 0
    var linkRequests = 0
    var linkRequestsAccepted = 0
    var linkRequestsRefused = 0
    var linksEstablished = 0
    var linksClosed = 0
    var messages = 0
    var messagesWithValidSignature = 0
    var signaturesVerifiedLater = 0
    var signaturesInvalidLater = 0
    var signaturesNeverChecked = 0
    var resourcesRefused = 0
    var proofsSent = 0
    var packetsSent = 0
    var sendFailures = 0
    var unparseable = 0
    var announcesSent = 0
}

/// Listens on one connection and runs the destination side of the link protocol.
@MainActor
final class Receiver {
    private let options: ReceiveOptions
    private let identity: Identity
    private let announceSource: AnnounceSource?
    private var announceSchedule: AnnounceSchedule?
    private var responder: LinkResponder
    private var lxmf: LinkLXMFReceiver
    private var summary = ReceiveSummary()
    private var outbound: AsyncStream<(Data, String)>.Continuation?
    private let clock: DateFormatter
    private let utc: DateFormatter

    /// Creates a receiver for the `lxmf.delivery` destination of `identity`.
    /// With an announce source it announces after connecting and then on its schedule.
    init(options: ReceiveOptions, identity: Identity, announceSource: AnnounceSource?) {
        self.options = options
        self.identity = identity
        self.announceSource = announceSource
        responder = LinkResponder(identity: identity, linkCost: options.linkCost)
        lxmf = LinkLXMFReceiver(destinationHash: responder.destinationHash)
        clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss.SSS"
        utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS'Z'"
    }

    /// Connects, listens until stopped, and returns the exit code.
    func run() async -> Int32 {
        let interface = TCPClientInterface(host: options.host, port: options.port)
        let stopRequested = OSAllocatedUnfairLock(initialState: false)
        let requestStop: @Sendable () -> Void = {
            stopRequested.withLock { $0 = true }
            interface.stop()
        }
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let signalSources = [SIGINT, SIGTERM].map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler(handler: requestStop)
            source.resume()
            return source
        }
        defer { signalSources.forEach { $0.cancel() } }

        // One sender task writes packets in order, one at a time.
        let (queue, continuation) = AsyncStream<(Data, String)>.makeStream()
        outbound = continuation
        let sender = Task {
            for await (packet, label) in queue {
                do {
                    try await interface.send(packet: packet)
                    self.summary.packetsSent += 1
                    emit("\(self.now()) SENT >  \(label)  \(packet.count) B")
                } catch {
                    self.summary.sendFailures += 1
                    emit("\(self.now()) SEND FAILED  \(label): \(error)")
                }
            }
        }

        emit("\(now()) Connecting to \(options.host):\(options.port)")
        let stream = interface.start()
        var ticker: Task<Void, Never>?
        var stopper: Task<Void, Never>?
        var connectionFailed = false
        for await event in stream {
            switch event {
            case .state(.connecting):
                break
            case .state(.connected):
                emit("\(now()) Connected. Listening\(options.seconds.map { String(format: " for %.0f s", $0) } ?? " until Ctrl-C")")
                // TCPClientInterface does not reconnect: the run ends when the
                // connection is lost, so there is no reconnect to re-announce after.
                if let announceSource {
                    announceSchedule = AnnounceSchedule(
                        interval: announceSource.interval, start: Date(), initialDelay: ReceiveOptions.announceDelay
                    )
                }
                ticker = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        let now = Date()
                        self.apply(self.responder.tick(at: now))
                        self.expirePendingSignatures(at: now)
                        guard !stopRequested.withLock({ $0 }) else { continue }
                        self.announceIfDue(at: now)
                    }
                }
                if let seconds = options.seconds {
                    stopper = Task {
                        try? await Task.sleep(for: .seconds(seconds))
                        guard !Task.isCancelled else { return }
                        // Close open links politely before the connection goes.
                        self.apply(self.responder.closeAll(at: Date()))
                        try? await Task.sleep(for: .milliseconds(500))
                        requestStop()
                    }
                }
            case .state(.failed(let reason)):
                connectionFailed = true
                emit("\(now()) Connection failed: \(reason)")
            case .state(.disconnected):
                if stopRequested.withLock({ $0 }) {
                    emit("\(now()) Disconnected")
                } else {
                    connectionFailed = true
                    emit("\(now()) Connection closed by the node")
                }
            case .frame(let frame):
                handle(frame)
            }
        }
        ticker?.cancel()
        stopper?.cancel()
        continuation.finish()
        await sender.value
        printSummary()
        return connectionFailed ? 1 : 0
    }

    /// Builds and queues a fresh announce when the schedule says one is due.
    private func announceIfDue(at now: Date) {
        guard let announceSource, let due = announceSchedule?.takeDue(at: now) else { return }
        let label: String
        switch due {
        case .initial: label = "initial"
        case .periodic(let number): label = "periodic #\(number)"
        }
        do {
            // A new announce each time: new random hash and emission time, same identity and stamp.
            let announce = try LXMFDeliveryAnnounce.prepare(
                identity: identity, displayName: announceSource.displayName, stamp: announceSource.stamp, emitted: now
            )
            summary.announcesSent += 1
            send(announce.packet, label: "ANNOUNCE (\(label)) for dest=\(announce.destinationHash.hex)")
        } catch {
            emit("\(self.now()) ANNOUNCE (\(label)) NOT SENT: cannot be built: \(error)")
        }
    }

    /// Forgets the messages that waited too long for their sender's key, and says so.
    private func expirePendingSignatures(at now: Date) {
        for hash in lxmf.expirePending(at: now) {
            summary.signaturesNeverChecked += 1
            emit("\(self.now()) signature of message \(hash.hex) never checked: sender key not learned"
                + String(format: " within %.0f s", LinkLXMFReceiver.pendingLifetime))
        }
    }

    /// Prints the late outcomes of signature checks.
    private func report(_ updates: [LXMFSignatureUpdate]) {
        for update in updates {
            let verdict: String
            switch update.signature {
            case .valid:
                summary.signaturesVerifiedLater += 1
                verdict = "VALID"
            case .invalid:
                summary.signaturesInvalidLater += 1
                verdict = "INVALID"
            case .sourceUnknown:
                continue
            }
            let sender = update.senderDisplayName.map { " from \"\($0)\"" } ?? ""
            emit("\(now()) signature now \(verdict) for message \(update.messageHash.hex)\(sender)"
                + " (via \(Self.describe(update.keySource)))")
        }
    }

    /// A short name for where a signature key came from.
    private static func describe(_ source: LXMFSignatureKeySource) -> String {
        switch source {
        case .linkIdentity: return "link identity"
        case .announce: return "announce"
        }
    }

    /// Queues a packet for sending.
    private func send(_ packet: Data, label: String) {
        outbound?.yield((packet, label))
    }

    /// Current time for log lines.
    private func now() -> String {
        clock.string(from: Date())
    }

    /// Handles one de-framed packet.
    private func handle(_ frame: Data) {
        let receivedAt = Date()
        let packet: Packet
        do {
            packet = try Packet(raw: frame)
        } catch {
            summary.unparseable += 1
            return
        }
        if packet.packetType == .announce {
            handleAnnounce(packet, at: receivedAt)
            return
        }
        guard responder.isAddressed(packet) else { return }
        if packet.packetType == .linkRequest {
            summary.linkRequests += 1
            emit("\(clock.string(from: receivedAt)) LINKREQUEST <  for our dest=\(packet.destinationHash.hex)"
                + "  hops=\(packet.hops)  \(frame.count) B")
        }
        apply(responder.receive(packet, at: receivedAt))
    }

    /// Prints an announce and remembers it, so that message signatures can be checked.
    private func handleAnnounce(_ packet: Packet, at receivedAt: Date) {
        guard let announce = try? Announce(packet: packet) else { return }
        summary.announcesHeard += 1
        let (remembered, updates) = lxmf.remember(announce, at: receivedAt)
        defer { report(updates) }
        let aspect = announce.aspect?.rawValue ?? "unknown"
        let name = announce.displayName.map { "\"\($0)\"" } ?? "-"
        var line = "\(clock.string(from: receivedAt)) ANNOUNCE <  name=\(name)  dest=\(announce.destinationHash.hex)"
            + "  aspect=\(aspect)  hops=\(packet.hops)"
        if !remembered {
            line += "  INVALID (not remembered)"
        }
        emit(line)
        if announce.destinationHash == responder.destinationHash {
            let cost = announce.destinationStamp.map { String(format: "%.2f", $0.linkCost) } ?? "none"
            var note = "         this is OUR announce; it carries link cost \(cost)"
            if let linkCost = announce.destinationStamp?.linkCost, linkCost != responder.linkCost {
                note += String(format: "  WARNING: --link-cost is %.2f", responder.linkCost)
            }
            emit(note)
        }
    }

    /// Prints the events of the responder and queues its packets.
    private func apply(_ output: LinkResponder.Output) {
        for event in output.events {
            report(event)
        }
        for packet in output.packets {
            send(packet, label: describe(outgoing: packet))
        }
    }

    /// A short label for an outgoing packet.
    private func describe(outgoing raw: Data) -> String {
        guard let packet = try? Packet(raw: raw) else { return "packet" }
        let link = "link=\(packet.destinationHash.hex)"
        switch (packet.packetType, packet.context) {
        case (.proof, LinkPacket.Context.linkRequestProof): return "LINK PROOF  \(link)"
        case (.proof, _):
            summary.proofsSent += 1
            return "PACKET PROOF  \(link)  for packet \(packet.data.prefix(32).hex)"
        case (.data, LinkPacket.Context.keepalive): return "KEEPALIVE ANSWER  \(link)"
        case (.data, LinkPacket.Context.linkClose): return "LINKCLOSE  \(link)"
        case (.data, LinkPacket.Context.resourceReceiverCancel): return "RESOURCE REJECT  \(link)"
        default: return "packet  \(link)"
        }
    }

    /// Prints one responder event.
    private func report(_ event: LinkResponder.Event) {
        let time = now()
        switch event {
        case .requestAccepted(let request, let value, let mtu):
            summary.linkRequestsAccepted += 1
            emit(String(format: "         key stamp value %.2f >= required %.2f: ACCEPTED  link=%@  mtu=%d",
                        value, responder.linkCost, request.linkID.hex, mtu))
        case .requestRejected(let request, let reason):
            summary.linkRequestsRefused += 1
            let link = request.map { "  link=\($0.linkID.hex)" } ?? ""
            switch reason {
            case .insufficientStamp(let value, let required):
                emit(String(format: "         key stamp value %.2f < required %.2f: REFUSED%@", value, required, link))
            default:
                emit("         REFUSED: \(reason)\(link)")
            }
        case .established(let linkID, let rtt):
            summary.linksEstablished += 1
            emit(String(format: "%@ LINK ESTABLISHED  link=%@  rtt=%.3f s", time, linkID.hex, rtt))
        case .data(let linkID, let plaintext, let packetHash, _):
            emit("\(time) DATA <  link=\(linkID.hex)  packet=\(packetHash.hex)  \(plaintext.count) B")
            deliver(plaintext, linkID: linkID)
        case .duplicate(let linkID, let packetHash):
            emit("\(time) DUPLICATE <  link=\(linkID.hex)  packet=\(packetHash.hex)  (dropped)")
        case .resourceAdvertised(let linkID, let advertisement, let rejected):
            summary.resourcesRefused += 1
            let size = advertisement?.dataSize.map { "\($0) B" } ?? "unknown size"
            emit("\(time) RESOURCE <  link=\(linkID.hex)  \(size): message too large:"
                + " resource transfer not supported yet\(rejected ? " (rejected)" : "")")
        case .keepalive(let linkID, let answered):
            emit("\(time) LINK KEEPALIVE <  link=\(linkID.hex)\(answered ? "  answered" : "")")
        case .identified(let linkID, let publicKey):
            let delivery = LXMFMessage.Unpacked.lxmfDeliveryHash(publicKey: publicKey)?.hex ?? "-"
            emit("\(time) LINK IDENTIFIED  link=\(linkID.hex)  identity=\(RNSHash.truncated(publicKey).hex)"
                + "  lxmf.delivery=\(delivery)")
            report(lxmf.linkIdentified(linkID: linkID, publicKey: publicKey, at: Date()))
        case .stale(let linkID):
            emit("\(time) LINK STALE  link=\(linkID.hex)")
        case .closed(let linkID, let reason):
            summary.linksClosed += 1
            emit("\(time) LINK CLOSED  link=\(linkID.hex)  reason=\(reason)")
        case .dropped(let linkID, let reason):
            emit("\(time) DROPPED  link=\(linkID?.hex ?? "-")  \(reason)")
        }
    }

    /// Unpacks and prints an LXMF message that arrived on a link.
    private func deliver(_ plaintext: Data, linkID: Data) {
        let linkIdentity = responder.sessions[linkID]?.remoteIdentityPublicKey
        switch lxmf.receive(plaintext: plaintext, linkID: linkID, linkIdentityPublicKey: linkIdentity, at: Date()) {
        case .failure(let error):
            emit("         not an LXMF message: \(error)")
        case .success(let delivery):
            let message = delivery.message
            if delivery.isDuplicate {
                emit("         LXMF message \(message.hash.hex) already received (duplicate)")
                return
            }
            summary.messages += 1
            let signature: String
            let via = delivery.signatureKeySource.map { " (via \(Self.describe($0)))" } ?? ""
            switch delivery.signature {
            case .valid:
                summary.messagesWithValidSignature += 1
                signature = "VALID" + via
            case .invalid:
                signature = "INVALID" + via
            case .sourceUnknown:
                signature = "cannot be checked yet: sender unknown (no announce heard, no link identity)"
                    + (delivery.isPendingVerification ? "; checked again when the key is learned" : "")
            }
            let sender = delivery.senderDisplayName.map { " (\"\($0)\")" } ?? ""
            let sentAt = utc.string(from: Date(timeIntervalSince1970: message.timestamp))
            emit("""
                ======== LXMF MESSAGE ========
                  from:       \(message.sourceHash.hex)\(sender)
                  to:         \(message.destinationHash.hex)\(delivery.isForUs ? " (us)" : " (NOT our destination)")
                  sent at:    \(sentAt)
                  title:      \(message.titleText)
                  content:    \(message.contentText)
                  fields:     \(message.fields.compactDescription)
                  stamp:      \(message.stamp.map { "\($0.count) B (not required by our announce)" } ?? "none")
                  signature:  \(signature)
                  hash:       \(message.hash.hex)
                ==============================
                """)
        }
    }

    /// Prints the counters.
    private func printSummary() {
        emit("""
            Summary:
              announces sent:             \(summary.announcesSent)
              announces heard:            \(summary.announcesHeard)
              link requests for us:       \(summary.linkRequests) (accepted \(summary.linkRequestsAccepted), refused \(summary.linkRequestsRefused))
              links established / closed: \(summary.linksEstablished) / \(summary.linksClosed)
              LXMF messages received:     \(summary.messages) (valid signature \(summary.messagesWithValidSignature))
              signatures checked later:   valid \(summary.signaturesVerifiedLater), invalid \(summary.signaturesInvalidLater), never checked \(summary.signaturesNeverChecked)
              resources refused:          \(summary.resourcesRefused)
              packet proofs sent:         \(summary.proofsSent)
              packets sent:               \(summary.packetsSent) (failures \(summary.sendFailures))
              unparseable frames:         \(summary.unparseable)
            """)
    }
}

guard let options = ReceiveOptions.parse(Array(CommandLine.arguments.dropFirst())) else {
    emitError(ReceiveOptions.usage)
    exit(2)
}

let identity: Identity
do {
    identity = try IdentityFile.load(at: options.identityPath)
} catch {
    emitError("rnsreceive: \(error)")
    exit(3)
}
let destinationHash = identity.destinationHash(for: .lxmfDelivery)
emit("Identity hash:              \(identity.hash.hex)")
emit("lxmf.delivery destination:  \(destinationHash.hex)")
emit(String(format: "Required key stamp on link requests: %.2f", options.linkCost))

var announceSource: AnnounceSource?
if options.announceInterval != nil && !options.announce {
    emitError("rnsreceive: --announce-interval needs --announce")
    exit(2)
}
if options.announce {
    // The announce is built with the default link cost; the responder must require the same.
    guard options.linkCost == Stamp.defaultLinkRequestCost else {
        emitError("rnsreceive: --announce always announces link cost \(Stamp.defaultLinkRequestCost); do not combine it with --link-cost")
        exit(2)
    }
    let interval: TimeInterval?
    do {
        interval = try AnnounceSchedule.validated(interval: options.announceInterval ?? AnnounceSchedule.defaultInterval)
    } catch {
        emitError(String(format: "rnsreceive: --announce-interval must be 0 (announce once) or at least %.0f seconds;"
            + " nodes rate-limit announces", AnnounceSchedule.minimumInterval))
        exit(2)
    }
    emit("Generating the announce stamp...")
    do {
        let (first, search) = try await LXMFDeliveryAnnounce.generate(identity: identity, displayName: options.displayName)
        announceSource = AnnounceSource(displayName: options.displayName, stamp: search.stamp, interval: interval)
        let schedule = interval.map { String(format: "then every %.0f s", $0) } ?? "once"
        emit("Announce ready: \(first.packet.count) B, name=\"\(options.displayName)\", link cost \(Stamp.defaultLinkRequestCost),"
            + " sent \(schedule)")
    } catch {
        emitError("rnsreceive: cannot prepare the announce: \(error)")
        exit(3)
    }
}
emit("THIS RUN TRANSMITS link-protocol packets (link proofs, packet proofs, keepalive answers, closes)"
    + (announceSource.map { $0.interval == nil ? " and ONE announce" : " and periodic announces" } ?? ""))

let code = await Receiver(options: options, identity: identity, announceSource: announceSource).run()
exit(code)

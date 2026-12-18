// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import os

/// Command-line options of the send tool.
struct SendOptions {
    var host: String
    var port: UInt16
    var identityPath: String
    var recipient: Data
    var message: String
    var title = ""
    var announceName: String?
    var wait: Double = 600
    var listen: Double = 120

    /// Seconds between connecting and sending our own announce, when requested.
    static let announceDelay: Double = 2

    static let usage = """
        usage: rnssend <host> <port> --identity <file> --to <destination hash> --message <text>
                       [--title <text>] [--announce <display name>] [--wait SECONDS] [--listen SECONDS]

        THIS TOOL TRANSMITS. It connects to a Reticulum node over TCP, waits for
        the lxmf.delivery announce of the recipient, then sends exactly one LXMF
        message to it by opportunistic delivery (one encrypted packet, no link),
        and listens for the delivery proof. It never retries.

          --identity FILE    identity file of the sender (64-byte private key of the
                             reference format); created with mode 0600 when missing
          --to HASH          lxmf.delivery destination hash of the recipient, 32 hex digits
          --message TEXT     message content
          --title TEXT       message title (default: empty)
          --announce NAME    also send our own lxmf.delivery announce once, with this
                             display name, before waiting (default: no announce)
          --wait SECONDS     how long to wait for the recipient's announce (default: 600)
          --listen SECONDS   how long to listen after sending (default: 120)

        Besides the message (and the announce, when requested), the tool sends
        only empty HDLC frames (7E 7E) as keepalives. It sends no path requests.
        """

    /// Reads the value of the option `name` at `index`, written either as
    /// `--name value` or as `--name=value`. Returns nil when the argument is
    /// another option, and `.some(nil)` when the value is missing.
    /// Advances `index` past a separate value.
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
    static func parse(_ arguments: [String]) -> SendOptions? {
        var positional: [String] = []
        var values: [String: String] = [:]
        let names = ["--identity", "--to", "--message", "--title", "--announce", "--wait", "--listen"]
        var index = 0
        argumentLoop: while index < arguments.count {
            for name in names {
                if let found = value(of: name, in: arguments, at: &index) {
                    guard let found else { return nil }
                    values[name] = found
                    index += 1
                    continue argumentLoop
                }
            }
            if arguments[index].hasPrefix("--") { return nil }
            positional.append(arguments[index])
            index += 1
        }
        guard positional.count == 2, let port = UInt16(positional[1]), port != 0,
              let identityPath = values["--identity"], !identityPath.isEmpty,
              let recipientHex = values["--to"], let recipient = Data(hex: recipientHex),
              recipient.count == RNSHash.truncatedLength,
              let message = values["--message"] else { return nil }
        var options = SendOptions(host: positional[0], port: port, identityPath: identityPath, recipient: recipient, message: message)
        options.title = values["--title"] ?? ""
        if let name = values["--announce"] {
            options.announceName = name
        }
        if let text = values["--wait"] {
            guard let number = Double(text), number.isFinite, number > 0 else { return nil }
            options.wait = number
        }
        if let text = values["--listen"] {
            guard let number = Double(text), number.isFinite, number > 0 else { return nil }
            options.listen = number
        }
        return options
    }
}

/// Writes one line to standard output without buffering, so that output
/// appears immediately when it is piped.
func emit(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

/// Writes one line to standard error.
func emitError(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

/// The tool: connects, optionally announces, waits for the recipient, sends one message, and listens.
@MainActor
final class Sender {
    private let options: SendOptions
    private let identity: Identity
    private let ourDestination: Data
    private let ourAnnounce: LXMFDeliveryAnnounce?
    private var reported = TCPClientInterface.Statistics()
    private var announceSentAt: Date?
    private var recipientSeenAt: Date?
    private var recipient: LXMFRecipient?
    private var sendStarted = false
    private var delivery: LXMFOpportunisticDelivery?
    private var stampInfo: String?
    private var messageSentAt: Date?
    private var failure: String?
    private var proofs: [(Date, PacketProof.Verdict, Int)] = []
    private var forUs: [String] = []
    private var otherPackets = 0
    private let clock: DateFormatter
    private let utc: DateFormatter

    /// Creates the tool for the given options, identity, and our announce when one must be sent.
    init(options: SendOptions, identity: Identity, ourAnnounce: LXMFDeliveryAnnounce?) {
        self.options = options
        self.identity = identity
        self.ourDestination = identity.destinationHash(for: .lxmfDelivery)
        self.ourAnnounce = ourAnnounce
        clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss.SSS"
        utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS'Z'"
    }

    /// Runs until the listening time has passed, the wait for the recipient
    /// expires, an interrupt, or the end of the connection. Returns the exit code.
    func run() async -> Int32 {
        let interface = TCPClientInterface(host: options.host, port: options.port)
        let stopRequested = OSAllocatedUnfairLock(initialState: false)
        /// Marks the stop as intentional and closes the connection.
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

        let started = Date()
        emit("\(now()) Connecting to \(options.host):\(options.port)")
        let stream = interface.start()
        let poller = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200), tolerance: .milliseconds(50))
                self.reportTransport(interface.statistics)
            }
        }

        var tasks: [Task<Void, Never>] = []
        var connectionFailed = false
        for await event in stream {
            reportTransport(interface.statistics)
            switch event {
            case .state(.connecting):
                break
            case .state(.connected):
                emit("\(now()) Connected. Waiting up to \(Self.seconds(options.wait)) for the announce of \(options.recipient.hex)")
                if let ourAnnounce {
                    tasks.append(Task {
                        try? await Task.sleep(for: .seconds(SendOptions.announceDelay))
                        guard !Task.isCancelled, !stopRequested.withLock({ $0 }) else { return }
                        do {
                            try await interface.send(packet: ourAnnounce.packet)
                            self.announceSentAt = Date()
                            emit("\(self.now()) ANNOUNCE >  our announce sent once (\(ourAnnounce.packet.count) B)")
                        } catch {
                            emit("\(self.now()) ANNOUNCE >  NOT SENT: \(error)")
                        }
                    })
                }
                tasks.append(Task {
                    try? await Task.sleep(for: .seconds(self.options.wait))
                    guard !Task.isCancelled, !self.sendStarted else { return }
                    self.failure = "the recipient's announce did not arrive within \(Self.seconds(self.options.wait))"
                    emit("\(self.now()) Giving up: \(self.failure!). Nothing was sent.")
                    requestStop()
                })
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
                if let sendTask = handle(frame, interface: interface, requestStop: requestStop) {
                    tasks.append(sendTask)
                }
            }
        }
        tasks.forEach { $0.cancel() }
        poller.cancel()
        reportTransport(interface.statistics)
        printSummary(duration: Date().timeIntervalSince(started))
        if messageSentAt == nil || failure != nil { return 1 }
        return connectionFailed ? 1 : 0
    }

    /// Current local time with milliseconds, for the line prefix.
    private func now() -> String {
        clock.string(from: Date())
    }

    /// Formats a duration in seconds with one decimal.
    private static func seconds(_ value: TimeInterval) -> String {
        String(format: "%.1f s", value)
    }

    /// Formats the time since the message was sent.
    private func sinceSend(_ date: Date) -> String {
        guard let messageSentAt else { return "before the message" }
        return String(format: "%+.3f s after the message", date.timeIntervalSince(messageSentAt))
    }

    /// Prints the keepalives sent and received.
    private func reportTransport(_ current: TCPClientInterface.Statistics) {
        if current.keepalivesSent > reported.keepalivesSent {
            emit("\(clock.string(from: current.lastKeepaliveSentAt ?? Date())) KEEPALIVE >  sent 7E 7E  #\(current.keepalivesSent)")
        }
        if current.keepalivesReceived > reported.keepalivesReceived {
            emit("\(clock.string(from: current.lastKeepaliveReceivedAt ?? Date())) KEEPALIVE <  received 7E 7E  #\(current.keepalivesReceived)")
        }
        reported = current
    }

    /// Prints one received frame, and reacts to the recipient's announce, to
    /// proofs of our message, and to packets for our destination. Returns the
    /// task that sends the message when this frame is the awaited announce.
    private func handle(
        _ frame: Data,
        interface: TCPClientInterface,
        requestStop: @escaping @Sendable () -> Void
    ) -> Task<Void, Never>? {
        let receivedAt = Date()
        guard let packet = try? Packet(raw: frame) else {
            emit("\(now()) UNPARSEABLE  \(frame.count) B")
            otherPackets += 1
            return nil
        }
        let header = packet.headerType == .header2 ? "HEADER_2" : "HEADER_1"
        let via = packet.transportID.map { "  via=\($0.hex)" } ?? ""
        emit("\(clock.string(from: receivedAt)) \(Self.name(of: packet.packetType).uppercased())  \(header)"
            + "  hops=\(packet.hops)  dest=\(packet.destinationHash.hex)  \(frame.count) B\(via)")

        if let delivery, let recipient, packet.packetType == .proof, packet.destinationHash == delivery.packetHash.prefix(16) {
            let verdict = PacketProof.validate(packet, packetHash: delivery.packetHash, signerPublicKey: recipient.publicKey)
            proofs.append((receivedAt, verdict, packet.data.count))
            emit("         >>> DELIVERY PROOF  \(verdict)  \(packet.data.count) B proof data  (\(sinceSend(receivedAt)))")
            return nil
        }
        if packet.destinationHash == ourDestination {
            let line = "\(clock.string(from: receivedAt))  \(Self.name(of: packet.packetType)) \(header) hops=\(packet.hops)"
                + " context=\(String(format: "0x%02x", packet.context)) \(frame.count) B (\(sinceSend(receivedAt)))"
            forUs.append(line)
            emit("         >>> PACKET FOR OUR DESTINATION  " + line)
            return nil
        }
        if packet.packetType == .announce, packet.destinationHash == options.recipient {
            return recipientAnnounced(packet, at: receivedAt, interface: interface, requestStop: requestStop)
        }
        otherPackets += 1
        return nil
    }

    /// Takes the recipient from its announce and, the first time, starts the send.
    private func recipientAnnounced(
        _ packet: Packet,
        at receivedAt: Date,
        interface: TCPClientInterface,
        requestStop: @escaping @Sendable () -> Void
    ) -> Task<Void, Never>? {
        let found: LXMFRecipient
        do {
            found = try LXMFRecipient(announcePacket: packet)
        } catch {
            emit("         recipient announce refused: \(error)")
            return nil
        }
        emit("         >>> RECIPIENT ANNOUNCE  name=\(found.displayName.map { "\"\($0)\"" } ?? "-")"
            + "  ratchet=\(found.ratchet.map { IdentityEncryption.ratchetID($0).hex } ?? "none")"
            + "  stamp-cost=\(found.stampCost.map { String($0) } ?? "none")  path-hops=\(found.pathHops)"
            + "  next-hop=\(found.nextHop?.hex ?? "none (HEADER_1)")")
        guard !sendStarted else { return nil }
        sendStarted = true
        recipient = found
        recipientSeenAt = receivedAt
        return Task {
            await self.sendMessage(to: found, through: interface)
            guard self.messageSentAt != nil else {
                requestStop()
                return
            }
            try? await Task.sleep(for: .seconds(self.options.listen), tolerance: .milliseconds(100))
            if !Task.isCancelled { requestStop() }
        }
    }

    /// Builds, checks, and sends the message, once. There is no retry.
    private func sendMessage(to recipient: LXMFRecipient, through interface: TCPClientInterface) async {
        let message = LXMFMessage(
            destinationHash: recipient.destinationHash,
            sourceHash: ourDestination,
            title: options.title,
            content: options.message
        )
        do {
            var stamp: Data?
            if let cost = recipient.stampCost {
                let start = Date()
                let result = try await LXMFMessage.generateStamp(messageID: try message.hash(), cost: cost)
                stamp = result.stamp
                stampInfo = String(format: "cost %.3f, value %.2f, %llu rounds, %.2f s", cost, result.value, result.rounds,
                                   Date().timeIntervalSince(start))
                emit("\(now()) Message stamp generated: \(stampInfo!)")
            } else {
                stampInfo = "none required"
            }
            let built = try LXMFOpportunisticDelivery.build(message: message, signer: identity, recipient: recipient, stamp: stamp)

            // Local checks on the exact bytes before they leave.
            let unpacked = try LXMFMessage.unpack(built.packed.bytes)
            let packet = try Packet(raw: built.packet)
            guard unpacked.signatureValid(senderPublicKey: identity.publicKey), unpacked.hash == built.packed.hash,
                  String(data: unpacked.content, encoding: .utf8) == options.message,
                  packet.destinationHash == recipient.destinationHash, packet.packetHash == built.packetHash else {
                failure = "the message failed the local checks"
                emit("\(now()) NOT SENT: \(failure!)")
                return
            }
            delivery = built
            let header = packet.headerType == .header2 ? "HEADER_2 via \(packet.transportID?.hex ?? "-")" : "HEADER_1"
            emit("\(now()) MESSAGE >  sending \(built.packet.count) B (\(header), hops=\(packet.hops))"
                + "  message-hash=\(built.packed.hash.hex)  packet-hash=\(built.packetHash.hex)"
                + "  encrypted-to=\(built.ratchetID.map { "ratchet \($0.hex)" } ?? "identity key")")
            try await interface.send(packet: built.packet)
            let sentAt = Date()
            messageSentAt = sentAt
            emit("\(clock.string(from: sentAt)) MESSAGE >  sent once at \(utc.string(from: sentAt))."
                + " Listening for \(Self.seconds(options.listen)). No retry will be made.")
        } catch {
            failure = "\(error)"
            emit("\(now()) MESSAGE >  NOT SENT: \(error). No retry will be made.")
        }
    }

    /// Prints the totals collected during the run.
    private func printSummary(duration: TimeInterval) {
        emit("")
        emit("--- Summary ---")
        emit("Duration: \(String(format: "%.1f", duration)) s")
        emit("Sender identity:    \(identity.hash.hex)")
        emit("Sender destination: \(ourDestination.hex)")
        emit("Our announce: " + (announceSentAt.map { "sent once at \(utc.string(from: $0))" } ?? "not sent"))
        if let recipient {
            emit("Recipient: \(recipient.destinationHash.hex) name=\(recipient.displayName ?? "-")"
                + " seen at \(recipientSeenAt.map { utc.string(from: $0) } ?? "-")"
                + " stamp-cost=\(recipient.stampCost.map { String($0) } ?? "none")")
        } else {
            emit("Recipient: announce not received")
        }
        if let messageSentAt, let delivery {
            let packet = try? Packet(raw: delivery.packet)
            emit("Message sent: yes, once, at \(utc.string(from: messageSentAt))")
            emit("  message hash: \(delivery.packed.hash.hex)")
            emit("  packet hash:  \(delivery.packetHash.hex)")
            emit("  packet: \(delivery.packet.count) B, \(packet?.headerType == .header2 ? "HEADER_2" : "HEADER_1"),"
                + " next hop \(packet?.transportID?.hex ?? "-"), LXMF \(delivery.packed.bytes.count) B packed")
            emit("  encrypted to: \(delivery.ratchetID.map { "ratchet \($0.hex)" } ?? "identity key")")
            emit("  stamp: \(stampInfo ?? "-")")
        } else {
            emit("Message sent: NO" + (failure.map { " (\($0))" } ?? ""))
        }
        emit("Bytes sent: \(reported.bytesSent) (packets: \(reported.packetsSent), keepalives: \(reported.keepalivesSent))")
        if proofs.isEmpty {
            emit("Delivery proof: none received")
        } else {
            for (at, verdict, length) in proofs {
                emit("Delivery proof: \(verdict) (\(length) B) at \(utc.string(from: at)), \(sinceSend(at))")
            }
        }
        emit("Packets for our destination: \(forUs.count)")
        for line in forUs {
            emit("  \(line)")
        }
        emit("Other packets: \(otherPackets)")
    }

    /// Printable name of a packet type.
    private static func name(of type: Packet.PacketType) -> String {
        switch type {
        case .data: return "data"
        case .announce: return "announce"
        case .linkRequest: return "linkrequest"
        case .proof: return "proof"
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--help") || arguments.contains("-h") {
    emit(SendOptions.usage)
    exit(0)
}
guard let options = SendOptions.parse(arguments) else {
    emitError(SendOptions.usage)
    exit(2)
}

let identity: Identity
do {
    let (loaded, created) = try IdentityFile.loadOrCreate(at: options.identityPath)
    identity = loaded
    emit(created ? "Created a new identity in \(options.identityPath) (mode 0600)" : "Loaded the identity from \(options.identityPath)")
} catch {
    emitError("rnssend: \(error)")
    exit(3)
}
emit("  Sender identity hash:       \(identity.hash.hex)")
emit("  Sender lxmf.delivery:       \(identity.destinationHash(for: .lxmfDelivery).hex)")
emit("  Recipient lxmf.delivery:    \(options.recipient.hex)")

var ourAnnounce: LXMFDeliveryAnnounce?
if let name = options.announceName {
    do {
        let (announce, search) = try await LXMFDeliveryAnnounce.generate(identity: identity, displayName: name)
        ourAnnounce = announce
        emit(String(format: "Our announce prepared: stamp value %.2f after %llu rounds", search.value, search.rounds))
    } catch {
        emitError("rnssend: our announce failed the local checks, nothing was sent: \(error)")
        exit(3)
    }
}
emit("THIS RUN TRANSMITS ONE LXMF MESSAGE" + (ourAnnounce != nil ? " AND ONE ANNOUNCE" : "")
    + " to \(options.host):\(options.port)")
let exitCode = await Sender(options: options, identity: identity, ourAnnounce: ourAnnounce).run()
exit(exitCode)

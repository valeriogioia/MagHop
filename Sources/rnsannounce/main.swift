// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import os

/// Command-line options of the announce tool.
struct AnnounceOptions {
    var host: String
    var port: UInt16
    var identityPath: String
    var displayName: String
    var value: Double = Stamp.defaultDestinationValue
    var listen: Double = 60

    /// Seconds between connecting and sending the announce.
    static let sendDelay: Double = 2

    static let usage = """
        usage: rnsannounce <host> <port> --identity <file> --name <display name>
                           [--value N] [--listen SECONDS]

        THIS TOOL TRANSMITS. It connects to a Reticulum node over TCP and sends
        exactly one stamped lxmf.delivery announce, then listens and reports
        what comes back. Every node that accepts the announce rebroadcasts it,
        so it can travel beyond the node you connect to. Nodes rate-limit
        announces per destination: do not run it in a loop.

          --identity FILE   identity file: the 64-byte private key of the reference
                            format (RNS.Identity.to_file). Created with mode 0600
                            when it does not exist, and reused on later runs.
          --name NAME       display name to announce
          --value N         value the announce stamp must reach (default: 25)
          --listen SECONDS  how long to listen after sending (default: 60)

        Besides the announce, the tool sends only empty HDLC frames (7E 7E) as
        keepalives. Before connecting it checks the announce locally and aborts
        when a default node would not accept it.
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
    static func parse(_ arguments: [String]) -> AnnounceOptions? {
        var positional: [String] = []
        var identityPath: String?
        var displayName: String?
        var value: Double?
        var listen: Double?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if let found = Self.value(of: "--identity", in: arguments, at: &index) {
                guard let found, !found.isEmpty else { return nil }
                identityPath = found
            } else if let found = Self.value(of: "--name", in: arguments, at: &index) {
                guard let found else { return nil }
                displayName = found
            } else if let found = Self.value(of: "--value", in: arguments, at: &index) {
                guard let found, let number = Double(found) else { return nil }
                value = number
            } else if let found = Self.value(of: "--listen", in: arguments, at: &index) {
                guard let found, let number = Double(found) else { return nil }
                listen = number
            } else if argument.hasPrefix("--") {
                return nil
            } else {
                positional.append(argument)
            }
            index += 1
        }
        guard positional.count == 2, let port = UInt16(positional[1]), port != 0,
              let identityPath, let displayName else { return nil }
        if let value, !(value.isFinite && value > 0 && value < Stamp.costCap) { return nil }
        if let listen, !(listen.isFinite && listen > 0) { return nil }
        var options = AnnounceOptions(host: positional[0], port: port, identityPath: identityPath, displayName: displayName)
        if let value {
            options.value = value
        }
        if let listen {
            options.listen = listen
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

/// One copy of our announce received back from the node.
struct Echo {
    let receivedAt: Date
    let headerType: Packet.HeaderType
    let hops: Int
    let transportID: Data?
    let context: UInt8
    /// True when the frame is byte for byte the packet that was sent.
    let identicalToSent: Bool
    /// True when the random hash and the signature are those of the announce
    /// that was sent, so it is that announce and not an older or newer one.
    let sameAnnounce: Bool
    let valid: Bool
    let acceptedByDefaultNode: Bool
}

/// The tool: connects, sends the announce once, listens, and prints a summary.
@MainActor
final class Announcer {
    private let options: AnnounceOptions
    private let prepared: LXMFDeliveryAnnounce
    private var reported = TCPClientInterface.Statistics()
    private var connectedAt: Date?
    private var sendStartedAt: Date?
    private var sentAt: Date?
    private var sendAttempted = false
    private var sendError: String?
    private var echoes: [Echo] = []
    private var otherPacketsByType: [Packet.PacketType: Int] = [:]
    private var otherAnnounces: Set<Data> = []
    private var packetsForOurDestination = 0
    private var pathRequestsForUs = 0
    private var unparseable = 0
    private let clock: DateFormatter
    private let utc: DateFormatter

    /// Creates the tool for the given options and an announce that was already checked.
    init(options: AnnounceOptions, prepared: LXMFDeliveryAnnounce) {
        self.options = options
        self.prepared = prepared
        clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss.SSS"
        utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS'Z'"
    }

    /// Runs until the listening time has passed, an interrupt, or the end of
    /// the connection. Returns the process exit code.
    func run() async -> Int32 {
        let interface = TCPClientInterface(host: options.host, port: options.port)
        let stopRequested = OSAllocatedUnfairLock(initialState: false)
        /// Marks the stop as intentional and closes the connection.
        let requestStop: @Sendable () -> Void = {
            stopRequested.withLock { $0 = true }
            interface.stop()
        }

        // Replace the default handlers so that an interrupt still prints the summary.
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

        var sender: Task<Void, Never>?
        var connectionFailed = false
        for await event in stream {
            reportTransport(interface.statistics)
            switch event {
            case .state(.connecting):
                break
            case .state(.connected):
                connectedAt = Date()
                emit("\(now()) Connected. Sending the announce in \(Self.seconds(AnnounceOptions.sendDelay))")
                sender = Task {
                    try? await Task.sleep(for: .seconds(AnnounceOptions.sendDelay))
                    guard !Task.isCancelled, !stopRequested.withLock({ $0 }) else { return }
                    await self.sendAnnounce(through: interface)
                    guard self.sendError == nil else {
                        requestStop()
                        return
                    }
                    try? await Task.sleep(for: .seconds(self.options.listen), tolerance: .milliseconds(100))
                    if !Task.isCancelled { requestStop() }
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
        sender?.cancel()
        poller.cancel()
        reportTransport(interface.statistics)

        printSummary(duration: Date().timeIntervalSince(started))
        if sentAt == nil || sendError != nil {
            return 1
        }
        return connectionFailed ? 1 : 0
    }

    /// Sends the announce, once. There is no retry: a second call does nothing.
    private func sendAnnounce(through interface: TCPClientInterface) async {
        guard !sendAttempted else { return }
        sendAttempted = true
        let start = Date()
        sendStartedAt = start
        emit("\(clock.string(from: start)) ANNOUNCE >  sending \(prepared.packet.count) B"
            + " (\(HDLC.frame(prepared.packet).count) B framed) for dest=\(prepared.destinationHash.hex)")
        do {
            try await interface.send(packet: prepared.packet)
            let done = Date()
            sentAt = done
            emit("\(clock.string(from: done)) ANNOUNCE >  sent at \(utc.string(from: done))."
                + " Listening for \(Self.seconds(options.listen)). No retry will be made.")
        } catch {
            sendError = String(describing: error)
            emit("\(now()) ANNOUNCE >  NOT SENT: \(error). No retry will be made.")
        }
    }

    /// Current local time with milliseconds, for the line prefix.
    private func now() -> String {
        clock.string(from: Date())
    }

    /// Formats a duration in seconds with one decimal.
    private static func seconds(_ value: TimeInterval) -> String {
        String(format: "%.1f s", value)
    }

    /// Formats a delay after the send in seconds with three decimals.
    private func sinceSend(_ date: Date) -> String {
        guard let sentAt else { return "before the send" }
        return String(format: "%+.3f s after the send", date.timeIntervalSince(sentAt))
    }

    /// Prints the first bytes received and each keepalive sent or received.
    private func reportTransport(_ current: TCPClientInterface.Statistics) {
        if reported.bytesReceived == 0, current.bytesReceived > 0 {
            let at = current.firstByteReceivedAt ?? Date()
            emit("\(clock.string(from: at)) First bytes received from the node")
        }
        if current.keepalivesSent > reported.keepalivesSent {
            let at = current.lastKeepaliveSentAt ?? Date()
            emit("\(clock.string(from: at)) KEEPALIVE >  sent 7E 7E  #\(current.keepalivesSent)")
        }
        if current.keepalivesReceived > reported.keepalivesReceived {
            let at = current.lastKeepaliveReceivedAt ?? Date()
            emit("\(clock.string(from: at)) KEEPALIVE <  received 7E 7E  #\(current.keepalivesReceived)")
        }
        reported = current
    }

    /// Parses one frame received from the node and prints it. Copies of our
    /// announce, and packets that concern our destination, are highlighted.
    private func handle(_ frame: Data) {
        let receivedAt = Date()
        let packet: Packet
        do {
            packet = try Packet(raw: frame)
        } catch {
            unparseable += 1
            emit("\(now()) UNPARSEABLE  \(error), \(frame.count) B")
            return
        }

        let type = Self.name(of: packet.packetType).uppercased().padding(toLength: 11, withPad: " ", startingAt: 0)
        let destination = Self.name(of: packet.destinationType).padding(toLength: 6, withPad: " ", startingAt: 0)
        let via = packet.transportID.map { "  via=\($0.hex)" } ?? ""
        emit("\(clock.string(from: receivedAt)) \(type)  \(destination)  hops=\(packet.hops)"
            + "  dest=\(packet.destinationHash.hex)  \(frame.count) B\(via)")

        let isOurs = packet.destinationHash == prepared.destinationHash
        if packet.packetType == .announce {
            let announce = try? Announce(packet: packet)
            if let announce {
                printAnnounce(announce)
            } else {
                emit("         announce  MALFORMED")
            }
            if isOurs {
                recordEcho(packet: packet, announce: announce, frame: frame, receivedAt: receivedAt)
                return
            }
            otherAnnounces.insert(packet.destinationHash)
        } else if isOurs {
            packetsForOurDestination += 1
            emit("         >>> \(Self.name(of: packet.packetType).uppercased()) PACKET FOR OUR DESTINATION"
                + " (\(sinceSend(receivedAt)))")
        } else if packet.packetType == .data, packet.destinationHash == PathRequest.controlDestinationHash,
                  let request = PathRequest(data: packet.data), request.destinationHash == prepared.destinationHash {
            pathRequestsForUs += 1
            emit("         >>> PATH REQUEST FOR OUR DESTINATION (\(sinceSend(receivedAt)))")
        }
        otherPacketsByType[packet.packetType, default: 0] += 1
    }

    /// Prints the details of an announce, as `rnsprobe` does.
    private func printAnnounce(_ announce: Announce) {
        let aspect = announce.aspect?.rawValue ?? "unknown(\(announce.nameHash.hex))"
        var fields = ["aspect=\(aspect)"]
        fields.append("name=" + (announce.displayName.map { "\"\($0)\"" } ?? "-"))
        fields.append("signature=" + (announce.signatureValid ? "valid" : "INVALID"))
        fields.append("destination-hash=" + (announce.destinationHashValid ? "valid" : "INVALID"))
        fields.append("stamp=" + (announce.stampValue.map { String(format: "%.2f", $0) } ?? "-"))
        fields.append("app-data=\(announce.appData.count)B")
        emit("         announce  " + fields.joined(separator: "  "))
    }

    /// Records and prints a copy of our announce received from the node.
    private func recordEcho(packet: Packet, announce: Announce?, frame: Data, receivedAt: Date) {
        let ours = prepared.announce
        let echo = Echo(
            receivedAt: receivedAt,
            headerType: packet.headerType,
            hops: packet.hops,
            transportID: packet.transportID,
            context: packet.context,
            identicalToSent: frame == prepared.packet,
            sameAnnounce: announce.map { $0.randomHash == ours.randomHash && $0.signature == ours.signature } ?? false,
            valid: announce?.isValid ?? false,
            acceptedByDefaultNode: announce?.isAcceptedByDefaultNode ?? false
        )
        echoes.append(echo)
        emit("         >>> OUR ANNOUNCE CAME BACK  " + describe(echo))
    }

    /// One-line description of a copy of our announce.
    private func describe(_ echo: Echo) -> String {
        var fields = ["header=\(Self.name(of: echo.headerType))", "hops=\(echo.hops)"]
        fields.append("transport-id=" + (echo.transportID?.hex ?? "-"))
        fields.append(String(format: "context=0x%02x", echo.context))
        fields.append("identical-bytes=" + (echo.identicalToSent ? "yes" : "no"))
        fields.append("same-announce=" + (echo.sameAnnounce ? "yes" : "no"))
        fields.append("valid=" + (echo.valid ? "yes" : "no"))
        fields.append("accepted-by-default-node=" + (echo.acceptedByDefaultNode ? "yes" : "no"))
        fields.append(sinceSend(echo.receivedAt))
        return fields.joined(separator: "  ")
    }

    /// Prints the totals collected during the run.
    private func printSummary(duration: TimeInterval) {
        emit("")
        emit("--- Summary ---")
        emit("Duration: \(String(format: "%.1f", duration)) s")
        emit("Identity hash:            \(prepared.identityHash.hex)")
        emit("lxmf.delivery destination: \(prepared.destinationHash.hex)")
        if let sentAt {
            emit("Announce sent: yes, once, at \(utc.string(from: sentAt))"
                + " (\(prepared.packet.count) B packet, \(HDLC.frame(prepared.packet).count) B framed,"
                + " stamp value \(String(format: "%.2f", prepared.stampValue)))")
        } else if let sendError {
            emit("Announce sent: NO, the send failed: \(sendError)")
        } else {
            emit("Announce sent: NO, nothing was transmitted")
        }
        emit("Bytes sent: \(reported.bytesSent) (packets: \(reported.packetsSent), keepalives: \(reported.keepalivesSent))")
        emit("Bytes received: \(reported.bytesReceived) (keepalives: \(reported.keepalivesReceived))")
        if echoes.isEmpty {
            emit("Our announce came back: no")
        } else {
            emit("Our announce came back: yes, \(echoes.count) time(s)")
            for echo in echoes {
                emit("  \(clock.string(from: echo.receivedAt))  " + describe(echo))
            }
        }
        emit("Other packets for our destination: \(packetsForOurDestination)")
        emit("Path requests for our destination: \(pathRequestsForUs)")
        let others = otherPacketsByType.values.reduce(0, +)
        emit("Other packets received: \(others)")
        for type in [Packet.PacketType.data, .announce, .linkRequest, .proof] {
            let label = Self.name(of: type).padding(toLength: 12, withPad: " ", startingAt: 0)
            emit("  \(label) \(otherPacketsByType[type, default: 0])")
        }
        emit("  announced destinations other than ours: \(otherAnnounces.count)")
        emit("Unparseable frames: \(unparseable)")
    }

    /// Printable name of a header type.
    private static func name(of type: Packet.HeaderType) -> String {
        switch type {
        case .header1: return "HEADER_1"
        case .header2: return "HEADER_2"
        }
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

    /// Printable name of a destination type.
    private static func name(of type: Packet.DestinationType) -> String {
        switch type {
        case .single: return "single"
        case .group: return "group"
        case .plain: return "plain"
        case .link: return "link"
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--help") || arguments.contains("-h") {
    emit(AnnounceOptions.usage)
    exit(0)
}
guard let options = AnnounceOptions.parse(arguments) else {
    emitError(AnnounceOptions.usage)
    exit(2)
}

let identity: Identity
do {
    let (loaded, created) = try IdentityFile.loadOrCreate(at: options.identityPath)
    identity = loaded
    emit(created
        ? "Created a new identity in \(options.identityPath) (mode 0600)"
        : "Loaded the identity from \(options.identityPath)")
    if let mode = IdentityFile.permissions(at: options.identityPath), mode & 0o077 != 0 {
        emitError(String(format: "warning: the identity file is readable by others (mode %o)", mode))
    }
} catch {
    emitError("rnsannounce: \(error)")
    exit(3)
}

let destinationHash = identity.destinationHash(fullName: LXMFDeliveryAnnounce.fullName)
emit("")
emit("  Identity hash:              \(identity.hash.hex)")
emit("  lxmf.delivery destination:  \(destinationHash.hex)")
emit("")
emit("Generating the announce stamp at value \(options.value)...")

let prepared: LXMFDeliveryAnnounce
do {
    let started = Date()
    let (announce, search) = try await LXMFDeliveryAnnounce.generate(
        identity: identity, displayName: options.displayName, value: options.value
    )
    prepared = announce
    emit(String(format: "Stamp found: value %.2f after %llu rounds in %.1f s", search.value, search.rounds,
                Date().timeIntervalSince(started)))
} catch {
    emitError("rnsannounce: the announce failed the local checks, nothing was sent: \(error)")
    exit(3)
}

// Checked again here, on the exact bytes that will be sent, before connecting.
guard let packet = try? Packet(raw: prepared.packet), let check = try? Announce(packet: packet),
      check.isValid, check.isAcceptedByDefaultNode else {
    emitError("rnsannounce: the announce failed the local checks, nothing was sent")
    exit(3)
}
emit("Local check: valid=yes accepted-by-default-node=yes stamp=\(String(format: "%.2f", prepared.stampValue))"
    + " name=\"\(check.displayName ?? "-")\" size=\(prepared.packet.count) B")
emit("THIS RUN TRANSMITS ONE ANNOUNCE to \(options.host):\(options.port)")
let exitCode = await Announcer(options: options, prepared: prepared).run()
exit(exitCode)

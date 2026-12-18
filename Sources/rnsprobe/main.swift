// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import os

/// Command-line options of the probe.
struct ProbeOptions {
    var host: String
    var port: UInt16
    var seconds: Double?
    var keepalive: Double = TCPClientInterface.defaultKeepaliveInterval

    static let usage = """
        usage: rnsprobe <host> <port> [--seconds N] [--keepalive N]

        Connects to a Reticulum node over TCP and prints every packet and
        announce it receives. It never sends a Reticulum packet. The only bytes
        it sends are empty HDLC frames (7E 7E) as keepalives: one right after
        connecting, then one every --keepalive seconds.

          --seconds N     stop after N seconds (default: run until interrupted)
          --keepalive N   seconds between two keepalive frames, at least 1 (default: 30)
        """

    /// Reads the value of the option `name` at `index`, written either as
    /// `--name value` or as `--name=value`. Returns nil when the argument is
    /// another option, and `.some(nil)` when the value is missing or not a number.
    /// Advances `index` past a separate value.
    private static func value(of name: String, in arguments: [String], at index: inout Int) -> Double?? {
        let argument = arguments[index]
        if argument == name {
            index += 1
            guard index < arguments.count else { return .some(nil) }
            return .some(Double(arguments[index]))
        }
        if argument.hasPrefix(name + "=") {
            return .some(Double(argument.dropFirst(name.count + 1)))
        }
        return nil
    }

    /// Parses the arguments that follow the program name. Returns nil when they are not valid.
    static func parse(_ arguments: [String]) -> ProbeOptions? {
        var positional: [String] = []
        var seconds: Double?
        var keepalive: Double?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if let option = value(of: "--seconds", in: arguments, at: &index) {
                guard let number = option else { return nil }
                seconds = number
            } else if let option = value(of: "--keepalive", in: arguments, at: &index) {
                guard let number = option else { return nil }
                keepalive = number
            } else if argument.hasPrefix("-") {
                return nil
            } else {
                positional.append(argument)
            }
            index += 1
        }
        guard positional.count == 2, let port = UInt16(positional[1]), port != 0 else { return nil }
        if let seconds, !(seconds.isFinite && seconds > 0) { return nil }
        if let keepalive, !(keepalive.isFinite && keepalive >= 1) { return nil }
        var options = ProbeOptions(host: positional[0], port: port, seconds: seconds)
        if let keepalive {
            options.keepalive = keepalive
        }
        return options
    }
}

/// Counters collected while the probe runs.
struct ProbeStatistics {
    var frames = 0
    var packetsByType: [Packet.PacketType: Int] = [:]
    var ifacProtected = 0
    var tooShort = 0
    var announcesValid = 0
    var announcesBadSignature = 0
    var announcesBadDestinationHash = 0
    var announcesMalformed = 0
    var announcesStamped = 0
    var announcesByAspect: [String: Int] = [:]
    var announcedDestinations: Set<Data> = []

    /// Frames that could not be parsed as packets.
    var unparseable: Int { ifacProtected + tooShort }
    /// Announces that failed a validation check or could not be parsed.
    var announcesInvalid: Int { announcesBadSignature + announcesBadDestinationHash + announcesMalformed }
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

/// The probe: connects, prints what arrives, and prints a summary at the end.
@MainActor
final class Probe {
    private let options: ProbeOptions
    private var statistics = ProbeStatistics()
    /// The transport counters that have already been printed.
    private var reported = TCPClientInterface.Statistics()
    /// Seconds between consecutive keepalives received from the node.
    private var keepaliveSpacings: [TimeInterval] = []
    private var connectedAt: Date?
    private let clock: DateFormatter
    private let stamp: DateFormatter

    /// Creates a probe for the given options.
    init(options: ProbeOptions) {
        self.options = options
        clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss"
        stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(identifier: "UTC")
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss'Z'"
    }

    /// Runs until the time limit, an interrupt, or the end of the connection.
    /// Returns the process exit code.
    func run() async -> Int32 {
        let interface = TCPClientInterface(host: options.host, port: options.port, keepaliveInterval: options.keepalive)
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
        emit("\(now()) Connecting to \(options.host):\(options.port)"
            + " (no Reticulum packets sent, empty-frame keepalive every \(Self.seconds(options.keepalive)))")
        let stream = interface.start()

        // The interface reports keepalives through its counters, not through
        // events, so poll them a few times per second.
        let poller = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200), tolerance: .milliseconds(50))
                self.reportTransport(interface.statistics)
            }
        }

        var timer: Task<Void, Never>?
        if let seconds = options.seconds {
            timer = Task {
                try? await Task.sleep(for: .seconds(seconds), tolerance: .milliseconds(100))
                if !Task.isCancelled { requestStop() }
            }
        }

        var connectionFailed = false
        for await event in stream {
            reportTransport(interface.statistics)
            switch event {
            case .state(.connecting):
                break
            case .state(.connected):
                connectedAt = Date()
                emit("\(now()) Connected")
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
        timer?.cancel()
        poller.cancel()
        reportTransport(interface.statistics)

        printSummary(duration: Date().timeIntervalSince(started))
        return connectionFailed ? 1 : 0
    }

    /// Current local time, for the line prefix.
    private func now() -> String {
        clock.string(from: Date())
    }

    /// Formats a duration in seconds with one decimal.
    private static func seconds(_ value: TimeInterval) -> String {
        String(format: "%.1f s", value)
    }

    /// Prints what changed in the transport counters since the last call:
    /// the first bytes received, and each keepalive sent or received.
    private func reportTransport(_ current: TCPClientInterface.Statistics) {
        if reported.bytesReceived == 0, current.bytesReceived > 0 {
            let at = current.firstByteReceivedAt ?? Date()
            let delay = connectedAt.map { ", \(Self.seconds(at.timeIntervalSince($0))) after connecting" } ?? ""
            emit("\(clock.string(from: at)) First bytes received from the node\(delay)")
        }
        if current.keepalivesSent > reported.keepalivesSent {
            let at = current.lastKeepaliveSentAt ?? Date()
            let count = current.keepalivesSent - reported.keepalivesSent
            let many = count > 1 ? " (\(count) since the last report)" : ""
            emit("\(clock.string(from: at)) KEEPALIVE >  sent 7E 7E  #\(current.keepalivesSent)\(many)")
        }
        if current.keepalivesReceived > reported.keepalivesReceived {
            let at = current.lastKeepaliveReceivedAt ?? Date()
            let count = current.keepalivesReceived - reported.keepalivesReceived
            var details = count > 1 ? " (\(count) since the last report)" : ""
            if count == 1, let previous = reported.lastKeepaliveReceivedAt {
                let spacing = at.timeIntervalSince(previous)
                keepaliveSpacings.append(spacing)
                details += "  \(Self.seconds(spacing)) after the previous one"
            }
            emit("\(clock.string(from: at)) KEEPALIVE <  received 7E 7E  #\(current.keepalivesReceived)\(details)")
        }
        reported = current
    }

    /// Parses one frame, prints it, and updates the counters.
    private func handle(_ frame: Data) {
        statistics.frames += 1
        let packet: Packet
        do {
            packet = try Packet(raw: frame)
        } catch .ifacProtected {
            statistics.ifacProtected += 1
            emit("\(now()) UNPARSEABLE  IFAC-protected frame, \(frame.count) B")
            return
        } catch {
            statistics.tooShort += 1
            emit("\(now()) UNPARSEABLE  frame too short, \(frame.count) B")
            return
        }
        statistics.packetsByType[packet.packetType, default: 0] += 1

        let type = Self.name(of: packet.packetType).uppercased().padding(toLength: 11, withPad: " ", startingAt: 0)
        let destination = Self.name(of: packet.destinationType).padding(toLength: 6, withPad: " ", startingAt: 0)
        let via = packet.transportID.map { "  via=\($0.hex)" } ?? ""
        emit("\(now()) \(type)  \(destination)  hops=\(packet.hops)  dest=\(packet.destinationHash.hex)  \(frame.count) B\(via)")

        if packet.packetType == .announce {
            handleAnnounce(packet)
        }
    }

    /// Validates an announce packet, prints its details, and updates the counters.
    private func handleAnnounce(_ packet: Packet) {
        let announce: Announce
        do {
            announce = try Announce(packet: packet)
        } catch {
            statistics.announcesMalformed += 1
            emit("         announce  MALFORMED (\(error))")
            return
        }

        if announce.isValid {
            statistics.announcesValid += 1
        } else if !announce.signatureValid {
            statistics.announcesBadSignature += 1
        } else {
            statistics.announcesBadDestinationHash += 1
        }
        let aspect = announce.aspect?.rawValue ?? "unknown(\(announce.nameHash.hex))"
        statistics.announcesByAspect[announce.aspect?.rawValue ?? "unknown", default: 0] += 1
        statistics.announcedDestinations.insert(announce.destinationHash)

        var fields = ["aspect=\(aspect)"]
        fields.append("name=" + (announce.displayName.map { "\"\($0)\"" } ?? "-"))
        fields.append("signature=" + (announce.signatureValid ? "valid" : "INVALID"))
        fields.append("destination-hash=" + (announce.destinationHashValid ? "valid" : "INVALID"))
        fields.append("emitted=" + (announce.emittedAt.map { stamp.string(from: $0) } ?? "-"))
        if announce.ratchet != nil {
            fields.append("ratchet=yes")
        }
        if let cost = announce.stampCost {
            fields.append("lxmf-stamp-cost=\(cost)")
        }
        if let destinationStamp = announce.destinationStamp {
            statistics.announcesStamped += 1
            fields.append("announce-stamp=\(destinationStamp.leadingZeroBits)bits")
        }
        fields.append("app-data=\(announce.appData.count)B")
        emit("         announce  " + fields.joined(separator: "  "))
    }

    /// Prints the totals collected during the run.
    private func printSummary(duration: TimeInterval) {
        emit("")
        emit("--- Summary ---")
        emit("Duration: \(String(format: "%.1f", duration)) s")
        emit("Bytes received: \(reported.bytesReceived)")
        emit("Bytes sent: \(reported.bytesSent) (empty-frame keepalives only)")
        emit("Keepalives sent: \(reported.keepalivesSent)")
        var spacing = ""
        if let shortest = keepaliveSpacings.min(), let longest = keepaliveSpacings.max() {
            let average = keepaliveSpacings.reduce(0, +) / Double(keepaliveSpacings.count)
            spacing = " (spacing: min \(Self.seconds(shortest)), average \(Self.seconds(average)), max \(Self.seconds(longest)))"
        }
        emit("Keepalives received: \(reported.keepalivesReceived)\(spacing)")
        if let first = reported.firstByteReceivedAt, let connectedAt {
            emit("First byte received: \(Self.seconds(first.timeIntervalSince(connectedAt))) after connecting")
        } else {
            emit("First byte received: never")
        }
        emit("Last byte received at: " + (reported.lastByteReceivedAt.map { clock.string(from: $0) } ?? "never"))
        emit("Frames received: \(statistics.frames)")
        let parsed = statistics.packetsByType.values.reduce(0, +)
        emit("Packets parsed: \(parsed)")
        for type in [Packet.PacketType.data, .announce, .linkRequest, .proof] {
            let label = Self.name(of: type).padding(toLength: 12, withPad: " ", startingAt: 0)
            emit("  \(label) \(statistics.packetsByType[type, default: 0])")
        }
        emit("Announces: \(statistics.announcesValid) valid, \(statistics.announcesInvalid) invalid"
            + " (bad signature: \(statistics.announcesBadSignature),"
            + " bad destination hash: \(statistics.announcesBadDestinationHash),"
            + " malformed: \(statistics.announcesMalformed))")
        emit("  unique destinations: \(statistics.announcedDestinations.count)")
        emit("  with announce stamp: \(statistics.announcesStamped)")
        for (aspect, count) in statistics.announcesByAspect.sorted(by: { $0.key < $1.key }) {
            emit("  \(aspect): \(count)")
        }
        emit("Unparseable frames: \(statistics.unparseable)"
            + " (IFAC-protected: \(statistics.ifacProtected), too short: \(statistics.tooShort))")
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
    emit(ProbeOptions.usage)
    exit(0)
}
guard let options = ProbeOptions.parse(arguments) else {
    emitError(ProbeOptions.usage)
    exit(2)
}
let exitCode = await Probe(options: options).run()
exit(exitCode)

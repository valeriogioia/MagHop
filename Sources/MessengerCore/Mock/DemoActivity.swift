// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

/// Sample engine lines for the activity log of the demo network (`--mock`), so the log, its
/// filters, the details and the export can be seen without a real node. The lines use the
/// engine's own formats and the demo network's peers and relay.
public enum DemoActivity {
    /// The sample lines with their age in seconds, oldest first.
    ///
    /// - Parameters:
    ///   - server: The demo server's host and port.
    ///   - serverID: The demo server's stable id, as the engine names it in pauses.
    ///   - now: The time the sample ends at.
    public static func lines(server: String, serverID: UUID, now: Date) -> [ActivityCapture] {
        let alice = DemoNetwork.peers[0].destination.hex
        let bob = DemoNetwork.peers[1].destination.hex
        let relay = DemoNetwork.northRidge.destination.hex
        let link = "c0ffee00d15ea5e0b0a7f00d1e57ab1e"
        let otherLink = "9a0c3651568d14ea3b6fd26b973eee71"
        let host = server.split(separator: ":").dropLast().joined(separator: ":")
        let message = "6F1C2A4E-8B3D-4F5A-9C7E-2D1B0A3F4E5D"
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss.SSS"
        let nextCheck = clock.string(from: now.addingTimeInterval(420))
        let resume = clock.string(from: now.addingTimeInterval(480))
        let samples: [(TimeInterval, String)] = [
            (36_000, "Connecting to \(server)"),
            (35_990, "Connected to \(server)"),
            (35_940, "INBOX checking \(relay)"),
            (35_900, "INBOX done: 0 new messages"),
            (35_200, "LINK opening to \(bob) (2 hops)"),
            (35_180, "LINK \(otherLink) to \(bob) closed: timed out"),
            (34_900, "PATH to \(alice) through \(server), 2 hops"),
            (100, "Connecting to \(server)"),
            (98, "TUNNEL SYNTHESIS <  server rnsd 1.0.0, transport on, announce cost 0.00, path request cost 0.00, transport id \(otherLink)"),
            (96, "Connected to \(server)"),
            (95, "SENT >  ANNOUNCE  345 B"),
            (94, "ANNOUNCE <  name=\"Alice\"  dest=\(alice)  hops=1"),
            (92, "PATH to \(alice) through \(server), 1 hops"),
            (90, "LINK opening to \(alice) (1 hops)"),
            (88, "LINK \(link) to \(alice) established, rtt 0.412 s, mtu 500"),
            (80, "MESSAGE \(message) queued for \(alice) (24 B)"),
            (78, "MESSAGE \(message) delivered over link \(link)"),
            (60, "INBOX checking \(relay)"),
            (48, "INBOX \(relay) unreachable: link timed out"),
            (36, "INBOX failed: no propagation node answered; next check at \(nextCheck)"),
            (24, "SHORT SESSION 3 on \(host) (1.2 s)"),
            (23, "Not connecting to \(serverID.uuidString) until \(resume): Paused to protect your network address: the server closed several connections within seconds"),
            (10, "BACKGROUND app returned to the foreground"),
        ]
        return samples.map { ActivityCapture(date: now.addingTimeInterval(-$0.0), line: $0.1) }
    }

    /// Records the sample in an empty log.
    @MainActor
    public static func seed(_ log: ActivityLog, server: ServerEntry, now: Date = Date()) {
        guard log.events.isEmpty else { return }
        for capture in lines(server: server.address, serverID: server.id, now: now) {
            log.record(capture)
        }
    }

    /// A busy server (`--activity-rate`): fills the log to its limit with sample events of the
    /// last two days, then records `rate` more a second for as long as the log exists.
    @MainActor
    public static func flood(_ log: ActivityLog, server: ServerEntry, rate: Double) {
        let sample = lines(server: server.address, serverID: server.id, now: Date()).map(\.line)
        let limit = log.retention.maximumCount
        let step: TimeInterval = 2 * 24 * 3600 / Double(limit)
        let start = Date()
        for index in 0..<limit {
            let age = Double(limit - index) * step
            log.record(line: sample[index % sample.count], at: start.addingTimeInterval(-age))
        }
        Task { @MainActor [weak log] in
            var index = 0
            while let log {
                log.record(line: sample[index % sample.count])
                index += 1
                try? await Task.sleep(for: .seconds(1 / rate))
            }
        }
    }
}
#endif

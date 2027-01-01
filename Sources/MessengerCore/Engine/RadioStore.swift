// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What must outlive the app for our radio to stay within its rules: the airtime of the last hour,
/// and when it last carried our announce.
///
/// The airtime is about the air and not about an identity, so it is kept apart from the identity's data
/// and stays when the identity is replaced; what belongs to the identity goes (`forgetIdentity()`). Each packet is written down as soon as the radio took it. A
/// file that cannot be read counts as an hour used up: a restart must never give a fresh budget.
///
/// It also has the clock of the budget. While the app runs that clock follows the time since the device
/// started, which goes on during sleep and which nobody can set. After a restart of the app two clocks
/// tell how long it was gone, and the shorter time counts. So a clock that was set forward gives no
/// fresh budget, and one that was set back blocks the radio for an hour at most.
public final class RadioStore: @unchecked Sendable {
    /// What is saved.
    struct Record: Codable, Equatable, Sendable {
        var budget = RadioBudget()
        /// The address that the next four values belong to. A record without it is that of the address
        /// that uses the radio next.
        var owner: Data?
        /// When the radio last carried our announce.
        var announcedAt: Date?
        /// When it last carried our answer to a path request.
        var answeredAt: Date?
        /// The latest emission time that only the radio carried. A node that hears us both ways goes
        /// by the latest one, so the servers need a newer announce when they are back.
        var latestEmission: Date?
        /// Copies of each message that the radio took. Without it a restart would send three more.
        var copies: [UUID: Copies]?
        /// When this was written.
        var written: Moment?

        /// Forgets what belongs to an identity. The airtime stays.
        mutating func forgetIdentity() {
            owner = nil
            announcedAt = nil
            answeredAt = nil
            latestEmission = nil
            copies = nil
        }
    }

    /// How often the radio carried a message.
    struct Copies: Codable, Equatable, Sendable {
        var count: Int
        /// When it carried the latest one.
        var at: Date
        /// Whether a server had the message when the latest copy left, or sent it since. Missing in earlier files.
        var isWithServers: Bool?
    }

    /// One moment on three clocks.
    struct Moment: Codable, Equatable, Sendable {
        /// The clock of the budget.
        let budget: Date
        /// The clock of the device, which the user or the network can set.
        let wall: Date
        /// Seconds since the device started, sleep included.
        let uptime: TimeInterval
    }

    /// Seconds after which the copies of a message are forgotten: longer than any message is tried.
    static let copiesLifetime: TimeInterval = 48 * 3600
    /// Most messages whose copies are remembered.
    static let maximumCopies = 512

    private let file: URL?
    private let lock = NSLock()
    private let wall: @Sendable () -> Date
    /// Seconds since the device started, or nil when the caller's clock counts, as in tests.
    private let uptime: (@Sendable () -> TimeInterval)?
    /// What the clock of the budget showed when the device started.
    private let base: Date
    // Guarded by `lock`.
    private var saved: Record
    /// The port whose connection is open, or not closed yet.
    private weak var port: RadioPort?

    /// Opens the store in `file`.
    public convenience init(file: URL) {
        self.init(file: file, wall: { Date() }, uptime: Self.systemUptime)
    }

    /// Seconds since the device started, sleep included.
    private static let systemUptime: @Sendable () -> TimeInterval = {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    /// Opens the store in `file` with the clocks of the caller. See `uptime`.
    init(file: URL, wall: @escaping @Sendable () -> Date, uptime: (@Sendable () -> TimeInterval)? = nil) {
        self.file = file
        self.wall = wall
        self.uptime = uptime
        let now = wall()
        let running = uptime?() ?? 0
        base = now.addingTimeInterval(-running)
        guard FileManager.default.fileExists(atPath: file.path) else {
            saved = Record()
            return
        }
        if let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(Record.self, from: data) {
            saved = record
            if uptime != nil, let written = record.written {
                let byWall = max(0, now.timeIntervalSince(written.wall))
                // After a restart of the device only the time since then is known for sure.
                let byUptime = running >= written.uptime ? running - written.uptime : running
                saved.budget.move(by: now.timeIntervalSince(written.budget) - min(byWall, byUptime))
            }
            saved.budget.prune(at: now)
        } else {
            saved = Record(budget: .usedUp(at: now))
            write()
        }
    }

    /// Creates a store that keeps `record` in memory only.
    init(record: Record = Record()) {
        file = nil
        wall = { Date() }
        uptime = nil
        base = .distantPast
        saved = record
    }

    /// The present values.
    var record: Record { lock.withLock { saved } }

    /// The time on the clock of the budget, when the device's clock shows `wall`.
    func time(at wall: Date) -> Date {
        uptime.map { base.addingTimeInterval($0()) } ?? wall
    }

    /// Reserves the radio for a port, unless the connection of another one is not closed yet, which is then
    /// returned. The app has one store, so this holds across engines too.
    func reserve(for port: RadioPort) -> RadioPort? {
        lock.withLock {
            if let earlier = self.port, earlier !== port { return earlier }
            self.port = port
            return nil
        }
    }

    /// Ends the reservation of a port.
    func release(_ port: RadioPort) {
        lock.withLock {
            if self.port === port { self.port = nil }
        }
    }

    /// Forgets what belongs to the identity, which was deleted or replaced.
    public func forgetIdentity() {
        update { $0.forgetIdentity() }
    }

    /// Goes on for an address. What belongs to another one is forgotten: nobody heard the new one yet.
    func serve(_ address: Data) {
        guard record.owner != address else { return }
        update { record in
            if record.owner != nil { record.forgetIdentity() }
            record.owner = address
        }
    }

    /// Forgets the copies of a message: the user opened a new set of attempts.
    func forgetCopies(of id: UUID) {
        guard record.copies?[id] != nil else { return }
        update { $0.copies?[id] = nil }
    }

    /// Corrects entries from the future, which only a clock that was set back can leave.
    func settle(at time: Date) {
        guard record.budget.isAhead(of: time) else { return }
        update { $0.budget.prune(at: time) }
    }

    /// Notes that a server sent a message after our radio did.
    func noteServer(of id: UUID) {
        guard let copies = record.copies?[id], copies.isWithServers != true else { return }
        update { $0.copies?[id]?.isWithServers = true }
    }

    /// Counts one more copy of a message. `isWithServers` tells whether a server has the message too.
    func countCopy(of id: UUID, at time: Date, isWithServers: Bool) {
        update { record in
            var copies = (record.copies ?? [:]).filter { abs(time.timeIntervalSince($0.value.at)) < Self.copiesLifetime }
            if copies[id] == nil, copies.count >= Self.maximumCopies, let oldest = copies.min(by: { $0.value.at < $1.value.at })?.key {
                copies[oldest] = nil
            }
            copies[id] = Copies(count: (copies[id]?.count ?? 0) + 1, at: time, isWithServers: isWithServers)
            record.copies = copies
        }
    }

    /// Changes the values and writes them.
    func update(_ change: (inout Record) -> Void) {
        lock.withLock {
            change(&saved)
            write()
        }
    }

    /// Writes the values. When that fails, they still count until the app ends.
    private func write() {
        guard let file else { return }
        let now = wall()
        if let uptime { saved.written = Moment(budget: time(at: now), wall: now, uptime: uptime()) }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// The activity log of Settings → Connection → Activity log: structured engine and app events,
/// on this device only, within the retention rule (newest 5,000 events within seven days).
///
/// The engine hands its log lines to `handler`; each line is classified at capture
/// (`ActivityClassifier`), linked to the saved server, contact or relay it concerns, appended
/// to the file and shown. Lines never contain message text or keys.
@MainActor
@Observable
public final class ActivityLog {
    /// The retained events, oldest first (by time, then capture sequence).
    public private(set) var events: [ActivityEvent] = [] {
        didSet {
            revision &+= 1
            latestID = events.map(\.id).max() ?? 0
        }
    }
    /// Changes whenever `events` changes, so screens can reuse work done for the same events.
    public private(set) var revision: UInt64 = 0
    /// The highest event id retained, or zero.
    public private(set) var latestID: UInt64 = 0
    /// The newest event removed by clearing the log, or zero.
    @ObservationIgnored public private(set) var clearedThrough: UInt64 = 0
    /// The filters of the log screen, kept for this session.
    public var filter = ActivityLogFilter()

    /// The retention rule.
    @ObservationIgnored public let retention: ActivityRetention
    /// The file, or nil to keep the log in memory only.
    @ObservationIgnored private let file: ActivityLogFile?
    /// The clock, replaceable in tests.
    @ObservationIgnored private let now: () -> Date
    /// The sequence number of the next event.
    @ObservationIgnored private var nextID: UInt64 = 1
    /// Lines in the file, counting those the retention rule has removed since the last rewrite.
    @ObservationIgnored private var fileLines = 0
    /// The app model events are linked to.
    @ObservationIgnored private weak var messenger: MessengerModel?
    /// The conversation of each message seen, nil when none was found.
    @ObservationIgnored private var messagePeers: [UUID: Data?] = [:]
    /// Captures from the engine, in the order it wrote them.
    @ObservationIgnored private nonisolated let captures: AsyncStream<ActivityCapture>.Continuation
    /// Reads `captures` on the main actor.
    @ObservationIgnored private var reader: Task<Void, Never>?

    /// The number of extra file lines that triggers a rewrite of the file.
    private static let compactionSlack = 500

    /// Creates the log and loads the file, applying the retention rule.
    ///
    /// - Parameters:
    ///   - file: The file, or nil to keep the log in memory only.
    ///   - retention: The retention rule.
    ///   - now: The clock, replaceable in tests.
    public init(file: ActivityLogFile?, retention: ActivityRetention = .standard, now: @escaping () -> Date = Date.init) {
        self.file = file
        self.retention = retention
        self.now = now
        let (stream, continuation) = AsyncStream<ActivityCapture>.makeStream(bufferingPolicy: .bufferingNewest(2000))
        captures = continuation
        if let file {
            let (loaded, lines) = file.load()
            let ordered = ActivityLogExport.chronological(loaded)
            events = retention.apply(to: ordered, now: now())
            latestID = events.map(\.id).max() ?? 0
            nextID = (loaded.map(\.id).max() ?? 0) + 1
            fileLines = lines
            if events.count != lines {
                file.rewrite(events)
                fileLines = events.count
            }
        }
        reader = Task { @MainActor [weak self] in
            for await capture in stream {
                self?.record(capture)
            }
        }
    }

    deinit {
        captures.finish()
    }

    /// The closure to give the engine (`LXMFMessengerEngine(activityHandler:)`): it may be
    /// called from any thread and keeps the engine's order.
    public nonisolated var handler: @Sendable (ActivityCapture) -> Void {
        let captures = captures
        return { capture in
            captures.yield(capture)
        }
    }

    // MARK: - Shared logs

    /// The log of a data directory, read from its file: replaces the one opened before for the
    /// same directory, so a new identity starts from what is on disk.
    public static func open(directory: URL) -> ActivityLog {
        let log = ActivityLog(file: ActivityLogFile(url: ActivityLogFile.url(in: directory)))
        ActivityLogRegistry.logs[directory.standardizedFileURL.path] = log
        return log
    }

    /// The log of an app model's data directory, opened on first use, linked to the model.
    public static func shared(for messenger: MessengerModel) -> ActivityLog {
        let key = messenger.storeDirectory.standardizedFileURL.path
        let log = ActivityLogRegistry.logs[key] ?? open(directory: messenger.storeDirectory)
        if log.messenger !== messenger {
            log.attach(messenger)
        }
        return log
    }

    /// Links events to the saved servers, the messages and the relay of an app model.
    public func attach(_ messenger: MessengerModel) {
        self.messenger = messenger
        // The model's own lines (BLOCK, UNBLOCK, DROP) go to this log.
        messenger.activityLineHandler = { [weak self] line in
            self?.record(line: line)
        }
    }

    // MARK: - Recording

    /// Records one engine line.
    public func record(_ capture: ActivityCapture) {
        guard let classification = ActivityClassifier.classify(capture.line) else { return }
        var event = ActivityEvent(
            id: nextID,
            date: capture.date,
            category: classification.category,
            severity: classification.severity,
            summary: classification.summary,
            line: capture.line,
            serverID: classification.serverID,
            server: classification.server,
            destination: classification.destination,
            relay: classification.relay,
            messageID: classification.messageID,
            sensitive: classification.sensitive,
            hint: classification.hint,
            retryAt: classification.retryClock.flatMap { ActivityClassifier.retryDate(clock: $0, after: capture.date) }
                ?? classification.retryDelay.map { capture.date.addingTimeInterval($0) },
            count: classification.count
        )
        nextID += 1
        link(&event)
        insert(event)
    }

    /// Records a line written by the app itself, such as "BACKGROUND app moved to the
    /// background".
    public func record(line: String, at date: Date? = nil) {
        record(ActivityCapture(date: date ?? now(), line: line))
    }

    /// Adds already built events, for the demo log and tests; ids are assigned in order.
    public func insert(contentsOf built: [ActivityEvent]) {
        for var event in ActivityLogExport.chronological(built) {
            event.id = nextID
            nextID += 1
            insert(event)
        }
    }

    /// Links an event to the saved server, the conversation of its message, and the current
    /// relay, by stable ids and full addresses.
    private func link(_ event: inout ActivityEvent) {
        if let id = event.messageID {
            if let destination = event.destination {
                remember(id, peer: destination)
            } else {
                event.destination = peer(ofMessage: id)
            }
        }
        guard let messenger else { return }
        let servers = messenger.settings.servers.servers
        if event.serverID == nil {
            if let named = event.server?.lowercased() {
                event.serverID = servers.first { "\($0.host):\($0.port)".lowercased() == named || $0.host.lowercased() == named }?.id
            } else if event.category == .connection, event.summary.contains("{server}"), servers.count == 1 {
                event.serverID = servers.first?.id
            }
        }
        if event.category == .inbox, event.relay == nil, event.summary.contains("relay") || event.hint == .noRelayAnswered {
            event.relay = messenger.relay?.destination
        }
    }

    /// The conversation a message belongs to, looked up once per message.
    private func peer(ofMessage id: UUID) -> Data? {
        if let known = messagePeers[id] {
            return known
        }
        guard let messenger else { return nil }
        let found = messenger.peers.first { peer in
            messenger.messages(with: peer.destination).contains { $0.id == id }
        }?.destination
        remember(id, peer: found)
        return found
    }

    /// Remembers the conversation of a message, forgetting all when too many are remembered.
    private func remember(_ id: UUID, peer: Data?) {
        if messagePeers.count >= 4096 {
            messagePeers.removeAll()
        }
        messagePeers[id] = peer
    }

    /// Inserts an event in order, applies the retention rule and appends it to the file.
    private func insert(_ event: ActivityEvent) {
        if let last = events.last, last.date > event.date {
            let index = events.firstIndex { $0.date > event.date } ?? events.endIndex
            events.insert(event, at: index)
        } else {
            events.append(event)
        }
        let before = events.count
        let kept = retention.apply(to: events, now: max(now(), event.date))
        if kept.count != before {
            events = kept
        }
        guard let file else { return }
        file.append([event])
        fileLines += 1
        if fileLines > events.count + Self.compactionSlack {
            file.rewrite(events)
            fileLines = events.count
        }
    }

    /// Applies the retention rule now, for a log left open while nothing new arrives.
    public func applyRetention() {
        let kept = retention.apply(to: events, now: now())
        guard kept.count != events.count else { return }
        events = kept
        file?.rewrite(events)
        fileLines = events.count
    }

    /// Removes every event, also those hidden by filters, from memory and from the device,
    /// and turns the filters off. New events are recorded as usual.
    public func clear() {
        clearedThrough = nextID - 1
        events = []
        filter.reset()
        file?.rewrite([])
        fileLines = 0
    }

    /// Waits until the file has every recorded event (tests).
    public func waitForWrites() {
        file?.waitForWrites()
    }

    // MARK: - Reading

    /// The event with this id, if it is still retained.
    public func event(_ id: UInt64) -> ActivityEvent? {
        events.last { $0.id == id }
    }

    /// The warnings (not errors) of the last hour before `now`.
    public func warningCount(now: Date) -> Int {
        let start = now.addingTimeInterval(-3600)
        return events.reduce(0) { count, event in
            event.severity == .warning && event.date > start && event.date <= now ? count + 1 : count
        }
    }

    /// When the engine said it would try again after the event: its own record, or for a
    /// short session the pause recorded on the same server right after it.
    public func retryEvidence(for event: ActivityEvent) -> Date? {
        if let retryAt = event.retryAt {
            return retryAt
        }
        guard event.hint == .retriesPaused else { return nil }
        return events.first { other in
            other.id > event.id && other.line.hasPrefix("Not connecting to ")
                && (event.serverID == nil || other.serverID == event.serverID)
                && other.date.timeIntervalSince(event.date) < 60
        }?.retryAt
    }

    /// How events resolve to names and saved contacts, for this identity.
    public func context(contacts: ContactsModel?) -> ActivityContext {
        let messenger = messenger
        let relay = messenger?.relay
        let servers = messenger?.settings.servers.servers ?? []
        return ActivityContext(
            isSaved: { contacts?.isSaved($0) ?? false },
            peerName: { destination in
                contacts?.name(for: destination) ?? messenger?.peers.first { $0.destination == destination }?.displayName
            },
            relayName: { destination in
                relay?.destination == destination ? relay?.name : nil
            },
            server: { event in
                guard let id = event.serverID, let server = servers.first(where: { $0.id == id }) else { return nil }
                return (server.label, server.address)
            }
        )
    }
}

/// The activity logs opened so far, by data directory.
@MainActor
private enum ActivityLogRegistry {
    /// The logs, by the standardized path of their data directory.
    static var logs: [String: ActivityLog] = [:]
}

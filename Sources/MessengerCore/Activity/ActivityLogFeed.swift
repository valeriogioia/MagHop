// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// Feeds the log screen from the activity log (`ActivityLogReading`): the rows change only when
/// the reader asks for it or when events leave the log, and the count of the waiting events at
/// most every `interval`, however many events arrive.
///
/// `rows` and `waitingCount` are observed separately, so a new event redraws the New events
/// button and not the list. For the same reason the names of peers are looked up when rows are
/// shown, not whenever an announce changes the peers.
@MainActor
@Observable
public final class ActivityLogFeed {
    /// The events drawn, newest first: at most `rowStep`, and as many more with each Show earlier.
    public private(set) var rows: [ActivityEvent] = []
    /// Whether older matching events exist beyond the rows (Show earlier).
    public private(set) var hasEarlier = false
    /// How many matching events wait behind New events.
    public private(set) var waitingCount = 0
    /// Whether the log has no events at all, also hidden ones.
    public private(set) var isLogEmpty = true
    /// The names of the peers of the rows, by destination, from when the rows were shown.
    public private(set) var names: [Data: String] = [:]
    /// The start of the current day, for the titles Today and Yesterday.
    public private(set) var today: Date

    /// Gets each new matching error once, while the screen is visible (VoiceOver announcements).
    @ObservationIgnored public var announce: (([ActivityEvent]) -> Void)?
    /// Whether the reader is at the end of a scrolled list. Expired rows then stay until the
    /// reader leaves the end, since a shorter list would move the rows being read.
    @ObservationIgnored public var isAtEnd = false {
        didSet {
            if oldValue && !isAtEnd { catchUp() }
        }
    }

    /// How many events are drawn first, and with each Show earlier.
    public static let rowStep = 300

    /// The shortest time between two updates caused by new events.
    @ObservationIgnored private let interval: Duration
    /// The clock of the day titles, replaceable in tests.
    @ObservationIgnored private let now: () -> Date
    /// The log, once the screen appeared.
    @ObservationIgnored private var log: ActivityLog?
    /// How ids resolve to saved contacts and names now.
    @ObservationIgnored private var context: () -> ActivityContext = { .empty }
    /// What is shown and what waits.
    @ObservationIgnored private var reading = ActivityLogReading()
    /// The most rows drawn.
    @ObservationIgnored private var rowLimit = ActivityLogFeed.rowStep
    /// When the log was last looked at.
    @ObservationIgnored private var lastLook: ContinuousClock.Instant?

    /// Creates a feed without a log.
    ///
    /// - Parameters:
    ///   - interval: The shortest time between two updates caused by new events.
    ///   - now: The clock of the day titles, replaceable in tests.
    public init(interval: Duration = .milliseconds(250), now: @escaping () -> Date = Date.init) {
        self.interval = interval
        self.now = now
        today = Calendar.current.startOfDay(for: now())
    }

    /// Shows the newest events of a log and follows it. For the same log again, as when the
    /// reader returns from the details of an event, the rows stay and only the count catches up.
    ///
    /// - Parameters:
    ///   - log: The activity log.
    ///   - context: How ids resolve to saved contacts and names, asked at every use.
    public func open(_ log: ActivityLog, context: @escaping () -> ActivityContext) {
        self.context = context
        guard self.log !== log else {
            catchUp()
            return
        }
        self.log = log
        reading = ActivityLogReading()
        showNewest()
        observe(log)
    }

    /// Shows the newest matching events (New events).
    public func showNewest() {
        guard let log else { return }
        look()
        reading.show(log.events, filter: log.filter, context: context())
        publish(renamesAll: true)
    }

    /// Shows the newest matching events after a filter or the search changed.
    public func filterChanged() {
        rowLimit = Self.rowStep
        showNewest()
    }

    /// Draws more of the older events.
    public func showEarlier() {
        rowLimit += Self.rowStep
        publish()
    }

    /// Looks up the names again after the saved contacts changed. The rows stay, unless there
    /// were none: Contacts only may match now.
    public func contactsChanged() {
        if rows.isEmpty {
            showNewest()
        } else {
            publish(renamesAll: true)
        }
    }

    /// Takes in what changed in the log and in the date, without moving the rows.
    public func catchUp() {
        look()
        publish()
    }

    /// Reads the log once and hands the new errors to `announce`.
    private func look() {
        guard let log else { return }
        lastLook = .now
        let arrived = reading.follow(
            log.events,
            clearedThrough: log.clearedThrough,
            keepsExpired: isAtEnd,
            filter: log.filter,
            context: context()
        )
        let errors = arrived.filter { $0.severity == .error }
        if !errors.isEmpty {
            announce?(errors)
        }
    }

    /// Hands the screen what changed, and only that.
    ///
    /// - Parameter renamesAll: Looks up the names of all rows again, not only of added ones.
    private func publish(renamesAll: Bool = false) {
        let page = Array(reading.shown.prefix(rowLimit))
        let previous = rows
        if page.map(\.id) != previous.map(\.id) {
            rows = page
        }
        resolveNames(from: renamesAll ? [] : previous)
        update(\.hasEarlier, reading.shown.count > rowLimit)
        update(\.waitingCount, reading.waitingCount)
        update(\.isLogEmpty, log?.events.isEmpty ?? true)
        update(\.today, Calendar.current.startOfDay(for: now()))
    }

    /// Looks up the names of the peers in the rows that were not drawn before. The others keep
    /// what they show, also a short address, since a name of another length would move the rows.
    private func resolveNames(from previous: [ActivityEvent]) {
        let drawn = Set(previous.lazy.map(\.id))
        let added = rows.filter { !drawn.contains($0.id) }
        guard !added.isEmpty || rows.isEmpty else { return }
        // Nothing drawn before is left: every name is looked up again.
        let kept = added.count == rows.count ? [] : Set(previous.lazy.compactMap(\.destination))
        var resolved = kept.isEmpty ? [:] : names
        let context = context()
        for destination in Set(added.lazy.compactMap(\.destination)).subtracting(kept) {
            resolved[destination] = context.peerName(destination)
        }
        update(\.names, resolved)
    }

    /// Sets a value only when it differs, so nothing is redrawn for the same one.
    private func update<Value: Equatable>(_ key: ReferenceWritableKeyPath<ActivityLogFeed, Value>, _ value: Value) {
        if self[keyPath: key] != value {
            self[keyPath: key] = value
        }
    }

    /// Waits for the next change of the log, then looks at it after the rest of `interval`:
    /// a burst of events is one update.
    private func observe(_ log: ActivityLog) {
        withObservationTracking {
            _ = log.revision
        } onChange: { [weak self, weak log] in
            Task { @MainActor in
                if let last = self?.lastLook, let interval = self?.interval {
                    try? await Task.sleep(until: last + interval, clock: .continuous)
                }
                guard let self, let log, self.log === log else { return }
                self.catchUp()
                self.observe(log)
            }
        }
    }
}

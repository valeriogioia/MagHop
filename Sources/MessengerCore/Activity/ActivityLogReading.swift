// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the log screen shows and what waits: the events shown stay as they are until the reader
/// asks for the newest ones, and matching events that arrive meanwhile are only counted
/// (**New events · N**). When nothing is shown, new matching events are shown at once, since
/// nothing can move.
///
/// Events that leave the log, by the retention rule or because it was cleared, leave here too.
/// Only the events that arrived since the last look are filtered.
public struct ActivityLogReading: Sendable {
    /// The events shown, newest first; equal times by capture sequence, the latest first.
    public private(set) var shown: [ActivityEvent] = []
    /// The ids of the matching events that arrived since, and are still in the log.
    private var waiting: [UInt64] = []
    /// The newest event looked at.
    private var seenThrough: UInt64 = 0

    /// Creates an empty reading.
    public init() {}

    /// How many matching events arrived since the events shown.
    public var waitingCount: Int {
        waiting.count
    }

    /// Shows every matching event of the log; nothing waits.
    ///
    /// - Parameters:
    ///   - events: The retained events, oldest first (by time, then capture sequence).
    ///   - filter: The filters of the screen.
    ///   - context: How ids resolve to saved contacts and names.
    public mutating func show(_ events: [ActivityEvent], filter: ActivityLogFilter, context: ActivityContext) {
        shown = events.reversed().filter { filter.matches($0, context: context) }
        waiting = []
        seenThrough = max(seenThrough, events.lazy.map(\.id).max() ?? 0)
    }

    /// Takes in what changed in the log: counts the new matching events, or shows them when
    /// nothing is shown, and drops the events that left the log.
    ///
    /// - Parameters:
    ///   - events: The retained events, oldest first (by time, then capture sequence).
    ///   - clearedThrough: The newest event removed by clearing the log.
    ///   - keepsExpired: Keeps the shown events that the retention rule removed, for a reader at
    ///     the end of the list, where removing them would move the others.
    ///   - filter: The filters of the screen.
    ///   - context: How ids resolve to saved contacts and names.
    /// - Returns: The new matching events, oldest first; each is returned once.
    public mutating func follow(
        _ events: [ActivityEvent],
        clearedThrough: UInt64 = 0,
        keepsExpired: Bool = false,
        filter: ActivityLogFilter,
        context: ActivityContext
    ) -> [ActivityEvent] {
        let retained = Set(events.lazy.map(\.id))
        shown.removeAll { $0.id <= clearedThrough || (!keepsExpired && !retained.contains($0.id)) }
        waiting.removeAll { !retained.contains($0) }

        var arrived: [ActivityEvent] = []
        for index in events.indices where events[index].id > seenThrough {
            if filter.matches(events[index], context: context) {
                arrived.append(events[index])
            }
        }
        seenThrough = max(seenThrough, retained.max() ?? 0)
        waiting += arrived.map(\.id)
        if shown.isEmpty, !waiting.isEmpty {
            show(events, filter: filter, context: context)
        }
        return arrived
    }
}

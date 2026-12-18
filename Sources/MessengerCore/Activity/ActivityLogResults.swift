// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The events of the log screen that pass the filters, newest first, computed once when the
/// events, the filters or the contacts change instead of on every redraw.
///
/// The screen draws a bounded page of them (`page(shownThrough:limit:)`): matching events that
/// arrived after `shownThrough` wait behind **New events · N**, and only the newest `limit`
/// shown events are drawn, with **Show earlier** for the rest.
public struct ActivityLogResults: Sendable {
    /// The matching events, newest first; equal times by capture sequence, the latest first.
    public let matching: [ActivityEvent]

    /// Filters `events`, which the log keeps oldest first.
    ///
    /// - Parameters:
    ///   - events: The retained events, oldest first (by time, then capture sequence).
    ///   - filter: The filters of the screen.
    ///   - context: How ids resolve to saved contacts and names.
    public init(events: [ActivityEvent], filter: ActivityLogFilter, context: ActivityContext) {
        var matching: [ActivityEvent] = []
        matching.reserveCapacity(filter.isActive ? 64 : events.count)
        for event in events.reversed() where filter.matches(event, context: context) {
            matching.append(event)
        }
        self.matching = matching
    }

    /// No events.
    public static let empty = ActivityLogResults(matching: [])

    /// Creates results from events already filtered and ordered newest first.
    private init(matching: [ActivityEvent]) {
        self.matching = matching
    }

    /// The page the screen draws.
    public struct Page: Sendable {
        /// The newest shown events, at most `limit`, newest first.
        public let events: [ActivityEvent]
        /// Matching events newer than `shownThrough`, waiting behind New events.
        public let pending: Int
        /// Whether older shown events exist beyond the page (Show earlier).
        public let hasEarlier: Bool
    }

    /// The matching events up to `shownThrough`, at most the newest `limit`, and the count of
    /// newer matching events.
    ///
    /// - Parameters:
    ///   - shownThrough: The newest event id the list shows; newer ones are pending.
    ///   - limit: The most events drawn.
    public func page(shownThrough: UInt64, limit: Int) -> Page {
        var shown: [ActivityEvent] = []
        shown.reserveCapacity(min(limit, matching.count))
        var pending = 0
        var hasEarlier = false
        for event in matching {
            if event.id > shownThrough {
                pending += 1
            } else if shown.count < limit {
                shown.append(event)
            } else {
                hasEarlier = true
            }
        }
        return Page(events: shown, pending: pending, hasEarlier: hasEarlier)
    }

    /// Whether any matching event is shown or waiting.
    public var isEmpty: Bool {
        matching.isEmpty
    }
}

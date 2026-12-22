// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The order in which the server lists show the servers on this device, by `ServerEntry.id`.
///
/// It is only for display. The engine keeps using the order of `ServerList`, whose first
/// enabled server is the primary one, so moving a row never changes a connection, a route, or
/// a retry.
public struct ServerDisplayOrder: Codable, Equatable, Sendable {
    /// The ids in display order; empty until the user moves a server, when the lists follow
    /// `ServerList`.
    public private(set) var ids: [UUID]

    /// Creates an order; later copies of an id are dropped.
    public init(ids: [UUID] = []) {
        var seen: Set<UUID> = []
        self.ids = ids.filter { seen.insert($0).inserted }
    }

    /// Decodes a saved order, dropping entries that are not UUIDs.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.singleValueContainer().decode([String].self)
        self.init(ids: saved.compactMap(UUID.init(uuidString:)))
    }

    /// Encodes the order as an array of ids.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(ids.map(\.uuidString))
    }

    /// The servers of `list` in display order: first those in this order, then the ones it does
    /// not know, as in the list. Ids of servers no longer in the list are skipped.
    public func servers(of list: ServerList) -> [ServerEntry] {
        guard !ids.isEmpty else { return list.servers }
        let known = Set(ids)
        return ids.compactMap(list.server) + list.servers.filter { !known.contains($0.id) }
    }

    /// Brings the saved ids in line with `list`: drops the removed servers and appends the new
    /// ones. An order the user never changed stays empty.
    public mutating func reconcile(with list: ServerList) {
        guard !ids.isEmpty else { return }
        ids = servers(of: list).map(\.id)
    }

    /// Moves a server to a position of the displayed list.
    ///
    /// - Returns: false, with nothing changed, when the server is not in the list, the position
    ///   is outside it, or the server is already there.
    public mutating func move(_ id: UUID, to position: Int, in list: ServerList) -> Bool {
        var order = servers(of: list).map(\.id)
        guard let current = order.firstIndex(of: id), order.indices.contains(position), current != position else { return false }
        order.remove(at: current)
        order.insert(id, at: position)
        ids = order
        return true
    }
}

/// Where the rows of a server list are while one is dragged, from the row heights alone.
/// Positions are distances from the top of the first row, before any row moved.
public struct ServerDragLayout: Equatable, Sendable {
    /// The row heights, in display order.
    public let heights: [CGFloat]
    /// The position of the dragged row before the drag.
    public let source: Int

    /// Creates the layout; nil when `source` is not one of the rows.
    public init?(heights: [CGFloat], source: Int) {
        guard heights.indices.contains(source) else { return nil }
        self.heights = heights
        self.source = source
    }

    /// The top of a row.
    public func top(of index: Int) -> CGFloat {
        heights.prefix(index).reduce(0, +)
    }

    /// The row under a point, or nil outside the rows.
    public static func row(at y: CGFloat, heights: [CGFloat]) -> Int? {
        guard y >= 0 else { return nil }
        var bottom: CGFloat = 0
        for (index, height) in heights.enumerated() {
            bottom += height
            if y < bottom { return index }
        }
        return nil
    }

    /// A drag distance kept within the first and the last row.
    public func clamped(_ translation: CGFloat) -> CGFloat {
        let top = top(of: source)
        let lowest = heights.reduce(0, +) - heights[source] - top
        return min(max(translation, -top), lowest)
    }

    /// The position the dragged row takes when it is released after `translation`: a neighbor
    /// gives way once the leading edge of the dragged row crosses its midpoint.
    public func target(for translation: CGFloat) -> Int {
        let top = top(of: source) + clamped(translation)
        let bottom = top + heights[source]
        for index in 0..<source where top < self.top(of: index) + heights[index] / 2 {
            return index
        }
        for index in stride(from: heights.count - 1, to: source, by: -1) where bottom > self.top(of: index) + heights[index] / 2 {
            return index
        }
        return source
    }

    /// How far a row moves aside while the dragged row would land at `target`; the dragged row
    /// itself moves to its slot.
    public func shift(of index: Int, target: Int) -> CGFloat {
        if index == source {
            return slotTop(target: target) - top(of: source)
        }
        if index >= target, index < source {
            return heights[source]
        }
        if index > source, index <= target {
            return -heights[source]
        }
        return 0
    }

    /// The top of the free slot at `target`, where the insertion line goes.
    public func slotTop(target: Int) -> CGFloat {
        target > source ? top(of: target) + heights[target] - heights[source] : top(of: target)
    }
}

/// The one-time hint that server rows can be dragged, remembered on this device.
public struct ServerOrderHint {
    /// The UserDefaults key set once the hint played to its end.
    public static let shownKey = "servers.orderHintShown"
    /// How long two servers are visible before the hint starts.
    public static let delay: TimeInterval = 0.75

    private let defaults: UserDefaults

    /// Creates the hint's state in `defaults`.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether the hint should play for a list of `serverCount` servers.
    public func shouldPlay(serverCount: Int, reduceMotion: Bool) -> Bool {
        serverCount > 1 && !reduceMotion && !defaults.bool(forKey: Self.shownKey)
    }

    /// Records that the hint played to its end. A skipped or interrupted hint stays eligible.
    public func markShown() {
        defaults.set(true, forKey: Self.shownKey)
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// How much of the activity log is kept: the newest events within a time window, the oldest
/// removed first.
public struct ActivityRetention: Equatable, Sendable {
    /// The most events kept.
    public var maximumCount: Int
    /// The oldest age, in seconds, of a kept event.
    public var maximumAge: TimeInterval

    /// The app's rule: the newest 5,000 events within seven days.
    public static let standard = ActivityRetention(maximumCount: 5000, maximumAge: 7 * 24 * 3600)

    /// Creates a rule.
    public init(maximumCount: Int, maximumAge: TimeInterval) {
        self.maximumCount = max(1, maximumCount)
        self.maximumAge = maximumAge
    }

    /// The events that stay, in their order, from events in chronological order.
    public func apply(to events: [ActivityEvent], now: Date) -> [ActivityEvent] {
        let oldest = now.addingTimeInterval(-maximumAge)
        var kept = events
        if let firstKept = kept.firstIndex(where: { $0.date >= oldest }) {
            if firstKept > 0 {
                kept.removeFirst(firstKept)
            }
        } else {
            kept.removeAll()
        }
        if kept.count > maximumCount {
            kept.removeFirst(kept.count - maximumCount)
        }
        return kept
    }
}

/// The activity log on disk: one JSON event per line, appended as events arrive and rewritten
/// when the retention rule has removed enough of them. The file stays on this device: it is
/// excluded from backups.
///
/// Writes run in order on a private queue, so the main thread never waits for the disk.
public final class ActivityLogFile: Sendable {
    /// The file.
    public let url: URL
    /// The queue every write runs on, in order.
    private let queue = DispatchQueue(label: "com.valeriogioia.maghop.activity-log", qos: .utility)

    /// Creates the file handle; nothing is read or written yet.
    public init(url: URL) {
        self.url = url
    }

    /// The default file of a data directory.
    public static func url(in directory: URL) -> URL {
        directory.appendingPathComponent("activity-log.jsonl")
    }

    /// The events in the file, in the order they were written, skipping unreadable lines,
    /// with the number of lines read.
    public func load() -> (events: [ActivityEvent], lines: Int) {
        queue.sync {
            guard let data = try? Data(contentsOf: url) else { return ([], 0) }
            let decoder = JSONDecoder()
            var events: [ActivityEvent] = []
            var lines = 0
            for line in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
                lines += 1
                if let event = try? decoder.decode(ActivityEvent.self, from: Data(line)) {
                    events.append(event)
                }
            }
            return (events, lines)
        }
    }

    /// Appends events at the end of the file, creating it when needed.
    public func append(_ events: [ActivityEvent]) {
        guard !events.isEmpty else { return }
        let url = url
        queue.async {
            guard let data = Self.encode(events) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                do {
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } catch {
                    return
                }
            } else {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard (try? data.write(to: url, options: .atomic)) != nil else { return }
                Self.excludeFromBackup(url)
            }
        }
    }

    /// Replaces the file with these events.
    public func rewrite(_ events: [ActivityEvent]) {
        let url = url
        queue.async {
            if events.isEmpty {
                try? FileManager.default.removeItem(at: url)
                return
            }
            guard let data = Self.encode(events) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? data.write(to: url, options: .atomic)) != nil else { return }
            Self.excludeFromBackup(url)
        }
    }

    /// Waits until every write asked so far is done.
    public func waitForWrites() {
        queue.sync {}
    }

    /// One JSON line per event.
    private static func encode(_ events: [ActivityEvent]) -> Data? {
        let encoder = JSONEncoder()
        var data = Data()
        for event in events {
            guard let line = try? encoder.encode(event) else { continue }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        return data.isEmpty ? nil : data
    }

    /// Marks the file as excluded from iCloud and computer backups.
    private static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

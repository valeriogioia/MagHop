// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What must outlive the app for our radio to stay within its rules: the airtime of the last hour,
/// and when it last carried our announce.
///
/// It is about the air and not about an identity, so it is kept apart from the identity's data and
/// stays when the identity is replaced. Each packet is written down as soon as the radio took it. A
/// file that cannot be read counts as an hour used up: a restart must never give a fresh budget.
public final class RadioStore: @unchecked Sendable {
    /// What is saved.
    struct Record: Codable, Equatable, Sendable {
        var budget = RadioBudget()
        /// When the radio last carried our announce.
        var announcedAt: Date?
        /// When it last carried our answer to a path request.
        var answeredAt: Date?
        /// The latest emission time that only the radio carried. A node that hears us both ways goes
        /// by the latest one, so the servers need a newer announce when they are back.
        var latestEmission: Date?
    }

    private let file: URL?
    private let lock = NSLock()
    // Guarded by `lock`.
    private var saved: Record

    /// Opens the store in `file`.
    public convenience init(file: URL) {
        self.init(file: file, at: Date())
    }

    /// Opens the store in `file` at a time of the caller's clock.
    init(file: URL, at now: Date) {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else {
            saved = Record()
            return
        }
        if let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(Record.self, from: data) {
            saved = record
        } else {
            saved = Record(budget: .usedUp(at: now))
            write()
        }
    }

    /// Creates a store that keeps `record` in memory only.
    init(record: Record = Record()) {
        file = nil
        saved = record
    }

    /// The present values.
    var record: Record { lock.withLock { saved } }

    /// Changes the values and writes them.
    func update(_ change: (inout Record) -> Void) {
        lock.withLock {
            change(&saved)
            write()
        }
    }

    /// Writes the values. When that fails, they still count until the app ends.
    private func write() {
        guard let file, let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

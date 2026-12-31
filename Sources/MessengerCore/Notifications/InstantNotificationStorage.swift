// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What Instant notifications remembers on this device.
struct InstantNotificationRecord: Codable, Equatable, Sendable {
    /// A link the server may know.
    struct Entry: Codable, Equatable, Sendable {
        /// The address and its removal code.
        let link: InstantNotificationLink
        /// Whether the server confirmed the link and no removal was requested since.
        var isConfirmed: Bool
        /// When the server last confirmed it. Nil without a confirmation.
        var confirmedAt: Date?
        /// The device it was confirmed for (`NotificationDevice.fingerprint`).
        var device: Data?
    }

    /// The switch, on until somebody turns it off.
    var isEnabled = true
    /// Whether Get messages sooner was left with Continue.
    var isNoticeCompleted = false
    /// Every link the server may know: from just before it hears about one until it confirms
    /// the removal. Those of other addresses belong to identities that are gone.
    var entries: [Entry] = []
}

/// The file of Instant notifications. It lives beside the data of the identity, not in it: the
/// removal of a deleted identity's link must outlive the identity. It stays out of device
/// backups, since the links and the notice are about this device, and can be read from the first
/// unlock after a restart on.
public struct InstantNotificationStorage: Sendable {
    /// The file.
    let file: URL

    /// Creates the storage in `directory`, which is made when needed.
    public init(directory: URL) {
        file = directory.appendingPathComponent("instant-notifications.json")
    }

    /// Reads the record: a new one, with the notice still to come, when there is no file or its
    /// content is damaged.
    ///
    /// - Throws: When the file exists and cannot be read now, as before the first unlock after
    ///   the device restarted. It must not be written then: it may hold removals.
    func load() throws -> InstantNotificationRecord {
        guard FileManager.default.fileExists(atPath: file.path) else { return InstantNotificationRecord() }
        let data = try Data(contentsOf: file)
        return (try? JSONDecoder().decode(InstantNotificationRecord.self, from: data)) ?? InstantNotificationRecord()
    }

    /// Replaces the file in one step: a write that stops halfway leaves the earlier record.
    func save(_ record: InstantNotificationRecord) throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try JSONEncoder().encode(record).write(
            to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    /// Deletes the file, for demo runs that start over.
    public func erase() {
        try? FileManager.default.removeItem(at: file)
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// How long a conversation stays muted (Mute notifications).
public enum MuteDuration: String, CaseIterable, Equatable, Sendable {
    /// One hour.
    case oneHour
    /// Eight hours.
    case eightHours
    /// One week.
    case oneWeek
    /// Until the user unmutes.
    case always

    /// The menu title.
    public var title: String {
        switch self {
        case .oneHour: return "For 1 hour"
        case .eightHours: return "For 8 hours"
        case .oneWeek: return "For 1 week"
        case .always: return "Always"
        }
    }

    /// The end of a mute that starts at `date`; nil for Always.
    public func end(from date: Date) -> Date? {
        switch self {
        case .oneHour: return date.addingTimeInterval(3600)
        case .eightHours: return date.addingTimeInterval(8 * 3600)
        case .oneWeek: return date.addingTimeInterval(7 * 24 * 3600)
        case .always: return nil
        }
    }
}

/// One muted conversation of the current identity.
public struct MutedConversation: Codable, Equatable, Hashable, Sendable {
    /// The conversation's `lxmf.delivery` destination (16 bytes).
    public var destination: Data
    /// When the mute ends; nil until the user unmutes.
    public var until: Date?

    /// Creates an entry.
    public init(destination: Data, until: Date?) {
        self.destination = destination
        self.until = until
    }

    /// Whether the mute is in effect at `date`.
    public func isActive(at date: Date) -> Bool {
        until.map { $0 > date } ?? true
    }
}

/// Why a change of the mute list could not be made durable.
public enum MuteListError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The destination is not a 16-byte LXMF address.
    case invalidDestination
    /// The file could not be written; the previous list is kept.
    case notSaved(String)

    /// A short description, without content.
    public var description: String {
        switch self {
        case .invalidDestination: return "The address is not a valid LXMF address."
        case .notSaved(let reason): return "The mute setting could not be saved: \(reason)"
        }
    }
}

/// The muted conversations of one identity, in `muted.json` in the identity's data directory.
///
/// Every change is written before it is reported: the file is replaced atomically with file
/// protection, and the in-memory list changes only after the write succeeded. A file written for
/// another identity is ignored; a damaged file is treated as an empty list. Not thread-safe: use
/// it from one actor (the app model uses the main actor).
public final class MuteListStore {
    /// The file's format version.
    static let fileVersion = 1

    /// What the file holds.
    struct FileContents: Codable, Equatable {
        /// The file's format version.
        var version: Int
        /// The owning identity's `lxmf.delivery` destination.
        var owner: Data
        /// The muted conversations.
        var entries: [MutedConversation]
    }

    /// The file that holds the list.
    public let file: URL
    /// The owning identity's own destination.
    public let owner: Data
    /// The muted conversations, in the order they were muted.
    public private(set) var entries: [MutedConversation] = []

    /// Opens the list of `owner` in `file`. A missing, damaged or foreign file is an empty list.
    public init(file: URL, owner: Data) {
        self.file = file
        self.owner = owner
        guard let data = try? Data(contentsOf: file),
              let contents = try? Self.decoder.decode(FileContents.self, from: data),
              contents.owner == owner else { return }
        var seen = Set<Data>()
        for entry in contents.entries where entry.destination.count == ContactAddress.byteCount {
            if seen.insert(entry.destination).inserted {
                entries.append(MutedConversation(destination: Data(entry.destination), until: entry.until))
            }
        }
    }

    /// The default file of the list in an identity's data directory.
    public static func defaultFile(in directory: URL) -> URL {
        directory.appendingPathComponent("muted.json")
    }

    /// The entry of `destination`, active or expired.
    public func entry(for destination: Data) -> MutedConversation? {
        entries.first { $0.destination == destination }
    }

    /// Mutes `destination` until `until` (nil: until unmuted), replacing an earlier mute.
    ///
    /// - Throws: `MuteListError`; the list is unchanged then.
    public func mute(_ destination: Data, until: Date?) throws(MuteListError) {
        guard destination.count == ContactAddress.byteCount else { throw .invalidDestination }
        let updated = entries.filter { $0.destination != destination }
            + [MutedConversation(destination: Data(destination), until: until)]
        try write(updated)
        entries = updated
    }

    /// Unmutes `destination`.
    ///
    /// - Returns: false when it was not muted (nothing is written then).
    /// - Throws: `MuteListError`; the list is unchanged then.
    @discardableResult
    public func unmute(_ destination: Data) throws(MuteListError) -> Bool {
        guard entry(for: destination) != nil else { return false }
        let updated = entries.filter { $0.destination != destination }
        try write(updated)
        entries = updated
        return true
    }

    /// Writes the list atomically with file protection.
    private func write(_ updated: [MutedConversation]) throws(MuteListError) {
        let contents = FileContents(version: Self.fileVersion, owner: owner, entries: updated)
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            encoder.dataEncodingStrategy = .base64
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(contents)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: file, options: .atomic)
            #endif
        } catch {
            throw .notSaved(error.localizedDescription)
        }
    }

    /// The decoder of `muted.json`.
    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        decoder.dataDecodingStrategy = .base64
        return decoder
    }
}

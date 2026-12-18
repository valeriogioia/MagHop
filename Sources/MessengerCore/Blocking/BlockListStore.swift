// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// One blocked `lxmf.delivery` destination of the current identity.
public struct BlockedDestination: Codable, Equatable, Hashable, Sendable {
    /// The blocked destination hash (16 bytes): the full LXMF address, never a name.
    public var destination: Data
    /// When the block was applied on this device; restored blocks get the restore time.
    public var blockedAt: Date

    /// Creates an entry.
    public init(destination: Data, blockedAt: Date) {
        self.destination = destination
        self.blockedAt = blockedAt
    }
}

/// Why a change of the block list could not be made durable.
public enum BlockListError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The destination is not a 16-byte LXMF address.
    case invalidDestination
    /// The destination is the identity's own address.
    case ownAddress
    /// The file could not be written; the previous list is kept.
    case notSaved(String)

    /// A short description, without content.
    public var description: String {
        switch self {
        case .invalidDestination: return "The address is not a valid LXMF address."
        case .ownAddress: return "This is your own address."
        case .notSaved(let reason): return "The block list could not be saved: \(reason)"
        }
    }
}

/// The local block list of one identity, in `blocked.json` in the identity's data directory.
///
/// - Every change is written before it is reported: the file is replaced atomically (a temporary
///   file renamed over the old one) with complete file protection until the first unlock, and the
///   in-memory list changes only after the write succeeded. A failed write keeps the previous list.
/// - The file names its owner (the identity's own address). A file of another identity is never
///   read into this list, and the data directory is removed with the identity, so blocks never
///   leak from one identity to the next.
/// - The list holds addresses and times only: no names, messages or report data.
///
/// Not thread-safe: use it from one actor (the app model uses the main actor).
public final class BlockListStore {
    /// The file's format version.
    static let fileVersion = 1

    /// What the file holds.
    struct FileContents: Codable, Equatable {
        /// The file's format version.
        var version: Int
        /// The owning identity's `lxmf.delivery` destination.
        var owner: Data
        /// The blocked destinations, oldest first.
        var entries: [BlockedDestination]
    }

    /// The file that holds the list.
    public let file: URL
    /// The owning identity's own `lxmf.delivery` destination.
    public let owner: Data
    /// The blocked destinations, oldest first.
    public private(set) var entries: [BlockedDestination] = []
    /// Whether an unreadable file was found and moved aside (`blocked.json.corrupt`) at load.
    public private(set) var recoveredFromDamage = false

    /// Opens the list of `owner` in `file`. A missing file is an empty list; a file written for
    /// another identity is ignored (and replaced at the next change).
    public init(file: URL, owner: Data) {
        self.file = file
        self.owner = owner
        guard let data = try? Data(contentsOf: file) else { return }
        guard let contents = try? JSONDecoder.blockList.decode(FileContents.self, from: data) else {
            let aside = file.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            recoveredFromDamage = true
            return
        }
        guard contents.owner == owner else { return }
        var seen = Set<Data>()
        for entry in contents.entries where entry.destination.count == ContactAddress.byteCount && entry.destination != owner {
            if seen.insert(entry.destination).inserted {
                entries.append(BlockedDestination(destination: Data(entry.destination), blockedAt: entry.blockedAt))
            }
        }
    }

    /// The default file of the list in an identity's data directory.
    public static func defaultFile(in directory: URL) -> URL {
        directory.appendingPathComponent("blocked.json")
    }

    /// The blocked destinations.
    public var destinations: Set<Data> {
        Set(entries.map(\.destination))
    }

    /// Whether `destination` is blocked.
    public func contains(_ destination: Data) -> Bool {
        entries.contains { $0.destination == destination }
    }

    /// Blocks `destination`, writing the list first.
    ///
    /// - Returns: false when it was already blocked (nothing is written then).
    /// - Throws: `BlockListError`; the list is unchanged then.
    @discardableResult
    public func add(_ destination: Data, at date: Date) throws(BlockListError) -> Bool {
        guard destination.count == ContactAddress.byteCount else { throw .invalidDestination }
        guard destination != owner else { throw .ownAddress }
        guard !contains(destination) else { return false }
        let updated = entries + [BlockedDestination(destination: Data(destination), blockedAt: date)]
        try write(updated)
        entries = updated
        return true
    }

    /// Unblocks `destination`, writing the list first.
    ///
    /// - Returns: false when it was not blocked (nothing is written then).
    /// - Throws: `BlockListError`; the list is unchanged then.
    @discardableResult
    public func remove(_ destination: Data) throws(BlockListError) -> Bool {
        guard contains(destination) else { return false }
        let updated = entries.filter { $0.destination != destination }
        try write(updated)
        entries = updated
        return true
    }

    /// Replaces the whole list (a restore from a backup), writing it first. Invalid entries and
    /// the owner's address are left out.
    public func replaceAll(with destinations: [Data], at date: Date) throws(BlockListError) {
        var seen = Set<Data>()
        let updated = destinations.filter { $0.count == ContactAddress.byteCount && $0 != owner && seen.insert($0).inserted }
            .map { BlockedDestination(destination: Data($0), blockedAt: date) }
        try write(updated)
        entries = updated
    }

    /// Writes `destinations` as the list of `owner` in `file`, before any identity is loaded (the
    /// restore installs the block list together with the key, before networking starts).
    public static func install(_ destinations: [Data], owner: Data, in file: URL, at date: Date) throws(BlockListError) {
        let store = BlockListStore(file: file, owner: owner)
        try store.replaceAll(with: destinations, at: date)
    }

    /// Writes the list atomically with file protection.
    private func write(_ updated: [BlockedDestination]) throws(BlockListError) {
        let contents = FileContents(version: Self.fileVersion, owner: owner, entries: updated)
        do {
            let data = try JSONEncoder.blockList.encode(contents)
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
}

extension JSONEncoder {
    /// The encoder of `blocked.json`.
    fileprivate static var blockList: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.dataEncodingStrategy = .base64
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    /// The decoder of `blocked.json`.
    fileprivate static var blockList: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        decoder.dataDecodingStrategy = .base64
        return decoder
    }
}

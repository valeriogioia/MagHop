// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// A contact saved on this device: an LXMF address with an optional local name.
public struct SavedContact: Codable, Equatable, Identifiable, Sendable {
    /// The contact's `lxmf.delivery` destination hash (16 bytes), the key of the contact.
    public var destination: Data
    /// A name chosen on this device; never sent to anyone. Nil when the announced name is used.
    public var alias: String?
    /// When the contact was saved.
    public var savedAt: Date

    /// Creates a contact; a blank alias is stored as nil.
    public init(destination: Data, alias: String? = nil, savedAt: Date) {
        self.destination = destination
        self.alias = SavedContact.cleanAlias(alias)
        self.savedAt = savedAt
    }

    /// The destination hash, which identifies the contact.
    public var id: Data {
        destination
    }

    /// An alias without surrounding whitespace, or nil when it is missing or blank.
    public static func cleanAlias(_ alias: String?) -> String? {
        guard let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// The saved contacts, kept in one JSON file next to the app's other data.
///
/// Like `MessengerStore`, the file is written atomically, so a crash never leaves it half written,
/// and a file that cannot be decoded is moved aside (`*.corrupt`) so the store starts empty.
/// The store is not thread-safe: use it from one actor (the app uses the main actor).
public final class ContactStore {
    /// The file that holds the contacts.
    public let file: URL

    private var contactsByDestination: [Data: SavedContact] = [:]
    private var dirty = false

    /// Opens the store backed by `file` and loads it; a missing file means no contacts.
    public init(file: URL) {
        self.file = file
        for contact in Self.load(from: file) where contact.destination.count == ContactAddress.byteCount {
            if contactsByDestination[contact.destination] == nil {
                contactsByDestination[contact.destination] = SavedContact(
                    destination: contact.destination,
                    alias: contact.alias,
                    savedAt: contact.savedAt
                )
            }
        }
    }

    /// The default file for the contacts of one identity: `Application Support/Contacts/<address>.json`.
    ///
    /// Keying the file by our own address keeps the contacts of the mock identity apart from the
    /// real ones.
    public static func defaultFile(ownDestination: Data) throws -> URL {
        try MessengerStore.defaultDirectory(name: "Contacts")
            .appendingPathComponent("\(ownDestination.hex).json")
    }

    /// Every contact, oldest first.
    public var contacts: [SavedContact] {
        contactsByDestination.values.sorted {
            ($0.savedAt, $0.destination.hex) < ($1.savedAt, $1.destination.hex)
        }
    }

    /// The contact saved for a destination, if any.
    public func contact(_ destination: Data) -> SavedContact? {
        contactsByDestination[destination]
    }

    /// Adds a contact unless one with the same destination exists.
    ///
    /// - Returns: The stored contact: the new one, or the existing one, left unchanged.
    @discardableResult
    public func insert(_ contact: SavedContact) -> SavedContact {
        if let existing = contactsByDestination[contact.destination] {
            return existing
        }
        contactsByDestination[contact.destination] = contact
        dirty = true
        return contact
    }

    /// Replaces the local name of a saved contact; does nothing for an unknown destination.
    public func setAlias(_ alias: String?, for destination: Data) {
        guard var contact = contactsByDestination[destination] else { return }
        let cleaned = SavedContact.cleanAlias(alias)
        guard contact.alias != cleaned else { return }
        contact.alias = cleaned
        contactsByDestination[destination] = contact
        dirty = true
    }

    /// Removes a saved contact from the file, then from memory; its conversation is not touched.
    ///
    /// - Throws: The error of the write. The contact is then still saved, in memory and in the file.
    public func remove(_ destination: Data) throws {
        guard contactsByDestination[destination] != nil else { return }
        try write(contacts.filter { $0.destination != destination })
        contactsByDestination[destination] = nil
        dirty = false
    }

    /// Forgets a contact in memory only, after the write that added it failed: the file never had it.
    func takeBack(_ destination: Data) {
        contactsByDestination[destination] = nil
    }

    /// Whether some changes are not written yet.
    public var hasUnsavedChanges: Bool {
        dirty
    }

    /// Writes the file when something changed, creating its directory when needed.
    public func flush() throws {
        guard dirty else { return }
        try write(contacts)
        dirty = false
    }

    // MARK: - Private

    /// Replaces the file with `contacts`, creating its directory when needed.
    private func write(_ contacts: [SavedContact]) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try Self.encoder.encode(contacts)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    /// Decodes the file; an undecodable file is moved aside.
    private static func load(from file: URL) -> [SavedContact] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        do {
            return try decoder.decode([SavedContact].self, from: data)
        } catch {
            let aside = file.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            return []
        }
    }

    /// A JSON encoder for the file (a new one each time: encoders are not shared).
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.dataEncodingStrategy = .base64
        return encoder
    }

    /// A JSON decoder for the file.
    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        decoder.dataDecodingStrategy = .base64
        return decoder
    }
}

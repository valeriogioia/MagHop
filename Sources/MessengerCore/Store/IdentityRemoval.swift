// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Errors of identity removal. Descriptions never contain secret data.
public enum IdentityRemovalError: Error, Equatable, CustomStringConvertible {
    /// The data directory could not be set aside; nothing was changed.
    case dataNotMoved(String)
    /// The private key could not be removed; the data was put back and nothing was changed.
    case keyNotRemoved(String)
    /// The replacement key could not be saved; the old key and data were kept.
    case keyNotReplaced(String)

    /// A short description for logs and tests.
    public var description: String {
        switch self {
        case .dataNotMoved(let reason):
            return "The identity data could not be moved: \(reason)"
        case .keyNotRemoved(let reason):
            return "The identity key could not be removed: \(reason)"
        case .keyNotReplaced(let reason):
            return "The identity key could not be replaced: \(reason)"
        }
    }
}

/// Removes an identity from this device: its private key and every file of its data directory
/// (settings, peers, relays, conversations, pending sends, contacts, the announce stamp cache).
///
/// The removal is all or nothing as far as the identity is concerned:
/// 1. The data directory is renamed to a hidden tombstone next to it, in one atomic step. If
///    that fails, nothing changed.
/// 2. The private key is deleted and read back. If that fails, the tombstone is renamed back,
///    so the identity stays complete and usable.
/// 3. Only then is the removal a success. A fresh data directory is written with the settings
///    that are not tied to the identity and a marker that keeps the app at "Set up MagHop"
///    across relaunches, and the tombstone is deleted. These steps are best effort: a leftover
///    tombstone holds no key and is deleted by `removeLeftovers()` later.
public struct IdentityRemoval: Sendable {
    /// Name of the marker file that keeps the app at "Set up MagHop" until the user chooses it.
    static let setupMarkerName = "identity-removed"
    /// Prefix of the tombstone directories, after the hidden-file dot and the directory's name.
    static let tombstoneInfix = ".removing-"

    /// The private key's storage.
    public let identity: IdentityStore
    /// The identity's data directory (the `MessengerStore` directory).
    public let directory: URL
    /// Files outside `directory` that belong to the identity, removed on a best-effort basis.
    public let extraFiles: [URL]

    /// Creates the removal of the identity whose key is in `identity` and whose data is in
    /// `directory`; `extraFiles` lists other files of that identity (for example contacts kept
    /// elsewhere by earlier versions).
    public init(identity: IdentityStore, directory: URL, extraFiles: [URL] = []) {
        self.identity = identity
        self.directory = directory
        self.extraFiles = extraFiles
    }

    /// What deletion keeps from the settings: the servers with their display order, and whether the local network
    /// explanation was shown (iOS asks for that permission once per device). The public name is
    /// part of the identity's profile and is cleared; the connection is turned back on. The
    /// appearance lives in the user defaults and is not touched.
    public static func settingsKept(from settings: AppSettings) -> AppSettings {
        var kept = AppSettings(
            servers: settings.servers,
            displayName: "",
            connectionEnabled: true,
            localNetworkRationaleShown: settings.localNetworkRationaleShown
        )
        kept.serverOrder = settings.serverOrder
        return kept
    }

    /// Removes the identity. Stop every user of the data directory (the engine and the store's
    /// writes) before calling it.
    ///
    /// - Parameter settings: The current settings; the part returned by `settingsKept(from:)`
    ///   is written to the fresh data directory.
    /// - Throws: `IdentityRemovalError` when the identity could not be removed. The identity is
    ///   then left complete: its key and its data are where they were.
    public func remove(keeping settings: AppSettings) throws {
        let fileManager = FileManager.default
        let tombstone = directory.deletingLastPathComponent()
            .appendingPathComponent(".\(directory.lastPathComponent)\(Self.tombstoneInfix)\(UUID().uuidString)", isDirectory: true)
        let hadDirectory = fileManager.fileExists(atPath: directory.path)
        if hadDirectory {
            do {
                try fileManager.moveItem(at: directory, to: tombstone)
            } catch {
                throw IdentityRemovalError.dataNotMoved(error.localizedDescription)
            }
        }

        do {
            try identity.deleteKey()
        } catch {
            if hadDirectory {
                try? fileManager.moveItem(at: tombstone, to: directory)
            }
            throw IdentityRemovalError.keyNotRemoved(String(describing: error))
        }

        // The identity is gone. What follows only tidies up.
        writeFreshDirectory(settings: Self.settingsKept(from: settings))
        if hadDirectory {
            try? fileManager.removeItem(at: tombstone)
        }
        for file in extraFiles {
            try? fileManager.removeItem(at: file)
        }
        removeLeftovers()
    }

    /// Replaces the identity with `replacement`: the deletion path of `remove(keeping:)`, with
    /// the new key installed in place of the removal of the old one. Stop every user of the data
    /// directory (the engine and the store's writes) before calling it.
    ///
    /// All or nothing, like the removal:
    /// 1. The data directory is renamed to a tombstone. If that fails, nothing changed.
    /// 2. The new key overwrites the old one and is read back (`IdentityStore.install`, which
    ///    puts the old key back when the check fails). If that fails, the tombstone is renamed
    ///    back, so the old identity stays complete and usable.
    /// 3. Only then is the replacement a success. A fresh data directory is written with the
    ///    settings that are not tied to the identity, without the setup marker (the app goes on
    ///    with the new identity), and the old identity's files are deleted, best effort.
    ///
    /// - Throws: `IdentityRemovalError` when the identity could not be replaced. The old identity
    ///   is then left complete: its key and its data are where they were.
    public func replace(with replacement: Identity, keeping settings: AppSettings) throws {
        let fileManager = FileManager.default
        let tombstone = directory.deletingLastPathComponent()
            .appendingPathComponent(".\(directory.lastPathComponent)\(Self.tombstoneInfix)\(UUID().uuidString)", isDirectory: true)
        let hadDirectory = fileManager.fileExists(atPath: directory.path)
        if hadDirectory {
            do {
                try fileManager.moveItem(at: directory, to: tombstone)
            } catch {
                throw IdentityRemovalError.dataNotMoved(error.localizedDescription)
            }
        }

        do {
            try identity.install(replacement, replacing: true)
        } catch {
            if hadDirectory {
                try? fileManager.moveItem(at: tombstone, to: directory)
            }
            throw IdentityRemovalError.keyNotReplaced(String(describing: error))
        }

        // The new identity is in place. What follows only tidies up.
        writeFreshDirectory(settings: Self.settingsKept(from: settings), awaitingSetup: false)
        if hadDirectory {
            try? fileManager.removeItem(at: tombstone)
        }
        for file in extraFiles {
            try? fileManager.removeItem(at: file)
        }
        removeLeftovers()
    }

    /// Whether an identity was removed here and the user has not chosen "Set up MagHop" yet.
    public static func isAwaitingSetup(directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(setupMarkerName).path)
    }

    /// Records that the user chose "Set up MagHop": the app starts normally from now on.
    public static func finishSetup(directory: URL) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(setupMarkerName))
    }

    /// Deletes the tombstones that earlier removals could not delete.
    public func removeLeftovers() {
        Self.removeLeftovers(of: directory)
    }

    /// Deletes the tombstones of `directory` that earlier removals could not delete.
    public static func removeLeftovers(of directory: URL) {
        let fileManager = FileManager.default
        let parent = directory.deletingLastPathComponent()
        let prefix = ".\(directory.lastPathComponent)\(tombstoneInfix)"
        let names = (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            try? fileManager.removeItem(at: parent.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Writes the settings that survive in a new, empty data directory, with the setup marker
    /// when the app must wait for "Set up MagHop".
    private func writeFreshDirectory(settings: AppSettings, awaitingSetup: Bool = true) {
        guard let store = try? MessengerStore(directory: directory) else { return }
        store.updateSettings(settings)
        try? store.flush()
        if awaitingSetup {
            try? Data().write(to: directory.appendingPathComponent(Self.setupMarkerName), options: .atomic)
        }
    }
}

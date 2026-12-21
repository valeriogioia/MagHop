// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// The places on disk that hold chats, and the rule that decides which of them iCloud and
/// computer backups may copy (`mvp-chat-backups-*` boards, RM-089).
///
/// Every chat location lives under one of `roots`: the store directory
/// (`Application Support/Messenger`, with its JSON files, `conversations/`, `Attachments/` and
/// `ProfilePhotos/`) and the contacts directory of earlier versions
/// (`Application Support/Contacts`). Drafts are kept in memory only, and the app keeps no
/// database files (`-wal`, `-shm`) and nothing chat-related in Caches; exports are written to the
/// temporary directory, which iOS never backs up.
///
/// The flag is set on each root, so files and directories created later inherit the exclusion
/// without a flag of their own, and on every item below it, so an item moved elsewhere keeps it.
/// Some items stay excluded in both states (`isAlwaysExcluded(_:)`): the activity log, heard
/// peers, profile photos and voice note transcripts. The identity key is a Keychain item that
/// is never migrated (`ThisDeviceOnly`), so no backup holds it.
public struct DeviceBackupLocations: Sendable, Equatable {
    /// The directories that hold chat data.
    public let roots: [URL]

    /// Uses `roots` as the chat locations.
    public init(roots: [URL]) {
        self.roots = roots
    }

    /// The store directory and the contacts directory of earlier versions, which may not exist.
    public static func standard(storeDirectory: URL) -> DeviceBackupLocations {
        var roots = [storeDirectory]
        if let contacts = try? MessengerStore.defaultDirectory(name: "Contacts"), contacts != storeDirectory {
            roots.append(contacts)
        }
        return DeviceBackupLocations(roots: roots)
    }

    /// Whether `url`, an item under a root, stays out of device backups whatever the setting:
    /// the activity log, heard peers, profile photos (received ones and the owner's), and
    /// voice note transcripts, whose index is rebuilt from these files.
    public static func isAlwaysExcluded(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name == "activity-log.jsonl"
            || name == "heard.json"
            || name == "ProfilePhotos"
            || name.hasPrefix(VoiceTranscriptStore.filePrefix)
    }

    /// Whether the data in `directory` belongs to an installation from before this setting,
    /// so its backups held chats: it holds files other than hidden ones and a block list
    /// restored with the identity (the same test as a new store in `MessengerStore`).
    public static func holdsEarlierData(_ directory: URL) -> Bool {
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return !contents.filter { !$0.hasPrefix(".") && $0 != "blocked.json" }.isEmpty
    }

    /// Whether the first root is currently excluded from backups; false when it does not exist.
    public func rootIsExcluded() -> Bool {
        guard var root = roots.first else { return false }
        root.removeAllCachedResourceValues()
        guard let values = try? root.resourceValues(forKeys: [.isExcludedFromBackupKey]) else { return false }
        return values.isExcludedFromBackup ?? false
    }

    /// One item and the backup flag `apply(included:)` gives it.
    public struct Flag: Sendable, Equatable {
        /// The root or the item below it.
        public let url: URL
        /// Whether the item is excluded from device backups.
        public let excluded: Bool

        /// The flag `excluded` for the item at `url`.
        public init(url: URL, excluded: Bool) {
            self.url = url
            self.excluded = excluded
        }
    }

    /// The flag of every root and every item below it for the setting `included`, in the
    /// order `apply(included:)` writes them (each directory before its contents): excluded
    /// unless `included`, and always excluded for `isAlwaysExcluded(_:)` items and everything
    /// inside them. Roots that do not exist are left out. Reads the directories, writes nothing.
    ///
    /// It holds the whole rule, so tests check it here: macOS applies flag writes
    /// asynchronously and reads can show an earlier state for a while after `apply(included:)`.
    public func plan(included: Bool) -> [Flag] {
        var flags: [Flag] = []
        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            Self.walk(root, excluded: !included, into: &flags)
        }
        return flags
    }

    /// Sets the backup flag of every item of `plan(included:)`. Nothing is moved or deleted.
    ///
    /// Throws the first failure after trying every item.
    public func apply(included: Bool) throws {
        try Self.write(plan(included: included)) { excluded, url in
            try Self.setExcluded(excluded, on: url)
        }
    }

    /// Writes every flag of `plan` with `setExcluded`, even after a failure, and throws the
    /// first failure afterwards.
    static func write(_ plan: [Flag], with setExcluded: (Bool, URL) throws -> Void) throws {
        var firstError: Error?
        for flag in plan {
            do {
                try setExcluded(flag.excluded, flag.url)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    /// Adds the flag of `url` and, for a directory, of everything below it.
    private static func walk(_ url: URL, excluded: Bool, into flags: inout [Flag]) {
        flags.append(Flag(url: url, excluded: excluded))
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: Set(keys)),
              values.isDirectory == true, values.isSymbolicLink != true,
              let children = try? FileManager.default.contentsOfDirectory(
                  at: url, includingPropertiesForKeys: keys, options: []
              ) else { return }
        for child in children {
            walk(child, excluded: excluded || isAlwaysExcluded(child), into: &flags)
        }
    }

    /// Sets the flag of one item.
    ///
    /// The flag is always written. Reading it first cannot tell whether the item has a flag of
    /// its own: on macOS an item reads as excluded while a directory above it is excluded, so
    /// skipping the items that already read as excluded left every item below an excluded root
    /// without its own flag, and an always-excluded item could end up included once the root
    /// was cleared.
    private static func setExcluded(_ excluded: Bool, on url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        try url.setResourceValues(values)
    }
}

/// Include chats in device backups (Settings → Privacy → Backups). A preference of this
/// installation, saved in the user defaults rather than in the identity's settings.
///
/// New installations start off. An installation from before the setting starts with what its
/// files actually allow: chats it already backed up stay included until the owner chooses.
/// Turning it on or off only changes the backup flags (`DeviceBackupLocations`), never any data.
@MainActor
@Observable
public final class DeviceBackupSettings {
    /// The user defaults key of the choice.
    public nonisolated static let defaultsKey = "deviceBackupsIncludeChats"

    /// Whether chats are included in device backups: the last state applied to the files.
    public private(set) var includesChats: Bool
    /// The chat locations.
    @ObservationIgnored public let locations: DeviceBackupLocations
    @ObservationIgnored private let defaults: UserDefaults

    /// Reads the saved choice, or resolves it once (`resolve(defaults:locations:)`).
    public init(locations: DeviceBackupLocations, defaults: UserDefaults = .standard) {
        self.locations = locations
        self.defaults = defaults
        includesChats = Self.resolve(defaults: defaults, locations: locations)
    }

    /// The saved choice; without one, decides it and saves it: on when the first root already
    /// holds data that is not excluded (an upgrade), off otherwise (a new installation).
    ///
    /// Call it before the store directory is first created, so a new installation is told apart.
    @discardableResult
    public nonisolated static func resolve(defaults: UserDefaults, locations: DeviceBackupLocations) -> Bool {
        if let saved = defaults.object(forKey: defaultsKey) as? Bool { return saved }
        let included: Bool
        if let root = locations.roots.first, holdsEarlierData(root) {
            included = !locations.rootIsExcluded()
        } else {
            included = false
        }
        defaults.set(included, forKey: defaultsKey)
        return included
    }

    /// See `DeviceBackupLocations.holdsEarlierData(_:)`.
    private nonisolated static func holdsEarlierData(_ directory: URL) -> Bool {
        DeviceBackupLocations.holdsEarlierData(directory)
    }

    /// Applies the saved choice to the files again, off the main thread: at launch, and after
    /// new stores or attachment directories were created. Failures are left for the next time.
    public nonisolated static func reapply(defaults: UserDefaults = .standard, locations: DeviceBackupLocations) async {
        let included = resolve(defaults: defaults, locations: locations)
        await Task.detached(priority: .utility) {
            try? locations.apply(included: included)
        }.value
    }

    /// Includes or excludes chats. On failure, restores the flags of the last applied state,
    /// keeps `includesChats` and throws.
    public func setIncludesChats(_ included: Bool) async throws {
        guard included != includesChats else { return }
        let locations = locations
        let previous = includesChats
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try locations.apply(included: included)
                return .success(())
            } catch {
                try? locations.apply(included: previous)
                return .failure(error)
            }
        }.value
        try result.get()
        includesChats = included
        defaults.set(included, forKey: Self.defaultsKey)
    }
}

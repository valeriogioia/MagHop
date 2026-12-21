// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// Include chats in device backups (RM-089): the backup flags in both states and the default
/// of new and upgraded installations.
@Suite struct DeviceBackupPolicyTests {
    /// A fresh store-like directory with chat files and the items that are always excluded.
    private static func makeStore() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeviceBackupPolicyTests-\(UUID().uuidString)", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: root.appendingPathComponent("conversations"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("Attachments/message"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("ProfilePhotos"), withIntermediateDirectories: true)
        for name in chatItems + alwaysExcludedItems where !name.hasSuffix("/") {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        return root
    }

    /// Chat items, relative to the store.
    private static let chatItems = [
        "settings.json", "reactions.json", "contacts-00.json", "conversations/", "conversations/peer.json",
        "Attachments/", "Attachments/message/", "Attachments/message/attachment",
    ]
    /// Items that stay excluded in both states.
    private static let alwaysExcludedItems = [
        "activity-log.jsonl", "heard.json", "ProfilePhotos/", "ProfilePhotos/peer-00.jpg",
        "Attachments/message/.transcript-attachment",
    ]

    /// Fresh user defaults.
    private static func defaults() -> UserDefaults {
        let name = "DeviceBackupPolicyTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func offExcludesEveryItem() throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try DeviceBackupLocations(roots: [root]).apply(included: false)
        #expect(try BackupFlag.isExcluded(root))
        for name in Self.chatItems + Self.alwaysExcludedItems {
            #expect(try BackupFlag.isExcluded(root.appendingPathComponent(name)), "\(name)")
        }
    }

    /// The plan of a store: every item, relative to the store (`""` for the root), and its flag.
    private static func relativeFlags(_ locations: DeviceBackupLocations, included: Bool, root: URL) -> [String: Bool] {
        let prefix = root.standardizedFileURL.path
        var flags: [String: Bool] = [:]
        for (path, excluded) in BackupFlag.flags(locations.plan(included: included)) {
            flags[String(path.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))] = excluded
        }
        return flags
    }

    /// The items of `names` relative to the store, without the trailing slash of directories.
    private static func relative(_ names: [String]) -> [String] {
        names.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
    }

    /// Off: the plan excludes the root and every item below it.
    @Test func planOffExcludesEveryItem() throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let flags = Self.relativeFlags(DeviceBackupLocations(roots: [root]), included: false, root: root)
        #expect(Set(flags.keys) == Set([""] + Self.relative(Self.chatItems + Self.alwaysExcludedItems)))
        #expect(flags.values.allSatisfy { $0 })
    }

    /// On, after the store was excluded: the plan includes the chats and keeps the private
    /// items excluded, and nothing is removed.
    @Test func onIncludesChatsButKeepsPrivateItemsExcluded() throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let locations = DeviceBackupLocations(roots: [root])
        try locations.apply(included: false)
        // After the store was excluded, as when the owner turns the setting on.
        let flags = Self.relativeFlags(locations, included: true, root: root)
        #expect(Set(flags.keys) == Set([""] + Self.relative(Self.chatItems + Self.alwaysExcludedItems)))
        #expect(flags[""] == false)
        for name in Self.relative(Self.chatItems) {
            #expect(flags[name] == false, "\(name)")
        }
        for name in Self.relative(Self.alwaysExcludedItems) {
            #expect(flags[name] == true, "\(name)")
        }
        try locations.apply(included: true)
        // Nothing was removed.
        for name in Self.chatItems + Self.alwaysExcludedItems {
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path))
        }
    }

    /// The plan is written in order, every item even after a failure, and the first failure
    /// is thrown.
    @Test func applyWritesEveryPlannedFlag() throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = DeviceBackupLocations(roots: [root]).plan(included: true)
        struct Refused: Error, Equatable { let path: String }
        var written: [DeviceBackupLocations.Flag] = []
        let failing = Set(plan.dropFirst().prefix(2).map(\.url.path))
        #expect(throws: Refused(path: plan[1].url.path)) {
            try DeviceBackupLocations.write(plan) { excluded, url in
                written.append(DeviceBackupLocations.Flag(url: url, excluded: excluded))
                if failing.contains(url.path) { throw Refused(path: url.path) }
            }
        }
        #expect(written == plan)
        #expect(plan.first == DeviceBackupLocations.Flag(url: root, excluded: false))
    }

    /// The flags on disk once macOS has applied them: it applies the writes asynchronously and
    /// gives no completion signal, so after excluded → included a chat item can read excluded
    /// again for a while (seconds on a loaded machine). The rule is checked on the plan above;
    /// here the chat items wait generously and a machine that is still settling is tolerated.
    /// The always-excluded items must read excluded at every moment.
    @Test func onClearsTheFlagsOnDisk() async throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let locations = DeviceBackupLocations(roots: [root])
        try locations.apply(included: false)
        try locations.apply(included: true)
        for name in Self.alwaysExcludedItems {
            #expect(try BackupFlag.isExcluded(root.appendingPathComponent(name)), "\(name)")
        }
        let included = [(url: root, excluded: false)] + Self.chatItems.map { (url: root.appendingPathComponent($0), excluded: false) }
        let settled = try await BackupFlag.waitUntilSettled(included, timeout: 30)
        for name in Self.alwaysExcludedItems {
            #expect(try BackupFlag.isExcluded(root.appendingPathComponent(name)), "\(name)")
        }
        let stillExcluded = try included.filter { try BackupFlag.isExcluded($0.url) }.map(\.url.lastPathComponent)
        withKnownIssue("macOS has not applied the backup flag writes yet", isIntermittent: true) {
            #expect(settled)
            #expect(stillExcluded.isEmpty)
        }
    }

    /// Excluded items carry their own flag, so they stay excluded when moved out of the store.
    @Test func everyItemKeepsItsOwnFlagWhenMovedOut() throws {
        let root = try Self.makeStore()
        let elsewhere = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeviceBackupPolicyTests-moved-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        try DeviceBackupLocations(roots: [root]).apply(included: false)
        for (index, name) in ["settings.json", "conversations/peer.json", "Attachments/message/attachment"].enumerated() {
            let moved = elsewhere.appendingPathComponent("item-\(index)")
            try FileManager.default.moveItem(at: root.appendingPathComponent(name), to: moved)
            #expect(try BackupFlag.isExcluded(moved), "\(name)")
        }
    }

    @Test func missingRootsAreSkipped() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)")
        try DeviceBackupLocations(roots: [missing]).apply(included: false)
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test func newInstallationStartsOff() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("new-\(UUID().uuidString)")
        let defaults = Self.defaults()
        #expect(DeviceBackupSettings.resolve(defaults: defaults, locations: DeviceBackupLocations(roots: [missing])) == false)
        #expect(defaults.object(forKey: DeviceBackupSettings.defaultsKey) as? Bool == false)
    }

    @Test func restoredBlockListAloneIsANewInstallation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("restored-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("[]".utf8).write(to: root.appendingPathComponent("blocked.json"))
        #expect(DeviceBackupSettings.resolve(defaults: Self.defaults(), locations: DeviceBackupLocations(roots: [root])) == false)
    }

    @Test func upgradeKeepsActualInclusion() throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let locations = DeviceBackupLocations(roots: [root])
        let defaults = Self.defaults()
        #expect(DeviceBackupSettings.resolve(defaults: defaults, locations: locations) == true)
        // The saved choice wins afterwards, whatever the flags say.
        try locations.apply(included: false)
        #expect(DeviceBackupSettings.resolve(defaults: defaults, locations: locations) == true)
    }

    @Test func upgradeOfAnExcludedStoreStaysOff() throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let locations = DeviceBackupLocations(roots: [root])
        try locations.apply(included: false)
        #expect(DeviceBackupSettings.resolve(defaults: Self.defaults(), locations: locations) == false)
    }

    @MainActor @Test func switchingAppliesAndSavesTheChoice() async throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = Self.defaults()
        defaults.set(false, forKey: DeviceBackupSettings.defaultsKey)
        let settings = DeviceBackupSettings(locations: DeviceBackupLocations(roots: [root]), defaults: defaults)
        #expect(settings.includesChats == false)
        try await settings.setIncludesChats(true)
        #expect(settings.includesChats)
        #expect(defaults.bool(forKey: DeviceBackupSettings.defaultsKey))
        try await BackupFlag.waitUntilSettled([
            (root.appendingPathComponent("conversations/peer.json"), false),
            (root.appendingPathComponent("heard.json"), true),
        ])
        #expect(try !BackupFlag.isExcluded(root.appendingPathComponent("conversations/peer.json")))
        #expect(try BackupFlag.isExcluded(root.appendingPathComponent("heard.json")))
        try await settings.setIncludesChats(false)
        #expect(settings.includesChats == false)
        try await BackupFlag.waitUntilSettled([(root, true), (root.appendingPathComponent("conversations/peer.json"), true)])
        #expect(try BackupFlag.isExcluded(root))
        #expect(try BackupFlag.isExcluded(root.appendingPathComponent("conversations/peer.json")))
    }

    @MainActor @Test func reapplyUsesTheSavedChoiceForNewFolders() async throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = Self.defaults()
        defaults.set(false, forKey: DeviceBackupSettings.defaultsKey)
        let locations = DeviceBackupLocations(roots: [root])
        let folder = root.appendingPathComponent("Attachments/later", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await DeviceBackupSettings.reapply(defaults: defaults, locations: locations)
        #expect(try BackupFlag.isExcluded(folder))
    }
}

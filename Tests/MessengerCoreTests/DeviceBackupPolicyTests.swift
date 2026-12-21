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

    @Test func onIncludesChatsButKeepsPrivateItemsExcluded() async throws {
        let root = try Self.makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let locations = DeviceBackupLocations(roots: [root])
        try locations.apply(included: false)
        try locations.apply(included: true)
        try await BackupFlag.waitUntilSettled(
            [(root, false)]
                + Self.chatItems.map { (root.appendingPathComponent($0), false) }
                + Self.alwaysExcludedItems.map { (root.appendingPathComponent($0), true) }
        )
        #expect(try !BackupFlag.isExcluded(root))
        for name in Self.chatItems {
            #expect(try !BackupFlag.isExcluded(root.appendingPathComponent(name)), "\(name)")
        }
        for name in Self.alwaysExcludedItems {
            #expect(try BackupFlag.isExcluded(root.appendingPathComponent(name)), "\(name)")
        }
        // Nothing was removed.
        for name in Self.chatItems + Self.alwaysExcludedItems {
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path))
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

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Security

extension MessengerBootstrap {
    /// The secret store of the app's Keychain items under `service`.
    ///
    /// On iOS and in every release build this is always `SystemKeychain`. A debug Mac build
    /// that is only signed to run locally has no keychain entitlement, so the data protection
    /// keychain refuses it (`errSecMissingEntitlement`); such a build keeps its secrets in a
    /// development file store inside the app's container instead (see `DevelopmentSecretStore`).
    nonisolated static func secretStore(service: String) -> any SecretStore {
        #if os(macOS) && DEBUG
        if !DevelopmentSecretStore.isKeychainAvailable {
            return DevelopmentSecretStore.shared(service: service)
        }
        #endif
        return SystemKeychain(service: service)
    }
}

#if os(macOS) && DEBUG
/// Secrets of a debug Mac build that cannot use the data protection keychain: one file per
/// account in Application Support, readable only by the user. Release builds never compile it.
final class DevelopmentSecretStore: SecretStore, @unchecked Sendable {
    /// Whether the data protection keychain accepts this process, probed once by adding and
    /// removing a throwaway item (a read reports "not found" even without the entitlement).
    static let isKeychainAvailable: Bool = {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "MagHop.probe",
            kSecAttrAccount as String: "probe",
            kSecUseDataProtectionKeychain as String: true,
        ]
        var add = query
        add[kSecValueData as String] = Data([0])
        let status = SecItemAdd(add as CFDictionary, nil)
        SecItemDelete(query as CFDictionary)
        return status != errSecMissingEntitlement
    }()

    /// The stores made so far, one per service, so every caller shares the same lock.
    nonisolated(unsafe) private static var stores: [String: DevelopmentSecretStore] = [:]
    /// Guards `stores`.
    private static let storesLock = NSLock()

    /// The store of `service`, made once.
    static func shared(service: String) -> DevelopmentSecretStore {
        storesLock.withLock {
            if let store = stores[service] {
                return store
            }
            let base = (try? MessengerStore.defaultDirectory(name: "DevelopmentSecrets"))
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("DevelopmentSecrets")
            let store = DevelopmentSecretStore(directory: base.appendingPathComponent(service, isDirectory: true))
            stores[service] = store
            return store
        }
    }

    private let directory: URL
    private let lock = NSLock()

    /// Creates a store whose files live in `directory`.
    init(directory: URL) {
        self.directory = directory
    }

    /// The file of `account`; the name is hex so that any account string is a safe file name.
    private func file(account: String) -> URL {
        directory.appendingPathComponent(Data(account.utf8).map { String(format: "%02x", $0) }.joined())
    }

    /// Returns the secret saved under `account`, or nil when there is none.
    func readSecret(account: String) throws -> Data? {
        lock.withLock { try? Data(contentsOf: file(account: account)) }
    }

    /// Saves `secret` under `account`, replacing any previous value, readable by the user only.
    func writeSecret(_ secret: Data, account: String) throws {
        try lock.withLock {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            let url = file(account: account)
            try secret.write(to: url, options: [.atomic, .completeFileProtection])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    /// Removes the secret saved under `account`, if any.
    func deleteSecret(account: String) throws {
        try lock.withLock {
            let url = file(account: account)
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            try FileManager.default.removeItem(at: url)
        }
    }
}
#endif

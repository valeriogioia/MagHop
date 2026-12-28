// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Security

extension MessengerBootstrap {
    /// The secret store of the app's Keychain items under `service`.
    ///
    /// On iOS this is always `SystemKeychain`. A debug Mac build that is only signed to run
    /// locally has no keychain entitlement, so the data protection keychain refuses it
    /// (`errSecMissingEntitlement`); such a build keeps its secrets in files inside the app's
    /// container instead (see `DevelopmentSecretStore`). A Mac build signed by a team uses the
    /// Keychain and first moves there what such a build left in the container.
    nonisolated static func secretStore(service: String) -> any SecretStore {
        #if os(macOS)
        let files = DevelopmentSecretStore.shared(service: service)
        #if DEBUG
        if !DevelopmentSecretStore.isKeychainAvailable {
            return files
        }
        #endif
        return AdoptingSecretStore(keychain: SystemKeychain(service: service), files: files)
        #else
        return SystemKeychain(service: service)
        #endif
    }
}

#if os(macOS)
/// The Keychain of a team-signed Mac build, which takes over the secrets that a build signed to
/// run locally kept in files of the same container (see `DevelopmentSecretStore`).
///
/// Without this, the first launch of a signed build would find no identity in the Keychain and
/// offer a new one. A secret is moved when it is first read: it is written to the Keychain, read
/// back, and only then is its file removed. The Keychain always wins: a file that differs from
/// what the Keychain holds is neither used nor removed. Any failure is thrown, so that it is
/// never mistaken for a missing identity, and leaves the file in place.
final class AdoptingSecretStore: SecretStore {
    /// One move at a time in the process: a second reader must not find the Keychain still empty
    /// and the file already gone.
    private static let lock = NSLock()

    private let keychain: any SecretStore
    private let files: DevelopmentSecretStore

    /// Creates a store over `keychain` that adopts the secrets in `files`.
    init(keychain: any SecretStore, files: DevelopmentSecretStore) {
        self.keychain = keychain
        self.files = files
    }

    /// Returns the secret of `account` in the Keychain, moving it there first when only the file
    /// has it; nil when there is none.
    func readSecret(account: String) throws -> Data? {
        try Self.lock.withLock {
            if let secret = try keychain.readSecret(account: account) {
                // The file of a move that was interrupted before its last step.
                if (try? files.savedSecret(account: account)) == secret {
                    try? files.retireSecret(account: account)
                }
                return secret
            }
            guard let secret = try files.savedSecret(account: account) else { return nil }
            try keychain.writeSecret(secret, account: account)
            guard try keychain.readSecret(account: account) == secret else {
                throw SecretMoveError.notVerified
            }
            // A file that stays is tried again at the next read.
            try? files.retireSecret(account: account)
            return secret
        }
    }

    /// Saves `secret` in the Keychain.
    func writeSecret(_ secret: Data, account: String) throws {
        try Self.lock.withLock { try keychain.writeSecret(secret, account: account) }
    }

    /// Removes the secret from the container first, so that it is never adopted again, then from
    /// the Keychain.
    func deleteSecret(account: String) throws {
        try Self.lock.withLock {
            try files.deleteSecret(account: account)
            try keychain.deleteSecret(account: account)
        }
    }
}

/// Errors of the move of a secret from the container to the Keychain.
enum SecretMoveError: Error, Equatable, CustomStringConvertible {
    /// The Keychain gave back something else than what was written. The file is still there.
    case notVerified
    /// A team-signed build moved the identity to the Keychain, which this build cannot read.
    case movedToKeychain

    /// A short description that never contains secret data.
    var description: String {
        switch self {
        case .notVerified:
            return "It could not be moved to the Keychain."
        case .movedToKeychain:
            return "It is in the Keychain, which only the signed version of MagHop can read. Open that version."
        }
    }
}

/// Secrets of a debug Mac build that cannot use the data protection keychain: one file per
/// account in Application Support, readable only by the user. Release builds never write here:
/// they only move what they find to the Keychain (`AdoptingSecretStore`).
final class DevelopmentSecretStore: SecretStore, @unchecked Sendable {
    #if DEBUG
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
    #endif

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

    /// The note that the secret of `account` went to the Keychain. It holds no secret.
    private func movedNote(account: String) -> URL {
        file(account: account).appendingPathExtension("moved")
    }

    /// Returns the secret saved under `account`, or nil when there is none. Throws
    /// `SecretMoveError.movedToKeychain` for an identity that a signed build moved away, so
    /// that this build does not offer a new one over the same conversations.
    func readSecret(account: String) throws -> Data? {
        if let secret = try savedSecret(account: account) {
            return secret
        }
        if FileManager.default.fileExists(atPath: movedNote(account: account).path) {
            throw SecretMoveError.movedToKeychain
        }
        return nil
    }

    /// The secret in the file of `account`, or nil when there is no file. A file that cannot be
    /// read is an error, never a missing secret.
    func savedSecret(account: String) throws -> Data? {
        try lock.withLock {
            do {
                return try Data(contentsOf: file(account: account))
            } catch CocoaError.fileReadNoSuchFile {
                return nil
            }
        }
    }

    /// Removes the file of a secret that is now in the Keychain. For the identity a note stays.
    func retireSecret(account: String) throws {
        try lock.withLock {
            if account == IdentityStore.defaultAccount {
                try Data().write(to: movedNote(account: account), options: .atomic)
            }
            try FileManager.default.removeItem(at: file(account: account))
        }
    }

    /// Saves `secret` under `account`, replacing any previous value, readable by the user only.
    func writeSecret(_ secret: Data, account: String) throws {
        try lock.withLock {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            let url = file(account: account)
            try secret.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    /// Removes the secret saved under `account`, if any, and the note that it was moved.
    func deleteSecret(account: String) throws {
        try lock.withLock {
            for url in [file(account: account), movedNote(account: account)]
            where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }
}
#endif

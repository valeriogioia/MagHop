// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import Foundation
import MessengerCore
@testable import MessengerUI
import RNSKit
import Testing

/// A Keychain that refuses every write, as without the entitlement, or gives back other bytes.
private final class FaultyKeychain: SecretStore, @unchecked Sendable {
    /// What is wrong with it.
    enum Fault {
        /// Reads find nothing and writes throw.
        case refusesWrites
        /// Writes succeed, but another value is read back.
        case altersSecrets
        /// Reads throw.
        case unreadable
    }

    private let base = InMemoryKeychain()
    private let fault: Fault

    /// Creates the Keychain with its fault.
    init(_ fault: Fault) {
        self.fault = fault
    }

    /// Reads, unless reading is the fault.
    func readSecret(account: String) throws -> Data? {
        if fault == .unreadable { throw KeychainError.unexpectedStatus(-25_308) }
        return try base.readSecret(account: account)
    }

    /// Writes as the fault allows.
    func writeSecret(_ secret: Data, account: String) throws {
        if fault == .refusesWrites { throw KeychainError.unexpectedStatus(-34_018) }
        try base.writeSecret(fault == .altersSecrets ? Data(secret.reversed()) : secret, account: account)
    }

    /// Deletes from the in-memory storage.
    func deleteSecret(account: String) throws {
        try base.deleteSecret(account: account)
    }
}

@Suite("Moving the identity of a locally signed Mac build to the Keychain")
struct MacSecretMoveTests {
    private static let account = IdentityStore.defaultAccount

    /// Runs `body` with a file store in a folder of its own, removed afterwards.
    private func withFiles(_ body: (DevelopmentSecretStore, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("secret-move-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(DevelopmentSecretStore(directory: directory), directory)
    }

    @Test("The first signed launch finds the same identity and moves it")
    func movesIdentity() throws {
        try withFiles { files, _ in
            let identity = try IdentityStore(secrets: files).createNew()
            let keychain = InMemoryKeychain()
            let store = IdentityStore(secrets: AdoptingSecretStore(keychain: keychain, files: files))
            #expect(try store.hasKey())
            #expect(try store.loadExisting()?.hash == identity.hash)
            #expect(try keychain.readSecret(account: Self.account) == identity.privateKey)
            #expect(try files.savedSecret(account: Self.account) == nil)
            #expect(keychain.writeCount == 1)
        }
    }

    @Test("Without any identity nothing is created or written")
    func nothingToMove() throws {
        try withFiles { files, directory in
            let keychain = InMemoryKeychain()
            let store = IdentityStore(secrets: AdoptingSecretStore(keychain: keychain, files: files))
            let found = try store.loadExisting()
            #expect(found == nil)
            #expect(keychain.writeCount == 0)
            #expect(!FileManager.default.fileExists(atPath: directory.path))
        }
    }

    @Test("A Keychain that refuses or alters the key is an error and keeps the file")
    func failureKeepsFile() throws {
        for fault in [FaultyKeychain.Fault.refusesWrites, .altersSecrets, .unreadable] {
            try withFiles { files, _ in
                let identity = try IdentityStore(secrets: files).createNew()
                let store = IdentityStore(secrets: AdoptingSecretStore(keychain: FaultyKeychain(fault), files: files))
                #expect(throws: (any Error).self) { try store.hasKey() }
                #expect(try files.savedSecret(account: Self.account) == identity.privateKey)
            }
        }
    }

    @Test("A file that cannot be read is an error, never a missing identity")
    func unreadableFile() throws {
        try withFiles { files, directory in
            _ = try IdentityStore(secrets: files).createNew()
            let name = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.path).first)
            let file = directory.appendingPathComponent(name)
            try FileManager.default.removeItem(at: file)
            // A folder in place of the file: it exists and cannot be read, for any user.
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            let store = IdentityStore(secrets: AdoptingSecretStore(keychain: InMemoryKeychain(), files: files))
            #expect(throws: (any Error).self) { try store.hasKey() }
        }
    }

    @Test("The Keychain wins over another identity in the file, which stays")
    func keychainWins() throws {
        try withFiles { files, _ in
            let other = try IdentityStore(secrets: files).createNew()
            let keychain = InMemoryKeychain()
            let current = try IdentityStore(secrets: keychain).createNew()
            let store = IdentityStore(secrets: AdoptingSecretStore(keychain: keychain, files: files))
            #expect(try store.loadExisting()?.hash == current.hash)
            #expect(try files.savedSecret(account: Self.account) == other.privateKey)
        }
    }

    @Test("An interrupted move is finished at the next read")
    func interruptedMove() throws {
        try withFiles { files, _ in
            let identity = try IdentityStore(secrets: files).createNew()
            let keychain = InMemoryKeychain()
            try keychain.writeSecret(identity.privateKey, account: Self.account)
            let store = IdentityStore(secrets: AdoptingSecretStore(keychain: keychain, files: files))
            #expect(try store.loadExisting()?.hash == identity.hash)
            #expect(try files.savedSecret(account: Self.account) == nil)
        }
    }

    @Test("A locally signed build opened afterwards offers no new identity")
    func goingBack() throws {
        try withFiles { files, _ in
            _ = try IdentityStore(secrets: files).createNew()
            _ = try IdentityStore(secrets: AdoptingSecretStore(keychain: InMemoryKeychain(), files: files)).loadExisting()
            #expect(throws: SecretMoveError.movedToKeychain) { try IdentityStore(secrets: files).hasKey() }
            #expect(throws: SecretMoveError.movedToKeychain) { try IdentityStore(secrets: files).createNew() }
        }
    }

    @Test("A deleted identity is gone from both places and never comes back")
    func deletion() throws {
        try withFiles { files, _ in
            _ = try IdentityStore(secrets: files).createNew()
            let keychain = InMemoryKeychain()
            let store = IdentityStore(secrets: AdoptingSecretStore(keychain: keychain, files: files))
            // Deleted before anything read it: the file must not be adopted by the check.
            try store.deleteKey()
            #expect(try store.hasKey() == false)
            #expect(keychain.writeCount == 0)
            // Deleted after the move: the note goes too, so both builds can start again.
            _ = try store.createNew()
            try store.deleteKey()
            #expect(try IdentityStore(secrets: files).hasKey() == false)
        }
    }

    @Test("Other secrets move too, without a note that would lock the older build")
    func otherSecrets() throws {
        try withFiles { files, _ in
            try files.writeSecret(Data([1, 2, 3]), account: "app-lock")
            let keychain = InMemoryKeychain()
            let store = AdoptingSecretStore(keychain: keychain, files: files)
            #expect(try store.readSecret(account: "app-lock") == Data([1, 2, 3]))
            #expect(try keychain.readSecret(account: "app-lock") == Data([1, 2, 3]))
            #expect(try files.readSecret(account: "app-lock") == nil)
        }
    }
}
#endif

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// A key storage whose writes fail, so that installing a replacement key fails.
final class ReadOnlyKeychain: SecretStore, @unchecked Sendable {
    private let base = InMemoryKeychain()
    /// Whether writes fail; off while the fixture saves the first key.
    var refusesWrites = false

    /// Reads from the in-memory storage.
    func readSecret(account: String) throws -> Data? {
        try base.readSecret(account: account)
    }

    /// Writes to the in-memory storage, unless writes are refused.
    func writeSecret(_ secret: Data, account: String) throws {
        if refusesWrites {
            throw KeychainError.unexpectedStatus(-25_300)
        }
        try base.writeSecret(secret, account: account)
    }

    /// Deletes from the in-memory storage.
    func deleteSecret(account: String) throws {
        try base.deleteSecret(account: account)
    }
}

/// A fixed key file, as `RNS.Identity.to_file` writes it: a public test key, never a user's.
private enum ImportFixture {
    static let key = Data((1...64).map { UInt8($0) })

    static var identity: Identity {
        get throws { try Identity(privateKey: key) }
    }
}

@MainActor
@Suite("Identity import flow")
struct IdentityImportFlowTests {
    @Test("A key file shows its address and identity hash, then installs into an empty store")
    func importsAtFirstLaunch() throws {
        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)
        let flow = IdentityImport(keyStore: store)
        #expect(!flow.replacesIdentity)

        #expect(flow.openFile(ImportFixture.key, named: "identity"))

        let expected = try ImportFixture.identity
        #expect(flow.step == .review)
        #expect(flow.canInstall)
        #expect(flow.summary?.source == .file)
        #expect(flow.summary?.addressGroups.count == 2)
        #expect(flow.summary?.address == expected.destinationHash(for: .lxmfDelivery).hex)
        #expect(flow.summary?.identityHash == expected.hash.hex)
        #expect(flow.summary?.fileName == "identity")
        #expect(flow.summary?.encoding == .binary)
        #expect(keychain.writeCount == 0)

        let installed = flow.install()

        #expect(installed == expected)
        #expect(flow.step == .installed)
        #expect(flow.summary == nil)
        #expect(!flow.holdsKeyMaterial)
        #expect(try store.loadExisting() == expected)
        #expect(try keychain.readSecret(account: IdentityStore.defaultAccount) == ImportFixture.key)
    }

    @Test("Encoded text files are accepted like the binary key")
    func importsText() throws {
        let flow = IdentityImport(keyStore: IdentityStore(secrets: InMemoryKeychain()))
        let text = ImportFixture.key.base64EncodedString() + "\n"
        #expect(flow.openFile(Data(text.utf8), named: "identity.txt"))
        #expect(flow.summary?.encoding == .base64)
        #expect(flow.summary?.address == (try ImportFixture.identity).destinationHash(for: .lxmfDelivery).hex)
    }

    @Test("Files that are not keys are invalid files; unusable keys are unreadable; nothing is written")
    func refusesBadFiles() {
        let keychain = InMemoryKeychain()
        let flow = IdentityImport(keyStore: IdentityStore(secrets: keychain))

        #expect(!flow.openFile(Data("Groceries: rice, lentils".utf8), named: "Notes.txt"))
        #expect(flow.step == .problem(.invalidFile))
        #expect(flow.problemText?.title == "Invalid key file")
        #expect(flow.install() == nil)

        #expect(!flow.openFile(Data(), named: "empty"))
        #expect(flow.step == .problem(.invalidFile))
        #expect(!flow.openFile(Data([1, 2, 3]), named: "short"))
        #expect(flow.step == .problem(.invalidFile))

        #expect(!flow.openFile(Data(count: 64), named: "zero.key"))
        #expect(flow.step == .problem(.unreadableKey))
        #expect(flow.problemText?.title == "Couldn’t read key")
        #expect(flow.problemText?.actionTitle == "Choose another file")
        #expect(keychain.writeCount == 0)
        #expect(!flow.holdsKeyMaterial)
    }

    @Test("An encrypted MagHop backup is recognised and points to Restore from backup")
    func recognisesEncryptedBackup() {
        // The backup header is enough: the key would need its password, which import never asks.
        let backup = IdentityBackupFormat.magic + Data(repeating: 0x5A, count: 140)
        let flow = IdentityImport(keyStore: IdentityStore(secrets: InMemoryKeychain()))
        #expect(!flow.openFile(backup, named: "MagHop identity.reticulumbackup"))
        #expect(flow.step == .problem(.encryptedBackup))
        #expect(flow.problemText?.title == "Encrypted backup")
        #expect(flow.problemText?.actionTitle == "Restore from backup")
        #expect(flow.summary == nil)

        // In Settings Restore is not offered: choose another file instead.
        let replacing = IdentityImport(replacing: Data(repeating: 7, count: 16))
        #expect(!replacing.openFile(IdentityBackupFormat.magic + Data(count: 120), named: "backup"))
        #expect(replacing.step == .problem(.encryptedBackup))
        #expect(replacing.problemText?.actionTitle == "Choose another file")
    }

    @Test("A valid file after a refused one opens the review")
    func recovers() {
        let flow = IdentityImport(keyStore: IdentityStore(secrets: InMemoryKeychain()))
        #expect(!flow.openFile(Data([1, 2, 3]), named: "short"))
        #expect(flow.problemText != nil)
        #expect(flow.openFile(ImportFixture.key, named: "identity"))
        #expect(flow.step == .review)
        #expect(flow.problemText == nil)
    }

    @Test("Pasted hex and standard Base64 open the review without a file name")
    func pastes() throws {
        let expected = try ImportFixture.identity.destinationHash(for: .lxmfDelivery).hex
        for text in [ImportFixture.key.hex, ImportFixture.key.hex.uppercased(), ImportFixture.key.base64EncodedString(),
                     String(ImportFixture.key.base64EncodedString().dropLast(2)), "  \(ImportFixture.key.hex.prefix(64))\n\(ImportFixture.key.hex.dropFirst(64)) "] {
            let flow = IdentityImport(keyStore: IdentityStore(secrets: InMemoryKeychain()))
            flow.startPaste()
            #expect(!flow.hasPastedKey)
            flow.paste(text)
            #expect(flow.hasPastedKey)
            #expect(flow.reviewPastedKey())
            #expect(flow.step == .review)
            #expect(flow.summary?.address == expected)
            #expect(flow.summary?.fileName == nil)
            #expect(flow.summary?.source == .paste)
            #expect(!flow.hasPastedKey)
        }
    }

    @Test("Pasted text that is not a key is unreadable, with Paste again, and is dropped")
    func refusesBadPastes() throws {
        let address = try ImportFixture.identity.destinationHash(for: .lxmfDelivery).hex
        let urlSafe = ImportFixture.key.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        let base32 = String(repeating: "A", count: 103)
        for text in ["hello", address, urlSafe, base32, String(repeating: "0", count: 128), String(repeating: "f", count: 5000)] {
            let flow = IdentityImport(keyStore: IdentityStore(secrets: InMemoryKeychain()))
            flow.startPaste()
            flow.paste(text)
            #expect(!flow.reviewPastedKey())
            #expect(flow.step == .problem(.unreadableKey))
            #expect(flow.problemText?.actionTitle == "Paste again")
            #expect(!flow.holdsKeyMaterial)
        }
    }

    @Test("Clearing, discarding and locking drop all key material")
    func discardsKeyMaterial() {
        let flow = IdentityImport(keyStore: IdentityStore(secrets: InMemoryKeychain()))
        flow.startPaste()
        flow.paste(ImportFixture.key.hex)
        flow.clearPaste()
        #expect(!flow.hasPastedKey)
        #expect(!flow.holdsKeyMaterial)

        flow.paste(ImportFixture.key.hex)
        flow.discard()
        #expect(flow.step == .chooseSource)
        #expect(!flow.holdsKeyMaterial)
        flow.paste(ImportFixture.key.hex)
        #expect(!flow.hasPastedKey, "Paste is ignored outside the paste step")

        #expect(flow.openFile(ImportFixture.key, named: "identity"))
        #expect(flow.holdsKeyMaterial)
        flow.discard()
        #expect(flow.step == .chooseSource)
        #expect(flow.summary == nil)
        #expect(flow.source == nil)
        #expect(!flow.holdsKeyMaterial)
        #expect(!flow.canInstall)
        #expect(flow.install() == nil)
    }

    @Test("The same identity already saved at first launch is a duplicate")
    func duplicateAtFirstLaunch() throws {
        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)
        try store.install(try ImportFixture.identity)
        let flow = IdentityImport(keyStore: store)
        #expect(!flow.openFile(ImportFixture.key, named: "identity"))
        #expect(flow.step == .problem(.duplicate))
        #expect(flow.problemText?.title == "Identity already in use")
    }

    @Test("At first launch an identity already saved is never replaced")
    func neverReplacesAtFirstLaunch() throws {
        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)
        let existing = try store.createNew()
        let flow = IdentityImport(keyStore: store)
        #expect(flow.openFile(ImportFixture.key, named: "identity"))

        #expect(flow.install() == nil)

        #expect(flow.step == .problem(.importFailed))
        #expect(!flow.holdsKeyMaterial)
        #expect(try store.loadExisting() == existing)
    }

    @Test("Going back to the source step forgets the imported key")
    func goingBackForgets() {
        let flow = IdentityImport(keyStore: IdentityStore(secrets: InMemoryKeychain()))
        #expect(flow.openFile(ImportFixture.key, named: "identity"))
        flow.discard()
        #expect(flow.step == .chooseSource)
        #expect(flow.summary == nil)
        #expect(!flow.canInstall)
        #expect(flow.install() == nil)
    }

    @Test("Replacing refuses the identity already in use")
    func refusesSameIdentity() throws {
        let current = try ImportFixture.identity.destinationHash(for: .lxmfDelivery)
        let flow = IdentityImport(replacing: current)
        #expect(flow.replacesIdentity)
        #expect(!flow.openFile(ImportFixture.key, named: "identity"))
        #expect(flow.step == .problem(.duplicate))
        #expect(flow.problemText?.actionTitle == "Back to Settings")
        #expect(flow.problemText?.offersCancel == false)
        #expect(!flow.holdsKeyMaterial)
    }

    @Test("The summary shortens hashes and groups the address in two groups of 16")
    func shortened() {
        #expect(ImportedIdentitySummary.shortened("3e02b5a1000000000000000046d0be89") == "3e02b5a1…46d0be89")
        #expect(ImportedIdentitySummary.shortened("abc") == "abc")
        #expect(ImportedIdentitySummary.groups(of: "d47e980b75a1c63492e046bf86f319bc") == ["d47e980b75a1c634", "92e046bf86f319bc"])
    }

    @Test("The replacement alert names both suffixes")
    func replaceAlert() {
        #expect(IdentityImportText.replaceAlert(currentSuffix: "83ecabeb", newSuffix: "86f319bc")
            == "Replace …83ecabeb with …86f319bc and erase the current chats, contacts and pending messages? This can’t be undone.")
    }
}

@MainActor
@Suite("Identity replacement")
struct IdentityReplacementTests {
    @Test("Replacement installs the new key, removes the old data, and does not wait for setup")
    func replaces() throws {
        let fixture = try IdentityFixture()
        let replacement = try ImportFixture.identity
        let settings = fixture.store.settings

        try fixture.removal().replace(with: replacement, keeping: settings)

        let saved = try IdentityStore(secrets: fixture.secrets, account: IdentityFixture.account).loadExisting()
        #expect(saved == replacement)
        #expect(!IdentityRemoval.isAwaitingSetup(directory: fixture.directory))
        #expect(try fixture.tombstones().isEmpty)
        #expect(try fixture.snapshot().keys.sorted() == ["/inbox.json", "/settings.json"])
        let reopened = try MessengerStore(directory: fixture.directory)
        #expect(reopened.peers.isEmpty)
        #expect(reopened.messages(with: Fixture.destination(1)).isEmpty)
        #expect(reopened.settings.displayName == "")
        #expect(reopened.settings.servers == settings.servers)
    }

    @Test("A replacement key that cannot be saved leaves the old identity complete")
    func failedReplacementKeepsIdentity() throws {
        let keychain = ReadOnlyKeychain()
        let fixture = try IdentityFixture(secrets: keychain)
        let before = try fixture.snapshot()
        keychain.refusesWrites = true

        #expect {
            try fixture.removal().replace(with: try ImportFixture.identity, keeping: fixture.store.settings)
        } throws: { error in
            guard case .keyNotReplaced = error as? IdentityRemovalError else { return false }
            return true
        }

        #expect(try fixture.snapshot() == before)
        #expect(try fixture.tombstones().isEmpty)
        let saved = try IdentityStore(secrets: keychain, account: IdentityFixture.account).loadExisting()
        #expect(saved == fixture.identity)
    }

    @Test("The model replaces through the deletion path and reports .replaced")
    func modelReplaces() async throws {
        let harness = try await IdentityDeletionModelTests.Harness()
        let flow = IdentityImport(replacing: harness.model.ownDestination)
        #expect(flow.openFile(ImportFixture.key, named: "identity"))

        let replaced = await flow.replaceIdentity(of: harness.model)

        #expect(replaced)
        #expect(flow.step == .installed)
        #expect(harness.model.identityDeletion == .replaced)
        #expect(!harness.model.identityDeletion.isIdentityActive)
        #expect(harness.engine.calls.last == .stop)
        #expect(harness.model.peers.isEmpty)
        let saved = try IdentityStore(secrets: harness.fixture.secrets, account: IdentityFixture.account).loadExisting()
        #expect(saved == (try ImportFixture.identity))

        // Late events are ignored and a second request does nothing.
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(3), name: "Late", heardAt: Date())))
        #expect(harness.model.peers.isEmpty)
        #expect(await harness.model.replaceIdentity(with: Identity()) == false)
        #expect(await harness.model.deleteIdentity() == false)
    }

    @Test("A failed replacement keeps the identity, restarts the engine, and explains it")
    func modelReplacementFails() async throws {
        let keychain = ReadOnlyKeychain()
        let harness = try await IdentityDeletionModelTests.Harness(secrets: keychain)
        let peers = harness.model.peers
        keychain.refusesWrites = true
        let flow = IdentityImport(replacing: harness.model.ownDestination)
        #expect(flow.openFile(ImportFixture.key, named: "identity"))

        let replaced = await flow.replaceIdentity(of: harness.model)

        #expect(!replaced)
        #expect(flow.step == .problem(.importFailed))
        #expect(flow.problemText?.message == "Your current identity hasn’t changed.")
        #expect(!flow.holdsKeyMaterial)
        #expect(harness.model.identityDeletion == .idle)
        #expect(harness.model.isEngineRunning)
        #expect(harness.startCount == 2)
        #expect(harness.model.peers == peers)
        let saved = try IdentityStore(secrets: keychain, account: IdentityFixture.account).loadExisting()
        #expect(saved == harness.fixture.identity)
    }

    @Test("Without a removal the model does not replace")
    func modelWithoutRemoval() async throws {
        let harness = try await IdentityDeletionModelTests.Harness(enable: false)
        #expect(await harness.model.replaceIdentity(with: try ImportFixture.identity) == false)
        #expect(harness.model.identityDeletion == .idle)
    }
}

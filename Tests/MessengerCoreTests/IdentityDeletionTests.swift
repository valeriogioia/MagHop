// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// A key storage whose deletion fails, or silently keeps the key.
final class StubbornKeychain: SecretStore, @unchecked Sendable {
    /// What deletion does.
    enum Failure {
        /// Deletion throws.
        case throwsError
        /// Deletion reports success but the key stays.
        case keepsKey
    }

    private let base = InMemoryKeychain()
    private let failure: Failure

    /// Creates the storage with its failure.
    init(_ failure: Failure) {
        self.failure = failure
    }

    /// Reads from the in-memory storage.
    func readSecret(account: String) throws -> Data? {
        try base.readSecret(account: account)
    }

    /// Writes to the in-memory storage.
    func writeSecret(_ secret: Data, account: String) throws {
        try base.writeSecret(secret, account: account)
    }

    /// Fails as configured.
    func deleteSecret(account: String) throws {
        switch failure {
        case .throwsError: throw KeychainError.unexpectedStatus(-25_291)
        case .keepsKey: return
        }
    }
}

/// An identity with its key in a secret store and a populated data directory.
@MainActor
struct IdentityFixture {
    static let account = "test.identity"

    let root: TemporaryDirectory
    let directory: URL
    let secrets: any SecretStore
    let identity: Identity
    let store: MessengerStore

    /// Creates the key, settings, a peer, a conversation, a contacts file and a stamp cache.
    init(secrets: any SecretStore = InMemoryKeychain()) throws {
        root = try TemporaryDirectory()
        directory = root.url.appendingPathComponent("Messenger", isDirectory: true)
        self.secrets = secrets
        identity = try IdentityStore(secrets: secrets, account: Self.account).loadOrCreate()
        store = try MessengerStore(directory: directory)
        let settings = AppSettings(
            endpoint: NodeEndpoint(host: "relay.example", port: 4965),
            nodeName: "Example",
            displayName: "Maya Chen",
            connectionEnabled: false,
            localNetworkRationaleShown: true
        )
        store.updateSettings(settings)
        store.recordAnnouncement(Fixture.announce(Fixture.destination(1), name: "Alice", heardAt: Date()))
        _ = store.addInbound(Fixture.inbound(Fixture.hash(1), from: Fixture.destination(1)))
        _ = store.addOutbound(id: UUID(), to: Fixture.destination(1), text: "Pending", at: Date())
        try store.flush()
        try Data("[]".utf8).write(to: directory.appendingPathComponent("contacts-\(identity.hash.hex).json"))
        try Data([1, 2, 3]).write(to: directory.appendingPathComponent("announce-stamp-\(identity.hash.hex).bin"))
    }

    /// The removal of this identity, with `extraFiles` outside the directory.
    func removal(extraFiles: [URL] = []) -> IdentityRemoval {
        IdentityRemoval(
            identity: IdentityStore(secrets: secrets, account: Self.account),
            directory: directory,
            extraFiles: extraFiles
        )
    }

    /// Every file under the directory, by relative path, with its contents.
    func snapshot() throws -> [String: Data] {
        var files: [String: Data] = [:]
        for path in FileManager.default.subpaths(atPath: directory.path) ?? [] {
            var isDirectory: ObjCBool = false
            let url = directory.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                continue
            }
            files["/" + path] = try Data(contentsOf: url)
        }
        return files
    }

    /// The names in the parent directory that are tombstones of a removal.
    func tombstones() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.url.path).filter { $0.contains(".removing-") }
    }
}

@MainActor
@Suite("Identity removal")
struct IdentityRemovalTests {
    @Test("Removal deletes the key and every identity file, keeping servers and the LAN flag")
    func removesKeyAndData() throws {
        let fixture = try IdentityFixture()
        let extra = fixture.root.url.appendingPathComponent("legacy-contacts.json")
        try Data("[]".utf8).write(to: extra)
        let settings = fixture.store.settings

        try fixture.removal(extraFiles: [extra]).remove(keeping: settings)

        #expect(try fixture.secrets.readSecret(account: IdentityFixture.account) == nil)
        #expect(!FileManager.default.fileExists(atPath: extra.path))
        #expect(try fixture.tombstones().isEmpty)
        #expect(IdentityRemoval.isAwaitingSetup(directory: fixture.directory))
        let remaining = try fixture.snapshot().keys.sorted()
        // `inbox.json` only says that the next identity's announce history starts empty.
        #expect(remaining == ["/identity-removed", "/inbox.json", "/settings.json"])
        let meta = try String(contentsOf: fixture.directory.appendingPathComponent("inbox.json"), encoding: .utf8)
        #expect(meta == #"{"announceHistoryComplete":true}"#)

        let reopened = try MessengerStore(directory: fixture.directory)
        #expect(reopened.peers.isEmpty)
        #expect(reopened.relays.isEmpty)
        #expect(reopened.messages(with: Fixture.destination(1)).isEmpty)
        #expect(reopened.settings.displayName == "")
        #expect(reopened.settings.connectionEnabled)
        #expect(reopened.settings.localNetworkRationaleShown)
        #expect(reopened.settings.servers == settings.servers)
        #expect(reopened.settings.endpoint == NodeEndpoint(host: "relay.example", port: 4965))
    }

    @Test("A new identity after removal gets a different address and none of the old data")
    func newIdentityIsIsolated() throws {
        let fixture = try IdentityFixture()
        try fixture.removal().remove(keeping: fixture.store.settings)
        IdentityRemoval.finishSetup(directory: fixture.directory)

        let next = try IdentityStore(secrets: fixture.secrets, account: IdentityFixture.account).loadOrCreate()
        #expect(next.hash != fixture.identity.hash)
        #expect(!IdentityRemoval.isAwaitingSetup(directory: fixture.directory))
        let store = try MessengerStore(directory: fixture.directory)
        #expect(store.peers.isEmpty)
        #expect(store.resumeOutbound(now: Date()).isEmpty)
    }

    @Test("A failed key removal puts the data back and keeps the identity usable")
    func keyFailureRestoresData() throws {
        let fixture = try IdentityFixture(secrets: StubbornKeychain(.throwsError))
        let before = try fixture.snapshot()

        #expect {
            try fixture.removal().remove(keeping: fixture.store.settings)
        } throws: { error in
            guard case .keyNotRemoved = error as? IdentityRemovalError else { return false }
            return true
        }

        #expect(try fixture.snapshot() == before)
        #expect(try fixture.tombstones().isEmpty)
        #expect(!IdentityRemoval.isAwaitingSetup(directory: fixture.directory))
        let reloaded = try IdentityStore(secrets: fixture.secrets, account: IdentityFixture.account).loadOrCreate()
        #expect(reloaded.hash == fixture.identity.hash)
    }

    @Test("A key that survives deletion counts as a failure")
    func keyStillPresentFails() throws {
        let fixture = try IdentityFixture(secrets: StubbornKeychain(.keepsKey))
        let before = try fixture.snapshot()
        #expect(throws: IdentityRemovalError.keyNotRemoved(String(describing: IdentityStoreError.keyStillPresent))) {
            try fixture.removal().remove(keeping: fixture.store.settings)
        }
        #expect(try fixture.snapshot() == before)
    }

    @Test("When the data cannot be moved, nothing is removed")
    func dataNotMovedChangesNothing() throws {
        let fixture = try IdentityFixture()
        let before = try fixture.snapshot()
        let parent = fixture.root.url.path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent) }

        #expect {
            try fixture.removal().remove(keeping: fixture.store.settings)
        } throws: { error in
            guard case .dataNotMoved = error as? IdentityRemovalError else { return false }
            return true
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent)
        #expect(try fixture.snapshot() == before)
        #expect(try fixture.secrets.readSecret(account: IdentityFixture.account) != nil)
    }

    @Test("Leftover tombstones of earlier removals are deleted")
    func leftoversAreDeleted() throws {
        let fixture = try IdentityFixture()
        let tombstone = fixture.root.url.appendingPathComponent(".Messenger.removing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tombstone, withIntermediateDirectories: true)
        try Data([1]).write(to: tombstone.appendingPathComponent("peers.json"))
        let unrelated = fixture.root.url.appendingPathComponent(".Other.removing-1", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)

        IdentityRemoval.removeLeftovers(of: fixture.directory)

        #expect(!FileManager.default.fileExists(atPath: tombstone.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(FileManager.default.fileExists(atPath: fixture.directory.path))
    }

    @Test("Deleting a missing key succeeds; a key that stays is reported")
    func identityStoreDeleteKey() throws {
        let secrets = InMemoryKeychain()
        let store = IdentityStore(secrets: secrets, account: "a")
        try store.deleteKey()
        _ = try store.loadOrCreate()
        #expect(try store.hasKey())
        try store.deleteKey()
        #expect(try !store.hasKey())

        let stubborn = IdentityStore(secrets: StubbornKeychain(.keepsKey), account: "a")
        _ = try stubborn.loadOrCreate()
        #expect(throws: IdentityStoreError.keyStillPresent) {
            try stubborn.deleteKey()
        }
    }
}

@MainActor
@Suite("Identity deletion in the app model")
struct IdentityDeletionModelTests {
    /// A launched model over the fixture's store and a recording engine.
    struct Harness {
        let fixture: IdentityFixture
        let engine: MockMessengerEngine
        let model: MessengerModel

        /// Creates and launches the model, with connection on so the engine starts.
        @MainActor
        init(secrets: any SecretStore = InMemoryKeychain(), enable: Bool = true) async throws {
            fixture = try IdentityFixture(secrets: secrets)
            var settings = fixture.store.settings
            settings.connectionEnabled = true
            fixture.store.updateSettings(settings)
            try fixture.store.flush()
            engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 100)
            model = MessengerModel(engine: engine, store: fixture.store)
            if enable {
                model.enableIdentityDeletion(fixture.removal())
            }
            await model.launch()
        }

        /// How many times the engine was started.
        var startCount: Int {
            engine.calls.filter {
                if case .start = $0 { return true }
                return false
            }.count
        }
    }

    @Test("Deletion stops the engine, removes everything, and ignores later events")
    func deletionSucceeds() async throws {
        let harness = try await Harness()
        #expect(harness.model.canDeleteIdentity)
        #expect(harness.model.isEngineRunning)

        let deleted = await harness.model.deleteIdentity()

        #expect(deleted)
        #expect(harness.model.identityDeletion == .deleted)
        #expect(harness.engine.calls.last == .stop)
        #expect(!harness.model.isEngineRunning)
        #expect(harness.model.peers.isEmpty)
        #expect(harness.model.settings.displayName == "")
        #expect(harness.model.needsSetup)
        #expect(try harness.fixture.secrets.readSecret(account: IdentityFixture.account) == nil)

        // A late event of the stopped engine writes nothing for the deleted identity.
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(9), from: Fixture.destination(2))))
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(3), name: "Late", heardAt: Date())))
        harness.model.saveNow()
        #expect(harness.model.peers.isEmpty)
        #expect(try harness.fixture.snapshot().keys.sorted() == ["/identity-removed", "/inbox.json", "/settings.json"])

        // Nothing restarts it.
        await harness.model.connect()
        await harness.model.sceneDidBecomeActive()
        #expect(harness.startCount == 1)
        #expect(await harness.model.deleteIdentity() == false)
    }

    @Test("A failed deletion keeps the identity and its data, and restarts the engine")
    func deletionFails() async throws {
        let harness = try await Harness(secrets: StubbornKeychain(.throwsError))
        let before = try harness.fixture.snapshot()
        let peers = harness.model.peers

        let deleted = await harness.model.deleteIdentity()

        #expect(!deleted)
        #expect(harness.model.identityDeletion == .failed)
        #expect(harness.startCount == 2)
        #expect(harness.model.isEngineRunning)
        #expect(harness.model.peers == peers)
        #expect(try harness.fixture.snapshot() == before)
        #expect(try harness.fixture.secrets.readSecret(account: IdentityFixture.account) != nil)

        // Events are applied again, and Back to Settings returns to the idle state.
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(4), name: "Bob", heardAt: Date())))
        #expect(harness.model.peers.count == peers.count + 1)
        harness.model.dismissDeletionFailure()
        #expect(harness.model.identityDeletion == .idle)
    }

    @Test("A deletion after a failure needs a new request and can succeed")
    func retryAfterFailure() async throws {
        let harness = try await Harness(secrets: StubbornKeychain(.throwsError))
        #expect(await harness.model.deleteIdentity() == false)
        harness.model.dismissDeletionFailure()

        // The user fixed the cause (here: a working key storage) and confirms again.
        let secrets = InMemoryKeychain()
        try secrets.writeSecret(harness.fixture.identity.privateKey, account: IdentityFixture.account)
        harness.model.enableIdentityDeletion(IdentityRemoval(
            identity: IdentityStore(secrets: secrets, account: IdentityFixture.account),
            directory: harness.fixture.directory
        ))
        #expect(await harness.model.deleteIdentity())
        #expect(harness.model.identityDeletion == .deleted)
        #expect(try secrets.readSecret(account: IdentityFixture.account) == nil)
    }

    @Test("Without a removal, or while one runs, deletion does nothing")
    func deletionIgnored() async throws {
        let disabled = try await Harness(enable: false)
        #expect(!disabled.model.canDeleteIdentity)
        #expect(await disabled.model.deleteIdentity() == false)
        #expect(disabled.model.identityDeletion == .idle)
        #expect(disabled.model.isEngineRunning)

        let harness = try await Harness()
        let model = harness.model
        async let first = model.deleteIdentity()
        async let second = model.deleteIdentity()
        let results = await [first, second]
        #expect(results.filter { $0 }.count == 1)
        #expect(harness.model.identityDeletion == .deleted)
        #expect(harness.engine.calls.filter { $0 == .stop }.count == 1)
    }
}

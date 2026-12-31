// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// A key storage that refuses to write.
private final class UnwritableKeychain: SecretStore {
    /// Holds nothing.
    func readSecret(account: String) throws -> Data? { nil }
    /// Fails.
    func writeSecret(_ secret: Data, account: String) throws { throw KeychainError.unexpectedStatus(-25_291) }
    /// Does nothing.
    func deleteSecret(account: String) throws {}
}

/// The status a new identity starts with (`StartingStatus`).
@MainActor
@Suite("The status of a new identity")
struct StartingStatusTests {
    /// One installation: a key storage and a data directory, opened again for each launch.
    struct Installation {
        let root: TemporaryDirectory
        let directory: URL
        let keys = IdentityStore(secrets: InMemoryKeychain())

        /// An installation without any data.
        init() throws {
            root = try TemporaryDirectory()
            directory = root.url.appendingPathComponent("Messenger", isDirectory: true)
        }

        var status: StartingStatus { StartingStatus(directory: directory) }
        var hasNote: Bool {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent(StartingStatus.noteName).path)
        }

        /// The store as a launch opens it (`MessengerBootstrap.buildModel`).
        @MainActor
        func launch(at time: Date = PersonalStatusModelTests.start) throws -> MessengerStore {
            let identity = try #require(try keys.loadExisting())
            let store = try MessengerStore(directory: directory)
            status.apply(to: store, destination: identity.destinationHash(for: .lxmfDelivery), now: time)
            return store
        }

        /// The model of a launch.
        @MainActor
        func model() throws -> MessengerModel {
            MessengerModel(engine: StatusRecordingEngine(), store: try launch())
        }
    }

    @Test("The text is short, plain and kept as it is")
    func text() {
        #expect(StartingStatus.text == "Hello! I\u{2019}m using MagHop" && StartingStatus.text.utf8.count == 25)
        #expect(LXMFPersonalStatus.prepareOwn(StartingStatus.text) == StartingStatus.text)
        // Those without a saved status keep the audience they always had.
        #expect(StartingStatus.audience == .everyone && OwnPersonalStatus().audience == .contacts)
        #expect(StartingStatus.setupNote
            == "Your name and status “Hello! I’m using MagHop” are public on the network. Change both in Settings.")
        #expect(StartingStatus.nameNote == "Your name is public on the network. Change it in Settings.")
    }

    /// "Choose your name" shows the note while there is no identity; Continue is what creates it.
    @Test("Before Continue there is neither an identity nor a status; after it the first announce has the status")
    func nothingBeforeContinue() async throws {
        let installation = try Installation()
        #expect(try !installation.keys.hasKey())
        #expect(!installation.hasNote && !FileManager.default.fileExists(atPath: installation.directory.path))
        // An app that ends on the page and opens again finds it as it was.
        #expect(try installation.keys.loadExisting() == nil)

        _ = try installation.keys.createNew(startingStatus: installation.status)
        let engine = StatusRecordingEngine()
        let model = MessengerModel(engine: engine, store: try installation.launch())
        await model.launch()
        #expect(engine.calls.isEmpty, "without a name and a server nothing starts")
        // Back at the name step, also after a relaunch, the page still names the status.
        #expect(model.ownStatus.setupNote == StartingStatus.setupNote)

        let store = try installation.launch()
        var settings = store.settings
        settings.displayName = "Maya"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let connected = StatusRecordingEngine()
        let next = MessengerModel(engine: connected, store: store)
        await next.launch()
        let told = try #require(connected.calls.firstIndex(of: .announced(.text(StartingStatus.text))))
        #expect(told < (try #require(connected.calls.firstIndex(of: .start))))
        // With another status, or a private one, only the name is news there.
        model.saveOwnStatus(text: StartingStatus.text, audience: .contacts)
        #expect(model.ownStatus.setupNote == StartingStatus.nameNote)
    }

    @Test("A new identity has it from the first launch, as a saved status that the editor opens")
    func newIdentity() throws {
        let installation = try Installation()
        _ = try installation.keys.createNew(startingStatus: installation.status)
        #expect(installation.hasNote)
        #expect(!DeviceBackupLocations.holdsEarlierData(installation.directory), "still a new installation")
        let model = try installation.model()
        let expected = OwnPersonalStatus(
            text: StartingStatus.text, audience: StartingStatus.audience, updatedAt: PersonalStatusModelTests.start
        )
        #expect(model.ownStatus == expected && !installation.hasNote)
        #expect(model.makeStatusDraft().text == StartingStatus.text && !model.makeStatusDraft().hasChanges)
        #expect(try installation.launch(at: .distantFuture).statusLedger.own == expected, "set once")
    }

    @Test("What the user cleared or changed stays", arguments: ["", "Hiking"])
    func keepsTheChoice(text: String) throws {
        let installation = try Installation()
        _ = try installation.keys.createNew(startingStatus: installation.status)
        let model = try installation.model()
        #expect(model.saveOwnStatus(text: text, audience: .nobody))
        // Even if the note could not be removed.
        try installation.status.expect(for: try #require(try installation.keys.loadExisting()))
        for _ in 0 ..< 2 {
            let own = try installation.model().ownStatus
            #expect(own.text == text && own.audience == .nobody && !installation.hasNote)
        }
    }

    @Test("An app that ends during the setup neither loses it nor sets it twice")
    func interruptions() throws {
        // Ended before the key was saved: the next choice decides.
        let restored = try Installation()
        try restored.status.expect(for: Identity())
        try restored.keys.install(Identity())
        #expect(try restored.model().ownStatus == OwnPersonalStatus() && !restored.hasNote)

        // Ended after the status was written, before the note was removed.
        let twice = try Installation()
        let identity = try twice.keys.createNew(startingStatus: twice.status)
        let first = try twice.launch()
        try twice.status.expect(for: identity)
        let second = try twice.launch(at: .distantFuture).statusLedger
        #expect(second.own == first.statusLedger.own && second.ownVersion == first.statusLedger.ownVersion && !twice.hasNote)

        // A key that cannot be saved, or an identity that exists, leaves no note.
        let failing = try Installation()
        #expect(throws: KeychainError.self) {
            try IdentityStore(secrets: UnwritableKeychain()).createNew(startingStatus: failing.status)
        }
        #expect(!failing.hasNote)
        #expect(throws: IdentityStoreError.identityExists) { try twice.keys.createNew(startingStatus: twice.status) }
        #expect(!twice.hasNote)
    }

    @Test("Imported, restored and earlier identities start without one")
    func others() async throws {
        let imported = try Installation()
        let key = IdentityImport(keyStore: imported.keys)
        key.openFile(Identity().privateKey, named: "identity")
        #expect(key.install() != nil)
        let model = try imported.model()
        #expect(model.ownStatus == OwnPersonalStatus() && model.ownStatus.setupNote == StartingStatus.nameNote)
        // The first draft is for contacts, and saving it as it is shares nothing.
        #expect(model.makeStatusDraft().audience == .contacts && model.makeStatusDraft().text.isEmpty)
        #expect(model.saveStatusDraft(model.makeStatusDraft()) && model.ownStatus.updatedAt == nil)

        let restored = try Installation()
        let restore = IdentityRestore(keyStore: restored.keys)
        #expect(restore.openFile(try BackupFixture.fastBackup(of: Identity()), named: "b.reticulumbackup"))
        restore.password = BackupFixture.password
        #expect(await restore.unlock())
        #expect(restore.install() != nil)
        let restoredModel = try restored.model()
        #expect(restoredModel.ownStatus == OwnPersonalStatus() && restoredModel.ownStatus.setupNote == StartingStatus.nameNote)
        #expect(restoredModel.makeStatusDraft().audience == .contacts)
    }

    /// The files of an identity of 1.1.0: settings, and the bookkeeping of statuses once a contact
    /// was seen to read them, or none before that.
    @Test("An update from 1.1.0 shares nothing", arguments: [true, false])
    func update(hasLedger: Bool) async throws {
        let installation = try Installation()
        try installation.keys.install(Identity())
        try FileManager.default.createDirectory(at: installation.directory, withIntermediateDirectories: true)
        let contact = PersonalStatusModelTests.contact
        let settings = #"{"connectionEnabled":true,"displayName":"Maya","localNetworkRationaleShown":false,"#
            + #""endpoint":{"host":"192.0.2.10","port":4242},"nodeName":""}"#
        try Data(settings.utf8).write(to: installation.directory.appendingPathComponent("settings.json"))
        if hasLedger {
            let ledger = #"{"introducedAt":1790000000000,"own":{"audience":"contacts","text":""},"ownVersion":0,"pending":[],"#
                + #""publicStatuses":[],"received":[],"requests":[],"revisionCounter":0,"sentTimes":[],"shared":[],"#
                + #""support":[{"destination":"\#(contact.base64EncodedString())","since":1790000000000}]}"#
            try Data(ledger.utf8).write(to: installation.directory.appendingPathComponent("statuses.json"))
        }
        let store = try installation.launch()
        #expect(store.settings.displayName == "Maya" && store.statusLedger.support.isEmpty == !hasLedger)
        let engine = StatusRecordingEngine()
        let model = MessengerModel(engine: engine, store: store)
        ContactsModel.shared(for: model).save(contact)
        await model.launch()
        await model.flushStatuses()
        #expect(model.ownStatus == OwnPersonalStatus() && engine.texts(to: contact).isEmpty)
        #expect(try installation.model().ownStatus == OwnPersonalStatus())
    }

    @Test("Delete identity: a new one starts with it, an imported one without")
    func afterDeletion() throws {
        for isNew in [true, false] {
            let installation = try Installation()
            _ = try installation.keys.createNew(startingStatus: installation.status)
            let model = try installation.model()
            model.saveOwnStatus(text: "Hiking", audience: .chats)
            let removal = IdentityRemoval(identity: installation.keys, directory: installation.directory)
            if isNew {
                try removal.remove(keeping: model.settings)
                IdentityRemoval.finishSetup(directory: installation.directory)
                _ = try installation.keys.createNew(startingStatus: installation.status)
            } else {
                try removal.replace(with: Identity(), keeping: model.settings)
            }
            let own = try installation.model().ownStatus
            #expect(own.text == (isNew ? StartingStatus.text : "") && own.audience == (isNew ? .everyone : .contacts))
        }
    }

    @Test("Contacts with MagHop get it once, after the chat message; nobody else gets anything")
    func sharing() async throws {
        let directory = try TemporaryDirectory()
        let engine = StatusRecordingEngine()
        let store = try MessengerStore(directory: directory.url)
        try engine.ownDestination.write(to: directory.url.appendingPathComponent(StartingStatus.noteName))
        #expect(StartingStatus(directory: directory.url).apply(to: store, destination: engine.ownDestination))
        let harness = try await PersonalStatusModelTests.Harness(directory: directory)
        let (contact, stranger) = (PersonalStatusModelTests.contact, PersonalStatusModelTests.stranger)
        #expect(await harness.model.send("Hello", to: contact))
        await harness.model.flushStatuses()
        #expect(harness.engine.statuses.isEmpty, "not known to read statuses yet")
        harness.receiveMessage(from: contact, marker: true)
        harness.receiveMessage(from: stranger, marker: true)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: contact) == [StartingStatus.text] && harness.engine.texts(to: stranger).isEmpty)
        let calls = harness.engine.calls
        let chat = calls.firstIndex { if case .send = $0 { true } else { false } }
        let status = calls.firstIndex { if case .status = $0 { true } else { false } }
        #expect(try #require(chat) < (try #require(status)))
        let sent = try #require(harness.engine.statuses.first { if case .status = $0.payload { true } else { false } })
        harness.model.handle(.outbound(id: sent.id, status: .delivered(at: harness.clock.now)))
        harness.receiveMessage(from: contact, marker: true, hash: 2)
        await harness.model.flushStatuses()
        let relaunched = try await PersonalStatusModelTests.Harness(directory: directory)
        await relaunched.model.flushStatuses()
        #expect(harness.engine.texts(to: contact).count == 1 && relaunched.engine.texts(to: contact).isEmpty)
        // Clear takes it back.
        relaunched.model.clearOwnStatus()
        await relaunched.model.flushStatuses()
        #expect(relaunched.engine.removals(to: contact).count == 1)
    }
}

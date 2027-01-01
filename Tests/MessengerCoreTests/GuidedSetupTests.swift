// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// The rules of the guided first setup of iPhone (design/onboarding).
@MainActor
@Suite("Guided setup")
struct GuidedSetupTests {
    typealias Harness = StoreModelTests.Harness
    typealias Installation = StartingStatusTests.Installation

    /// A key storage that refuses to write until it is told to.
    private final class StubbornKeychain: SecretStore, @unchecked Sendable {
        private let inner = InMemoryKeychain()
        var refuses = true

        /// Reads the key.
        func readSecret(account: String) throws -> Data? { try inner.readSecret(account: account) }
        /// Writes the key, or fails.
        func writeSecret(_ secret: Data, account: String) throws {
            if refuses { throw KeychainError.unexpectedStatus(-25_291) }
            try inner.writeSecret(secret, account: account)
        }
        /// Removes the key.
        func deleteSecret(account: String) throws { try inner.deleteSecret(account: account) }
    }

    /// The model of a launch, whose engine has the address of the identity.
    private func launchedModel(of installation: Installation) throws -> MessengerModel {
        let identity = try #require(try installation.keys.loadExisting())
        let engine = MockMessengerEngine(ownDestination: identity.destinationHash(for: .lxmfDelivery))
        return MessengerModel(engine: engine, store: try installation.launch())
    }

    @Test("Only an iPhone that does not fold has it")
    func devices() {
        #expect(GuidedSetup.isUsed(isPhone: true, isDuo: false))
        #expect(!GuidedSetup.isUsed(isPhone: true, isDuo: true), "iPhone Duo, closed or open")
        #expect(!GuidedSetup.isUsed(isPhone: false, isDuo: false), "iPad and Mac")
    }

    // MARK: - Create my identity

    @Test("The identity is created once, however often the button is pressed")
    func createsOnce() throws {
        let installation = try Installation()
        let name = SetupName(directory: installation.directory)
        let creation = IdentityCreation(keyStore: installation.keys, startingStatus: installation.status, setupName: name)
        // Looking around, or a name that can't be used, creates nothing.
        #expect(creation.create(name: "  ") == .ignored)
        #expect(creation.create(name: String(repeating: "é", count: 33)) == .ignored)
        #expect(try !installation.keys.hasKey() && !FileManager.default.fileExists(atPath: installation.directory.path))

        #expect(creation.create(name: " Alex ") == .created)
        let identity = try #require(try installation.keys.loadExisting())
        #expect(creation.create(name: "Alex") == .ignored)
        #expect(creation.create(name: "Maya") == .ignored)
        #expect(try installation.keys.loadExisting()?.publicKey == identity.publicKey)
        #expect(name.name(for: identity.destinationHash(for: .lxmfDelivery)) == "Alex")
        #expect(try installation.model().ownStatus.text == StartingStatus.text)
    }

    @Test("An identity that exists is never replaced; the setup goes on with it, without a new status")
    func keepsAnExistingIdentity() throws {
        let installation = try Installation()
        let identity = Identity()
        try installation.keys.install(identity)
        let name = SetupName(directory: installation.directory)
        let creation = IdentityCreation(keyStore: installation.keys, startingStatus: installation.status, setupName: name)
        #expect(creation.create(name: "Alex") == .existing)
        #expect(try installation.keys.loadExisting()?.publicKey == identity.publicKey && !installation.hasNote)
        #expect(name.name(for: identity.destinationHash(for: .lxmfDelivery)) == nil)
        #expect(try installation.model().ownStatus == OwnPersonalStatus())
    }

    @Test("After a key could not be saved the same name can be tried again")
    func retriesAFailure() throws {
        let keys = StubbornKeychain()
        let installation = try Installation()
        let creation = IdentityCreation(keyStore: IdentityStore(secrets: keys), startingStatus: installation.status)
        #expect(creation.create(name: "Alex") == .failed && !installation.hasNote)
        keys.refuses = false
        #expect(creation.create(name: "Alex") == .created && installation.hasNote)
    }

    @Test("What is public is said before the button, in the words of the boards")
    func disclosure() {
        #expect(StartingStatus.guidedNote.title == "Your name and status are public.")
        #expect(StartingStatus.guidedNote.text == "Your status starts as “Hello! I’m using MagHop”. You can change both in Settings.")
    }

    // MARK: - After a relaunch

    @Test("Closed after the identity was created, the setup goes on at the server, and nothing was announced")
    func resumesAtTheServer() async throws {
        let installation = try Installation()
        let creation = IdentityCreation(
            keyStore: installation.keys, startingStatus: installation.status, setupName: SetupName(directory: installation.directory)
        )
        #expect(creation.create(name: "Alex") == .created)
        #expect(!DeviceBackupLocations.holdsEarlierData(installation.directory), "still a new installation")
        let destination = try #require(try installation.keys.loadExisting()).destinationHash(for: .lxmfDelivery)
        for _ in 0..<2 {
            let engine = MockMessengerEngine(ownDestination: destination)
            let model = MessengerModel(engine: engine, store: try installation.launch())
            await model.launch()
            #expect(model.needsSetup && model.settings.displayName.isEmpty)
            #expect(engine.calls.allSatisfy { if case .start = $0 { false } else { true } })
            let setup = FirstServerSetup(model: model)
            #expect(setup.hasKeptName && setup.nameForm.displayName == "Alex" && !setup.hasSavedRoute)
        }
        // Connect saves it, and the setup is done: the next launch opens the chats.
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: destination), store: try installation.launch())
        let setup = FirstServerSetup(model: model)
        #expect(await setup.connect())
        #expect(model.settings.displayName == "Alex" && !model.needsSetup)
        #expect(SetupName(directory: installation.directory).name(for: destination) == nil)
        #expect(try MessengerModel(engine: MockMessengerEngine(ownDestination: destination), store: installation.launch()).needsSetup == false)
    }

    @Test("A name is kept for its identity only, and only if the settings would take it")
    func keptName() throws {
        let directory = try TemporaryDirectory()
        let name = SetupName(directory: directory.url)
        let (one, other) = (Fixture.destination(1), Fixture.destination(2))
        #expect(name.name(for: one) == nil)
        try name.keep("Alex", for: one)
        #expect(name.name(for: one) == "Alex" && name.name(for: other) == nil)
        try name.keep(String(repeating: "a", count: 65), for: one)
        #expect(name.name(for: one) == nil)
        try Data("no json".utf8).write(to: directory.url.appendingPathComponent(SetupName.fileName))
        #expect(name.name(for: one) == nil)
        name.forget()
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent(SetupName.fileName).path))
    }

    @Test("Delete identity and Erase local data take the kept name along; the next setup starts without it")
    func forgetsTheNameWithTheIdentity() async throws {
        let installation = try Installation()
        let name = SetupName(directory: installation.directory)
        let file = installation.directory.appendingPathComponent(SetupName.fileName)
        let first = IdentityCreation(keyStore: installation.keys, startingStatus: installation.status, setupName: name)
        #expect(first.create(name: "Alex") == .created)
        #expect(FileManager.default.fileExists(atPath: file.path))
        // Both end in this one removal: Erase local data calls it for the open identity.
        let model = try launchedModel(of: installation)
        model.enableIdentityDeletion(IdentityRemoval(identity: installation.keys, directory: installation.directory))
        #expect(await model.deleteIdentity())
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let parent = installation.directory.deletingLastPathComponent()
        let left = FileManager.default.enumerator(at: parent, includingPropertiesForKeys: nil)?.compactMap { ($0 as? URL)?.lastPathComponent }
        #expect(left?.contains(SetupName.fileName) == false, "nor in a directory set aside")

        // The setup that follows: an imported identity has to be named, a new one has its own name.
        IdentityRemoval.finishSetup(directory: installation.directory)
        try installation.keys.install(Identity())
        let imported = FirstServerSetup(model: try launchedModel(of: installation))
        #expect(!imported.hasKeptName && imported.nameForm.displayName.isEmpty)
        try installation.keys.deleteKey()
        let second = IdentityCreation(keyStore: installation.keys, startingStatus: installation.status, setupName: name)
        #expect(second.create(name: "Maya") == .created)
        #expect(FirstServerSetup(model: try launchedModel(of: installation)).nameForm.displayName == "Maya")
    }

    @Test("A restored identity is asked for its name again until it was given")
    func resumesAfterARestore() async throws {
        let harness = try Harness(displayName: nil)
        await harness.model.launch()
        #expect(!FirstServerSetup(model: harness.model).hasKeptName, "the name is missing")
        let setup = FirstServerSetup(model: harness.model)
        setup.keepName()
        #expect(!FirstServerSetup(model: harness.model).hasKeptName, "nothing was typed")
        setup.nameForm.displayName = "Alex"
        setup.keepName()
        let next = FirstServerSetup(model: harness.model)
        #expect(next.hasKeptName && next.nameForm.displayName == "Alex")
        #expect(harness.model.settings.displayName.isEmpty && harness.engine.calls.allSatisfy { if case .start = $0 { false } else { true } })
    }

    // MARK: - The connection

    private static let problems: [ConnectionPhase] = [
        .lost(retryAt: nil, reason: "closed"), .unreachable(retryAt: nil, reason: "timed out"), .localNetworkDenied,
    ]
    private static let waits: [ConnectionPhase] = [.off, .connecting, .delayed(until: .distantFuture, reason: "")]

    @Test("Connect waits in place for the real result")
    func followsTheFirstAttempt() {
        let waiting = GuidedSetup.Place.connect(isTrying: true)
        for phase in Self.waits { #expect(waiting.following(phase, isFirstServer: true) == waiting) }
        for phase in Self.problems { #expect(waiting.following(phase, isFirstServer: true) == .connection) }
        #expect(waiting.following(.connected, isFirstServer: true) == .ready)
        // Without a press nothing moves, whatever an earlier attempt does.
        for phase in Self.waits + Self.problems + [.connected] {
            #expect(GuidedSetup.Place.connect(isTrying: false).following(phase, isFirstServer: true) == .connect(isTrying: false))
        }
    }

    @Test("A retry that connects ends on You’re connected; a server saved before stays on Connection")
    func followsARetry() {
        for phase in Self.waits + Self.problems {
            #expect(GuidedSetup.Place.connection.following(phase, isFirstServer: true) == .connection)
        }
        #expect(GuidedSetup.Place.connection.following(.connected, isFirstServer: true) == .ready)
        #expect(GuidedSetup.Place.connection.following(.connected, isFirstServer: false) == .connection)
    }

    @Test("You’re connected stays through a short interruption and leaves for a real problem")
    func followsADrop() {
        for phase in Self.waits + [.connected, .lost(retryAt: nil, reason: "closed")] {
            #expect(GuidedSetup.Place.ready.following(phase, isFirstServer: true) == .ready)
        }
        for phase in [ConnectionPhase.unreachable(retryAt: nil, reason: "timed out"), .localNetworkDenied] {
            #expect(GuidedSetup.Place.ready.following(phase, isFirstServer: true) == .connection)
        }
    }
}

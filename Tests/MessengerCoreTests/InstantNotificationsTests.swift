// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Instant notifications without a server: what the person decided, what the system allows, and
/// what the service hears about it.
@MainActor
@Suite("Instant notifications")
struct InstantNotificationsTests {
    /// The system's permission, as the test sets it.
    actor Permission {
        /// What the system answers; nil when it cannot be read.
        var value: NotificationPermission?
        /// What the person answers to the system question.
        let answer: NotificationPermission
        /// How often the question was shown.
        var questions = 0

        /// Creates the permission and the answer to the question.
        init(_ value: NotificationPermission?, answer: NotificationPermission = .allowed) {
            self.value = value
            self.answer = answer
        }

        /// Changes the permission, as in the Settings app.
        func set(_ value: NotificationPermission?) { self.value = value }

        /// Shows the question, which the person answers at once.
        func ask() {
            questions += 1
            value = answer
        }
    }

    /// A device: its file, its permission and its service, which outlive every start.
    @MainActor
    final class Device {
        let root: TemporaryDirectory
        let service: DemoInstantNotificationService
        let permission: Permission
        let clock = ManualClock()
        var state: InstantNotifications

        /// The token iOS gave the app.
        static let token = NotificationDevice(token: Data(repeating: 0x22, count: 32), environment: .sandbox)

        /// A new device, or one with a saved record.
        init(
            permission: NotificationPermission? = .undecided, answer: NotificationPermission = .allowed,
            isOnline: Bool = true, record: InstantNotificationRecord? = nil, hasService: Bool = true
        ) throws {
            root = try TemporaryDirectory()
            service = DemoInstantNotificationService(isOnline: isOnline)
            self.permission = Permission(permission, answer: answer)
            if let record { try InstantNotificationStorage(directory: root.url).save(record) }
            state = Self.start(root: root, service: hasService ? service : nil, permission: self.permission, clock: clock)
        }

        /// The file.
        var storage: InstantNotificationStorage { InstantNotificationStorage(directory: root.url) }

        /// Starts the app again: only the file, the server and the system remember anything.
        func restart() {
            state = Self.start(root: root, service: service, permission: permission, clock: clock)
        }

        /// The state of one start, whose retries wait forever and which has its token.
        private static func start(
            root: TemporaryDirectory, service: DemoInstantNotificationService?, permission: Permission, clock: ManualClock
        ) -> InstantNotifications {
            let state = InstantNotifications(
                service: service,
                storage: InstantNotificationStorage(directory: root.url),
                permission: NotificationPermissionAccess(
                    current: { await permission.value }, ask: { await permission.ask() }
                ),
                sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
                now: { clock.now() }
            )
            state.useDevice(token)
            return state
        }

        /// Lets every request that can be sent now be sent and answered.
        func settle() async {
            await state.settled()
        }

        /// The usual start of the app with an identity.
        func open(_ address: Data) async {
            state.useIdentity(address)
            await state.refresh()
            await settle()
        }
    }

    private let first = Fixture.destination(1)
    private let second = Fixture.destination(2)

    /// A record with the notice behind it.
    private func completed(isEnabled: Bool = true, linked: [Data] = []) -> InstantNotificationRecord {
        InstantNotificationRecord(
            isEnabled: isEnabled, isNoticeCompleted: true,
            entries: linked.map { .init(link: InstantNotificationLink(address: $0), isConfirmed: true) }
        )
    }

    // MARK: - Before a link

    @Test("The service is called only with the notice completed, the switch on and the permission given", arguments: [
        (false, false, NotificationPermission?.some(.allowed)), (false, true, .allowed), (true, false, .allowed),
        (true, true, .denied), (true, true, .undecided), (true, true, nil), (true, true, .allowed),
    ])
    func conditions(isCompleted: Bool, isEnabled: Bool, permission: NotificationPermission?) async throws {
        let record = InstantNotificationRecord(isEnabled: isEnabled, isNoticeCompleted: isCompleted)
        let device = try Device(permission: permission, record: record)
        await device.open(first)
        device.state.connectionReturned()
        await device.settle()

        let isAllowed = isCompleted && isEnabled && permission == .allowed
        #expect(await device.service.requests == (isAllowed ? [.link(first)] : []))
        #expect(device.state.registration == (isAllowed ? .active : .inactive))
        #expect(await device.permission.questions == 0)
    }

    @Test("A new device starts with the switch on and the notice due, and sends nothing")
    func newDevice() async throws {
        let device = try Device(permission: .allowed)
        await device.open(first)
        #expect(device.state.isEnabled)
        #expect(device.state.isNoticeDue)
        #expect(!device.state.mayAskForPermission)

        // Nothing but Continue gets past it.
        device.state.setEnabled(false)
        await device.state.askForPermission()
        await device.settle()
        #expect(device.state.isEnabled)
        #expect(await device.permission.questions == 0)

        // Closing the app instead of Continue: the notice comes back.
        device.restart()
        await device.open(first)
        #expect(device.state.isNoticeDue)
        #expect(await device.service.requests.isEmpty)
    }

    @Test("Continue asks the system once, in both positions of the switch", arguments: [true, false])
    func continues(isEnabled: Bool) async throws {
        let device = try Device()
        await device.open(first)
        await device.state.completeNotice(isEnabled: isEnabled)
        await device.settle()

        #expect(await device.permission.questions == 1)
        #expect(!device.state.isNoticeDue)
        #expect(device.state.isEnabled == isEnabled)
        #expect(await device.service.requests == (isEnabled ? [.link(first)] : []))
    }

    @Test("Continue does not ask when the system already has an answer", arguments: [
        NotificationPermission.allowed, .denied,
    ])
    func continuesAfterUpdate(permission: NotificationPermission) async throws {
        let device = try Device(permission: permission)
        await device.open(first)
        await device.state.completeNotice(isEnabled: true)
        await device.settle()

        #expect(await device.permission.questions == 0)
        #expect(await device.service.requests == (permission == .allowed ? [.link(first)] : []))
        #expect(device.state.note(hasMagHopServer: true) == (permission == .allowed ? .summary : .denied))
    }

    @Test("A refusal keeps the switch on and links nothing")
    func refusal() async throws {
        let device = try Device(answer: .denied)
        await device.open(first)
        await device.state.completeNotice(isEnabled: true)
        await device.settle()

        #expect(device.state.isEnabled)
        #expect(device.state.note(hasMagHopServer: true) == .denied)
        // The dimmed switch keeps its value.
        device.state.setEnabled(false)
        #expect(device.state.isEnabled)
        #expect(await device.service.requests.isEmpty)
    }

    @Test("Closed between Continue and the system question: Enable notifications resumes there")
    func resumesQuestion() async throws {
        let device = try Device(record: completed())
        await device.open(first)
        #expect(!device.state.isNoticeDue)
        #expect(device.state.mayAskForPermission)
        #expect(await device.permission.questions == 0)

        await device.state.askForPermission()
        await device.settle()
        #expect(await device.permission.questions == 1)
        #expect(device.state.registration == .active)
    }

    // MARK: - Waiting and turning off

    @Test("Without the server the device waits, and links when the connection returns")
    func waits() async throws {
        let device = try Device(permission: .allowed, isOnline: false, record: completed())
        await device.open(first)
        #expect(device.state.registration == .waiting)
        #expect(device.state.note(hasMagHopServer: true) == .pending)
        #expect(device.state.isEnabled)

        // The same after a restart, still offline.
        device.restart()
        await device.open(first)
        #expect(device.state.note(hasMagHopServer: true) == .pending)

        await device.service.setOnline(true)
        device.state.connectionReturned()
        await device.settle()
        #expect(device.state.registration == .active)
        #expect(device.state.note(hasMagHopServer: true) == .summary)
        #expect(await device.service.links.keys.map { $0 } == [first])
    }

    @Test("With a radio alone the server hears nothing and has nothing to remove; a server that is added links")
    func radioAlone() async throws {
        let device = try Device(permission: .allowed, record: completed())
        device.state.connectionLost()
        await device.open(first)
        #expect(device.state.registration == .waiting && !device.state.isIdentityLinked)
        #expect(device.state.note(hasMagHopServer: false, hasServer: false) == .otherServers)
        #expect(device.state.note(hasMagHopServer: true) == .pending, "with a server it waits for the connection")

        // Off, on and off again, a restart and the end of the identity: still nothing.
        device.state.setEnabled(false)
        await device.settle()
        #expect(device.state.note(hasMagHopServer: false, hasServer: false) == .off)
        device.restart()
        device.state.connectionLost()
        await device.open(first)
        device.state.useNoIdentity()
        await device.settle()
        #expect(await device.service.requests.isEmpty)
        #expect(try device.storage.load().entries.isEmpty)

        // Another setup, and a server this time.
        device.state.useIdentity(second)
        await device.state.completeNotice(isEnabled: true)
        await device.settle()
        #expect(await device.service.requests.isEmpty)
        device.state.connectionReturned()
        await device.settle()
        #expect(await device.service.requests == [.link(second)])
        #expect(device.state.note(hasMagHopServer: true) == .summary)
    }

    @Test("A server that was never reached knows nothing; one that may have heard the address must remove it", arguments: [true, false])
    func neverSent(isNew: Bool) async throws {
        let device = try Device(permission: .allowed, record: completed(linked: isNew ? [] : [first]))
        await device.service.refuse(with: .notSent)
        await device.open(first)
        #expect(await device.service.requests == [.link(first)])
        #expect(device.state.isIdentityLinked == !isNew)
        #expect(device.state.note(hasMagHopServer: true) == .pending)
        device.state.setEnabled(false)
        await device.settle()
        #expect(await device.service.requests == [.link(first)] + (isNew ? [] : [.remove(first)]))
        #expect(device.state.note(hasMagHopServer: true) == (isNew ? .off : .removing))
    }

    @Test("A failed request is tried again by itself, later each time")
    func retries() async throws {
        let root = try TemporaryDirectory()
        let service = DemoInstantNotificationService(isOnline: false)
        let delays = Delays()
        try InstantNotificationStorage(directory: root.url).save(completed())
        let state = InstantNotifications(
            service: service,
            storage: InstantNotificationStorage(directory: root.url),
            permission: NotificationPermissionAccess(current: { .allowed }, ask: {}),
            sleep: { delay in
                if await delays.note(delay) == 3 { await service.setOnline(true) }
            }
        )
        state.useDevice(Device.token)
        state.useIdentity(first)
        await state.refresh()
        try await waitUntil { state.registration == .active }
        #expect(await delays.values == [30, 60, 120])
        #expect(await service.requests == Array(repeating: .link(first), count: 4))
    }

    /// The waits of the retries.
    actor Delays {
        private(set) var values: [TimeInterval] = []

        /// Notes a wait and returns how many there were.
        func note(_ value: TimeInterval) -> Int {
            values.append(value)
            return values.count
        }
    }

    @Test("Off removes the link at once")
    func turnsOff() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.open(first)
        device.state.setEnabled(false)
        #expect(!device.state.isEnabled)
        #expect(device.state.registration == .inactive)
        await device.settle()
        #expect(await device.service.requests == [.link(first), .remove(first)])
        #expect(await device.service.links.isEmpty)
        #expect(device.state.note(hasMagHopServer: true) == .off)
        #expect(!device.state.isIdentityLinked)
        #expect(await device.permission.value == .allowed)
    }

    @Test("Off while offline: the removal survives restarts until it succeeds")
    func turnsOffOffline() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.open(first)
        await device.service.setOnline(false)
        device.state.setEnabled(false)
        await device.settle()
        #expect(device.state.note(hasMagHopServer: true) == .removing)

        for _ in 0..<2 {
            device.restart()
            await device.open(first)
            #expect(!device.state.isEnabled)
            #expect(device.state.isIdentityLinked)
            #expect(device.state.note(hasMagHopServer: true) == .removing)
        }
        await device.service.setOnline(true)
        device.state.connectionReturned()
        await device.settle()
        #expect(await device.service.links.isEmpty)
        #expect(device.state.note(hasMagHopServer: true) == .off)

        // Nothing is left to do after the next start.
        let count = await device.service.requests.count
        device.restart()
        await device.open(first)
        #expect(await device.service.requests.count == count)
    }

    @Test("Off while the link is being made takes it back")
    func turnsOffDuringLink() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.service.hold()
        device.state.useIdentity(first)
        await device.state.refresh()
        try await waitUntil { await device.service.requests == [.link(self.first)] }
        device.state.setEnabled(false)
        await device.service.release()
        await device.settle()
        #expect(await device.service.requests == [.link(first), .remove(first)])
        #expect(await device.service.links.isEmpty)
    }

    @Test("On again after a removal that did not succeed links again")
    func turnsOnAgain() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.open(first)
        await device.service.setOnline(false)
        device.state.setEnabled(false)
        await device.settle()
        await device.service.setOnline(true)
        device.state.setEnabled(true)
        await device.settle()
        #expect(device.state.registration == .active)
        #expect(await device.service.requests == [.link(first), .remove(first), .link(first)])
    }

    @Test("The app stopped before the answer to a link: the next start repeats or removes it", arguments: [true, false])
    func lostAnswer(staysOn: Bool) async throws {
        // Saved before the server heard about it, never confirmed.
        var record = completed(isEnabled: staysOn, linked: [first])
        record.entries[0].isConfirmed = false
        let device = try Device(permission: .allowed, record: record)
        try await device.service.link(record.entries[0].link, to: Device.token, through: nil)
        await device.open(first)
        #expect(await device.service.links[first] == (staysOn ? record.entries[0].link : nil))
        #expect(await device.service.requests.last == (staysOn ? .link(first) : .remove(first)))
    }

    // MARK: - Permission

    @Test("Turned off in the Settings app while in the background: the link goes, and comes back with it")
    func permissionChanges() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.open(first)

        await device.permission.set(.denied)
        await device.state.refresh()
        await device.settle()
        #expect(device.state.isEnabled)
        #expect(device.state.note(hasMagHopServer: true) == .denied)
        #expect(await device.service.links.isEmpty)

        await device.permission.set(.allowed)
        await device.state.refresh()
        await device.settle()
        #expect(device.state.registration == .active)
        #expect(await device.service.requests == [.link(first), .remove(first), .link(first)])
        #expect(await device.permission.questions == 0)
    }

    @Test("A permission that is undecided or cannot be read removes nothing", arguments: [NotificationPermission?.none, .undecided])
    func unknownPermission(permission: NotificationPermission?) async throws {
        let record = completed(linked: [first])
        let device = try Device(permission: permission, record: record)
        try await device.service.link(record.entries[0].link, to: Device.token, through: nil)
        await device.open(first)
        #expect(await device.service.requests == [.link(first)])
        #expect(device.state.isIdentityLinked)
    }

    // MARK: - Identities

    @Test("Deleted while offline: the old link is removed later, and a new identity gets its own")
    func identityDeletedOffline() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.open(first)
        await device.service.setOnline(false)
        device.state.useNoIdentity()
        await device.settle()
        #expect(await device.service.links.keys.map { $0 } == [first])
        #expect(device.state.isNoticeDue)

        // Restarted before the next setup, still without an identity.
        device.restart()
        device.state.useNoIdentity()
        await device.state.refresh()
        await device.settle()
        #expect(await device.service.links.keys.map { $0 } == [first])

        // The new identity: nothing about it before its own Continue, but the removal goes on.
        await device.service.setOnline(true)
        await device.open(second)
        #expect(device.state.isNoticeDue)
        #expect(await device.service.links.isEmpty)
        #expect(!(await device.service.requests.contains(.link(second))))
        #expect(!device.state.isIdentityLinked)

        await device.state.completeNotice(isEnabled: true)
        await device.settle()
        #expect(await device.service.links.keys.map { $0 } == [second])
    }

    @Test("Replaced while offline: the removal of the old address waits, also through a restart")
    func identityReplacedOffline() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.open(first)
        await device.service.setOnline(false)
        await device.open(second)
        #expect(!device.state.isNoticeDue)
        #expect(device.state.note(hasMagHopServer: true) == .pending)

        device.restart()
        await device.open(second)
        await device.service.setOnline(true)
        device.state.connectionReturned()
        await device.settle()
        #expect(await device.service.links.keys.map { $0 } == [second])
        #expect(await device.service.requests.suffix(2) == [.remove(first), .link(second)])
    }

    @Test("A start whose identity cannot be read changes nothing")
    func unknownIdentity() async throws {
        let record = completed(linked: [first])
        let device = try Device(permission: .allowed, record: record)
        await device.state.refresh()
        await device.settle()
        #expect(await device.service.requests.isEmpty)
        #expect(try device.storage.load() == record)
    }

    @Test("Deleting or replacing the identity of a model removes its link", arguments: [true, false])
    func modelIdentity(isReplaced: Bool) async throws {
        let device = try Device(permission: .allowed, record: completed())
        let harness = try await IdentityDeletionModelTests.Harness()
        harness.model.enableInstantNotifications(device.state)
        harness.model.handle(.connection(.connected))
        await device.state.refresh()
        await device.settle()
        let old = harness.model.ownDestination
        #expect(await device.service.links.keys.map { $0 } == [old])
        await device.service.setOnline(false)

        let replacement = Identity()
        if isReplaced {
            #expect(await harness.model.replaceIdentity(with: replacement))
        } else {
            #expect(await harness.model.deleteIdentity())
        }
        await device.settle()
        #expect(device.state.isNoticeDue == !isReplaced)

        // The data of the identity is gone; the removal is not.
        device.restart()
        await device.service.setOnline(true)
        if isReplaced {
            await device.open(replacement.destinationHash(for: .lxmfDelivery))
        } else {
            device.state.useNoIdentity()
            await device.settle()
        }
        #expect(await device.service.links.keys.map { $0 } == (isReplaced ? [replacement.destinationHash(for: .lxmfDelivery)] : []))
    }

    @Test("Leaving the app right after Off or Delete identity: the removal gets the time of send on close", arguments: [true, false])
    func removalWhileLeaving(isDeleted: Bool) async throws {
        let device = try Device(permission: .allowed, record: completed())
        let harness = try await IdentityDeletionModelTests.Harness()
        harness.model.enableInstantNotifications(device.state)
        harness.model.handle(.connection(.connected))
        await device.state.refresh()
        await device.settle()
        let routine = SendOnClose(host: harness.model)
        #expect(!device.state.isRemovingLink)

        await device.service.hold()
        if isDeleted {
            #expect(await harness.model.deleteIdentity())
        } else {
            device.state.setEnabled(false)
        }
        #expect(device.state.isRemovingLink && routine.needsTime)
        await device.service.release()
        await device.settle()
        #expect(await device.service.links.isEmpty)
        #expect(!device.state.isRemovingLink)
        // The model of this test has a message on its way, until its identity is deleted.
        #expect(routine.needsTime != isDeleted)
    }

    @Test("A removal that cannot leave keeps the app awake for nothing: it gets no time")
    func removalWithoutServer() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.open(first)
        await device.service.setOnline(false)
        device.state.setEnabled(false)
        await device.settle()
        #expect(device.state.isIdentityLinked && !device.state.isRemovingLink, "it failed and waits for its next try")

        // The engine of the identity has no server to send it through.
        let engine = InstantNotificationLinkTests.Engine()
        device.state.useIdentity(first, engine: engine)
        await device.settle()
        await device.service.hold()
        device.state.connectionReturned()
        #expect(device.state.isRemovingLink)
        device.state.connectionLost()
        #expect(!device.state.isRemovingLink)
        await device.service.release()
        await device.settle()
    }

    @Test("A model links its address once a server is connected, not before")
    func modelConnection() async throws {
        let device = try Device(permission: .allowed, record: completed())
        let harness = try await IdentityDeletionModelTests.Harness()
        harness.model.enableInstantNotifications(device.state)
        for status in [ConnectionStatus.connecting, .disconnected] {
            harness.model.handle(.connection(status))
            await device.state.refresh()
            await device.settle()
            #expect(await device.service.requests.isEmpty && !device.state.isIdentityLinked)
        }
        harness.model.handle(.connection(.connected))
        await device.settle()
        #expect(await device.service.requests == [.link(harness.model.ownDestination)])
    }

    @Test("A deletion that fails keeps the link")
    func failedDeletion() async throws {
        let device = try Device(permission: .allowed, record: completed())
        let harness = try await IdentityDeletionModelTests.Harness(secrets: StubbornKeychain(.throwsError))
        harness.model.enableInstantNotifications(device.state)
        harness.model.handle(.connection(.connected))
        await device.state.refresh()
        await device.settle()
        #expect(await harness.model.deleteIdentity() == false)
        await device.settle()
        #expect(await device.service.requests == [.link(harness.model.ownDestination)])
        #expect(device.state.registration == .active)
        #expect(!device.state.isNoticeDue)
    }

    @Test("Erase local data behind the App Lock takes the link back once it succeeded, also later", arguments: [true, false])
    func erasure(isConfirmed: Bool) async throws {
        let device = try Device(permission: .allowed, isOnline: isConfirmed, record: completed())
        let harness = try await IdentityDeletionModelTests.Harness()
        let model = harness.model
        model.enableInstantNotifications(device.state)
        model.handle(.connection(.connected))
        await device.state.refresh()
        await device.settle()
        // The server may know the address also while its answer is missing.
        #expect(device.state.registration == (isConfirmed ? .active : .waiting))
        #expect(device.state.isIdentityLinked)
        await device.service.setOnline(false)
        let saved = try device.storage.load()

        let suite = "maghop.tests.erasure.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppLockStore(secrets: InMemoryKeychain(), account: "erasure", iterations: 1_000)
        let lock = AppLockController(store: store, biometrics: nil, defaults: defaults)
        #expect(await lock.enable(pin: "123456"))
        lock.eraseLocalDataHandler = { false }
        #expect(await lock.eraseLocalData() == false)
        await device.settle()
        #expect(try device.storage.load() == saved)
        #expect(device.state.isIdentityLinked)

        lock.eraseLocalDataHandler = { await model.deleteIdentity() }
        #expect(await lock.eraseLocalData())
        await device.settle()
        #expect(!device.state.isIdentityLinked)
        #expect(device.state.isNoticeDue && device.state.isEnabled)
        #expect(try device.storage.load().entries.map(\.link) == saved.entries.map(\.link))

        device.restart()
        await device.service.setOnline(true)
        device.state.useNoIdentity()
        await device.settle()
        #expect(await device.service.links.isEmpty)
        #expect(await device.service.requests.last == .remove(try #require(saved.entries.first).link.address))
        #expect(try device.storage.load().entries.isEmpty)
    }

    // MARK: - The file

    @Test("A damaged file shows the notice again and links nothing")
    func damagedFile() async throws {
        let device = try Device(permission: .allowed, record: completed())
        try Data("{\"isNoticeCompleted\":true".utf8).write(to: device.storage.file)
        device.restart()
        await device.open(first)
        #expect(device.state.isNoticeDue)
        #expect(await device.service.requests.isEmpty)
    }

    @Test("A file that cannot be read yet is neither used nor replaced")
    func unreadableFile() async throws {
        let device = try Device(permission: .allowed, record: completed(linked: [second]))
        let file = device.storage.file.path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        device.restart()
        await device.open(first)
        #expect(device.state.isNoticeDue)
        await device.state.completeNotice(isEnabled: true)
        await device.settle()
        #expect(await device.service.requests.isEmpty)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        await device.state.refresh()
        await device.settle()
        #expect(await device.service.requests == [.remove(second), .link(first)])
    }

    @Test("The identity is gone while the file cannot be read yet: the next one still gets the notice first")
    func unreadableFileWithoutIdentity() async throws {
        let device = try Device(permission: .allowed, record: completed(linked: [second]))
        let file = device.storage.file.path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        device.restart()
        device.state.useNoIdentity()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        await device.open(first)
        #expect(device.state.isNoticeDue)
        #expect(await device.service.requests == [.remove(second)])
    }

    @Test("The removal code is saved before the server hears about the link, and never described")
    func removalCode() async throws {
        let device = try Device(permission: .allowed, record: completed())
        await device.service.hold()
        device.state.useIdentity(first)
        await device.state.refresh()
        try await waitUntil { await !device.service.requests.isEmpty }
        let entry = try #require(try device.storage.load().entries.first)
        #expect(entry.link.address == first)
        #expect(entry.link.removalCode.count == 32)
        #expect(!entry.isConfirmed)
        await device.service.release()
        await device.settle()
        #expect(await device.service.links[first] == entry.link)
        #expect(InstantNotificationLink(address: first).removalCode != entry.link.removalCode)

        var dumped = ""
        dump(entry, to: &dumped)
        for text in ["\(entry)", String(reflecting: entry), dumped] {
            #expect(!text.contains("32 bytes"))
            #expect(!text.contains("removalCode"))
        }
    }

    @Test("Nothing is sent when the removal code cannot be saved")
    func unsavedCode() async throws {
        let device = try Device(permission: .allowed, record: completed())
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: device.root.url.path)
        await device.open(first)
        #expect(await device.service.requests.isEmpty)
        #expect(device.state.note(hasMagHopServer: true) == .pending)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: device.root.url.path)
    }

    // MARK: - Without the feature

    @Test("Without a service there is no notice and no request, and the app asks as always")
    func unavailable() async throws {
        let device = try Device(hasService: false)
        await device.open(first)
        #expect(!device.state.isAvailable)
        #expect(!device.state.isNoticeDue)
        #expect(!device.state.isIdentityLinked)
        #expect(device.state.mayAskForPermission)
        await device.state.completeNotice(isEnabled: true)
        device.state.useNoIdentity()
        await device.settle()
        #expect(await device.permission.questions == 0)
        #expect(!FileManager.default.fileExists(atPath: device.storage.file.path))
        await device.state.askForPermission()
        #expect(await device.permission.questions == 1)
        #expect(await device.service.requests.isEmpty)
    }

    // MARK: - MagHop's server

    @Test("Other servers only: the switch stays on, and MagHop's server is added after them")
    func otherServers() async throws {
        let device = try Device(permission: .allowed, record: completed())
        let harness = try await IdentityDeletionModelTests.Harness()
        harness.model.enableInstantNotifications(device.state)
        harness.model.handle(.connection(.connected))
        await device.state.refresh()
        await device.settle()
        #expect(!harness.model.hasMagHopServer)
        #expect(device.state.note(hasMagHopServer: false) == .otherServers)
        #expect(device.state.isEnabled)

        let servers = ServersModel(model: harness.model)
        let before = servers.servers
        #expect(await servers.addMagHopServer().isSaved)
        #expect(harness.model.hasMagHopServer)
        #expect(Array(servers.servers.dropLast()) == before)
        #expect(servers.servers.last?.address == DefaultServer.address)
        #expect(await servers.addMagHopServer().isSaved == false)
        #expect(servers.servers.count == before.count + 1)
    }

    /// Waits up to five seconds for a condition.
    private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        for _ in 0..<500 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("The condition never held")
    }
}

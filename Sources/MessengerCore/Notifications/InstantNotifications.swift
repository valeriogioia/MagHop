// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// Instant notifications on this device (MH-001): the switch, the notice before it, the link
/// between the address of the identity and this device, and the links still to be removed.
///
/// The server hears about an address only once the notice was left with Continue, the switch is
/// on and the system allows notifications. As soon as one of these ends, or the identity is
/// deleted or replaced, the link is taken back: at once, or whenever the server can be reached,
/// also after a restart. An answer that is not known yet (the permission or the identity right
/// after the start) neither links nor removes anything.
///
/// Without a service, `isAvailable` is false and stays so: the app shows no notice and no
/// switch, asks for the permission as it does without this feature, and nothing is saved.
@MainActor
@Observable
public final class InstantNotifications {
    /// Whether the identity's address is linked to this device.
    public enum Registration: Equatable, Sendable {
        /// Not wanted: something is missing for a link, or the switch is off.
        case inactive
        /// Wanted and not confirmed by the server yet.
        case waiting
        /// Confirmed by the server.
        case active
    }

    /// The identity of this device, as far as it is known.
    private enum Owner: Equatable {
        /// Not loaded yet, or its key cannot be read now.
        case unknown
        /// There is none: a first start, or the identity was deleted.
        case none
        /// The address of the current identity.
        case address(Data)
    }

    /// One request to the server.
    private enum Step: Equatable {
        case remove(InstantNotificationLink)
        case link(Data)

        /// The address the request is about.
        var address: Data {
            switch self {
            case .remove(let link): return link.address
            case .link(let address): return address
            }
        }
    }

    /// The time before the first automatic retry, and the longest one; each retry in a row
    /// doubles it. A connection that returns and a return to the app try again at once.
    nonisolated static let firstRetryDelay: TimeInterval = 30
    nonisolated static let longestRetryDelay: TimeInterval = 3600

    /// What is saved on this device.
    private var record = InstantNotificationRecord()
    private var owner = Owner.unknown
    /// The last answer of the system; nil until it was read.
    public private(set) var permission: NotificationPermission?
    /// The addresses whose last request failed. They show as waiting until a request succeeds.
    private var troubled: Set<Data> = []

    @ObservationIgnored private let service: (any InstantNotificationService)?
    @ObservationIgnored private let storage: InstantNotificationStorage
    @ObservationIgnored private let access: NotificationPermissionAccess
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    /// Whether the file was read. Until then nothing is sent, and the file is not replaced
    /// without another attempt to read it.
    @ObservationIgnored private var isLoaded = false
    /// The addresses to leave alone until the next reason to try again.
    @ObservationIgnored private var skipped: Set<Data> = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// The request under way, with its task, which ends early when the request is not wanted
    /// anymore.
    @ObservationIgnored private var current: (step: Step, task: Task<Void, any Error>)?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var retryDelay = firstRetryDelay

    /// Creates the state of this device.
    ///
    /// - Parameters:
    ///   - service: The service that links and removes; nil turns the feature off as a whole.
    ///   - storage: The file, which outlives the identity.
    ///   - permission: How to read the system's permission and ask for it.
    ///   - sleep: Waits before a retry.
    public init(
        service: (any InstantNotificationService)?,
        storage: InstantNotificationStorage,
        permission: NotificationPermissionAccess,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.service = service
        self.storage = storage
        access = permission
        self.sleep = sleep
        loadIfNeeded()
    }

    // MARK: - What the screens show

    /// Whether this build has Instant notifications at all.
    public var isAvailable: Bool { service != nil }

    /// The switch.
    public var isEnabled: Bool { record.isEnabled }

    /// Whether Get messages sooner has to be shown before anything else.
    public var isNoticeDue: Bool { isAvailable && !record.isNoticeCompleted }

    /// Whether the app may show the system question now: never before Continue. Without the
    /// feature it may ask as always.
    public var mayAskForPermission: Bool { !isNoticeDue }

    /// Where the link of the current address stands.
    public var registration: Registration {
        guard let address = wantedAddress else { return .inactive }
        return entry(of: address)?.isConfirmed == true ? .active : .waiting
    }

    /// Whether the server may know the current address, so that deleting or replacing the
    /// identity also removes a link.
    public var isIdentityLinked: Bool {
        guard isAvailable, case .address(let address) = owner else { return false }
        return entry(of: address) != nil
    }

    /// The one note under the switch.
    ///
    /// - Parameter hasMagHopServer: Whether MagHop's server is in the server list.
    public func note(hasMagHopServer: Bool) -> InstantNotificationNote {
        if permission == .denied, record.isNoticeCompleted { return .denied }
        guard case .address(let address) = owner else { return record.isEnabled ? .summary : .off }
        let isTroubled = troubled.contains(address)
        if !record.isEnabled {
            return isTroubled && entry(of: address) != nil ? .removing : .off
        }
        if registration == .waiting, isTroubled { return .pending }
        return hasMagHopServer ? .summary : .otherServers
    }

    // MARK: - What the person decides

    /// Continue in Get messages sooner: saves the choice, asks the system if nobody decided
    /// yet, and links the address when everything allows it.
    ///
    /// - Parameters:
    ///   - isEnabled: The switch as left in the notice.
    ///   - asks: Whether the system may be asked now. Only demo states say no: they show what is
    ///     left when the app was closed before the question.
    public func completeNotice(isEnabled: Bool, asks: Bool = true) async {
        guard isAvailable else { return }
        change {
            $0.isEnabled = isEnabled
            $0.isNoticeCompleted = true
        }
        await readPermission()
        if permission == .undecided, asks {
            await askForPermission()
        } else {
            reconcile()
        }
    }

    /// Moves the switch in Settings. Nothing changes while the system does not allow
    /// notifications: the switch then keeps its value.
    public func setEnabled(_ isEnabled: Bool) {
        guard isAvailable, record.isNoticeCompleted, permission != .denied, isEnabled != record.isEnabled else { return }
        change { $0.isEnabled = isEnabled }
        reconcile()
    }

    /// Shows the system question, also from Enable notifications. It does nothing before the
    /// notice was left with Continue.
    public func askForPermission() async {
        guard mayAskForPermission else { return }
        await access.ask()
        await refresh()
    }

    // MARK: - What happens around it

    /// Reads the system's permission again and catches up, at every start and return to the
    /// app: the permission may have changed in the Settings app.
    public func refresh() async {
        guard isAvailable else { return }
        await readPermission()
        reconcile()
    }

    /// The connection is back: requests that failed are tried again now.
    public func connectionReturned() {
        guard isAvailable else { return }
        reconcile()
    }

    /// The identity of this device was loaded, or took the place of another one. The links of
    /// every other address are removed; the new one gets its own.
    public func useIdentity(_ address: Data) {
        guard isAvailable, owner != .address(address) else { return }
        owner = .address(address)
        reconcile()
    }

    /// There is no identity: it was deleted, or there was never one. Its link is removed, and
    /// the notice comes again after the next setup, starting from the last value of the switch.
    public func useNoIdentity() {
        guard isAvailable, owner != .none else { return }
        owner = .none
        if record.isNoticeCompleted {
            change { $0.isNoticeCompleted = false }
        }
        reconcile()
    }

    // MARK: - Links

    /// The address the server should know, once everything a link needs is known to be there.
    private var wantedAddress: Data? {
        guard isAvailable, isLoaded, record.isNoticeCompleted, record.isEnabled, permission == .allowed,
              case .address(let address) = owner else { return nil }
        return address
    }

    /// Whether the link must be removed. Only a refusal of the system counts, not an answer that
    /// is missing.
    private func isObsolete(_ link: InstantNotificationLink) -> Bool {
        if !record.isEnabled || !record.isNoticeCompleted || permission == .denied { return true }
        switch owner {
        case .unknown: return false
        case .none: return true
        case .address(let address): return link.address != address
        }
    }

    /// The saved link of an address.
    private func entry(of address: Data) -> InstantNotificationRecord.Entry? {
        record.entries.first { $0.link.address == address }
    }

    /// The next request, removals first; nil when the server knows all it should.
    private func nextStep() -> Step? {
        guard isAvailable, isLoaded else { return nil }
        if let entry = record.entries.first(where: { !skipped.contains($0.link.address) && isObsolete($0.link) }) {
            return .remove(entry.link)
        }
        guard let address = wantedAddress, !skipped.contains(address), entry(of: address)?.isConfirmed != true else { return nil }
        return .link(address)
    }

    /// Starts what is missing now, also what failed before, and ends a request that is not
    /// wanted anymore.
    private func reconcile() {
        loadIfNeeded()
        skipped = []
        retry?.cancel()
        retry = nil
        if let current, !isWanted(current.step) {
            current.task.cancel()
        }
        guard worker == nil, nextStep() != nil else { return }
        worker = Task { [weak self] in await self?.work() }
    }

    /// Waits until no request is under way, for tests.
    func settled() async {
        while let worker { await worker.value }
    }

    /// Whether a request still leads to the state that is asked for now.
    private func isWanted(_ step: Step) -> Bool {
        switch step {
        case .remove(let link): return isObsolete(link)
        case .link(let address): return wantedAddress == address
        }
    }

    /// Sends one request after the other until nothing is left, then plans a retry of those
    /// that failed.
    private func work() async {
        while let step = nextStep() {
            do {
                try await perform(step)
                troubled.remove(step.address)
                retryDelay = Self.firstRetryDelay
            } catch {
                // A request that was ended because the wish changed is not a failure.
                guard isWanted(step) else { continue }
                troubled.insert(step.address)
                skipped.insert(step.address)
            }
        }
        worker = nil
        if !skipped.isEmpty { planRetry() }
    }

    /// Sends a request and saves what the server knows then. What it may know is saved before.
    private func perform(_ step: Step) async throws {
        guard let service else { return }
        let link: InstantNotificationLink
        switch step {
        case .remove(let removed):
            link = removed
            try save { $0.setConfirmed(false, for: link.address) }
        case .link(let address):
            link = entry(of: address)?.link ?? InstantNotificationLink(address: address)
            try save { $0.insert(link) }
        }
        let request = Task {
            if case .remove = step {
                try await service.removeLink(link)
            } else {
                try await service.link(link)
            }
        }
        current = (step, request)
        defer { current = nil }
        try await request.value
        change {
            if case .remove = step {
                $0.entries.removeAll { $0.link == link }
            } else {
                $0.setConfirmed(true, for: link.address)
            }
        }
    }

    /// Tries the failed requests again after a while, quietly.
    private func planRetry() {
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, Self.longestRetryDelay)
        retry = Task { [weak self, sleep] in
            guard (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
            self?.retry = nil
            self?.reconcile()
        }
    }

    // MARK: - Saving

    /// Reads the system's permission; an answer that cannot be read keeps the last one.
    private func readPermission() async {
        if let answer = await access.current(), answer != permission {
            permission = answer
        }
    }

    /// Reads the file, again after an attempt that failed, as before the first unlock.
    private func loadIfNeeded() {
        guard isAvailable, !isLoaded, let saved = try? storage.load() else { return }
        record = saved
        isLoaded = true
    }

    /// Changes the record and saves it. The change holds in this run also when the file cannot
    /// be written; the next start then begins from the earlier record.
    private func change(_ edit: (inout InstantNotificationRecord) -> Void) {
        loadIfNeeded()
        edit(&record)
        guard isLoaded else { return }
        try? storage.save(record)
    }

    /// Changes the record only once it is saved, for what must be known before the server is.
    private func save(_ edit: (inout InstantNotificationRecord) -> Void) throws {
        var changed = record
        edit(&changed)
        guard changed != record else { return }
        try storage.save(changed)
        record = changed
    }
}

private extension InstantNotificationRecord {
    /// Adds a link, unless its address has one.
    mutating func insert(_ link: InstantNotificationLink) {
        guard !entries.contains(where: { $0.link.address == link.address }) else { return }
        entries.append(Entry(link: link, isConfirmed: false))
    }

    /// Notes whether the server confirmed the link of an address.
    mutating func setConfirmed(_ isConfirmed: Bool, for address: Data) {
        guard let index = entries.firstIndex(where: { $0.link.address == address }) else { return }
        entries[index].isConfirmed = isConfirmed
    }
}

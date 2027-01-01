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
/// also after a restart. A link is sent again, with the same code, when iOS gave the app another
/// token and every `confirmationLifetime`, so that one the server lost comes back. While all this
/// allows a link, the engine also tells the server which of our messages need no alert. An answer
/// that is not known yet (the permission or the identity right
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
        case link(Data, NotificationDevice)

        /// The address the request is about.
        var address: Data {
            switch self {
            case .remove(let link): return link.address
            case .link(let address, _): return address
            }
        }

        /// Whether it is a removal. The server counts links and removals apart.
        var isRemoval: Bool {
            if case .remove = self { return true }
            return false
        }
    }

    /// The time before the first automatic retry, and the longest one; each retry in a row
    /// doubles it. A connection that returns and a return to the app try again at once.
    nonisolated static let firstRetryDelay: TimeInterval = 30
    nonisolated static let longestRetryDelay: TimeInterval = 3600
    /// How long a confirmation counts: seven days.
    nonisolated static let confirmationLifetime: TimeInterval = 7 * 24 * 3600

    /// What is saved on this device.
    private var record = InstantNotificationRecord()
    private var owner = Owner.unknown
    /// The last answer of the system; nil until it was read.
    public private(set) var permission: NotificationPermission?
    /// The addresses whose last request failed. They show as waiting until a request succeeds.
    private var troubled: Set<Data> = []
    /// How Apple reaches this device; nil until iOS said so.
    private var device: NotificationDevice?
    /// Asks iOS for the token (`useDevice` or `deviceUnavailable` answers).
    @ObservationIgnored private var askForDevice: (@MainActor () -> Void)?
    /// Whether iOS was asked in this run and did not fail since.
    @ObservationIgnored private var hasAskedForDevice = false
    /// The relay whose messages the server alerts for.
    public let relay: Data
    /// Whether a server is connected. Without one no link is tried: the server does not hear about the
    /// address, so there must be nothing to remove later either.
    private var isServerConnected = true
    /// The engine of the identity, which carries the requests.
    @ObservationIgnored private weak var engine: (any NotifierRequesting)?
    /// The engine that names messages without an alert, and the changes of that under way.
    @ObservationIgnored private weak var silentEngine: (any NotifierRequesting)?
    @ObservationIgnored private var silentChange: Task<Void, Never>?
    @ObservationIgnored private let service: (any InstantNotificationService)?
    @ObservationIgnored private let storage: InstantNotificationStorage
    @ObservationIgnored private let access: NotificationPermissionAccess
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private let now: @Sendable () -> Date
    /// Whether the file was read. Until then nothing is sent, and the file is not replaced
    /// without another attempt to read it.
    @ObservationIgnored private var isLoaded = false
    /// Whether the identity went before the file was read, so that the notice in it counts no more.
    @ObservationIgnored private var endsNotice = false
    /// The addresses to leave alone until the next reason to try again.
    @ObservationIgnored private var skipped: Set<Data> = []
    /// Until when the server wants no more links (false) or removals (true).
    @ObservationIgnored private var pauses: [Bool: Date] = [:]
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
    ///   - relay: The relay whose messages the server alerts for.
    ///   - sleep: Waits before a retry.
    ///   - now: The clock.
    public init(
        service: (any InstantNotificationService)?,
        storage: InstantNotificationStorage,
        permission: NotificationPermissionAccess,
        relay: Data = MagHopInbox.destination,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.service = service
        self.storage = storage
        access = permission
        self.relay = relay
        self.sleep = sleep
        self.now = now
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

    /// Where the link of the current address stands. A confirmation for another token counts no more:
    /// its alerts do not come here.
    public var registration: Registration {
        guard let address = wantedAddress else { return .inactive }
        guard let entry = entry(of: address), entry.isConfirmed else { return .waiting }
        return device == nil || entry.device == device?.fingerprint ? .active : .waiting
    }

    /// Whether the server may know the current address, so that deleting or replacing the
    /// identity also removes a link.
    public var isIdentityLinked: Bool {
        guard isAvailable, case .address(let address) = owner else { return false }
        return entry(of: address) != nil
    }

    /// Whether the removal of a link is under way and may still succeed: worth a little time when the
    /// app leaves the screen, since until then the server goes on alerting. Without an engine the
    /// removal has a connection of its own.
    public var isRemovingLink: Bool {
        guard worker != nil, engine == nil || isServerConnected else { return false }
        return missingSteps().contains { $0.isRemoval }
    }

    /// The one note under the switch.
    ///
    /// - Parameters:
    ///   - hasMagHopServer: Whether MagHop's server is in the server list.
    ///   - hasServer: Whether any server is. With a radio alone there is nothing to wait for: the note says
    ///     what the switch is for, and the screen offers MagHop's server.
    public func note(hasMagHopServer: Bool, hasServer: Bool = true) -> InstantNotificationNote {
        if permission == .denied, record.isNoticeCompleted { return .denied }
        guard case .address(let address) = owner else { return record.isEnabled ? .summary : .off }
        let isTroubled = troubled.contains(address) || !isServerConnected
        if !record.isEnabled {
            return isTroubled && entry(of: address) != nil ? .removing : .off
        }
        if hasServer, registration == .waiting, isTroubled { return .pending }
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

    /// A server is connected, for the first time or again: what waited or failed is tried now.
    public func connectionReturned() {
        guard isAvailable else { return }
        isServerConnected = true
        reconcile()
    }

    /// No server is connected, also while a radio is: links wait for the next connection.
    public func connectionLost() {
        guard isAvailable else { return }
        isServerConnected = false
    }

    /// The identity of this device was loaded, or took the place of another one. The links of
    /// every other address are removed; the new one gets its own.
    ///
    /// - Parameters:
    ///   - address: The address of the identity.
    ///   - engine: Its engine; nil while there is none yet.
    public func useIdentity(_ address: Data, engine: (any NotifierRequesting)? = nil) {
        guard isAvailable, owner != .address(address) || self.engine !== engine else { return }
        owner = .address(address)
        self.engine = engine
        reconcile()
    }

    /// Sets how iOS is asked for the token of the app. That happens once in every run, since iOS can
    /// give another one, but never before everything else a link needs is there; and again after
    /// it failed.
    public func requestDevice(with ask: @escaping @MainActor () -> Void) {
        guard isAvailable else { return }
        askForDevice = ask
        reconcile()
    }

    /// iOS gave the app its token.
    public func useDevice(_ device: NotificationDevice) {
        guard isAvailable, self.device != device else { return }
        self.device = device
        reconcile()
    }

    /// iOS could not give the app a token now, as without a network. It is asked again with the
    /// next reason to try, or after a while. A token from earlier in this run stays in use.
    public func deviceUnavailable() {
        guard isAvailable else { return }
        hasAskedForDevice = false
        guard device == nil, let address = wantedAddress else { return }
        troubled.insert(address)
        if worker == nil, retry == nil { planRetry() }
    }

    /// There is no identity: it was deleted, or there was never one. Its link is removed, and
    /// the notice comes again after the next setup, starting from the last value of the switch.
    public func useNoIdentity() {
        guard isAvailable, owner != .none else { return }
        owner = .none
        engine = nil
        endsNotice = true
        loadIfNeeded()
        endNotice()
        reconcile()
    }

    /// Forgets that the notice was left with Continue, once the file can be read: that was for an
    /// identity that is gone.
    private func endNotice() {
        guard endsNotice, isLoaded else { return }
        endsNotice = false
        guard record.isNoticeCompleted else { return }
        change { $0.isNoticeCompleted = false }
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

    /// Whether the server has to hear about a link: it never confirmed it, or for another token, or
    /// too long ago. A confirmation in the future comes from a wrong clock.
    private func needsConfirmation(_ entry: InstantNotificationRecord.Entry?, for device: NotificationDevice) -> Bool {
        guard let entry, entry.isConfirmed, entry.device == device.fingerprint, let confirmedAt = entry.confirmedAt else { return true }
        return !(0 ..< Self.confirmationLifetime).contains(now().timeIntervalSince(confirmedAt))
    }

    /// The next request, removals first; nil when the server knows all it should, or wants to be
    /// left alone now.
    private func nextStep() -> Step? {
        missingSteps().first { step in pauses[step.isRemoval].map { now() >= $0 } ?? true }
    }

    /// What the server should hear, whether it wants to or not: a removal and the link, as far as they
    /// are missing. `withSkipped` names those that just failed, too.
    private func missingSteps(withSkipped: Bool = false) -> [Step] {
        guard isAvailable, isLoaded else { return [] }
        let skipped = withSkipped ? [] : skipped
        var steps: [Step] = []
        if let entry = record.entries.first(where: { !skipped.contains($0.link.address) && isObsolete($0.link) }) {
            steps.append(.remove(entry.link))
        }
        if isServerConnected, let device, let address = wantedAddress, !skipped.contains(address),
           needsConfirmation(entry(of: address), for: device) {
            steps.append(.link(address, device))
        }
        return steps
    }

    /// Whether iOS refused a token that a link needs, and was not asked again yet.
    private var lacksDevice: Bool {
        wantedAddress != nil && device == nil && askForDevice != nil && !hasAskedForDevice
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
        updateSilentMessages()
        if wantedAddress != nil, !hasAskedForDevice, let askForDevice {
            hasAskedForDevice = true
            askForDevice()
        }
        guard worker == nil else { return }
        guard nextStep() != nil else {
            if !missingSteps().isEmpty { planRetry() }
            return
        }
        worker = Task { [weak self] in await self?.work() }
    }

    /// Lets the engine name our messages without an alert exactly while a link is wanted: with the
    /// switch off, or before Continue, the server hears nothing about them.
    private func updateSilentMessages() {
        let wanted = wantedAddress == nil ? nil : engine
        guard let service, wanted !== silentEngine else { return }
        let previous = silentEngine
        silentEngine = wanted
        silentChange = Task { [silentChange] in
            await silentChange?.value
            if let previous { await service.setSilentMessages(false, through: previous) }
            if let wanted { await service.setSilentMessages(true, through: wanted) }
        }
    }

    /// Waits until no request is under way, for tests.
    func settled() async {
        while let worker { await worker.value }
        await silentChange?.value
    }

    /// Whether a request still leads to the state that is asked for now.
    private func isWanted(_ step: Step) -> Bool {
        switch step {
        case .remove(let link): return isObsolete(link)
        case .link(let address, let device): return wantedAddress == address && self.device == device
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
                skipped.insert(step.address)
                switch error as? InstantNotificationError {
                case .notReady:
                    continue
                case .tryLater(let seconds):
                    pauses[step.isRemoval] = now().addingTimeInterval(seconds)
                default:
                    break
                }
                troubled.insert(step.address)
            }
        }
        worker = nil
        if !skipped.isEmpty || !missingSteps().isEmpty || lacksDevice { planRetry() }
    }

    /// Sends a request and saves what the server knows then. What it may know is saved before.
    private func perform(_ step: Step) async throws {
        guard let service else { return }
        let link: InstantNotificationLink
        var isNew = false
        switch step {
        case .remove(let removed):
            link = removed
            try save { $0.setConfirmed(false, for: link.address) }
        case .link(let address, let device):
            isNew = entry(of: address) == nil
            link = entry(of: address)?.link ?? InstantNotificationLink(address: address)
            try save {
                $0.insert(link)
                // Alerts for another token do not come here. A confirmation that is only old holds.
                if $0.entries.first(where: { $0.link == link })?.device != device.fingerprint {
                    $0.setConfirmed(false, for: address)
                }
            }
        }
        let engine = engine
        let request = Task {
            switch step {
            case .remove: try await service.removeLink(link, through: engine)
            case .link(_, let device): try await service.link(link, to: device, through: engine)
            }
        }
        current = (step, request)
        defer { current = nil }
        do {
            try await request.value
        } catch InstantNotificationError.notReady where isNew {
            // The server never heard about this address: nothing is left to remove.
            change { $0.entries.removeAll { $0.link == link } }
            throw InstantNotificationError.notReady
        } catch InstantNotificationError.notSent where isNew {
            change { $0.entries.removeAll { $0.link == link } }
            throw InstantNotificationError.notSent
        }
        change {
            switch step {
            case .remove: $0.entries.removeAll { $0.link == link }
            case .link(let address, let device): $0.confirm(address, for: device, at: now())
            }
        }
    }

    /// Tries the failed requests again after a while, quietly, and not before the server wants to
    /// hear one of them.
    private func planRetry() {
        let pause = missingSteps(withSkipped: true).map { pauses[$0.isRemoval]?.timeIntervalSince(now()) ?? 0 }.min() ?? 0
        let delay = max(retryDelay, pause)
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
        endNotice()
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

    /// Notes that the server confirmed the link of an address for a device.
    mutating func confirm(_ address: Data, for device: NotificationDevice, at date: Date) {
        guard let index = entries.firstIndex(where: { $0.link.address == address }) else { return }
        entries[index].isConfirmed = true
        entries[index].confirmedAt = date
        entries[index].device = device.fingerprint
    }
}

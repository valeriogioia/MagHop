// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The owner's choice of offline inbox relay (RM-060): Settings › Connection › Offline delivery
/// and the Offline delivery row of Connection show the same preference, kept per identity on
/// this device (`relay-choice.json`). The engine gets it with `RelayChoosing` before every start
/// and after every change.
extension MessengerModel {
    // MARK: - State

    /// The choice as the engine takes it.
    public var relayPreference: RelayPreference {
        relayChoice.preference
    }

    /// Off, Automatic or Manual, as Offline delivery shows it.
    public var relaySelectionMode: RelaySelectionMode {
        relayChoice.mode
    }

    /// Whether relays are used at all: false in Off, where nothing is checked or stored.
    public var usesRelays: Bool {
        relayChoice.mode != .off
    }

    /// Whether a relay could be used at all: relays are in use and a server is saved. By radio no relay is
    /// used, so without a server nothing is checked, and no screen offers a check or promises a relay.
    public var canUseRelays: Bool {
        usesRelays && !settings.servers.isEmpty
    }

    /// The relay the engine selected, unless no server is saved that could reach it.
    public var usableRelay: RelaySelection? {
        settings.servers.isEmpty ? nil : relay
    }

    /// Whether Offline delivery has to say that it needs a server.
    public var offlineDeliveryNeedsServer: Bool {
        usesRelays && settings.servers.isEmpty
    }

    /// Whether Automatic prefers the MagHop inbox (Prefer MagHop inboxes). Kept in every mode.
    public var prefersMagHopInboxes: Bool {
        relayChoice.prefersMagHopInboxes
    }

    /// Whether Automatic prefers the MagHop inbox and no check of that inbox ended since `start`,
    /// so a background refresh gives it a moment to be found (see `BackgroundRefresh`).
    public func awaitsPreferredInboxCheck(since start: Date) -> Bool {
        guard relayChoice.preference == .automatic(prefersMagHopInboxes: true) else { return false }
        return magHopInboxCheckEndedAt.map { $0 < start } ?? true
    }

    /// The previous relay whose old messages are still collected at `now`, if any.
    public func previousRelay(now: Date) -> PreviousRelayCollection? {
        relayChoice.previous.flatMap { $0.isActive(at: now) ? $0 : nil }
    }

    /// The name of the relay the owner chose, for the notes that name it; nil in Off and Automatic.
    public var chosenRelayName: String? {
        relayChoice.specific.map { relaySummary($0).displayName }
    }

    /// The relay in use: the chosen one, else the one the engine selected; nil in Off. Without a server
    /// only the choice is left.
    public var currentRelayDestination: Data? {
        guard usesRelays else { return nil }
        return relayChoice.specific ?? usableRelay?.destination
    }

    /// What is known about one relay: its latest announce and this device's observations.
    public func relaySummary(_ destination: Data) -> RelaySummary {
        let stored = store.relays.first { $0.destination == destination }
        let observed = relayChoice.observations(of: destination)
        var summary = RelaySummary(
            destination: destination,
            name: stored?.name,
            heardAt: stored?.heardAt,
            hops: stored?.hops,
            stampCost: stored?.stampCost,
            transferLimit: stored?.transferLimit,
            isEnabled: stored?.isEnabled,
            lastSuccessfulCheck: observed?.lastSuccessfulCheck,
            lastDeposit: observed?.lastDeposit
        )
        // The selection the engine reports carries the announced limit of the relay in use.
        if let relay, relay.destination == destination {
            summary.name = summary.name ?? relay.name
            summary.hops = summary.hops ?? relay.hops
            summary.transferLimit = summary.transferLimit ?? relay.transferLimit
        }
        return summary
    }

    /// The heard relays in the engine's order, the current one first (see
    /// `RelayPresentation.engineOrder`).
    public func heardRelays(now: Date) -> [RelaySummary] {
        let summaries = store.relays.map { relaySummary($0.destination) }
        return RelayPresentation.engineOrder(summaries, current: currentRelayDestination, now: now)
    }

    /// The Offline delivery row of Settings and Connection: "Automatic · North Ridge",
    /// "Manual · Relay not responding", "Automatic · No relay available", or "Off".
    public func offlineDeliverySummary(now: Date) -> String {
        guard usesRelays else { return "Off" }
        let mode = relayChoice.specific == nil ? "Automatic" : "Manual"
        let status: String
        if connection != .connected, settings.connectionEnabled == false {
            status = "Disconnected"
        } else if settings.servers.isEmpty {
            // Relays are used over servers only.
            status = "No relay available"
        } else if let notice = relayNotice(now: now) {
            status = notice.title
        } else if let current = currentRelayDestination {
            status = relaySummary(current).displayName
        } else {
            status = "No relay available"
        }
        return "\(mode) · \(status)"
    }

    /// The problem of the chosen relay to show in Offline delivery, if any; nil in Automatic.
    public func relayNotice(now: Date) -> RelayNotice? {
        // Without a server nothing is asked of the relay: the screen says so instead.
        guard let chosen = relayChoice.specific, !settings.servers.isEmpty else { return nil }
        let summary = relaySummary(chosen)
        guard summary.isHeard else {
            var stillWaiting = false
            if case .relayNotFound = inboxSync { stillWaiting = true }
            return .notHeardYet(
                isConnected: connection == .connected, stillWaiting: stillWaiting, isContactAddress: isContactAddress(chosen)
            )
        }
        switch inboxSync {
        case .relayUnreachable(let retryAt):
            return .notResponding(nextCheck: retryAt)
        case .failed(.unreachable), .failed(.interrupted):
            return .notResponding(nextCheck: nil)
        default:
            break
        }
        if summary.exceedsStampBudget(), let cost = summary.stampCost {
            return .stampCostTooHigh(cost: cost)
        }
        if let limit = summary.transferLimit, let oversized = oversizedPendingMessage(limitKilobytes: limit) {
            return .messageTooLarge(bytes: oversized.size, limitKilobytes: limit, peer: oversized.peer, messageID: oversized.id)
        }
        if summary.lastDeposit?.accepted == false {
            return .depositRefused
        }
        return nil
    }

    /// The first message still being sent whose encoded size exceeds a relay limit.
    private func oversizedPendingMessage(limitKilobytes: Int64) -> (id: UUID, peer: Data, size: Int)? {
        let selection = RelaySelection(destination: Data(), name: nil, hops: 0, transferLimit: limitKilobytes)
        for peer in peers where peer.hasConversation {
            for message in messages(with: peer.destination) where message.direction == .outbound {
                guard message.delivery?.isInProgress == true, message.sendsDirectly != true, let size = message.encodedSize else { continue }
                if !selection.accepts(depositLength: MessageSizing.depositLength(packedLength: size)) {
                    return (message.id, message.peer, size)
                }
            }
        }
        return nil
    }

    /// The explanation of the Chats recovery line, naming the chosen relay: "Home Relay didn’t
    /// answer. Next check at 09:49. You can still chat directly."; nil keeps the general copy
    /// (Automatic, or a line that is not about the relay).
    public func chosenRelayInboxDetail(_ line: InboxSyncLine, now: Date) -> String? {
        guard let chosen = relayChoice.specific else { return nil }
        let name = relaySummary(chosen).displayName
        switch line {
        case .unreachable(let retryAt, _):
            let when = retryAt <= now
                ? "Checking again shortly."
                : "Next check at \(retryAt.formatted(date: .omitted, time: .shortened))."
            return "\(name) didn’t answer. \(when) You can still chat directly."
        case .unavailable:
            return "\(name) hasn’t been heard yet. You can still chat directly."
        case .lookingForRelay:
            return "Looking for \(name) through your connected servers… You can still chat directly."
        case .relayNotFound(let at, _):
            if isContactAddress(chosen) {
                return RelayPresentation.contactAddress
            }
            return InboxSyncLine.relayNotFoundDetail(name: name, at: at)
        case .interrupted(.interrupted, _):
            return "\(name) stopped responding. Saved messages are safe on this device."
        default:
            return nil
        }
    }

    /// Whether `destination` is known as a contact's address (`lxmf.delivery`): a saved contact,
    /// a heard peer, or our own. A relay chosen by such an address can never answer as a relay.
    func isContactAddress(_ destination: Data) -> Bool {
        destination == ownDestination || savedContacts.contains(destination) || store.peer(destination) != nil
    }

    // MARK: - Address entry

    /// Checks a typed, pasted or scanned relay address: exactly 32 hexadecimal digits after
    /// trimming the outer whitespace, in either case, and not our own address, a saved contact
    /// or a peer heard as a contact (`lxmf.delivery`), which look alike.
    public func checkRelayAddress(_ text: String) -> RelayAddressCheck {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return .empty }
        guard trimmed.count == 32, trimmed.allSatisfy(\.isHexDigit), let destination = Data(hex: trimmed),
              destination.count == RNSHash.truncatedLength else {
            return .invalid(RelayPresentation.malformedAddress)
        }
        if isContactAddress(destination) {
            return .invalid(RelayPresentation.contactAddress)
        }
        return .valid(destination)
    }

    /// The address in a scanned QR code: the whole payload, or the address of an `lxm://` or
    /// `lxmf@` link; nil when the code holds something else.
    public static func relayAddress(inScannedPayload payload: String) -> String? {
        var text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["lxm://", "lxmf://", "lxmf@", "lxmf:"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if let separator = text.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == ":" }) {
            text = String(text[..<separator])
        }
        return text.count == 32 && text.allSatisfy(\.isHexDigit) ? text : nil
    }

    // MARK: - Changes

    /// Turns relay selection Off, at once: no relay is checked, the previous one included, and
    /// nothing new is stored on one. Messages still being sent go on directly, until their
    /// deadline, without the relay problems shown so far. Accepted messages keep their receipts.
    public func turnOffOfflineDelivery() async {
        guard usesRelays else { return }
        var record = relayChoice
        record.isOff = true
        record.specific = nil
        record.previous = nil
        relay = nil
        clearInboxSync()
        // While connected the engine reports what becomes of the deposits in progress.
        for peer in store.clearPendingRelayFailures(includingDeposits: connection != .connected) {
            reloadConversation(peer)
        }
        await saveRelayChoice(record)
        announce("Offline delivery off. Direct messages still work.")
    }

    /// Turns Prefer MagHop inboxes on or off. In Automatic the relay is chosen again at once,
    /// and a different one is announced once.
    public func setPrefersMagHopInboxes(_ prefers: Bool) async {
        guard prefers != relayChoice.prefersMagHopInboxes else { return }
        var record = relayChoice
        record.prefersMagHopInboxes = prefers
        if record.mode == .automatic {
            relayChangeAnnouncedUntil = now().addingTimeInterval(Self.relayChangeAnnouncementWindow)
        }
        await saveRelayChoice(record)
    }

    /// How long after a change of Prefer MagHop inboxes a new relay is announced, in seconds.
    static let relayChangeAnnouncementWindow: TimeInterval = 10

    /// Takes the relay the engine selected, and announces it when it follows from a change of
    /// Prefer MagHop inboxes. In Off there is none.
    func takeSelectedRelay(_ selection: RelaySelection?) {
        let earlier = relay?.destination
        relay = usesRelays ? selection : nil
        settleForKnownRelay()
        guard let destination = relay?.destination, destination != earlier, let until = relayChangeAnnouncedUntil else { return }
        relayChangeAnnouncedUntil = nil
        if now() < until, relayChoice.mode == .automatic {
            announce("Current relay, \(relaySummary(destination).displayName).")
        }
    }

    /// The status to record for one of our messages: in Off a relay problem reported before the
    /// change means only that the message is still being tried directly.
    func withoutRelayFailure(_ status: OutboundStatus) -> OutboundStatus {
        guard !usesRelays else { return status }
        switch status {
        case .retrying, .storageUnconfirmed: return .retrying(.recipientUnreachable)
        default: return status
        }
    }

    /// Chooses a specific relay (Manual). With `collectPrevious`, the relay in use until now keeps being
    /// checked for old incoming messages for 24 hours; an earlier exception ends either way.
    /// Pending messages keep their deadlines; accepted messages are never deposited again.
    public func chooseRelay(_ destination: Data, collectPrevious: Bool) async {
        guard destination.count == RNSHash.truncatedLength, destination != relayChoice.specific else { return }
        var record = relayChoice
        record.previous = previousCollection(replacing: currentRelayDestination, with: destination, keep: collectPrevious)
        record.specific = destination
        record.isOff = false
        await saveRelayChoice(record)
        announce("\(relaySummary(destination).displayName) selected.")
    }

    /// Returns to Automatic, from Off at once and from Manual after a confirmation. With `collectPrevious`, the relay chosen until now keeps being
    /// checked for old incoming messages for 24 hours; Automatic may select it again, which
    /// does not add checks.
    public func useAutomaticRelay(collectPrevious: Bool) async {
        guard relayChoice.mode != .automatic else { return }
        var record = relayChoice
        record.previous = previousCollection(replacing: relayChoice.specific, with: nil, keep: collectPrevious)
        record.specific = nil
        record.isOff = false
        await saveRelayChoice(record)
        announce("Automatic relay selection enabled.")
    }

    /// Stops checking the previous relay at once, without changing the current choice or
    /// removing any message.
    public func stopPreviousRelayCollection() async {
        guard relayChoice.previous != nil else { return }
        var record = relayChoice
        record.previous = nil
        await saveRelayChoice(record)
    }

    /// The previous relay exception after a switch away from `old`: 24 elapsed hours from now,
    /// when asked for and `old` is a different relay; never an extension of an earlier one.
    private func previousCollection(replacing old: Data?, with new: Data?, keep: Bool) -> PreviousRelayCollection? {
        guard keep, let old, old != new else { return nil }
        return PreviousRelayCollection(destination: old, until: now().addingTimeInterval(PreviousRelayCollection.duration))
    }

    /// Saves a new choice at once, then hands it to the engine.
    private func saveRelayChoice(_ record: RelayChoiceRecord) async {
        relayChoice = record
        store.updateRelayChoice(record)
        saveNow()
        await pushRelayChoice(always: true)
    }

    /// Hands the saved choice to an engine that supports `RelayChoosing`; an expired previous
    /// relay is dropped first.
    ///
    /// - Parameter always: Whether to hand over the standard choice without a previous relay
    ///   too, which a new engine already uses; true after a change.
    func pushRelayChoice(always: Bool = false) async {
        dropExpiredPreviousRelay()
        guard always || relayChoice.preference != .standard || relayChoice.previous != nil else { return }
        guard let engine = engine as? any RelayChoosing else { return }
        await engine.setRelayChoice(relayChoice.preference, previous: relayChoice.previous)
    }

    /// Forgets a previous relay whose window has ended.
    private func dropExpiredPreviousRelay() {
        guard let previous = relayChoice.previous, !previous.isActive(at: now()) else { return }
        var record = relayChoice
        record.previous = nil
        relayChoice = record
        store.updateRelayChoice(record)
        scheduleSave()
    }

    // MARK: - Events

    /// Records the engine's observations of relays. Returns whether the event was handled.
    func handleRelayChoiceEvent(_ event: MessengerEvent) -> Bool {
        guard case .relayActivity(let activity) = event else { return false }
        if activity.node == MagHopInbox.destination, activity.kind == .checkSucceeded || activity.kind == .checkFailed {
            magHopInboxCheckEndedAt = activity.at
        }
        if activity.kind == .checkSucceeded, activity.node == instantNotifications?.relay {
            // MagHop's server alerts for this relay only, and nothing waits there anymore.
            reactionNotifier?.removeServerAlert()
        }
        var record = relayChoice
        record.record(activity)
        if let previous = record.previous, !previous.isActive(at: now()) {
            record.previous = nil
        }
        guard record != relayChoice else { return true }
        relayChoice = record
        store.updateRelayChoice(record)
        scheduleSave()
        return true
    }
}

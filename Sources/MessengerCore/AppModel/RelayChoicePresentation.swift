// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the relay screens know about one propagation node (`mvp-offline-relay-*` boards): its
/// announce, if heard, and this device's own observations, kept apart.
public struct RelaySummary: Equatable, Identifiable, Sendable {
    /// The relay's `lxmf.propagation` destination hash.
    public var destination: Data
    /// The name it announced, if any.
    public var name: String?
    /// When its latest announce was heard; nil when never heard.
    public var heardAt: Date?
    /// Hops to it, from its latest announce; nil when never heard.
    public var hops: Int?
    /// The stamp cost it announced; nil when unknown.
    public var stampCost: Double?
    /// The largest message it stores, in kilobytes; nil when unknown.
    public var transferLimit: Int64?
    /// Whether it accepts messages from clients; nil when unknown.
    public var isEnabled: Bool?
    /// When an inbox check of it last completed.
    public var lastSuccessfulCheck: Date?
    /// The latest deposit on it.
    public var lastDeposit: RelayDepositOutcome?

    /// Creates a summary.
    public init(
        destination: Data, name: String? = nil, heardAt: Date? = nil, hops: Int? = nil, stampCost: Double? = nil,
        transferLimit: Int64? = nil, isEnabled: Bool? = nil, lastSuccessfulCheck: Date? = nil, lastDeposit: RelayDepositOutcome? = nil
    ) {
        self.destination = destination
        self.name = name
        self.heardAt = heardAt
        self.hops = hops
        self.stampCost = stampCost
        self.transferLimit = transferLimit
        self.isEnabled = isEnabled
        self.lastSuccessfulCheck = lastSuccessfulCheck
        self.lastDeposit = lastDeposit
    }

    /// The destination hash, which identifies the relay.
    public var id: Data {
        destination
    }

    /// Whether an announce of the relay was heard.
    public var isHeard: Bool {
        heardAt != nil
    }

    /// Whether this is the MagHop inbox, by its exact address.
    public var isMagHopInbox: Bool {
        destination == MagHopInbox.destination
    }

    /// The trimmed announced name, or nil when it has none. The MagHop inbox always has its own
    /// name, whatever it announces.
    public var trimmedName: String? {
        if isMagHopInbox { return MagHopInbox.name }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The name shown in titles and rows: the announced name, else "Relay · af21a5".
    public var displayName: String {
        trimmedName ?? "Relay · \(String(destination.hex.suffix(6)))"
    }

    /// The name in the list of heard relays: the announced name, else "Unnamed relay".
    public var listName: String {
        trimmedName ?? "Unnamed relay"
    }

    /// Whether the relay asks for more work per message than the app spends.
    public func exceedsStampBudget(_ budget: Double = PropagationNodeSelector.Configuration().maximumStampCost) -> Bool {
        guard let stampCost else { return false }
        return !stampCost.isFinite || stampCost > budget
    }
}

/// Texts and orderings of the relay screens, in one place so that tests check them.
public enum RelayPresentation {
    /// The lede of Offline delivery.
    public static let lede = "A relay holds encrypted messages while you’re offline."
    /// What replaces it while no server is saved: relays are used over servers only, not by radio.
    public static let needsServer = "Offline delivery needs a server."
    /// The note under LoRa radio where the first connection is chosen.
    public static let radioNote = "Large files may not send. \(needsServer)"
    /// The privacy note under Offline delivery, except in Off.
    public static let privacy = "The relay sees check times, deposit times and message sizes. Messages stay end-to-end encrypted."
    /// The hint under Relay selection in Off.
    public static let offHint = "Direct messages still work. MagHop won’t check relays or store new messages on them."
        + " Messages already on a relay stay there."
    /// The hint under Relay selection in Manual.
    public static let manualHint = "New offline messages use only this relay."
    /// The hint under Prefer MagHop inboxes while it is on.
    public static let preferHint = "Try MagHop inboxes first. If none are available, use another compatible relay."
    /// The hint under Prefer MagHop inboxes while another relay is in use in its place. The
    /// inbox may have failed a while ago or never been heard, so the text does not say why.
    public static let fallbackHint = "MagHop is using another relay for now. It will switch to the MagHop inbox when it’s available."
    /// The hint under Prefer MagHop inboxes while it is off.
    public static let anyRelayHint = "MagHop chooses from all compatible relays, including MagHop inboxes."

    /// The texts of the iPad and Mac panes: under the relay in use, in place of the relay in
    /// Off, under the switch while it is off, and the closing notes with a relay and in Off.
    public static let paneLede = "MagHop tries direct delivery first. A relay can hold encrypted messages while you or a contact are away."
    public static let offTitle = "Direct delivery only"
    public static let offDetail = "Direct messages still work. MagHop won’t check relays or store new messages on them."
    public static let paneAnyRelayHint = "MagHop can use any compatible relay."
    public static let paneNote = "The operator can see when you check and the timing and size of stored messages. Your choice applies to this device."
    public static let paneOffNote = "Messages already stored on relays stay there. This setting applies to this device."

    /// "Off", "Automatic" or "Manual".
    public static func modeTitle(_ mode: RelaySelectionMode) -> String {
        switch mode {
        case .off: return "Off"
        case .automatic: return "Automatic"
        case .manual: return "Manual"
        }
    }

    /// What a mode does, under its title in the iPad and Mac panes.
    public static func modeDetail(_ mode: RelaySelectionMode) -> String {
        switch mode {
        case .off: return "Use direct delivery only."
        case .automatic: return "Let MagHop choose a relay."
        case .manual: return "Use only the relay you choose."
        }
    }

    /// The explanation of Use Automatic?, for the state of Prefer MagHop inboxes.
    public static func automaticExplanation(prefersMagHopInboxes: Bool) -> String {
        prefersMagHopInboxes
            ? "MagHop will try the MagHop inbox first. If unavailable, it can use another compatible relay."
            : "MagHop will choose from all compatible relays. It may choose the same one again."
    }

    /// The hint under Prefer MagHop inboxes for the switch and the relay in use, if any.
    public static func preferenceHint(prefersMagHopInboxes: Bool, current: Data?) -> String {
        guard prefersMagHopInboxes else { return anyRelayHint }
        guard let current, current != MagHopInbox.destination else { return preferHint }
        return fallbackHint
    }

    /// The error of an entry that is not 32 hexadecimal digits.
    public static let malformedAddress = "Enter all 32 hexadecimal digits. Use 0–9 and A–F."
    /// The error of an entry that is a contact's address or our own.
    public static let contactAddress = "This is a contact address. Enter a relay address instead."

    /// "9a0c36…ee71": the first six and the last four digits; "68ad…128c" for the MagHop inbox.
    public static func shortAddress(_ destination: Data) -> String {
        let hex = destination.hex
        guard hex.count > 10 else { return hex }
        return "\(hex.prefix(destination == MagHopInbox.destination ? 4 : 6))…\(hex.suffix(4))"
    }

    /// The address as VoiceOver reads it: digits one by one, in groups of four.
    public static func spokenAddress(_ destination: Data) -> String {
        let hex = Array(destination.hex)
        return stride(from: 0, to: hex.count, by: 4).map { start in
            hex[start ..< min(start + 4, hex.count)].map(String.init).joined(separator: " ")
        }.joined(separator: ", ")
    }

    /// "1 min ago", "28 min ago", "5 h ago", "Yesterday", or the date; "Not heard yet" for nil.
    public static func lastHeard(_ date: Date?, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return "Not heard yet" }
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600)) h ago" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    /// "1 hop", "4 hops", or "No known path".
    public static func path(_ hops: Int?) -> String {
        guard let hops, hops >= 0 else { return "No known path" }
        return hops == 1 ? "1 hop" : "\(hops) hops"
    }

    /// "Today at 09:40", or "None yet".
    public static func lastCheck(_ date: Date?, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return "None yet" }
        return MessageInfo.describeRelative(date, now: now, calendar: calendar, locale: locale)
    }

    /// "Accepted at 09:36", "Refused at 09:12", or "None yet"; with the day when not today.
    public static func lastDeposit(
        _ outcome: RelayDepositOutcome?, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        guard let outcome else { return "None yet" }
        let verb = outcome.accepted ? "Accepted" : "Refused"
        let time = outcome.at.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        )
        if calendar.isDate(outcome.at, inSameDayAs: now) {
            return "\(verb) at \(time)"
        }
        let day = outcome.at.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        )
        return "\(verb) \(day) at \(time)"
    }

    /// The deposit result in the list of heard relays: as `lastDeposit`, or "No deposits".
    public static func listDeposit(_ outcome: RelayDepositOutcome?, now: Date) -> String {
        outcome == nil ? "No deposits" : lastDeposit(outcome, now: now)
    }

    /// "256 KB", or "Unknown".
    public static func limit(_ kilobytes: Int64?) -> String {
        guard let kilobytes, kilobytes > 0 else { return "Unknown" }
        return AttachmentSizeText.limit(kilobytes: kilobytes)
    }

    /// "8", "22.5", or "Unknown".
    public static func stampCost(_ cost: Double?) -> String {
        guard let cost, cost.isFinite else { return "Unknown" }
        if cost == cost.rounded() { return String(Int(cost)) }
        return String(format: "%.1f", cost)
    }

    /// The heard relays in the engine's order: the current one first, then the relays the
    /// engine may use, ranked as `PropagationNodeSelector` ranks them (fresh before stale, then
    /// fewest hops, lowest stamp cost, and address), then the others, most recently heard first.
    ///
    /// - Parameters:
    ///   - relays: The relays heard.
    ///   - current: The relay in use, if any.
    ///   - now: The current time.
    ///   - configuration: The selection rule.
    public static func engineOrder(
        _ relays: [RelaySummary], current: Data?, now: Date,
        configuration: PropagationNodeSelector.Configuration = PropagationNodeSelector.Configuration()
    ) -> [RelaySummary] {
        func isEligible(_ relay: RelaySummary) -> Bool {
            guard let heardAt = relay.heardAt, now.timeIntervalSince(heardAt) <= configuration.maximumAge else { return false }
            return relay.isEnabled != false && !relay.exceedsStampBudget(configuration.maximumStampCost)
        }
        func isFresh(_ relay: RelaySummary) -> Bool {
            relay.heardAt.map { now.timeIntervalSince($0) <= configuration.freshnessWindow } ?? false
        }
        let eligible = relays.filter(isEligible).sorted { first, second in
            let a = (isFresh(first) ? 0 : 1, first.hops ?? Int.max, first.stampCost ?? .infinity)
            let b = (isFresh(second) ? 0 : 1, second.hops ?? Int.max, second.stampCost ?? .infinity)
            if a != b { return a < b }
            return first.destination.lexicographicallyPrecedes(second.destination)
        }
        let others = relays.filter { !isEligible($0) }.sorted { ($0.heardAt ?? .distantPast) > ($1.heardAt ?? .distantPast) }
        var ordered = eligible + others
        if let current, let index = ordered.firstIndex(where: { $0.destination == current }) {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        return ordered
    }
}

/// The result of checking a typed, pasted or scanned relay address.
public enum RelayAddressCheck: Equatable, Sendable {
    /// Nothing entered yet.
    case empty
    /// A well-formed propagation address that is not a known contact.
    case valid(Data)
    /// The entry is not exactly 32 hexadecimal digits, or is a contact's address; the text says
    /// why.
    case invalid(String)

    /// The destination of a valid entry.
    public var destination: Data? {
        if case .valid(let destination) = self { return destination }
        return nil
    }

    /// The error text of an invalid entry.
    public var error: String? {
        if case .invalid(let text) = self { return text }
        return nil
    }
}

/// The problem Offline delivery shows for the chosen relay (`mvp-offline-problems-*` and
/// `mvp-offline-address-*` boards).
public enum RelayNotice: Equatable, Sendable {
    /// The chosen address has no announce or path yet. `stillWaiting` after Try again found no
    /// path; `isContactAddress` when the address is known as a contact's, not a relay's.
    case notHeardYet(isConnected: Bool, stillWaiting: Bool = false, isContactAddress: Bool = false)
    /// The chosen relay did not answer the inbox check; next check at `nextCheck` when known.
    case notResponding(nextCheck: Date?)
    /// The chosen relay asks for more work per message than the app spends.
    case stampCostTooHigh(cost: Double)
    /// A pending message of `bytes` encoded bytes exceeds the relay's announced limit.
    case messageTooLarge(bytes: Int, limitKilobytes: Int64, peer: Data, messageID: UUID)
    /// The chosen relay refused the last deposit.
    case depositRefused

    /// The headline.
    public var title: String {
        switch self {
        case .notHeardYet: return "Not heard yet"
        case .notResponding: return "Relay not responding"
        case .stampCostTooHigh: return "Stamp cost too high"
        case .messageTooLarge: return "Message too large"
        case .depositRefused: return "Message refused"
        }
    }

    /// The explanation at `now`.
    public func detail(now: Date) -> String {
        switch self {
        case .notHeardYet(let isConnected, let stillWaiting, let isContactAddress):
            if isContactAddress {
                return RelayPresentation.contactAddress
            }
            if !isConnected {
                return "Connect to a server to look for a path."
            }
            return stillWaiting
                ? "Still waiting for a path. Offline messages will wait."
                : "Waiting for a path through your connected servers. Offline messages will wait."
        case .notResponding(let nextCheck):
            let when: String
            if let nextCheck, nextCheck > now {
                when = "Next check at \(nextCheck.formatted(date: .omitted, time: .shortened))."
            } else {
                when = "Checking again shortly."
            }
            return "Offline messages will wait. \(when) You can still chat directly."
        case .stampCostTooHigh(let cost):
            return "Stamp cost \(RelayPresentation.stampCost(cost)) exceeds MagHop’s limit."
                + " Try a relay with a lower cost or wait for a direct link."
        case .messageTooLarge(let bytes, let limit, _, _):
            return "This message is \(AttachmentSizeText.amount(bytes)). The relay accepts up to"
                + " \(AttachmentSizeText.limit(kilobytes: limit)). Use a smaller photo or send directly."
        case .depositRefused:
            return "The relay declined the last deposit. Incoming messages can still arrive."
        }
    }
}

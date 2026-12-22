// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

// The owner's choice of offline inbox relay (RM-060): Off, Automatic, or Manual with one
// propagation node that is used strictly for both deposits and inbox checks. The app keeps the
// choice per identity on this device (`RelayChoiceRecord` in `relay-choice.json`) and hands it
// to an engine that supports `RelayChoosing` before every start. Nothing here changes the wire
// format.

/// The MagHop inbox: the relay that Automatic prefers with **Prefer MagHop inboxes** on.
public enum MagHopInbox {
    /// Its `lxmf.propagation` destination. The relay is recognized by this exact address only,
    /// never by the name it announces.
    public static let destination = Data(hex: "68adfe8c7327a97e2db941af5e0a128c")!
    /// The name the screens show for that address.
    public static let name = "MagHop inbox"
}

/// Relay selection as the screens offer it.
public enum RelaySelectionMode: Equatable, Hashable, Sendable {
    /// Direct delivery only.
    case off
    /// MagHop chooses the relay (the default).
    case automatic
    /// Only the relay the owner confirmed.
    case manual
}

/// Which propagation node holds this device's offline messages.
public enum RelayPreference: Equatable, Hashable, Sendable {
    /// No relay at all: no new deposit, and no check of any relay, the previous one included.
    /// Messages go directly only, within their usual deadline.
    case off
    /// The engine ranks the heard relays and tries others on failure. With
    /// `prefersMagHopInboxes`, the MagHop inbox comes first whenever it is eligible.
    case automatic(prefersMagHopInboxes: Bool)
    /// Only this `lxmf.propagation` destination (16 bytes) takes deposits and inbox checks.
    /// On failure the engine keeps trying it and never falls back to another operator.
    case specific(Data)

    /// What a new identity, and an engine that was told nothing, use: Automatic with the
    /// MagHop inbox preferred.
    public static let standard = RelayPreference.automatic(prefersMagHopInboxes: true)

    /// The chosen destination, or nil in Off and Automatic.
    public var specificDestination: Data? {
        if case .specific(let destination) = self {
            return destination
        }
        return nil
    }
}

/// The temporary exception after a change of relay: the previous destination is checked for
/// incoming messages only, until an absolute deadline that never moves.
public struct PreviousRelayCollection: Codable, Equatable, Hashable, Sendable {
    /// How long old messages are collected after a switch: 24 elapsed hours.
    public static let duration: TimeInterval = 24 * 3600

    /// The previous relay's `lxmf.propagation` destination hash (16 bytes).
    public var destination: Data
    /// When the collection ends, by the system clock. Never extended.
    public var until: Date

    /// Creates the exception.
    ///
    /// - Parameters:
    ///   - destination: The previous relay's destination hash.
    ///   - until: The absolute end of the collection window.
    public init(destination: Data, until: Date) {
        self.destination = destination
        self.until = until
    }

    /// Whether the window is still open at `time`.
    public func isActive(at time: Date) -> Bool {
        time < until
    }
}

/// One observation of a relay by the engine: an inbox check or a deposit and its result.
public struct RelayActivity: Equatable, Sendable {
    /// What happened.
    public enum Kind: String, Codable, Equatable, Sendable {
        /// An inbox check of the relay completed.
        case checkSucceeded
        /// The relay did not answer an inbox check, or stopped during it.
        case checkFailed
        /// The relay confirmed storing one of our messages.
        case depositAccepted
        /// The relay refused one of our deposits.
        case depositRefused
    }

    /// The relay's `lxmf.propagation` destination hash.
    public var node: Data
    /// What happened.
    public var kind: Kind
    /// When it happened.
    public var at: Date
    /// Whether this was a check of the previous relay during its collection window.
    public var isPreviousRelay: Bool

    /// Creates an observation.
    public init(node: Data, kind: Kind, at: Date, isPreviousRelay: Bool = false) {
        self.node = node
        self.kind = kind
        self.at = at
        self.isPreviousRelay = isPreviousRelay
    }
}

/// An engine that follows the owner's choice of relay.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, the app model hands it the
/// saved choice before every start and after every change. In Off the engine uses no relay: it
/// takes back the deposits that did not leave yet, ends every check at once, and keeps trying
/// the pending messages directly, reporting `.retrying(.recipientUnreachable)` and never a relay
/// failure. With a specific relay the engine
/// deposits on and checks only that destination; the direct route still runs first, pending
/// messages keep their deadlines, and a check the user asks for is one check of that relay.
/// With a previous relay, the engine also checks it for incoming messages only after automatic
/// checks of the current one, until its deadline. An engine that conforms reports
/// `MessengerEvent.relayActivity` for its checks and deposits.
public protocol RelayChoosing: MessengerEngine {
    /// Uses `preference` from now on, and collects old messages from `previous` until its
    /// deadline. A previous relay that is expired, or the chosen relay itself, is ignored.
    /// An unknown chosen relay is looked for with a path request through connected servers.
    func setRelayChoice(_ preference: RelayPreference, previous: PreviousRelayCollection?) async
}

extension LXMFMessengerEngine: RelayChoosing {
    /// Follows the owner's choice of relay (see `RelayChoosing`).
    public func setRelayChoice(_ preference: RelayPreference, previous: PreviousRelayCollection?) async {
        await core.setRelayChoice(preference, previous: previous)
    }
}

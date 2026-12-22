// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The result of the latest deposit on one relay.
public struct RelayDepositOutcome: Codable, Equatable, Sendable {
    /// Whether the relay confirmed storing the message; false when it refused it.
    public var accepted: Bool
    /// When the relay answered.
    public var at: Date

    /// Creates an outcome.
    public init(accepted: Bool, at: Date) {
        self.accepted = accepted
        self.at = at
    }
}

/// What this device observed of one relay: independent of its announces.
public struct RelayObservations: Codable, Equatable, Sendable {
    /// The relay's `lxmf.propagation` destination hash.
    public var destination: Data
    /// When an inbox check of the relay last completed.
    public var lastSuccessfulCheck: Date?
    /// The latest deposit on the relay and its result.
    public var lastDeposit: RelayDepositOutcome?

    /// Creates the observations of a relay.
    public init(destination: Data, lastSuccessfulCheck: Date? = nil, lastDeposit: RelayDepositOutcome? = nil) {
        self.destination = destination
        self.lastSuccessfulCheck = lastSuccessfulCheck
        self.lastDeposit = lastDeposit
    }
}

/// The owner's choice of relay for one identity on this device, saved in `relay-choice.json`
/// next to the identity's other data (see `RelayChoosing`). It survives relaunches and server
/// changes; a different identity starts in Automatic with the MagHop inbox preferred.
///
/// Files of versions without Off and without the inbox preference still load: a chosen relay
/// stays the Manual choice, and Automatic prefers the MagHop inbox.
public struct RelayChoiceRecord: Codable, Equatable, Sendable {
    /// Most relays whose observations are kept; the least recently observed are dropped.
    public static let maximumObservations = 64

    /// The identity's `lxmf.delivery` destination hash: a record of another identity is ignored.
    public var identity: Data
    /// The relay chosen in Manual, by destination hash; nil in Off and Automatic.
    public var specific: Data?
    /// Whether relay selection is Off. It wins over `specific`.
    public var isOff: Bool
    /// Whether Automatic prefers the MagHop inbox. Kept in every mode, for the next return to
    /// Automatic.
    public var prefersMagHopInboxes: Bool
    /// The previous relay collected for 24 hours after a switch, if any.
    public var previous: PreviousRelayCollection?
    /// The observations of the relays this device checked or deposited on.
    public var observations: [RelayObservations]

    /// Creates a record.
    public init(
        identity: Data, specific: Data? = nil, isOff: Bool = false, prefersMagHopInboxes: Bool = true,
        previous: PreviousRelayCollection? = nil, observations: [RelayObservations] = []
    ) {
        self.identity = identity
        self.specific = specific
        self.isOff = isOff
        self.prefersMagHopInboxes = prefersMagHopInboxes
        self.previous = previous
        self.observations = observations
    }

    /// Reads a record; the values added after the first version have defaults.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            identity: try values.decode(Data.self, forKey: .identity),
            specific: try values.decodeIfPresent(Data.self, forKey: .specific),
            isOff: try values.decodeIfPresent(Bool.self, forKey: .isOff) ?? false,
            prefersMagHopInboxes: try values.decodeIfPresent(Bool.self, forKey: .prefersMagHopInboxes) ?? true,
            previous: try values.decodeIfPresent(PreviousRelayCollection.self, forKey: .previous),
            observations: try values.decode([RelayObservations].self, forKey: .observations)
        )
    }

    /// The mode the screens show.
    public var mode: RelaySelectionMode {
        if isOff { return .off }
        return specific == nil ? .automatic : .manual
    }

    /// The choice as the engine takes it.
    public var preference: RelayPreference {
        if isOff { return .off }
        return specific.map(RelayPreference.specific) ?? .automatic(prefersMagHopInboxes: prefersMagHopInboxes)
    }

    /// The observations of one relay, if any.
    public func observations(of destination: Data) -> RelayObservations? {
        observations.first { $0.destination == destination }
    }

    /// Applies one engine observation.
    public mutating func record(_ activity: RelayActivity) {
        var entry = observations(of: activity.node) ?? RelayObservations(destination: activity.node)
        switch activity.kind {
        case .checkSucceeded:
            entry.lastSuccessfulCheck = max(entry.lastSuccessfulCheck ?? .distantPast, activity.at)
        case .checkFailed:
            return
        case .depositAccepted:
            entry.lastDeposit = RelayDepositOutcome(accepted: true, at: activity.at)
        case .depositRefused:
            entry.lastDeposit = RelayDepositOutcome(accepted: false, at: activity.at)
        }
        observations.removeAll { $0.destination == activity.node }
        observations.insert(entry, at: 0)
        if observations.count > Self.maximumObservations {
            observations.removeLast(observations.count - Self.maximumObservations)
        }
    }
}

extension MessengerStore {
    /// The file of the relay choice.
    var relayChoiceFile: URL {
        directory.appendingPathComponent("relay-choice.json")
    }

    /// The saved relay choice of `identity`, or Automatic when none is saved for it.
    public func relayChoice(for identity: Data) -> RelayChoiceRecord {
        if let record = relayChoiceRecord, record.identity == identity {
            return record
        }
        return RelayChoiceRecord(identity: identity)
    }

    /// Replaces the saved relay choice; it is written by the next `flush()`.
    public func updateRelayChoice(_ record: RelayChoiceRecord) {
        guard record != relayChoiceRecord else { return }
        relayChoiceRecord = record
        relayChoiceDirty = true
    }
}

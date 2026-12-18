// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The search for the relay the owner chose while it was never heard: no announce of its
/// `lxmf.propagation` destination arrived, so the engine asks the connected servers for its path,
/// whose answer carries the announce.
///
/// - Automatic path requests go at once on the choice, on every connect and on Try again, then
///   after each of `EngineConfiguration.chosenRelayLookupDelays` (the last repeats), within the
///   path request gate and the pacing of every connection.
/// - Try again also waits for the answer until `userDeadline` (`pathTimeout` later), which the app
///   shows as `InboxSyncState.lookingForRelay`; the answer starts the check, no answer reports
///   `InboxSyncFailure.relayNotFound`.
struct ChosenRelayLookup: Equatable {
    /// The relay looked for; nil when none is.
    var destination: Data?
    /// Automatic path requests sent since the latest restart.
    var attempts = 0
    /// When the next automatic path request goes.
    var nextRequest: Date?
    /// Until when the lookup the user asked for waits for the path; nil when none waits.
    var userDeadline: Date?
}

/// The owner's choice of relay (RM-060, see `RelayChoosing`).
///
/// - Automatic keeps the ranking, back-off and alternatives of `PropagationNodeSelector`.
/// - A specific relay is strict: deposits and inbox checks go to that destination only. On a
///   failure the engine keeps trying it, at the usual pace, and never deposits on another
///   operator. Direct delivery still runs first, and pending messages keep their deadlines.
/// - After a switch, the previous relay may be checked for incoming messages only, after the
///   automatic checks of the current one, until an absolute deadline that never moves.
extension EngineCore {
    /// The relay the owner chose, or nil in Automatic.
    var chosenRelay: Data? {
        relayPreference.specificDestination
    }

    /// Takes the owner's choice of relay and of previous relay.
    func setRelayChoice(_ preference: RelayPreference, previous: PreviousRelayCollection?) {
        let time = now()
        var accepted = preference
        if case .specific(let destination) = preference, destination.count != RNSHash.truncatedLength {
            log("RELAY choice ignored: not a destination hash")
            accepted = .automatic
        }
        let changed = accepted != relayPreference
        relayPreference = accepted
        if changed {
            switch accepted {
            case .automatic:
                log("RELAY choice: automatic")
            case .specific(let destination):
                log("RELAY choice: specific \(destination.hex)")
            }
        }
        let kept = previous.flatMap { candidate -> PreviousRelayCollection? in
            guard candidate.destination.count == RNSHash.truncatedLength, candidate.isActive(at: time),
                  candidate.destination != chosenRelay else { return nil }
            return candidate
        }
        if kept != previousRelay {
            if let old = previousRelay, old.destination != kept?.destination {
                log("RELAY previous \(old.destination.hex) collection ended")
            }
            if let kept {
                log("RELAY previous \(kept.destination.hex) checked for old messages until \(clock.string(from: kept.until))")
            }
            previousRelay = kept
        }
        guard changed else { return }
        if chosenRelayLookup.userDeadline != nil {
            // The lookup the user asked for was about the old choice: the new one is checked,
            // or looked for, at once in its place, so the app never stays on a stale state.
            chosenRelayLookup.userDeadline = nil
            syncWanted = true
            syncWantedByUser = true
        }
        requestChosenRelayPathIfUnknown(restart: true)
        updateRelaySelection()
        if let chosen = chosenRelay, relays[chosen] != nil {
            // Messages waiting for a relay can go to the chosen one now.
            relayBecameAvailable()
            if lastSyncFailure == .noRelay, isConnected {
                syncWanted = true
            }
        } else if chosenRelay == nil {
            relayBecameAvailable()
        }
        startInboxSyncIfWanted()
    }

    /// Asks the connected servers for a path to the chosen relay while it was never heard: its
    /// path response carries its announce, which makes it usable.
    ///
    /// - Parameter restart: Whether to ask at once and start the automatic path requests again
    ///   from the first delay (a new choice, a connect, Try again); otherwise only when the
    ///   automatic requests have not started yet, and they keep their pace.
    func requestChosenRelayPathIfUnknown(restart: Bool) {
        guard let chosen = chosenRelay, relays[chosen] == nil else {
            chosenRelayLookup = ChosenRelayLookup()
            return
        }
        if chosenRelayLookup.destination != chosen {
            chosenRelayLookup = ChosenRelayLookup(destination: chosen)
        }
        guard isConnected, restart || chosenRelayLookup.nextRequest == nil else { return }
        log("RELAY chosen \(chosen.hex) not heard yet; asking for a path")
        requestPath(for: chosen)
        chosenRelayLookup.attempts = 0
        chosenRelayLookup.nextRequest = now().addingTimeInterval(chosenRelayLookupDelay(after: 0))
    }

    /// The delay before the automatic path request that follows `attempts` of them: the delays
    /// of the configuration in turn, the last repeating, never above the periodic inbox check.
    func chosenRelayLookupDelay(after attempts: Int) -> TimeInterval {
        let delays = configuration.chosenRelayLookupDelays
        var delay = delays.isEmpty ? configuration.inboxCheckInterval : delays[min(max(attempts, 0), delays.count - 1)]
        if configuration.inboxCheckInterval > 0 {
            delay = min(delay, configuration.inboxCheckInterval)
        }
        // Never below the gate: a request inside it would be ignored by the nodes.
        return max(delay, configuration.pathRequestGate)
    }

    /// Starts the lookup the user asked for with Try again while the chosen relay was never
    /// heard: one path request at once (within the gate), the automatic ones from the first
    /// delay again, and `.lookingForRelay` until the path timeout. A lookup already waiting is
    /// reported again, not repeated.
    func startChosenRelayLookup(_ chosen: Data, at time: Date) {
        if let deadline = chosenRelayLookup.userDeadline, chosenRelayLookup.destination == chosen, deadline > time {
            log("INBOX chosen relay \(chosen.hex) not heard yet; already looking for it until \(clock.string(from: deadline))")
            emit(.inboxSync(.lookingForRelay(until: deadline)))
            return
        }
        requestChosenRelayPathIfUnknown(restart: true)
        let deadline = time.addingTimeInterval(max(configuration.pathTimeout, 0))
        chosenRelayLookup.userDeadline = deadline
        lastSyncFailure = .noRelay
        lastInboxActivity = time
        log("INBOX chosen relay \(chosen.hex) not heard yet; looking for it until \(clock.string(from: deadline)) (asked by the user)")
        emit(.inboxSync(.lookingForRelay(until: deadline)))
    }

    /// Runs the search for a chosen relay never heard: ends it once the relay is heard (a lookup
    /// the user asked for then becomes the check), reports a lookup the user asked for whose
    /// time ran out, and sends the automatic path request that is due while connected.
    func tickChosenRelayLookup(at time: Date) {
        guard let chosen = chosenRelay, chosenRelayLookup.destination == chosen else {
            if chosenRelayLookup.destination != nil {
                chosenRelayLookup = ChosenRelayLookup()
            }
            return
        }
        if relays[chosen] != nil {
            chosenRelayFound()
            return
        }
        if let deadline = chosenRelayLookup.userDeadline, time >= deadline {
            endChosenRelayLookup(chosen, reason: "no path within \(Int(configuration.pathTimeout.rounded())) s")
        }
        guard isConnected, let next = chosenRelayLookup.nextRequest, time >= next else { return }
        chosenRelayLookup.attempts += 1
        chosenRelayLookup.nextRequest = time.addingTimeInterval(chosenRelayLookupDelay(after: chosenRelayLookup.attempts))
        log("RELAY chosen \(chosen.hex) not heard yet; asking for a path again (attempt \(chosenRelayLookup.attempts + 1))")
        requestPath(for: chosen)
    }

    /// Ends the search once the chosen relay was heard. A lookup the user asked for becomes the
    /// check the user asked for, at once.
    func chosenRelayFound() {
        let askedByUser = chosenRelayLookup.userDeadline != nil
        chosenRelayLookup = ChosenRelayLookup()
        guard askedByUser else { return }
        syncWanted = true
        syncWantedByUser = true
    }

    /// Reports that the lookup the user asked for found no relay. The automatic path requests go on.
    func endChosenRelayLookup(_ chosen: Data, reason: String) {
        guard chosenRelayLookup.userDeadline != nil else { return }
        chosenRelayLookup.userDeadline = nil
        lastSyncFailure = .noRelay
        lastInboxActivity = now()
        log("INBOX chosen relay \(chosen.hex) didn't answer: \(reason)")
        emit(.inboxSync(.failed(.relayNotFound)))
    }

    /// Notes that the chosen address announced itself as a contact (`lxmf.delivery`), not as a
    /// relay (`lxmf.propagation`): the owner probably entered a contact's address. A lookup the
    /// user asked for ends at once.
    func chosenRelayAnnouncedAsContact(_ destination: Data) {
        log("RELAY chosen \(destination.hex) announces a contact address (lxmf.delivery), not a relay")
        endChosenRelayLookup(destination, reason: "the address belongs to a contact, not a relay")
    }

    /// Ends the previous relay's collection when its deadline has passed.
    func expirePreviousRelay(at time: Date) {
        guard let previous = previousRelay, !previous.isActive(at: time) else { return }
        previousRelay = nil
        log("RELAY previous \(previous.destination.hex) collection ended")
    }

    /// Whether a node may take a deposit under the owner's choice: in Automatic, any node of
    /// the ranking; with a specific relay, that relay only, when it is known, enabled, within the
    /// stamp budget, and takes a message of `size` bytes. The budget is never raised.
    func chosenRelayAccepts(size: Int) -> Data? {
        guard let chosen = chosenRelay, let relay = relays[chosen] else { return nil }
        let info = relay.announce.node
        let budget = configuration.relaySelection.maximumStampCost
        guard info.isEnabled, info.requiredStampCost.isFinite, info.requiredStampCost <= budget,
              info.accepts(messageSize: size) else { return nil }
        return chosen
    }

    /// After an automatic inbox check of the current relay, checks the previous relay once for
    /// old incoming messages while its collection window is open. Never for a check the user
    /// asked for (Try again is one check of the current relay), never twice for one address.
    ///
    /// - Parameter checked: The node the check just tried, which is not checked again.
    func startPreviousRelayCheckIfDue(afterChecking checked: Data?) {
        guard inboxSync == nil, running, isConnected, let previous = previousRelay else { return }
        let time = now()
        guard previous.isActive(at: time) else {
            expirePreviousRelay(at: time)
            return
        }
        let node = previous.destination
        // The same address as the current relay (Automatic may select it again): no extra check.
        guard node != checked, node != selectedRelay, node != chosenRelay else { return }
        guard relays[node] != nil else {
            requestPath(for: node)
            return
        }
        if let end = relayFailures.backoffEnd(of: node, configuration: configuration.relaySelection), end > time {
            return
        }
        var run = InboxSyncRun(node: node, order: [node], userInitiated: false)
        run.isPreviousRelay = true
        inboxSync = run
        log("INBOX checking \(node.hex) (previous relay, until \(clock.string(from: previous.until)))")
        openInboxLink()
    }

    /// Ends a check of the previous relay quietly: the inbox state the app shows belongs to the
    /// current relay, so nothing is reported but the relay activity.
    func endPreviousRelayCheck(_ run: InboxSyncRun, succeeded: Bool, reason: String, recordFailure: Bool = true) {
        inboxSync = nil
        let time = now()
        if succeeded {
            relayFailures.recordSuccess(of: run.node)
        } else if recordFailure {
            relayFailures.recordFailure(of: run.node, at: time)
        }
        log("INBOX previous relay \(run.node.hex) \(succeeded ? "done: \(run.delivered) new messages" : "failed: \(reason)")")
        emit(.relayActivity(RelayActivity(
            node: run.node, kind: succeeded ? .checkSucceeded : .checkFailed, at: time, isPreviousRelay: true
        )))
        startInboxSyncIfWanted()
    }

    /// Reports an inbox check or a deposit of a relay.
    func reportRelayActivity(_ node: Data, _ kind: RelayActivity.Kind) {
        emit(.relayActivity(RelayActivity(node: node, kind: kind, at: now())))
    }
}

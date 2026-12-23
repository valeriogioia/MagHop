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
/// - Off uses no relay: no deposit, no check, and no collection from the previous relay. The
///   deposits that did not leave yet are taken back (`takeBackDeposits`) and every pending
///   message goes on directly, within its deadline. Announces of relays are still learned, for
///   the list of heard relays.
/// - Automatic keeps the ranking, back-off and alternatives of `PropagationNodeSelector`. With
///   the MagHop inbox preferred, that relay comes first whenever it is eligible, and backs off
///   for a shorter time than the others.
/// - A specific relay is strict: deposits and inbox checks go to that destination only. On a
///   failure the engine keeps trying it, at the usual pace, and never deposits on another
///   operator. Direct delivery still runs first, and pending messages keep their deadlines.
/// - After a switch, the previous relay may be checked for incoming messages only, after the
///   automatic checks of the current one, until an absolute deadline that never moves.
extension EngineCore {
    /// The relay the owner chose, or nil in Off and Automatic.
    var chosenRelay: Data? {
        relayPreference.specificDestination
    }

    /// Whether relay selection is Off: no relay is used at all.
    var relaysAreOff: Bool {
        relayPreference == .off
    }

    /// The relay that comes first in Automatic whenever it is eligible; nil without a preference.
    var preferredRelay: Data? {
        relayPreference == .automatic(prefersMagHopInboxes: true) ? configuration.magHopInbox : nil
    }

    /// Takes the owner's choice of relay and of previous relay.
    func setRelayChoice(_ preference: RelayPreference, previous: PreviousRelayCollection?) {
        let time = now()
        var accepted = preference
        if case .specific(let destination) = preference, destination.count != RNSHash.truncatedLength {
            log("RELAY choice ignored: not a destination hash")
            accepted = .standard
        }
        let earlier = relayPreference
        let changed = accepted != earlier
        relayPreference = accepted
        if changed {
            switch accepted {
            case .off:
                log("RELAY choice: off")
            case .automatic(let prefersMagHopInboxes):
                log("RELAY choice: automatic, \(prefersMagHopInboxes ? "MagHop inboxes first" : "any relay")")
            case .specific(let destination):
                log("RELAY choice: specific \(destination.hex)")
            }
        }
        let kept = previous.flatMap { candidate -> PreviousRelayCollection? in
            guard !relaysAreOff, candidate.destination.count == RNSHash.truncatedLength, candidate.isActive(at: time),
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
        if relaysAreOff {
            stopUsingRelays()
            return
        }
        if earlier == .off {
            startUsingRelays(at: time)
        }
        if chosenRelayLookup.userDeadline != nil {
            // The lookup the user asked for was about the old choice: the new one is checked,
            // or looked for, at once in its place, so the app never stays on a stale state.
            chosenRelayLookup.userDeadline = nil
            syncWanted = true
            syncWantedByUser = true
        }
        requestChosenRelayPathIfUnknown(restart: true)
        requestPreferredRelayPathIfUnknown()
        // Turning the preference off ranks every relay afresh: the MagHop inbox gets no
        // advantage from being the relay in use.
        updateRelaySelection(
            afresh: earlier == .automatic(prefersMagHopInboxes: true) && accepted == .automatic(prefersMagHopInboxes: false)
        )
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

    /// Stops everything that uses a relay, when relay selection turns Off: the check in progress
    /// (the previous relay's included), the checks to come, the deposits that did not leave yet,
    /// and the links to relays. The app shows no check in Off, so nothing is reported for it.
    func stopUsingRelays() {
        if let run = inboxSync {
            inboxSync = nil
            log("INBOX check of \(run.node.hex) stopped: relay selection is Off")
        }
        chosenRelayLookup = ChosenRelayLookup()
        syncWanted = false
        syncWantedByUser = false
        preferredInboxCheckWanted = false
        syncRetryAt = nil
        syncRetryNodes.removeAll()
        relayDiscoveryDeadline = nil
        lastSyncFailure = nil
        inboxResumeWanted = false
        inboxResumeOnConnect = false
        inboxCarriedCompleted = 0
        inboxResumeFailures = []
        updateRelaySelection()
        takeBackDeposits()
        closeRelayLinks()
    }

    /// Uses relays again after Off: a check starts at once, waiting a moment for a relay to be
    /// heard as after a connect, and the messages waiting for another direct attempt start it
    /// now, so they reach a relay when it fails.
    func startUsingRelays(at time: Date) {
        lastAutomaticSync = nil
        if isConnected {
            syncWanted = true
            relayDiscoveryDeadline = time.addingTimeInterval(configuration.relayDiscoveryWait)
        }
        for id in outboundOrder {
            retryNow(id, direct: true)
        }
    }

    /// Turns Off for the messages that were on their way to a relay: they go directly again, with
    /// a full budget of attempts and their own deadline. A deposit that left completely waits for
    /// the relay's answer first, since the relay may hold it already.
    func takeBackDeposits() {
        for id in outboundOrder {
            guard let message = outbound[id], !isDepositHandedOver(message) else { continue }
            if message.stage == .relay {
                takeBackDeposit(id)
            } else {
                // Already going directly: only the reason of an earlier relay failure is dropped.
                outbound[id]?.lastRelayFailure = nil
                outbound[id]?.depositUnconfirmed = false
            }
        }
    }

    /// Moves one message from the relay stage back to the direct one while relay selection is
    /// Off, and tells the app it is still being tried, without a relay failure.
    func takeBackDeposit(_ id: UUID) {
        guard var message = outbound[id] else { return }
        log("MESSAGE \(id) goes on directly: relay selection is Off")
        takePreparation(of: message)?.cancel()
        noteTransferInterrupted(&message)
        let (transfer, linkID) = (message.depositTransfer, message.depositLink)
        message.returnToDirect()
        outbound[id] = message
        if let transfer, let linkID, var link = links[linkID], link.initiator.isActive {
            // The rest of a partial upload does not go out, even on a link another deposit uses.
            let output = link.initiator.cancelResource(transfer, at: now())
            links[linkID] = link
            process(output, linkID: linkID)
        }
        emit(.outbound(id: id, status: .retrying(.recipientUnreachable)))
        advance(id)
    }

    /// The task preparing the deposit of a message, taken off the running ones with its
    /// pending report; nil when it prepares none.
    private func takePreparation(of message: OutboundMessage) -> Task<Void, Never>? {
        guard case .depositPreparing = message.phase else { return nil }
        preparingReports.removeValue(forKey: message.id)?.cancel()
        return preparationTasks.removeValue(forKey: message.id)
    }

    /// Whether every byte of a message's deposit left and only the relay's answer is missing.
    func isDepositHandedOver(_ message: OutboundMessage) -> Bool {
        guard case .depositing(let node) = message.phase, message.depositTransfer != nil else { return false }
        guard message.deposits[node]?.representation == .resource else { return true }
        guard let progress = transferProgress(of: message) else { return false }
        return progress.total > 0 && progress.completed >= progress.total
    }

    /// Closes the links to relays that no deposit waits on, and gives up those being opened. A
    /// link that never opened says nothing about its relay here, so no failure is counted.
    func closeRelayLinks() {
        for purpose in Array(openingLinks.keys) {
            guard case .relay = purpose else { continue }
            openingLinks.removeValue(forKey: purpose)?.task.cancel()
        }
        for purpose in Array(linkPathWaits.keys) {
            guard case .relay = purpose else { continue }
            linkPathWaits[purpose] = nil
        }
        for linkID in Array(links.keys) {
            guard let link = links[linkID], case .relay = link.purpose, !isInUse(linkID) else { continue }
            if link.initiator.isActive {
                closeLink(linkID, reason: "relay selection is Off")
            } else {
                links[linkID] = nil
            }
        }
    }

    /// Asks the connected servers for a path to the preferred relay while it is unknown or too
    /// old to be used: the answer carries its announce, which makes it eligible. Asked once on a
    /// connect and once on a choice, within the path request gate; meanwhile, and without an
    /// answer, the ordinary ranking applies.
    func requestPreferredRelayPathIfUnknown() {
        guard isConnected, let preferred = preferredRelay else { return }
        if let relay = relays[preferred], now().timeIntervalSince(relay.heardAt) <= configuration.relaySelection.maximumAge {
            return
        }
        log("RELAY MagHop inbox \(preferred.hex) not heard yet; asking for a path")
        requestPath(for: preferred)
    }

    /// Asks for one automatic check of the preferred relay when it has just become the selected
    /// one: the check after the connect may have gone to another relay, heard first, and the
    /// messages waiting in the preferred inbox would stay there until the next periodic check.
    /// Not when a check of it runs, completed on this connection, or completed less than
    /// `automaticSyncInterval` ago, so an inbox that comes and goes is not checked again; one that
    /// failed since its last completed check is, when its back-off ends.
    func wantPreferredInboxCheckIfDue() {
        guard isConnected, let preferred = preferredRelay, selectedRelay == preferred, inboxSync?.node != preferred else { return }
        if !relayFailures.isUnproven(preferred), let checked = preferredInboxCheckedAt {
            guard checked < connectedSince ?? .distantPast,
                  now().timeIntervalSince(checked) >= configuration.automaticSyncInterval else { return }
        }
        preferredInboxCheckWanted = true
    }

    /// Lets the preferred relay be tried again although it backs off, when a server connected or
    /// the network changed: its failures may have come from the old connection. Never sooner than
    /// `preferredRelayRetryInterval` after its latest failure or check, so a flapping connection
    /// causes no tight loop. When that time comes, the selection changes and its check starts.
    ///
    /// - Parameter settling: Seconds to wait in any case.
    func connectionReturnedForPreferredRelay(settling: TimeInterval = 0) {
        guard let preferred = preferredRelay, relayFailures.isUnproven(preferred), inboxSync?.node != preferred else { return }
        let time = now()
        let latest = [relayFailures.entries[preferred]?.last, preferredInboxAttemptedAt].compactMap { $0 }.max()
        let allowed = latest?.addingTimeInterval(max(configuration.preferredRelayRetryInterval, 0)) ?? time
        relayFailures.setRetryTime(of: preferred, to: max(allowed, time.addingTimeInterval(max(settling, 0))))
        updateRelaySelection()
        // Selected already, while no server was connected: no change of the selection starts it.
        wantPreferredInboxCheckIfDue()
    }

    /// Keeps the preferred relay away without counting a failure, when no path to it was found
    /// while another server of the list is not connected yet: that server may be the one that
    /// leads to it. It is tried again when a server connects or a path to it arrives, or at last
    /// after the longest back-off, for a server that never connects.
    ///
    /// - Returns: Whether this was the case.
    func holdPreferredRelayForServer(_ node: Data, at time: Date) -> Bool {
        guard node == preferredRelay, servers.contains(where: { connections[Self.interfaceID($0)] == nil }) else { return false }
        log("RELAY MagHop inbox \(node.hex) has no path yet; waiting for the servers not connected")
        relayFailures.setRetryTime(of: node, to: time.addingTimeInterval(configuration.relaySelection.preferredMaximumFailureBackoff))
        return true
    }

    /// Asks for the path of the preferred relay on a new connection, when none was found on the
    /// others or a link still waits for it: the answer lets it be tried at once.
    func requestPreferredRelayPathIfMissing(at time: Date) {
        guard let preferred = preferredRelay, let relay = relays[preferred],
              relay.routeFailure != nil || linkPathWaits[.relay(preferred)] != nil,
              !router.hasFreshPath(to: preferred, at: time) else { return }
        requestPath(for: preferred)
    }

    /// Whether the check asked for by `wantPreferredInboxCheckIfDue()` can still run: the
    /// preferred relay is selected and not backing off after a failure.
    func canCheckPreferredInbox(at time: Date) -> Bool {
        guard preferredInboxCheckWanted, let preferred = preferredRelay, selectedRelay == preferred else { return false }
        return relayBackoffEnd(of: preferred).map { $0 <= time } ?? true
    }

    /// Remembers a completed check when `node` is the MagHop inbox.
    func notePreferredInboxChecked(_ node: Data, at time: Date) {
        guard node == configuration.magHopInbox else { return }
        preferredInboxCheckedAt = time
    }

    /// Goes on after a check of the current relay ended: first the check the preferred relay
    /// still waits for, at once, so no other state shows in between; otherwise, after an
    /// automatic check, the previous relay.
    func continueInboxChecks(after run: InboxSyncRun) {
        if preferredInboxCheckWanted {
            startInboxSyncIfWanted()
        }
        if !run.userInitiated {
            startPreviousRelayCheckIfDue(afterChecking: run.node)
        }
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
        if let end = relayBackoffEnd(of: node), end > time {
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
            notePreferredInboxChecked(run.node, at: time)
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

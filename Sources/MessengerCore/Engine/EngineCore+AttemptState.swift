// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What the engine does next for each message, reported so that the app can say whether a
/// message is being tried now, when it is tried again, or that it waits for a connection.
extension EngineCore {
    /// What the engine does next for a message, from its phase; nil when nothing happens by
    /// itself before the end of its retry window.
    func attemptState(of message: OutboundMessage) -> OutboundAttemptState? {
        guard running, canWrite || isOnRadio(message.id) else {
            guard running else { return .waitingForConnection }
            if needsServer(message) { return .waitingForServer }
            // The radio takes it as soon as the packets before it are gone.
            return goesByRadio(message) ? .waitingForAirtime(until: nil) : .waitingForConnection
        }
        if let state = radioState(of: message.id) { return state }
        switch message.phase {
        case .linking:
            return isOpeningLink(to: message.destination) ? .reachingRecipient : .waitingForLink
        case .waitingForPath where isSearchingPath(to: message.destination):
            return .reachingRecipient
        case .retryWait(let next), .waitingForPath(let next):
            // At its deadline the message fails instead of being tried again.
            guard message.hasRetryWindow, next < message.deadline else { return nil }
            return .scheduled(at: next)
        case .queued, .preparing, .sending, .awaitingProof, .directSending, .depositPreparing, .depositing:
            return .trying
        }
    }

    /// Whether a link to a contact is being opened now: its request is being prepared or waits for
    /// the answer, or the path that chooses its server is being looked for. False while a message
    /// only waits for one of the engine's links to close.
    func isOpeningLink(to destination: Data) -> Bool {
        let purpose = OutboundLinkPurpose.delivery(destination)
        return openingLinks[purpose] != nil || linkPathWaits[purpose] != nil
            || links.values.contains { $0.purpose == purpose && $0.initiator.state == .pending }
    }

    /// Whether the answer to a path request for a destination is still due: the engine asked for it
    /// less than `pathTimeout` ago. A new connection forgets the requests of the earlier ones.
    func isSearchingPath(to destination: Data) -> Bool {
        pathRequests[destination].map { now().timeIntervalSince($0) < configuration.pathTimeout } ?? false
    }

    /// Reports what the engine does next for a message, once per change.
    ///
    /// A direct attempt is followed by the next status, with no step between them that would show
    /// for a moment: `.sent` once the packet for a recipient whose path was found is written, and
    /// `.preparing` or `.sendingToRelay` when the message goes to a relay, because the deposit of a
    /// fast preparation has no status of its own.
    func reportAttemptState(_ id: UUID) {
        guard let message = outbound[id] else { return }
        let state = attemptState(of: message)
        guard state != message.reportedAttempt else { return }
        if state == .trying, message.reportedAttempt == .reachingRecipient {
            switch message.phase {
            case .sending: return
            case .directSending where message.directTransfer?.representation == .packet && !message.sentReported: return
            case .depositPreparing where preparingReports[id] != nil: return
            default: break
            }
        }
        outbound[id]?.reportedAttempt = state
        emit(.outboundSchedule(id: id, state))
    }

    /// Reports what changed for every message: after a tick, and when a connection is lost.
    func reportAttemptStates() {
        for id in outboundOrder {
            reportAttemptState(id)
        }
    }
}

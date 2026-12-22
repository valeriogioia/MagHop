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
        guard running, isConnected else { return .waitingForConnection }
        switch message.phase {
        case .retryWait(let next), .waitingForPath(let next):
            // At its deadline the message fails instead of being tried again.
            guard message.hasRetryWindow, next < message.deadline else { return nil }
            return .scheduled(at: next)
        case .queued, .preparing, .sending, .awaitingProof, .linking, .directSending, .depositPreparing, .depositing:
            return .trying
        }
    }

    /// Reports what the engine does next for a message, once per change.
    func reportAttemptState(_ id: UUID) {
        guard let message = outbound[id] else { return }
        let state = attemptState(of: message)
        guard state != message.reportedAttempt else { return }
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

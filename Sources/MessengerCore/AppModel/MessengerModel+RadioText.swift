// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A text that our radio sent as often as it may without an answer, while no server is saved
/// (design/radio-send/README.md, Text with no saved server).
extension MessengerModel {
    /// Notes the texts that got no answer by radio and have no server to wait for. They wait to hear their
    /// contact then, and the end of their 24 hours says so, also after a restart. A file never counts.
    func noteUnansweredByRadio() {
        guard radio != nil, !hasSavedServer else { return }
        for (id, attempt) in outboundAttempts where attempt == .waitingForContact {
            let noted = store.mutateOutbound(id) { message in
                guard !message.hasAttachments, message.delivery?.isInProgress == true,
                      message.isUnansweredByRadio != true || message.delivery != .queued else { return false }
                message.isUnansweredByRadio = true
                // Nothing of it is under way any more, so it can be stopped.
                message.delivery = .queued
                return true
            }
            guard let noted else { continue }
            outboundTransfers[id] = nil
            scheduleSave()
            reloadConversation(noted.peer)
        }
    }

    /// Whether a text only waits until our radio hears its contact. While the radio is being connected
    /// again, and after a restart before it is on, the engine only says that it has no connection.
    func waitsForContact(_ message: StoredMessage) -> Bool {
        guard message.isUnansweredByRadio == true, !message.hasAttachments, message.delivery?.isInProgress == true,
              radio?.isInUse == true, !hasSavedServer else { return false }
        switch outboundAttempts[message.id] {
        case .waitingForContact?, .waitingForConnection?, nil: return true
        default: return false
        }
    }

    /// The end of the 24 hours of a text as the user should read it, when only the radio tried it.
    func namingRadioExpiry(_ status: OutboundStatus, of id: UUID) -> OutboundStatus {
        guard case .failed = status, let message = store.outboundMessage(id: id), message.isUnansweredByRadio == true, !hasSavedServer,
              now() >= message.retryDeadline else { return status }
        return .failed(reason: MessengerStore.radioExpiry)
    }
}

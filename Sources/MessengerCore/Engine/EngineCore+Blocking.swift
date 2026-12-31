// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

extension EngineCore {
    /// Replaces the local block list: from now on, traffic from these `lxmf.delivery`
    /// destinations is dropped before it is proved or reported, on links already open too.
    /// Nothing is sent: neither blocking nor unblocking makes a packet.
    func setBlockedSources(_ destinations: Set<Data>) {
        let filter = LXMFSourceFilter(blockedSources: destinations)
        guard filter != refusedSources else { return }
        refusedSources = filter
        for id in Array(responders.keys) {
            responders[id]?.refusedSources = filter
        }
        log("BLOCK LIST \(filter.blockedSources.count) blocked destination\(filter.blockedSources.count == 1 ? "" : "s") applied")
        // Nothing more goes straight to it, also when it is unblocked soon.
        directAttempts.copies = directAttempts.copies.filter { !filter.refuses(source: $0.value.destination) }
        directAttempts.repeats = directAttempts.repeats.filter { !filter.refuses(source: $0.value.destination) }
        storedTexts = storedTexts.filter { !filter.refuses(source: $0.value.destination) }
        // Messages of a blocked sender no longer wait for its key, in memory or on disk.
        receiver.removePending { filter.refuses(source: $0.sourceHash) }
        for source in senderKeyLookups.keys where filter.refuses(source: source) {
            senderKeyLookups[source] = nil
        }
        syncMessagesAwaitingKey()
        dropRelayCopies(relayCopies.waiting.values.filter { filter.refuses(source: $0.recipient) }.map(\.id), reason: "blocked")
    }

    /// Logs a drop of blocked traffic. The line names the kind of traffic and, when known, the
    /// source address (replaced by a placeholder in anonymized logs); it never holds content.
    func logBlockedDrop(_ kind: String, source: Data?) {
        if let source {
            log("DROP <  \(kind) from blocked \(source.hex)")
        } else {
            log("DROP <  \(kind) from a blocked source")
        }
    }
}

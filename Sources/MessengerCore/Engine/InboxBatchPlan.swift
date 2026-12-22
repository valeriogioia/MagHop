// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// How an inbox check splits the download from a propagation node into requests, so that a
/// link drop loses little and the node deletes what we hold as soon as possible.
///
/// What an LXMF 1.3.2 node accepts (`LXMRouter.message_get_request`):
///
/// - The list request `[nil, nil]` returns transient IDs only, sorted by message size, smallest
///   first. Sizes are not sent, so the client cannot batch by size itself.
/// - A download request `[wants, haves, limit]` first deletes the `haves`, then walks `wants`
///   in order and adds each message while `24 + Σ(size + 16)` stays within `limit * 1000`
///   bytes; a message that does not fit is skipped (later, smaller ones may still fit) and
///   stays on the node for a later request.
/// - A purge request `[nil, haves]` only deletes the `haves` and returns an empty list.
///
/// The whole response travels as one Reticulum resource, which cannot resume on another link:
/// a drop re-downloads the batch. The per-request limit bounds that loss.
enum InboxBatchPlan {
    /// Bytes the node counts for the response structure (`cumulative_size` starts at 24).
    static let responseOverhead = 24
    /// Bytes the node counts per message on top of its size (`per_message_overhead`).
    static let perMessageOverhead = 16
    /// Messages asked for in one request under `fullTransferLimit`. Each may take megabytes and
    /// a response cannot resume, so a link drop costs at most the message in transfer.
    static let fullBatchSize = 1

    /// The next request of an inbox check.
    ///
    /// - Parameters:
    ///   - listed: The transient IDs the node listed, in its order (smallest message first).
    ///   - downloaded: Tells whether a message is held already, from this or an earlier check
    ///     or launch.
    ///   - awaitingStorage: Tells whether a message was downloaded but is not confirmed stored
    ///     yet: it is neither asked for again nor reported to the node.
    ///   - acknowledged: Held messages already reported to the node in this check: they are not
    ///     reported again.
    ///   - batchSize: Most messages asked for in one request.
    ///   - transferLimit: The limit, in kilobytes, the node fills the response up to.
    /// - Returns: A download request when messages are left to ask for (it also reports the
    ///   held messages not reported yet as `haves`), a purge request when only held messages
    ///   are left to report, or nil when the check is complete.
    static func next(
        listed: [Data],
        downloaded: (Data) -> Bool,
        awaitingStorage: (Data) -> Bool = { _ in false },
        acknowledged: Set<Data>,
        batchSize: Int,
        transferLimit: Double
    ) -> LXMFPropagationSync.Request? {
        var wants: [Data] = []
        var haves: [Data] = []
        let most = max(1, batchSize)
        for transientID in listed {
            if downloaded(transientID) {
                if !acknowledged.contains(transientID) {
                    haves.append(transientID)
                }
            } else if !awaitingStorage(transientID), wants.count < most {
                wants.append(transientID)
            }
        }
        if !wants.isEmpty {
            return .download(wants: wants, haves: haves, transferLimit: transferLimit)
        }
        return haves.isEmpty ? nil : .purge(haves: haves)
    }

    /// The transfer limit, in kilobytes, of a download request.
    ///
    /// It starts from `configured` (256 KB by default: LXMF's default `PROPAGATION_LIMIT`, the
    /// largest message a default node takes for propagation), so that a batch of large messages
    /// comes one at a time, while short text messages still come `syncBatchSize` at a time. A
    /// node that announces a larger per-message limit gets that limit plus 1 KB, so that any
    /// message it accepted fits alone with the node's overheads. The result never exceeds LXMF's
    /// default delivery limit (1000 KB, what the reference client sends), so that a batch stays
    /// small on a node that takes larger messages; those come under `fullTransferLimit`. Nor
    /// does it exceed the node's announced sync limit or the largest response we accept.
    ///
    /// - Parameters:
    ///   - configured: `EngineConfiguration.syncTransferLimit`.
    ///   - nodeTransferLimit: The node's announced per-message limit, in kilobytes, if known.
    ///   - nodeSyncLimit: The node's announced sync limit, in kilobytes, if known.
    ///   - maximumResponseSize: `EngineConfiguration.maximumInboxResponseSize`, in bytes.
    static func transferLimit(
        configured: Double,
        nodeTransferLimit: Int64?,
        nodeSyncLimit: Int64?,
        maximumResponseSize: Int
    ) -> Double {
        let ceiling = min(
            LXMFPropagationSync.defaultTransferLimit,
            fullTransferLimit(nodeSyncLimit: nodeSyncLimit, maximumResponseSize: maximumResponseSize)
        )
        var limit = configured.isFinite && configured > 0 ? configured : LXMFPropagationSync.defaultTransferLimit
        if let node = nodeTransferLimit, node > 0, node < 1_000_000 {
            limit = max(limit, Double(node) + 1)
        }
        return min(limit, ceiling)
    }

    /// The largest transfer limit, in kilobytes: the largest response we accept, lowered to the
    /// node's announced sync limit. Used when the node sent none of the messages asked for under
    /// the smaller limit; messages are then asked for one at a time (`fullBatchSize`).
    static func fullTransferLimit(nodeSyncLimit: Int64?, maximumResponseSize: Int) -> Double {
        var ceiling = Double(max(1, maximumResponseSize)) / 1000
        if let sync = nodeSyncLimit, sync > 0 {
            ceiling = min(ceiling, Double(sync))
        }
        return max(1, ceiling)
    }
}

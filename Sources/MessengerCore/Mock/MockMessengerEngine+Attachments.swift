// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

extension MockMessengerEngine: AttachmentSending {
    /// The name of a file whose demo transfer never ends, for a picture of the progress.
    static let heldFileName = "Held.mov"

    /// The largest message the demo sends: the real engine's default.
    public var maximumMessageSize: Int {
        EngineConfiguration().maximumOutgoingMessageSize
    }

    /// Records the call; in demo mode, plays the transfer of a message with attachments: four
    /// progress steps, Sent and Delivered. A caption containing "interrupt" stops halfway
    /// (Transfer interrupted), one containing "large" is refused as too large. A file named
    /// `heldFileName` stays on its way at 50%.
    public func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        sentAt: Date, retryUntil: Date?
    ) async {
        record(.sendAttachments(id: id, to: destination, content: content, attachments: attachments, directOnly: directOnly))
        emit(.outbound(id: id, status: .queued))
        guard behavior == .demo, scenario != .radioSend else { return }
        let total = MessageSizing.packedLength(content: content, attachments: attachments)
        let lowered = content.lowercased()
        if lowered.contains("large") {
            later(0.8) { $0.emit(.outbound(id: id, status: .failed(reason: OutboundStatus.tooLargeReason))) }
            return
        }
        later(0.4) { $0.emit(.outboundRoute(id: id, route: .direct)) }
        let isHeld = attachments.files.contains { $0.name == Self.heldFileName }
        let steps = isHeld || lowered.contains("interrupt") ? 2 : 4
        for step in 1 ... steps {
            later(0.4 + 0.5 * Double(step)) {
                $0.emit(.outboundTransfer(id: id, .progress(TransferProgress(completed: total * step / 4, total: total))))
            }
        }
        if isHeld { return }
        if steps < 4 {
            later(0.6 + 0.5 * Double(steps)) {
                $0.emit(.outboundTransfer(id: id, .interrupted))
                $0.emit(.outbound(id: id, status: .retrying(.unreachable)))
                $0.emit(.outboundSchedule(id: id, .scheduled(at: Date().addingTimeInterval(60))))
            }
            return
        }
        later(2.6) { engine in
            engine.emit(.outboundMessage(id: id, messageHash: Self.demoHash(for: id), requestsReceipt: false))
            engine.emit(.outbound(id: id, status: .sent(at: Date())))
        }
        later(3.0) { $0.emit(.outbound(id: id, status: .delivered(at: Date()))) }
    }

    /// Records the call and plays it as `send`.
    public func resume(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async {
        await send(
            id: id, to: destination, content: content, attachments: attachments, directOnly: directOnly,
            sentAt: sentAt, retryUntil: retryUntil
        )
    }
}
#endif

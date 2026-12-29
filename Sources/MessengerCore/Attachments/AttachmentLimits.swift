// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The exact size of a message as it travels, computed before it is signed.
public enum MessageSizing {
    /// The default per-message limit of LXMF peers for direct delivery
    /// (`LXMRouter.DELIVERY_LIMIT`, 1000 kilobytes). The recipient's own limit is unknown, so a
    /// larger message is sent only after the user confirmed it.
    public static let typicalDirectLimit = 1_000_000
    /// Size above which a resource is split into segments (`RNS.Resource.MAX_EFFICIENT_SIZE`,
    /// 1 MiB). RNSKit sends and receives segmented resources.
    public static let segmentThreshold = 1_048_576

    /// The packed length of a message with `content` and `attachments`, as LXMF counts
    /// `len(LXMessage.packed)`: hashes, signature, and the MessagePack payload with every
    /// field. Exact, because it depends on neither the keys nor the timestamp's value.
    ///
    /// - Parameters:
    ///   - content: The message text.
    ///   - title: The message title.
    ///   - attachments: The attachment fields.
    ///   - reply: The reply reference the message carries (`LXMFReply` fields), which adds its
    ///     fields to the size; nil for none.
    ///   - carriesReceiptMarker: Whether the message will carry the marker "accepts delivery
    ///     receipts" (`LXMFDeliveryReceipt.markerFields()`), which adds its fields to the size.
    public static func packedLength(
        content: String, title: String = "", attachments: LXMFAttachmentFields, reply: OutgoingReply? = nil,
        carriesReceiptMarker: Bool = false
    ) -> Int {
        packedLength(
            content: content, title: title, attachments: attachments, unloadedFiles: [], reply: reply, carriesReceiptMarker: carriesReceiptMarker
        )
    }

    /// A named file counted in a size without reading its bytes, for a file as large as a video.
    public struct UnloadedFile: Equatable, Sendable {
        /// The file name, as sent.
        public var name: String
        /// The size of the file in bytes.
        public var size: Int

        /// Creates a file to count.
        public init(name: String, size: Int) {
            self.name = name
            self.size = size
        }
    }

    /// The packed length of a message that also carries `unloadedFiles` among its files: the same
    /// exact number as `packedLength(content:title:attachments:reply:carriesReceiptMarker:)` with
    /// their bytes, without reading or copying them.
    public static func packedLength(
        content: String, title: String = "", attachments: LXMFAttachmentFields, unloadedFiles: [UnloadedFile], reply: OutgoingReply? = nil,
        carriesReceiptMarker: Bool = false
    ) -> Int {
        // Packed without the bytes of the attachments, which are counted: the composer asks at every
        // keystroke, and must not copy megabytes for it.
        var fields = attachments
        var sizes = attachments.files.map(\.data.count) + unloadedFiles.map(\.size)
        fields.files = attachments.files.map { .init(name: $0.name, data: Data()) } + unloadedFiles.map { .init(name: $0.name, data: Data()) }
        if let image = attachments.image {
            sizes.append(image.data.count)
            fields.image?.data = Data()
        }
        if let audio = attachments.audio {
            sizes.append(audio.data.count)
            fields.audio?.data = Data()
        }
        let message = LXMFMessage(
            destinationHash: Data(count: LXMFMessage.hashLength), sourceHash: Data(count: LXMFMessage.hashLength),
            timestamp: 0, title: title, content: content, fields: fields.pairs + (reply?.fields ?? [])
        )
        let built = carriesReceiptMarker ? message.addingFields(LXMFDeliveryReceipt.markerFields()) : message
        return sizes.reduce((try? built.packedLength()) ?? Int.max) { total, size in
            guard total < Int.max - 5 else { return Int.max }
            // An empty binary value is packed in 2 bytes; a longer one needs a longer header.
            let header = size <= 0xFF ? 2 : size <= 0xFFFF ? 3 : 5
            let (sum, overflow) = max(0, size).addingReportingOverflow(total + header - 2)
            return overflow ? Int.max : sum
        }
    }

    /// The length of the stamped deposit a relay checks against its limits for a message of
    /// `packedLength` bytes (see `LXMFPropagatedMessage.stampedLength(packedLength:)`). A
    /// recipient that asks for a message stamp adds 34 bytes to the packed length.
    public static func depositLength(packedLength: Int) -> Int {
        LXMFPropagatedMessage.stampedLength(packedLength: packedLength)
    }
}

/// Sizes as the attachment screens show them, in decimal units: "2.4 KB", "92 KB" and
/// "1.2 MB" for items, "92.3 KB total" for totals. Decisions compare exact bytes first; only
/// the text is rounded.
public enum AttachmentSizeText {
    /// The size of one item: one decimal below 10 KB and for megabytes, none otherwise.
    public static func item(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) B" }
        if bytes < 10_000 { return "\(oneDecimal(Double(bytes) / 1000)) KB" }
        if bytes < 1_000_000 { return "\(Int((Double(bytes) / 1000).rounded())) KB" }
        return "\(oneDecimal(Double(bytes) / 1_000_000)) MB"
    }

    /// A total or a transfer amount: always one decimal from a kilobyte on ("132.8 KB",
    /// "1.2 MB").
    public static func amount(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) B" }
        if bytes < 1_000_000 { return "\(oneDecimal(Double(bytes) / 1000)) KB" }
        return "\(oneDecimal(Double(bytes) / 1_000_000)) MB"
    }

    /// A limit in kilobytes, as relays announce it: "256 KB", or "1 MB" from 1000 KB on.
    public static func limit(kilobytes: Int64) -> String {
        if kilobytes >= 1000, kilobytes % 1000 == 0 { return "\(kilobytes / 1000) MB" }
        return "\(kilobytes) KB"
    }

    /// One decimal, without a trailing ".0" ("1.2", "1", "418.3"), in a fixed format.
    private static func oneDecimal(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.1f", rounded)
    }
}

extension RelaySelection {
    /// Whether the relay would store a deposit of `depositLength` bytes, by its announced
    /// limits (`LXMFPropagationNodeInfo.accepts(messageSize:)`). True when the limits are unknown.
    public func accepts(depositLength: Int) -> Bool {
        if let transferLimit, Int64(depositLength) + Int64(LXMFPropagationNodeInfo.perMessageOverhead) > transferLimit * 1000 {
            return false
        }
        if let syncLimit, Int64(depositLength) + Int64(LXMFPropagationNodeInfo.transferStructureOverhead) > syncLimit * 1000 {
            return false
        }
        return true
    }
}

/// What the composer decides about the size of a message with attachments, from exact byte
/// counts (`mvp-attachment-limits-*` boards).
public struct AttachmentLimitDecision: Equatable, Sendable {
    /// The exact packed length of the message.
    public let total: Int
    /// The message is larger than the typical 1 MB direct limit: the recipient may refuse it.
    public let exceedsTypicalDirectLimit: Bool
    /// The selected relay announced a limit the message does not fit: it cannot be stored for
    /// offline delivery there.
    public let exceedsRelayLimit: Bool
    /// The relay limit in kilobytes, when the message exceeds it.
    public let relayLimitKilobytes: Int64?
    /// The message with the photo at Small would fit the relay: offer **Use Small**.
    public let smallFitsRelay: Bool
    /// The message is larger than this app sends at all.
    public let exceedsSendLimit: Bool
    /// The selected relay announced limits the message fits: it can wait there when the
    /// recipient is offline.
    public let fitsRelay: Bool
    /// The quality of the video the message carries, which the texts name; nil without a video.
    public let videoQuality: PhotoQuality?
    /// Whether that video is sent as it is in Files, so that no quality and no cut can help.
    public let isVideoFromFiles: Bool

    /// Decides for a message.
    ///
    /// - Parameters:
    ///   - total: The exact packed length of the message as composed.
    ///   - smallTotal: The packed length with the photo at Small, when there is a photo that is
    ///     not at Small now; nil otherwise.
    ///   - relay: The relay the engine selected, if any.
    ///   - videoQuality: The quality of the message's video; nil without a video.
    ///   - isVideoFromFiles: Whether that video was added from Files on iPhone or iPad.
    ///   - sendLimit: The largest packed length the app sends.
    public init(
        total: Int, smallTotal: Int?, relay: RelaySelection?, videoQuality: PhotoQuality? = nil,
        isVideoFromFiles: Bool = false, sendLimit: Int = AttachmentLimitDecision.maximumMessageSize
    ) {
        self.total = total
        self.videoQuality = videoQuality
        self.isVideoFromFiles = isVideoFromFiles
        exceedsTypicalDirectLimit = total > MessageSizing.typicalDirectLimit
        exceedsSendLimit = total > sendLimit
        if let relay, !relay.accepts(depositLength: MessageSizing.depositLength(packedLength: total)) {
            exceedsRelayLimit = true
            relayLimitKilobytes = relay.transferLimit
            fitsRelay = false
            smallFitsRelay = smallTotal.map { relay.accepts(depositLength: MessageSizing.depositLength(packedLength: $0)) } ?? false
        } else {
            exceedsRelayLimit = false
            relayLimitKilobytes = nil
            fitsRelay = relay?.transferLimit != nil
            smallFitsRelay = false
        }
    }

    /// The decision made earlier for a message that waits for the answer to Send directly?.
    init(total: Int, exceedsRelayLimit: Bool, relayLimitKilobytes: Int64?, videoQuality: PhotoQuality?) {
        self.total = total
        self.exceedsRelayLimit = exceedsRelayLimit
        self.relayLimitKilobytes = relayLimitKilobytes
        self.videoQuality = videoQuality
        exceedsTypicalDirectLimit = total > MessageSizing.typicalDirectLimit
        exceedsSendLimit = false
        fitsRelay = false
        smallFitsRelay = false
        isVideoFromFiles = false
    }

    /// Largest packed message the app sends: 25 MB, segmented above 1 MiB.
    public static let maximumMessageSize = 25_000_000

    /// Whether sending needs the user's confirmation that it goes directly only (Send
    /// directly?). A message the selected relay takes needs none, whatever its size: it goes
    /// like any other, and the notice still warns above the typical direct limit.
    public var needsDirectConfirmation: Bool {
        !exceedsSendLimit && (exceedsRelayLimit || (exceedsTypicalDirectLimit && !fitsRelay))
    }

    /// Whether the composer shows the amber notice. A video over the typical direct limit alone
    /// shows none when the relay takes the message: there is nothing left to say or to decide.
    public var showsNotice: Bool {
        if videoQuality != nil { return needsDirectConfirmation || exceedsSendLimit }
        return exceedsTypicalDirectLimit || exceedsRelayLimit || exceedsSendLimit
    }

    /// The notice title: "Over the 256 KB relay limit", "Over 1 MB" or "Too large to send"; with
    /// a video "Large message" or "Message too large".
    public var noticeTitle: String {
        if exceedsSendLimit { return videoQuality == nil ? "Too large to send" : "Message too large" }
        if exceedsRelayLimit, let limit = relayLimitKilobytes { return "Over the \(AttachmentSizeText.limit(kilobytes: limit)) relay limit" }
        if exceedsRelayLimit { return "Over the relay limit" }
        return videoQuality == nil ? "Over 1 MB" : "Large message"
    }

    /// The notice text.
    public var noticeDetail: String {
        if let videoQuality { return videoNoticeDetail(videoQuality) }
        if exceedsSendLimit {
            return "Messages can be up to \(AttachmentSizeText.amount(Self.maximumMessageSize)). Remove an item or send files in separate messages."
        }
        var lines: [String] = []
        if exceedsTypicalDirectLimit {
            lines.append("Over 1 MB. The recipient’s default settings may block this message.")
        }
        if needsDirectConfirmation {
            lines.append("Send directly when a link is available.")
        }
        return lines.joined(separator: " ")
    }

    /// The notice text of a message with a video at `quality`.
    private func videoNoticeDetail(_ quality: PhotoQuality) -> String {
        if exceedsSendLimit {
            if isVideoFromFiles {
                return "Choose a smaller file or remove an attachment to stay within \(AttachmentSizeText.amount(Self.maximumMessageSize))."
            }
            return (quality == .small ? "Shorten" : "Choose Small, shorten")
                + " the video or remove a file to stay within \(AttachmentSizeText.amount(Self.maximumMessageSize))."
        }
        return needsDirectConfirmation ? "Send directly when a link is available." : ""
    }

    /// The body of the Send directly? confirmation of a message with a video.
    private var videoConfirmationText: String {
        var text = AttachmentSizeText.amount(total)
        if exceedsRelayLimit {
            text += " is over the " + (relayLimitKilobytes.map { AttachmentSizeText.limit(kilobytes: $0) + " " } ?? "") + "relay limit."
        } else {
            text += " total."
        }
        return text + " This message will wait for a direct link."
    }

    /// The body of the Send directly? confirmation.
    public func confirmationText(window hours: Int = 24) -> String {
        if videoQuality != nil { return videoConfirmationText }
        var text = "\(AttachmentSizeText.amount(total)) total."
        if exceedsTypicalDirectLimit {
            text += " Messages over 1 MB may be refused with default settings."
        }
        if exceedsRelayLimit, let limit = relayLimitKilobytes {
            text += " This exceeds the \(AttachmentSizeText.limit(kilobytes: limit)) relay limit."
        } else if exceedsRelayLimit {
            text += " This exceeds the relay limit."
        }
        text += " We’ll wait up to \(hours) hours for a direct link."
        return text
    }
}

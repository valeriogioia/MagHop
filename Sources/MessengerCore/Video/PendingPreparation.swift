// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What is still to be done before one of our messages can leave, when Send was tapped while its
/// photo or its video was being prepared (`design/Video-0.3.0.md`, "Send without waiting").
///
/// It is stored with the message, and says everything that was chosen at the tap, so that the work
/// goes on after the app was closed. While it is there the message was never given to the engine,
/// and each attachment in `items` has no file under its own name (see
/// `AttachmentFileStore.sourceURL`): a version of the app that does not know this field finds the
/// attachment missing and sends nothing.
public struct PendingPreparation: Codable, Equatable, Sendable {
    /// What the receipt names.
    public enum Kind: String, Codable, Sendable {
        /// "Preparing video…"
        case video
        /// "Preparing photo…"
        case photo
    }

    /// Why the message cannot leave as it is. Nothing goes on until the person does something.
    public enum Problem: String, Codable, Sendable {
        /// The preparation failed: it can be tried again.
        case failed
        /// The same preparation would fail again: only another choice helps.
        case failedForGood
        /// The metadata could not be removed, so the file must not be sent.
        case details
        /// The complete message is larger than the app sends.
        case tooLarge
        /// What was chosen never arrived on this device, or is gone.
        case sourceMissing
    }

    /// One attachment that is prepared, or was already, with the choices made for it.
    public struct Item: Codable, Equatable, Sendable {
        /// The attachment record of the message.
        public var attachmentID: UUID
        /// The name of what was chosen.
        public var sourceName: String
        /// The quality to send at. A picture beside the photo keeps its size: Original.
        public var quality: PhotoQuality
        /// The part of a video to send; nil for all of it.
        public var range: VideoRange?
        /// Whether the metadata is removed.
        public var removesMetadata: Bool
        /// Whether what was chosen is still being loaded, from Photos for example.
        public var isLoading = false
        /// Whether the file to send is ready, still under its hidden name.
        public var isDone = false
    }

    /// The question "Send directly?", asked once the size is known.
    public struct DirectChoice: Codable, Equatable, Sendable {
        /// The exact packed length of the message.
        public var total: Int
        /// Whether the selected relay does not take it; otherwise no relay is known that does.
        public var exceedsRelayLimit: Bool
        /// The limit that relay announced, in kilobytes.
        public var relayLimitKilobytes: Int64?
    }

    /// What the receipt names: the video when there is one to prepare.
    public var kind: Kind
    /// The attachments that were not ready at the tap, and a photo or video beside them that was.
    public var items: [Item]
    /// Why it stopped; nil while it goes on or waits for `directChoice`.
    public var problem: Problem?
    /// The attachment that `problem` is about, when it is about one.
    public var problemItem: UUID?
    /// The answer it waits for before anything is sent.
    public var directChoice: DirectChoice?
    /// Set once the still picture was drawn after the message was sent, so that its bubble shows it.
    var hasLatePoster: Bool?

    /// Creates the state of a message that was just accepted.
    init(kind: Kind, items: [Item]) {
        self.kind = kind
        self.items = items
    }

    /// Whether every attachment is ready.
    var isDone: Bool {
        items.allSatisfy(\.isDone)
    }

    /// Whether work is due: nothing failed and no answer is awaited.
    var isRunning: Bool {
        problem == nil && directChoice == nil
    }

    /// Whether the same message can be tried again without a change.
    public var canRetry: Bool {
        problem == nil || problem == .failed
    }

    /// "Preparing video…", in the receipt.
    public var text: String {
        kind == .video ? "Preparing video…" : "Preparing photo…"
    }

    /// The same for VoiceOver, once.
    var announcement: String {
        kind == .video ? "Preparing video." : "Preparing photo."
    }

    /// The sentence under "Not sent"; nil without a problem.
    public var problemText: String? {
        switch problem {
        case nil:
            return nil
        case .failed?, .sourceMissing?:
            return kind == .video ? VideoText.notPrepared : "Couldn’t prepare photo."
        case .failedForGood?:
            return kind == .video ? VideoText.notPrepared : AttachmentDraft.PhotoMetadataError(name: nil).text
        case .details?:
            let item = items.first { $0.attachmentID == problemItem }
            // The video comes first; what follows it are pictures beside it.
            if kind == .video, let item, item == items.first { return VideoText.metadataNotRemoved(item.sourceName) }
            return AttachmentDraft.PhotoMetadataError(chosenName: item?.sourceName).text
        case .tooLarge?:
            guard kind == .video else { return "Message too large. Choose Small or remove an item." }
            return items.first?.quality == .small ? VideoText.tooLargeAtSmall : VideoText.tooLarge
        }
    }

    /// What VoiceOver says once when the problem appears: the reason and the way on.
    var problemAnnouncement: String? {
        problemText.map { "\($0) \(canRetry ? "Try again" : "Edit draft")." }
    }

    /// The reason stored as the delivery state, for a version of the app that does not know
    /// `problem`.
    var failureReason: String {
        switch problem {
        case .tooLarge?: OutboundStatus.tooLargeReason
        default: kind == .video ? "The video could not be prepared" : "The photo could not be prepared"
        }
    }

    /// The reason of a message that was not ready, or not answered, within its 24 hours.
    var expiryReason: String {
        if directChoice != nil { return "Send directly was not confirmed within 24 hours" }
        return kind == .video ? "The video was not prepared within 24 hours" : "The photo was not prepared within 24 hours"
    }

    /// The size decision that `directChoice` stands for, with its texts.
    func decision(videoQuality: PhotoQuality?) -> AttachmentLimitDecision? {
        directChoice.map {
            AttachmentLimitDecision(
                total: $0.total, exceedsRelayLimit: $0.exceedsRelayLimit, relayLimitKilobytes: $0.relayLimitKilobytes, videoQuality: videoQuality
            )
        }
    }

    /// The text of the question; nil when nothing is asked.
    public var directChoiceText: String? {
        decision(videoQuality: kind == .video ? items.first?.quality ?? .small : nil)?.confirmationText()
    }
}

extension StoredMessage {
    /// Whether the message was accepted but its photo or video is not ready, or waits for an
    /// answer: nothing of it was sent, and nothing of it can be opened, saved or shared.
    public var isAwaitingPreparation: Bool {
        preparation != nil
    }
}

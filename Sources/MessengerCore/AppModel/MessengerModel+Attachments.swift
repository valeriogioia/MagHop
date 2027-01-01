// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Photos, files and voice notes (`mvp-attachment-*` boards): drafts, sending with the size
/// decisions, receiving with checks before preview, transfer progress, and local removal.
extension MessengerModel {
    // MARK: Drafts

    /// The attachments of a conversation's unsent message, with its video.
    public func attachmentDraft(for destination: Data) -> AttachmentDraft {
        (attachmentDrafts[destination] ?? AttachmentDraft()).with(video: videoDrafts[destination])
    }

    /// Keeps the attachments of a conversation's unsent message while the app runs, also while
    /// a system picker or a permission prompt is shown. Its video is not taken from `draft`: the
    /// model keeps that itself (see `MessengerModel+Videos`).
    public func setAttachmentDraft(_ draft: AttachmentDraft, for destination: Data) {
        let draft = draft.with(video: nil)
        attachmentDrafts[destination] = draft.isEmpty ? nil : draft
        preparePhotos(in: destination)
    }

    /// What became of an image chosen as a photo.
    public enum PhotoAddResult: Equatable, Sendable {
        /// It is the draft's photo now. It is encoded silently; Send need not wait for it.
        case photo
        /// It joined as a file, because the draft got another photo or a video meanwhile.
        case file
        /// It is not an image that can be read.
        case unreadable
        /// The draft holds as many files as a message carries.
        case full
    }

    /// Makes an image the photo of a conversation's draft at Small, in place of its photo or its
    /// video, and encodes it after this returns. The caller has asked about replacing. What else was
    /// added or removed meanwhile stays so, also when the conversation was left.
    @discardableResult
    public func setDraftPhoto(_ data: Data, name: String?, to destination: Data) async -> PhotoAddResult {
        let (photo, video) = (attachmentDrafts[destination]?.photo, videoDrafts[destination]?.id)
        guard await Self.isPhoto(data) else { return .unreadable }
        var draft = attachmentDrafts[destination] ?? AttachmentDraft()
        // Nobody was asked about one that came meanwhile.
        if let current = videoDrafts[destination]?.id, current != video {
            return addDraftPicture(data, name: name, to: destination) ? .file : .full
        }
        if let current = draft.photo, current.source != photo?.source {
            return addDraftPicture(data, name: name, to: destination) ? .file : .full
        }
        draft.choosePhoto(data, name: name, removingMetadata: removesMediaMetadata)
        setAttachmentDraft(draft, for: destination)
        removeVideo(for: destination)
        return .photo
    }

    /// Adds an image to a conversation's draft as a file that follows Remove metadata, so that
    /// it replaces nothing. Returns false when the draft holds as many files as a message carries.
    @discardableResult
    public func addDraftPicture(_ data: Data, name: String?, to destination: Data) -> Bool {
        var draft = attachmentDraft(for: destination)
        let fallback = StoredAttachment.photoName(format: PhotoEncoder.format(of: data) ?? "jpg")
        guard draft.addPicture(name: name ?? fallback, data: data) else { return false }
        setAttachmentDraft(draft, for: destination)
        return true
    }

    /// Whether bytes are an image that can be shown, checked off the main thread.
    @concurrent
    public static func isPhoto(_ data: Data) async -> Bool {
        PhotoEncoder.validate(data) != nil
    }

    /// Settings → Privacy → Remove metadata.
    public var removesMediaMetadata: Bool {
        settings.removesMediaMetadata
    }

    /// Turns Remove metadata on or off. It applies to every photo and video sent from now on, also
    /// those already in a draft, which are prepared again with their sizes; messages already sent
    /// stay as they are, through their retries.
    public func setRemovesMediaMetadata(_ enabled: Bool) {
        guard settings.removesMediaMetadata != enabled else { return }
        var updated = settings
        updated.removesMediaMetadata = enabled
        settings = updated
        store.updateSettings(updated)
        saveNow()
        for destination in Array(attachmentDrafts.keys) {
            attachmentDrafts[destination]?.photoProblem = nil
            preparePhotos(in: destination)
        }
        for destination in Array(videoDrafts.keys) {
            followMetadataSetting(ofVideoFor: destination)
        }
    }

    /// Encodes the photo of a conversation's draft and the pictures beside it when they are not
    /// encoded for their quality and Remove metadata, one round after the other until they are.
    /// Nothing shows meanwhile; a picture that cannot be sent this way is named in the draft.
    private func preparePhotos(in destination: Data) {
        guard photoWork.drafts[destination] == nil, let draft = attachmentDrafts[destination], draft.photoProblem == nil,
              draft.needsPhotoWork(removed: settings.removesMediaMetadata) else { return }
        let id = UUID()
        let encode = photoWork.encode
        photoWork.drafts[destination] = id
        let removed = settings.removesMediaMetadata
        Task { [weak self] in
            let result: Result<AttachmentDraft, AttachmentDraft.PhotoMetadataError>
            do throws(AttachmentDraft.PhotoMetadataError) {
                result = .success(try await draft.settingPhotoMetadata(removed: removed, encode: encode))
            } catch {
                result = .failure(error)
            }
            // The message was sent meanwhile: it does the rest of the work itself.
            guard let self, self.photoWork.drafts[destination] == id else { return }
            self.photoWork.drafts[destination] = nil
            guard var current = self.attachmentDrafts[destination] else { return }
            switch result {
            case .success(let encoded):
                // What was added to the draft meanwhile stays; a newer choice is followed next.
                current.takePhotoMetadata(from: encoded, madeFrom: draft)
            case .failure(let problem):
                // Of the same pictures and the same choice only.
                if current == draft, removed == self.settings.removesMediaMetadata {
                    current.photoProblem = problem
                    self.announce(problem.text)
                }
            }
            self.setAttachmentDraft(current, for: destination)
        }
    }

    /// The largest message with attachments the engine sends.
    public var maximumMessageSize: Int {
        (engine as? any AttachmentSending)?.maximumMessageSize ?? AttachmentLimitDecision.maximumMessageSize
    }

    /// The size decision for a draft with `caption`, against the relay selected now. A new
    /// message carries the delivery receipt marker when the setting is on and the engine adds
    /// it (`newMessagesCarryReceiptMarker`), and the size counts it.
    public func limitDecision(caption: String, draft: AttachmentDraft) -> AttachmentLimitDecision {
        let marker = newMessagesCarryReceiptMarker
        let smallTotal: Int?
        if let photo = draft.photo, photo.quality != .small, photo.encodings[.small] != nil {
            smallTotal = draft.total(caption: caption, photoQuality: .small, carriesReceiptMarker: marker)
        } else {
            smallTotal = nil
        }
        return AttachmentLimitDecision(
            total: draft.total(caption: caption, carriesReceiptMarker: marker), smallTotal: smallTotal, relay: relay,
            videoQuality: draft.video?.quality, isVideoFromFiles: draft.video?.isFromFiles == true,
            sendLimit: maximumMessageSize
        )
    }

    /// Whether a new message will carry the marker "accepts delivery receipts": the setting is
    /// on and the engine handles receipts (it adds the marker as it builds the message).
    public var newMessagesCarryReceiptMarker: Bool {
        settings.sendsDeliveryReceipts && engine is any DeliveryReceiptHandling
    }

    /// Whether a new message asks for a delivery receipt, to store with it before the engine gets it;
    /// nil when the engine does not handle receipts.
    var receiptChoiceOfNewMessages: Bool? {
        engine is any DeliveryReceiptHandling ? newMessagesCarryReceiptMarker : nil
    }

    // MARK: Sending

    /// Why a message with attachments was not sent.
    public enum AttachmentSendResult: Equatable, Sendable {
        /// Stored, and handed to the engine unless its photo or video is still being prepared.
        case sent
        /// The size needs the user's confirmation first (Send directly?).
        case needsDirectConfirmation(AttachmentLimitDecision)
        /// Nothing to send, the caption is too long, an attachment is known not to work, or the
        /// message exceeds the send limit.
        case refused
        /// The attachments could not be saved on this device.
        case storageFailed
    }

    /// Sends a caption with attachments as one message. Messages over the relay's limit, or over
    /// the typical direct limit with no relay known to take them, need `sendDirectly` (the user
    /// confirmed Send directly?, see `AttachmentLimitDecision.needsDirectConfirmation`); the choice
    /// is stored with the message and kept on every retry. The attachments are stored privately
    /// first, then the message, then it goes to the engine. The draft of the conversation is
    /// cleared on success.
    ///
    /// A photo or a video that is still being prepared does not hold it up: the message is
    /// accepted and stored at once, and leaves when it is ready (see
    /// `MessengerModel+Preparation`). Its size is decided then.
    ///
    /// - Parameter byRadio: The answer to `radioFileQuestion(caption:draft:)`; nil when nothing was
    ///   asked. Without a yes our radio does not carry the message.
    @discardableResult
    public func send(_ text: String, attachments draft: AttachmentDraft, sendDirectly: Bool, byRadio: Bool? = nil, to destination: Data) async
        -> AttachmentSendResult {
        var draft = draft
        guard !draft.isEmpty else {
            return await send(text, to: destination) ? .sent : .refused
        }
        let caption = MessageDraft(text: text, limit: maximumContentLength)
        guard !caption.isTooLong, destination.count == 16, !isBlocked(destination) else { return .refused }
        // Never an earlier video while a new one is loaded in its place, or one that was removed.
        guard draft.video.map({ $0.id == videoDrafts[destination]?.id }) ?? true else { return .refused }
        // The setting as it is now decides, also for a photo or a video chosen before it changed.
        let removed = settings.removesMediaMetadata
        if draft.video != nil {
            followMetadataSetting(ofVideoFor: destination)
            draft.video = videoDrafts[destination]
        }
        guard !draft.isBlocked else { return .refused }
        let body = caption.isBlank ? "" : text
        guard draft.isReady, !draft.needsPhotoWork(removed: removed), draft.video?.followsMetadata(removed: removed) ?? true else {
            return sendWhilePreparing(body, attachments: draft, sendDirectly: sendDirectly, byRadio: byRadio, to: destination)
        }
        let decision = limitDecision(caption: body, draft: draft)
        guard !decision.exceedsSendLimit else { return .refused }
        if decision.needsDirectConfirmation, !sendDirectly {
            return .needsDirectConfirmation(decision)
        }
        // The draft's reply target, checked again now: a source that disappeared stops the send.
        let reference = takeReplyReference(for: destination)
        guard !reference.stop else { return .refused }
        let id = UUID()
        let sentAt = now()
        let records: [StoredAttachment]
        do {
            records = try store.attachmentFiles.store(draft.outgoing, messageID: id)
        } catch {
            store.attachmentFiles.removeAll(messageID: id)
            storageError = "Could not save the attachments: \(error.localizedDescription)"
            return .storageFailed
        }
        if let poster = draft.video?.poster, let record = records.first(where: \.isVideo) {
            try? store.attachmentFiles.writePoster(poster, messageID: id, attachmentID: record.id)
        }
        let stored = store.addOutbound(
            id: id, to: destination, text: body, at: sentAt, attachments: records, encodedSize: decision.total,
            sendsDirectly: sendDirectly ? true : nil, radioChoice: radioChoice(byRadio: byRadio), reply: reference.reply, requestsReceipt: receiptChoiceOfNewMessages
        )
        finishReply(for: destination)
        attachmentDrafts[destination] = nil
        if let sent = draft.video?.id, videoDrafts[destination]?.id == sent {
            removeVideo(for: destination)
        }
        setDraft("", for: destination)
        saveNow()
        reloadPeers()
        reloadConversation(destination)
        noteStatusConversation(with: destination)
        await dispatchOutbound(stored, resuming: false)
        return .sent
    }

    /// Hands a stored message with attachments to the engine: its text, the bytes read back
    /// from the attachment store (the same message hash as before), and the Send directly
    /// choice. A message whose attachments are gone fails.
    func sendWithAttachments(_ message: StoredMessage, resumingFrom lastAttempt: Date?) async {
        guard let records = message.attachments,
              let fields = store.attachmentFiles.fields(for: records, messageID: message.id) else {
            failLocally(message.id, reason: "The attachments are no longer on this device")
            return
        }
        guard let engine = engine as? any AttachmentSending else {
            failLocally(message.id, reason: "This version cannot send attachments")
            return
        }
        let directOnly = message.sendsDirectly == true
        if let lastAttempt {
            await engine.resume(
                id: message.id, to: message.peer, content: message.text, attachments: fields, directOnly: directOnly,
                sentAt: message.date, retryUntil: message.retryDeadline, lastAttemptAt: lastAttempt
            )
        } else {
            await engine.send(
                id: message.id, to: message.peer, content: message.text, attachments: fields, directOnly: directOnly,
                sentAt: message.date, retryUntil: message.retryDeadline
            )
        }
    }

    /// Whether Try again can send a message's attachments: none was removed and every file is
    /// still stored. A message refused for its size is never sent again unchanged (Edit
    /// message instead).
    public func canResendAttachments(of message: StoredMessage) -> Bool {
        guard let records = message.attachments else { return true }
        if message.isAwaitingPreparation { return canPrepareAgain(message) }
        if case .failed(let reason)? = message.delivery, reason == OutboundStatus.tooLargeReason { return false }
        return store.attachmentFiles.fields(for: records, messageID: message.id) != nil
    }

    /// Marks a message failed without the engine.
    private func failLocally(_ id: UUID, reason: String) {
        if let message = store.updateOutbound(id: id, status: .failed(reason: reason)) {
            saveNow()
            reloadConversation(message.peer)
        }
    }

    /// Turns a failed message back into a draft so that its payload can be reduced (Edit
    /// message): the caption and the attachments return to the composer, the photo and the video
    /// at Original. The failed message stays.
    @discardableResult
    public func editMessage(messageID: UUID) -> Bool {
        guard let message = store.outboundMessage(id: messageID), let all = message.attachments, !message.isAwaitingPreparation else {
            return false
        }
        let video = message.video
        let records = all.filter { $0.id != video?.id }
        guard let fields = store.attachmentFiles.fields(for: records, messageID: messageID),
              video.map({ hasLocalCopy($0, of: message) }) ?? true else { return false }
        removeVideo(for: message.peer)
        if let video, let url = attachmentURL(video, of: message) {
            // In the tray before this returns, so that the text cannot go without it.
            let choice = beginChoice(
                name: video.name, quality: .original, isFromFiles: video.isFromFiles == true, for: message.peer
            )
            Task {
                let result = await loadVideo(choice, for: message.peer) { try PickedVideo(copying: url, name: video.name) }
                if case .notVideo(let picked) = result { picked.discard() }
                if result != .added, result != .superseded { storageError = VideoText.unreadable }
            }
        }
        setAttachmentDraft(AttachmentDraft.restoring(records, fields: fields), for: message.peer)
        setDraft(message.text, for: message.peer)
        return true
    }

    // MARK: Receiving

    /// Stores a received message with its attachments: every attachment is checked before it
    /// can be previewed and its bytes go to the private store. Returns nil for a duplicate.
    func storeInbound(_ inbound: InboundMessage, read: Bool) -> StoredMessage? {
        let fields = inbound.attachments
        // Messages one inbox check downloads from a relay form one batch per conversation.
        let batch = inbound.route == .propagated ? inboxCheckID : nil
        guard !fields.isEmpty else {
            return store.addInbound(inbound, read: read, batch: batch)
        }
        guard !store.hasReceived(messageHash: inbound.messageHash) else { return nil }
        let id = UUID()
        var records: [StoredAttachment] = []
        for (record, data) in markingVideo(ReceivedAttachments.records(for: fields)) {
            var kept = record
            do {
                try store.attachmentFiles.write(data, messageID: id, attachmentID: record.id)
            } catch {
                kept.isRemoved = true
            }
            records.append(kept)
        }
        let size = MessageSizing.packedLength(content: inbound.content, title: inbound.title, attachments: fields)
        guard let message = store.addInbound(inbound, read: read, id: id, attachments: records, encodedSize: size, batch: batch) else {
            store.attachmentFiles.removeAll(messageID: id)
            return nil
        }
        // A complete message from the sender replaces its transfer placeholders.
        inboundTransfers[inbound.source] = inboundTransfers[inbound.source]?.filter {
            if case .receiving = $0.state { return true }
            return false
        }
        if inboundTransfers[inbound.source]?.isEmpty == true {
            inboundTransfers[inbound.source] = nil
        }
        return message
    }

    // MARK: Transfers

    /// Applies the progress or the interruption of a message's transfer, and announces the
    /// start, each quarter and an interruption once.
    func handleOutboundTransfer(id: UUID, state: OutboundTransferState) {
        let previous = outboundTransfers[id]
        outboundTransfers[id] = state
        switch state {
        case .progress(let progress):
            let before: Int?
            if case .progress(let earlier)? = previous { before = earlier.milestone } else { before = nil }
            if before == nil {
                announce("Sending attachments")
            } else if let before, progress.milestone > before, progress.milestone < 100 {
                announce("Sending, \(progress.milestone) percent")
            }
        case .interrupted:
            if previous != .interrupted {
                announce("Transfer interrupted")
            }
        }
    }

    /// Clears a message's transfer state once its status settles.
    func settleOutboundTransfer(id: UUID, status: OutboundStatus) {
        guard let state = outboundTransfers[id] else { return }
        switch status {
        case .sent, .delivered, .storedForDelivery:
            // The engine reports a link transfer Sent only once its last part went out, so no
            // bar is left under the receipt.
            outboundTransfers[id] = nil
            if case .progress = state {
                announce("Attachments sent")
            }
        case .failed, .relayFailed:
            outboundTransfers[id] = nil
        case .retrying, .storageUnconfirmed:
            if case .progress(let progress) = state, progress.completed < progress.total {
                outboundTransfers[id] = .interrupted
            }
        case .queued, .waitingForPath, .preparing, .sendingToRelay:
            break
        }
    }

    /// Forgets what the engine does next for a message once it ended or a relay holds it.
    func settleOutboundAttempt(id: UUID, status: OutboundStatus) {
        switch status {
        case .delivered, .storedForDelivery, .failed, .relayFailed:
            outboundAttempts[id] = nil
        case .queued, .waitingForPath, .sent, .preparing, .sendingToRelay, .storageUnconfirmed, .retrying:
            break
        }
    }

    /// What the engine does next for one of our messages still in progress; nil when the
    /// message ended or the engine reported nothing.
    public func attemptState(for message: StoredMessage) -> OutboundAttemptState? {
        guard message.delivery?.isInProgress == true else { return nil }
        if radioTextWait(for: message) == .contact { return .waitingForContact }
        let attempt = outboundAttempts[message.id]
        // Something else may come first, which `radioTextWait(for:)` tells.
        return attempt == .waitingForContact ? .waitingForConnection : attempt
    }

    /// The transfer line under one of our messages: the last reported transfer state, unless
    /// the message's delivery state already says it went out or ended (see
    /// `OutboundTransferState.visible(_:delivery:)`).
    public func visibleOutboundTransfer(for message: StoredMessage) -> OutboundTransferState? {
        OutboundTransferState.visible(outboundTransfers[message.id], delivery: message.delivery)
    }

    /// Applies a report about a message arriving from an identified sender.
    func handleInboundTransfer(_ transfer: InboundTransfer) {
        guard let sender = transfer.sender else { return }
        var list = inboundTransfers[sender] ?? []
        let existing = list.firstIndex { $0.id == transfer.id }
        switch transfer.state {
        case .completed, .cancelled:
            if let existing { list.remove(at: existing) }
        case .receiving, .refused, .interrupted:
            if case .refused = transfer.state { announce("Attachment too large") }
            if case .interrupted = transfer.state { announce("Download interrupted") }
            if let existing { list[existing] = transfer } else { list.append(transfer) }
        }
        // A failed download keeps only its placeholder; its partial data was discarded.
        inboundTransfers[sender] = list.isEmpty ? nil : Array(list.suffix(8))
    }

    /// Removes the placeholder of a refused or interrupted transfer.
    public func dismissInboundTransfer(_ id: Data, from sender: Data) {
        inboundTransfers[sender]?.removeAll { $0.id == id }
        if inboundTransfers[sender]?.isEmpty == true { inboundTransfers[sender] = nil }
    }

    /// Prepares an editable request to resend in the sender's composer (Ask to resend), and
    /// removes the placeholder. Nothing is sent until the user sends it.
    public func askToResend(_ id: Data, from sender: Data) {
        dismissInboundTransfer(id, from: sender)
        let request = Self.resendRequest(limit: inboundLimitText)
        let current = draft(for: sender)
        setDraft(current.isEmpty ? request : current + "\n" + request, for: sender)
    }

    /// The text of an Ask to resend request.
    public static func resendRequest(limit: String) -> String {
        "Your attachment didn’t arrive. Could you send it again, smaller than \(limit)?"
    }

    /// The largest message this device accepts, as shown ("25 MB").
    public var inboundLimitText: String {
        AttachmentSizeText.item(EngineConfiguration().maximumIncomingResourceSize)
    }

    // MARK: Local copies

    /// The bytes of an attachment, from the private store; nil when removed.
    public func attachmentData(_ attachment: StoredAttachment, of message: StoredMessage) -> Data? {
        guard !attachment.isRemoved else { return nil }
        return store.attachmentFiles.read(messageID: message.id, attachmentID: attachment.id)
    }

    /// The private file of an attachment, for reading off the main thread; nil when removed.
    public func attachmentURL(_ attachment: StoredAttachment, of message: StoredMessage) -> URL? {
        guard !attachment.isRemoved else { return nil }
        return store.attachmentFiles.url(messageID: message.id, attachmentID: attachment.id)
    }

    /// Bytes the local copies of a message's attachments take on this device.
    public func localAttachmentBytes(of message: StoredMessage) -> Int {
        store.attachmentFiles.bytes(messageID: message.id)
    }

    /// Removes the local copies of a message's attachments (Remove attachments…), after the
    /// user confirmed. The caption, the receipt and the attachment records stay; exported
    /// copies are not touched. Returns the bytes freed, or nil when nothing was removed.
    @discardableResult
    public func removeAttachments(messageID: UUID, peer: Data) -> Int? {
        guard let message = store.messages(with: peer).first(where: { $0.id == messageID }), message.hasLocalAttachments,
              !message.isAwaitingPreparation else {
            return nil
        }
        let freed = store.attachmentFiles.removeAll(messageID: messageID)
        // The local transcript goes with the recording (RM-088).
        voiceTranscription.discard(messageID: messageID, attachmentIDs: message.attachments?.map(\.id) ?? [])
        store.updateMessage(id: messageID, peer: peer) { message in
            guard var records = message.attachments else { return false }
            for index in records.indices {
                records[index].isRemoved = true
            }
            message.attachments = records
            return true
        }
        saveNow()
        reloadConversation(peer)
        announce("Attachments removed")
        return freed
    }
}

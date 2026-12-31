// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The photos being encoded.
struct PhotoWork {
    /// The encoding, off the main thread; tests hold it.
    var encode: AttachmentDraft.PhotoEncoding = {
        try await AttachmentDraft.encodePhoto($0, quality: $1, removingMetadata: $2)
    }
    /// The running encoding of each conversation's draft.
    var drafts: [Data: UUID] = [:]
    /// The running encoding of each message that waits for it.
    var messages: [UUID: (id: UUID, task: Task<Void, Never>)] = [:]
}

/// Messages that were sent before their photo or video was ready (`design/Video-0.3.0.md`, "Send
/// without waiting").
///
/// Send stores the message at once, with the sources of what is not ready and every choice made for
/// them, and clears the draft. The bubble says "Preparing video…" until the work ends; then the
/// complete message is measured, and goes to the engine or asks what the draft would have asked.
/// A message without `StoredMessage.preparation` is a normal one from there on, with the same bytes
/// as if Send had waited.
extension MessengerModel {
    // MARK: Send

    /// Stores a message whose photo or video is not ready, and goes on preparing it. Everything up
    /// to the stored message happens in one step, so that nothing typed or chosen from now on
    /// belongs to it. `draft` is the one on screen, checked by `send`.
    func sendWhilePreparing(_ text: String, attachments draft: AttachmentDraft, sendDirectly: Bool, byRadio: Bool, to destination: Data) -> AttachmentSendResult {
        var draft = draft
        let isLoading = draft.video != nil && videoWork.choices[destination] == draft.video?.id
        if isLoading {
            // What the video replaces, which leaves the tray only once its file is there.
            draft.removePhoto()
            draft.removeVoice()
        }
        // The draft's reply target, checked again now: a source that disappeared stops the send.
        let reference = takeReplyReference(for: destination)
        guard !reference.stop else { return .refused }
        let id = UUID()
        let stored: (records: [StoredAttachment], preparation: PendingPreparation)
        do {
            stored = try storePending(draft, isLoading: isLoading, messageID: id)
        } catch {
            store.attachmentFiles.removeAll(messageID: id)
            storageError = "Could not save the attachments: \(error.localizedDescription)"
            return .storageFailed
        }
        store.addOutbound(
            id: id, to: destination, text: text, at: now(), attachments: stored.records, sendsDirectly: sendDirectly ? true : nil,
            sendsByRadio: byRadio ? true : nil, reply: reference.reply, preparation: stored.preparation
        )
        finishReply(for: destination)
        handOver(draft.video, isLoading: isLoading, from: destination, to: id, isPending: stored.preparation.kind == .video)
        photoWork.drafts[destination] = nil
        attachmentDrafts[destination] = nil
        setDraft("", for: destination)
        saveNow()
        reloadPeers()
        reloadConversation(destination)
        noteStatusConversation(with: destination)
        announce(stored.preparation.announcement)
        startPreparation(of: id, keepingAttempt: true)
        return .sent
    }

    /// Writes what `draft` holds into the folder of a new message: the photo and the video under
    /// hidden names, with their sources, and what never needs work under its own. The records are in
    /// the order of `AttachmentFileStore.store`; one that is not ready has no size.
    private func storePending(
        _ draft: AttachmentDraft, isLoading: Bool, messageID: UUID
    ) throws -> (records: [StoredAttachment], preparation: PendingPreparation) {
        let files = store.attachmentFiles
        let removed = settings.removesMediaMetadata
        // What is ready, in the usual way.
        var ready = draft
        if let photo = draft.photo, photo.selected == nil || photo.removesMetadata != removed { ready.removePhoto() }
        if draft.video?.prepared == nil { ready.video = nil }
        for file in draft.files where !file.followsPhotoMetadata(removed: removed) { ready.removeFile(id: file.id) }
        var others = try files.store(ready.outgoing, messageID: messageID)[...]
        var records: [StoredAttachment] = []
        var items: [PendingPreparation.Item] = []

        /// Takes the record of the next attachment that was ready.
        func takeReady() {
            if let record = others.popFirst() { records.append(record) }
        }

        /// Hides the attachment that `takeReady` took, which cannot leave before the others, and keeps
        /// its source, written by `write`: Edit draft brings it back as it was chosen.
        func hold(_ item: (UUID) -> PendingPreparation.Item, write: (URL) throws -> Void) throws {
            guard let id = records.last?.id else { return }
            try write(files.sourceURL(messageID: messageID, attachmentID: id))
            try FileManager.default.moveItem(
                at: files.url(messageID: messageID, attachmentID: id), to: files.preparedURL(messageID: messageID, attachmentID: id)
            )
            items.append(item(id))
        }

        if let photo = draft.photo {
            if ready.photo != nil {
                takeReady()
                try hold({
                    .init(attachmentID: $0, sourceName: photo.sourceName, quality: photo.quality, removesMetadata: removed, isDone: true)
                }, write: { try files.write(photo.source, to: $0) })
            } else {
                let record = StoredAttachment(
                    kind: .image, name: photo.displayName, size: 0, format: "jpg", quality: photo.quality,
                    geometry: PhotoGeometry.read(photo.source)
                )
                try files.write(photo.source, to: files.sourceURL(messageID: messageID, attachmentID: record.id))
                records.append(record)
                items.append(.init(
                    attachmentID: record.id, sourceName: photo.sourceName, quality: photo.quality, removesMetadata: removed
                ))
            }
        }
        if let video = draft.video {
            if ready.video != nil {
                takeReady()
                if let poster = video.poster, let record = records.last {
                    try? files.writePoster(poster, messageID: messageID, attachmentID: record.id)
                }
                if let source = video.source {
                    try hold({
                        .init(
                            attachmentID: $0, sourceName: source.name, quality: video.quality, range: video.range,
                            removesMetadata: video.removesMetadata, isDone: true
                        )
                    }, write: { try files.copy(source.url, to: $0) })
                }
            } else {
                var record = StoredAttachment(
                    kind: .file, name: video.name, size: 0, duration: video.duration, quality: video.quality,
                    geometry: video.source?.facts.geometry, video: .playable
                )
                record.isFromFiles = video.isFromFiles ? true : nil
                if let source = video.source {
                    try files.copy(source.url, to: files.sourceURL(messageID: messageID, attachmentID: record.id))
                }
                try FileManager.default.createDirectory(
                    at: files.url(messageID: messageID, attachmentID: record.id).deletingLastPathComponent(), withIntermediateDirectories: true
                )
                if let poster = video.poster { try? files.writePoster(poster, messageID: messageID, attachmentID: record.id) }
                records.append(record)
                items.append(.init(
                    attachmentID: record.id, sourceName: video.name, quality: video.quality, range: video.range,
                    removesMetadata: video.removesMetadata, isLoading: isLoading
                ))
            }
        }
        for file in draft.files {
            let original = file.original
            if file.followsPhotoMetadata(removed: removed) {
                takeReady()
                guard file.isPicture else { continue }
                // Remove metadata may be turned on before Try again, which then works from the source.
                try hold({
                    .init(attachmentID: $0, sourceName: original.name, quality: .original, removesMetadata: removed, isDone: true)
                }, write: { try files.write(original.data, to: $0) })
                continue
            }
            let record = StoredAttachment(kind: .file, name: original.name, size: 0, isPicture: true)
            try files.write(original.data, to: files.sourceURL(messageID: messageID, attachmentID: record.id))
            records.append(record)
            items.append(.init(attachmentID: record.id, sourceName: original.name, quality: .original, removesMetadata: removed))
        }
        while !others.isEmpty { takeReady() }
        let isVideoPending = draft.video != nil && ready.video == nil
        return (records, PendingPreparation(kind: isVideoPending ? .video : .photo, items: items))
    }

    /// Takes the video of a sent draft out of the draft, with the work that goes on for it: the
    /// running preparation, or the file that is still being loaded, belongs to the message now.
    private func handOver(_ video: VideoDraft?, isLoading: Bool, from destination: Data, to messageID: UUID, isPending: Bool) {
        guard let video else { return }
        guard isPending else {
            // It was ready and is stored with the message.
            removeVideo(for: destination)
            return
        }
        if isLoading {
            videoWork.choices[destination] = nil
            videoWork.sentChoices[video.id] = messageID
            discardVideo(videoWork.replaced.removeValue(forKey: destination))
        } else if let request = video.request {
            let running = videoWork.attempts.first { $0.value.owner == .draft(destination) && $0.value.request == request }
            if let running {
                videoWork.attempts[running.key]?.owner = .message(messageID)
            } else {
                startAttempt(request, for: .message(messageID))
            }
        }
        endAttempts(of: .draft(destination))
        videoDrafts[destination] = nil
        if video.poster == nil, let source = video.source { drawPoster(from: source.url, name: source.name, for: messageID) }
    }

    /// Keeps the file of a video that arrived after its message was sent, and prepares it.
    func takeSource(_ source: VideoSource, for messageID: UUID) {
        let files = store.attachmentFiles
        // Nothing is written any more for an identity that was deleted.
        guard identityDeletion.isIdentityActive, let message = store.outboundMessage(id: messageID), message.isAwaitingPreparation,
              let record = message.video else {
            discardSource(source)
            return
        }
        do {
            try files.copy(source.url, to: files.sourceURL(messageID: messageID, attachmentID: record.id))
        } catch {
            discardSource(source)
            stopPreparation(of: messageID, problem: .sourceMissing)
            return
        }
        store.updatePreparation(id: messageID) { message, preparation in
            guard let index = preparation.items.firstIndex(where: { $0.attachmentID == record.id }) else { return false }
            preparation.items[index].isLoading = false
            preparation.items[index].sourceName = source.name
            Self.change(record.id, in: &message) {
                $0.name = source.name
                $0.duration = source.facts.duration
                $0.setGeometry(source.facts.geometry)
            }
            return true
        }
        saveNow()
        reloadConversation(message.peer)
        drawPoster(from: files.sourceURL(messageID: messageID, attachmentID: record.id), name: source.name, for: messageID)
        // It may have been stopped meanwhile; Try again finds the source then.
        discardSource(source)
        startPreparation(of: messageID)
    }

    /// Draws the still picture of a message's video, from where the part to send starts.
    private func drawPoster(from url: URL, name: String, for messageID: UUID) {
        guard let tools = videoTools, let message = store.outboundMessage(id: messageID), let record = message.video,
              let item = message.preparation?.items.first(where: { $0.attachmentID == record.id }) else { return }
        // The stored copy: the working one may go before the picture is drawn.
        let stored = store.attachmentFiles.sourceURL(messageID: messageID, attachmentID: record.id)
        let file = FileManager.default.fileExists(atPath: stored.path) ? stored : url
        Task { [weak self] in
            let poster = await tools.inspector.poster(
                of: file, name: name, at: item.range?.start ?? 0, maximumPixelSize: Self.videoPosterPixels
            )
            guard let self, let poster, self.store.outboundMessage(id: messageID) != nil else { return }
            try? self.store.attachmentFiles.writePoster(poster, messageID: messageID, attachmentID: record.id)
            self.store.updatePreparation(id: messageID) { _, preparation in
                preparation.hasLatePoster = true
                return true
            }
            self.reloadConversation(message.peer)
        }
    }

    // MARK: Work

    /// Whether the photo or the video of a sent message is being prepared or loaded now.
    var isPreparingMessages: Bool {
        !photoWork.messages.isEmpty
            || videoWork.attempts.values.contains { if case .message = $0.owner { true } else { false } }
            || videoWork.sentChoices.values.contains { store.outboundMessage(id: $0)?.delivery?.isInProgress == true }
    }

    /// Goes on with every message that waits for its photo or its video: after a launch, or when
    /// the deletion of the identity failed. What was stopped, failed or ran out of time stays so,
    /// and a question that was not answered stays a question.
    func resumePreparations() {
        expirePreparations()
        for message in store.messagesInPreparation() where isBlocked(message.peer) {
            store.markStopped(id: message.id)
            saveNow()
            reloadConversation(message.peer)
        }
        // The app ended before the file arrived. Those that were stopped or ran out of time are told
        // too: Try again cannot help them, Edit draft can.
        for message in store.messagesWithPreparation()
        where message.preparation?.items.contains(where: \.isLoading) == true && loadingChoice(of: message.id) == nil {
            stopPreparation(of: message.id, problem: .sourceMissing)
        }
        for message in store.messagesInPreparation() { startPreparation(of: message.id) }
    }

    /// The choice whose file is still being loaded for a message; nil when none will arrive.
    private func loadingChoice(of messageID: UUID) -> UUID? {
        videoWork.sentChoices.first { $0.value == messageID }?.key
    }

    /// Prepares what a message still needs, from its stored sources, or sends it when nothing is
    /// left to do. Does nothing for a message that was stopped, failed or waits for an answer.
    ///
    /// - Parameter keepingAttempt: Whether a video preparation that belongs to it already goes on.
    func startPreparation(of messageID: UUID, keepingAttempt: Bool = false) {
        if !keepingAttempt { endPreparation(of: messageID) }
        guard identityDeletion.isIdentityActive, let message = store.outboundMessage(id: messageID),
              message.delivery?.isInProgress == true, let preparation = message.preparation, preparation.isRunning else { return }
        schedulePreparationExpiry()
        backgroundActivity?.begin(.preparation(messageID))
        let files = store.attachmentFiles
        let due = preparation.items.filter { !$0.isDone && !$0.isLoading }
        for item in due where !FileManager.default.fileExists(atPath: files.sourceURL(messageID: messageID, attachmentID: item.attachmentID).path) {
            stopPreparation(of: messageID, problem: .sourceMissing, item: item.attachmentID)
            return
        }
        let video = message.video.flatMap { record in due.first { $0.attachmentID == record.id } }
        let isVideoRunning = videoWork.attempts.values.contains { $0.owner == .message(messageID) }
        if let video, !isVideoRunning {
            guard videoTools != nil else {
                stopPreparation(of: messageID, problem: .failedForGood, item: video.attachmentID)
                return
            }
            let source = files.sourceURL(messageID: messageID, attachmentID: video.attachmentID)
            startAttempt(for: .message(messageID), request: nil) { tools in
                let copy = try await tools.preparer.importVideo(from: source, name: video.sourceName)
                return VideoPreparationRequest(
                    source: copy, range: video.range, quality: video.quality, removesMetadata: video.removesMetadata
                )
            }
        }
        let photos = due.filter { $0 != video }
        if !photos.isEmpty { encodePhotos(photos, of: messageID) }
        if due.isEmpty, !preparation.items.contains(where: \.isLoading) {
            Task { await settlePreparation(of: messageID) }
        }
    }

    /// Encodes the photo and the pictures of a message, one after the other.
    private func encodePhotos(_ items: [PendingPreparation.Item], of messageID: UUID) {
        let id = UUID()
        let files = store.attachmentFiles
        let encode = photoWork.encode
        let task = Task { [weak self] in
            for item in items {
                let source = files.sourceURL(messageID: messageID, attachmentID: item.attachmentID)
                let encoded: Result<EncodedPhoto, any Error>
                do {
                    let data = try Data(contentsOf: source, options: .mappedIfSafe)
                    encoded = .success(try await encode(data, item.quality, item.removesMetadata))
                } catch {
                    encoded = .failure(error)
                }
                // Stopped, deleted or started again meanwhile.
                guard let self, self.photoWork.messages[messageID]?.id == id else { return }
                guard self.takePhoto(encoded, for: item, of: messageID) else { return }
            }
            guard let self, self.photoWork.messages[messageID]?.id == id else { return }
            self.photoWork.messages[messageID] = nil
            await self.settlePreparation(of: messageID)
        }
        photoWork.messages[messageID] = (id, task)
    }

    /// Keeps an encoded photo or picture of a message. Returns false when it failed, which stops
    /// the message.
    private func takePhoto(_ result: Result<EncodedPhoto, any Error>, for item: PendingPreparation.Item, of messageID: UUID) -> Bool {
        // The files of a message that is gone, for example from a chat that grew too long, went with it.
        guard store.outboundMessage(id: messageID)?.isAwaitingPreparation == true else {
            endPreparation(of: messageID)
            return false
        }
        let files = store.attachmentFiles
        let encoded: EncodedPhoto
        switch result {
        case .success(let photo):
            encoded = photo
        case .failure:
            stopPreparation(of: messageID, problem: item.removesMetadata ? .details : .failedForGood, item: item.attachmentID)
            return false
        }
        do {
            try files.write(encoded.data, to: files.preparedURL(messageID: messageID, attachmentID: item.attachmentID))
        } catch {
            stopPreparation(of: messageID, problem: .failed, item: item.attachmentID)
            return false
        }
        finishItem(item.attachmentID, of: messageID) { record in
            record.size = encoded.data.count
            if record.kind == .image {
                let stem = (item.sourceName as NSString).deletingPathExtension
                record.name = "\(stem.isEmpty ? "Photo" : stem).\(encoded.format)"
                record.format = encoded.format
                record.setGeometry(PhotoGeometry.read(encoded.data) ?? record.geometry)
            } else if item.removesMetadata, let source = try? Data(
                contentsOf: files.sourceURL(messageID: messageID, attachmentID: item.attachmentID), options: .mappedIfSafe
            ) {
                record.name = AttachmentDraft.File.name(item.sourceName, of: source, encoded: encoded)
            }
        }
        return true
    }

    /// Takes the end of the video preparation of a message.
    func finishVideo(_ outcome: Result<PreparedVideo, any Error>, of messageID: UUID) async {
        guard let message = store.outboundMessage(id: messageID), message.isAwaitingPreparation, let record = message.video else { return }
        switch outcome {
        case .failure(let error):
            let reason = error as? VideoPreparationError ?? .failed
            let problem: PendingPreparation.Problem = reason == .metadataNotRemoved ? .details : reason.isFinal ? .failedForGood : .failed
            stopPreparation(of: messageID, problem: problem, item: record.id)
        case .success(let video):
            let files = store.attachmentFiles
            let file = files.preparedURL(messageID: messageID, attachmentID: record.id)
            var prepared = record
            prepared.name = video.name
            prepared.size = video.facts.size
            prepared.duration = video.facts.duration
            prepared.setGeometry(video.facts.geometry)
            do {
                try files.copy(video.url, to: file)
                guard FileExport.isComplete(prepared, at: file) else { throw CocoaError(.fileWriteUnknown) }
            } catch {
                stopPreparation(of: messageID, problem: .failed, item: record.id)
                return
            }
            finishItem(record.id, of: messageID) { current in
                current.name = prepared.name
                current.size = prepared.size
                current.duration = prepared.duration
                current.setGeometry(video.facts.geometry)
            }
            await settlePreparation(of: messageID)
        }
    }

    /// Notes that an attachment of a message is ready, still under its hidden name.
    private func finishItem(_ id: UUID, of messageID: UUID, _ change: (inout StoredAttachment) -> Void) {
        let updated = store.updatePreparation(id: messageID) { message, preparation in
            guard let index = preparation.items.firstIndex(where: { $0.attachmentID == id }) else { return false }
            preparation.items[index].isDone = true
            Self.change(id, in: &message, change)
            return true
        }
        saveNow()
        if let updated { reloadConversation(updated.peer) }
    }

    /// Changes one attachment record of `message`.
    private static func change(_ id: UUID, in message: inout StoredMessage, _ change: (inout StoredAttachment) -> Void) {
        guard var records = message.attachments, let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        message.attachments = records
    }

    // MARK: Checks, then the engine

    /// Decides about a message once everything is ready: the size of the complete message against
    /// the limits, then the engine or the question "Send directly?". Nothing is sent before, and
    /// a message that was stopped, deleted, answered or sent meanwhile is left alone.
    ///
    /// - Parameter askedForRelay: Whether a question that was asked because no relay was known is
    ///   decided again.
    private func settlePreparation(of messageID: UUID, askedForRelay: Bool = false) async {
        guard let message = store.outboundMessage(id: messageID), message.delivery?.isInProgress == true,
              let preparation = message.preparation, preparation.isDone,
              preparation.isRunning || (askedForRelay && isWaitingForRelay(message)),
              let records = message.attachments, !isBlocked(message.peer) else { return }
        guard now() < message.retryDeadline else {
            expirePreparations()
            return
        }
        guard let total = packedLength(of: message, records: records, preparation: preparation) else {
            forgetResults(of: messageID)
            stopPreparation(of: messageID, problem: .failed)
            return
        }
        let decision = AttachmentLimitDecision(
            total: total, smallTotal: nil, relay: relay, videoQuality: message.video?.quality,
            isVideoFromFiles: message.video?.isFromFiles == true, sendLimit: maximumMessageSize
        )
        if decision.exceedsSendLimit {
            stopPreparation(of: messageID, problem: .tooLarge)
            return
        }
        if decision.needsDirectConfirmation, message.sendsDirectly != true {
            ask(decision, about: messageID)
            return
        }
        guard let ready = release(messageID, size: total) else {
            stopPreparation(of: messageID, problem: .failed)
            return
        }
        if ready.sendsByRadio == true, radioFileQuestion(retrying: messageID)?.isTooLarge == true {
            // Only now is it known. It does not wait for a server unless the person says so: Try again asks.
            _ = store.mutateOutbound(messageID) { message in
                message.delivery = .failed(reason: RadioFileQuestion.tooLargeReason)
                return true
            }
            saveNow()
            reloadConversation(ready.peer)
            announce("\(RadioFileQuestion.tooLargeReason).")
        } else if isEngineRunning {
            // While the engine is stopped the message waits like any other; the next start takes it.
            await dispatchOutbound(ready, resuming: false)
        }
        backgroundActivity?.end(.preparation(messageID))
    }

    /// Whether a message asks "Send directly?" only because no relay was known that takes it.
    private func isWaitingForRelay(_ message: StoredMessage) -> Bool {
        message.preparation?.directChoice?.exceedsRelayLimit == false && !videoWork.restoring.contains(message.id)
    }

    /// Decides again about the messages that asked "Send directly?" before a relay was known, now
    /// that one is: after a launch the question comes before the engine reports its relay.
    func settleForKnownRelay() {
        guard relay != nil else { return }
        for message in store.messagesInPreparation() where isWaitingForRelay(message) {
            Task { await settlePreparation(of: message.id, askedForRelay: true) }
        }
    }

    /// The exact packed length of a message whose attachments are ready, or nil when a file is
    /// missing. A named file is counted by its size, without reading it.
    private func packedLength(of message: StoredMessage, records: [StoredAttachment], preparation: PendingPreparation) -> Int? {
        let files = store.attachmentFiles
        var fields = LXMFAttachmentFields()
        var named: [MessageSizing.UnloadedFile] = []
        for record in records {
            guard let url = localFile(of: record, in: message, preparation: preparation), FileExport.isComplete(record, at: url) else { return nil }
            switch record.kind {
            case .file:
                named.append(.init(name: record.name, size: record.size))
            case .image:
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                fields.image = .init(format: record.format ?? "jpg", data: data)
            case .audio:
                guard let data = files.read(messageID: message.id, attachmentID: record.id) else { return nil }
                fields.audio = .init(mode: record.audioMode ?? LXMFAudioMode.opusOgg, data: data)
            }
        }
        return MessageSizing.packedLength(
            content: message.text, attachments: fields, unloadedFiles: named, reply: message.reply?.outgoing,
            carriesReceiptMarker: newMessagesCarryReceiptMarker
        )
    }

    /// Gives the prepared files their own names and makes the message a normal one, ready for the
    /// engine; from here on it is never prepared again. Returns nil, with nothing changed, when a
    /// file cannot be moved, or when the message cannot be saved: sent all the same, the next launch
    /// would find it unsent and send it again.
    private func release(_ messageID: UUID, size: Int) -> StoredMessage? {
        let files = store.attachmentFiles
        guard let held = store.outboundMessage(id: messageID), let items = held.preparation?.items else { return nil }
        /// Takes everything back.
        func withhold() {
            for item in items { files.withhold(messageID: messageID, attachmentID: item.attachmentID) }
            forgetResults(of: messageID)
        }
        do {
            for item in items { try files.release(messageID: messageID, attachmentID: item.attachmentID) }
        } catch {
            withhold()
            return nil
        }
        let marker = newMessagesCarryReceiptMarker
        let ready = store.mutateOutbound(messageID) { message in
            message.preparation = nil
            message.encodedSize = size
            // Decided now, with the size: a start of the engine hands the choice back to it.
            if engineHandlesReceipts { message.requestsReceipt = marker }
            return true
        }
        saveNow()
        guard store.isConversationSaved(held.peer) else {
            _ = store.mutateOutbound(messageID) { message in
                message = held
                return true
            }
            withhold()
            return nil
        }
        for item in items {
            try? FileManager.default.removeItem(at: files.sourceURL(messageID: messageID, attachmentID: item.attachmentID))
        }
        if let ready { reloadConversation(ready.peer) }
        return ready
    }

    /// Whether the engine adds and handles delivery receipts.
    private var engineHandlesReceipts: Bool {
        engine is any DeliveryReceiptHandling
    }

    /// Prepares again what is not there any more, at the next try.
    private func forgetResults(of messageID: UUID) {
        let files = store.attachmentFiles
        store.updatePreparation(id: messageID) { _, preparation in
            for index in preparation.items.indices {
                let id = preparation.items[index].attachmentID
                preparation.items[index].isDone = FileManager.default.fileExists(atPath: files.preparedURL(messageID: messageID, attachmentID: id).path)
            }
            return true
        }
    }

    /// Asks "Send directly?" on the message. Only the person answers it.
    private func ask(_ decision: AttachmentLimitDecision, about messageID: UUID) {
        let updated = store.updatePreparation(id: messageID) { _, preparation in
            let choice = PendingPreparation.DirectChoice(
                total: decision.total, exceedsRelayLimit: decision.exceedsRelayLimit, relayLimitKilobytes: decision.relayLimitKilobytes
            )
            // The same question is not asked twice.
            guard preparation.directChoice != choice else { return false }
            preparation.directChoice = choice
            return true
        }
        saveNow()
        backgroundActivity?.end(.preparation(messageID))
        guard let updated else { return }
        reloadConversation(updated.peer)
        announce("Send directly? \(updated.preparation?.directChoiceText ?? "")")
    }

    // MARK: Ends

    /// Ends the running work of a message, whatever its state says; its stored sources stay.
    func endPreparation(of messageID: UUID) {
        photoWork.messages.removeValue(forKey: messageID)?.task.cancel()
        endAttempts(of: .message(messageID))
        backgroundActivity?.end(.preparation(messageID))
    }

    /// Ends the running work of every message.
    func endAllPreparations() {
        for id in Array(photoWork.messages.keys) { endPreparation(of: id) }
        for attempt in Array(videoWork.attempts.values) {
            if case .message(let id) = attempt.owner { endPreparation(of: id) }
        }
        preparationExpiry?.cancel()
        preparationExpiry = nil
    }

    /// Ends the work of a message that cannot go on, and says why under its bubble.
    func stopPreparation(of messageID: UUID, problem: PendingPreparation.Problem, item: UUID? = nil) {
        endPreparation(of: messageID)
        let updated = store.updatePreparation(id: messageID) { message, preparation in
            guard message.delivery?.isInProgress == true else {
                // Stopped, failed or out of time already: only a file that never came is still news,
                // while Try again is offered that could not help any more.
                guard problem == .sourceMissing, preparation.canRetry else { return false }
                preparation.problem = problem
                preparation.problemItem = item
                return true
            }
            preparation.problem = problem
            preparation.problemItem = item
            preparation.directChoice = nil
            message.delivery = .failed(reason: preparation.failureReason)
            return true
        }
        guard let updated else { return }
        saveNow()
        reloadPeers()
        reloadConversation(updated.peer)
        if case .failed? = updated.delivery, let text = updated.preparation?.problemAnnouncement { announce(text) }
    }

    /// Ends the messages whose 24 hours passed before they were ready or answered.
    func expirePreparations() {
        let time = now()
        for message in store.messagesInPreparation() where time >= message.retryDeadline {
            endPreparation(of: message.id)
            store.updatePreparation(id: message.id) { message, preparation in
                message.delivery = .failed(reason: preparation.expiryReason)
                preparation.directChoice = nil
                return true
            }
            saveNow()
            reloadConversation(message.peer)
        }
        schedulePreparationExpiry()
    }

    /// Waits for the end of the next 24 hours of a message that is not ready.
    private func schedulePreparationExpiry() {
        preparationExpiry?.cancel()
        preparationExpiry = nil
        guard let next = store.messagesInPreparation().map(\.retryDeadline).min() else { return }
        let wait = max(1, next.timeIntervalSince(now()))
        preparationExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.expirePreparations()
        }
    }

    // MARK: What the person can do

    /// Whether Try again can prepare a message again: nothing says that it would fail the same way,
    /// and the source of everything that is not ready is still here.
    func canPrepareAgain(_ message: StoredMessage) -> Bool {
        guard let preparation = message.preparation, preparation.canRetry else { return false }
        let files = store.attachmentFiles
        return preparation.items.allSatisfy { item in
            let url = item.isDone ? files.preparedURL(messageID: message.id, attachmentID: item.attachmentID)
                : files.sourceURL(messageID: message.id, attachmentID: item.attachmentID)
            return FileManager.default.fileExists(atPath: url.path)
                || (item.isLoading && loadingChoice(of: message.id) != nil)
        }
    }

    /// Prepares a message again after Try again put it back in progress. Protection is only ever
    /// added: Remove metadata applies when it was on at the tap, or is on now.
    func prepareAgain(_ message: StoredMessage) {
        let files = store.attachmentFiles
        if settings.removesMediaMetadata {
            store.updatePreparation(id: message.id) { message, preparation in
                var changed = false
                for index in preparation.items.indices where !preparation.items[index].removesMetadata {
                    let id = preparation.items[index].attachmentID
                    guard message.attachments?.first(where: { $0.id == id })?.isFromFiles != true else { continue }
                    preparation.items[index].removesMetadata = true
                    preparation.items[index].isDone = false
                    if message.video?.id == id { preparation.kind = .video }
                    try? FileManager.default.removeItem(at: files.preparedURL(messageID: message.id, attachmentID: id))
                    changed = true
                }
                return changed
            }
            saveNow()
        }
        if let preparation = message.preparation { announce(preparation.announcement) }
        startPreparation(of: message.id)
    }

    /// Answers "Send directly?" on a message: it goes to its recipient directly only, also at every
    /// later attempt. Returns false when the question is no longer asked.
    @discardableResult
    public func sendDirectly(messageID: UUID) async -> Bool {
        guard !videoWork.restoring.contains(messageID), let current = store.outboundMessage(id: messageID),
              current.delivery?.isInProgress == true, !isBlocked(current.peer) else { return false }
        let updated = store.updatePreparation(id: messageID) { message, preparation in
            guard preparation.directChoice != nil else { return false }
            preparation.directChoice = nil
            message.sendsDirectly = true
            return true
        }
        guard updated != nil else { return false }
        saveNow()
        await settlePreparation(of: messageID)
        return true
    }

    /// What Edit draft on a message did.
    public enum EditDraftResult: Equatable, Sendable {
        /// The composer holds everything again, and the message left the conversation.
        case restored
        /// The composer holds something else: nothing changed.
        case occupied
        /// The message changed meanwhile, or its content cannot be read: nothing changed.
        case unavailable
    }

    /// The sentence after `EditDraftResult.occupied`.
    public static let occupiedDraftText = "Send or clear your current draft first."

    /// Whether the composer of a conversation holds nothing that Edit draft would replace.
    private func isComposerFree(for destination: Data) -> Bool {
        attachmentDraft(for: destination).isEmpty && replyTargets[destination] == nil
            && MessageDraft(text: draft(for: destination), limit: maximumContentLength).isBlank
    }

    /// Turns a message that could not leave, or that waits for an answer, back into the draft it
    /// was (Edit draft): text, reply, files, and the photo or video as it was chosen, with its
    /// quality and its part. The message goes once the draft can take its place, so there is never
    /// more than one of them to send. Remove metadata applies as it is now, as in every draft.
    public func editDraft(messageID: UUID) async -> EditDraftResult {
        guard let message = store.outboundMessage(id: messageID), let preparation = message.preparation, !preparation.isRunning,
              let records = message.attachments, !isBlocked(message.peer), !videoWork.restoring.contains(messageID) else { return .unavailable }
        let destination = message.peer
        guard isComposerFree(for: destination) else { return .occupied }
        videoWork.restoring.insert(messageID)
        defer { videoWork.restoring.remove(messageID) }
        let files = store.attachmentFiles
        var video: VideoDraft?
        // The file that is still being loaded for the message; it arrives in the draft then.
        var loading: UUID?
        if let record = message.video, let item = preparation.items.first(where: { $0.attachmentID == record.id }), item.isLoading {
            loading = loadingChoice(of: messageID)
            video = loading.map {
                VideoDraft(
                    id: $0, name: item.sourceName, quality: item.quality, removesMetadata: settings.removesMediaMetadata,
                    isFromFiles: record.isFromFiles == true
                )
            }
        } else if let record = message.video {
            let item = preparation.items.first { $0.attachmentID == record.id }
            let source = item.map { _ in files.sourceURL(messageID: messageID, attachmentID: record.id) }
                ?? files.url(messageID: messageID, attachmentID: record.id)
            if FileManager.default.fileExists(atPath: source.path), let tools = videoTools {
                guard let copy = try? await tools.preparer.importVideo(from: source, name: item?.sourceName ?? record.name) else {
                    storageError = VideoText.unreadable
                    return .unavailable
                }
                var restored = VideoDraft(
                    name: copy.name, quality: item?.quality ?? .original, removesMetadata: settings.removesMediaMetadata,
                    isFromFiles: record.isFromFiles == true
                )
                restored.setSource(copy)
                restored.setRange(item?.range)
                restored.poster = try? Data(contentsOf: files.posterURL(messageID: messageID, attachmentID: record.id))
                video = restored
            } else if preparation.problem != .sourceMissing {
                return .unavailable
            }
        }
        // Everything is read before anything changes, and checked again: the wait above was one.
        guard let others = restoredDraft(of: message, records: records, preparation: preparation),
              let current = store.outboundMessage(id: messageID), current.preparation == preparation else {
            discardVideo(video)
            return .unavailable
        }
        guard isComposerFree(for: destination) else {
            discardVideo(video)
            return .occupied
        }
        do {
            _ = try store.deleteOutbound(id: messageID) { _ in true }
        } catch {
            discardVideo(video)
            storageError = "Could not save data: \(error.localizedDescription)"
            return .unavailable
        }
        videoDrafts[destination] = video
        if let loading {
            videoWork.sentChoices[loading] = nil
            videoWork.choices[destination] = loading
        }
        setDraft(message.text, for: destination)
        if let reply = message.reply {
            if let original = resolveOriginal(reply, in: destination), canReference(original) {
                replyTargets[destination] = original.id
            } else {
                replyNotices[destination] = .originalUnavailable
            }
        }
        setAttachmentDraft(others, for: destination)
        prepareVideo(for: destination)
        saveNow()
        reloadPeers()
        reloadConversation(destination)
        schedulePreparationExpiry()
        return .restored
    }

    /// The photo, files and voice note of a message as the draft held them; nil when one cannot be
    /// read.
    private func restoredDraft(of message: StoredMessage, records: [StoredAttachment], preparation: PendingPreparation) -> AttachmentDraft? {
        let files = store.attachmentFiles
        var draft = AttachmentDraft()
        for record in records where record.id != message.video?.id {
            let item = preparation.items.first { $0.attachmentID == record.id }
            let url = item == nil ? files.url(messageID: message.id, attachmentID: record.id)
                : files.sourceURL(messageID: message.id, attachmentID: record.id)
            guard let data = try? Data(contentsOf: url) else { return nil }
            switch record.kind {
            case .image:
                draft.choosePhoto(
                    data, name: item?.sourceName ?? record.name, quality: item?.quality ?? .original,
                    removingMetadata: item?.removesMetadata ?? settings.removesMediaMetadata
                )
            case .file where record.isPicture == true:
                draft.addPicture(name: item?.sourceName ?? record.name, data: data)
            case .file:
                draft.addFile(name: record.name, data: data)
            case .audio:
                draft.setVoice(.init(
                    mode: record.audioMode ?? LXMFAudioMode.opusOgg, data: data, duration: record.duration, trimmedLead: record.trimmedLead
                ))
            }
        }
        return draft
    }

    // MARK: Pictures and playback

    /// The file to show for an attachment of a message, also while the message is still being
    /// prepared: the prepared copy once it is there, and until then what was chosen. Never for
    /// opening, saving or sharing. Nil when there is none.
    public func displayURL(_ attachment: StoredAttachment, of message: StoredMessage) -> URL? {
        guard let preparation = message.preparation else { return attachmentURL(attachment, of: message) }
        return localFile(of: attachment, in: message, preparation: preparation)
    }

    /// The part of the file at `displayURL` that is sent: a range while it is the whole video that
    /// was chosen, otherwise nil.
    public func displayRange(_ attachment: StoredAttachment, of message: StoredMessage) -> VideoRange? {
        guard let item = message.preparation?.items.first(where: { $0.attachmentID == attachment.id }), !item.isDone else { return nil }
        return item.range
    }

    /// The best file there is for an attachment of a message that was not sent yet.
    private func localFile(of record: StoredAttachment, in message: StoredMessage, preparation: PendingPreparation) -> URL? {
        let files = store.attachmentFiles
        guard let item = preparation.items.first(where: { $0.attachmentID == record.id }) else {
            return files.url(messageID: message.id, attachmentID: record.id)
        }
        let candidates = item.isDone
            // Its own name only when the app ended while the message was being released.
            ? [files.preparedURL(messageID: message.id, attachmentID: record.id), files.url(messageID: message.id, attachmentID: record.id)]
            : [files.sourceURL(messageID: message.id, attachmentID: record.id)]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

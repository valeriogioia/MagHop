// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What checks, copies and compresses videos for the model.
public struct VideoTools: Sendable {
    /// Checks files and draws still pictures.
    public let inspector: any VideoInspecting
    /// Prepares the videos of drafts.
    public let preparer: any VideoPreparing

    /// Creates the tools.
    public init(inspector: any VideoInspecting, preparer: any VideoPreparing) {
        self.inspector = inspector
        self.preparer = preparer
    }
}

/// What the model keeps about videos while the app runs, apart from the drafts the screens see.
struct VideoWork {
    /// The preparation of each conversation's draft.
    var preparations: [Data: Task<Void, Never>] = [:]
    /// The drafts whose preparation iOS stopped while the app was in the background.
    var interrupted: Set<Data> = []
    /// The file being loaded and copied for each conversation, by the id of its draft.
    var choices: [Data: UUID] = [:]
    /// The earlier video of each conversation whose new one is still being loaded. It comes back
    /// when the new file cannot be read.
    var replaced: [Data: VideoDraft] = [:]
    /// The received videos that wait for their check, the first one first.
    var waitingChecks: [(messageID: UUID, peer: Data)] = []
    /// The message whose video is checked now, for each sender.
    var runningChecks: [Data: UUID] = [:]
    /// The messages whose check did not come to an end, with their senders: checked again when the
    /// conversation is shown or the app comes back.
    var laterChecks: [UUID: Data] = [:]
    /// Whether checks start only while the app is in the foreground: iOS suspends the app in the
    /// background, and a check that it ends there would count against the file.
    #if os(macOS)
    var checksNeedForeground = false
    #else
    var checksNeedForeground = true
    #endif
}

/// Videos (`design/Video-0.3.0.md`): the one of each draft, with its preparation, and the check of
/// received ones before anything about them is shown.
extension MessengerModel {
    /// The longest side in pixels of the still picture of a video.
    static let videoPosterPixels = 1280
    /// How often a received file is checked at most. A file that ended the app twice while it was
    /// read is not opened again.
    static let maximumVideoChecks = 2
    /// How often a check may come to no result before the file counts as one that does not play.
    static let maximumUndecidedVideoChecks = 5
    /// How many received videos are checked at once, one for each sender.
    static let maximumRunningVideoChecks = 3

    // MARK: Drafts

    /// What became of a file chosen as a video.
    public enum VideoAddResult: Equatable, Sendable {
        /// It is the draft's video now.
        case added
        /// It is not a video this device can prepare. The copy can be attached as a file; the
        /// caller discards it.
        case notVideo(PickedVideo)
        /// It could not be read or copied.
        case failed
        /// It was removed or replaced meanwhile.
        case superseded
    }

    /// The video of a conversation's unsent message.
    public func videoDraft(for destination: Data) -> VideoDraft? {
        videoDrafts[destination]
    }

    /// Whether a file could be a video, from its name.
    public func isVideoCandidate(name: String) -> Bool {
        videoTools?.inspector.isCandidate(name: name) == true
    }

    /// Makes a file the draft's video and prepares it. The preparation goes on after this returns.
    ///
    /// The tray shows the video at once, while its file is still loaded, and Send waits for it. An
    /// earlier video is kept aside until the new one can be read, so a file that fails replaces
    /// nothing. The caller has asked about replacing: the photo and the voice note go as soon as
    /// the video is there, also when the conversation was left meanwhile.
    ///
    /// - Parameters:
    ///   - name: The name to show until the file is there.
    ///   - quality: The quality to start with.
    ///   - isFromFiles: Whether it was chosen in Files on iPhone or iPad, and is sent byte for byte.
    ///   - destination: The conversation.
    ///   - load: Hands over the file, for example from Photos, which may have to download it.
    @discardableResult
    public func addVideo(
        name: String, quality: PhotoQuality = .small, isFromFiles: Bool = false, to destination: Data,
        load: @Sendable () async throws -> PickedVideo
    ) async -> VideoAddResult {
        let choice = beginChoice(name: name, quality: quality, isFromFiles: isFromFiles, for: destination)
        return await loadVideo(choice, for: destination, load: load)
    }

    /// Shows a new video in the tray before its file is there, and keeps an earlier one aside.
    func beginChoice(name: String, quality: PhotoQuality, isFromFiles: Bool = false, for destination: Data) -> VideoDraft {
        let draft = VideoDraft(
            name: name, quality: quality, removesMetadata: settings.removesMediaMetadata, isFromFiles: isFromFiles
        )
        endPreparation(for: destination)
        // One that was still being loaded itself never replaced anything.
        if let earlier = videoDrafts[destination], earlier.source != nil { videoWork.replaced[destination] = earlier }
        videoWork.choices[destination] = draft.id
        videoDrafts[destination] = draft
        return draft
    }

    /// Loads and copies the file of a choice, then prepares it (see `addVideo`).
    func loadVideo(_ draft: VideoDraft, for destination: Data, load: @Sendable () async throws -> PickedVideo) async -> VideoAddResult {
        let picked: PickedVideo
        do {
            picked = try await load()
        } catch {
            return endChoice(draft.id, for: destination) ? .failed : .superseded
        }
        guard let tools = videoTools else {
            if endChoice(draft.id, for: destination) { return .notVideo(picked) }
            picked.discard()
            return .superseded
        }
        let source: VideoSource
        do {
            source = try await tools.preparer.importVideo(from: picked.url, name: picked.name)
        } catch {
            let isCurrent = endChoice(draft.id, for: destination)
            let reason = error as? VideoPreparationError
            if isCurrent, reason == .unreadable || reason == .unsupported { return .notVideo(picked) }
            picked.discard()
            return isCurrent ? .failed : .superseded
        }
        picked.discard()
        guard videoWork.choices[destination] == draft.id else {
            await tools.preparer.discard(source)
            return .superseded
        }
        videoWork.choices[destination] = nil
        discardVideo(videoWork.replaced.removeValue(forKey: destination))
        if var others = attachmentDrafts[destination], others.photo != nil || others.voice != nil {
            others.removePhoto()
            others.removeVoice()
            setAttachmentDraft(others, for: destination)
        }
        videoDrafts[destination]?.setSource(source)
        drawDraftPoster(for: destination)
        prepareVideo(for: destination)
        return .added
    }

    /// Ends a choice that gave no video: its placeholder leaves the tray and an earlier video
    /// comes back. Returns false when another choice or a removal ended it before.
    private func endChoice(_ id: UUID, for destination: Data) -> Bool {
        guard videoWork.choices[destination] == id else { return false }
        videoWork.choices[destination] = nil
        videoDrafts[destination] = videoWork.replaced.removeValue(forKey: destination)
        // Remove metadata may have changed while it was aside.
        if !followMetadataSetting(ofVideoFor: destination) { prepareVideo(for: destination) }
        return true
    }

    /// Whether the file of a conversation's video is still being loaded, so that nothing is sent.
    func isLoadingVideo(for destination: Data) -> Bool {
        videoWork.choices[destination] != nil
    }

    /// Removes the working files of a video that left its draft.
    private func discardVideo(_ draft: VideoDraft?) {
        guard let source = draft?.source, let tools = videoTools else { return }
        Task { await tools.preparer.discard(source) }
    }

    /// Selects the quality of the draft's video and prepares it when needed.
    public func setVideoQuality(_ quality: PhotoQuality, for destination: Data) {
        guard let draft = videoDrafts[destination], draft.quality != quality else { return }
        videoDrafts[destination]?.setQuality(quality)
        prepareVideo(for: destination)
    }

    /// Prepares the draft's video again when it does not follow Remove metadata as it is now, and
    /// deletes what was prepared before. `send` checks it again. Returns whether it did.
    @discardableResult
    func followMetadataSetting(ofVideoFor destination: Data) -> Bool {
        guard let before = videoDrafts[destination],
              videoDrafts[destination]?.setRemovesMetadata(settings.removesMediaMetadata) == true else { return false }
        discardResults(of: before)
        prepareVideo(for: destination)
        return true
    }

    /// Deletes the files prepared for choices that no longer hold.
    private func discardResults(of draft: VideoDraft) {
        guard let tools = videoTools, !draft.results.isEmpty else { return }
        Task { for result in draft.results.values { await tools.preparer.discard(result) } }
    }

    /// Keeps only a part of the draft's video, or all of it for nil, and prepares it.
    public func setVideoRange(_ range: VideoRange?, for destination: Data) {
        guard let before = videoDrafts[destination] else { return }
        videoDrafts[destination]?.setRange(range)
        guard videoDrafts[destination]?.range != before.range else { return }
        // The results of the earlier range fit no more.
        discardResults(of: before)
        drawDraftPoster(for: destination)
        prepareVideo(for: destination)
    }

    /// Stops the preparation; the video and the choices stay in the draft.
    public func cancelVideoPreparation(for destination: Data) {
        guard videoDrafts[destination]?.phase == .preparing else { return }
        endPreparation(for: destination)
        videoDrafts[destination]?.stop()
        announce("Preparation cancelled. Draft kept.")
    }

    /// Prepares the draft's video again (Prepare video, Try again).
    public func restartVideoPreparation(for destination: Data) {
        guard videoDrafts[destination]?.prepared == nil else { return }
        videoDrafts[destination]?.restart()
        prepareVideo(for: destination)
    }

    /// Removes the video of a draft with its working files; the text and the files stay.
    public func removeVideo(for destination: Data) {
        videoWork.choices[destination] = nil
        endPreparation(for: destination)
        discardVideo(videoWork.replaced.removeValue(forKey: destination))
        discardVideo(videoDrafts.removeValue(forKey: destination))
    }

    /// Prepares again what iOS stopped in the background. Called when the app is active again.
    func resumeInterruptedVideos() {
        let stopped = videoWork.interrupted
        videoWork.interrupted = []
        for destination in stopped where videoDrafts[destination]?.phase == .preparing {
            prepareVideo(for: destination)
        }
    }

    /// Cancels the running preparation of a draft and forgets its progress.
    private func endPreparation(for destination: Data) {
        videoWork.preparations.removeValue(forKey: destination)?.cancel()
        videoWork.interrupted.remove(destination)
        videoProgress[destination] = nil
    }

    /// Starts the preparation the draft's choices ask for, in place of a running one. Does nothing
    /// while the file is still copied, after Cancel, or when the result is already there.
    private func prepareVideo(for destination: Data) {
        endPreparation(for: destination)
        guard let tools = videoTools, let draft = videoDrafts[destination], draft.phase == .preparing, let request = draft.request else {
            return
        }
        announce("Preparing video.")
        let report: @Sendable (Double) -> Void = { [weak self] share in
            guard let self else { return }
            Task { @MainActor in
                self.noteVideoProgress(share, of: request, for: destination)
            }
        }
        videoWork.preparations[destination] = Task { [weak self] in
            let outcome: Result<PreparedVideo, any Error>
            do {
                outcome = .success(try await tools.preparer.prepare(request, progress: report))
            } catch {
                outcome = .failure(error)
            }
            // A cancelled task was replaced or stopped: the draft is already in its next state.
            guard !Task.isCancelled else { return }
            self?.finishPreparation(outcome, of: request, for: destination)
        }
    }

    /// Keeps the share done, in whole percent, while `request` is still what the draft asks for.
    private func noteVideoProgress(_ share: Double, of request: VideoPreparationRequest, for destination: Data) {
        guard share.isFinite, let draft = videoDrafts[destination], draft.phase == .preparing, draft.request == request else { return }
        let rounded = (min(max(share, 0), 1) * 100).rounded(.down) / 100
        guard rounded > videoProgress[destination] ?? -1 else { return }
        let before = Int((videoProgress[destination] ?? 0) * 4)
        videoProgress[destination] = rounded
        let quarter = Int(rounded * 4)
        if quarter > before, quarter < 4 { announce("Preparing video, \(quarter * 25) percent.") }
    }

    /// Takes the end of a preparation when its request is still current.
    private func finishPreparation(_ outcome: Result<PreparedVideo, any Error>, of request: VideoPreparationRequest, for destination: Data) {
        guard videoDrafts[destination]?.request == request else { return }
        videoWork.preparations[destination] = nil
        videoProgress[destination] = nil
        switch outcome {
        case .success(let video):
            if videoDrafts[destination]?.finish(video) == true {
                announce("Video ready. \(AttachmentSizeText.item(video.facts.size)).")
            }
        case .failure(let error):
            if error as? VideoPreparationError == .interrupted, !isInForeground {
                videoWork.interrupted.insert(destination)
                return
            }
            videoDrafts[destination]?.stop(error as? VideoPreparationError ?? .failed)
            let name = videoDrafts[destination]?.name ?? ""
            announce(error as? VideoPreparationError == .metadataNotRemoved ? VideoText.metadataNotRemoved(name) : VideoText.failed)
        }
    }

    /// Draws the still picture of the draft's video, from where the selected part starts.
    private func drawDraftPoster(for destination: Data) {
        guard let tools = videoTools, let draft = videoDrafts[destination], let source = draft.source else { return }
        let start = draft.range?.start ?? 0
        Task { [weak self] in
            let poster = await tools.inspector.poster(of: source.url, name: source.name, at: start, maximumPixelSize: Self.videoPosterPixels)
            guard let self, let poster, let current = self.videoDrafts[destination], current.id == draft.id,
                  current.range?.start ?? 0 == start else { return }
            self.videoDrafts[destination]?.poster = poster
        }
    }

    // MARK: Received videos

    /// Marks the first named file that may be a video as unchecked, before the message is stored.
    /// A message shows one video; its other files stay files.
    func markingVideo(_ records: [(record: StoredAttachment, data: Data)]) -> [(record: StoredAttachment, data: Data)] {
        guard let index = records.firstIndex(where: { $0.record.kind == .file && isVideoCandidate(name: $0.record.name) }) else {
            return records
        }
        var marked = records
        marked[index].record.video = .unchecked
        return marked
    }

    /// Checks the unchecked videos of every conversation: those stored just before the app ended,
    /// and those whose check had no result. A verdict is stored, so no video is checked twice.
    func checkRemainingVideos() {
        for peer in peers where peer.hasConversation {
            for message in messages(with: peer.destination) where message.hasUncheckedAttachment {
                checkVideo(of: message)
            }
        }
    }

    /// Checks the unchecked video of a stored message, then shows the message. The checks of one
    /// sender run one after the other, and those of several senders side by side, so that nobody
    /// holds up the videos of the others.
    func checkVideo(of message: StoredMessage) {
        guard message.hasUncheckedAttachment, videoWork.runningChecks[message.peer] != message.id,
              !videoWork.waitingChecks.contains(where: { $0.messageID == message.id }) else { return }
        videoWork.laterChecks[message.id] = nil
        videoWork.waitingChecks.append((message.id, message.peer))
        startVideoChecks()
    }

    /// Checks again what had no result, of one conversation or of all.
    func checkVideosAgain(from peer: Data? = nil) {
        for (messageID, sender) in videoWork.laterChecks where peer == nil || sender == peer {
            guard let message = store.messages(with: sender).first(where: { $0.id == messageID }) else {
                videoWork.laterChecks[messageID] = nil
                continue
            }
            checkVideo(of: message)
        }
        startVideoChecks()
    }

    /// The app goes to the background, where iOS may end it at any time: that would say nothing
    /// about the files being checked, so these checks no longer count as ones that ended the app.
    func uncountRunningVideoChecks() {
        guard videoWork.checksNeedForeground, !videoWork.runningChecks.isEmpty else { return }
        for (peer, messageID) in videoWork.runningChecks {
            let message = store.messages(with: peer).first { $0.id == messageID }
            guard let record = message?.attachments?.first(where: \.isUncheckedVideo), let checks = record.videoChecks else { continue }
            changeRecord(record.id, of: messageID, peer: peer) { $0.videoChecks = checks > 1 ? checks - 1 : nil }
        }
        saveNow()
    }

    /// Starts the next checks while there is room: first for the conversation on screen, then in
    /// the order of arrival. Senders we never wrote to leave one place for the others.
    private func startVideoChecks() {
        guard isInForeground || !videoWork.checksNeedForeground else { return }
        /// Whether we neither saved nor answered this sender.
        func isStranger(_ peer: Data) -> Bool {
            !savedContacts.contains(peer) && !store.messages(with: peer).contains { $0.direction == .outbound }
        }
        while videoWork.runningChecks.count < Self.maximumRunningVideoChecks {
            let strangers = videoWork.runningChecks.keys.count(where: isStranger)
            let ready = videoWork.waitingChecks.indices.filter { index in
                let peer = videoWork.waitingChecks[index].peer
                return videoWork.runningChecks[peer] == nil
                    && (strangers < Self.maximumRunningVideoChecks - 1 || !isStranger(peer))
            }
            guard let index = ready.first(where: { videoWork.waitingChecks[$0].peer == activeConversation }) ?? ready.first else { return }
            let (messageID, peer) = videoWork.waitingChecks.remove(at: index)
            videoWork.runningChecks[peer] = messageID
            Task { [weak self] in
                await self?.runVideoCheck(messageID: messageID, peer: peer)
                self?.videoWork.runningChecks[peer] = nil
                self?.startVideoChecks()
            }
        }
    }

    /// Runs one check: counts it on disk first, so that a file that ends the app is not opened at
    /// every launch, then keeps the verdict and the still picture.
    private func runVideoCheck(messageID: UUID, peer: Data) async {
        guard let message = store.messages(with: peer).first(where: { $0.id == messageID }),
              let record = message.attachments?.first(where: \.isUncheckedVideo) else { return }
        let files = store.attachmentFiles
        let url = files.url(messageID: messageID, attachmentID: record.id)
        let checks = record.videoChecks ?? 0
        var verdict = VideoVerdict.unsupported
        var poster: Data?
        if record.isRemoved {
            // Its bytes could not be stored: a file that is not here.
            verdict = .notVideo
        } else if let tools = videoTools, checks < Self.maximumVideoChecks {
            changeRecord(record.id, of: messageID, peer: peer) { $0.videoChecks = checks + 1 }
            saveNow()
            verdict = await tools.inspector.inspect(url, name: record.name)
            if verdict.facts != nil {
                poster = await tools.inspector.poster(of: url, name: record.name, at: 0, maximumPixelSize: Self.videoPosterPixels)
            }
        }
        // The message may have been deleted meanwhile, with its folder.
        guard store.messages(with: peer).contains(where: { $0.id == messageID }) else { return }
        if let poster { try? files.writePoster(poster, messageID: messageID, attachmentID: record.id) }
        var isUndecided = false
        changeRecord(record.id, of: messageID, peer: peer) { current in
            let earlier = current.undecidedVideoChecks ?? 0
            isUndecided = verdict == .undecided && earlier + 1 < Self.maximumUndecidedVideoChecks
            current = current.checked(verdict == .undecided && !isUndecided ? .unsupported : verdict)
            current.videoChecks = nil
            current.undecidedVideoChecks = isUndecided ? earlier + 1 : nil
        }
        if isUndecided { videoWork.laterChecks[messageID] = peer }
        saveNow()
        reloadPeers()
        reloadConversation(peer)
    }

    /// Changes one attachment record of a stored message.
    private func changeRecord(_ id: UUID, of messageID: UUID, peer: Data, _ change: (inout StoredAttachment) -> Void) {
        store.updateMessage(id: messageID, peer: peer) { message in
            guard var records = message.attachments, let index = records.firstIndex(where: { $0.id == id }) else { return false }
            change(&records[index])
            message.attachments = records
            return true
        }
    }

    // MARK: Local copies

    /// The still picture of a stored video, for reading off the main thread; nil when removed.
    public func posterURL(_ attachment: StoredAttachment, of message: StoredMessage) -> URL? {
        guard attachment.isVideo, !attachment.isRemoved else { return nil }
        return store.attachmentFiles.posterURL(messageID: message.id, attachmentID: attachment.id)
    }

    /// Removes the local copy of a message's video and its still picture, after the user
    /// confirmed. The message, its caption, its other attachments and exported copies stay.
    /// Returns the bytes freed, or nil when there was nothing to remove.
    @discardableResult
    public func removeVideo(_ attachment: StoredAttachment, of message: StoredMessage) -> Int? {
        guard attachment.isVideo, let current = store.messages(with: message.peer).first(where: { $0.id == message.id }),
              current.attachments?.first(where: { $0.id == attachment.id })?.isRemoved == false else { return nil }
        let freed = store.attachmentFiles.remove(messageID: message.id, attachmentID: attachment.id)
        changeRecord(attachment.id, of: message.id, peer: message.peer) { $0.isRemoved = true }
        saveNow()
        reloadConversation(message.peer)
        announce(VideoText.removed + ".")
        return freed
    }
}

extension StoredMessage {
    /// Whether the message holds a file that was never checked. Until then its text, names and
    /// types are shown nowhere: only that an attachment arrived, and its size.
    public var isCheckingAttachment: Bool {
        attachments?.contains { $0.video == .unchecked } == true
    }

    /// Whether the message holds a file without a verdict: never checked, or checked without a
    /// result. The text of the latter shows, but nothing about the file except its size.
    public var hasUncheckedAttachment: Bool {
        attachments?.contains(where: \.isUncheckedVideo) == true
    }

    /// The video of the message, playable here or not, also after its copy was removed.
    public var video: StoredAttachment? {
        attachments?.first(where: \.isVideo)
    }
}

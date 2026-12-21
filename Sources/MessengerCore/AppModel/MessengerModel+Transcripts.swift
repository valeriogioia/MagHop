// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// Runs on-device voice note transcription for one identity (RM-088): the first request's
/// explanation, the single system prompt, the language download, recognition and the saved
/// result, plus Automatic transcription of new verified received notes.
///
/// It decodes the stored Ogg Opus bytes itself, at 1× and from the start, independently of
/// the player: it never starts playback or changes the position, speed, range, read state or
/// delivery evidence of a note, and nothing it does is sent. Results go to the identity's
/// `VoiceTranscriptStore`; a result whose source was removed meanwhile is discarded.
@MainActor
@Observable
public final class VoiceTranscriptionController {
    /// The state of one note while it is not simply idle, shown or hidden.
    public enum Activity: Equatable, Sendable {
        /// The on-device explanation with Continue and Not Now.
        case explaining
        /// Language resources are downloading, with measured progress when known.
        case preparing(fraction: Double?)
        /// Recognising.
        case transcribing
        /// The last request failed.
        case failed(VoiceTranscriptionError)
    }

    /// The activity of each note, by attachment id.
    public private(set) var activities: [UUID: Activity] = [:]
    /// The notes whose transcript is expanded past eight lines, by attachment id.
    public private(set) var expanded: Set<UUID> = []
    /// The note Search in chat revealed and highlights, with the words searched; its saved
    /// visibility comes back when search ends.
    public private(set) var searchReveal: (attachmentID: UUID, query: String)?
    /// The last known speech access.
    public private(set) var access: SpeechAccess = .notDetermined
    /// Bumped when a saved transcript changes, so bubbles redraw.
    public private(set) var revision = 0

    /// The identity's transcripts.
    @ObservationIgnored public let store: VoiceTranscriptStore
    /// The device's preferences.
    @ObservationIgnored public let preferences: VoiceTranscriptionPreferences
    /// The recogniser; nil when this system has none.
    @ObservationIgnored public var engine: (any VoiceTranscriptionEngine)?
    /// The model, for the notes' bytes and whether they still exist.
    @ObservationIgnored private weak var model: MessengerModel?
    /// The request waiting for access to come back from Settings.
    @ObservationIgnored private var pendingAfterSettings: (message: UUID, peer: Data, attachment: UUID)?
    /// Languages chosen for one note after Language unavailable, by attachment id. The saved
    /// default does not change.
    @ObservationIgnored private var noteLanguages: [UUID: VoiceTranscriptionLanguage] = [:]
    /// Running requests, by attachment id.
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    /// Creates the controller of the identity whose store is `storeDirectory`.
    init(model: MessengerModel, storeDirectory: URL, preferences: VoiceTranscriptionPreferences, engine: (any VoiceTranscriptionEngine)?) {
        self.model = model
        store = VoiceTranscriptStore(storeDirectory: storeDirectory)
        self.preferences = preferences
        self.engine = engine
    }

    // MARK: Reading

    /// The saved transcript of a note, hidden or not.
    public func transcript(messageID: UUID, attachmentID: UUID) -> VoiceTranscript? {
        _ = revision
        return store.transcript(messageID: messageID, attachmentID: attachmentID)
    }

    /// The transcript the bubble shows: saved and not hidden, or revealed by Search in chat.
    public func visibleTranscript(messageID: UUID, attachmentID: UUID) -> VoiceTranscript? {
        guard let saved = transcript(messageID: messageID, attachmentID: attachmentID) else { return nil }
        return !saved.isHidden || searchReveal?.attachmentID == attachmentID ? saved : nil
    }

    /// The words Search in chat highlights in a note, if it revealed it.
    public func highlightedQuery(attachmentID: UUID) -> String? {
        searchReveal?.attachmentID == attachmentID ? searchReveal?.query : nil
    }

    /// Whether a note offers Transcribe at all (`VoiceTranscriptEligibility`).
    public func canTranscribe(_ attachment: StoredAttachment, in message: StoredMessage) -> Bool {
        VoiceTranscriptEligibility.canTranscribe(attachment, in: message, localByteCount: localByteCount(attachment, of: message))
    }

    /// The size of a note's private copy, nil when missing.
    private func localByteCount(_ attachment: StoredAttachment, of message: StoredMessage) -> Int? {
        guard let url = model?.attachmentURL(attachment, of: message) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
    }

    // MARK: Requests

    /// Transcribe: reveals a hidden result at once, explains on-device transcription before
    /// the first request, and otherwise starts recognition.
    public func transcribe(_ attachment: StoredAttachment, of message: StoredMessage) {
        if let saved = store.transcript(messageID: message.id, attachmentID: attachment.id) {
            let language = noteLanguages[attachment.id] ?? preferences.language
            if saved.isHidden, Self.differs(saved.language, from: language.locale()) {
                // A hidden result recognised in another language (before 2cd964d, Automatic
                // used the app's English): Transcribe recognises the note again.
                store.remove(messageID: message.id)
            } else {
                if saved.isHidden { setHidden(false, attachment: attachment, of: message) }
                return
            }
        }
        guard canTranscribe(attachment, in: message), tasks[attachment.id] == nil else { return }
        guard preferences.hasConsented else {
            activities[attachment.id] = .explaining
            return
        }
        start(attachment, of: message, automatic: false)
    }

    /// Waits until every request running now has finished: saved, failed or cancelled. Tests
    /// await it instead of polling against a wall-clock deadline.
    func requestsFinished() async {
        for task in Array(tasks.values) {
            await task.value
        }
    }

    /// Whether a saved result's language is another language than `locale` (by language code).
    ///
    /// - Parameters:
    ///   - saved: The saved result's language identifier, for example "en-US".
    ///   - locale: The language a new request would use.
    /// - Returns: True when the language codes differ.
    nonisolated static func differs(_ saved: String, from locale: Locale) -> Bool {
        let savedCode = Locale(identifier: saved).language.languageCode?.identifier
        return savedCode != locale.language.languageCode?.identifier
    }

    /// Continue on the explanation: records consent and starts.
    public func continueAfterExplanation(_ attachment: StoredAttachment, of message: StoredMessage) {
        preferences.recordConsent()
        activities[attachment.id] = nil
        start(attachment, of: message, automatic: false)
    }

    /// Not Now: back to the idle action, without recording a denial.
    public func dismissExplanation(_ attachment: StoredAttachment) {
        activities[attachment.id] = nil
    }

    /// Try again after No speech recognised or Couldn’t transcribe.
    public func retry(_ attachment: StoredAttachment, of message: StoredMessage) {
        activities[attachment.id] = nil
        start(attachment, of: message, automatic: false)
    }

    /// Retries one note in `language` after Language unavailable, without changing the saved
    /// default.
    public func retry(_ attachment: StoredAttachment, of message: StoredMessage, in language: VoiceTranscriptionLanguage) {
        noteLanguages[attachment.id] = language
        retry(attachment, of: message)
    }

    /// Open Settings was tapped: remembers the request, so it resumes when access returns.
    public func awaitSettings(_ attachment: StoredAttachment, of message: StoredMessage) {
        pendingAfterSettings = (message.id, message.peer, attachment.id)
    }

    /// Checks access again (the app became active): resumes only the pending request when
    /// access is now allowed.
    public func recheckAccess() async {
        guard let engine else { return }
        access = await engine.access()
        guard access == .granted, let pending = pendingAfterSettings else { return }
        pendingAfterSettings = nil
        guard let message = model?.messages(with: pending.peer).first(where: { $0.id == pending.message }),
              let attachment = message.attachments?.first(where: { $0.id == pending.attachment }) else { return }
        activities[attachment.id] = nil
        start(attachment, of: message, automatic: false)
    }

    /// Asks for access for Automatic transcription in Settings, after consent; returns the
    /// outcome.
    public func requestAccessForAutomatic() async -> SpeechAccess {
        guard let engine else { return .denied }
        preferences.recordConsent()
        let current = await engine.access()
        access = current == .notDetermined ? await engine.requestAccess() : current
        return access
    }

    /// Runs one request.
    private func start(_ attachment: StoredAttachment, of message: StoredMessage, automatic: Bool) {
        guard tasks[attachment.id] == nil else { return }
        guard let engine else {
            activities[attachment.id] = .failed(.failed)
            return
        }
        let language = noteLanguages[attachment.id] ?? preferences.language
        let id = attachment.id
        activities[id] = .transcribing
        if !automatic { model?.announce("Transcribing") }
        tasks[id] = Task { [weak self] in
            var access = await engine.access()
            if access == .notDetermined, !automatic {
                access = await engine.requestAccess()
            }
            guard let self else { return }
            self.access = access
            guard access == .granted else {
                self.finish(id, .failed(.accessDenied), announce: !automatic)
                return
            }
            guard let data = self.model?.attachmentData(attachment, of: message) else {
                self.finish(id, .failed(.failed), announce: !automatic)
                return
            }
            // Decoded on its own, at 1× and from the start: the player is never involved.
            let decoded = await Task.detached(priority: .userInitiated) { () -> [Float]? in
                try? OpusVoiceCodec.decode(data)
            }.value
            guard let samples = decoded, !samples.isEmpty else {
                self.finish(id, .failed(.failed), announce: !automatic)
                return
            }
            do {
                let result = try await engine.transcribe(
                    samples: samples, sampleRate: OpusVoiceCodec.sampleRate, locale: language.locale()
                ) { phase in
                    Task { @MainActor in
                        guard self.tasks[id] != nil else { return }
                        switch phase {
                        case .preparing(let fraction): self.activities[id] = .preparing(fraction: fraction)
                        case .transcribing: self.activities[id] = .transcribing
                        }
                    }
                }
                self.save(result, attachment: attachment, of: message, automatic: automatic)
            } catch let error as VoiceTranscriptionError {
                self.finish(id, .failed(error), announce: !automatic)
            } catch {
                self.finish(id, .failed(.failed), announce: !automatic)
            }
        }
    }

    /// Saves a result, unless its source is gone (a stale callback).
    private func save(_ result: VoiceTranscriptionResult, attachment: StoredAttachment, of message: StoredMessage, automatic: Bool) {
        tasks[attachment.id] = nil
        activities[attachment.id] = nil
        guard let current = model?.messages(with: message.peer).first(where: { $0.id == message.id }),
              let note = current.attachments?.first(where: { $0.id == attachment.id }), !note.isRemoved else { return }
        let transcript = VoiceTranscript(
            peer: message.peer, messageID: message.id, attachmentID: attachment.id, text: result.text, language: result.language
        )
        guard (try? store.save(transcript)) != nil else {
            activities[attachment.id] = .failed(.failed)
            return
        }
        noteLanguages[attachment.id] = nil
        revision += 1
        if !automatic { model?.announce("Transcript ready") }
    }

    /// Ends a request with a failure.
    private func finish(_ id: UUID, _ activity: Activity, announce: Bool) {
        tasks[id] = nil
        // Automatic transcription stays silent: the note just offers Transcribe.
        activities[id] = announce ? activity : nil
        if announce, case .failed(let error) = activity {
            model?.announce(error.spokenStatus)
        }
    }

    // MARK: Visibility

    /// Hide transcript (true) or show the saved one again (false).
    public func setHidden(_ hidden: Bool, attachment: StoredAttachment, of message: StoredMessage) {
        guard store.setHidden(hidden, messageID: message.id, attachmentID: attachment.id) else { return }
        if hidden { expanded.remove(attachment.id) }
        revision += 1
        model?.announce(hidden ? "Transcript hidden" : "Transcript shown")
    }

    /// Expands or collapses a long transcript in place.
    public func setExpanded(_ isExpanded: Bool, attachmentID: UUID) {
        if isExpanded { expanded.insert(attachmentID) } else { expanded.remove(attachmentID) }
    }

    /// Search in chat selected a match: reveals and highlights it until search ends.
    public func revealForSearch(attachmentID: UUID, query: String) {
        searchReveal = (attachmentID, query)
        expanded.insert(attachmentID)
    }

    /// Search ended: the note returns to its saved visibility.
    public func endSearchReveal() {
        if let reveal = searchReveal { expanded.remove(reveal.attachmentID) }
        searchReveal = nil
    }

    /// Forgets the transcripts of a message whose audio or message was removed, and cancels
    /// its pending work.
    public func discard(messageID: UUID, attachmentIDs: [UUID]) {
        for id in attachmentIDs {
            tasks[id]?.cancel()
            tasks[id] = nil
            activities[id] = nil
            expanded.remove(id)
        }
        store.remove(messageID: messageID)
        revision += 1
    }

    // MARK: Automatic transcription

    /// A received message was stored or verified: transcribes its voice note when Automatic
    /// transcription applies (`AutoTranscriptionPolicy`).
    func noteReceived(_ message: StoredMessage) {
        guard preferences.isAutomatic, preferences.hasConsented, let engine,
              let note = message.attachments?.first(where: { $0.kind == .audio }) else { return }
        let size = localByteCount(note, of: message)
        let hasTranscript = store.transcript(messageID: message.id, attachmentID: note.id) != nil
        Task { [weak self] in
            let access = await engine.access()
            guard let self else { return }
            self.access = access
            guard AutoTranscriptionPolicy.shouldTranscribe(
                message, localByteCount: size, isEnabled: self.preferences.isAutomatic, enabledAt: self.preferences.automaticSince,
                access: access, hasTranscript: hasTranscript
            ) else { return }
            self.start(note, of: message, automatic: true)
        }
    }
}

extension MessengerModel {
    /// Hands a stored or newly verified received message to Automatic transcription.
    func transcribeIfAutomatic(_ message: StoredMessage) {
        guard message.direction == .inbound, message.hasAttachments else { return }
        voiceTranscription.noteReceived(message)
    }
}

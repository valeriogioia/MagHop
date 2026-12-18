// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Builders for transcript tests.
private enum TranscriptFixture {
    static let peer = Data(repeating: 0x21, count: 16)
    static let otherPeer = Data(repeating: 0x22, count: 16)
    static let words = "Hey, I just got to the lake. Wait for me on the bench by the boathouse. There is a great view."

    /// A playable Ogg Opus voice note record of `size` bytes.
    static func note(
        size: Int = 4_000, usability: AttachmentUsability = .ready, isRemoved: Bool = false, mode: UInt8 = LXMFAudioMode.opusOgg,
        duration: Double? = 23
    ) -> StoredAttachment {
        StoredAttachment(
            kind: .audio, name: "Voice note.ogg", size: size, audioMode: mode, duration: duration, usability: usability, isRemoved: isRemoved
        )
    }

    /// A message carrying `attachments`.
    static func message(
        direction: StoredMessage.Direction = .inbound, signature: SignatureState? = .valid, text: String = "",
        attachments: [StoredAttachment], receivedAt: Date? = Date(timeIntervalSinceReferenceDate: 800_000_000), peer: Data = peer
    ) -> StoredMessage {
        var message = StoredMessage(
            peer: peer, direction: direction, text: text, date: Date(timeIntervalSinceReferenceDate: 800_000_000),
            signature: direction == .inbound ? signature : nil, receivedAt: direction == .inbound ? receivedAt : nil
        )
        message.attachments = attachments
        return message
    }

    /// Fresh UserDefaults for preference tests.
    static func defaults() -> UserDefaults {
        let name = "VoiceTranscriptTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}

@Suite("Voice transcript store")
struct VoiceTranscriptStoreTests {
    /// Writes a recording so the message folder exists, and returns the stores.
    private func stores(_ directory: TemporaryDirectory, message: StoredMessage) throws -> (VoiceTranscriptStore, AttachmentFileStore) {
        let files = AttachmentFileStore(storeDirectory: directory.url)
        for note in message.attachments ?? [] {
            try files.write(Data(repeating: 1, count: note.size), messageID: message.id, attachmentID: note.id)
        }
        return (VoiceTranscriptStore(storeDirectory: directory.url), files)
    }

    @Test("A saved transcript reads back, also from a new store, and stays out of attachment bytes")
    func saveAndReload() throws {
        let directory = try TemporaryDirectory()
        let note = TranscriptFixture.note()
        let message = TranscriptFixture.message(attachments: [note])
        let (store, files) = try stores(directory, message: message)
        let transcript = VoiceTranscript(peer: message.peer, messageID: message.id, attachmentID: note.id, text: TranscriptFixture.words, language: "en-US")
        try store.save(transcript)
        #expect(store.transcript(of: message) == transcript)
        #expect(VoiceTranscriptStore(storeDirectory: directory.url).transcript(of: message) == transcript)
        // Message info's attachment total counts only the recording.
        #expect(files.bytes(messageID: message.id) == note.size)
        // Nothing about it joins the message itself.
        #expect(message.text.isEmpty && message.title.isEmpty)
        let file = store.url(messageID: message.id, attachmentID: note.id)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test("Hide keeps the words and language; reveal shows them again without recognition")
    func hideAndReveal() throws {
        let directory = try TemporaryDirectory()
        let note = TranscriptFixture.note()
        let message = TranscriptFixture.message(attachments: [note])
        let (store, _) = try stores(directory, message: message)
        try store.save(VoiceTranscript(peer: message.peer, messageID: message.id, attachmentID: note.id, text: "Hello", language: "it-IT"))
        #expect(store.setHidden(true, messageID: message.id, attachmentID: note.id))
        let hidden = try #require(VoiceTranscriptStore(storeDirectory: directory.url).transcript(of: message))
        #expect(hidden.isHidden && hidden.text == "Hello" && hidden.language == "it-IT")
        #expect(store.setHidden(false, messageID: message.id, attachmentID: note.id))
        #expect(store.transcript(of: message)?.isHidden == false)
        // Nothing saved: nothing to hide.
        #expect(!store.setHidden(true, messageID: UUID(), attachmentID: note.id))
    }

    @Test("Removing the recording, the message or the chat erases the transcript and its index entry")
    func erasedWithSource() throws {
        let directory = try TemporaryDirectory()
        let note = TranscriptFixture.note()
        let message = TranscriptFixture.message(attachments: [note])
        let (store, files) = try stores(directory, message: message)
        try store.save(VoiceTranscript(peer: message.peer, messageID: message.id, attachmentID: note.id, text: "boathouse", language: "en-US"))
        #expect(store.transcripts(in: [message]).count == 1)
        files.removeAll(messageID: message.id)
        #expect(store.transcript(of: message) == nil)
        #expect(store.transcripts(in: [message]).isEmpty)
        #expect(ChatSearch.matches("boathouse", in: [message], transcripts: store.transcript(of:)).isEmpty)
        // A late result never brings the source back.
        #expect(throws: (any Error).self) {
            try store.save(VoiceTranscript(peer: message.peer, messageID: message.id, attachmentID: note.id, text: "late", language: "en-US"))
        }
    }

    @Test("Trimming old messages erases their transcripts")
    func erasedWhenTrimmed() throws {
        let directory = try TemporaryDirectory()
        let note = TranscriptFixture.note()
        let message = TranscriptFixture.message(attachments: [note])
        let (store, files) = try stores(directory, message: message)
        try store.save(VoiceTranscript(peer: message.peer, messageID: message.id, attachmentID: note.id, text: "old", language: "en-US"))
        files.removeAll(except: [])
        #expect(store.transcript(of: message) == nil)
    }

    @Test("Each identity's store and chat sees only its own transcripts")
    func perIdentityAndChat() throws {
        let first = try TemporaryDirectory()
        let second = try TemporaryDirectory()
        let note = TranscriptFixture.note()
        let message = TranscriptFixture.message(attachments: [note])
        let (store, _) = try stores(first, message: message)
        let (other, _) = try stores(second, message: message)
        try store.save(VoiceTranscript(peer: message.peer, messageID: message.id, attachmentID: note.id, text: "mine", language: "en-US"))
        #expect(other.transcript(of: message) == nil)
        // The same ids in another chat do not match the record's chat.
        var elsewhere = message
        elsewhere.peer = TranscriptFixture.otherPeer
        #expect(store.transcript(of: elsewhere) == nil)
    }
}

@Suite("Voice transcript eligibility")
struct VoiceTranscriptEligibilityTests {
    @Test("Every playable received or sent recording offers Transcribe")
    func playableNotes() {
        let note = TranscriptFixture.note()
        let received = TranscriptFixture.message(attachments: [note])
        let sent = TranscriptFixture.message(direction: .outbound, attachments: [note])
        let late = TranscriptFixture.message(attachments: [note], receivedAt: Date(timeIntervalSinceReferenceDate: 800_040_000))
        for message in [received, sent, late] {
            #expect(VoiceTranscriptEligibility.note(of: message, localByteCount: note.size) == note)
        }
        // A received note from before signatures were recorded counts as verified, as in the bubble.
        #expect(VoiceTranscriptEligibility.canTranscribe(note, in: TranscriptFixture.message(signature: nil, attachments: [note]), localByteCount: note.size))
    }

    @Test("Unverified, invalid, incomplete, removed and unsupported notes do not")
    func ineligibleNotes() {
        let note = TranscriptFixture.note()
        #expect(!VoiceTranscriptEligibility.canTranscribe(note, in: TranscriptFixture.message(signature: .unknownSender, attachments: [note]), localByteCount: note.size))
        #expect(!VoiceTranscriptEligibility.canTranscribe(note, in: TranscriptFixture.message(signature: .invalid, attachments: [note]), localByteCount: note.size))
        let message = TranscriptFixture.message(attachments: [note])
        #expect(!VoiceTranscriptEligibility.canTranscribe(note, in: message, localByteCount: note.size - 1))
        #expect(!VoiceTranscriptEligibility.canTranscribe(note, in: message, localByteCount: nil))
        let removed = TranscriptFixture.note(isRemoved: true)
        #expect(!VoiceTranscriptEligibility.canTranscribe(removed, in: TranscriptFixture.message(attachments: [removed]), localByteCount: removed.size))
        let codec2 = TranscriptFixture.note(usability: .unsupportedAudio, mode: LXMFAudioMode.codec2_2400)
        #expect(!VoiceTranscriptEligibility.canTranscribe(codec2, in: TranscriptFixture.message(attachments: [codec2]), localByteCount: codec2.size))
        let file = StoredAttachment(kind: .file, name: "a.ogg", size: 10)
        #expect(VoiceTranscriptEligibility.note(of: TranscriptFixture.message(attachments: [file]), localByteCount: 10) == nil)
    }
}

@Suite("Automatic transcription")
struct AutoTranscriptionTests {
    private let enabledAt = Date(timeIntervalSinceReferenceDate: 799_999_000)

    /// The policy for `message` with the switch on and access granted unless overridden.
    private func decide(
        _ message: StoredMessage, isEnabled: Bool = true, enabledAt: Date? = nil, access: SpeechAccess = .granted, hasTranscript: Bool = false,
        size: Int? = 4_000
    ) -> Bool {
        AutoTranscriptionPolicy.shouldTranscribe(
            message, localByteCount: size, isEnabled: isEnabled, enabledAt: enabledAt ?? self.enabledAt, access: access, hasTranscript: hasTranscript
        )
    }

    @Test("A new verified received note is transcribed")
    func newReceivedNote() {
        #expect(decide(TranscriptFixture.message(attachments: [TranscriptFixture.note()])))
    }

    @Test("Off, no access, the backlog, sent, unverified, incomplete and done notes are not")
    func exclusions() {
        let note = TranscriptFixture.note()
        let message = TranscriptFixture.message(attachments: [note])
        #expect(!decide(message, isEnabled: false))
        #expect(!decide(message, access: .denied))
        #expect(!decide(message, access: .notDetermined))
        #expect(!decide(message, enabledAt: Date(timeIntervalSinceReferenceDate: 800_000_001)))
        #expect(!decide(TranscriptFixture.message(attachments: [note], receivedAt: nil)))
        #expect(!decide(TranscriptFixture.message(direction: .outbound, attachments: [note])))
        #expect(!decide(TranscriptFixture.message(signature: .unknownSender, attachments: [note])))
        #expect(!decide(message, size: 100))
        #expect(!decide(message, hasTranscript: true))
    }

    @Test("Turning it on needs consent and starts a new window; turning it off keeps the language")
    @MainActor
    func preferences() {
        let defaults = TranscriptFixture.defaults()
        let preferences = VoiceTranscriptionPreferences(defaults: defaults)
        #expect(!preferences.isAutomatic && !preferences.hasConsented && preferences.language == .automatic)
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        preferences.recordConsent()
        preferences.setAutomatic(true, now: now)
        preferences.setLanguage(.specific("it-IT"))
        let reloaded = VoiceTranscriptionPreferences(defaults: defaults)
        #expect(reloaded.isAutomatic && reloaded.hasConsented && reloaded.automaticSince == now)
        #expect(reloaded.language == .specific("it-IT") && reloaded.language.title == "Italian")
        reloaded.setAutomatic(false)
        #expect(!VoiceTranscriptionPreferences(defaults: defaults).isAutomatic)
        #expect(VoiceTranscriptionPreferences(defaults: defaults).language == .specific("it-IT"))
    }
}

@Suite("Voice note preview privacy")
struct VoiceTranscriptPrivacyTests {
    @Test("Chats and notifications read Voice note (0:23), never the transcript")
    @MainActor
    func previews() throws {
        let directory = try TemporaryDirectory()
        let note = TranscriptFixture.note(duration: 23.4)
        let message = TranscriptFixture.message(attachments: [note])
        try AttachmentFileStore(storeDirectory: directory.url).write(Data(repeating: 1, count: note.size), messageID: message.id, attachmentID: note.id)
        let store = VoiceTranscriptStore(storeDirectory: directory.url)
        try store.save(VoiceTranscript(peer: message.peer, messageID: message.id, attachmentID: note.id, text: TranscriptFixture.words, language: "en-US"))

        let row = ChatSummary(peer: StoredPeer(destination: message.peer), lastMessage: message)
        #expect(row.preview == "Voice note (0:23)")
        let alert = MessageNotification(message: message, senderName: "Luca", badge: 1, preview: .nameAndMessage)
        #expect(alert.body == "Voice note (0:23)")
        for preview in [NotificationPreview.nameOnly, .hidden] {
            let quiet = MessageNotification(message: message, senderName: "Luca", badge: 1, preview: preview)
            #expect(!quiet.body.contains("boathouse") && !quiet.accessibilityText.contains("boathouse"))
        }
        let unknown = TranscriptFixture.message(attachments: [TranscriptFixture.note(duration: nil)])
        #expect(ChatSummary(peer: StoredPeer(destination: message.peer), lastMessage: unknown).preview == "Voice note")
        // Replies and reports quote only the safe label.
        #expect(MessengerModel.excerpt(of: message) == "Voice note")
        for text in [row.preview, alert.body, alert.accessibilityText, MessengerModel.excerpt(of: message), message.visibleText] {
            #expect(!text.contains("boathouse"))
        }
    }

    @Test("A caption still shows as the preview")
    func caption() {
        let message = TranscriptFixture.message(text: "Take the north trail", attachments: [TranscriptFixture.note()])
        #expect(ChatSummary(peer: StoredPeer(destination: message.peer), lastMessage: message).preview == "Take the north trail")
    }

    @Test("VoiceOver reads the duration, then the visible transcript")
    func spoken() {
        #expect(VoiceTranscriptText.spokenLabel(duration: 23, transcript: "Take the path.") == "Voice note, 23 seconds. Transcript: Take the path.")
        #expect(VoiceTranscriptText.spokenLabel(duration: 23, transcript: nil) == "Voice note, 23 seconds")
        #expect(VoiceTranscriptText.quoted("Hi") == "“Hi”")
    }
}

@Suite("Search in chat")
struct ChatSearchTests {
    @Test("Saved transcripts, hidden ones included, and message text match, newest first")
    func matches() throws {
        let directory = try TemporaryDirectory()
        let note = TranscriptFixture.note()
        var voice = TranscriptFixture.message(attachments: [note])
        voice.date = Date(timeIntervalSinceReferenceDate: 800_000_100)
        voice.receivedAt = voice.date
        let text = TranscriptFixture.message(direction: .outbound, text: "See you at the Boathouse", attachments: [])
        let invalid = TranscriptFixture.message(signature: .invalid, text: "boathouse spam", attachments: [])
        try AttachmentFileStore(storeDirectory: directory.url).write(Data(repeating: 1, count: note.size), messageID: voice.id, attachmentID: note.id)
        let store = VoiceTranscriptStore(storeDirectory: directory.url)
        try store.save(VoiceTranscript(peer: voice.peer, messageID: voice.id, attachmentID: note.id, text: TranscriptFixture.words, language: "en-US"))
        store.setHidden(true, messageID: voice.id, attachmentID: note.id)

        let found = ChatSearch.matches("boathouse", in: [text, voice, invalid], transcripts: store.transcript(of:))
        #expect(found.map(\.messageID) == [voice.id, text.id])
        #expect(found.first?.source == .transcript)
        #expect(found.last?.source == .text)
        #expect(ChatSearch.matches("  ", in: [text, voice], transcripts: store.transcript(of:)).isEmpty)
        #expect(ChatSearch.matches("mountains", in: [text, voice], transcripts: store.transcript(of:)).isEmpty)
    }

    @Test("Excerpts keep six words before and seven after, with ellipses and the match range")
    func excerpt() throws {
        let result = try #require(ChatSearch.excerpt(of: TranscriptFixture.words, matching: "BOATHOUSE"))
        #expect(result.text == "…me on the bench by the boathouse. There is a great view.")
        #expect(result.text[result.highlight] == "boathouse")
        let long = "one two three four five six seven eight nine ten match a b c d e f g h i"
        let cut = try #require(ChatSearch.excerpt(of: long, matching: "match"))
        #expect(cut.text == "…five six seven eight nine ten match a b c d e f g…")
        #expect(ChatSearch.ranges(of: "a", in: "a banana").count == 4)
        #expect(ChatSearch.excerpt(of: "Café", matching: "cafe") != nil)
    }
}

@Suite("Voice transcription controller")
@MainActor
struct VoiceTranscriptionControllerTests {
    /// Waits on the main actor until `condition` holds, for at most 30 seconds.
    private func settles(_ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// A model with one received voice note on disk, and a controller with `engine`.
    private func harness(
        engine: MockVoiceTranscriptionEngine, consented: Bool = true
    ) throws -> (TemporaryDirectory, MessengerModel, VoiceTranscriptionController, StoredMessage, StoredAttachment) {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let audio = try OpusVoiceCodec.encode(samples: (0 ..< 48_000).map { Float(sin(Double($0) / 20)) * 0.3 })
        let note = StoredAttachment(kind: .audio, name: "Voice note.ogg", size: audio.count, audioMode: LXMFAudioMode.opusOgg, duration: 1)
        let id = UUID()
        try store.attachmentFiles.write(audio, messageID: id, attachmentID: note.id)
        let message = store.addOutbound(id: id, to: TranscriptFixture.peer, text: "", at: Date(), attachments: [note])
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: store)
        let preferences = VoiceTranscriptionPreferences(defaults: TranscriptFixture.defaults())
        if consented { preferences.recordConsent() }
        let controller = VoiceTranscriptionController(model: model, storeDirectory: directory.url, preferences: preferences, engine: engine)
        return (directory, model, controller, message, note)
    }

    @Test("The first request explains first; Continue transcribes without touching the message")
    func explainThenTranscribe() async throws {
        let (directory, model, controller, message, note) = try harness(engine: MockVoiceTranscriptionEngine(text: "Take the path"), consented: false)
        defer { withExtendedLifetime(directory) {} }
        #expect(controller.canTranscribe(note, in: message))
        controller.transcribe(note, of: message)
        #expect(controller.activities[note.id] == .explaining)
        controller.dismissExplanation(note)
        #expect(controller.activities[note.id] == nil && !controller.preferences.hasConsented)
        controller.transcribe(note, of: message)
        controller.continueAfterExplanation(note, of: message)
        #expect(await settles { controller.transcript(messageID: message.id, attachmentID: note.id) != nil })
        #expect(controller.transcript(messageID: message.id, attachmentID: note.id)?.text == "Take the path")
        #expect(model.messages(with: message.peer).first?.text == "")
        controller.setHidden(true, attachment: note, of: message)
        #expect(controller.visibleTranscript(messageID: message.id, attachmentID: note.id) == nil)
        controller.revealForSearch(attachmentID: note.id, query: "path")
        #expect(controller.visibleTranscript(messageID: message.id, attachmentID: note.id) != nil)
        controller.endSearchReveal()
        #expect(controller.visibleTranscript(messageID: message.id, attachmentID: note.id) == nil)
        controller.transcribe(note, of: message)
        #expect(controller.visibleTranscript(messageID: message.id, attachmentID: note.id) != nil)
    }

    @Test("Failures stay inline and save nothing")
    func failures() async throws {
        for (engine, error) in [
            (MockVoiceTranscriptionEngine(failure: .noSpeech), VoiceTranscriptionError.noSpeech),
            (MockVoiceTranscriptionEngine(access: .denied), .accessDenied),
            (MockVoiceTranscriptionEngine(access: .notDetermined, requestedAccess: .denied), .accessDenied),
            (MockVoiceTranscriptionEngine(failure: .languageUnavailable), .languageUnavailable),
        ] {
            let (directory, model, controller, message, note) = try harness(engine: engine)
            defer { withExtendedLifetime((directory, model)) {} }
            controller.transcribe(note, of: message)
            #expect(await settles { controller.activities[note.id] == .failed(error) })
            #expect(controller.transcript(messageID: message.id, attachmentID: note.id) == nil)
        }
    }

    @Test("Removing the audio discards the result and erases the transcript")
    func removal() async throws {
        let (directory, model, controller, message, note) = try harness(engine: MockVoiceTranscriptionEngine())
        defer { withExtendedLifetime(directory) {} }
        controller.transcribe(note, of: message)
        #expect(await settles { controller.transcript(messageID: message.id, attachmentID: note.id) != nil })
        model.removeAttachments(messageID: message.id, peer: message.peer)
        #expect(controller.transcript(messageID: message.id, attachmentID: note.id) == nil)
    }
}

@Suite("Voice transcription language")
struct VoiceTranscriptionLanguageTests {
    @Test("Automatic follows the device's first preferred language, not the app's English")
    func automaticUsesDeviceLanguage() {
        let locale = VoiceTranscriptionLanguage.deviceLanguageLocale(preferred: ["it-IT", "en-GB"])
        #expect(locale.language.languageCode?.identifier == "it")
        #expect(VoiceTranscriptionLanguage.automatic.locale(deviceLocale: locale).identifier == locale.identifier)
        #expect(VoiceTranscriptionLanguage.deviceLanguageLocale(preferred: []).identifier == Locale.current.identifier)
    }
}

@Suite("Voice transcript language change")
struct VoiceTranscriptLanguageChangeTests {
    @Test("A result in another language counts as different, the same language does not")
    func differs() {
        #expect(VoiceTranscriptionController.differs("en-US", from: Locale(identifier: "it-IT")))
        #expect(!VoiceTranscriptionController.differs("it-IT", from: Locale(identifier: "it")))
    }
}

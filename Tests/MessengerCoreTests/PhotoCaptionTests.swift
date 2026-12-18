// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

@Suite("Photo captions")
struct PhotoCaptionTests {
    /// A message with `attachments`, received unless `direction` says otherwise.
    private func message(
        title: String = "", _ text: String, attachments: [StoredAttachment]? = nil,
        direction: StoredMessage.Direction = .inbound, signature: SignatureState? = .valid
    ) -> StoredMessage {
        var message = StoredMessage(
            peer: Fixture.destination(1), direction: direction, title: title, text: text, date: Date(),
            signature: direction == .inbound ? signature : nil
        )
        message.attachments = attachments
        return message
    }

    /// The record of a photo, named as the app names received photos.
    private var photo: StoredAttachment {
        StoredAttachment(kind: .image, name: StoredAttachment.photoName(format: "jpg"), size: 92_000, format: "jpg")
    }

    /// The record of a document named `name`.
    private func document(_ name: String) -> StoredAttachment {
        StoredAttachment(kind: .file, name: name, size: 2_400)
    }

    @Test("A bracketed image name alone in the body is hidden, with no caption left")
    func labelOnly() {
        let received = message("[IMG_2048.JPG]", attachments: [photo])
        #expect(received.visibleText.isEmpty)
        #expect(PhotoCaption.visibleBody(of: received).isEmpty)
        #expect(received.text == "[IMG_2048.JPG]")
    }

    @Test("A label on the first or the last line is hidden; the caption stays")
    func firstOrLastLine() {
        #expect(message("[IMG_2048.JPG]\nMeet me on the porch at ten?", attachments: [photo]).visibleText
            == "Meet me on the porch at ten?")
        #expect(message("Meet me on the porch at ten?\n[IMG_2048.JPG]", attachments: [photo]).visibleText
            == "Meet me on the porch at ten?")
        #expect(message("[a.png]\nLook\n[b.heic]", attachments: [photo]).visibleText == "Look")
        // A label in the middle is not an automatic label.
        #expect(message("One\n[IMG_1.JPG]\nTwo", attachments: [photo]).visibleText == "One\n[IMG_1.JPG]\nTwo")
    }

    @Test("The title is checked on its own")
    func title() {
        let labelled = message(title: "[Lake cabin.jpg]", "Here’s everything for tomorrow.", attachments: [photo])
        #expect(labelled.visibleText == "Here’s everything for tomorrow.")
        #expect(PhotoCaption.visibleTitle(of: labelled).isEmpty)
        let genuine = message(title: "Cabin", "[IMG_2048.JPG]", attachments: [photo])
        #expect(genuine.visibleText == "Cabin")
        #expect(PhotoCaption.visibleTitle(of: genuine) == "Cabin")
    }

    @Test("The sender's name can differ from the local Photo.jpg; the known name also matches")
    func knownAndDifferentNames() {
        #expect(message("[DSC00412.webp]", attachments: [photo]).visibleText.isEmpty)
        #expect(message("[Photo.jpg]", attachments: [photo]).visibleText.isEmpty)
        let named = StoredAttachment(kind: .image, name: "cabin shot", size: 10)
        #expect(message("[cabin shot]", attachments: [named]).visibleText.isEmpty)
    }

    @Test("Ordinary brackets and inline references are kept")
    func ordinaryBrackets() {
        for text in ["[sic] it works", "[draft]", "See [IMG_2048.JPG] above", "[folder/IMG_1.JPG]", "[[IMG_1.JPG]]", "[notes.txt]"] {
            #expect(message(text, attachments: [photo]).visibleText == text)
        }
    }

    @Test("Text-only, outgoing and document-only messages are unchanged")
    func untouched() {
        #expect(message("[IMG_2048.JPG]").visibleText == "[IMG_2048.JPG]")
        #expect(message("[IMG_2048.JPG]", attachments: [photo], direction: .outbound).visibleText == "[IMG_2048.JPG]")
        #expect(message("[Trail.pdf]", attachments: [document("Trail.pdf")]).visibleText == "[Trail.pdf]")
        #expect(message(title: "T", "Body").visibleText == "Body")
    }

    @Test("A caption with a file name keeps the caption and the document names")
    func mixedMessage() {
        let mixed = message(title: "[Lake cabin.jpg]", "Here’s everything.\n[IMG_9.HEIC]", attachments: [photo, document("Trail notes.txt")])
        #expect(mixed.visibleText == "Here’s everything.")
        #expect(PhotoCaption.displayName(of: mixed.attachments![0], in: mixed) == "Photo")
        #expect(PhotoCaption.displayName(of: mixed.attachments![1], in: mixed) == "Trail notes.txt")
    }

    @Test("Summaries use the visible text, or Photo when no caption remains") @MainActor
    func summaries() {
        let labelled = message("[IMG_2048.JPG]", attachments: [photo])
        #expect(PhotoCaption.summary(of: labelled) == "Photo")
        #expect(MessengerModel.excerpt(of: labelled) == "Photo")
        let captioned = message("[IMG_2048.JPG]\nMeet me at ten", attachments: [photo])
        #expect(MessengerModel.excerpt(of: captioned) == "Meet me at ten")
        #expect(ChatSummary(peer: StoredPeer(destination: Fixture.destination(1)), lastMessage: labelled).preview == "Photo")
        #expect(ChatSummary(peer: StoredPeer(destination: Fixture.destination(1)), lastMessage: captioned).preview == "Meet me at ten")
    }

    @Test("Notifications show the visible text and keep the privacy rules")
    func notifications() {
        let labelled = message("[IMG_2048.JPG]", attachments: [photo])
        #expect(MessageNotification(message: labelled, senderName: "Luca", badge: 1).body == "Photo")
        let captioned = message("Porch at ten?\n[IMG_2048.JPG]", attachments: [photo])
        #expect(MessageNotification(message: captioned, senderName: "Luca", badge: 1).body == "Porch at ten?")
        #expect(MessageNotification(message: captioned, senderName: "Luca", badge: 1, preview: .nameOnly).body
            == MessageNotification(message: message("x"), senderName: "Luca", badge: 1, preview: .nameOnly).body)
        let invalid = message("[IMG_2048.JPG]\nSecret", attachments: [photo], signature: .invalid)
        #expect(MessageNotification(message: invalid, senderName: "Luca", badge: 1).body == MessageNotification.unverifiedBody)
    }

    /// The record of a playable voice note.
    private var voiceNote: StoredAttachment {
        StoredAttachment(kind: .audio, name: "Voice note.ogg", size: 3_100, audioMode: LXMFAudioMode.opusOgg, duration: 2)
    }

    @Test("An exact Voice message in the title, the body or both is an automatic label")
    func voiceLabel() {
        let body = message("Voice message", attachments: [voiceNote])
        #expect(body.visibleText.isEmpty)
        #expect(PhotoCaption.visibleBody(of: body).isEmpty)
        #expect(body.text == "Voice message")
        let title = message(title: "  Voice message\n", "", attachments: [voiceNote])
        #expect(title.visibleText.isEmpty)
        #expect(PhotoCaption.visibleTitle(of: title).isEmpty)
        #expect(message(title: "Voice message", " Voice message ", attachments: [voiceNote]).visibleText.isEmpty)
        // Each field is checked on its own; blank fields drop out.
        let captioned = message(title: "Voice message", "Take the north trail.", attachments: [voiceNote])
        #expect(captioned.visibleText == "Take the north trail.")
        #expect(PhotoCaption.visibleTitle(of: captioned).isEmpty)
        #expect(message(title: "Trail", "Voice message", attachments: [voiceNote]).visibleText == "Trail")
        #expect(message(title: "   ", "Take the north trail.", attachments: [voiceNote]).visibleText == "Take the north trail.")
    }

    @Test("Genuine captions, outgoing notes, other attachments and text messages keep Voice message")
    func voiceLabelKept() {
        #expect(message("Voice message about the trail", attachments: [voiceNote]).visibleText == "Voice message about the trail")
        #expect(message("voice message", attachments: [voiceNote]).visibleText == "voice message")
        #expect(message("Voice message", attachments: [voiceNote], direction: .outbound).visibleText == "Voice message")
        #expect(message("Voice message", attachments: [voiceNote, document("Map.pdf")]).visibleText == "Voice message")
        #expect(message("Voice message", attachments: [voiceNote, photo]).visibleText == "Voice message")
        #expect(message("Voice message").visibleText == "Voice message")
    }

    @Test("A voice note without a caption keeps the Voice note fallbacks") @MainActor
    func voiceFallbacks() {
        let labelled = message("Voice message", attachments: [voiceNote])
        #expect(PhotoCaption.summary(of: labelled) == "Voice note")
        #expect(MessengerModel.excerpt(of: labelled) == "Voice note")
        #expect(PhotoCaption.previewSummary(of: labelled) == VoiceTranscriptText.previewLabel(duration: 2))
        #expect(ChatSummary(peer: StoredPeer(destination: Fixture.destination(1)), lastMessage: labelled).preview
            == VoiceTranscriptText.previewLabel(duration: 2))
        #expect(MessageNotification(message: labelled, senderName: "Luca", badge: 1).body == VoiceTranscriptText.previewLabel(duration: 2))
        // Search never finds the automatic label.
        #expect(ChatSearch.matches("voice message", in: [labelled]) { _ in nil }.isEmpty)
        let captioned = message("Voice message from the trail", attachments: [voiceNote])
        #expect(ChatSearch.matches("voice message", in: [captioned]) { _ in nil }.count == 1)
        #expect(MessengerModel.excerpt(of: captioned) == "Voice message from the trail")
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import RNSKit
import SwiftUI
import Testing

/// The bubbles of messages with attachments on Mac: their designed widths (desktop.css
/// `.bubble.audio`, `.bundle` and `.doc`) and the space below a photo.
@MainActor
struct MacAttachmentBubbleTests {
    /// The width of the message rows in conversations of 440, 760 and 930 pt.
    nonisolated static let rowWidths: [CGFloat] = [408, 728, 788]

    /// A voice note is 320 pt wide, with or without a caption or a long transcript.
    @Test(arguments: rowWidths)
    func voiceNote(width: CGFloat) async throws {
        let transcript = String(repeating: "Take the path past the bakery and follow the blue signs. ", count: 8)
        for (caption, text) in [("", nil), ("At the lake.", nil), ("", transcript)] as [(String, String?)] {
            let bubble = try await bubble(voice: true, caption: caption, transcript: text, width: width)
            #expect(abs(bubble.width - 320) <= 1, "caption \"\(caption)\", transcript \(text != nil): \(bubble.width) pt")
        }
    }

    /// A photo with a file is a 330 pt bundle, whatever the length of the name.
    @Test(arguments: rowWidths)
    func photoWithFile(width: CGFloat) async throws {
        for name in ["Notes.txt", "A very long file name of the northern ridge hiking notes.txt"] {
            let bubble = try await bubble(photo: true, file: name, width: width)
            #expect(abs(bubble.width - 330) <= 1, "\(name): \(bubble.width) pt")
        }
    }

    /// A file alone is as wide as its name, up to the width of a bundle.
    @Test func fileAlone() async throws {
        let short = try await bubble(file: "Notes.txt", width: 788)
        #expect((80...200).contains(short.width), "\(short.width) pt")
        let long = try await bubble(file: "A very long file name of the northern ridge hiking notes.txt", width: 788)
        #expect(long.width > short.width && long.width <= 331, "\(long.width) pt")
        #expect(long.height > short.height, "the long name wraps")
    }

    /// In a row too narrow for them the bubbles shrink and leave the room of Reply and More.
    @Test func narrowRow() async throws {
        for bubble in [try await bubble(voice: true, width: 350), try await bubble(photo: true, file: "Notes.txt", width: 350)] {
            #expect(abs(bubble.width - (350 - MacLayout.hoverActionsRoom)) <= 1, "\(bubble.width) pt")
        }
    }

    /// A photo without a caption has its 4 pt inset below, also under a quote.
    @Test func noStripBelowAPhoto() async throws {
        for quote in [false, true] {
            let bubble = try await bubble(photo: true, quote: quote, width: 728)
            #expect(abs(bubble.bottomStrip - PhotoFit.inset) <= 0.5, "quote \(quote): \(bubble.bottomStrip) pt")
        }
    }

    // MARK: - Drawing

    /// The photo and the voice note of every message, made once.
    private static let photo = DemoAttachments.photo(width: 660, height: 440)
    private static let note = DemoSharedItems.voiceNote(seconds: 3)

    /// What was measured of a drawn bubble, in points.
    private struct Bubble {
        /// The extent of the bubble's fill.
        let width: CGFloat, height: CGFloat
        /// The height of the plain fill at the bottom, in the middle of the bubble.
        let bottomStrip: CGFloat
    }

    /// Draws one of our messages in Pop Light, whose lime fill nothing else in the row has, and
    /// measures its bubble.
    private func bubble(
        photo: Bool = false, file: String? = nil, voice: Bool = false, caption: String = "", transcript: String? = nil, quote: Bool = false,
        width: CGFloat
    ) async throws -> Bubble {
        VoiceNotes.install(recording: false)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-bubble-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        var fields = LXMFAttachmentFields()
        if photo { fields.image = .init(format: "jpg", data: Self.photo) }
        if let file { fields.files = [.init(name: file, data: DemoAttachments.trailNotes())] }
        if voice { fields.audio = .init(mode: LXMFAudioMode.opusOgg, data: Self.note) }
        let id = UUID()
        let records = ReceivedAttachments.records(for: fields)
        for pair in records {
            try store.attachmentFiles.write(pair.data, messageID: id, attachmentID: pair.record.id)
        }
        let peer = DemoReferences.maya
        let message = store.addOutbound(id: id, to: peer, text: caption, at: Date(), attachments: records.map(\.record))
        if let transcript, let note = records.first?.record {
            try VoiceTranscriptStore(storeDirectory: store.directory).save(VoiceTranscript(
                peer: peer, messageID: id, attachmentID: note.id, text: transcript, language: "en-US"
            ))
        }
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        let row = MessageRow(
            message: message, senderName: "Maya Chen", now: Date(), isRevealed: false, toggleReveal: {}, model: model,
            replyQuote: quote ? .original(messageID: UUID(), author: .peer(peer), excerpt: "Coffee at the pier?") : nil, quoteAuthorName: "Maya Chen"
        )
        .environment(\.magHopTheme, .pop)
        .environment(\.colorScheme, .light)
        .environment(\.displayScale, 2)
        .environment(\.photoFitBounds, PhotoFitBounds(columnWidth: width + 32, windowHeight: 756))
        .frame(width: width, height: 640, alignment: .top)
        .background(Color.white)
        let host = NSHostingView(rootView: row)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        return try measure(host)
    }

    /// Finds the lime fill in the picture of `view`, at two pixels per point.
    private func measure(_ view: NSView) throws -> Bubble {
        let size = view.bounds.size
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.bitmapData)
        func isFill(_ x: Int, _ y: Int) -> Bool {
            let pixel = data + y * bitmap.bytesPerRow + x * 4
            return pixel[0] > 205 && pixel[1] > 245 && pixel[2] < 90
        }
        // A row every 8 pt is enough for the width; reading every pixel would hold the main actor
        // for seconds and disturb the other tests.
        var left = Int.max, right = -1
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 16) {
            guard let first = (0..<bitmap.pixelsWide).first(where: { isFill($0, y) }) else { continue }
            left = min(left, first)
            right = max(right, (first..<bitmap.pixelsWide).last { isFill($0, y) } ?? first)
        }
        try #require(right > left, "no bubble was drawn")
        let middle = (left + right) / 2
        let top = try #require((0..<bitmap.pixelsHigh).first { isFill(middle, $0) })
        let bottom = try #require((0..<bitmap.pixelsHigh).last { isFill(middle, $0) })
        let strip = (top...bottom).reversed().prefix { isFill(middle, $0) }.count
        return Bubble(width: CGFloat(right - left + 1) / 2, height: CGFloat(bottom - top + 1) / 2, bottomStrip: CGFloat(strip) / 2)
    }
}
#endif

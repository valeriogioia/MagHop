// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import RNSKit

/// Maya Chen's conversation of the Shared in chat boards (`mvp-shared-chat-*`,
/// `mvp-shared-files-*`), for screenshots with the mock engine: photos, files (TXT, PDF, GPX,
/// an audio file and a missing ZIP), voice notes and links, sent and received over two months.
/// Every value is local sample data; the example addresses never resolve.
public enum DemoSharedItems {
    /// Maya's address, the same conversation as the reply boards.
    public static let maya = DemoReferences.maya

    /// The names of the sample files.
    public enum Name {
        /// The PDF.
        public static let trailMap = "Trail map.pdf"
        /// Our text file.
        public static let hikingNotes = "Hiking notes.txt"
        /// The GPS track, shown with its metadata only.
        public static let northRidge = "North ridge.gpx"
        /// Our audio file.
        public static let fieldRecording = "Field recording.wav"
        /// The archive whose local copy is gone.
        public static let tripDocuments = "Trip documents.zip"
    }

    /// One sample message: its age in days and minutes, direction, text and attachments.
    private struct Sample {
        let days: Double
        let outbound: Bool
        let text: String
        let fields: LXMFAttachmentFields
        var missing: Bool = false
    }

    /// Adds Maya and the sample conversation to a mock store, once.
    ///
    /// - Parameters:
    ///   - store: The mock store.
    ///   - now: The time of launch; the messages are older.
    public static func seed(_ store: MessengerStore, now: Date) {
        guard store.messages(with: maya).isEmpty else { return }
        _ = store.recordAnnouncement(PeerAnnouncement(
            destination: maya, displayName: DemoReferences.mayaName, identityHash: Data(repeating: 0x6D, count: 16),
            heardAt: now.addingTimeInterval(-60), hops: 1, rawPacket: Data("mock-announce".utf8) + maya
        ))
        for (offset, sample) in samples().enumerated() {
            let date = now.addingTimeInterval(-sample.days * 86_400)
            let id = UUID()
            var records: [StoredAttachment] = []
            for pair in ReceivedAttachments.records(for: sample.fields) {
                try? store.attachmentFiles.write(pair.data, messageID: id, attachmentID: pair.record.id)
                records.append(pair.record)
            }
            if sample.missing, let last = records.last {
                // The bytes went missing: Shared in chat keeps the record with "Unavailable".
                try? FileManager.default.removeItem(at: store.attachmentFiles.url(messageID: id, attachmentID: last.id))
            }
            let attachments = records.isEmpty ? nil : records
            if sample.outbound {
                _ = store.addOutbound(id: id, to: maya, text: sample.text, at: date, attachments: attachments)
                _ = store.updateOutbound(id: id, status: .sent(at: date.addingTimeInterval(1)))
                _ = store.updateOutbound(id: id, status: .delivered(at: date.addingTimeInterval(3)))
            } else {
                _ = store.addInbound(InboundMessage(
                    messageHash: Data(repeating: 0xA0, count: 31) + Data([UInt8(offset)]), source: maya, sentAt: date,
                    receivedAt: date.addingTimeInterval(2), title: "", content: sample.text, signature: .valid, route: .direct
                ), read: true, id: id, attachments: attachments)
            }
        }
        store.markRead(maya)
    }

    /// The conversation, oldest first.
    private static func samples() -> [Sample] {
        func photo(_ width: Int, _ height: Int) -> LXMFAttachmentFields {
            var fields = LXMFAttachmentFields()
            fields.image = .init(format: "jpg", data: (try? PhotoEncoder.encode(DemoAttachments.photo(width: width, height: height), quality: .small).data) ?? Data())
            return fields
        }
        func file(_ name: String, _ data: Data) -> LXMFAttachmentFields {
            var fields = LXMFAttachmentFields()
            fields.files = [.init(name: name, data: data)]
            return fields
        }
        func voice(_ seconds: Double) -> LXMFAttachmentFields {
            var fields = LXMFAttachmentFields()
            fields.audio = .init(mode: LXMFAudioMode.opusOgg, data: voiceNote(seconds: seconds))
            return fields
        }
        let none = LXMFAttachmentFields()
        return [
            Sample(days: 40, outbound: false, text: "Mist in the pines", fields: photo(1200, 900)),
            Sample(days: 39, outbound: true, text: "", fields: voice(6)),
            Sample(days: 38, outbound: false, text: "", fields: file(Name.tripDocuments, Data(repeating: 0x50, count: 2048)), missing: true),
            Sample(days: 37, outbound: true, text: "Sunday looks good! https://weather.example/forecast/north-ridge", fields: none),
            Sample(days: 36, outbound: false, text: "Here’s the early train. https://rail.example/journey/mountain-line", fields: none),
            Sample(days: 35, outbound: true, text: "", fields: file(Name.fieldRecording, DemoAttachments.meetingPoint())),
            Sample(days: 34, outbound: false, text: "The red cable car", fields: photo(900, 1200)),
            Sample(days: 6, outbound: false, text: "", fields: file(Name.northRidge, DemoAttachments.northRidge())),
            Sample(days: 6, outbound: false, text: "", fields: voice(9)),
            Sample(days: 5, outbound: false, text: "The cabin is open until six. https://huts.example/visit/hours", fields: none),
            Sample(days: 5, outbound: false, text: "A curious cow", fields: photo(1200, 1200)),
            Sample(days: 4, outbound: true, text: "", fields: file(Name.hikingNotes, hikingNotes())),
            Sample(days: 4, outbound: true, text: "Meet at the trailhead https://maps.example/view?lat=46.62&lon=12.30", fields: none),
            Sample(days: 4, outbound: true, text: "", fields: voice(4)),
            Sample(days: 3, outbound: false, text: "Boats at the jetty", fields: photo(1600, 1000)),
            Sample(days: 3, outbound: false, text: "", fields: file(Name.trailMap, trailMap())),
            Sample(days: 3, outbound: false, text: "The lake trail for tomorrow https://trails.example/dolomites/lake-loop", fields: none),
            Sample(days: 3, outbound: false, text: "", fields: voice(12)),
            Sample(days: 2, outbound: false, text: "Found the cabin. Worth the climb!", fields: photo(1500, 1000)),
        ]
    }

    /// "Hiking notes.txt".
    static func hikingNotes() -> Data {
        Data("""
        Saturday, 08:15

        Meet at the trailhead. Take the blue trail if the bridge is open. Otherwise follow the signs to the bakery.

        Bring water and a warm layer.

        """.utf8)
    }

    /// A tone of `seconds`, encoded as an Ogg Opus voice note; empty when the codec is missing.
    static func voiceNote(seconds: Double) -> Data {
        let count = Int(seconds * OpusVoiceCodec.sampleRate)
        let samples = (0 ..< count).map { index -> Float in
            let time = Double(index) / OpusVoiceCodec.sampleRate
            let envelope = 0.2 + 0.8 * abs(sin(.pi * time * 2.3))
            return Float(0.3 * envelope * sin(2 * .pi * 220 * time))
        }
        return (try? OpusVoiceCodec.encode(samples: samples)) ?? Data()
    }

    /// "Trail map.pdf": one page with a title, the demo landscape and directions.
    static func trailMap() -> Data {
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 420, height: 520)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(box)
        draw("North Ridge", at: CGPoint(x: 28, y: 470), size: 14, color: CGColor(red: 0.03, green: 0.2, blue: 0.9, alpha: 1), in: context)
        draw("Lake loop", at: CGPoint(x: 28, y: 432), size: 30, color: CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1), in: context)
        if let source = decodedImage(DemoAttachments.photo(width: 728, height: 420)) {
            context.draw(source, in: CGRect(x: 28, y: 190, width: 364, height: 220))
        }
        draw("6.4 km round trip", at: CGPoint(x: 28, y: 150), size: 17, color: CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1), in: context)
        draw("Follow the water to the old mill. Turn left at", at: CGPoint(x: 28, y: 120), size: 13,
             color: CGColor(red: 0.35, green: 0.35, blue: 0.4, alpha: 1), in: context)
        draw("the bridge and climb to the cabin.", at: CGPoint(x: 28, y: 101), size: 13,
             color: CGColor(red: 0.35, green: 0.35, blue: 0.4, alpha: 1), in: context)
        context.endPDFPage()
        context.closePDF()
        return output as Data
    }

    /// Draws one line of text.
    private static func draw(_ text: String, at point: CGPoint, size: CGFloat, color: CGColor, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
        guard let string = CFAttributedStringCreate(nil, text as CFString, attributes) else { return }
        let line = CTLineCreateWithAttributedString(string)
        context.textPosition = point
        CTLineDraw(line, context)
    }

    /// Decodes image bytes for drawing.
    private static func decodedImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
#endif

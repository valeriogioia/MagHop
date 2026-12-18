// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import RNSKit
import UniformTypeIdentifiers

/// Sample photos and files of the attachment boards, for the demo network and screenshots
/// (`--mock-scenario attachments`).
public enum DemoAttachments {
    /// A drawn landscape (sky, mountains, lake and a cabin) as a JPEG of `width` × `height`.
    public static func photo(width: Int = 2400, height: Int = 1800) -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return Data() }
        let w = CGFloat(width)
        let h = CGFloat(height)
        func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ path: (CGMutablePath) -> Void) {
            let shape = CGMutablePath()
            path(shape)
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
            context.addPath(shape)
            context.fillPath()
        }
        // Sky, from light at the horizon to blue at the top (CoreGraphics' origin is the bottom).
        let gradient = CGGradient(
            colorsSpace: space,
            colors: [CGColor(red: 0.98, green: 0.86, blue: 0.70, alpha: 1), CGColor(red: 0.35, green: 0.62, blue: 0.90, alpha: 1)] as CFArray,
            locations: [0, 1]
        )!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h * 0.45), end: CGPoint(x: 0, y: h), options: [])
        fill(0.55, 0.50, 0.52) { path in
            path.addLines(between: [CGPoint(x: 0, y: h * 0.45), CGPoint(x: w * 0.22, y: h * 0.85), CGPoint(x: w * 0.38, y: h * 0.62),
                                    CGPoint(x: w * 0.58, y: h * 0.92), CGPoint(x: w * 0.80, y: h * 0.60), CGPoint(x: w, y: h * 0.78),
                                    CGPoint(x: w, y: h * 0.45)])
        }
        fill(0.20, 0.45, 0.25) { path in
            path.addRect(CGRect(x: 0, y: h * 0.30, width: w, height: h * 0.16))
        }
        fill(0.15, 0.55, 0.62) { path in
            path.addRect(CGRect(x: 0, y: 0, width: w, height: h * 0.30))
        }
        fill(0.45, 0.25, 0.15) { path in
            path.addRect(CGRect(x: w * 0.30, y: h * 0.33, width: w * 0.16, height: h * 0.10))
        }
        fill(0.60, 0.20, 0.15) { path in
            path.addLines(between: [CGPoint(x: w * 0.28, y: h * 0.43), CGPoint(x: w * 0.38, y: h * 0.52), CGPoint(x: w * 0.48, y: h * 0.43)])
        }
        // Light noise, so that the JPEG sizes look like a photo's.
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for _ in 0 ..< 60_000 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let x = CGFloat(seed >> 40 & 0xFFFF) / 65_535 * w
            let y = CGFloat(seed >> 20 & 0xFFFF) / 65_535 * h * 0.45
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: CGFloat(seed & 0xFF) / 255 * 0.25)
            context.fill(CGRect(x: x, y: y, width: 3, height: 3))
        }
        guard let image = context.makeImage() else { return Data() }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    /// A drawn tall screenshot of a trail guide (a map, a title, a chart and four steps) as a
    /// PNG of `width` × `height`.
    public static func screenshot(width: Int = 390, height: Int = 1170) -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return Data() }
        let w = CGFloat(width)
        let h = CGFloat(height)
        // CoreGraphics' origin is the bottom: `top(y)` turns a distance from the top into y.
        func top(_ y: CGFloat) -> CGFloat { h - y }
        context.setFillColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.setFillColor(red: 0.66, green: 0.85, blue: 0.90, alpha: 1)
        context.fill(CGRect(x: 0, y: top(h * 0.25), width: w, height: h * 0.25))
        context.setStrokeColor(red: 0.12, green: 0.30, blue: 0.24, alpha: 1)
        context.setLineWidth(w * 0.025)
        context.move(to: CGPoint(x: w * 0.62, y: top(h * 0.03)))
        context.addCurve(to: CGPoint(x: w * 0.55, y: top(h * 0.21)), control1: CGPoint(x: w * 0.9, y: top(h * 0.10)),
                         control2: CGPoint(x: w * 0.45, y: top(h * 0.14)))
        context.strokePath()
        context.setFillColor(red: 0.12, green: 0.20, blue: 0.18, alpha: 1)
        context.fill(CGRect(x: w * 0.07, y: top(h * 0.31), width: w * 0.55, height: h * 0.025))
        context.setFillColor(red: 0.80, green: 0.88, blue: 0.82, alpha: 1)
        context.fill(CGRect(x: w * 0.07, y: top(h * 0.45), width: w * 0.86, height: h * 0.10))
        context.setFillColor(red: 0.40, green: 0.62, blue: 0.48, alpha: 1)
        context.move(to: CGPoint(x: w * 0.10, y: top(h * 0.44)))
        for (index, rise) in [0.38, 0.41, 0.37, 0.40, 0.36, 0.42, 0.39].enumerated() {
            context.addLine(to: CGPoint(x: w * (0.15 + CGFloat(index) * 0.11), y: top(h * rise)))
        }
        context.addLine(to: CGPoint(x: w * 0.90, y: top(h * 0.44)))
        context.fillPath()
        for step in 0 ..< 4 {
            let y = h * (0.52 + CGFloat(step) * 0.09)
            context.setFillColor(red: 0.12, green: 0.20, blue: 0.18, alpha: 1)
            context.fillEllipse(in: CGRect(x: w * 0.07, y: top(y + w * 0.05), width: w * 0.05, height: w * 0.05))
            context.fill(CGRect(x: w * 0.16, y: top(y + w * 0.035), width: w * 0.5, height: w * 0.025))
            context.setFillColor(red: 0.55, green: 0.58, blue: 0.56, alpha: 1)
            context.fill(CGRect(x: w * 0.16, y: top(y + w * 0.07), width: w * 0.3, height: w * 0.018))
        }
        context.setFillColor(red: 0.12, green: 0.30, blue: 0.24, alpha: 1)
        context.addPath(CGPath(roundedRect: CGRect(x: w * 0.07, y: top(h * 0.94), width: w * 0.86, height: h * 0.04),
                               cornerWidth: h * 0.02, cornerHeight: h * 0.02, transform: nil))
        context.fillPath()
        guard let image = context.makeImage() else { return Data() }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    /// The received photo of a photo shape scenario (RM-084), or nil for other scenarios: a
    /// 1254 px square for `photo-square`, a 390 × 1170 screenshot for `photo-tall`. The
    /// panorama of `photo-panorama` is sent by us instead (see `panoramaDraft`).
    public static func shapeSample(for scenario: DemoScenario, from sender: Data, now: Date) -> InboundMessage? {
        var fields = LXMFAttachmentFields()
        let text: String
        let marker: UInt8
        switch scenario {
        case .photoSquare:
            fields.image = .init(format: "jpg", data: photo(width: 1254, height: 1254))
            text = "Remember that sunny afternoon?"
            marker = 0xC5
        case .photoTall:
            fields.image = .init(format: "png", data: screenshot())
            text = "The trail guide, in case you lose signal."
            marker = 0xC6
        default:
            return nil
        }
        return InboundMessage(
            messageHash: Data(repeating: marker, count: 32), source: sender,
            sentAt: now.addingTimeInterval(-60), receivedAt: now.addingTimeInterval(-55),
            title: "", content: text, signature: .valid, route: .direct, attachments: fields
        )
    }

    /// The 1600 × 400 panorama of `photo-panorama`, at Medium (which keeps its size).
    public static func panoramaDraft() -> AttachmentDraft {
        var draft = AttachmentDraft()
        try? draft.setPhoto(photo(width: 1600, height: 400), name: "Postcard.jpg")
        try? draft.setPhotoQuality(.medium)
        return draft
    }

    /// "Trail notes.txt": directions from the trailhead.
    public static func trailNotes() -> Data {
        let line = "Follow the north shore past the boathouse, then take the left fork up the ridge.\n"
        return Data(String(repeating: line, count: 30).utf8)
    }

    /// "North ridge.gpx": a short GPS track.
    public static func northRidge() -> Data {
        var text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"MagHop demo\"><trk><name>North ridge</name><trkseg>\n"
        for index in 0 ..< 420 {
            let lat = 46.5 + Double(index) * 0.0001
            let lon = 11.8 + Double(index) * 0.00007
            text += "<trkpt lat=\"\(String(format: "%.5f", lat))\" lon=\"\(String(format: "%.5f", lon))\"><ele>\(1800 + index)</ele></trkpt>\n"
        }
        text += "</trkseg></trk></gpx>\n"
        return Data(text.utf8)
    }

    /// "Meeting point.wav": four seconds of a pulsing tone, 16-bit mono at 16 kHz, for the
    /// inline audio file player.
    public static func meetingPoint() -> Data {
        let rate = 16_000, count = rate * 4
        var data = Data()
        /// Appends a little-endian integer.
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(count * 2))
        for index in 0 ..< count {
            let time = Double(index) / Double(rate)
            let envelope = 0.25 + 0.75 * abs(sin(.pi * time * 1.7))
            append(Int16(12_000 * envelope * sin(2 * .pi * 330 * time)))
        }
        return data
    }

    /// A draft of the attach boards: the photo at Small and the two files.
    public static func draft() -> AttachmentDraft {
        var draft = AttachmentDraft()
        try? draft.setPhoto(photo(), name: "Lake cabin.jpg")
        draft.encodeAllQualities()
        _ = draft.addFile(name: "Trail notes.txt", data: trailNotes())
        _ = draft.addFile(name: "North ridge.gpx", data: northRidge())
        return draft
    }

    /// Received messages with attachments from `sender`: a photo with a caption, a file, a
    /// Codec2 voice note this device cannot play, and an audio file that plays inline.
    public static func inbound(from sender: Data, now: Date) -> [InboundMessage] {
        var photoFields = LXMFAttachmentFields()
        photoFields.image = .init(format: "jpg", data: PhotoEncoderSample.small(photo(width: 1200, height: 900)))
        var fileFields = LXMFAttachmentFields()
        fileFields.files = [.init(name: "Trail notes.txt", data: trailNotes())]
        var audioFileFields = LXMFAttachmentFields()
        audioFileFields.files = [.init(name: "Meeting point.wav", data: meetingPoint())]
        var audioFields = LXMFAttachmentFields()
        audioFields.audio = .init(mode: LXMFAudioMode.codec2_1200, data: Data(repeating: 0x5A, count: 900))
        let items: [(UInt8, String, LXMFAttachmentFields, TimeInterval)] = [
            (0xC1, "The view from the cabin.", photoFields, 260),
            (0xC2, "", fileFields, 200),
            (0xC3, "Directions from the bridge.", audioFields, 150),
            (0xC4, "", audioFileFields, 100),
        ]
        return items.map { marker, text, fields, age in
            InboundMessage(
                messageHash: Data(repeating: marker, count: 32), source: sender,
                sentAt: now.addingTimeInterval(-age), receivedAt: now.addingTimeInterval(-age + 5),
                title: "", content: text, signature: .valid, route: .direct, attachments: fields
            )
        }
    }
}

/// Re-encodes a sample at Small, as a sender's app would.
private enum PhotoEncoderSample {
    static func small(_ data: Data) -> Data {
        (try? PhotoEncoder.encode(data, quality: .small).data) ?? data
    }
}
#endif

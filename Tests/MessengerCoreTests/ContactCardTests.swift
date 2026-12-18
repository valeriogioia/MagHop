// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing
#if canImport(CoreImage)
import CoreGraphics
import CoreImage
#endif

@Suite("Contact card")
struct ContactCardTests {
    /// The example destination of the design boards.
    static let destination = Data(hex: "beee2e9c5c91c097b3d2a9e283ecabeb")!

    @Test("A named card shows the name, initials and the plain address in two lines")
    func namedCard() {
        let card = ContactCardPresentation(name: "  Maya Chen ", destination: Self.destination)
        #expect(card.name == "Maya Chen")
        #expect(card.title == "Maya Chen")
        #expect(card.initials == "MC")
        #expect(card.address == "beee2e9c5c91c097b3d2a9e283ecabeb")
        #expect(card.qrPayload == card.address)
        #expect(card.addressLines == ["beee2e9c5c91c097", "b3d2a9e283ecabeb"])
        #expect(card.spokenAddress == "beee, 2e9c, 5c91, c097, b3d2, a9e2, 83ec, abeb")
        #expect(card.addressSuffix == "83ecabeb")
        #expect(card.imageHeading == "Maya Chen")
        #expect(card.shareTitle == "Maya Chen’s contact card")
        #expect(card.shareText == "Add me on MagHop\nMaya Chen\nbeee2e9c5c91c097b3d2a9e283ecabeb")
    }

    @Test("Without a public name the card says so and the text drops the name line")
    func unnamedCard() {
        for name in [nil, "", "   "] as [String?] {
            let card = ContactCardPresentation(name: name, destination: Self.destination)
            #expect(card.name == nil)
            #expect(card.title == "No public name")
            #expect(card.initials == "BE")
            #expect(card.imageHeading == "LXMF contact")
            #expect(card.shareTitle == "MagHop contact card")
            #expect(card.shareText == "Add me on MagHop\nbeee2e9c5c91c097b3d2a9e283ecabeb")
        }
    }

    @Test("Uppercase digits never reach the payload")
    func payloadIsLowercase() {
        let card = ContactCardPresentation(name: "A", destination: Data(repeating: 0xAB, count: 16))
        #expect(card.qrPayload == String(repeating: "ab", count: 16))
        #expect(card.qrPayload.count == 32)
    }

    @Test("Offline and first-announce notes combine into one sentence")
    func notices() {
        #expect(ContactCardNotice(isOnline: true, firstAnnounce: .announced) == nil)
        #expect(ContactCardNotice(isOnline: true, firstAnnounce: .unknown) == nil)
        #expect(ContactCardNotice(isOnline: false, firstAnnounce: .unknown) == .offline)
        #expect(ContactCardNotice(isOnline: false, firstAnnounce: .announced) == .offline)
        #expect(ContactCardNotice(isOnline: true, firstAnnounce: .pending) == .firstAnnouncePending)
        #expect(ContactCardNotice(isOnline: false, firstAnnounce: .pending) == .offlineAndFirstAnnouncePending)
        #expect(ContactCardNotice.offline.text == "You’re offline. You can still show or share your code.")
        #expect(ContactCardNotice.firstAnnouncePending.text
            == "Others can save your address now. They may need your first announce to reach you.")
        #expect(ContactCardNotice.offlineAndFirstAnnouncePending.text
            == "You’re offline. Others can save your address now and may need your first announce to reach you.")
        #expect(!ContactCardNotice.firstAnnouncePending.isAboutConnection)
        #expect(ContactCardNotice.offline.isAboutConnection)
    }

    @MainActor
    @Test("The model's card follows the display name and the connection")
    func modelCard() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Maya Chen"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: Self.destination, maximumContentLength: 100)
        let model = MessengerModel(engine: engine, store: store)
        #expect(model.contactCard == ContactCardPresentation(name: "Maya Chen", destination: Self.destination))
        // A new identity has not announced yet.
        #expect(model.firstAnnounce == .pending)
        #expect(model.contactCardNotice == .offlineAndFirstAnnouncePending)
        model.handle(.connection(.connected))
        #expect(model.contactCardNotice == .firstAnnouncePending)
        // The engine reports the first announce.
        let announcedAt = Date(timeIntervalSince1970: 1_800_000_000)
        model.handle(.pacing(EnginePacing(identity: Self.destination, announces: ["node.example:4242": announcedAt])))
        #expect(model.firstAnnounce == .announced)
        #expect(model.lastOwnAnnounceAt == announcedAt)
        #expect(model.contactCardNotice == nil)
        model.handle(.connection(.disconnected))
        #expect(model.contactCardNotice == .offline)
    }

    @MainActor
    @Test("The first announce is remembered across launches; data of earlier versions stays unknown")
    func firstAnnounceAcrossLaunches() throws {
        let directory = try TemporaryDirectory()
        let engine = MockMessengerEngine(ownDestination: Self.destination, maximumContentLength: 100)
        let announcedAt = Date(timeIntervalSince1970: 1_800_000_000)
        do {
            let store = try MessengerStore(directory: directory.url)
            let model = MessengerModel(engine: engine, store: store)
            #expect(model.firstAnnounce == .pending)
            // Another identity's state is ignored.
            model.handle(.pacing(EnginePacing(identity: Fixture.destination(0x01), announces: ["a:1": announcedAt])))
            #expect(model.firstAnnounce == .pending)
            model.handle(.pacing(EnginePacing(identity: Self.destination, announces: ["a:1": announcedAt])))
            #expect(model.firstAnnounce == .announced)
        }
        let reopened = MessengerModel(engine: engine, store: try MessengerStore(directory: directory.url))
        #expect(reopened.firstAnnounce == .announced)
        #expect(reopened.lastOwnAnnounceAt == announcedAt)

        // A data directory written by an earlier version: nothing says whether it announced.
        let older = try TemporaryDirectory()
        try Data("{}".utf8).write(to: older.url.appendingPathComponent("inbox.json"))
        let olderModel = MessengerModel(engine: engine, store: try MessengerStore(directory: older.url))
        #expect(olderModel.firstAnnounce == .unknown)
    }

    #if canImport(CoreImage)
    @Test("The QR code has three finder patterns, a four-module quiet zone and whole-pixel modules")
    func qrMatrix() throws {
        let card = ContactCardPresentation(name: "Maya Chen", destination: Self.destination)
        let matrix = try #require(QRCodeMatrix(encoding: card.qrPayload))
        #expect(matrix.size >= 21)
        #expect((matrix.size - 17) % 4 == 0)
        #expect(matrix.paddedSize == matrix.size + 8)

        let last = matrix.size - 7
        #expect(Self.hasFinder(matrix, row: 0, column: 0))
        #expect(Self.hasFinder(matrix, row: 0, column: last))
        #expect(Self.hasFinder(matrix, row: last, column: 0))
        #expect(!Self.hasFinder(matrix, row: last, column: last))

        let scale = 3
        let image = try #require(matrix.image(pixelsPerModule: scale))
        #expect(image.width == matrix.paddedSize * scale)
        #expect(image.height == image.width)
        let pixels = try #require(Self.grayPixels(image))
        let quiet = QRCodeMatrix.quietZone * scale
        for y in 0..<image.height {
            for x in 0..<image.width where x < quiet || y < quiet || x >= image.width - quiet || y >= image.height - quiet {
                #expect(pixels[y * image.width + x] == 255, "quiet zone pixel \(x),\(y)")
            }
        }
        // The top-left corner of the symbol is a dark module, scaled to whole pixels.
        #expect(pixels[quiet * image.width + quiet] < 128)
        #expect(pixels[(quiet + scale - 1) * image.width + quiet + scale - 1] < 128)
    }

    #if os(macOS)
    @Test("The QR code decodes to the plain address")
    func qrDecodes() throws {
        let card = ContactCardPresentation(name: nil, destination: Self.destination)
        let matrix = try #require(QRCodeMatrix(encoding: card.qrPayload))
        let image = try #require(matrix.image(pixelsPerModule: 8))
        let detector = try #require(CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: CIContext(options: [.useSoftwareRenderer: true]),
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ))
        let features = detector.features(in: CIImage(cgImage: image)).compactMap { $0 as? CIQRCodeFeature }
        #expect(features.map(\.messageString) == ["beee2e9c5c91c097b3d2a9e283ecabeb"])
        #expect((try? ContactAddress.parse(card.qrPayload).get()) == Self.destination)
    }
    #endif

    /// Whether a 7 × 7 finder pattern (dark ring, light ring, dark 3 × 3 core) starts at a
    /// position of the symbol.
    private static func hasFinder(_ matrix: QRCodeMatrix, row: Int, column: Int) -> Bool {
        for y in 0..<7 {
            for x in 0..<7 {
                let ring = max(abs(y - 3), abs(x - 3))
                let expected = ring != 2
                if matrix.isDark(row: row + y, column: column + x) != expected {
                    return false
                }
            }
        }
        return true
    }

    /// The 8-bit gray pixels of an image, row by row from the top.
    private static func grayPixels(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? pixels : nil
    }
    #endif
}

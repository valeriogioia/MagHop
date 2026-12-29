// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreImage
import Foundation
import ImageIO
import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The address on My contact card and in the shared picture: one line where it fits, and the
/// same 32 digits everywhere.
@Suite("Contact card address")
@MainActor
struct ContactCardAddressTests {
    /// The example address of the design boards.
    private let address = "beee2e9c5c91c097b3d2a9e283ecabeb"

    /// The example card of the design boards.
    private var card: ContactCardPresentation {
        ContactCardPresentation(name: "Maya Chen", destination: Data(hex: address)!)
    }

    /// The size `view` takes in `width`, or its natural size without one.
    private func size(_ view: some View, width: CGFloat? = nil) -> CGSize {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        var result = CGSize.zero
        renderer.render { size, _ in result = size }
        return result
    }

    /// The natural size of `text` as the card draws it.
    private func natural(_ text: String, size points: CGFloat) -> CGSize {
        size(Text(text).font(.system(size: points, weight: .semibold, design: .monospaced)).fixedSize())
    }

    @Test("One line where 32 digits fit, else 16 and 16, else breaks every four digits", arguments: [15, 23, 53] as [CGFloat])
    func layoutByWidth(points: CGFloat) {
        let view = ContactCardAddress(card: card, size: points)
        let one = natural(address, size: points)
        let half = natural(String(address.prefix(16)), size: points)
        let heights = (1...8).map { natural(Array(repeating: "b", count: $0).joined(separator: "\n"), size: points).height }

        #expect(size(view, width: one.width + 40).height == heights[0])
        #expect(size(view, width: one.width.rounded(.up)).height == heights[0])
        #expect(size(view, width: one.width - 1).height == heights[1])
        #expect(size(view, width: half.width.rounded(.up)).height == heights[1])
        // 12 and 4 digits of each half.
        #expect(size(view, width: half.width - 1).height == heights[3])
        // Four digits a line.
        #expect(size(view, width: (half.width / 4).rounded(.up) + 1).height == heights[7])
    }

    @Test("The address never shrinks to fit")
    func keepsItsSize() {
        let view = ContactCardAddress(card: card, size: 15)
        #expect(size(view).width == natural(address, size: 15).width)
        #expect(size(view, width: 200).width == natural(String(address.prefix(16)), size: 15).width)
    }

    @Test("A 390 pt iPhone has room for one line at the default size")
    func fitsOnIPhone() {
        // The screen insets, then the insets of the card.
        #expect(natural(address, size: 15).width <= 390 - 2 * MagHopStyle.screenInset - 2 * 20)
    }

    @Test("The QR code, the copied address and the shared text hold the unbroken address")
    func payloads() {
        #expect(card.address == address)
        #expect(card.qrPayload == address)
        #expect(card.shareText == "Add me on MagHop\nMaya Chen\n\(address)")
    }

    @Test("The shared picture has the size of the design and scans to the same address")
    func sharedPicture() throws {
        let data = try #require(ContactCardExport.pngData(for: card))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 888)
        // 1081 px in design/mockups/identity-card-share.png; with two lines it was 55 px more.
        #expect(abs(image.height - 1081) <= 4)
        let line = natural(address, size: 38).width
        #expect(line <= 888 - 2 * 58)

        let detector = try #require(CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: CIContext(options: [.useSoftwareRenderer: true]),
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ))
        let codes = detector.features(in: CIImage(cgImage: image)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(codes == [address])
        // For a look at the picture: CONTACT_CARD_PNG=<file> swift test --filter ContactCardAddressTests
        if let path = ProcessInfo.processInfo.environment["CONTACT_CARD_PNG"] {
            try data.write(to: URL(fileURLWithPath: path))
        }
    }
}

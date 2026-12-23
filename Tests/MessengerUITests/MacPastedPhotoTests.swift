// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import Foundation
import ImageIO
@testable import MessengerUI
import Testing
import UniformTypeIdentifiers

/// What the Mac message field takes from the pasteboard: the photo as it was copied, with its
/// metadata, which the photo encoding removes later when the user asked for it.
@MainActor
struct MacPastedPhotoTests {
    /// A generated picture in `type` that holds a place.
    private func photo(_ type: UTType) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        let place: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 45.5, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 9.25, kCGImagePropertyGPSLongitudeRef: "E",
        ]
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), [kCGImagePropertyGPSDictionary: place] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return output as Data
    }

    /// A pasteboard of its own, never the user's.
    private func pasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        return pasteboard
    }

    @Test("A copied photo is taken as it is, before a converted PNG or TIFF", arguments: [UTType.jpeg, .heic])
    func copiedPhoto(type: UTType) throws {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        let original = try photo(type)
        try pasteboard.setData(photo(.tiff), forType: .tiff)
        try pasteboard.setData(photo(.png), forType: .png)
        pasteboard.setData(original, forType: NSPasteboard.PasteboardType(type.identifier))
        #expect(ComposerNSTextView.imageData(in: pasteboard) == original)
    }

    @Test("A copied image file gives its own bytes, not the icon beside it")
    func copiedFile() throws {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        let original = try photo(.jpeg)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        try original.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        pasteboard.setString(file.absoluteString, forType: .fileURL)
        try pasteboard.setData(photo(.tiff), forType: .tiff)
        #expect(ComposerNSTextView.imageData(in: pasteboard) == original)
    }

    @Test("Bytes that are no image give nothing")
    func noImage() {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setData(Data("not an image".utf8), forType: .png)
        #expect(ComposerNSTextView.imageData(in: pasteboard) == nil)
    }
}
#endif

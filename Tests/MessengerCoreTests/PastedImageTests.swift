// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import MessengerCore
import Testing
import UniformTypeIdentifiers

/// Pasted images become draft photos through the photo library's flow.
struct PastedImageTests {
    /// A small solid image written in `type`, with `frames` frames.
    static func image(_ type: UTType, width: Int = 40, height: Int = 30, frames: Int = 1) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = context.makeImage()!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, frames, nil)!
        for _ in 0..<frames { CGImageDestinationAddImage(destination, cgImage, nil) }
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    /// The format ImageIO reads in `data`.
    static func type(of data: Data) -> UTType? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String? else { return nil }
        return UTType(identifier)
    }

    @Test func keepsPNGAndJPEGUnchanged() {
        let png = Self.image(.png)
        let jpeg = Self.image(.jpeg)
        #expect(PastedImage.photoSource(from: png) == png)
        #expect(PastedImage.photoSource(from: jpeg) == jpeg)
    }

    @Test func turnsAnimatedGIFIntoStillPNG() throws {
        let gif = Self.image(.gif, frames: 3)
        let still = try #require(PastedImage.photoSource(from: gif))
        #expect(Self.type(of: still) == .png)
        let source = try #require(CGImageSourceCreateWithData(still as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 1)
    }

    @Test func rejectsNonImageBytes() {
        #expect(PastedImage.photoSource(from: Data()) == nil)
        #expect(PastedImage.photoSource(from: Data("hello".utf8)) == nil)
    }

    @Test func prefersImageTypesOverText() {
        let types = ["public.utf8-plain-text", "public.url", "public.png", "com.compuserve.gif"]
        #expect(PastedImage.preferredType(among: types) == "public.png")
        #expect(PastedImage.preferredType(among: ["public.utf8-plain-text"]) == nil)
        #expect(PastedImage.preferredType(among: ["public.jpeg", "public.heic"]) == "public.heic")
    }

    @Test func routesIntoDraft() throws {
        var draft = AttachmentDraft()
        #expect(PastedImage.route(for: draft, isReadOnly: false) == .add)
        #expect(PastedImage.route(for: draft, isReadOnly: true) == .refused)
        let source = try #require(PastedImage.photoSource(from: Self.image(.gif, frames: 2)))
        try draft.setPhoto(source, name: nil)
        #expect(draft.photo?.selected?.format == "jpg")
        #expect(PastedImage.route(for: draft, isReadOnly: false) == .confirmReplacement)
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import MessengerCore
import RNSKit
import Testing
import UniformTypeIdentifiers

/// Generated photos that hold metadata, and what is read back from an encoded one.
private enum MetadataSamples {
    /// Text put in the metadata of the samples; none of it may be left in a cleaned photo.
    static let secrets = ["CameraMakerMark", "CameraModelMark", "LensMark", "CommentMark", "CaptionMark", "CityMark", "MakerNoteMark", "2026:05:01"]

    /// A picture with a different colour in each corner, so that a wrong rotation shows.
    static func picture(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        let colours: [(CGFloat, CGFloat, CGFloat)] = [(0.9, 0.1, 0.1), (0.1, 0.8, 0.2), (0.1, 0.2, 0.9), (0.9, 0.9, 0.2)]
        for (index, colour) in colours.enumerated() {
            context.setFillColor(red: colour.0, green: colour.1, blue: colour.2, alpha: 1)
            context.fill(CGRect(x: index % 2 * width / 2, y: index / 2 * height / 2, width: width / 2, height: height / 2))
        }
        return context.makeImage()!
    }

    /// The properties of a photo taken in a known place with a known camera.
    static func properties(orientation: Int) -> [CFString: Any] {
        [
            kCGImagePropertyOrientation: orientation,
            kCGImageDestinationEmbedThumbnail: true,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:05:01 10:00:00",
                kCGImagePropertyExifLensModel: "LensMark",
                kCGImagePropertyExifUserComment: "CommentMark",
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 45.5, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 9.25, kCGImagePropertyGPSLongitudeRef: "E",
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "CameraMakerMark", kCGImagePropertyTIFFModel: "CameraModelMark",
            ],
            kCGImagePropertyIPTCDictionary: [
                kCGImagePropertyIPTCCaptionAbstract: "CaptionMark", kCGImagePropertyIPTCCity: "CityMark",
            ],
            kCGImagePropertyMakerAppleDictionary: ["17": "MakerNoteMark"],
        ]
    }

    /// A photo of `width` by `height` stored pixels in `type`, with metadata unless `properties`
    /// is nil.
    static func photo(
        _ type: UTType, width: Int = 1200, height: Int = 800, properties: [CFString: Any]? = properties(orientation: 6)
    ) throws -> Data {
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, picture(width: width, height: height), properties as CFDictionary?)
        try #require(CGImageDestinationFinalize(destination))
        return output as Data
    }

    /// The image source of `data`.
    static func source(_ data: Data) throws -> CGImageSource {
        try #require(CGImageSourceCreateWithData(data as CFData, nil))
    }

    /// The properties ImageIO reads in `data`.
    static func read(_ data: Data) throws -> [CFString: Any] {
        try #require(CGImageSourceCopyPropertiesAtIndex(source(data), 0, nil) as? [CFString: Any])
    }

    /// One dictionary of the properties of `data`; empty when it has none.
    static func read(_ data: Data, _ dictionary: CFString) throws -> [CFString: Any] {
        try read(data)[dictionary] as? [CFString: Any] ?? [:]
    }

    /// The sides of the image as people see it, and its picture in 16 by 16 pixels, as ImageIO
    /// turns it. Not for a PNG with an orientation, which ImageIO may leave unturned.
    static func shown(_ data: Data) throws -> (width: Int, height: Int, pixels: [UInt8]) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
        ]
        let image = try #require(CGImageSourceCreateThumbnailAtIndex(source(data), 0, options as CFDictionary))
        return try (image.width, image.height, pixels(of: image, width: 16, height: 16))
    }

    /// The sRGB bytes of `image`, drawn at its size or at the given one.
    static func pixels(of image: CGImage, width: Int? = nil, height: Int? = nil) throws -> [UInt8] {
        let (width, height) = (width ?? image.width, height ?? image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }

    /// Whether two photos look the same: the same way up, with the same colours.
    static func looksTheSame(_ first: Data, _ second: Data) throws -> Bool {
        let (one, two) = try (shown(first), shown(second))
        // HEIC rounds a scaled side to an even number.
        guard abs(one.width - two.width) <= 1, abs(one.height - two.height) <= 1 else { return false }
        let difference = zip(one.pixels, two.pixels).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return difference / one.pixels.count < 12
    }

    /// Whether `data`, a JPEG or HEIC, embeds a thumbnail, which could show or tell more than
    /// the photo. ImageIO makes one up for a JPEG without one, so its bytes are searched.
    static func embedsThumbnail(_ data: Data) throws -> Bool {
        let source = try source(data)
        if CGImageSourceGetType(source) as String? == UTType.jpeg.identifier {
            return data.dropFirst(3).range(of: Data([0xFF, 0xD8, 0xFF])) != nil
        }
        return CGImageSourceGetType(source) as String? == UTType.heic.identifier && CGImageSourceCreateThumbnailAtIndex(source, 0, nil) != nil
    }

    /// The metadata text left in `data`, read from its bytes, so that nothing ImageIO does not
    /// report is missed.
    static func secretsLeft(in data: Data) -> [String] {
        secrets.filter { data.range(of: Data($0.utf8)) != nil }
    }

    /// Expects that `data` holds nothing personal.
    static func expectClean(_ data: Data, _ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(secretsLeft(in: data).isEmpty, comment, sourceLocation: sourceLocation)
        #expect(try read(data, kCGImagePropertyGPSDictionary).isEmpty, comment, sourceLocation: sourceLocation)
        #expect(try read(data, kCGImagePropertyIPTCDictionary).isEmpty, comment, sourceLocation: sourceLocation)
        let exif = try read(data, kCGImagePropertyExifDictionary)
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] == nil, comment, sourceLocation: sourceLocation)
        #expect(exif[kCGImagePropertyExifLensModel] == nil, comment, sourceLocation: sourceLocation)
        #expect(try read(data, kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFModel] == nil, comment, sourceLocation: sourceLocation)
        #expect(try read(data, kCGImagePropertyMakerAppleDictionary).isEmpty, comment, sourceLocation: sourceLocation)
        #expect(data.range(of: Data("x:xmpmeta".utf8)) == nil, comment, sourceLocation: sourceLocation)
        #expect(try !embedsThumbnail(data), comment, sourceLocation: sourceLocation)
    }
}

// One at a time: writing a HEIC blocks its thread until the encoder of the system gets threads of
// its own. With one on every thread of the Swift pool it never does, and all tests stop for ever.
@Suite("Photo metadata", .serialized)
struct PhotoMetadataTests {
    @Test("By default Small and Medium keep date, place and camera, upright and with their own size", arguments: [UTType.jpeg, .heic, .png])
    func keepsMetadata(type: UTType) throws {
        let source = try MetadataSamples.photo(type)
        for quality in [PhotoQuality.small, .medium] {
            let encoded = try PhotoEncoder.encode(source, quality: quality).data
            let exif = try MetadataSamples.read(encoded, kCGImagePropertyExifDictionary)
            #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:05:01 10:00:00")
            #expect(exif[kCGImagePropertyExifLensModel] as? String == "LensMark")
            let gps = try MetadataSamples.read(encoded, kCGImagePropertyGPSDictionary)
            #expect(abs((gps[kCGImagePropertyGPSLatitude] as? Double ?? 0) - 45.5) < 0.001)
            #expect(abs((gps[kCGImagePropertyGPSLongitude] as? Double ?? 0) - 9.25) < 0.001)
            let tiff = try MetadataSamples.read(encoded, kCGImagePropertyTIFFDictionary)
            #expect(tiff[kCGImagePropertyTIFFModel] as? String == "CameraModelMark")
            #expect(try MetadataSamples.read(encoded, kCGImagePropertyIPTCDictionary)[kCGImagePropertyIPTCCity] as? String == "CityMark")

            // The pixels are upright already: a stale orientation would turn them again.
            let all = try MetadataSamples.read(encoded)
            #expect((all[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
            #expect((tiff[kCGImagePropertyTIFFOrientation] as? Int ?? 1) == 1)
            #expect(exif[kCGImagePropertyExifPixelXDimension] as? Int == all[kCGImagePropertyPixelWidth] as? Int)
            #expect(exif[kCGImagePropertyExifPixelYDimension] as? Int == all[kCGImagePropertyPixelHeight] as? Int)
            #expect(tiff[kCGImagePropertyTIFFTileWidth] == nil)
            #expect(try MetadataSamples.looksTheSame(MetadataSamples.photo(.jpeg), encoded))
            #expect(try !MetadataSamples.embedsThumbnail(encoded))
        }
        let original = try PhotoEncoder.encode(source, quality: .original)
        #expect(original.data == source)
    }

    @Test("With the option no quality keeps metadata, and the photo stays the right way up", arguments: [UTType.jpeg, .heic, .png, .tiff])
    func removesMetadata(type: UTType) throws {
        for orientation in 1 ... 8 {
            let source = try MetadataSamples.photo(type, properties: MetadataSamples.properties(orientation: orientation))
            #expect(!MetadataSamples.secretsLeft(in: source).isEmpty)
            let reference = try MetadataSamples.photo(.jpeg, properties: MetadataSamples.properties(orientation: orientation))
            for quality in PhotoQuality.allCases {
                let encoded = try PhotoEncoder.encode(source, quality: quality, removingMetadata: true)
                try MetadataSamples.expectClean(encoded.data, "\(type) \(orientation) \(quality)")
                #expect(try MetadataSamples.looksTheSame(reference, encoded.data), "\(type) \(orientation) \(quality)")
            }
            // Original keeps its format, its pixels and its colour profile.
            let original = try PhotoEncoder.encode(source, quality: .original, removingMetadata: true)
            #expect(CGImageSourceGetType(try MetadataSamples.source(original.data)) as String? == type.identifier)
            let properties = try MetadataSamples.read(original.data)
            #expect(properties[kCGImagePropertyProfileName] as? String == "Display P3")
            let sides = [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight].map { properties[$0] as? Int ?? 0 }
            #expect(sides.sorted() == [800, 1200])
        }
    }

    @Test("A HEIC of the library becomes a JPEG with all its metadata, the right way up", arguments: 1 ... 8)
    func compatiblePhoto(orientation: Int) throws {
        let source = try MetadataSamples.photo(.heic, properties: MetadataSamples.properties(orientation: orientation))
        let converted = PhotoEncoder.compatiblePhoto(source)
        #expect(CGImageSourceGetType(try MetadataSamples.source(converted)) as String? == UTType.jpeg.identifier)
        #expect(try MetadataSamples.looksTheSame(source, converted))

        // The option off, at Original: every value of the source is still there, with its value.
        let kept = try PhotoEncoder.encode(converted, quality: .original).data
        #expect(kept == converted)
        let (before, after) = try (MetadataSamples.read(source), MetadataSamples.read(kept))
        #expect(after[kCGImagePropertyProfileName] as? String == "Display P3")
        for side in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyOrientation] {
            #expect(after[side] as? Int == before[side] as? Int, "\(side)")
        }
        for dictionary in [
            kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary,
            kCGImagePropertyMakerAppleDictionary,
        ] {
            let (old, new) = try (MetadataSamples.read(source, dictionary), MetadataSamples.read(kept, dictionary))
            #expect(!old.isEmpty, "\(dictionary)")
            for (key, value) in old where !Self.describesTheFile.contains(key as String) {
                #expect((new[key] as? NSObject) == (value as? NSObject), "\(dictionary) \(key)")
            }
        }

        // The option on: nothing is left at any quality, and the photo looks the same.
        for quality in PhotoQuality.allCases {
            let clean = try PhotoEncoder.encode(converted, quality: quality, removingMetadata: true).data
            try MetadataSamples.expectClean(clean, "\(orientation) \(quality)")
            #expect(try MetadataSamples.looksTheSame(source, clean), "\(orientation) \(quality)")
            #expect(try MetadataSamples.read(clean)[kCGImagePropertyProfileName] as? String == "Display P3", "\(orientation) \(quality)")
        }
    }

    /// Values about how a file stores the picture, not about the photo: they differ by format.
    private static let describesTheFile: Set<String> = [
        kCGImagePropertyTIFFTileWidth as String, kCGImagePropertyTIFFTileLength as String,
    ]

    @Test("Photos of other formats are not converted, and damaged bytes stay as they are", arguments: [UTType.jpeg, .png, .tiff])
    func compatiblePhotoKeepsOthers(type: UTType) throws {
        let source = try MetadataSamples.photo(type)
        #expect(PhotoEncoder.compatiblePhoto(source) == source)
        let damaged = try MetadataSamples.photo(.heic).prefix(300)
        #expect(PhotoEncoder.compatiblePhoto(Data(damaged)) == Data(damaged))
    }

    @Test("A cleaned JPEG keeps its compressed pixels and loses comments, unknown segments and appended images")
    func jpegIsLossless() throws {
        let source = try MetadataSamples.photo(.jpeg)
        /// A segment holding `text`.
        func segment(_ marker: UInt8, _ text: String) -> Data {
            Data([0xFF, marker, 0, UInt8(text.utf8.count + 2)]) + Data(text.utf8)
        }
        let start = source.prefix(2)
        let rest = source.dropFirst(2)
        let extra = segment(0xFE, "CommentMark") + segment(0xE4, "LensMark") + segment(0xED, "Photoshop 3.0\0CityMark")
        let crowded = start + extra + rest + Data("CaptionMark".utf8) + source
        let cleaned = try PhotoEncoder.encode(Data(crowded), quality: .original, removingMetadata: true)
        #expect(cleaned.format == "jpg")
        try MetadataSamples.expectClean(cleaned.data, "crowded JPEG")
        #expect(cleaned.data.count < source.count)
        let before = try #require(CGImageSourceCreateImageAtIndex(MetadataSamples.source(source), 0, nil))
        let after = try #require(CGImageSourceCreateImageAtIndex(MetadataSamples.source(cleaned.data), 0, nil))
        #expect(try MetadataSamples.pixels(of: before) == MetadataSamples.pixels(of: after))
        // Cleaning it again changes nothing.
        #expect(try PhotoEncoder.encode(cleaned.data, quality: .original, removingMetadata: true).data == cleaned.data)
    }

    @Test("Photos without metadata encode as before, in every quality and with either choice", arguments: [UTType.jpeg, .heic, .png, .bmp])
    func withoutMetadata(type: UTType) throws {
        let source = try MetadataSamples.photo(type, properties: nil)
        for quality in PhotoQuality.allCases {
            for removing in [false, true] {
                let encoded = try PhotoEncoder.encode(source, quality: quality, removingMetadata: removing)
                try MetadataSamples.expectClean(encoded.data, "\(type) \(quality) \(removing)")
                #expect(try MetadataSamples.looksTheSame(source, encoded.data))
            }
        }
    }

    @Test("An animated GIF keeps its frames")
    func animatedGIF() throws {
        let source = PastedImageTests.image(.gif, frames: 3)
        let cleaned = try PhotoEncoder.encode(source, quality: .original, removingMetadata: true)
        #expect(cleaned.format == "gif")
        #expect(CGImageSourceGetCount(try MetadataSamples.source(cleaned.data)) == 3)
    }

    @Test("A TIFF keeps all its pages, each with its size and orientation, and loses the metadata of each")
    func tiffPages() throws {
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.tiff.identifier as CFString, 3, nil))
        let pages = [(120, 80, 1), (80, 120, 6), (200, 100, 3)]
        for (width, height, orientation) in pages {
            let properties = MetadataSamples.properties(orientation: orientation)
            CGImageDestinationAddImage(destination, MetadataSamples.picture(width: width, height: height), properties as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(destination))

        let cleaned = try PhotoEncoder.encode(output as Data, quality: .original, removingMetadata: true)
        #expect(cleaned.format == "tiff")
        #expect(MetadataSamples.secretsLeft(in: cleaned.data).isEmpty)
        let source = try MetadataSamples.source(cleaned.data)
        try #require(CGImageSourceGetCount(source) == pages.count)
        for (index, page) in pages.enumerated() {
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == page.0)
            #expect(properties[kCGImagePropertyPixelHeight] as? Int == page.1)
            #expect(properties[kCGImagePropertyOrientation] as? Int ?? 1 == page.2)
            #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        }
    }

    @Test("Huge metadata is capped, and date and place still go through")
    func hugeMetadata() throws {
        let plain = try MetadataSamples.source(MetadataSamples.photo(.png))
        let original = try #require(CGImageSourceCopyMetadataAtIndex(plain, 0, nil))
        let metadata = try #require(CGImageMetadataCreateMutableCopy(original))
        let history = String(repeating: "History", count: 60_000)
        #expect(CGImageMetadataSetValueWithPath(metadata, nil, "xmp:Label" as CFString, history as CFString))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImageAndMetadata(destination, MetadataSamples.picture(width: 1200, height: 800), metadata, nil)
        try #require(CGImageDestinationFinalize(destination))
        let source = output as Data
        #expect(source.count > 400_000)

        let kept = try PhotoEncoder.encode(source, quality: .small).data
        let clean = try PhotoEncoder.encode(source, quality: .small, removingMetadata: true).data
        #expect(kept.count - clean.count < 64 * 1024)
        #expect(kept.range(of: Data("HistoryHistory".utf8)) == nil)
        #expect(try MetadataSamples.read(kept, kCGImagePropertyExifDictionary)[kCGImagePropertyExifDateTimeOriginal] != nil)
        #expect(try !MetadataSamples.read(kept, kCGImagePropertyGPSDictionary).isEmpty)
        let cleanOriginal = try PhotoEncoder.encode(source, quality: .original, removingMetadata: true).data
        #expect(cleanOriginal.range(of: Data("HistoryHistory".utf8)) == nil)
    }

    @Test("Damaged metadata never crashes, and never leaves a trace when it is removed")
    func damagedMetadata() throws {
        let source = try MetadataSamples.photo(.jpeg, width: 300, height: 200)
        // The EXIF directory overwritten: the photo itself is intact.
        let exif = try #require(source.range(of: Data("Exif\0\0".utf8)))
        var broken = source
        broken.replaceSubrange((exif.upperBound + 4) ..< (exif.upperBound + 40), with: Data(repeating: 0xFF, count: 36))
        for quality in PhotoQuality.allCases {
            _ = try PhotoEncoder.encode(broken, quality: quality)
            try MetadataSamples.expectClean(PhotoEncoder.encode(broken, quality: quality, removingMetadata: true).data, "broken EXIF")
        }
        var generator = SeededGenerator(seed: 11)
        let headerEnd = min(source.count, 6000)
        for round in 0 ..< 200 {
            var bytes = [UInt8](source)
            for _ in 0 ..< 4 {
                bytes[Int.random(in: 2 ..< headerEnd, using: &generator)] = UInt8.random(in: 0 ... 255, using: &generator)
            }
            let damaged = round.isMultiple(of: 4)
                ? Data(bytes.prefix(Int.random(in: 0 ..< bytes.count, using: &generator))) : Data(bytes)
            _ = try? PhotoEncoder.encode(damaged, quality: .small)
            for quality in [PhotoQuality.small, .original] {
                if let cleaned = try? PhotoEncoder.encode(damaged, quality: quality, removingMetadata: true) {
                    #expect(MetadataSamples.secretsLeft(in: cleaned.data).isEmpty)
                }
            }
        }
    }

    @Test("A pasted TIFF becomes an upright PNG that still knows its date")
    func pastedImage() throws {
        let tiff = try MetadataSamples.photo(.tiff)
        let png = try #require(PastedImage.photoSource(from: tiff))
        #expect(CGImageSourceGetType(try MetadataSamples.source(png)) as String? == UTType.png.identifier)
        #expect(try MetadataSamples.read(png, kCGImagePropertyExifDictionary)[kCGImagePropertyExifDateTimeOriginal] != nil)
        #expect(try MetadataSamples.looksTheSame(tiff, png))
    }

    @Test("A camera photo keeps the date and camera it reports, and its orientation")
    func cameraPhoto() throws {
        let reported: [String: Any] = [
            kCGImagePropertyOrientation as String: 1,
            kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifDateTimeOriginal as String: "2026:05:01 10:00:00"],
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFModel as String: "CameraModelMark"],
        ]
        let picture = MetadataSamples.picture(width: 400, height: 300)
        let photo = try #require(PhotoEncoder.cameraPhoto(picture, orientation: 6, properties: reported))
        #expect(try MetadataSamples.read(photo)[kCGImagePropertyOrientation] as? Int == 6)
        #expect(try MetadataSamples.read(photo, kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFModel] as? String == "CameraModelMark")
        #expect(try MetadataSamples.read(photo, kCGImagePropertyExifDictionary)[kCGImagePropertyExifDateTimeOriginal] != nil)
        try MetadataSamples.expectClean(PhotoEncoder.encode(photo, quality: .original, removingMetadata: true).data, "camera")
    }

    @Test("The samples hold maker notes, XMP and an embedded thumbnail, so that removing them is really tested")
    func samplesAreComplete() throws {
        let source = try MetadataSamples.photo(.jpeg)
        #expect(MetadataSamples.secretsLeft(in: source).contains("MakerNoteMark"))
        #expect(source.range(of: Data("x:xmpmeta".utf8)) != nil)
        #expect(try MetadataSamples.embedsThumbnail(source))
        #expect(try MetadataSamples.embedsThumbnail(MetadataSamples.photo(.heic)))
    }

    @Test("A profile photo never holds a place, a date or a camera, also in the copy kept for its crop", arguments: [UTType.jpeg, .heic, .png])
    func profilePhoto(type: UTType) throws {
        let prepared = try ProfilePhotoImaging.prepareSource(MetadataSamples.photo(type))
        #expect(try MetadataSamples.looksTheSame(MetadataSamples.photo(.jpeg), prepared.data))
        try MetadataSamples.expectClean(prepared.data, "\(type) source")
        try MetadataSamples.expectClean(ProfilePhotoImaging.renderDerivative(source: prepared.data, crop: .initial), "\(type) shared")
    }

    @Test("Remove metadata is off by default, also in settings saved before it existed, and is saved")
    func settingDefault() throws {
        #expect(!AppSettings().removesMediaMetadata)
        var settings = AppSettings()
        settings.removesMediaMetadata = true
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).removesMediaMetadata)
        var older = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        #expect(older.removeValue(forKey: "removesPhotoMetadata") != nil)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(!decoded.removesMediaMetadata)
    }
}

@MainActor
@Suite("Photo metadata in messages")
struct PhotoMetadataModelTests {
    private static let peer = Data(repeating: 5, count: 16)

    /// A model on a mock engine, with a temporary store.
    private func makeModel(_ directory: TemporaryDirectory) async throws -> (model: MessengerModel, engine: MockMessengerEngine) {
        let store = try MessengerStore(directory: directory.url)
        var settings = AppSettings()
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 1, count: 16), maximumContentLength: 16_000)
        let model = MessengerModel(engine: engine, store: store)
        await model.launch()
        return (model, engine)
    }

    /// The photos and files the engine was asked to send.
    private func sent(_ engine: MockMessengerEngine) -> [(photo: Data?, files: [Data])] {
        engine.calls.compactMap {
            if case .sendAttachments(_, _, _, let fields, _) = $0 { return (fields.image?.data, fields.files.map(\.data)) }
            return nil
        }
    }

    /// Waits until the engine was given `count` messages with attachments, for five seconds at most: a
    /// picture that does not follow the choice is written again after Send.
    private func waitUntilSent(_ count: Int, _ engine: MockMessengerEngine) async throws {
        for _ in 0 ..< 1000 where sent(engine).count < count {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(sent(engine).count == count)
    }

    @Test("The choice when the message is sent decides, also for a photo already in the draft", arguments: PhotoQuality.allCases)
    func choiceAtSendDecides(quality: PhotoQuality) async throws {
        let directory = try TemporaryDirectory()
        let (model, engine) = try await makeModel(directory)
        let source = try MetadataSamples.photo(.jpeg)
        var draft = AttachmentDraft()
        try draft.setPhoto(source, name: "Lake cabin.jpg")
        try draft.setPhotoQuality(quality)
        // The same photo sent as a file is never changed.
        draft.addFile(name: "Lake cabin.jpg", data: source)

        // Turned on after the photo was added, and sent with the draft as it was.
        model.setRemovesMediaMetadata(true)
        #expect(await model.send("On", attachments: draft, sendDirectly: true, to: Self.peer) == .sent)
        try await waitUntilSent(1, engine)
        let cleaned = try #require(sent(engine).last?.photo)
        try MetadataSamples.expectClean(cleaned, "\(quality)")
        #expect(sent(engine).last?.files == [source])

        // And turned off again, with a photo added while it was on.
        var other = AttachmentDraft()
        try other.setPhoto(source, name: nil, removingMetadata: true)
        try other.setPhotoQuality(quality)
        model.setRemovesMediaMetadata(false)
        #expect(await model.send("Off", attachments: other, sendDirectly: true, to: Self.peer) == .sent)
        try await waitUntilSent(2, engine)
        let kept = try #require(sent(engine).last?.photo)
        #expect(try !MetadataSamples.read(kept, kCGImagePropertyGPSDictionary).isEmpty)
        #expect(kept == draft.fields().image?.data)
    }

    @Test("A change of the choice updates the photo, the sizes and only the photo of an open draft")
    func openDraftFollows() async throws {
        let directory = try TemporaryDirectory()
        let (model, _) = try await makeModel(directory)
        var draft = AttachmentDraft()
        try draft.setPhoto(MetadataSamples.photo(.jpeg), name: nil)
        draft.addFile(name: "Notes.txt", data: Data("notes".utf8))
        model.setAttachmentDraft(draft, for: Self.peer)
        let before = try #require(draft.photoSize(at: .small))
        let total = model.limitDecision(caption: "", draft: draft).total

        model.setRemovesMediaMetadata(true)
        for _ in 0 ..< 200 where model.attachmentDraft(for: Self.peer).photo?.removesMetadata != true {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let updated = model.attachmentDraft(for: Self.peer)
        #expect(updated.photo?.removesMetadata == true)
        #expect(updated.photo?.quality == .small)
        #expect(updated.files == draft.files)
        // The sizes are those of the real bytes.
        let after = try #require(updated.photoSize(at: .small))
        #expect(after < before)
        #expect(total - model.limitDecision(caption: "", draft: updated).total == before - after)
        try MetadataSamples.expectClean(#require(updated.fields().image?.data), "draft")
    }

    @Test("Pictures beside the photo follow the choice when the message is sent, with their names and order")
    func picturesBesideThePhoto() async throws {
        let directory = try TemporaryDirectory()
        let (model, engine) = try await makeModel(directory)
        let types: [(UTType, String)] = [(.jpeg, "One.JPG"), (.heic, "Two.heic"), (.png, "Three.png"), (.tiff, "Four.tif"), (.bmp, "Five.bmp")]
        let pictures = try types.map { type, _ in try MetadataSamples.photo(type, properties: MetadataSamples.properties(orientation: 6)) }
        let notes = Data("notes".utf8)
        var draft = AttachmentDraft()
        try draft.setPhoto(pictures[0], name: nil)
        draft.addFile(name: "Notes.txt", data: notes)
        for ((_, name), data) in zip(types, pictures) { draft.addPicture(name: name, data: data) }

        #expect(await model.send("Off", attachments: draft, sendDirectly: true, to: Self.peer) == .sent)
        #expect(sent(engine).last?.files == [notes] + pictures)

        model.setRemovesMediaMetadata(true)
        #expect(await model.send("On", attachments: draft, sendDirectly: true, to: Self.peer) == .sent)
        try await waitUntilSent(2, engine)
        let files = try #require(sent(engine).last?.files)
        #expect(files.first == notes)
        let reference = try MetadataSamples.photo(.jpeg, properties: MetadataSamples.properties(orientation: 6))
        for (index, data) in files.dropFirst().enumerated() {
            try MetadataSamples.expectClean(data, "\(types[index].1)")
            // A BMP holds no orientation to follow.
            if types[index].0 != .bmp { #expect(try MetadataSamples.looksTheSame(reference, data), "\(types[index].1)") }
        }
        // Only a format that cannot be written again without metadata changes its name.
        let names = try #require(model.messages(with: Self.peer).last?.attachments?.filter { $0.kind == .file }.map(\.name))
        #expect(names == ["Notes.txt", "One.JPG", "Two.heic", "Three.png", "Four.tif", "Five.jpg"])
    }

    @Test("A photo that joins a draft as a file, because its chat was left, is still a photo for the choice", arguments: [false, true])
    func latePhoto(removed: Bool) async throws {
        let directory = try TemporaryDirectory()
        let (model, engine) = try await makeModel(directory)
        model.setRemovesMediaMetadata(removed)
        let (first, late) = try (MetadataSamples.photo(.jpeg), MetadataSamples.photo(.heic))
        await model.setDraftPhoto(first, name: nil, to: Self.peer)
        let photo = try #require(model.attachmentDraft(for: Self.peer).photo)
        #expect(model.addDraftPicture(late, name: nil, to: Self.peer))
        let draft = model.attachmentDraft(for: Self.peer)
        #expect(draft.photo == photo)
        #expect(draft.files.map(\.name) == ["Photo.heic"])
        #expect(draft.files.first?.isPicture == true)
        #expect(await model.send("Two", attachments: draft, sendDirectly: true, to: Self.peer) == .sent)
        try await waitUntilSent(1, engine)
        let file = try #require(sent(engine).last?.files.first)
        #expect((file == late) == !removed)
        if removed { try MetadataSamples.expectClean(file, "late photo") }
    }

    @Test("Pictures in an open draft follow a change of the choice, and come back as they were added")
    func openPicturesFollow() async throws {
        let directory = try TemporaryDirectory()
        let (model, _) = try await makeModel(directory)
        let picture = try MetadataSamples.photo(.heic)
        var draft = AttachmentDraft()
        draft.addPicture(name: "Lake.heic", data: picture)
        draft.addFile(name: "Notes.txt", data: Data("notes".utf8))
        model.setAttachmentDraft(draft, for: Self.peer)

        for removed in [true, false] {
            model.setRemovesMediaMetadata(removed)
            for _ in 0 ..< 200 where !model.attachmentDraft(for: Self.peer).followsPhotoMetadata(removed: removed) {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            let updated = model.attachmentDraft(for: Self.peer)
            #expect(updated.files.map(\.id) == draft.files.map(\.id))
            #expect(updated.files[1] == draft.files[1])
            #expect(try MetadataSamples.read(updated.files[0].data, kCGImagePropertyGPSDictionary).isEmpty == removed)
            #expect((updated.files[0].data == picture) == !removed)
        }
    }

    @Test("A result that arrives late keeps what was added to and removed from the draft meanwhile")
    func lateResult() async throws {
        var draft = AttachmentDraft()
        draft.addPicture(name: "One.jpg", data: try MetadataSamples.photo(.jpeg))
        draft.addPicture(name: "Two.jpg", data: try MetadataSamples.photo(.jpeg))
        let encoded = try await draft.settingPhotoMetadata(removed: true)
        var current = draft
        current.removeFile(id: draft.files[0].id)
        current.addFile(name: "Notes.txt", data: Data("notes".utf8))
        try current.setPhoto(MetadataSamples.photo(.png), name: nil)
        let photo = current.photo
        current.takePhotoMetadata(from: encoded, madeFrom: draft)
        #expect(current.files.map(\.name) == ["Two.jpg", "Notes.txt"])
        #expect(current.photo == photo)
        try MetadataSamples.expectClean(current.files[0].data, "taken")
    }

    @Test("A picture whose metadata cannot be removed is named in the draft, which cannot be sent until it is changed")
    func damagedPicture() async throws {
        let directory = try TemporaryDirectory()
        let (model, engine) = try await makeModel(directory)
        let damaged = Data("no image CityMark".utf8)
        var draft = AttachmentDraft()
        try draft.setPhoto(MetadataSamples.photo(.jpeg), name: "First.jpg")
        draft.addPicture(name: "Lake.jpg", data: damaged)
        model.setRemovesMediaMetadata(true)
        model.setAttachmentDraft(draft, for: Self.peer)
        for _ in 0 ..< 1000 where model.attachmentDraft(for: Self.peer).photoProblem == nil { try await Task.sleep(for: .milliseconds(5)) }
        let blocked = model.attachmentDraft(for: Self.peer)
        #expect(blocked.photoProblem?.text == "The details could not be removed from “Lake.jpg”. Remove it or choose another photo.")
        #expect(blocked.isBlocked && blocked.files == draft.files)
        #expect(await model.send("On", attachments: blocked, sendDirectly: true, to: Self.peer) == .refused)
        #expect(sent(engine).isEmpty && model.messages(with: Self.peer).isEmpty)

        model.setRemovesMediaMetadata(false)
        #expect(!model.attachmentDraft(for: Self.peer).isBlocked)
        #expect(await model.send("Off", attachments: draft, sendDirectly: true, to: Self.peer) == .sent)
        #expect(sent(engine).last?.files == [damaged])
    }

    @Test("The error names the picture, with a long name shortened in the middle, and keeps the old text without a name")
    func errorNames() async throws {
        let old = "Could not prepare the photo. Choose another quality or photo."
        let long = String(repeating: "a", count: 30) + String(repeating: "👍🏽", count: 11) + " end.jpeg"
        let shown = String(repeating: "a", count: 20) + "…" + String(repeating: "👍🏽", count: 10) + " end.jpeg"
        for (name, text) in [
            ("Lake.jpg", "The details could not be removed from “Lake.jpg”. Remove it or choose another photo."),
            (long, "The details could not be removed from “\(shown)”. Remove it or choose another photo."),
            (AttachmentDraft.unnamedFile, old),
        ] {
            var draft = AttachmentDraft()
            draft.addPicture(name: name, data: Data("no image".utf8))
            let failing = draft
            let error = await #expect(throws: AttachmentDraft.PhotoMetadataError.self) {
                try await failing.settingPhotoMetadata(removed: true)
            }
            #expect(error?.text == text)
        }

        // The photo itself, a TIFF with more pages than can be written again: named, or without a name.
        let output = NSMutableData()
        let pages = 1001
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.tiff.identifier as CFString, pages, nil))
        let page = MetadataSamples.picture(width: 4, height: 4)
        for _ in 0 ..< pages { CGImageDestinationAddImage(destination, page, nil) }
        try #require(CGImageDestinationFinalize(destination))
        for (name, text) in [("Scan.tiff", "The details could not be removed from “Scan.tiff”. Remove it or choose another photo."), (nil, old)] {
            var draft = AttachmentDraft()
            try draft.setPhoto(output as Data, name: name)
            try draft.setPhotoQuality(.original)
            let failing = draft
            let error = await #expect(throws: AttachmentDraft.PhotoMetadataError.self) {
                try await failing.settingPhotoMetadata(removed: true)
            }
            #expect(error?.text == text)
        }
    }

    @Test("Edit message knows its pictures again, and lets them follow the choice made since")
    func editedMessage() async throws {
        let directory = try TemporaryDirectory()
        let store = AttachmentFileStore(storeDirectory: directory.url)
        let picture = try MetadataSamples.photo(.jpeg)
        var draft = AttachmentDraft()
        draft.addFile(name: "Chosen.jpg", data: picture)
        draft.addPicture(name: "Dropped.jpg", data: picture)
        let id = UUID()
        let records = try JSONDecoder().decode([StoredAttachment].self, from: JSONEncoder().encode(store.store(draft.outgoing, messageID: id)))
        let restored = AttachmentDraft.restoring(records, fields: try #require(store.fields(for: records, messageID: id)))
        #expect(restored.files.map(\.isPicture) == [false, true])
        let cleaned = try await restored.settingPhotoMetadata(removed: true)
        #expect(cleaned.files[0].data == picture)
        try MetadataSamples.expectClean(cleaned.files[1].data, "edited")
    }

    @Test("Drawings are sent unchanged with the option on; a damaged photo is no drawing")
    func drawings() async throws {
        let directory = try TemporaryDirectory()
        let (model, engine) = try await makeModel(directory)
        model.setRemovesMediaMetadata(true)
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"/>"
        let drawings: [(String, Data)] = try [
            ("plain.svg", Data(svg.utf8)),
            ("Dropped file", Data("\u{FEFF}\n<?xml version=\"1.0\"?><!-- made --><s:svg xmlns:s=\"a\"/>".utf8)),
            ("wide.svg", #require(svg.data(using: .utf16))),
            ("damaged.svg", Data([0, 1, 2])),
            ("compressed.svgz", Data([0x1F, 0x8B, 8, 0])),
            ("print.ai", Data("%PDF-1.6".utf8)),
            ("print.eps", Data("%!PS-Adobe-3.0 EPSF-3.0".utf8)),
            ("preview.eps", Data([0xC5, 0xD0, 0xD3, 0xC6, 0, 0])),
        ]
        var draft = AttachmentDraft()
        for (name, data) in drawings { draft.addPicture(name: name, data: data) }
        #expect(await model.send("", attachments: draft, sendDirectly: true, to: Self.peer) == .sent)
        #expect(sent(engine).last?.files == drawings.map(\.1))

        let photo = try MetadataSamples.photo(.jpeg)
        #expect(!PastedImage.isDrawing(photo, fileExtension: "svg"))
        for damaged in [Data(), Data([0xFF, 0xD8, 0xFF, 0xE1]), Data("<html>".utf8), Data(photo.prefix(20))] {
            #expect(!PastedImage.isDrawing(damaged, fileExtension: "jpg"))
        }
    }
}

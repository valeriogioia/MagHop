// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import MessengerCore
import Testing
import UniformTypeIdentifiers

/// Test images for profile photos.
enum ProfileTestImages {
    /// A JPEG of `width` × `height` with a camera, a date and a GPS location in its metadata,
    /// stored with `orientation` (1 upright, 6 rotated 90° clockwise).
    static func jpegWithMetadata(width: Int = 1200, height: Int = 800, orientation: Int = 1) -> Data {
        let image = gradient(width: width, height: height)
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 46.5,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 11.35,
                kCGImagePropertyGPSLongitudeRef: "E",
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:01 10:00:00",
                kCGImagePropertyExifUserComment: "secret place",
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "Camera Maker",
                kCGImagePropertyTIFFModel: "Model 7",
            ],
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    /// A PNG of the given size.
    static func png(width: Int, height: Int) -> Data {
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, gradient(width: width, height: height), nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    /// A gradient image whose left half is red and right half blue, so crops can be told apart.
    static func gradient(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return context.makeImage()!
    }

    /// The image properties of encoded bytes.
    static func properties(_ data: Data) -> [CFString: Any] {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
    }

    /// The pixel size of encoded bytes.
    static func size(_ data: Data) -> CGSize {
        let properties = properties(data)
        return CGSize(
            width: (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0,
            height: (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        )
    }

    /// Whether encoded bytes still contain any of the source's metadata.
    static func carriesSourceMetadata(_ data: Data) -> Bool {
        let properties = properties(data)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let text = String(decoding: data, as: UTF8.self)
        return properties[kCGImagePropertyGPSDictionary] != nil || exif[kCGImagePropertyExifUserComment] != nil
            || exif[kCGImagePropertyExifDateTimeOriginal] != nil || tiff[kCGImagePropertyTIFFMake] != nil
            || text.contains("secret place") || text.contains("Camera Maker")
    }
}

@Suite("Profile photo imaging")
struct ProfilePhotoImagingTests {
    @Test("Preparing, rendering and receiving drop the source's metadata, location included")
    func metadataStripping() throws {
        let original = ProfileTestImages.jpegWithMetadata()
        #expect(ProfileTestImages.carriesSourceMetadata(original))
        let source = try ProfilePhotoImaging.prepareSource(original)
        #expect(!ProfileTestImages.carriesSourceMetadata(source.data))
        #expect(source.pixelSize == CGSize(width: 1200, height: 800))
        let derivative = try ProfilePhotoImaging.renderDerivative(source: source.data, crop: .initial)
        #expect(!ProfileTestImages.carriesSourceMetadata(derivative))
        #expect(ProfileTestImages.size(derivative) == CGSize(width: 256, height: 256))
        #expect(derivative.count <= ProfilePhotoImaging.maximumDerivativeBytes)
        #expect(derivative.count <= 32 * 1024)

        // A peer that sends its photo with metadata gets it dropped on arrival.
        let small = ProfileTestImages.jpegWithMetadata(width: 300, height: 300)
        #expect(ProfileTestImages.carriesSourceMetadata(small))
        let received = try #require(ProfilePhotoImaging.sanitizeReceived(small))
        #expect(!ProfileTestImages.carriesSourceMetadata(received))
        #expect(ProfileTestImages.size(received) == CGSize(width: 256, height: 256))
    }

    @Test("A rotated photo is made upright before cropping")
    func orientation() throws {
        let rotated = ProfileTestImages.jpegWithMetadata(width: 1200, height: 800, orientation: 6)
        let source = try ProfilePhotoImaging.prepareSource(rotated)
        #expect(source.pixelSize == CGSize(width: 800, height: 1200))
        #expect(ProfileTestImages.properties(source.data)[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
    }

    @Test("Received images out of bounds, of other types, or not images at all are refused without trapping")
    func receivedBounds() {
        #expect(ProfilePhotoImaging.sanitizeReceived(Data()) == nil)
        #expect(ProfilePhotoImaging.sanitizeReceived(Data(repeating: 0xFF, count: 100)) == nil)
        #expect(ProfilePhotoImaging.sanitizeReceived(Data("GIF89a not really".utf8)) == nil)
        // Too small, too large in pixels, too large in bytes.
        #expect(ProfilePhotoImaging.sanitizeReceived(ProfileTestImages.png(width: 8, height: 8)) == nil)
        #expect(ProfilePhotoImaging.sanitizeReceived(ProfileTestImages.png(width: 2000, height: 20)) == nil)
        let oversized = ProfileTestImages.png(width: 900, height: 900) + Data(count: 40_000)
        #expect(ProfilePhotoImaging.sanitizeReceived(oversized) == nil)
        // Truncations of a valid photo never trap.
        let valid = ProfileTestImages.jpegWithMetadata(width: 64, height: 64)
        for length in stride(from: 0, to: valid.count, by: 97) {
            _ = ProfilePhotoImaging.sanitizeReceived(Data(valid.prefix(length)))
        }
        #expect(ProfilePhotoImaging.sanitizeReceived(ProfileTestImages.png(width: 64, height: 40)) != nil)
    }

    @Test("Crop math keeps the square inside the image and the circle covered")
    func cropMath() {
        let landscape = CGSize(width: 1200, height: 800)
        #expect(Self.close(ProfilePhotoCrop.initial.rect(in: landscape), CGRect(x: 200, y: 0, width: 800, height: 800)))
        let portrait = CGSize(width: 600, height: 900)
        #expect(Self.close(ProfilePhotoCrop.initial.rect(in: portrait), CGRect(x: 0, y: 150, width: 600, height: 600)))

        // Zoom shrinks the square around the same center, within 1...2.5 (100-250 % on the board).
        let zoomed = ProfilePhotoCrop.initial.zoomed(to: 2, in: landscape)
        #expect(Self.close(zoomed.rect(in: landscape), CGRect(x: 400, y: 200, width: 400, height: 400)))
        #expect(ProfilePhotoCrop.initial.zoomed(to: 9, in: landscape).zoom == ProfilePhotoCrop.maximumZoom)
        #expect(ProfilePhotoCrop.initial.zoomed(to: 0.2, in: landscape).zoom == 1)
        #expect(ProfilePhotoCrop.initial.zoomed(to: .nan, in: landscape) == .initial)
        #expect(abs(zoomed.zoomFraction - 2.0 / 3.0) < 0.000001)

        // Dragging the photo right by 100 points on a 400-point circle moves the square left by
        // 100 source pixels at zoom 2 (one pixel per point), and never past the edge.
        let dragged = zoomed.panned(by: CGSize(width: 100, height: 0), diameter: 400, in: landscape)
        #expect(Self.close(dragged.rect(in: landscape), CGRect(x: 300, y: 200, width: 400, height: 400)))
        let far = zoomed.panned(by: CGSize(width: 5000, height: -5000), diameter: 400, in: landscape)
        #expect(Self.close(far.rect(in: landscape), CGRect(x: 0, y: 400, width: 400, height: 400)))
        // At zoom 1 a landscape square can move sideways only.
        let side = ProfilePhotoCrop.initial.panned(by: CGSize(width: -50, height: 80), diameter: 400, in: landscape)
        #expect(abs(side.rect(in: landscape).minY - 0) < 0.001)
        #expect(abs(side.rect(in: landscape).minX - 300) < 0.001)

        // Position controls move the photo a tenth of the square: left shows more of the right.
        let left = zoomed.moved(.left, in: landscape)
        #expect(abs(left.rect(in: landscape).minX - 440) < 0.001)
        let up = zoomed.moved(.up, in: landscape)
        #expect(abs(up.rect(in: landscape).minY - 240) < 0.001)
        #expect(abs(zoomed.moved(.right, in: landscape).rect(in: landscape).minX - 360) < 0.001)
        #expect(abs(zoomed.moved(.down, in: landscape).rect(in: landscape).minY - 160) < 0.001)

        // Out-of-range values are clamped; Reset is the initial crop.
        let wild = ProfilePhotoCrop(zoom: 3, centerX: -2, centerY: 7).clamped(to: landscape)
        let rect = wild.rect(in: landscape)
        #expect(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1200 && rect.maxY <= 800)
        #expect(ProfilePhotoCrop(zoom: 1, centerX: .infinity, centerY: 0.5).clamped(to: landscape) == .initial)
    }

    @Test("The derivative shows the cropped part of the photo")
    func cropRendering() throws {
        let source = try ProfilePhotoImaging.prepareSource(ProfileTestImages.png(width: 1200, height: 600))
        // The left square is red, the right square blue.
        let left = ProfilePhotoCrop(zoom: 1, centerX: 0, centerY: 0.5).clamped(to: source.pixelSize)
        let right = ProfilePhotoCrop(zoom: 1, centerX: 1, centerY: 0.5).clamped(to: source.pixelSize)
        let red = try Self.centerColor(ProfilePhotoImaging.renderDerivative(source: source.data, crop: left))
        let blue = try Self.centerColor(ProfilePhotoImaging.renderDerivative(source: source.data, crop: right))
        #expect(red.red > 0.6 && red.blue < 0.4)
        #expect(blue.blue > 0.6 && blue.red < 0.4)
    }

    /// Whether two rectangles are equal within a thousandth of a pixel.
    static func close(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) < 0.001 && abs(lhs.minY - rhs.minY) < 0.001
            && abs(lhs.width - rhs.width) < 0.001 && abs(lhs.height - rhs.height) < 0.001
    }

    /// The color at the center of an encoded image.
    static func centerColor(_ data: Data) throws -> (red: Double, blue: Double) {
        let image = try #require(CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        return (Double(pixel[0]) / 255, Double(pixel[2]) / 255)
    }
}

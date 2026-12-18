// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The square crop of the owner's photo inside the circular mask of Crop Photo: a zoom and the
/// center of the square, in the coordinates of the upright source image.
///
/// At zoom 1 the square's side is the source's shorter side; at `maximumZoom` (250 %) it is
/// 40 % of it. The center is a fraction of the source's width and height. Every operation keeps the
/// square inside the image, so the circle is always covered.
public struct ProfilePhotoCrop: Codable, Equatable, Sendable {
    /// Largest zoom: 250 %, as on the crop board.
    public static let maximumZoom = 2.5
    /// The crop of a new photo, and Reset: the largest centered square.
    public static let initial = ProfilePhotoCrop(zoom: 1, centerX: 0.5, centerY: 0.5)
    /// The fraction of the visible square that one press of a position control moves.
    public static let moveStep = 0.1
    /// The zoom change of one increment of the zoom control.
    public static let zoomStep = 0.25

    /// The zoom, from 1 to `maximumZoom`.
    public var zoom: Double
    /// The center of the square, as a fraction of the source width.
    public var centerX: Double
    /// The center of the square, as a fraction of the source height.
    public var centerY: Double

    /// A direction of the position controls: where the photo moves inside the circle.
    public enum Direction: String, CaseIterable, Sendable {
        case left, up, down, right
    }

    /// Creates a crop; call `clamped(to:)` before use.
    public init(zoom: Double, centerX: Double, centerY: Double) {
        self.zoom = zoom
        self.centerX = centerX
        self.centerY = centerY
    }

    /// The side of the square, in source pixels.
    public func side(in imageSize: CGSize) -> Double {
        let shorter = Double(min(imageSize.width, imageSize.height))
        return shorter / Self.clampZoom(zoom)
    }

    /// The square in source pixels, inside the image.
    public func rect(in imageSize: CGSize) -> CGRect {
        let crop = clamped(to: imageSize)
        let side = crop.side(in: imageSize)
        let x = crop.centerX * Double(imageSize.width) - side / 2
        let y = crop.centerY * Double(imageSize.height) - side / 2
        return CGRect(x: x, y: y, width: side, height: side)
    }

    /// The same crop with the zoom in range and the square inside the image. Non-finite values
    /// fall back to the initial crop.
    public func clamped(to imageSize: CGSize) -> ProfilePhotoCrop {
        guard imageSize.width > 0, imageSize.height > 0, zoom.isFinite, centerX.isFinite, centerY.isFinite else {
            return .initial
        }
        let zoom = Self.clampZoom(zoom)
        let side = Double(min(imageSize.width, imageSize.height)) / zoom
        let halfX = side / 2 / Double(imageSize.width)
        let halfY = side / 2 / Double(imageSize.height)
        return ProfilePhotoCrop(
            zoom: zoom,
            centerX: min(max(centerX, halfX), 1 - halfX),
            centerY: min(max(centerY, halfY), 1 - halfY)
        )
    }

    /// The crop after the photo was dragged by `translation` points on a circle of `diameter`
    /// points: the photo follows the finger, so the square moves the other way.
    public func panned(by translation: CGSize, diameter: Double, in imageSize: CGSize) -> ProfilePhotoCrop {
        guard diameter > 0, imageSize.width > 0, imageSize.height > 0 else { return clamped(to: imageSize) }
        let pixelsPerPoint = side(in: imageSize) / diameter
        var moved = self
        moved.centerX -= Double(translation.width) * pixelsPerPoint / Double(imageSize.width)
        moved.centerY -= Double(translation.height) * pixelsPerPoint / Double(imageSize.height)
        return moved.clamped(to: imageSize)
    }

    /// The crop after one press of a position control: the photo moves by `moveStep` of the
    /// visible square in that direction.
    public func moved(_ direction: Direction, in imageSize: CGSize) -> ProfilePhotoCrop {
        let step = Self.moveStep * side(in: imageSize)
        let points: CGSize
        switch direction {
        case .left: points = CGSize(width: -step, height: 0)
        case .right: points = CGSize(width: step, height: 0)
        case .up: points = CGSize(width: 0, height: -step)
        case .down: points = CGSize(width: 0, height: step)
        }
        // One point per pixel: the translation is already in source pixels.
        return panned(by: points, diameter: side(in: imageSize), in: imageSize)
    }

    /// The crop at another zoom, around the same center.
    public func zoomed(to zoom: Double, in imageSize: CGSize) -> ProfilePhotoCrop {
        var changed = self
        changed.zoom = zoom
        return changed.clamped(to: imageSize)
    }

    /// The zoom as a fraction from 0 (zoom 1) to 1 (`maximumZoom`), for the slider.
    public var zoomFraction: Double {
        (Self.clampZoom(zoom) - 1) / (Self.maximumZoom - 1)
    }

    /// The zoom in range.
    static func clampZoom(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return 1 }
        return min(max(zoom, 1), maximumZoom)
    }
}

/// A photo picked for the profile, made upright and smaller, without metadata. Kept private
/// on this device so that Adjust Crop can start again from it.
public struct ProfilePhotoSource: Equatable, Sendable {
    /// JPEG bytes of the upright image, at most `ProfilePhotoImaging.sourceMaximumPixelSize` on
    /// its longer side.
    public let data: Data
    /// Its size in pixels.
    public let pixelSize: CGSize
}

/// The image work of profile photos, with ImageIO and Core Graphics only: preparing a picked
/// photo, rendering the shared derivative, and checking received photos.
public enum ProfilePhotoImaging {
    /// Why a photo cannot be used.
    public enum ImagingError: Error, Equatable, Sendable {
        /// The bytes are not an image ImageIO can read within the size limits.
        case unreadable
        /// The image could not be written.
        case encodingFailed
    }

    /// The side of the shared derivative, in pixels.
    public static let derivativeSide = 256
    /// Largest shared derivative, in bytes (`LXMFProfilePhoto.maximumImageLength`).
    public static let maximumDerivativeBytes = 32 * 1024
    /// The longer side of the private source kept for Adjust Crop.
    public static let sourceMaximumPixelSize = 2048
    /// Largest picked image, in pixels (width times height), that is opened at all.
    public static let maximumSourcePixels = 100_000_000
    /// Largest received image, in pixels on each side, that is decoded.
    public static let maximumReceivedSide = 1024
    /// Smallest received image, in pixels on each side.
    public static let minimumReceivedSide = 16
    /// The image types accepted from peers.
    static let receivedTypes: Set<String> = [UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier]

    /// Makes a picked photo upright and at most `sourceMaximumPixelSize` on its longer side, and
    /// writes it again as JPEG without any metadata (no location, no camera details).
    public static func prepareSource(_ data: Data) throws(ImagingError) -> ProfilePhotoSource {
        guard let source = imageSource(data), let size = pixelSize(of: source),
              Int(size.width) * Int(size.height) <= maximumSourcePixels else { throw .unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(sourceMaximumPixelSize, Int(max(size.width, size.height))),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let redrawn = redraw(upright, in: CGRect(x: 0, y: 0, width: upright.width, height: upright.height),
                                   width: upright.width, height: upright.height) else { throw .unreadable }
        let encoded = try jpeg(redrawn, quality: 0.85)
        return ProfilePhotoSource(data: encoded, pixelSize: CGSize(width: redrawn.width, height: redrawn.height))
    }

    /// Renders the shared derivative: the crop of `source` (a prepared source) as a
    /// `derivativeSide` square JPEG of at most `maximumDerivativeBytes`, without metadata.
    public static func renderDerivative(source: Data, crop: ProfilePhotoCrop) throws(ImagingError) -> Data {
        guard let imageSource = imageSource(source), let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            throw .unreadable
        }
        let size = CGSize(width: image.width, height: image.height)
        let rect = crop.rect(in: size)
        guard let square = redraw(image, in: rect, width: derivativeSide, height: derivativeSide) else { throw .unreadable }
        for quality in [0.82, 0.7, 0.6, 0.5, 0.4, 0.3] {
            let data = try jpeg(square, quality: quality)
            if data.count <= maximumDerivativeBytes {
                return data
            }
        }
        throw .encodingFailed
    }

    /// Checks a photo received from a peer and returns a clean copy to keep, or nil.
    ///
    /// The bytes are untrusted: they must be at most `maximumDerivativeBytes`, a JPEG, HEIC or
    /// PNG of `minimumReceivedSide` to `maximumReceivedSide` pixels a side whose dimensions are
    /// read before anything is decoded. The image is then decoded at most at `derivativeSide`
    /// pixels, made square, and written again as JPEG, which drops whatever else the file held.
    public static func sanitizeReceived(_ data: Data) -> Data? {
        guard !data.isEmpty, data.count <= maximumDerivativeBytes, let source = imageSource(data),
              let type = CGImageSourceGetType(source) as String?, receivedTypes.contains(type),
              CGImageSourceGetCount(source) >= 1, let size = pixelSize(of: source),
              size.width >= CGFloat(minimumReceivedSide), size.height >= CGFloat(minimumReceivedSide),
              size.width <= CGFloat(maximumReceivedSide), size.height <= CGFloat(maximumReceivedSide) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: derivativeSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let side = min(image.width, image.height)
        guard side > 0 else { return nil }
        let rect = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        guard let square = redraw(image, in: rect, width: side, height: side) else { return nil }
        return try? jpeg(square, quality: 0.85)
    }

    /// A short digest of image bytes (the first 16 bytes of SHA-256), to tell photos apart.
    public static func digest(_ data: Data) -> Data {
        Data(SHA256.hash(data: data).prefix(16))
    }

    /// The pixel size of the first image of a source, read from its properties without decoding.
    static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard CGImageSourceGetCount(source) >= 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        // Orientations 5 to 8 swap the sides once the image is upright.
        return orientation >= 5 && orientation <= 8
            ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// An image source that does not cache decoded data.
    private static func imageSource(_ data: Data) -> CGImageSource? {
        guard !data.isEmpty else { return nil }
        return CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    /// Draws the `rect` part of `image` (top-left origin, in its pixels) into a new opaque sRGB
    /// bitmap of `width` × `height` pixels.
    private static func redraw(_ image: CGImage, in rect: CGRect, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, rect.width > 0, rect.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scaleX = Double(width) / Double(rect.width)
        let scaleY = Double(height) / Double(rect.height)
        // Core Graphics has its origin at the bottom left: flip the top-left rectangle.
        let drawn = CGRect(
            x: -Double(rect.minX) * scaleX,
            y: -(Double(image.height) - Double(rect.maxY)) * scaleY,
            width: Double(image.width) * scaleX,
            height: Double(image.height) * scaleY
        )
        context.draw(image, in: drawn)
        return context.makeImage()
    }

    /// JPEG bytes of an image, with no properties but the compression quality.
    private static func jpeg(_ image: CGImage, quality: Double) throws(ImagingError) -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw .encodingFailed
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw .encodingFailed }
        return output as Data
    }
}

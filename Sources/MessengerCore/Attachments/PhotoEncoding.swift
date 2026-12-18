// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photo encoded for sending.
public struct EncodedPhoto: Equatable, Sendable {
    /// The bytes that are sent in `FIELD_IMAGE`.
    public let data: Data
    /// Their format, as a lowercase file extension ("jpg", "heic", "png").
    public let format: String
}

/// Encodes photos at a `PhotoQuality` and checks received images, with ImageIO only.
public enum PhotoEncoder {
    /// Why a photo could not be encoded.
    public enum EncodeError: Error, Equatable, Sendable {
        /// The bytes are not an image ImageIO can read.
        case unreadable
        /// The image could not be written as JPEG.
        case encodingFailed
    }

    /// Encodes `source` at `quality`. Small and Medium are re-encoded as JPEG, scaled down to
    /// the quality's longest side and turned upright; they carry no metadata (no location).
    /// Original keeps the source bytes and their format unchanged.
    public static func encode(_ source: Data, quality: PhotoQuality) throws(EncodeError) -> EncodedPhoto {
        guard let image = CGImageSourceCreateWithData(source as CFData, nil), CGImageSourceGetCount(image) > 0 else {
            throw .unreadable
        }
        guard let maximum = quality.maximumPixelSize else {
            return EncodedPhoto(data: source, format: format(of: image) ?? "jpg")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary) else { throw .unreadable }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw .encodingFailed
        }
        CGImageDestinationAddImage(destination, scaled, [kCGImageDestinationLossyCompressionQuality: quality.compressionQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw .encodingFailed }
        return EncodedPhoto(data: output as Data, format: "jpg")
    }

    /// The format of an image source as a lowercase extension, or nil when unknown.
    static func format(of source: CGImageSource) -> String? {
        guard let identifier = CGImageSourceGetType(source) as String?, let type = UTType(identifier) else { return nil }
        let ext = type.preferredFilenameExtension?.lowercased()
        return ext == "jpeg" ? "jpg" : ext
    }

    /// Largest image accepted for preview, in pixels (width times height): larger images are
    /// treated as unreadable, so that a hostile image cannot exhaust memory when shown.
    public static let maximumPreviewPixels = 64_000_000

    /// Checks received image bytes before anything shows them: ImageIO must read an image of
    /// sane dimensions and decode a small thumbnail of it. Returns its pixel size, or nil.
    public static func validate(_ data: Data) -> CGSize? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0, width.multipliedReportingOverflow(by: height).partialValue <= maximumPreviewPixels,
              !width.multipliedReportingOverflow(by: height).overflow else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
        ]
        guard CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil else { return nil }
        return CGSize(width: width, height: height)
    }
}

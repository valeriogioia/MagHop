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
        /// The image could not be written, or its metadata could not be removed.
        case encodingFailed
    }

    /// A photo in a format every device shows: HEIC becomes a JPEG of the same size, with its
    /// metadata, orientation and colour profile, as the photo picker did itself before it also
    /// offered videos. Any other format, and a photo that cannot be converted, stays as it is.
    /// Remove photo metadata is applied later, when the photo is encoded for its quality.
    public static func compatiblePhoto(_ data: Data) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String?,
              UTType(type)?.conforms(to: .heif) == true || UTType(type)?.conforms(to: .heic) == true else { return data }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return data }
        CGImageDestinationAddImageFromSource(
            destination, source, CGImageSourceGetPrimaryImageIndex(source), [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
        )
        return CGImageDestinationFinalize(destination) ? output as Data : data
    }

    /// Encodes `source` at `quality`. Small and Medium are re-encoded as JPEG, scaled down to
    /// the quality's longest side and turned upright; they keep the date, place, camera and
    /// other metadata of the source (`PhotoMetadata.carried`). Original keeps the source bytes
    /// and their format unchanged.
    ///
    /// With `removingMetadata` no quality carries any of it: Original is a clean copy
    /// (`PhotoMetadata.cleaned`), and a photo that cannot be cleaned throws.
    public static func encode(
        _ source: Data, quality: PhotoQuality, removingMetadata: Bool = false
    ) throws(EncodeError) -> EncodedPhoto {
        guard let image = CGImageSourceCreateWithData(source as CFData, nil), CGImageSourceGetCount(image) > 0 else {
            throw .unreadable
        }
        guard let maximum = quality.maximumPixelSize else {
            if removingMetadata {
                guard let cleaned = PhotoMetadata.cleaned(source, source: image) else { throw .encodingFailed }
                return cleaned
            }
            return EncodedPhoto(data: source, format: format(of: image) ?? "jpg")
        }
        guard let scaled = UprightImage.make(from: image, maximumPixelSize: maximum) else { throw .unreadable }
        let compression: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality.compressionQuality]
        let metadata = removingMetadata ? nil : PhotoMetadata.carried(from: image, width: scaled.width, height: scaled.height)
        // Metadata that cannot be written must not cost the photo.
        guard let data = write(scaled, as: .jpeg, metadata: metadata, options: compression)
            ?? write(scaled, as: .jpeg, metadata: nil, options: compression) else { throw .encodingFailed }
        return EncodedPhoto(data: data, format: "jpg")
    }

    /// `image` written as `type` with `metadata`, if any; nil when ImageIO cannot write it.
    static func write(_ image: CGImage, as type: UTType, metadata: CGImageMetadata?, options: [CFString: Any] = [:]) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        if let metadata {
            CGImageDestinationAddImageAndMetadata(destination, image, metadata, options as CFDictionary)
        } else {
            CGImageDestinationAddImage(destination, image, options as CFDictionary)
        }
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// A photo just taken with the camera as JPEG, with the properties the camera reported for
    /// it (date, camera and exposure), which the image alone does not carry. `orientation` is the
    /// EXIF orientation of `image`. The maker's private notes are left out.
    public static func cameraPhoto(_ image: CGImage, orientation: Int, properties: [String: Any]) -> Data? {
        var written = properties
        written[kCGImagePropertyMakerAppleDictionary as String] = nil
        written[kCGImagePropertyOrientation as String] = orientation
        var tiff = written[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        tiff[kCGImagePropertyTIFFOrientation as String] = orientation
        written[kCGImagePropertyTIFFDictionary as String] = tiff
        var exif = written[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        exif[kCGImagePropertyExifPixelXDimension as String] = image.width
        exif[kCGImagePropertyExifPixelYDimension as String] = image.height
        written[kCGImagePropertyExifDictionary as String] = exif
        written[kCGImageDestinationLossyCompressionQuality as String] = 0.92
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, written as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// The format of an image source as a lowercase extension, or nil when unknown.
    static func format(of source: CGImageSource) -> String? {
        guard let identifier = CGImageSourceGetType(source) as String?, let type = UTType(identifier) else { return nil }
        return format(of: type)
    }

    /// The format of image bytes as a lowercase extension, or nil when unknown.
    static func format(of data: Data) -> String? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { format(of: $0) }
    }

    /// The format of an image type as a lowercase extension, or nil when unknown.
    static func format(of type: UTType) -> String? {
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

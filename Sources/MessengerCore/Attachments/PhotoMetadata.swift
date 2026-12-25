// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The metadata of a photo that is sent (date, place, camera, captions): what a re-encoded copy
/// takes from its source, and copies without any of it. Sources are untrusted.
enum PhotoMetadata {
    /// Most metadata carried into a re-encoded photo, in bytes of names and text. The smallest
    /// values go first, so date, place and camera stay and an editing history does not.
    static let maximumCarriedBytes = 32 * 1024
    /// Deepest nesting of a metadata value that is carried.
    private static let maximumDepth = 8
    /// Most frames of an animated GIF that are written again.
    private static let maximumFrames = 1000

    /// Values that describe the encoding of the source or files embedded in it, wrong for a copy.
    private static let staleTags: Set<String> = [
        "tiff:ImageWidth", "tiff:ImageLength", "tiff:TileWidth", "tiff:TileLength", "tiff:Compression", "tiff:BitsPerSample",
        "tiff:SamplesPerPixel", "tiff:PlanarConfiguration", "tiff:PhotometricInterpretation", "tiff:YCbCrSubSampling",
        "exif:CompressedBitsPerPixel", "xmp:Thumbnails",
    ]
    /// Prefixes of values that announce a gain map or appended images, which a copy lacks.
    private static let stalePrefixes: Set<String> = ["hdrgm", "HDRGainMap", "Container"]

    // MARK: Carrying metadata over

    /// The metadata of the first image of `source` for an upright copy of `width` by `height`
    /// pixels: EXIF, GPS, TIFF, IPTC and XMP, with orientation 1 and the new pixel size, without
    /// an embedded thumbnail and within `maximumCarriedBytes`. Nil when there is none to carry.
    static func carried(from source: CGImageSource, width: Int, height: Int) -> CGImageMetadata? {
        guard let original = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let metadata = CGImageMetadataCreateMutableCopy(original),
              let tags = CGImageMetadataCopyTags(original) as? [CGImageMetadataTag] else { return nil }
        var remaining = maximumCarriedBytes
        var carriesValues = false
        for (tag, size) in tags.map({ ($0, weight(of: $0)) }).sorted(by: { $0.1 < $1.1 }) {
            guard let prefix = CGImageMetadataTagCopyPrefix(tag) as String?,
                  let name = CGImageMetadataTagCopyName(tag) as String? else { return nil }
            let path = "\(prefix):\(name)"
            // ImageIO's own notes about the source, never written to a file.
            if prefix == "iio" { continue }
            if size > remaining || staleTags.contains(path) || stalePrefixes.contains(prefix) {
                guard CGImageMetadataRemoveTagWithPath(metadata, nil, path as CFString) else { return nil }
            } else {
                remaining -= size
                carriesValues = true
            }
        }
        guard carriesValues,
              CGImageMetadataSetValueMatchingImageProperty(
                  metadata, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, 1 as CFNumber
              ),
              CGImageMetadataSetValueMatchingImageProperty(
                  metadata, kCGImagePropertyExifDictionary, kCGImagePropertyExifPixelXDimension, width as CFNumber
              ),
              CGImageMetadataSetValueMatchingImageProperty(
                  metadata, kCGImagePropertyExifDictionary, kCGImagePropertyExifPixelYDimension, height as CFNumber
              ) else { return nil }
        return metadata
    }

    /// The approximate size of a metadata value in bytes, its name and nested values included;
    /// more than `maximumCarriedBytes` for one nested too deeply.
    private static func weight(of value: Any, depth: Int = 0) -> Int {
        guard depth < maximumDepth else { return maximumCarriedBytes + 1 }
        let object = value as AnyObject
        if CFGetTypeID(object) == CGImageMetadataTagGetTypeID() {
            let tag = object as! CGImageMetadataTag
            let name = (CGImageMetadataTagCopyName(tag) as String?)?.utf8.count ?? 0
            let content = CGImageMetadataTagCopyValue(tag).map { weight(of: $0, depth: depth + 1) } ?? 0
            let qualifiers = CGImageMetadataTagCopyQualifiers(tag).map { weight(of: $0, depth: depth + 1) } ?? 0
            return name + content + qualifiers
        }
        if let text = value as? String { return text.utf8.count }
        if let list = value as? [Any] { return list.reduce(0) { $0 + weight(of: $1, depth: depth + 1) } }
        if let structure = value as? [String: Any] { return structure.values.reduce(0) { $0 + weight(of: $1, depth: depth + 1) } }
        return 8
    }

    // MARK: Removing metadata

    /// `data`, a photo that `source` reads, without its metadata: only the pixels, the colour
    /// profile and the orientation needed to show it upright remain. Nil when it cannot be done;
    /// such a photo must not be sent.
    ///
    /// A JPEG keeps its compressed pixels as they are. ImageIO's own lossless copy is not used:
    /// it reports success and still leaves comments, IPTC and appended images in a JPEG, and most
    /// values in HEIC and PNG. Any other format is written again from its pixels: exactly the
    /// same for PNG, at high quality otherwise, and as JPEG or PNG when ImageIO cannot write it.
    static func cleaned(_ data: Data, source: CGImageSource) -> EncodedPhoto? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let (width, height, orientation) = geometry(of: properties) else { return nil }
        let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
        if type == .jpeg, let stripped = strippedJPEG(data, orientation: orientation),
           reads(stripped, width: width, height: height) {
            return EncodedPhoto(data: stripped, format: "jpg")
        }
        let hasAlpha = (properties[kCGImagePropertyHasAlpha] as? NSNumber)?.boolValue ?? false
        let kept = type.flatMap { [UTType.jpeg, .heic, .png, .gif, .tiff].contains($0) ? $0 : nil }
        // JPEG last, for a device that cannot write the format; never for the pages of a TIFF,
        // of which a JPEG would hold only the first.
        let hasPages = type == .tiff && CGImageSourceGetCount(source) > 1
        for target in [kept ?? (hasAlpha ? .png : .jpeg)] + (hasPages ? [] : [.jpeg]) {
            if let written = rewritten(source, as: target) {
                return EncodedPhoto(data: written, format: PhotoEncoder.format(of: target) ?? "jpg")
            }
        }
        return nil
    }

    /// The stored size and the EXIF orientation (1 when it is missing or no valid one) in the
    /// properties of an image; nil without a size.
    private static func geometry(of properties: [CFString: Any]) -> (width: Int, height: Int, orientation: Int)? {
        guard let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (width, height, (1 ... 8).contains(orientation) ? orientation : 1)
    }

    /// Whether ImageIO decodes `data` as an image of `width` by `height` stored pixels.
    private static func reads(_ data: Data, width: Int, height: Int) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue == width,
              (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue == height else { return false }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
    }

    /// The pixels of `source` written again as `type`, with the colour profile and the
    /// orientation alone; every frame of a GIF and every page of a TIFF, else the first image.
    /// Nil also for a TIFF with too many pages, which must not lose any unnoticed.
    private static func rewritten(_ source: CGImageSource, as type: UTType) -> Data? {
        let count = CGImageSourceGetCount(source)
        if type == .tiff, count > maximumFrames { return nil }
        let frames = type == .gif || type == .tiff ? min(count, maximumFrames) : 1
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, frames, nil) else { return nil }
        if type == .gif {
            let container = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
            let loops = (container?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? NSNumber
            if let loops {
                let gif = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loops]]
                CGImageDestinationSetProperties(destination, gif as CFDictionary)
            }
        }
        for index in 0 ..< frames {
            // The pages of a TIFF have their own size and orientation.
            guard let frame = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let (width, height, orientation) = geometry(of: frame) else { return nil }
            // Not every reader follows an orientation in a PNG, and a huge image is scaled down: both are turned upright.
            let area = width.multipliedReportingOverflow(by: height)
            let limit = PhotoEncoder.maximumPreviewPixels
            let isHuge = area.overflow || area.partialValue > limit
            let turnsUpright = isHuge || (type == .png && orientation != 1)
            let scale = isHuge ? (Double(limit) / (Double(width) * Double(height))).squareRoot() : 1
            let longestSide = max(1, Int(Double(max(width, height)) * scale))
            let image: CGImage?
            if turnsUpright {
                image = UprightImage.make(from: source, index: index, maximumPixelSize: longestSide)
            } else {
                image = CGImageSourceCreateImageAtIndex(source, index, nil)
            }
            guard let image else { return nil }
            var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
            if !turnsUpright, orientation != 1 {
                properties[kCGImagePropertyOrientation] = orientation
            }
            if type == .tiff {
                // LZW, without loss: a compressed scan would grow many times otherwise.
                properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5]
            }
            if type == .gif {
                let timing = (frame[kCGImagePropertyGIFDictionary] as? [CFString: Any])?.filter {
                    $0.key == kCGImagePropertyGIFDelayTime || $0.key == kCGImagePropertyGIFUnclampedDelayTime
                }
                properties[kCGImagePropertyGIFDictionary] = timing
            }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// A JPEG with only the segments needed to show it: its tables and compressed pixels
    /// unchanged, the JFIF density, the colour profile, the Adobe colour transform and, unless
    /// it is 1, a new EXIF segment holding `orientation` alone. EXIF, XMP, IPTC, comments,
    /// unknown segments and everything after the first image are left out. Nil when the
    /// segments are damaged.
    static func strippedJPEG(_ data: Data, orientation: Int) -> Data? {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Data? in
            guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
            var output = Data(capacity: bytes.count)
            output.append(contentsOf: [0xFF, 0xD8])
            if orientation != 1, let value = UInt8(exactly: orientation) {
                output.append(contentsOf: [0xFF, 0xE1, 0x00, 0x22])
                output.append(contentsOf: Array("Exif\0\0II*\0".utf8))
                // One directory entry: tag 0x0112 (orientation), one short.
                output.append(contentsOf: [8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, value, 0, 0, 0, 0, 0, 0, 0])
            }
            var position = 2
            while position + 1 < bytes.count {
                guard bytes[position] == 0xFF else { return nil }
                let marker = bytes[position + 1]
                if marker == 0xFF {
                    // A fill byte before a marker.
                    position += 1
                    continue
                }
                if marker == 0xD9 {
                    output.append(contentsOf: [0xFF, 0xD9])
                    return output
                }
                guard marker >= 0xC0, !(0xD0 ... 0xD8).contains(marker), position + 3 < bytes.count else { return nil }
                let length = Int(bytes[position + 2]) << 8 | Int(bytes[position + 3])
                let end = position + 2 + length
                guard length >= 2, end <= bytes.count else { return nil }
                let segment = bytes[position ..< end]
                let payload = bytes[(position + 4) ..< max(position + 4, end)]
                switch marker {
                case 0xC0 ... 0xCF, 0xDA ... 0xDF:
                    output.append(contentsOf: segment)
                case 0xE0 where payload.count >= 14 && payload.starts(with: "JFIF\0".utf8):
                    // Without its thumbnail.
                    output.append(contentsOf: [0xFF, 0xE0, 0x00, 0x10])
                    output.append(contentsOf: payload.prefix(12))
                    output.append(contentsOf: [0, 0])
                case 0xE2 where payload.starts(with: "ICC_PROFILE\0".utf8):
                    output.append(contentsOf: segment)
                case 0xEE where payload.count >= 12 && payload.starts(with: "Adobe".utf8):
                    output.append(contentsOf: [0xFF, 0xEE, 0x00, 0x0E])
                    output.append(contentsOf: payload.prefix(12))
                default:
                    break
                }
                position = end
                guard marker == 0xDA else { continue }
                // The compressed pixels, up to the next marker that is not a restart.
                while position + 1 < bytes.count {
                    if bytes[position] == 0xFF, bytes[position + 1] != 0x00, !(0xD0 ... 0xD7).contains(bytes[position + 1]) { break }
                    position += 1
                }
                output.append(contentsOf: bytes[end ..< position])
            }
            return nil
        }
    }
}

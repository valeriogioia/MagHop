// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO

/// The upright pixel size and EXIF orientation of an image, read from its header without
/// decoding it.
public struct PhotoGeometry: Codable, Equatable, Hashable, Sendable {
    /// Width in pixels after the orientation is applied.
    public var pixelWidth: Int
    /// Height in pixels after the orientation is applied.
    public var pixelHeight: Int
    /// The EXIF orientation of the source (1 to 8; 1 is upright).
    public var orientation: UInt8

    /// Creates a geometry; sizes are already upright.
    public init(pixelWidth: Int, pixelHeight: Int, orientation: UInt8 = 1) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.orientation = orientation
    }

    /// The geometry of image bytes, or nil when ImageIO cannot read sane dimensions. Orientations
    /// 5 to 8 (rotated by a quarter turn, mirrored or not) swap width and height.
    public static func read(_ data: Data) -> PhotoGeometry? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return read(source)
    }

    /// The geometry of the image file at `url`; reads only its header.
    public static func read(contentsOf url: URL) -> PhotoGeometry? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        return read(source)
    }

    /// The geometry of the first image of a source.
    static func read(_ source: CGImageSource) -> PhotoGeometry? {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        else { return nil }
        let raw = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let orientation = UInt8((1 ... 8).contains(raw) ? raw : 1)
        return oriented(width: width, height: height, orientation: orientation)
    }

    /// A geometry from stored pixel dimensions, with the bounds a received image must meet:
    /// positive sides whose product stays within `PhotoEncoder.maximumPreviewPixels`.
    public static func oriented(width: Int, height: Int, orientation: UInt8) -> PhotoGeometry? {
        let product = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !product.overflow, product.partialValue <= PhotoEncoder.maximumPreviewPixels else {
            return nil
        }
        let quarterTurn = orientation >= 5 && orientation <= 8
        return PhotoGeometry(
            pixelWidth: quarterTurn ? height : width,
            pixelHeight: quarterTurn ? width : height,
            orientation: orientation
        )
    }
}

/// The size of a photo in a conversation bubble (RM-084): the whole image, aspect-fit with one
/// scale factor, never cropped and never enlarged beyond one pixel per pixel.
public struct PhotoFit: Equatable, Sendable {
    /// The widest a photo can be, in points.
    public static let widthCap: CGFloat = 280
    /// The tallest a photo can be, in points, before the half-window limit.
    public static let heightCap: CGFloat = 336
    /// The inset of the photo inside the bubble, on each side.
    public static let inset: CGFloat = 4
    /// The conversation's horizontal gutter, on each side.
    public static let gutter: CGFloat = 16
    /// The spacer kept on the side opposite the bubble.
    public static let oppositeSpacer: CGFloat = 48
    /// The smallest tap target.
    public static let minimumTarget: CGFloat = 44

    /// The image, in points.
    public let imageSize: CGSize
    /// The button around it: the image, grown to at least 44 × 44 pt with the pixels centered.
    public let targetSize: CGSize

    /// The largest image width for a chat column `columnWidth` points wide, at most `widthCap`.
    public static func maximumWidth(columnWidth: CGFloat, widthCap: CGFloat = Self.widthCap) -> CGFloat {
        min(widthCap, columnWidth - 2 * gutter - oppositeSpacer - 2 * inset)
    }

    /// The largest image height for a window `windowHeight` points high (before keyboard and
    /// composer insets).
    public static func maximumHeight(windowHeight: CGFloat) -> CGFloat {
        min(heightCap, windowHeight / 2)
    }

    /// Fits upright `geometry` at `displayScale` pixels per point in a chat column `columnWidth`
    /// wide and a window `windowHeight` high, at most `widthCap` wide. Nil until every input is
    /// positive.
    public static func fit(
        _ geometry: PhotoGeometry, displayScale: CGFloat, columnWidth: CGFloat, windowHeight: CGFloat, widthCap: CGFloat = Self.widthCap
    ) -> PhotoFit? {
        let w = CGFloat(geometry.pixelWidth)
        let h = CGFloat(geometry.pixelHeight)
        let maxWidth = maximumWidth(columnWidth: columnWidth, widthCap: widthCap)
        let maxHeight = maximumHeight(windowHeight: windowHeight)
        guard w > 0, h > 0, displayScale > 0, maxWidth > 0, maxHeight > 0 else { return nil }
        let factor = min(1 / displayScale, maxWidth / w, maxHeight / h)
        let image = CGSize(width: w * factor, height: h * factor)
        let target = CGSize(width: max(image.width, minimumTarget), height: max(image.height, minimumTarget))
        return PhotoFit(imageSize: image, targetSize: target)
    }

    /// Fills `size` with upright `geometry`, cropped evenly on both sides: the small photo beside
    /// its caption on a seated iPhone Duo. The image size only says how many pixels to decode, so
    /// it stops at four times the longer side of `size` for a very long photo. Nil until every
    /// input is positive.
    public static func fill(_ geometry: PhotoGeometry, size: CGSize) -> PhotoFit? {
        let w = CGFloat(geometry.pixelWidth)
        let h = CGFloat(geometry.pixelHeight)
        guard w > 0, h > 0, size.width > 0, size.height > 0 else { return nil }
        let factor = min(max(size.width / w, size.height / h), 4 * max(size.width, size.height) / max(w, h))
        return PhotoFit(imageSize: CGSize(width: w * factor, height: h * factor), targetSize: size)
    }

    /// The pixel size to decode for display: the image's point size times the display scale,
    /// rounded up, never more than the source.
    public func targetPixels(displayScale: CGFloat, source geometry: PhotoGeometry) -> (width: Int, height: Int) {
        let width = min(geometry.pixelWidth, Int((imageSize.width * displayScale).rounded(.up)))
        let height = min(geometry.pixelHeight, Int((imageSize.height * displayScale).rounded(.up)))
        return (max(1, width), max(1, height))
    }
}

extension StoredAttachment {
    /// The upright geometry kept with the record, when it was measured at storage time.
    public var geometry: PhotoGeometry? {
        guard let pixelWidth, let pixelHeight else { return nil }
        // Already upright: check bounds only.
        guard let checked = PhotoGeometry.oriented(width: pixelWidth, height: pixelHeight, orientation: 1) else { return nil }
        return PhotoGeometry(pixelWidth: checked.pixelWidth, pixelHeight: checked.pixelHeight, orientation: orientation ?? 1)
    }

    /// Keeps the upright geometry of what was stored for the record, or none when it is unknown.
    mutating func setGeometry(_ geometry: PhotoGeometry?) {
        pixelWidth = geometry?.pixelWidth
        pixelHeight = geometry?.pixelHeight
        orientation = geometry?.orientation
    }
}

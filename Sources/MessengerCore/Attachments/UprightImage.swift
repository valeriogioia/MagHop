// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Upright copies of photos, scaled down, for sending and for showing.
///
/// ImageIO turns a copy upright itself (`kCGImageSourceCreateThumbnailWithTransform`), except a
/// PNG that holds an orientation and other metadata together: it reports that orientation, viewers
/// follow it, and the copy still comes back unturned. PNG is therefore turned here.
public enum UprightImage {
    /// The image at `index` of `source`, upright, with its longest side at most
    /// `maximumPixelSize`; nil when it cannot be decoded.
    public static func make(from source: CGImageSource, index: Int = 0, maximumPixelSize: Int) -> CGImage? {
        var orientation = 1
        if CGImageSourceGetType(source) as String? == UTType.png.identifier {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        }
        let turnsHere = (2 ... 8).contains(orientation)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: !turnsHere,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maximumPixelSize),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
        return turnsHere ? turned(image, orientation: orientation) : image
    }

    /// `image` drawn upright from its EXIF `orientation` (2 to 8), in its colour space and depth.
    private static func turned(_ image: CGImage, orientation: Int) -> CGImage? {
        let swapsSides = orientation >= 5
        let width = swapsSides ? image.height : image.width
        let height = swapsSides ? image.width : image.height
        let (right, top) = (CGFloat(width), CGFloat(height))
        // Core Graphics has its origin at the bottom left.
        let transform = switch orientation {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: right, ty: 0)
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: right, ty: top)
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: top)
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: right, ty: top)
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: top)
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: right, ty: 0)
        default: CGAffineTransform.identity
        }
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard let space = own ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: image.bitsPerComponent > 8 ? 16 : 8, bytesPerRow: 0,
                  space: space, bitmapInfo: (hasAlpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue
              ) else { return nil }
        context.interpolationQuality = .none
        context.concatenate(transform)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}

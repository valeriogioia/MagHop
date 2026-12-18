// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns an image pasted into the composer into the bytes of a draft photo, and decides where
/// the paste goes. The composer reads the pasteboard only on an explicit Paste (edit menu or
/// Command-V), picks one representation with `preferredType(among:)`, normalizes it here, and
/// hands it to the same photo flow as the photo library (`AttachmentDraft.setPhoto`), so the
/// Small, Medium and Original choices, the size limits and the send path are shared.
public enum PastedImage {
    /// Where a pasted image goes.
    public enum Route: Equatable, Sendable {
        /// Into the draft as its photo.
        case add
        /// The draft already has a photo: ask Replace photo? first.
        case confirmReplacement
        /// The conversation is read-only (blocked): nothing is pasted.
        case refused
    }

    /// Image types in order of preference: formats kept as they are first, then formats that
    /// become a still PNG, then any other image.
    public static let preferredTypes: [UTType] = [
        .heic, .heif, .jpeg, .png, .gif, .tiff, .webP, .bmp, .image,
    ]

    /// Formats whose bytes are kept unchanged as the photo source; any other image becomes a
    /// still PNG of its first frame (a GIF is pasted as a still).
    static let keptTypes: [UTType] = [.heic, .heif, .jpeg, .png]

    /// Longest side, in pixels, of a still made from a format that is not kept.
    public static let maximumStillPixelSize = 4096

    /// Where a paste into a conversation with `draft` goes.
    public static func route(for draft: AttachmentDraft, isReadOnly: Bool) -> Route {
        if isReadOnly { return .refused }
        return draft.photoReplacement == .none ? .add : .confirmReplacement
    }

    /// The pasteboard type to read among `types` (type identifiers of one pasteboard item),
    /// or nil when none is an image.
    public static func preferredType(among types: [String]) -> String? {
        let candidates = types.compactMap { identifier in UTType(identifier).map { (identifier, $0) } }
        for wanted in preferredTypes {
            if let match = candidates.first(where: { $0.1 == wanted }) { return match.0 }
        }
        return candidates.first(where: { $0.1.conforms(to: .image) })?.0
    }

    /// The bytes of a draft photo for pasted image bytes, or nil when they are not a readable
    /// image. HEIC, JPEG and PNG are kept unchanged; other formats (GIF, TIFF, WebP, BMP)
    /// become a PNG of their first frame, at most `maximumStillPixelSize` on the longest side.
    /// Large images are scaled later by the photo encoding, like a picked photo.
    public static func photoSource(from data: Data) -> Data? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else {
            return nil
        }
        if let identifier = CGImageSourceGetType(source) as String?, let type = UTType(identifier),
           keptTypes.contains(where: { type.conforms(to: $0) }) {
            return data
        }
        return still(of: source, longestSide: min(max(width, height), maximumStillPixelSize))
    }

    /// The first frame of `source` as an upright PNG, scaled to `longestSide` at most.
    private static func still(of source: CGImageSource, longestSide: Int) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, frame, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

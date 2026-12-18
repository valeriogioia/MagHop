// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
import ImageIO
import MessengerCore
import RNSKit
import SwiftUI

/// Decoded thumbnails of profile photos, shared by every avatar. Decoding uses ImageIO with a
/// pixel limit, once per photo revision and size. Entries of photos that were withdrawn are
/// discarded with `retain(only:)`.
@MainActor
final class ProfilePhotoThumbnails {
    /// The shared cache.
    static let shared = ProfilePhotoThumbnails()

    /// Decoded images by key (owner, revision, pixel size).
    private var images: [String: CGImage] = [:]

    /// The key of a photo: its owner and revision. Every size of the photo shares it.
    static func key(owner: String, revision: UInt64) -> String {
        "\(owner)-\(revision)"
    }

    /// The image of a photo at `pixels` on its longer side, decoded on first use; nil when the
    /// bytes cannot be decoded.
    func image(_ data: Data, key: String, pixels: Int) -> CGImage? {
        let sized = "\(key)@\(pixels)"
        if let image = images[sized] {
            return image
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, min(pixels, 1024)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        images[sized] = image
        return image
    }

    /// Discards every peer thumbnail whose photo key is not in `keys` (withdrawn or replaced
    /// photos); the owner's own thumbnails stay.
    func retain(only keys: Set<String>) {
        images = images.filter { entry in
            guard let at = entry.key.lastIndex(of: "@") else { return false }
            let key = String(entry.key[..<at])
            return key.hasPrefix("own-") || keys.contains(key)
        }
    }
}

/// The app model whose profile photos the avatars show; nil shows initials everywhere.
private struct ProfilePhotoModelKey: EnvironmentKey {
    static let defaultValue: MessengerModel? = nil
}

extension EnvironmentValues {
    /// The app model whose profile photos the avatars show (set once at the root).
    var profilePhotoModel: MessengerModel? {
        get { self[ProfilePhotoModelKey.self] }
        set { self[ProfilePhotoModelKey.self] = newValue }
    }
}

/// A circular photo over an avatar's initials: the initials stay underneath, so the geometry
/// never changes. A newly decoded image fades in over 140 ms, or appears at once with Reduce
/// Motion; a withdrawn one disappears at once. Decorative: the screens name the contact.
struct AvatarPhotoOverlay: View {
    /// The photo bytes, or nil for the initials alone.
    let data: Data?
    /// The cache key of the photo (owner and revision).
    let key: String
    /// The avatar diameter in points.
    let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    /// The photo, clipped to the circle.
    var body: some View {
        let image = data.flatMap {
            ProfilePhotoThumbnails.shared.image($0, key: key, pixels: Int((size * max(displayScale, 1)).rounded(.up)))
        }
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .transition(.opacity)
                    .id(key)
            }
        }
        .frame(width: size, height: size)
        .animation(reduceMotion || image == nil ? nil : .easeOut(duration: 0.14), value: image == nil ? "" : key)
        .accessibilityHidden(true)
    }
}

/// The owner's avatar: the local photo when there is one (whatever its audience), else the
/// initials of the card. Decorative.
struct OwnProfileAvatar: View {
    /// The app model.
    let model: MessengerModel
    /// The diameter.
    var size: CGFloat = 44
    /// Whether the avatar sits on the personal card (lime initials in Pop).
    var onCard = false

    /// The initials with the photo over them.
    var body: some View {
        OwnCardAvatar(initials: model.contactCard.initials, size: size, onCard: onCard)
            .overlay {
                AvatarPhotoOverlay(
                    data: model.ownProfilePhoto,
                    key: "own-\(model.ownProfilePhoto.map { ProfilePhotoImaging.digest($0).hex } ?? "none")",
                    size: size
                )
            }
            .accessibilityHidden(true)
    }
}

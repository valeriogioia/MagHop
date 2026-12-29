// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import ImageIO
import MessengerCore
import SwiftUI

// Whole photos in conversations (RM-084, `mvp-photo-fit-*` and `mvp-photo-transfer-*` boards):
// the window bounds that size them, the off-main downsampling and its cache, and the photo
// button of a bubble.

/// The chat column width and window height that photo sizes depend on, in points. The height is
/// measured on the whole window, before keyboard and composer insets, so the keyboard never resizes
/// a photo. The width leaves out what lies beside the chat, such as the buttons of the closed iPhone
/// Duo or the camera of an iPhone on its side.
struct PhotoFitBounds: Equatable {
    /// The width of the chat column.
    var columnWidth: CGFloat
    /// The height of the window.
    var windowHeight: CGFloat
}

extension EnvironmentValues {
    /// The bounds photos are fitted in; a 390 × 844 pt phone until the window is measured (for
    /// example in a context menu preview).
    @Entry var photoFitBounds = PhotoFitBounds(columnWidth: 390, windowHeight: 844)
}

/// Measures the window around a view and passes it to the photos inside as `photoFitBounds`.
struct PhotoFitBoundsReader: ViewModifier {
    @State private var bounds: PhotoFitBounds?

    func body(content: Content) -> some View {
        content
            .environment(\.photoFitBounds, bounds ?? PhotoFitBounds(columnWidth: 390, windowHeight: 844))
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { update(proxy.size) }
                        .onChange(of: proxy.size) { _, size in update(size) }
                }
                // Not at the sides: the messages stay clear of what is there, and so must photos.
                .ignoresSafeArea(edges: .vertical)
                .accessibilityHidden(true)
            }
    }

    /// Keeps positive sizes only, so that sizing waits for a real window.
    private func update(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let measured = PhotoFitBounds(columnWidth: size.width, windowHeight: size.height)
        if measured != bounds { bounds = measured }
    }
}

/// A decoded image that can cross from the decoding task to the main actor. The image is
/// immutable once created.
struct DecodedPhoto: @unchecked Sendable {
    /// The pixels, already upright.
    let image: CGImage
}

/// Decodes photos with ImageIO, off the main thread.
enum PhotoDecoder {
    /// Reads the file at `url` and returns it upright, downsampled so that its longest side is
    /// at most `maxPixelSize`. The bytes were checked when the message was stored.
    static func decode(_ url: URL, maxPixelSize: Int) async -> DecodedPhoto? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(source) > 0,
                  let image = UprightImage.make(from: source, maximumPixelSize: maxPixelSize)
            else { return nil }
            return DecodedPhoto(image: image)
        }.value
    }
}

/// Display copies of photos, by attachment, source orientation and target pixels, and the
/// geometry of older records that were stored without it. Derived copies are purged when the
/// attachment is removed.
@MainActor
enum PhotoThumbnailCache {
    /// What a display copy is cached by.
    struct Key: Hashable {
        /// The attachment.
        let attachment: UUID
        /// The EXIF orientation of the source.
        let orientation: UInt8
        /// The decoded width in pixels.
        let width: Int
        /// The decoded height in pixels.
        let height: Int
    }

    private static var images: [Key: CGImage] = [:]
    private static var order: [Key] = []
    private static var geometries: [UUID: PhotoGeometry] = [:]
    /// The most display copies kept at once.
    private static let limit = 96

    /// The cached display copy for `key`.
    static func image(_ key: Key) -> CGImage? {
        images[key]
    }

    /// Keeps a display copy, dropping the oldest beyond the limit.
    static func store(_ image: CGImage, for key: Key) {
        if images.updateValue(image, forKey: key) == nil {
            order.append(key)
        }
        while order.count > limit {
            images[order.removeFirst()] = nil
        }
    }

    /// The upright geometry of a photo: the one stored with the record, or read once from the
    /// file's header (older records). Nil when it cannot be read.
    static func geometry(_ attachment: StoredAttachment, url: () -> URL?) -> PhotoGeometry? {
        if let stored = attachment.geometry { return stored }
        if let cached = geometries[attachment.id] { return cached }
        guard let url = url(), let geometry = PhotoGeometry.read(contentsOf: url) else { return nil }
        geometries[attachment.id] = geometry
        return geometry
    }

    /// Removes every derived copy of these attachments.
    static func purge(_ attachments: some Sequence<UUID>) {
        let removed = Set(attachments)
        guard !removed.isEmpty else { return }
        for id in removed { geometries[id] = nil }
        QuoteThumbnailCache.purge(removed)
        images = images.filter { !removed.contains($0.key.attachment) }
        order.removeAll { removed.contains($0.attachment) }
    }
}

/// Small square-ish previews of photos for reply quotes (40 pt), decoded once per attachment
/// at 120 px from checked bytes. Purged with the other derived copies.
@MainActor
enum QuoteThumbnailCache {
    private static var images: [UUID: Image] = [:]

    /// The preview of a photo attachment, or nil when its bytes are not ready or unreadable.
    static func image(_ attachment: StoredAttachment, data: () -> Data?) -> Image? {
        if let cached = images[attachment.id] { return cached }
        guard attachment.usability == .ready, let bytes = data(),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let cgImage = UprightImage.make(from: source, maximumPixelSize: 120) else { return nil }
        if images.count > 64 { images.removeAll() }
        let image = Image(decorative: cgImage, scale: 1)
        images[attachment.id] = image
        return image
    }

    /// Removes the previews of these attachments.
    static func purge(_ attachments: some Sequence<UUID>) {
        for id in attachments { images[id] = nil }
    }
}

/// The photo of a bubble (RM-084): the whole image at its fitted size, inside a button of at
/// least 44 × 44 pt with a 4 pt inset.
struct ChatPhoto: View {
    let attachment: StoredAttachment
    /// The upright geometry of the image.
    let geometry: PhotoGeometry
    /// Whether the bubble is ours.
    let outgoing: Bool
    /// The private file, read off the main thread.
    let url: URL?
    /// Opens the viewer.
    let open: () -> Void
    @Environment(\.attachmentBubbleKind) private var kind
    @Environment(\.isPhotoBesideCaption) private var isBesideCaption

    var body: some View {
        Button(action: open) {
            ChatPhotoFrame(attachment: attachment, geometry: geometry, outgoing: outgoing, url: url)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The parts of a bundle share its inset; beside a caption the bubble sets it.
        .padding(kind == .bundle || isBesideCaption ? 0 : PhotoFit.inset)
        .layoutValue(key: BubbleColumnCentered.self, value: true)
        .accessibilityLabel(attachment.size > 0 ? "Photo, \(AttachmentSizeText.item(attachment.size))" : "Photo")
        .accessibilityHint("Opens the photo")
    }
}

/// The picture of a photo or a video at its fitted size. A quiet frame of the same size stands in
/// until the display copy is decoded, off the main thread, so the row never changes height.
struct ChatPhotoFrame: View {
    let attachment: StoredAttachment
    /// The upright geometry of the image.
    let geometry: PhotoGeometry
    /// Whether the bubble is ours.
    let outgoing: Bool
    /// The private file, read off the main thread.
    let url: URL?
    @Environment(\.photoFitBounds) private var bounds
    @Environment(\.displayScale) private var displayScale
    @Environment(\.conversationColors) private var colors
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.attachmentBubbleKind) private var kind
    @Environment(\.isPhotoBesideCaption) private var isBesideCaption
    @State private var decoded: CGImage?

    var body: some View {
        if let fit {
            let key = cacheKey(fit)
            let image = decoded ?? PhotoThumbnailCache.image(key)
            ZStack {
                if let image, isBesideCaption {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .scaledToFill()
                        .frame(width: fit.targetSize.width, height: fit.targetSize.height)
                } else if let image {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .scaledToFit()
                        .frame(width: fit.imageSize.width, height: fit.imageSize.height)
                } else {
                    Rectangle()
                        .fill(placeholder)
                        .frame(width: fit.imageSize.width, height: fit.imageSize.height)
                }
            }
            .frame(width: fit.targetSize.width, height: fit.targetSize.height)
            // The photo and its loading frame follow the bubble's corners.
            .clipShape(RoundedRectangle(cornerRadius: ConversationLayout.photoRadius(for: windowLayout), style: .continuous))
            // Again once a still picture that was not there yet is drawn.
            .task(id: LoadRequest(key: key, url: url)) {
                await load(key)
            }
        }
    }

    /// The size of the photo: up to 280 pt wide, 310 pt on the Mac (desktop.css .mac-image),
    /// where the bubble also leaves room for Reply and More. A video of its own is wider on iPad and
    /// Mac, for its controls. Beside its caption a photo is small.
    private var fit: PhotoFit? {
        if isBesideCaption { return PhotoFit.fill(geometry, size: DuoCaptionedPhoto.size) }
        #if os(macOS)
        let bubble = kind == .bundle ? AttachmentBubbleKind.bundle.contentInsets.leading * 2 - PhotoFit.inset * 2 : 0
        let column = bounds.columnWidth - (MacLayout.hoverActionsRoom - PhotoFit.oppositeSpacer) - bubble
        return PhotoFit.fit(
            geometry, displayScale: displayScale, columnWidth: column, windowHeight: bounds.windowHeight,
            widthCap: attachment.isVideo && kind != .bundle ? VideoBubble.wideMaximum : MacLayout.photoMaximum
        )
        #else
        return PhotoFit.fit(
            geometry, displayScale: displayScale, columnWidth: bounds.columnWidth, windowHeight: bounds.windowHeight,
            widthCap: attachment.isVideo && windowLayout != nil ? VideoBubble.wideMaximum : PhotoFit.widthCap
        )
        #endif
    }

    /// The tint of the frame before the pixels are ready.
    private var placeholder: Color {
        outgoing ? colors.outgoingTile(glassOpacity: 0.18) : colors.accentTile
    }

    /// The cache key of the display copy at this fit.
    private func cacheKey(_ fit: PhotoFit) -> PhotoThumbnailCache.Key {
        let pixels = fit.targetPixels(displayScale: displayScale, source: geometry)
        return .init(attachment: attachment.id, orientation: geometry.orientation, width: pixels.width, height: pixels.height)
    }

    /// What the pixels are loaded for.
    private struct LoadRequest: Equatable {
        let key: PhotoThumbnailCache.Key
        let url: URL?
    }

    /// Decodes the display copy for `key` unless it is cached.
    private func load(_ key: PhotoThumbnailCache.Key) async {
        if let cached = PhotoThumbnailCache.image(key) {
            decoded = cached
            return
        }
        decoded = nil
        guard let url, let photo = await PhotoDecoder.decode(url, maxPixelSize: max(key.width, key.height)) else { return }
        guard !Task.isCancelled else { return }
        PhotoThumbnailCache.store(photo.image, for: key)
        decoded = photo.image
    }
}

/// Marks a child of `BubbleColumn` to be centered horizontally.
struct BubbleColumnCentered: LayoutValueKey {
    static let defaultValue = false
}

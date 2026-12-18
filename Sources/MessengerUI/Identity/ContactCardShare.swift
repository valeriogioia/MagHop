// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import ImageIO
import MessengerCore
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import LinkPresentation
import UIKit
#endif

/// The QR code of an address: dark modules on opaque white with a four-module quiet zone, each
/// module a whole number of screen pixels, in both appearances. Decorative for VoiceOver.
struct ContactCardQRCode: View {
    /// The text to encode.
    let payload: String
    /// The largest side, in points, quiet zone included.
    var side: CGFloat = 220

    @Environment(\.displayScale) private var displayScale

    /// The code, or an empty white square when it cannot be generated.
    var body: some View {
        let matrix = QRCodeCache.matrix(for: payload)
        let modules = CGFloat(matrix?.paddedSize ?? 1)
        // Whole pixels per module, so every module edge falls on a pixel edge.
        let pixelsPerModule = max(1, (side * displayScale / modules).rounded(.down))
        let points = pixelsPerModule * modules / displayScale
        Group {
            if let image = matrix?.image(pixelsPerModule: 1) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .antialiased(false)
            } else {
                Color.white
            }
        }
        .frame(width: points, height: points)
        .background(Color.white)
        .accessibilityHidden(true)
    }
}

/// The QR matrices generated so far, by payload: the card redraws often (the copy confirmation)
/// and the address does not change.
@MainActor
enum QRCodeCache {
    /// The matrices by payload.
    private static var matrices: [String: QRCodeMatrix] = [:]

    /// The matrix of `payload`, generated on first use.
    static func matrix(for payload: String) -> QRCodeMatrix? {
        if let matrix = matrices[payload] {
            return matrix
        }
        guard let matrix = QRCodeMatrix(encoding: payload) else { return nil }
        matrices = [payload: matrix]
        return matrix
    }
}

/// The shared image of the contact card (`identity-card-share.png`): avatar, name, QR code,
/// full address and the MagHop seal on a light, opaque canvas in both appearances, so it also
/// scans on paper. Laid out in pixels at scale 1, 888 pixels wide.
struct ContactCardArtwork: View {
    /// Width of the image, in pixels.
    static let width: CGFloat = 888
    /// Target width of the QR code, in pixels, quiet zone included.
    static let qrTarget: CGFloat = 629

    let card: ContactCardPresentation

    /// Converts a 0xRRGGBB value to a color.
    private static func color(_ rgb: UInt32) -> Color {
        Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    /// The card, top to bottom.
    var body: some View {
        let matrix = QRCodeCache.matrix(for: card.qrPayload)
        let modules = matrix?.paddedSize ?? 1
        let pixelsPerModule = max(1, Int(Self.qrTarget) / modules)
        let qrSide = CGFloat(pixelsPerModule * modules)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 25) {
                Text(card.initials)
                    .font(.system(size: 38, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(Self.color(0x154C94))
                    .frame(width: 106, height: 106)
                    .background(Self.color(0xD5E5FB), in: Circle())
                Text(card.imageHeading)
                    .font(.system(size: 50, weight: .semibold))
                    .foregroundStyle(Self.color(0x162435))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 630, alignment: .leading)
            }
            .padding(.leading, 50)
            .padding(.vertical, 29)
            .frame(minHeight: 164, alignment: .leading)

            Group {
                if let image = matrix?.image(pixelsPerModule: pixelsPerModule) {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .antialiased(false)
                } else {
                    Color.white
                }
            }
            .frame(width: qrSide, height: qrSide)
            .padding(.leading, ((Self.width - qrSide) / 2).rounded(.down))
            .padding(.top, 16)

            VStack(alignment: .leading, spacing: 10) {
                Text("LXMF address")
                    .font(.system(size: 29, weight: .semibold))
                    .foregroundStyle(Self.color(0x465C77))
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(card.addressLines, id: \.self) { line in
                        Text(line)
                            .font(.system(size: 43, weight: .medium, design: .monospaced))
                            .foregroundStyle(Self.color(0x152437))
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.leading, 58)
            .padding(.top, 36)
            .padding(.bottom, 34)

            Rectangle()
                .fill(Self.color(0xC9D8EB))
                .frame(height: 2)
            HStack(spacing: 14) {
                MagHopMark(style: .glass)
                    .frame(width: 74, height: 74)
                Text("MagHop")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(Self.color(0x18273A))
            }
            .padding(.leading, 52)
            .padding(.vertical, 17)
        }
        .frame(width: Self.width, alignment: .leading)
        .background(
            LinearGradient(
                stops: [.init(color: Self.color(0xEAF2FE), location: 0), .init(color: .white, location: 0.59)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }
}

/// Renders the shared attachments of the contact card.
@MainActor
enum ContactCardExport {
    /// The card as a lossless, opaque PNG, or nil when it cannot be rendered.
    static func pngData(for card: ContactCardPresentation) -> Data? {
        let renderer = ImageRenderer(content: ContactCardArtwork(card: card))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Writes the PNG to a new temporary folder; nil when it cannot be rendered or written.
    /// Delete the folder (the file's parent) when the share sheet is done.
    static func pngFile(for card: ContactCardPresentation) -> URL? {
        guard let data = pngData(for: card) else { return nil }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ContactCard-\(UUID().uuidString)", isDirectory: true)
        let file = folder.appendingPathComponent("MagHop-contact-card.png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }
}

#if canImport(UIKit)
/// The image attachment of the share sheet: the PNG file, with the preview title and the PNG as
/// thumbnail.
final class ContactCardImageItem: NSObject, UIActivityItemSource {
    /// The PNG file.
    let file: URL
    /// The preview title, for example "Maya Chen’s contact card".
    let title: String
    /// The rendered card, shown as the preview thumbnail.
    let thumbnail: UIImage?

    /// Creates the attachment.
    init(file: URL, title: String) {
        self.file = file
        self.title = title
        thumbnail = UIImage(contentsOfFile: file.path)
    }

    /// The placeholder: the file itself.
    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        file
    }

    /// The item for every destination: the PNG file, never recompressed by the app.
    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        file
    }

    /// The type of the item: PNG.
    func activityViewController(
        _ activityViewController: UIActivityViewController,
        dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        UTType.png.identifier
    }

    /// The subject for mail and similar destinations.
    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        title
    }

    /// The share sheet preview: the title and the actual PNG.
    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        if let thumbnail {
            metadata.imageProvider = NSItemProvider(object: thumbnail)
            metadata.iconProvider = NSItemProvider(object: thumbnail)
        }
        return metadata
    }
}

/// Presents the iOS share sheet with the contact card's two attachments.
@MainActor
enum ContactCardSharing {
    /// Presents the share sheet over the frontmost screen: the PNG and the plain text, both made
    /// from the same card. Calls `completion` once the sheet is dismissed (or could not open),
    /// after deleting the temporary PNG.
    static func present(_ card: ContactCardPresentation, completion: @escaping () -> Void) {
        guard let presenter = frontmostController() else {
            completion()
            return
        }
        var items: [Any] = []
        let file = ContactCardExport.pngFile(for: card)
        if let file {
            items.append(ContactCardImageItem(file: file, title: card.shareTitle))
        }
        items.append(card.shareText)
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            if let file {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            }
            completion()
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
            popover.permittedArrowDirections = .down
        }
        presenter.present(controller, animated: true)
    }

    /// The controller on top of the key window, to present from.
    private static func frontmostController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var controller = window?.rootViewController
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed {
            controller = presented
        }
        return controller
    }
}
#endif

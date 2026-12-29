// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The zoom and pan of the photo viewer, in the viewer's points: a scale from 1 (fit) to 5 and an
/// offset of the image's center, kept so that the image never leaves an edge uncovered when
/// enlarged.
struct PhotoZoom: Equatable {
    /// The smallest scale: the whole image fits.
    static let minimum: CGFloat = 1
    /// The largest scale.
    static let maximum: CGFloat = 5
    /// The scale a double tap toggles to.
    static let doubleTap: CGFloat = 2.5

    /// The scale over fit.
    var scale: CGFloat = 1
    /// The offset of the image's center from the container's center.
    var offset: CGSize = .zero

    /// Whether the image is larger than fit.
    var isZoomed: Bool { scale > Self.minimum + 0.001 }

    /// This zoom at `scale`, keeping the image point under `anchor` (container coordinates)
    /// where it is, then constrained to the container.
    func scaled(to scale: CGFloat, around anchor: CGPoint, fitted: CGSize, container: CGSize) -> PhotoZoom {
        let target = min(Self.maximum, max(Self.minimum, scale))
        let center = CGPoint(x: container.width / 2, y: container.height / 2)
        // The point under the anchor, in unscaled image coordinates around its center.
        let local = CGPoint(x: (anchor.x - center.x - offset.width) / self.scale,
                            y: (anchor.y - center.y - offset.height) / self.scale)
        var result = PhotoZoom(scale: target, offset: CGSize(width: anchor.x - center.x - local.x * target,
                                                             height: anchor.y - center.y - local.y * target))
        result.constrain(fitted: fitted, container: container)
        return result
    }

    /// This zoom moved by `translation`, constrained to the container.
    func panned(by translation: CGSize, fitted: CGSize, container: CGSize) -> PhotoZoom {
        var result = PhotoZoom(scale: scale, offset: CGSize(width: offset.width + translation.width,
                                                            height: offset.height + translation.height))
        result.constrain(fitted: fitted, container: container)
        return result
    }

    /// Keeps the enlarged image over the container: no pan beyond its edges, and centered on an
    /// axis where it is smaller than the container.
    mutating func constrain(fitted: CGSize, container: CGSize) {
        let limitX = max(0, (fitted.width * scale - container.width) / 2)
        let limitY = max(0, (fitted.height * scale - container.height) / 2)
        offset = CGSize(width: min(limitX, max(-limitX, offset.width)), height: min(limitY, max(-limitY, offset.height)))
    }
}

/// The photo full screen on black (`mvp-photo-transfer-*`, last screen): it opens at fit, with
/// pinch around the fingers, double-tap between fit and 2.5×, pan when enlarged and Close. The
/// viewer decodes its own larger copy; Share and Save to Photos always use the complete
/// original attachment, whatever the zoom.
struct PhotoViewer: View {
    @Bindable var model: MessengerModel
    let message: StoredMessage
    let attachment: StoredAttachment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the photo is there to share.
    @State private var canShare = false
    #if os(iOS)
    /// The copy in the share sheet.
    @State private var shareURL: URL?
    #endif
    /// "Saved to Photos", or why it was not.
    @State private var saveResult: String?
    /// The viewer's own decode of the photo.
    @State private var image: CGImage?
    /// Whether the decode finished without an image.
    @State private var failed = false
    /// The zoom at the end of the last gesture.
    @State private var zoom = PhotoZoom()
    /// The zoom during a gesture.
    @State private var live: PhotoZoom?
    @FocusState private var focused: Bool

    /// The longest side the viewer decodes, in pixels.
    private static let viewerPixels = 4096

    #if os(iOS)
    /// Saves a copy to Photos with add-only access; confirms only on success.
    private func saveToPhotos() {
        guard let data = model.attachmentData(attachment, of: message) else { return }
        Task {
            let saved = await PhotoLibrarySaver.save(data)
            saveResult = saved ? "Saved to Photos" : "Photos access is off. Use Share to save to Files."
            AccessibilityNotification.Announcement(saveResult ?? "").post()
        }
    }
    #endif

    /// Share: hands a copy of the original to the share sheet, or to the share menu on the Mac.
    /// It is written only now, so looking at a photo leaves the copy shared before alone. The
    /// preview names a received photo "Photo", never its file name.
    private func share() {
        guard let data = model.attachmentData(attachment, of: message),
              let copy = AttachmentExport.sharingCopy(data, name: attachment.name) else {
            saveResult = "This file isn’t available."
            AccessibilityNotification.Announcement(saveResult ?? "").post()
            return
        }
        #if os(macOS)
        let title = PhotoCaption.displayName(of: attachment, in: message)
        MacFileSaver.share(items: [NSPreviewRepresentingActivityItem(item: copy as NSURL, title: title, image: nil, icon: nil)])
        #else
        shareURL = copy
        #endif
    }

    /// The viewer, with the share sheet, and the decode tied to its lifetime.
    var body: some View {
        viewer
        .onAppear {
            focused = true
            // Not while it is prepared: what shows may hold what is about to be removed.
            canShare = !message.isAwaitingPreparation && model.attachmentData(attachment, of: message) != nil
        }
        .task {
            await load()
        }
        #if os(iOS)
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL {
                ActivityShareSheet(file: shareURL, title: PhotoCaption.displayName(of: attachment, in: message)) { _ in
                    self.shareURL = nil
                }
                .ignoresSafeArea()
                .presentationDetents([.medium, .large])
            }
        }
        #endif
    }

    /// Full screen on black on iOS; on the Mac, the `photo` board's dark sheet sized to the
    /// photo.
    @ViewBuilder
    private var viewer: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            macBar
            // The full oriented photo fitted with a 4 pt inset (design/macos/README.md).
            GeometryReader { proxy in
                photo(in: proxy.size)
            }
            .padding(4)
            .clipped()
        }
        .background(Color.black)
        .overlay(alignment: .bottom) {
            if let saveResult {
                Text(saveResult)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.8), in: Capsule())
                    .padding(.bottom, 18)
                    .transition(.opacity)
            }
        }
        .frame(width: macSize.width, height: macSize.height)
        #else
        ZStack {
            Color.black.ignoresSafeArea()
            // At fit the photo sits between the top and bottom controls; enlarged, it can pass
            // under them.
            GeometryReader { proxy in
                photo(in: proxy.size)
            }
            .padding(.top, MagHopStyle.minimumTarget + 20)
            .padding(.bottom, MagHopStyle.minimumTarget + 32)
            chrome
        }
        #endif
    }

    /// Decodes the viewer's copy off the main thread.
    private func load() async {
        guard let url = model.displayURL(attachment, of: message) else {
            failed = true
            return
        }
        let geometry = attachment.geometry ?? PhotoGeometry.read(contentsOf: url)
        let longest = geometry.map { max($0.pixelWidth, $0.pixelHeight) } ?? Self.viewerPixels
        let decoded = await PhotoDecoder.decode(url, maxPixelSize: min(longest, Self.viewerPixels))
        image = decoded?.image
        failed = decoded == nil
    }

    /// The image at fit, scaled and panned by the current zoom.
    @ViewBuilder
    private func photo(in container: CGSize) -> some View {
        if let image {
            let fitted = Self.fit(CGSize(width: image.width, height: image.height), in: container)
            let current = live ?? zoom
            Image(decorative: image, scale: displayScale)
                .resizable()
                .scaledToFit()
                .frame(width: fitted.width, height: fitted.height)
                .scaleEffect(current.scale)
                .offset(current.offset)
                .frame(width: container.width, height: container.height)
                .contentShape(Rectangle())
                .gesture(magnify(fitted: fitted, container: container))
                .simultaneousGesture(pan(fitted: fitted, container: container), including: zoom.isZoomed ? .all : .subviews)
                .onTapGesture(count: 2) { location in
                    let target = zoom.isZoomed ? PhotoZoom.minimum : PhotoZoom.doubleTap
                    apply(zoom.scaled(to: target, around: location, fitted: fitted, container: container))
                }
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onKeyPress { press in
                    handle(press, fitted: fitted, container: container)
                }
                .accessibilityLabel("Photo")
                .accessibilityAddTraits(.isImage)
                .accessibilityZoomAction { action in
                    let center = CGPoint(x: container.width / 2, y: container.height / 2)
                    let factor: CGFloat = action.direction == .zoomIn ? 1.5 : 1 / 1.5
                    apply(zoom.scaled(to: zoom.scale * factor, around: center, fitted: fitted, container: container))
                }
        } else if failed {
            Text("This photo can’t be shown.")
                .font(.subheadline)
                .foregroundStyle(.white)
                .frame(width: container.width, height: container.height)
        } else {
            ProgressView()
                .tint(.white)
                .frame(width: container.width, height: container.height)
                .accessibilityLabel("Loading photo")
        }
    }

    /// Pinch around the fingers, from 1× to 5×.
    private func magnify(fitted: CGSize, container: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                live = zoom.scaled(to: zoom.scale * value.magnification, around: value.startLocation, fitted: fitted, container: container)
            }
            .onEnded { value in
                zoom = zoom.scaled(to: zoom.scale * value.magnification, around: value.startLocation, fitted: fitted, container: container)
                live = nil
            }
    }

    /// Pan while enlarged.
    private func pan(fitted: CGSize, container: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard zoom.isZoomed else { return }
                live = zoom.panned(by: value.translation, fitted: fitted, container: container)
            }
            .onEnded { value in
                guard zoom.isZoomed else { return }
                zoom = zoom.panned(by: value.translation, fitted: fitted, container: container)
                live = nil
            }
    }

    /// Enter toggles zoom, + and − adjust it, the arrows pan, 0 resets and Escape closes.
    private func handle(_ press: KeyPress, fitted: CGSize, container: CGSize) -> KeyPress.Result {
        let center = CGPoint(x: container.width / 2, y: container.height / 2)
        let step: CGFloat = 40
        switch press.key {
        case .escape:
            dismiss()
        case .return:
            apply(zoom.scaled(to: zoom.isZoomed ? PhotoZoom.minimum : PhotoZoom.doubleTap, around: center, fitted: fitted, container: container))
        case .leftArrow:
            apply(zoom.panned(by: CGSize(width: step, height: 0), fitted: fitted, container: container))
        case .rightArrow:
            apply(zoom.panned(by: CGSize(width: -step, height: 0), fitted: fitted, container: container))
        case .upArrow:
            apply(zoom.panned(by: CGSize(width: 0, height: step), fitted: fitted, container: container))
        case .downArrow:
            apply(zoom.panned(by: CGSize(width: 0, height: -step), fitted: fitted, container: container))
        default:
            switch press.characters {
            case "+", "=":
                apply(zoom.scaled(to: zoom.scale * 1.5, around: center, fitted: fitted, container: container))
            case "-", "−":
                apply(zoom.scaled(to: zoom.scale / 1.5, around: center, fitted: fitted, container: container))
            case "0":
                apply(PhotoZoom())
            default:
                return .ignored
            }
        }
        return .handled
    }

    /// Moves to `target`, animated unless Reduce Motion is on.
    private func apply(_ target: PhotoZoom) {
        if reduceMotion {
            zoom = target
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { zoom = target }
        }
    }

    /// `size` aspect-fit in `container`.
    static func fit(_ size: CGSize, in container: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let factor = min(container.width / size.width, container.height / size.height)
        return CGSize(width: size.width * factor, height: size.height * factor)
    }

    /// The footer line: the size alone for a received photo, whose file name is metadata;
    /// the name and size for ours.
    private var footerText: String {
        guard attachment.size > 0 else { return attachment.name }
        let size = AttachmentSizeText.item(attachment.size)
        return message.direction == .inbound ? size : "\(attachment.name) · \(size)"
    }

    #if os(iOS)
    /// Close, the title, Share, the name and size, and Save to Photos, over the photo.
    private var chrome: some View {
        VStack {
            HStack {
                circleButton("xmark", label: "Close") { dismiss() }
                Spacer()
                Text("Photo")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if canShare {
                    circleButton("square.and.arrow.up", label: "Share photo") { share() }
                } else {
                    Color.clear.frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                }
            }
            .padding(.horizontal, 16)
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                if let saveResult {
                    Text(saveResult)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(footerText)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                    Spacer()
                    if !message.isAwaitingPreparation {
                        Button("Save to Photos") { saveToPhotos() }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: MagHopStyle.minimumTarget)
                            .background(Color.white.opacity(0.15), in: Capsule())
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
    }
    #endif

    #if os(macOS)
    /// The height of the Mac viewer's bar.
    private static let macBarHeight: CGFloat = 48

    /// The Mac sheet's size: the photo fitted within 85% of the screen (below the bar), at
    /// most its own pixel size, and never smaller than 480 × 320 pt.
    private var macSize: CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let available = CGSize(width: screen.width * 0.85, height: screen.height * 0.85 - Self.macBarHeight)
        let pixels = attachment.geometry.map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) }
            ?? image.map { CGSize(width: $0.width, height: $0.height) }
            ?? CGSize(width: 4, height: 3)
        let points = CGSize(width: pixels.width / max(displayScale, 1), height: pixels.height / max(displayScale, 1))
        var fitted = Self.fit(points, in: available)
        if fitted.width > points.width || fitted.height > points.height {
            fitted = points
        }
        return CGSize(
            width: max(fitted.width + 8, 480),
            height: max(fitted.height + 8, 320) + Self.macBarHeight
        )
    }

    /// The `photo` board's bar: Close (Escape), the sender and time, Share and Save….
    private var macBar: some View {
        HStack(spacing: 4) {
            macBarButton("xmark", label: "Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer(minLength: 8)
            Text(macTitle)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            if canShare {
                macBarButton("square.and.arrow.up", label: "Share photo") { share() }
            }
            if !message.isAwaitingPreparation {
                macBarButton("square.and.arrow.down", label: AttachmentSaveText.save) { saveOnMac() }
                    .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Self.macBarHeight)
        .background(Color(white: 0.1))
    }

    /// "Maya Chen · 09:38": who sent the photo, or You, and when.
    private var macTitle: String {
        let who = message.direction == .inbound
            ? ContactsModel.shared(for: model).detail(for: message.peer).title
            : "You"
        return "\(who) · \(message.date.formatted(date: .omitted, time: .shortened))"
    }

    /// A plain symbol button of the Mac bar, with its label as help.
    private func macBarButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// Save…: the save panel, where the user chooses the folder; the original bytes and
    /// format, named after the attachment or with the date.
    private func saveOnMac() {
        guard let data = model.attachmentData(attachment, of: message) else {
            saveResult = "Couldn’t save the photo."
            return
        }
        let ext = (attachment.name as NSString).pathExtension
        let name = MacFileSaver.suggestedName(
            message.direction == .inbound ? "" : attachment.name,
            fallback: "Photo",
            fileExtension: ext.isEmpty ? attachment.format?.lowercased() : ext,
            date: message.date
        )
        Task {
            switch await MacFileSaver.save(data, suggestedName: name) {
            case .saved: saveResult = AttachmentSaveText.saved
            case .failed: saveResult = "Couldn’t save the photo."
            case .cancelled: return
            }
            AccessibilityNotification.Announcement(saveResult ?? "").post()
            try? await Task.sleep(for: .seconds(2))
            saveResult = nil
        }
    }
    #endif

    /// A round button on the dark background.
    private func circleButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(.black)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .background(Color.white, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

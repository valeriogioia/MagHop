// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

// Videos inside conversations (`mvp-video-chat-*`, `mvp-video-receive-*` and the iPad and Mac
// boards).

/// The video of a bubble: its still picture with Play, the length and Full screen, and while it
/// plays the moving picture with its controls. One that this device cannot play, or no longer
/// has, is a row that says so.
struct VideoBubble: View {
    let model: MessengerModel
    let message: StoredMessage
    let attachment: StoredAttachment
    /// Whether the bubble is ours.
    let outgoing: Bool
    /// Handles a request of the bubble.
    let request: (AttachmentRequest) -> Void
    /// The widest picture on iPad and Mac (design/ipad `.picture`): the bubble is 360 pt wide.
    static let wideMaximum: CGFloat = 350
    /// From this width on the times fit beside the slider, with room to drag it.
    private static let wideBarMinimum: CGFloat = 300
    /// The width of the picture.
    @State private var width: CGFloat = 0
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.attachmentBubbleKind) private var kind
    @Environment(\.conversationColors) private var colors
    private var controller: VideoPlaybackController { .shared }

    var body: some View {
        switch Self.content(attachment, of: message, model: model) {
        case .playable(let playback, let geometry):
            picture(playback, geometry: geometry)
        case .pending(let geometry):
            ChatPhotoFrame(attachment: attachment, geometry: geometry, outgoing: outgoing, url: model.posterURL(attachment, of: message))
                .overlay {
                    Image(systemName: "video")
                        .font(.system(size: 24))
                        .foregroundStyle(outgoing ? colors.outgoingText : colors.accent)
                        .accessibilityHidden(true)
                }
                .padding(kind == .bundle ? 0 : PhotoFit.inset)
                .layoutValue(key: BubbleColumnCentered.self, value: true)
        case .unsupported:
            VideoNoticeRow(attachment: attachment, outgoing: outgoing, notice: .unsupported, request: request)
        case .gone(let notice):
            VideoNoticeRow(attachment: attachment, outgoing: outgoing, notice: .gone(notice), request: request)
        }
    }

    /// What the bubble can show of a video.
    enum Content {
        /// It plays here.
        case playable(VideoPlayback, PhotoGeometry)
        /// Its copy is here, but this device cannot play it.
        case unsupported
        /// Our video that cannot be shown before it is prepared: a frame of its size.
        case pending(PhotoGeometry)
        /// Its copy is not here, with the reason.
        case gone(String)
    }

    /// Decides what shows for a checked video.
    @MainActor
    static func content(_ attachment: StoredAttachment, of message: StoredMessage, model: MessengerModel) -> Content {
        if attachment.isRemoved { return .gone(VideoText.removed) }
        if message.isAwaitingPreparation { return pendingContent(attachment, of: message, model: model) }
        guard model.hasLocalCopy(attachment, of: message) else { return .gone(VideoText.missing) }
        guard VideoPlaybackController.shared.failedID != attachment.id,
              let playback = VideoPlayback(attachment, of: message, model: model) else { return .unsupported }
        return .playable(playback, attachment.geometry ?? unknownGeometry)
    }

    /// A video without a known size gets the frame of a common one.
    private static let unknownGeometry = PhotoGeometry(pixelWidth: 1280, pixelHeight: 720, orientation: 1)

    /// What shows for our video before the message left: it plays from what was chosen, and while
    /// that is still being loaded only its place shows.
    @MainActor
    private static func pendingContent(_ attachment: StoredAttachment, of message: StoredMessage, model: MessengerModel) -> Content {
        let geometry = attachment.geometry ?? unknownGeometry
        guard VideoPlaybackController.shared.failedID != attachment.id,
              let playback = VideoPlayback(attachment, of: message, model: model) else { return .pending(geometry) }
        return .playable(playback, geometry)
    }

    /// Whether the controls sit in a band below the picture, which is too flat or too narrow for
    /// them.
    private static func usesBand(_ geometry: PhotoGeometry) -> Bool {
        let ratio = Double(geometry.pixelWidth) / Double(max(1, geometry.pixelHeight))
        return ratio > 2.6 || ratio < 0.4
    }

    /// The still or moving picture with its controls.
    private func picture(_ playback: VideoPlayback, geometry: PhotoGeometry) -> some View {
        let isActive = controller.shows(playback.id, on: .inline) && controller.hasStarted
        let band = Self.usesBand(geometry)
        return VStack(spacing: 0) {
            ZStack {
                ChatPhotoFrame(attachment: attachment, geometry: geometry, outgoing: outgoing, url: playback.posterURL)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    // It gives the size; behind the moving picture it would show at the corners.
                    .opacity(isActive ? 0 : 1)
                if isActive {
                    VideoSurfaceView()
                        .background(Color.black)
                } else {
                    playButton(playback)
                }
            }
            .fixedSize()
            .overlay(alignment: .bottom) {
                if !isActive, !band {
                    HStack {
                        lengthPill(playback)
                        Spacer(minLength: 0)
                        expandButton(playback)
                    }
                    .padding(4)
                }
            }
            if isActive {
                VideoTransportBar(playback: playback, expand: { request(.viewVideo(attachment)) }, isWide: isWide && width >= Self.wideBarMinimum)
                    .frame(width: max(width, 220))
            } else if band {
                HStack {
                    lengthPill(playback)
                    Spacer(minLength: 0)
                    expandButton(playback)
                }
                .padding(.horizontal, 4)
                .frame(width: max(width, 130), height: MagHopStyle.minimumTarget)
            }
        }
        .background(isActive || band ? Color.black : .clear)
        .clipShape(RoundedRectangle(cornerRadius: ConversationLayout.photoRadius(for: windowLayout), style: .continuous))
        .padding(kind == .bundle ? 0 : PhotoFit.inset)
        .layoutValue(key: BubbleColumnCentered.self, value: true)
        // A video that scrolls away pauses and stays there.
        .onScrollVisibilityChange(threshold: 0.1) { isVisible in
            if !isVisible { controller.pause(playback.id, on: .inline) }
        }
        .onDisappear { controller.pause(playback.id, on: .inline) }
    }

    /// Whether the times sit beside the slider.
    private var isWide: Bool {
        #if os(macOS)
        true
        #else
        windowLayout != nil
        #endif
    }

    /// The round Play button in the middle of the still picture.
    private func playButton(_ playback: VideoPlayback) -> some View {
        Button {
            controller.load(playback, on: .inline)
            controller.play()
        } label: {
            Image(systemName: "play.fill")
                .font(.system(size: 20))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(.black.opacity(0.78), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(VideoText.play(duration: playback.duration, muted: controller.isMuted))
    }

    /// "0:18", when the length is known.
    @ViewBuilder
    private func lengthPill(_ playback: VideoPlayback) -> some View {
        if let duration = playback.duration {
            Text(VideoText.clock(duration))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.78), in: Capsule())
                .padding(.leading, 5)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
        }
    }

    /// The corner button that opens the player, paused.
    private func expandButton(_ playback: VideoPlayback) -> some View {
        Button {
            request(.viewVideo(attachment))
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.black.opacity(0.78), in: Circle())
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(VideoTransportBar.expandLabel)
        .help(VideoTransportBar.expandLabel)
    }
}

/// A video that cannot be watched: what it is, or that it is gone. On iPad and Mac a video this
/// device cannot play carries Save and Share… here; on iPhone they follow the bubble
/// (`VideoExportActions`).
struct VideoNoticeRow: View {
    /// What the row says.
    enum Notice: Equatable {
        /// The copy is here but does not play.
        case unsupported
        /// The copy is not here, with the reason.
        case gone(String)
    }

    let attachment: StoredAttachment
    let outgoing: Bool
    let notice: Notice
    let request: (AttachmentRequest) -> Void
    @Environment(\.conversationColors) private var colors
    @Environment(\.windowLayout) private var windowLayout

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Image(systemName: notice == .unsupported && !Self.isWide(windowLayout) ? "video" : "doc.text")
                    .font(.system(size: 18))
                    .foregroundStyle(outgoing ? colors.outgoingText : colors.accent)
                    .frame(width: 40, height: 40)
                    .background(outgoing ? colors.outgoingTile(glassOpacity: 0.18) : colors.accentTile,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .opacity(0.8)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                // On iPad and Mac the bubble is only as wide as its content.
                if !Self.isWide(windowLayout) { Spacer(minLength: 0) }
            }
            if notice == .unsupported, Self.isWide(windowLayout) {
                VideoExportActions(attachment: attachment, tint: outgoing ? colors.outgoingText : colors.accent, request: request)
            }
        }
        .foregroundStyle(outgoing ? colors.outgoingText : colors.incomingText)
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 0, trailing: 10))
        .frame(minWidth: 200, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
    }

    /// Whether the layout is that of iPad and Mac.
    static func isWide(_ layout: WindowLayout?) -> Bool {
        #if os(macOS)
        true
        #else
        layout != nil
        #endif
    }

    /// The first line: the file name on iPhone, what is wrong on iPad and Mac.
    private var title: String {
        switch notice {
        case .gone(let reason): return reason
        case .unsupported: return Self.isWide(windowLayout) ? VideoText.unsupported : FileNameText.isolated(attachment.name)
        }
    }

    /// The second line; nothing but the reason shows for a copy that is gone.
    private var detail: String? {
        guard notice == .unsupported else { return nil }
        let size = AttachmentSizeText.item(attachment.size)
        return Self.isWide(windowLayout) ? "\(FileNameText.isolated(attachment.name)) · \(size)" : "\(size) · \(VideoText.unsupported)"
    }
}

/// Save to Files (Save… on the Mac) and Share… of a video this device cannot play.
struct VideoExportActions: View {
    let attachment: StoredAttachment
    /// The color of the labels.
    let tint: Color
    let request: (AttachmentRequest) -> Void

    var body: some View {
        // One above the other where large text leaves no room side by side.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { buttons }
            VStack(alignment: .leading, spacing: 0) { buttons }
        }
    }

    /// The two actions, in order.
    @ViewBuilder
    private var buttons: some View {
        button(AttachmentSaveText.save) { request(.saveVideo(attachment)) }
        button(FileDetailsText.share) { request(.shareVideo(attachment)) }
    }

    /// One of the two actions.
    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A complete attachment that is still checked (`mvp-video-receive-*`): only that it arrived, and
/// its size. Its name, kind and caption follow once they are known to be true.
struct CheckingAttachmentCard: View {
    /// The size of the attachments.
    let size: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "paperclip")
                .font(.system(size: 18))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 40, height: 40)
                .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(VideoText.checking)
                    .font(.body.weight(.semibold))
                Text(AttachmentSizeText.item(size))
                    .font(.caption)
                    .magHopSupportingText()
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: 290, alignment: .leading)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Checking attachment, \(AttachmentSizeText.item(size))")
    }
}

/// A video of Shared in chat that cannot be watched: with its copy here the name, the size and
/// Save and Share…; without it only the size, as for every missing file.
struct SharedVideoDetails: View {
    let model: MessengerModel
    let message: StoredMessage
    let attachment: StoredAttachment
    /// Opens the message in its chat.
    let showInChat: () -> Void
    @State private var export: VideoExportRequest?

    var body: some View {
        let isHere = model.hasLocalCopy(attachment, of: message)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    SharedTile(systemImage: isHere ? "video" : "doc.text", size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(FileNameText.isolated(attachment.name))
                            .font(.headline)
                        Text(AttachmentSizeText.item(attachment.size))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Text(isHere ? VideoText.unsupported : attachment.isRemoved ? VideoText.removed : VideoText.missing)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if isHere {
                    VideoExportActions(attachment: attachment, tint: .accentColor) { request in
                        let action: VideoExportRequest.Action = request == .shareVideo(attachment) ? .share : .files
                        export = VideoExportRequest(message: message, attachment: attachment, action: action)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 17)
            .padding(.top, 24)
        }
        .safeAreaInset(edge: .bottom) {
            MagHopPrimaryButton(title: "Show in chat", systemImage: "bubble.left", action: showInChat)
                .padding(.horizontal, 17)
                .padding(.bottom, 8)
        }
        .modifier(VideoExporter(model: model, request: $export))
    }
}

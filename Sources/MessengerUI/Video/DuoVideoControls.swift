// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

extension DuoSeating {
    /// The height that a player takes from the upper edge of the fold down, for the empty strip
    /// of the fold and its controls.
    var playerPanel: (fold: CGFloat, height: CGFloat) {
        let fold = seats.below.minY - seats.above.maxY
        return (fold, max(fold, availableEnd - seats.above.maxY))
    }
}

/// The controls of the player in the lower half of a seated iPhone Duo (design/duo/README.md,
/// `video-seated`): the position, sound, Play, captions, and the ways to keep the file. The
/// picture has the upper half, and the strip of the fold stays empty.
struct DuoVideoControls: View {
    let playback: VideoPlayback
    let model: MessengerModel
    let seating: DuoSeating
    /// Opens the Files exporter, the share sheet, or what to do without access to Photos.
    let export: (VideoExportRequest) -> Void
    /// Opens the message in its chat, from Shared in chat.
    let showInChat: (() -> Void)?

    /// How far Save to Photos got.
    private enum Saving {
        case idle, running, done
    }

    @ViewState private var saving = Saving.idle
    @Environment(\.conversationColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var controller: VideoPlaybackController { .shared }

    /// The controls below the fold, which scroll when large text needs more than the half.
    var body: some View {
        let panel = seating.playerPanel
        VStack(spacing: 0) {
            // The fold: half belongs to the picture's black, half to the page.
            VStack(spacing: 0) {
                Color.black
                Rectangle().fill(MagHopSurface.background)
            }
            .frame(height: panel.fold)
            .accessibilityHidden(true)
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        position
                        Spacer(minLength: 16)
                        transport
                        Spacer(minLength: 16)
                        if playback.stored != nil {
                            Divider()
                            exports
                        }
                    }
                    .padding(.horizontal, 45)
                    .padding(.vertical, 20)
                    .frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(height: panel.height)
        .background {
            Rectangle().fill(MagHopSurface.background)
                .padding(.top, panel.fold)
                .ignoresSafeArea(edges: .bottom)
        }
        .accessibilityElement(children: .contain)
    }

    /// The length of the video.
    private var length: Double {
        controller.duration > 0 ? controller.duration : playback.duration ?? 0
    }

    /// The name, "0:00 / 0:18" and the slider.
    private var position: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    name.lineLimit(1)
                    Spacer(minLength: 0)
                    clock
                }
                VStack(alignment: .leading, spacing: 4) {
                    name.lineLimit(2).truncationMode(.middle)
                    clock
                }
            }
            VideoPositionSlider(length: length, tint: colors.accent)
                .frame(minHeight: MagHopStyle.minimumTarget)
        }
    }

    /// The name of the file.
    private var name: some View {
        Text(FileNameText.isolated(playback.name))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    /// The elapsed and the whole time; the slider reads them.
    private var clock: some View {
        Text(verbatim: "\(VideoText.clock(controller.position)) / \(VideoText.clock(length))")
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .fixedSize()
            .accessibilityHidden(true)
    }

    /// Mute, Play and the captions, when the file has some.
    private var transport: some View {
        HStack(spacing: 0) {
            control(controller.isMuted ? "Unmute" : "Mute", systemImage: controller.isMuted ? "speaker.slash" : "speaker.wave.2") {
                controller.toggleMuted()
            }
            .frame(maxWidth: .infinity)
            Button {
                controller.load(playback, on: .viewer)
                controller.toggle()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(colors.actionText)
                    .frame(width: 80, height: 80)
                    .background(colors.action, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(controller.isPlaying ? "Pause" : VideoText.play(duration: playback.duration, muted: controller.isMuted))
            Group {
                if controller.hasCaptions {
                    control("Captions", systemImage: controller.showsCaptions ? "captions.bubble.fill" : "captions.bubble") {
                        controller.toggleCaptions()
                    }
                    .accessibilityValue(controller.showsCaptions ? "On" : "Off")
                } else {
                    Color.clear.frame(height: 1)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// A symbol beside Play.
    private func control(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 20))
                .frame(width: 56, height: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Save to Photos, Save to Files, Share, and Show in chat from Shared in chat: in one row, or
    /// over each other with large text.
    private var exports: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                exportActions
            }
            VStack(alignment: .leading, spacing: 0) {
                exportActions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(colors.accent)
        .padding(.top, 14)
    }

    /// The ways to keep the file, apart from each other in a row.
    @ViewBuilder
    private var exportActions: some View {
        textAction(saving == .done ? "Saved to Photos" : "Save to Photos", action: saveToPhotos)
            .disabled(saving != .idle)
        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
        textAction("Save to Files") { request(.files) }
        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
        if let showInChat {
            textAction("Show in chat", action: showInChat)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
        }
        Button { request(.share) } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 20))
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share video")
    }

    /// A text button with a 44 pt target.
    private func textAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .fixedSize()
                .frame(minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Pauses and hands the file to the exporter.
    private func request(_ action: VideoExportRequest.Action) {
        guard let stored = playback.stored else { return }
        controller.pause()
        export(VideoExportRequest(message: stored.message, attachment: stored.attachment, action: action))
    }

    /// Adds the file to Photos right away. Without access, or when it fails, the Save video sheet
    /// says what to do.
    private func saveToPhotos() {
        guard let stored = playback.stored else { return }
        controller.pause()
        #if os(iOS)
        saving = .running
        Task {
            if model.hasLocalCopy(stored.attachment, of: stored.message),
               case .saved = await PhotoLibrarySaver.saveVideo(playback.url, name: stored.attachment.name) {
                saving = .done
                AccessibilityNotification.Announcement("Video saved").post()
            } else {
                saving = .idle
                request(.choose)
            }
        }
        #else
        request(.choose)
        #endif
    }
}

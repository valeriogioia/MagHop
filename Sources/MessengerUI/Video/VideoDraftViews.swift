// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
import UniformTypeIdentifiers

// The video of a draft in the tray (`mvp-video-compose-*` and `mvp-video-prepare-*` boards).

/// What the tray asks for the draft's video.
struct VideoDraftActions {
    /// Selects a quality.
    let setQuality: (PhotoQuality) -> Void
    /// Opens Shorten video.
    let shorten: () -> Void
    /// Opens the preview.
    let preview: () -> Void
    /// Removes the video.
    let remove: () -> Void
    /// Stops the preparation.
    let cancel: () -> Void
    /// Prepares again after a cancellation or a failure.
    let prepare: () -> Void
}

/// Small, Medium and Original for a photo or a video: a segmented control, or stacked buttons at
/// large text.
struct QualityChoice: View {
    /// "Photo quality" or "Video quality".
    let label: String
    /// The selected quality.
    let selected: PhotoQuality
    /// The title of a stacked button, with the size when it is known.
    let stackedTitle: (PhotoQuality) -> String
    /// Selects a quality.
    let select: (PhotoQuality) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 4) {
                    ForEach(PhotoQuality.allCases, id: \.self) { quality in
                        Button {
                            select(quality)
                        } label: {
                            HStack {
                                Text(stackedTitle(quality))
                                Spacer()
                                if quality == selected {
                                    Image(systemName: "checkmark").foregroundStyle(MagHopThemedStyle.accent)
                                }
                            }
                            .frame(minHeight: MagHopStyle.minimumTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(quality == selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 8)
            } else {
                Picker(label, selection: Binding(get: { selected }, set: { select($0) })) {
                    ForEach(PhotoQuality.allCases, id: \.self) { quality in
                        Text(quality.title).tag(quality)
                    }
                }
                .pickerStyle(.segmented)
                #if os(macOS)
                .labelsHidden()
                #endif
                .frame(minHeight: MagHopStyle.minimumTarget)
            }
        }
        .accessibilityLabel(label)
    }
}

/// The video in the tray: its still picture, name, length and final size, the quality, and
/// Shorten. On iPad and Mac all of it is one row.
struct VideoDraftRow: View {
    let draft: VideoDraft
    let actions: VideoDraftActions
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.windowLayout) private var windowLayout

    var body: some View {
        if VideoNoticeRow.isWide(windowLayout), !dynamicTypeSize.isAccessibilitySize {
            wideRow
        } else {
            stacked
        }
    }

    /// The preview button, the quality menu, Shorten and Remove side by side.
    private var wideRow: some View {
        HStack(spacing: 12) {
            previewButton
            Picker("Quality", selection: Binding(get: { draft.quality }, set: { actions.setQuality($0) })) {
                ForEach(PhotoQuality.allCases, id: \.self) { quality in
                    Text(quality.title).tag(quality)
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .frame(minHeight: MagHopStyle.minimumTarget)
            .accessibilityLabel("Video quality")
            shortenButton(showsSymbol: false)
            TrayRemoveButton(label: "Remove video", action: actions.remove)
        }
        .padding(.leading, 12)
        .padding(.vertical, 10)
    }

    /// The still picture with the name, the length and the size; opens the preview.
    private var previewButton: some View {
        Button(action: actions.preview) {
            HStack(spacing: 12) {
                VideoTile(poster: draft.poster.flatMap(AttachmentTray.thumbnail))
                VStack(alignment: .leading, spacing: 2) {
                    Text(FileNameText.isolated(draft.name))
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(.caption)
                        .magHopSupportingText()
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(draft.source == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(.isButton)
    }

    /// Opens Shorten video; not before the length is known.
    private func shortenButton(showsSymbol: Bool) -> some View {
        Button(action: actions.shorten) {
            Group {
                if showsSymbol { Label("Shorten", systemImage: "scissors") } else { Text("Shorten") }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(minHeight: MagHopStyle.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(draft.source?.facts.duration == nil)
        .accessibilityLabel("Shorten video")
    }

    /// The rows of iPhone, and of every device at large text.
    private var stacked: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                previewButton
                TrayRemoveButton(label: "Remove video", action: actions.remove)
            }
            .padding(.leading, 12)
            .padding(.vertical, 10)
            QualityChoice(label: "Video quality", selected: draft.quality, stackedTitle: stackedTitle, select: actions.setQuality)
                .padding(.horizontal, 8)
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                shortenButton(showsSymbol: true)
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 0)
                }
                Text(VideoText.keepsMetadata)
                    .font(.caption)
                    .magHopSupportingText()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.bottom, 2)
        }
    }

    /// "0:18 · 3.8 MB"; the length alone until the video is prepared.
    private var detail: String {
        let text = VideoText.detail(duration: draft.duration, size: draft.prepared?.facts.size)
        return text.isEmpty ? "Video" : text
    }

    /// "Preview video, Lake trail.mov, 18 seconds, 3.8 MB".
    private var spokenLabel: String {
        var parts = ["Preview video", FileNameText.isolated(draft.name)]
        if let duration = draft.duration { parts.append(VideoText.spoken(duration)) }
        if let size = draft.prepared?.facts.size { parts.append(AttachmentSizeText.item(size)) }
        return parts.joined(separator: ", ")
    }

    /// "Medium, 9.6 MB" once it was prepared at that quality.
    private func stackedTitle(_ quality: PhotoQuality) -> String {
        guard let size = draft.results[quality]?.facts.size else { return quality.title }
        return "\(quality.title), \(AttachmentSizeText.item(size))"
    }
}

/// A small still picture of a video with the video symbol on it.
struct VideoTile: View {
    /// The picture; a dark tile without one.
    let poster: Image?

    var body: some View {
        ZStack {
            Color(white: 0.09)
            poster?.resizable().scaledToFill()
            Image(systemName: "video")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 28, height: 24)
                .background(.black.opacity(0.67), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .frame(width: 62, height: 53)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The × of a tray row, with a 44 pt target.
struct TrayRemoveButton: View {
    /// What it removes, for VoiceOver.
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 6)
        .accessibilityLabel(label)
    }
}

/// The line under the tray while the video is not ready: the progress with Cancel, or why it
/// stopped with the way on. It reads the progress itself, so only this line follows it.
struct VideoPreparationLine: View {
    let model: MessengerModel
    let destination: Data
    let draft: VideoDraft
    let actions: VideoDraftActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            switch draft.phase {
            case .preparing:
                let share = model.videoProgress[destination]
                VStack(alignment: .leading, spacing: 4) {
                    if let share {
                        ProgressView(value: reduceMotion ? (share * 4).rounded(.down) / 4 : share)
                    } else {
                        ProgressView(value: 0)
                    }
                    Text(VideoText.preparing(share))
                        .font(.footnote)
                        .monospacedDigit()
                        .magHopSupportingText()
                }
                .tint(MagHopThemedStyle.accent)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(VideoText.spokenPreparing(share))
                button("Cancel", spoken: "Cancel preparation", action: actions.cancel)
            case .cancelled:
                text(VideoText.cancelled)
                button(VideoText.prepare, action: actions.prepare)
            case .failed:
                text(VideoText.failed)
                    .foregroundStyle(MagHopTone.badText)
                if !draft.isFailureFinal {
                    button("Try again", action: actions.prepare)
                } else if draft.canUseOriginal(within: model.maximumMessageSize) {
                    button("Use Original") { actions.setQuality(.original) }
                }
            case .ready:
                EmptyView()
            }
        }
        .padding(.horizontal, 4)
    }

    /// Why the preparation stopped.
    private func text(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The action of the line.
    private func button(_ title: String, spoken: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(spoken ?? title)
    }
}

extension PickedVideo: Transferable {
    /// Movies as files, never as bytes in memory.
    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try PickedVideo(copying: received.file)
        }
    }
}

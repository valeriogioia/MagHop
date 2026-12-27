// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Shorten video (`mvp-video-prepare-*` and the iPad and Mac `video-trim` boards): the picture, a
/// film strip with a handle at each end, and on iPad and Mac a slider for each end. Done hands
/// over the selected part; Cancel changes nothing. The chosen file itself is never cut.
struct VideoTrimView: View {
    let source: VideoSource
    /// The length of the file in seconds.
    let length: Double
    /// Draws the pictures of the strip.
    let inspector: any VideoInspecting
    /// Whether it is the panel of iPad and Mac. The presenter decides: inside its own sheet an iPad
    /// is as narrow as an iPhone.
    let isPanel: Bool
    /// Whether the copy leaves out the metadata (Remove metadata).
    let removesMetadata: Bool
    /// Takes the selected part; nil for the whole video.
    let done: (VideoRange?) -> Void
    @State private var start: Double
    @State private var end: Double
    @State private var strip: [Image] = []
    /// The end being dragged, with its value when the drag began.
    @State private var drag: (isStart: Bool, from: Double)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoSeating) private var duoSeating
    private var controller: VideoPlaybackController { .shared }

    /// The pictures in the strip.
    private static let frames = 8
    /// The shortest part that can be selected, in seconds.
    private static let minimum = 1.0

    /// Creates the screen with the part selected now.
    init(
        source: VideoSource, length: Double, range: VideoRange?, inspector: any VideoInspecting, isPanel: Bool, removesMetadata: Bool,
        done: @escaping (VideoRange?) -> Void
    ) {
        self.source = source
        self.length = length
        self.inspector = inspector
        self.isPanel = isPanel
        self.removesMetadata = removesMetadata
        self.done = done
        _start = State(initialValue: range?.start ?? 0)
        _end = State(initialValue: range?.end ?? length)
    }

    var body: some View {
        Group {
            if isPanel { panel } else { screen }
        }
        .onAppear {
            controller.load(playback, on: .viewer)
            controller.seek(to: start)
        }
        .onDisappear { controller.stop(source.id) }
        .onChange(of: controller.position) { _, position in
            // Playing stays inside the selection.
            if controller.isPlaying, position >= end {
                controller.pause()
                controller.seek(to: start)
            }
        }
        .task { await drawStrip() }
    }

    /// The chosen file, whole.
    private var playback: VideoPlayback {
        VideoPlayback(source)
    }

    /// The full screen of iPhone. A seated iPhone Duo has the video above the fold and the
    /// selection below it.
    private var screen: some View {
        VStack(spacing: 14) {
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Text("Shorten video").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done", action: finish).fontWeight(.semibold).foregroundStyle(.yellow)
            }
            .buttonStyle(.plain)
            .frame(minHeight: MagHopStyle.minimumTarget)
            picture
            VStack(spacing: 14) {
                HStack {
                    Text(VideoText.clock(start))
                    Spacer()
                    Text(VideoText.clock(end - start)).fontWeight(.bold)
                        .accessibilityLabel("\(VideoText.spoken(end - start)) selected")
                    Spacer()
                    Text(VideoText.clock(end))
                }
                .font(.subheadline)
                .monospacedDigit()
                film.frame(height: 52)
                Text(VideoText.trimNote(removesMetadata: removesMetadata))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.88))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
            .padding(.top, duoSeating.map { $0.playerPanel.fold + 14 } ?? 0)
            // The space above it, and the bottom margin of the screen, belong to the same half.
            .frame(height: duoSeating.map { max(0, $0.playerPanel.height - 30) }, alignment: .top)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// The panel of iPad and Mac.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Shorten video").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            picture
                .frame(height: 250)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            film.frame(height: 46)
            HStack {
                Text("\(VideoText.clock(end - start)) selected")
                    .accessibilityLabel("\(VideoText.spoken(end - start)) selected")
                Spacer()
                Text("Original · \(VideoText.clock(length))")
            }
            .font(.subheadline)
            .monospacedDigit()
            HStack(spacing: 14) {
                endSlider("Start", value: Binding(get: { start }, set: { move(isStart: true, to: $0) }))
                endSlider("End", value: Binding(get: { end }, set: { move(isStart: false, to: $0) }))
            }
            Text(VideoText.trimNote(removesMetadata: removesMetadata))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.macPanel(.plain))
                    .keyboardShortcut(.cancelAction)
                Button("Done", action: finish)
                    .buttonStyle(.macPanel(.main))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 440, idealWidth: 560, maxWidth: 600)
        .presentationSizing(.fitted)
    }

    /// The picture at the end that moves last, or playing the selection after a tap.
    private var picture: some View {
        ZStack {
            Color.black
            if controller.shows(source.id, on: .viewer) { VideoSurfaceView() }
            if !controller.isPlaying {
                Image(systemName: "play.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(.black.opacity(0.6), in: Circle())
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: togglePlaying)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, togglePlaying)
    }

    /// The film strip with its handles. It reads from left to right in every language, like time
    /// in the system's players.
    private var film: some View {
        GeometryReader { proxy in
            let handle: CGFloat = 14
            let width = max(1, proxy.size.width - handle * 2)
            let left = width * CGFloat(start / length)
            let right = width * CGFloat(end / length)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(0 ..< Self.frames, id: \.self) { index in
                        Color(white: 0.15)
                            .overlay {
                                if index < strip.count { strip[index].resizable().scaledToFill() }
                            }
                            .clipped()
                    }
                }
                .frame(width: width)
                .padding(.horizontal, handle)
                Color.black.opacity(0.6).frame(width: left).offset(x: handle)
                Color.black.opacity(0.6).frame(width: width - right).offset(x: handle + right)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(.yellow, lineWidth: 3)
                    .frame(width: right - left + handle * 2)
                    .offset(x: left)
                    .allowsHitTesting(false)
                grip(isStart: true, width: width).offset(x: left + handle / 2 - 22)
                grip(isStart: false, width: width).offset(x: right + handle * 1.5 - 22)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
    }

    /// One handle, with a 44 pt target.
    private func grip(isStart: Bool, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(.yellow)
            .frame(width: 14)
            .overlay { Capsule().fill(.black.opacity(0.7)).frame(width: 2, height: 16) }
            .frame(width: MagHopStyle.minimumTarget)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { value in
                if drag == nil { drag = (isStart, isStart ? start : end) }
                guard let drag, drag.isStart == isStart else { return }
                move(isStart: isStart, to: drag.from + Double(value.translation.width / width) * length)
            }.onEnded { _ in drag = nil })
            .accessibilityElement()
            .accessibilityLabel(isStart ? "Start" : "End")
            .accessibilityValue(VideoText.spoken(isStart ? start : end))
            .accessibilityAdjustableAction { direction in
                move(isStart: isStart, to: (isStart ? start : end) + (direction == .increment ? 1 : -1))
            }
    }

    /// The slider of one end, with its time.
    private func endSlider(_ label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Text(label)
            Slider(value: value, in: 0 ... length)
                .tint(MagHopThemedStyle.accent)
                .accessibilityLabel(label)
                .accessibilityValue(VideoText.spoken(value.wrappedValue))
            Text(VideoText.clock(value.wrappedValue)).monospacedDigit()
        }
        .font(.subheadline)
    }

    /// Moves an end, keeping at least the minimum between the two, and shows its picture.
    private func move(isStart: Bool, to value: Double) {
        controller.pause()
        let gap = min(Self.minimum, length)
        if isStart {
            start = min(max(0, value), end - gap)
        } else {
            end = max(min(length, value), start + gap)
        }
        controller.seek(to: isStart ? start : end)
    }

    /// Plays the selection from its start, or pauses.
    private func togglePlaying() {
        if controller.isPlaying {
            controller.pause()
        } else {
            controller.seek(to: start)
            controller.play()
        }
    }

    /// Hands over the selection.
    private func finish() {
        let isWhole = start <= 0.01 && end >= length - 0.01
        done(isWhole ? nil : VideoRange(start: start, end: end))
        dismiss()
    }

    /// Draws the strip, one picture after the other.
    private func drawStrip() async {
        for index in 0 ..< Self.frames {
            let time = length * (Double(index) + 0.5) / Double(Self.frames)
            let data = await inspector.poster(of: source.url, name: source.name, at: time, maximumPixelSize: 160)
            guard !Task.isCancelled else { return }
            strip.append(data.flatMap(AttachmentTray.thumbnail) ?? strip.last ?? Image(systemName: "video"))
        }
    }
}

/// Opens Shorten video for the video of a draft: over the whole screen on iPhone, in a panel on
/// iPad and Mac. iPhone Duo has the whole screen in every pose, so the selection stays.
struct VideoTrimPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let model: MessengerModel
    /// The conversation.
    let peer: Data
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.isDuo) private var isDuo

    func body(content: Content) -> some View {
        #if os(iOS)
        let isWide = sizeClass == .regular && !isDuo
        content
            .sheet(isPresented: Binding(get: { isPresented && isWide }, set: { if !$0 { isPresented = false } })) { trim(isPanel: true) }
            .fullScreenCover(isPresented: Binding(get: { isPresented && !isWide }, set: { if !$0 { isPresented = false } })) {
                trim(isPanel: false).modifier(TestedDuoPoseFrame())
            }
        #else
        content.sheet(isPresented: $isPresented) { trim(isPanel: true) }
        #endif
    }

    /// The screen for the video as it is now.
    @ViewBuilder
    private func trim(isPanel: Bool) -> some View {
        if let draft = model.videoDraft(for: peer), let source = draft.source, let length = source.facts.duration, length > 0,
           let inspector = model.videoTools?.inspector {
            VideoTrimView(
                source: source, length: length, range: draft.range, inspector: inspector, isPanel: isPanel,
                removesMetadata: draft.removesMetadata
            ) { range in
                model.setVideoRange(range, for: peer)
            }
        }
    }
}

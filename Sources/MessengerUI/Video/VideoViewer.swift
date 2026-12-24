// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import ImageIO
import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// The controls and the player of videos (`mvp-video-chat-*`, `mvp-video-storage-*` and the iPad
// and Mac `video-player` boards).

/// "▶ 0:18" on a dark capsule, over a still picture.
struct VideoBadgeStyle: LabelStyle {
    /// The small symbol and the length.
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 9, weight: .bold))
            configuration.title.font(.caption.weight(.semibold)).monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.black.opacity(0.78), in: Capsule())
    }
}

/// Play or Pause, the position, Mute, and Captions or Full screen, white on black. It reads the
/// position itself, so nothing around it follows the clock.
struct VideoTransportBar: View {
    /// The video it controls.
    let playback: VideoPlayback
    /// Opens the player; nil in the player itself, which offers the captions instead.
    var expand: (() -> Void)?
    /// Whether the times sit beside the slider rather than below it (iPad and Mac).
    let isWide: Bool
    private var controller: VideoPlaybackController { .shared }

    var body: some View {
        HStack(spacing: isWide ? 10 : 4) {
            button(controller.isPlaying ? "Pause" : "Play", systemImage: controller.isPlaying ? "pause.fill" : "play.fill") {
                controller.load(playback, on: expand == nil ? .viewer : .inline)
                controller.toggle()
            }
            if isWide {
                time(controller.position)
                VideoPositionSlider(length: length)
                time(length)
            } else {
                VStack(spacing: 0) {
                    VideoPositionSlider(length: length)
                    HStack {
                        time(controller.position)
                        Spacer()
                        time(length)
                    }
                }
            }
            muteButton
            if let expand {
                button(Self.expandLabel, systemImage: "arrow.up.left.and.arrow.down.right", action: expand)
            } else if controller.hasCaptions {
                Button(action: controller.toggleCaptions) {
                    Image(systemName: controller.showsCaptions ? "captions.bubble.fill" : "captions.bubble")
                        .font(.system(size: 17))
                        .foregroundStyle(controller.showsCaptions ? .black : .white)
                        .frame(width: 40, height: 34)
                        .background(controller.showsCaptions ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Captions")
                .accessibilityValue(controller.showsCaptions ? "On" : "Off")
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, isWide ? 10 : 4)
        .frame(minHeight: 48)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        // The controls keep their size, as in the system's player; VoiceOver reads them.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// "Full screen", or "Open in window" on the Mac.
    static var expandLabel: String {
        #if os(macOS)
        "Open in window"
        #else
        "Full screen"
        #endif
    }

    /// The length of the video.
    private var length: Double {
        controller.duration > 0 ? controller.duration : playback.duration ?? 0
    }

    /// The speaker on iPhone, "Sound" or "Muted" on iPad and Mac.
    private var muteButton: some View {
        Button(action: controller.toggleMuted) {
            Group {
                if isWide {
                    Text(controller.isMuted ? "Muted" : "Sound")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                } else {
                    Image(systemName: controller.isMuted ? "speaker.slash" : "speaker.wave.2")
                        .font(.system(size: 16))
                }
            }
            .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(controller.isMuted ? "Unmute" : "Mute")
    }

    /// A time of the bar.
    private func time(_ seconds: Double) -> some View {
        Text(VideoText.clock(seconds))
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
    }

    /// A symbol of the bar with a 44 pt target.
    private func button(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// The slider of a video, for every place that has controls.
struct VideoPositionSlider: View {
    /// The length of the video in seconds.
    let length: Double
    /// The color of the knob and of the played part.
    var tint = Color.white
    private var controller: VideoPlaybackController { .shared }

    /// The diameter of the knob.
    private static let knob: CGFloat = 14

    /// The played part, from 0 to 1.
    private var share: CGFloat {
        CGFloat(min(max(controller.position / max(length, 0.1), 0), 1))
    }

    /// The position in the video, with a small round knob as in the design: the system's own knob
    /// would cover the times. It reads from left to right in every language, like the film strip.
    var body: some View {
        Slider(
            value: Binding(get: { min(controller.position, max(length, 0.1)) }, set: { controller.seek(to: $0) }),
            in: 0 ... max(length, 0.1)
        )
        .controlSize(.mini)
        .tint(tint)
        .sliderThumbVisibility(.hidden)
        .overlay {
            GeometryReader { proxy in
                Circle()
                    .fill(tint)
                    .frame(width: Self.knob, height: Self.knob)
                    .position(
                        x: Self.knob / 2 + max(0, proxy.size.width - Self.knob) * share,
                        y: proxy.size.height / 2
                    )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel("Video position")
        .accessibilityValue(VideoText.spokenPosition(controller.position, of: length))
        .accessibilityAdjustableAction { direction in
            controller.skip(direction == .increment ? 5 : -5)
        }
    }
}

/// The player: the whole picture on black, paused until Play unless it continues what already
/// plays in the bubble. Closing it from there returns the video, at its position. A seated iPhone Duo
/// shows the picture above the fold and the controls below it.
struct VideoViewer: View {
    let playback: VideoPlayback
    let model: MessengerModel
    /// Closes the player.
    let close: () -> Void
    /// Opens the message in its chat, from Shared in chat.
    var showInChat: (() -> Void)?
    @State private var cameFromBubble = false
    @State private var export: VideoExportRequest?
    @State private var poster: Image?
    @FocusState private var isFocused: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.duoSeating) private var duoSeating
    private var controller: VideoPlaybackController { .shared }

    var body: some View {
        VStack(spacing: 0) {
            if duoSeating == nil { bar }
            ZStack {
                Color.black
                if controller.failedID == playback.id {
                    Text(VideoText.unsupported)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                } else {
                    if !controller.hasStarted, let poster {
                        poster.resizable().scaledToFit()
                    }
                    if controller.shows(playback.id, on: .viewer) {
                        VideoSurfaceView()
                            .opacity(controller.hasStarted || poster == nil ? 1 : 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: controller.toggle)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(VideoText.spokenSummary(duration: playback.duration))
            .accessibilityAddTraits(.isImage)
            .overlay(alignment: .topLeading) {
                if duoSeating != nil { floatingClose }
            }
            if let duoSeating {
                DuoVideoControls(playback: playback, model: model, seating: duoSeating, export: { export = $0 }, showInChat: showInChat)
            } else {
                VideoTransportBar(playback: playback, isWide: isWide)
                    .padding(.horizontal, isWide ? 12 : 8)
                    .padding(.bottom, 8)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .modifier(VideoExporter(model: model, request: $export))
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat], action: handle)
        .onAppear {
            cameFromBubble = controller.currentID == playback.id
            controller.load(playback, on: .viewer)
            isFocused = true
        }
        .onDisappear {
            if cameFromBubble { controller.returnInline() } else { controller.stop(playback.id) }
        }
        .task { poster = await VideoPosterImage.load(playback, maxPixelSize: 2048) }
        .accessibilityAction(.escape, close)
    }

    /// iPad and Mac show the file name and the wide controls.
    private var isWide: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    /// Close over the picture of a seated iPhone Duo, which has no bar.
    private var floatingClose: some View {
        barButton("Close player", systemImage: "xmark", action: close)
            .foregroundStyle(.white)
            .background(.black.opacity(0.78), in: Circle())
            .padding(12)
    }

    /// Close, the title, and what can be done with the file.
    private var bar: some View {
        HStack(spacing: 4) {
            barButton("Close player", systemImage: "xmark", action: close)
                #if os(macOS)
                .keyboardShortcut(.cancelAction)
                #endif
            Text(isWide ? FileNameText.isolated(playback.name) : "Video")
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let showInChat {
                barButton("Show in chat", systemImage: "bubble.left", action: showInChat)
            }
            if let stored = playback.stored {
                barButton(Self.saveLabel, systemImage: "square.and.arrow.down") {
                    controller.pause()
                    export = VideoExportRequest(message: stored.message, attachment: stored.attachment, action: .choose)
                }
                barButton("Share video", systemImage: "square.and.arrow.up") {
                    controller.pause()
                    export = VideoExportRequest(message: stored.message, attachment: stored.attachment, action: .share)
                }
            }
            #if os(macOS)
            barButton("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                NSApp.keyWindow?.toggleFullScreen(nil)
            }
            #endif
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(minHeight: 52)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// "Save video", or "Save…" on the Mac.
    private static var saveLabel: String {
        #if os(macOS)
        AttachmentSaveText.save
        #else
        "Save video"
        #endif
    }

    /// A symbol of the top bar.
    private func barButton(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    /// Space plays or pauses, the arrows move by five seconds, Escape closes.
    private func handle(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .space where press.phase == .down: controller.toggle()
        case .leftArrow: controller.skip(-5)
        case .rightArrow: controller.skip(5)
        case .escape: close()
        default: return .ignored
        }
        return .handled
    }
}

/// Reads the still picture of a video.
enum VideoPosterImage {
    /// The still picture of a stored video or of a draft, decoded off the main thread.
    static func load(_ playback: VideoPlayback, maxPixelSize: Int) async -> Image? {
        if let data = playback.posterData {
            let decoded = await Task.detached(priority: .userInitiated) { () -> DecodedPhoto? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
                return DecodedPhoto(image: image)
            }.value
            return decoded.map { Image(decorative: $0.image, scale: 1) }
        }
        guard let url = playback.posterURL, let decoded = await PhotoDecoder.decode(url, maxPixelSize: maxPixelSize) else { return nil }
        return Image(decorative: decoded.image, scale: 1)
    }
}

extension View {
    /// Shows a video in the player: over the whole screen on iPhone and iPad, in a window of its
    /// own on the Mac.
    func videoPlayer(_ playback: Binding<VideoPlayback?>, model: MessengerModel, showInChat: ((UUID) -> Void)? = nil) -> some View {
        #if os(iOS)
        fullScreenCover(item: playback) { item in
            VideoViewer(playback: item, model: model, close: { playback.wrappedValue = nil }, showInChat: showInChat.flatMap { show in
                item.stored.map { stored in
                    {
                        playback.wrappedValue = nil
                        show(stored.message.id)
                    }
                }
            })
            .modifier(TestedDuoPoseFrame())
        }
        #else
        onChange(of: playback.wrappedValue?.id) { _, id in
            guard id != nil, let item = playback.wrappedValue else { return }
            playback.wrappedValue = nil
            VideoWindow.open(item, model: model, showInChat: showInChat)
        }
        #endif
    }
}

#if os(macOS)
/// The player's window on the Mac: one, sized to the video, black up to its title bar.
@MainActor
final class VideoWindow: NSObject, NSWindowDelegate {
    /// What tells the player's window from the main one.
    static let identifier = NSUserInterfaceItemIdentifier("maghop-video")
    /// The open window.
    private static var current: VideoWindow?
    private let window: NSWindow

    /// Whether a video is open in the window.
    static var isOpen: Bool { current != nil }

    /// Closes the window with the panel or the menu that is open on it, so that no video shows,
    /// plays or can be saved while the app is locked or covered.
    static func close() {
        guard let window = current?.window else { return }
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
        window.close()
    }

    /// Opens a video, in place of the one that is open.
    static func open(_ playback: VideoPlayback, model: MessengerModel, showInChat: ((UUID) -> Void)?) {
        current?.window.close()
        current = VideoWindow(playback, model: model, showInChat: showInChat)
    }

    /// Creates and shows the window.
    private init(_ playback: VideoPlayback, model: MessengerModel, showInChat: ((UUID) -> Void)?) {
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Self.size(playback.geometry)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
        )
        super.init()
        window.identifier = Self.identifier
        window.title = FileNameText.plain(playback.name)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .fullScreenPrimary
        window.minSize = CGSize(width: 480, height: 320)
        // The bar has its own Close; the window's buttons would lie over it.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        window.isMovableByWindowBackground = true
        window.delegate = self
        let jump = showInChat.flatMap { show in
            playback.stored.map { stored in
                { [weak window] in
                    window?.close()
                    show(stored.message.id)
                }
            }
        }
        window.contentView = NSHostingView(rootView: VideoViewer(
            playback: playback, model: model, close: { [weak window] in window?.close() }, showInChat: jump
        ).ignoresSafeArea())
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    /// The video at its own size, within 70% of the screen, with the bars.
    private static func size(_ geometry: PhotoGeometry?) -> CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let bars: CGFloat = 108
        let room = CGSize(width: screen.width * 0.7, height: screen.height * 0.7 - bars)
        let video = geometry.map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) } ?? CGSize(width: 1280, height: 720)
        let fitted = PhotoViewer.fit(video, in: room)
        return CGSize(width: max(480, fitted.width), height: max(320, fitted.height + bars))
    }

    /// Takes the view down, which stops the video or returns it to its bubble.
    func windowWillClose(_ notification: Notification) {
        window.contentView = nil
        if Self.current === self { Self.current = nil }
    }
}
#endif

/// A request to save or share a video.
struct VideoExportRequest: Identifiable, Equatable {
    /// What to do.
    enum Action {
        /// Ask where to save: the Save video sheet, or the save panel on the Mac.
        case choose
        /// Save to Files.
        case files
        /// Share.
        case share
    }

    /// A fresh id per request, so that the same action can be asked for twice.
    let id = UUID()
    /// The message of the video.
    let message: StoredMessage
    /// The video.
    let attachment: StoredAttachment
    /// What to do.
    let action: Action
}

/// Saves and shares videos for a screen, through the same exporter as files.
struct VideoExporter: ViewModifier {
    let model: MessengerModel
    /// Set by the screen to start; cleared once it is taken.
    @Binding var request: VideoExportRequest?
    @State private var file: AttachmentExportRequest?
    @State private var choosing: VideoExportRequest?
    /// What the sheet was closed for.
    @State private var next: VideoExportRequest.Action?

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, new in
                guard let new else { return }
                request = nil
                #if os(macOS)
                file = AttachmentExportRequest(message: new.message, attachment: new.attachment, action: new.action == .share ? .share : .save)
                #else
                if new.action == .choose { choosing = new } else { export(new, new.action) }
                #endif
            }
            .modifier(AttachmentExporter(model: model, request: $file))
            #if os(iOS)
            .sheet(item: $choosing) { [choosing] in
                // The system's picker opens once this sheet has gone.
                if let choosing, let next { export(choosing, next) }
                next = nil
            } content: { request in
                SaveVideoSheet(model: model, request: request) { action in
                    next = action
                    choosing = nil
                }
            }
            #endif
    }

    /// Opens the Files exporter or the share sheet.
    private func export(_ request: VideoExportRequest, _ action: VideoExportRequest.Action) {
        file = AttachmentExportRequest(message: request.message, attachment: request.attachment, action: action == .share ? .share : .save)
    }
}

#if os(iOS)
/// Save video (`mvp-video-storage-*`): the video with what goes along with it, then Save to
/// Photos, Save to Files and Share. Without access to Photos it offers Files and Settings.
struct SaveVideoSheet: View {
    let model: MessengerModel
    let request: VideoExportRequest
    /// Closes the sheet and opens the system's own screen; nil only closes.
    let finish: (VideoExportRequest.Action?) -> Void
    @State private var isDenied = false
    @State private var isSaving = false
    @State private var problem: String?
    @State private var poster: Image?
    /// The height of the content, which the sheet takes at normal text sizes.
    @State private var contentHeight: CGFloat = 380
    /// The common width of the symbols, which grow with the text.
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 26
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(isDenied ? "Photos access is off" : "Save video")
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        finish(nil)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                if isDenied { denied } else { choices }
            }
            .padding(20)
            .padding(.top, 4)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(MagHopSurface.group.ignoresSafeArea())
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(min(contentHeight + 12, 700)), .large])
        .presentationDragIndicator(.visible)
        .task {
            guard let url = model.posterURL(request.attachment, of: request.message),
                  let decoded = await PhotoDecoder.decode(url, maxPixelSize: 240) else { return }
            poster = Image(decorative: decoded.image, scale: 1)
        }
    }

    /// The video, the sentence about its metadata and the three ways out.
    @ViewBuilder
    private var choices: some View {
        HStack(spacing: 12) {
            VideoTile(poster: poster)
            VStack(alignment: .leading, spacing: 2) {
                Text(FileNameText.isolated(request.attachment.name))
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(AttachmentSizeText.item(request.attachment.size))
                    .font(.caption)
                    .magHopSupportingText()
            }
        }
        .accessibilityElement(children: .combine)
        Group {
            if let problem {
                Text(problem).foregroundStyle(MagHopTone.badText)
            } else {
                Text(VideoText.exportMetadata).magHopSupportingText()
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 0) {
            row("Save to Photos", systemImage: "photo", action: saveToPhotos)
                .disabled(isSaving)
            Divider()
            row("Save to Files", systemImage: "folder") { finish(.files) }
            Divider()
            row("Share", systemImage: "square.and.arrow.up") { finish(.share) }
        }
    }

    /// What to do without access to Photos.
    @ViewBuilder
    private var denied: some View {
        Text("Allow MagHop to add videos to Photos in Settings, or save this video to Files.")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        MagHopPrimaryButton(title: "Save to Files") { finish(.files) }
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(MagHopThemedStyle.accent)
        .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
        .buttonStyle(.plain)
    }

    /// One way out.
    private func row(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(width: symbolWidth)
                    .accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Adds the checked file, as it is, to the photo library.
    private func saveToPhotos() {
        guard model.hasLocalCopy(request.attachment, of: request.message),
              let url = model.attachmentURL(request.attachment, of: request.message) else {
            problem = VideoText.missing
            return
        }
        isSaving = true
        Task {
            switch await PhotoLibrarySaver.saveVideo(url, name: request.attachment.name) {
            case .saved:
                AccessibilityNotification.Announcement("Video saved").post()
                finish(nil)
            case .denied:
                isDenied = true
            case .failed:
                problem = "Couldn’t save the file."
            }
            isSaving = false
        }
    }
}
#endif

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import MessengerCore
import SwiftUI
import UniformTypeIdentifiers

/// One video to play: of a message, or of a draft before it is sent.
struct VideoPlayback: Identifiable {
    /// The attachment, or the draft's video.
    let id: UUID
    /// The local file. It may have no extension.
    let url: URL
    /// Its name.
    let name: String
    /// The length, when known.
    let duration: Double?
    /// The upright size, when known.
    let geometry: PhotoGeometry?
    /// The part to play; nil for all of it.
    var range: VideoRange?
    /// The file with its still picture, for a stored video.
    var posterURL: URL?
    /// Its still picture, for a draft.
    var posterData: Data?
    /// The message and its record, which can be saved and shared; nil for a draft and for a message
    /// that is still being prepared.
    var stored: (message: StoredMessage, attachment: StoredAttachment)?

    /// A checked video of a message, whose copy is on this device; nil otherwise.
    @MainActor
    init?(_ attachment: StoredAttachment, of message: StoredMessage, model: MessengerModel) {
        // One that is still being prepared shows what was chosen, or the prepared copy.
        let isPending = message.isAwaitingPreparation
        guard attachment.video == .playable, isPending || model.hasLocalCopy(attachment, of: message),
              let url = model.displayURL(attachment, of: message) else { return nil }
        id = attachment.id
        self.url = url
        name = attachment.name
        duration = attachment.duration
        geometry = attachment.geometry
        range = model.displayRange(attachment, of: message)
        let poster = model.posterURL(attachment, of: message)
        // It may still be drawn; the bubble comes back for it.
        posterURL = isPending && poster.map({ FileManager.default.fileExists(atPath: $0.path) }) != true ? nil : poster
        stored = isPending ? nil : (message, attachment)
    }

    /// The whole chosen file, for Shorten video.
    init(_ source: VideoSource) {
        id = source.id
        url = source.url
        name = source.name
        duration = source.facts.duration
        geometry = source.facts.geometry
    }

    /// The video of a draft: the file to send once it is ready, else the selected part of the
    /// chosen one. Nil while that is still copied.
    init?(_ draft: VideoDraft) {
        guard let source = draft.source else { return nil }
        id = draft.id
        name = draft.name
        duration = draft.duration
        posterData = draft.poster
        if let prepared = draft.prepared {
            url = prepared.url
            geometry = prepared.facts.geometry
        } else {
            url = source.url
            geometry = source.facts.geometry
            range = draft.range
        }
    }
}

/// Plays one video at a time, inline or in the player (`mvp-video-chat-*` boards). It keeps the
/// position, the sound and the captions when the video moves between the two. Nothing plays before
/// the person presses Play, and it never starts again by itself.
@MainActor
@Observable
final class VideoPlaybackController {
    /// The controller of the app.
    static let shared = VideoPlaybackController()

    /// Where the current video shows.
    enum Surface {
        /// In its bubble.
        case inline
        /// In the player.
        case viewer
    }

    /// The video that is playing or paused; nil when none is loaded.
    private(set) var currentID: UUID?
    /// Where it shows. Only that place draws the moving picture.
    private(set) var surface = Surface.inline
    /// Whether it plays.
    private(set) var isPlaying = false
    /// Whether it was started once, so that the picture replaces the still one.
    private(set) var hasStarted = false
    /// The position in seconds from the start of the played part.
    private(set) var position: Double = 0
    /// Its length in seconds; 0 while unknown.
    private(set) var duration: Double = 0
    /// Whether the sound is off.
    private(set) var isMuted = false
    /// Whether the file has captions.
    private(set) var hasCaptions = false
    /// Whether they show.
    private(set) var showsCaptions = false
    /// The video that did not play.
    private(set) var failedID: UUID?

    /// The system player, which the picture views draw.
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var start: Double = 0
    /// Counts what was loaded, so that a file that opens late is told from the current one.
    @ObservationIgnored private var loadCount = 0
    @ObservationIgnored private var captions: (group: AVMediaSelectionGroup, option: AVMediaSelectionOption)?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var notifications: [any NSObjectProtocol] = []
    @ObservationIgnored private var itemNotification: (any NSObjectProtocol)?
    @ObservationIgnored private var timeObserver: Any?
    /// The seek under way; older ones no longer move the position.
    @ObservationIgnored private var seekCount = 0
    @ObservationIgnored private var isSeeking = false

    /// Sets up the player and what pauses it.
    private init() {
        player.allowsExternalPlayback = false
        player.appliesMediaSelectionCriteriaAutomatically = false
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 5), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.follow(time.seconds) }
        }
        observations.append(player.observe(\.timeControlStatus) { [weak self] player, _ in
            let paused = player.timeControlStatus == .paused
            Task { @MainActor in
                // The system paused it, for example when headphones were removed.
                guard paused, let self, self.isPlaying, self.player.currentItem != nil else { return }
                if self.player.timeControlStatus == .paused { self.isPlaying = false }
            }
        })
        #if os(iOS)
        for name in [AVAudioSession.interruptionNotification, UIApplication.didEnterBackgroundNotification] {
            notifications.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pause() }
            })
        }
        #endif
    }

    /// Whether `id` is loaded and shows on `surface`.
    func shows(_ id: UUID, on surface: Surface) -> Bool {
        currentID == id && self.surface == surface
    }

    /// Loads a video, paused at its start. One that is loaded already keeps its position.
    func load(_ playback: VideoPlayback, on surface: Surface) {
        self.surface = surface
        guard currentID != playback.id else { return }
        unload()
        failedID = nil
        currentID = playback.id
        start = playback.range?.start ?? 0
        duration = playback.duration ?? 0
        loadCount += 1
        let (count, url, end) = (loadCount, playback.url, playback.range?.end)
        Task { [weak self] in
            let asset = await Self.open(url)
            guard let self, self.loadCount == count, self.currentID == playback.id else { return }
            self.show(asset, until: end, of: playback.id)
        }
    }

    /// Opens a file off the main thread, as its index is read for that. It was checked by its content
    /// and may point to nothing outside itself.
    @concurrent
    private static func open(_ url: URL) async -> AVURLAsset {
        VideoInspector.asset(for: url)
    }

    /// Gives the opened file to the player, which goes on from where the controls stand by now.
    private func show(_ asset: AVURLAsset, until end: Double?, of id: UUID) {
        let item = AVPlayerItem(asset: asset)
        if let end {
            item.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
        }
        observations.append(item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in self?.fail(id) }
        })
        itemNotification = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(id) }
        }
        player.isMuted = isMuted
        player.replaceCurrentItem(with: item)
        if start + position > 0 { seek(to: position) }
        if isPlaying { player.play() }
        Task { [weak self] in
            guard let group = try? await asset.loadMediaSelectionGroup(for: .legible) else { return }
            guard let self, self.currentID == id else { return }
            let options = AVMediaSelectionGroup.mediaSelectionOptions(from: group.options, with: .current)
            guard let option = options.first ?? group.defaultOption ?? group.options.first else { return }
            self.captions = (group, option)
            self.hasCaptions = true
            self.player.currentItem?.select(self.showsCaptions ? option : nil, in: group)
        }
    }

    /// Plays the loaded video with its sound; any voice note or audio file pauses.
    func play() {
        guard let currentID, failedID != currentID else { return }
        if let key = VoiceNotePlayer.shared.currentKey { VoiceNotePlayer.shared.pause(key: key) }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord { try? session.setCategory(.playback, mode: .moviePlayback) }
        try? session.setActive(true)
        #endif
        hasStarted = true
        isPlaying = true
        // A file that is still being opened starts as soon as it is there.
        if player.currentItem != nil { player.play() }
    }

    /// Pauses, keeping the position.
    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        player.pause()
    }

    /// Pauses `id` when it is the current video and shows on `surface`.
    func pause(_ id: UUID, on surface: Surface) {
        if shows(id, on: surface) { pause() }
    }

    /// Play or Pause.
    func toggle() {
        isPlaying ? pause() : play()
    }

    /// Moves to a position in seconds. The newest call wins, so a drag stays under the finger.
    func seek(to seconds: Double) {
        guard currentID != nil, seconds.isFinite else { return }
        let target = min(max(0, seconds), duration > 0 ? duration : .greatestFiniteMagnitude)
        position = target
        seekCount += 1
        isSeeking = true
        let count = seekCount
        let tolerance = CMTime(value: 1, timescale: 20)
        player.seek(to: CMTime(seconds: start + target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                if self?.seekCount == count { self?.isSeeking = false }
            }
        }
    }

    /// Moves by some seconds, forward or back.
    func skip(_ seconds: Double) {
        seek(to: position + seconds)
    }

    /// Mute or Unmute; the next videos keep it.
    func toggleMuted() {
        isMuted.toggle()
        player.isMuted = isMuted
    }

    /// Shows or hides the captions of the file.
    func toggleCaptions() {
        guard let captions else { return }
        showsCaptions.toggle()
        player.currentItem?.select(showsCaptions ? captions.option : nil, in: captions.group)
    }

    /// Hands the current video back to its bubble, paused or playing as it is.
    func returnInline() {
        surface = .inline
    }

    /// Stops and unloads the video, when it is still `id`.
    func stop(_ id: UUID) {
        if currentID == id { unload() }
    }

    // MARK: Private

    /// Unloads the current video and lets other audio go on.
    private func unload() {
        guard currentID != nil else { return }
        player.pause()
        player.replaceCurrentItem(with: nil)
        observations.removeLast(max(0, observations.count - 1))
        if let itemNotification { NotificationCenter.default.removeObserver(itemNotification) }
        itemNotification = nil
        currentID = nil
        isPlaying = false
        hasStarted = false
        position = 0
        duration = 0
        captions = nil
        hasCaptions = false
        isSeeking = false
        #if os(iOS)
        if !VoiceNotePlayer.shared.isPlaying, AVAudioSession.sharedInstance().category == .playback {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
    }

    /// Follows the player's clock, except while a seek is under way.
    private func follow(_ seconds: Double) {
        guard isPlaying, !isSeeking, seconds.isFinite else { return }
        position = max(0, seconds - start)
        if duration == 0, let length = player.currentItem?.duration.seconds, length.isFinite { duration = length }
    }

    /// Rewinds at the end.
    private func finish(_ id: UUID) {
        guard currentID == id else { return }
        isPlaying = false
        seek(to: 0)
    }

    /// Notes that the video does not play.
    private func fail(_ id: UUID) {
        guard currentID == id else { return }
        unload()
        failedID = id
        AccessibilityNotification.Announcement(VideoText.unsupported).post()
    }
}

/// The moving picture of the current video, fitted whole.
struct VideoSurfaceView: View {
    var body: some View {
        VideoLayerView(player: VideoPlaybackController.shared.player)
            .accessibilityHidden(true)
    }
}

#if os(iOS)
/// A view drawn by the system's player layer.
private struct VideoLayerView: UIViewRepresentable {
    let player: AVPlayer

    /// The layer's own view.
    final class LayerView: UIView {
        /// The player layer.
        override static var layerClass: AnyClass { AVPlayerLayer.self }
    }

    /// Makes the view with the player.
    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        let layer = view.layer as? AVPlayerLayer
        layer?.videoGravity = .resizeAspect
        layer?.player = player
        return view
    }

    /// Nothing changes later.
    func updateUIView(_ view: LayerView, context: Context) {}

    /// Lets go of the player, which another view may draw by now.
    static func dismantleUIView(_ view: LayerView, coordinator: ()) {
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}
#else
/// A view drawn by the system's player layer.
private struct VideoLayerView: NSViewRepresentable {
    let player: AVPlayer

    /// Makes the view with the player.
    func makeNSView(context: Context) -> NSView {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    /// Nothing changes later.
    func updateNSView(_ view: NSView, context: Context) {}

    /// Lets go of the player, which another view may draw by now.
    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}
#endif

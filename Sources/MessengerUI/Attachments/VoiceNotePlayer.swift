// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import MessengerCore
import Observation
import RNSKit
import SwiftUI

/// The one voice note player of the app: starting a note stops any other, and every bubble
/// and the recorder's review read their state from here (`mvp-attachment-voice-*`, Playback).
///
/// Ogg Opus is decoded with `OpusVoiceCodec` off the main actor and played from 16-bit WAV
/// with `AVAudioPlayer`, which provides pause, seek and a pitch-preserving rate. VoiceOver
/// hears playback changes once ("Playing.", "Paused.", "Playback finished."), never the
/// passing seconds.
///
/// With Skip pause at the start on (RM-086), a received note starts at the end of its opening
/// silence, found in the decoded samples (`OpeningSilence`); the file is never rewritten.
/// Positions are then playable seconds from zero (`VoicePlaybackRange`), and the range of a
/// loaded note stays until it is unloaded, so turning the setting off applies on the next
/// play. Chat bubbles play at the saved speed (RM-087); the recorder's review plays at 1×.
@MainActor
@Observable
final class VoiceNotePlayer: NSObject {
    /// The shared player.
    static let shared = VoiceNotePlayer()

    /// The note that is playing or paused, by key; nil when none is loaded.
    private(set) var currentKey: String?
    /// Whether the current note is playing.
    private(set) var isPlaying = false
    /// The position of the current note in playable seconds (from the start of its range).
    private(set) var position: TimeInterval = 0
    /// The playable range of the current note, while one is loaded.
    private(set) var currentRange: VoicePlaybackRange?
    /// The key of a note being decoded for its first play.
    private(set) var loadingKey: String?
    /// The key of a note whose bytes did not decode.
    private(set) var failedKey: String?
    /// Waveform levels of decoded notes, by key.
    private(set) var levels: [String: [Float]] = [:]
    /// Durations of decoded notes, by key.
    private(set) var durations: [String: TimeInterval] = [:]
    /// Seconds of opening silence that playback may skip, by key (0 when none).
    private(set) var leads: [String: TimeInterval] = [:]
    /// The measured opening silence before the first sound, by key; nil when the start was
    /// silent, uncertain or too short.
    @ObservationIgnored private var openingLeads: [String: TimeInterval?] = [:]
    /// Waveform levels of the playable part of decoded notes whose opening is skipped, by key.
    private(set) var playableLevels: [String: [Float]] = [:]

    /// The player of the current note.
    @ObservationIgnored private var player: AVAudioPlayer?
    /// Decoded audio of recently played notes, so that a replay does not decode again.
    @ObservationIgnored private var decoded: [String: Data] = [:]
    /// Keys of `decoded`, oldest first.
    @ObservationIgnored private var decodedOrder: [String] = []
    /// The type identifier handed to the system player for decoded audio that is not WAV
    /// (verified audio file attachments), by key.
    @ObservationIgnored private var typeHints: [String: String] = [:]
    /// The mode and size of the note being started, for the failure line.
    @ObservationIgnored private var currentDetail = ""
    /// What VoiceOver hears when the note being started can't be played.
    @ObservationIgnored private var currentFailureAnnouncement = ""
    /// The last note whose failure was logged, so that repeated taps log it once.
    @ObservationIgnored private var reportedKey: String?
    /// The task that moves `position` while playing.
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// Whether the current note skips its opening silence (decided when it loads).
    @ObservationIgnored private var currentSkips = false
    /// Whether the current note is a received chat note (for the opening pause suggestion).
    @ObservationIgnored private var currentReceived = false
    /// Whether the current note plays at the saved speed (bubbles) or at 1× (review).
    @ObservationIgnored private var currentFollowsSpeed = false
    /// The device's voice note preferences.
    @ObservationIgnored var preferences: VoiceNotePreferences = .shared
    /// How many decoded notes stay in memory.
    private static let cacheLimit = 6
    /// Writes one line to the activity log when a note can't be played, so that the owner
    /// can share the audio mode, size and reason; nil writes nothing.
    @ObservationIgnored var report: (@MainActor (String) -> Void)?

    /// Why a note did not play.
    enum Failure: Error, Equatable, Sendable {
        /// The local copy is gone.
        case missingFile
        /// The bytes did not decode.
        case decode(String)
        /// The system player refused the decoded audio.
        case player(String)

        /// The reason as the activity log shows it.
        var text: String {
            switch self {
            case .missingFile: "local copy missing"
            case .decode(let error): "decode failed (\(error))"
            case .player(let error): "player failed (\(error))"
            }
        }
    }

    /// The position of a note: the live one for the current note, 0 otherwise.
    func position(of key: String) -> TimeInterval {
        key == currentKey ? position : 0
    }

    /// Whether `key` is the note that is playing.
    func isPlaying(_ key: String) -> Bool {
        isPlaying && currentKey == key
    }

    /// The playable range of a note: the loaded range for the current note, else the one the
    /// next play would use; nil before the note is decoded.
    ///
    /// - Parameters:
    ///   - key: The note.
    ///   - received: Whether it is a received note, whose opening pause may be skipped.
    func range(of key: String, received: Bool) -> VoicePlaybackRange? {
        // A playing note keeps its range; a loaded note that is paused or finished follows
        // the setting, which applies when it plays again.
        if key == currentKey, let currentRange {
            guard !isPlaying, let player else { return currentRange }
            return currentRange.replacing(offset: offset(of: key, received: received), atPlayerTime: player.currentTime).range
        }
        guard let full = durations[key] else { return nil }
        return VoicePlaybackRange(offset: skips(received: received) ? leads[key] ?? 0 : 0, fullDuration: full)
    }

    /// The waveform of a note over its playable range; nil before it is decoded.
    func bars(of key: String, received: Bool) -> [Float]? {
        let offset = range(of: key, received: received)?.offset ?? 0
        return offset > 0 ? playableLevels[key] ?? levels[key] : levels[key]
    }

    /// The offset a note would start at now.
    private func offset(of key: String, received: Bool) -> TimeInterval {
        skips(received: received) ? leads[key] ?? 0 : 0
    }

    /// Whether a note's opening silence is skipped now.
    private func skips(received: Bool) -> Bool {
        received && preferences.skipsOpeningPause
    }

    /// The rate of the current note.
    private var currentRate: Float {
        currentFollowsSpeed ? Float(preferences.speed.rawValue) : 1
    }

    /// Changes the saved speed and applies it at once to the current chat note, keeping its
    /// position and play or pause state (RM-087).
    func setSpeed(_ speed: VoicePlaybackSpeed) {
        preferences.setSpeed(speed)
        if currentFollowsSpeed, let player {
            player.rate = currentRate
        }
    }

    /// Plays or pauses a note. Starting a note stops any other one.
    ///
    /// - Parameters:
    ///   - key: A stable identity of the note (the attachment id, or the take under review).
    ///   - detail: The audio mode and size for the activity log line written on failure.
    ///   - received: Whether it is a received note, whose opening pause may be skipped.
    ///   - followsSpeed: Whether it plays at the saved speed (chat bubbles) or at 1× (review).
    ///   - data: Reads the Ogg Opus bytes; nil when the local copy is gone.
    ///   - decoder: Turns the bytes into playable audio off the main actor; nil decodes Ogg
    ///     Opus. Audio file attachments pass their own (`AudioFileBubbleContent`).
    ///   - failureAnnouncement: What VoiceOver hears when it can't be played.
    func toggle(
        key: String, detail: String = "", received: Bool = false, followsSpeed: Bool = false,
        data: @escaping @MainActor () -> Data?, decoder: Decoder? = nil,
        failureAnnouncement: String = "This voice note can’t be played."
    ) {
        currentDetail = detail
        currentFailureAnnouncement = failureAnnouncement
        if currentKey == key, let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
                stopTicker()
                position = currentRange?.position(forPlayerTime: player.currentTime) ?? player.currentTime
                announce("Paused.")
            } else {
                // Skip pause at the start may have changed since this note was loaded (it
                // stays loaded after it finishes): apply it on this play.
                currentSkips = skips(received: received)
                if let currentRange {
                    let next = currentRange.replacing(offset: offset(of: key, received: received), atPlayerTime: player.currentTime)
                    self.currentRange = next.range
                    player.currentTime = next.playerTime
                    position = next.range.position(forPlayerTime: next.playerTime)
                }
                start(player)
                announce("Playing.")
            }
            return
        }
        stop()
        currentKey = key
        position = 0
        failedKey = nil
        currentSkips = skips(received: received)
        currentReceived = received
        currentFollowsSpeed = followsSpeed
        if let wav = decoded[key] {
            play(wav, key: key, from: 0)
            return
        }
        guard let bytes = data() else {
            fail(key, .missingFile)
            return
        }
        loadingKey = key
        let decode: Decoder = decoder ?? { await Self.decode($0) }
        Task {
            let outcome = await decode(bytes)
            guard self.currentKey == key else { return }
            self.loadingKey = nil
            let decoded: Decoded
            switch outcome {
            case .success(let value):
                decoded = value
            case .failure(let failure):
                self.fail(key, failure)
                return
            }
            self.remember(key: key, decoded)
            self.play(decoded.wav, key: key, from: self.position)
        }
    }

    /// Seeks a note, in playable seconds. A note that is not current only keeps the position
    /// after it starts. A drag cannot enter a skipped opening.
    func seek(key: String, to time: TimeInterval) {
        guard currentKey == key else { return }
        let target = max(0, time)
        if let player, let currentRange {
            player.currentTime = min(currentRange.playerTime(for: target), player.duration)
            position = currentRange.position(forPlayerTime: player.currentTime)
        } else {
            position = target
        }
    }

    /// Prepares the waveform of a note without playing it.
    func prepareLevels(key: String, data: @escaping @MainActor () -> Data?) {
        guard levels[key] == nil, let bytes = data() else { return }
        Task {
            guard case .success(let result) = await Self.decode(bytes) else { return }
            self.remember(key: key, result)
        }
    }

    /// Stops and unloads the current note.
    func stop() {
        player?.stop()
        player = nil
        stopTicker()
        isPlaying = false
        currentKey = nil
        currentRange = nil
        loadingKey = nil
        position = 0
        deactivateSession()
    }

    /// Pauses `key` if it is playing, keeping its position (the message menu of an audio
    /// file, `mvp-audio-files-*`). VoiceOver hears nothing: the menu opening is the feedback.
    func pause(key: String) {
        guard currentKey == key, let player, player.isPlaying else { return }
        player.pause()
        isPlaying = false
        stopTicker()
        position = currentRange?.position(forPlayerTime: player.currentTime) ?? player.currentTime
    }

    /// Stops the note `key` if it is the current one.
    func stop(key: String) {
        if currentKey == key {
            stop()
        }
    }

    // MARK: - Private

    /// Starts `wav` at `time`.
    private func play(_ wav: Data, key: String, from time: TimeInterval) {
        do {
            activateSession()
            let player = try typeHints[key].map { try AVAudioPlayer(data: wav, fileTypeHint: $0) } ?? AVAudioPlayer(data: wav)
            player.delegate = self
            // The rate must be enabled before the player is prepared; it keeps the pitch.
            player.enableRate = true
            player.prepareToPlay()
            let range = VoicePlaybackRange(offset: currentSkips ? leads[key] ?? 0 : 0, fullDuration: player.duration)
            currentRange = range
            player.rate = currentRate
            player.currentTime = range.playerTime(for: time)
            position = range.position(forPlayerTime: player.currentTime)
            self.player = player
            start(player)
            announce("Playing.")
            if currentReceived, let lead = openingLeads[key] {
                // A received note with a long opening silence offers the suggestion once.
                preferences.noteReceivedPlay(lead: lead)
            }
        } catch {
            fail(key, .player(String(describing: error)))
        }
    }

    /// Resumes `player` and the position updates.
    private func start(_ player: AVAudioPlayer) {
        VideoPlaybackController.shared.pause()
        activateSession()
        player.play()
        isPlaying = true
        stopTicker()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, let player = self.player else { return }
                self.position = self.currentRange?.position(forPlayerTime: player.currentTime) ?? player.currentTime
            }
        }
    }

    /// Stops the position updates.
    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    /// Marks `key` as undecodable and logs why, once per note.
    private func fail(_ key: String, _ failure: Failure) {
        stop()
        if failedKey != key || reportedKey != key {
            report?(Self.failureLine(detail: currentDetail, failure: failure))
            reportedKey = key
        }
        failedKey = key
        announce(currentFailureAnnouncement.isEmpty ? "This voice note can’t be played." : currentFailureAnnouncement)
    }

    /// The activity log line of a note that did not play: "VOICE NOTE not played: Opus
    /// (mode 0x10) 6267 B: decode failed (conversionFailed)".
    nonisolated static func failureLine(detail: String, failure: Failure) -> String {
        "VOICE NOTE not played: " + (detail.isEmpty ? "" : detail + ": ") + failure.text
    }

    /// The mode and size of a note for the failure line: "Opus (mode 0x10) 6267 B".
    nonisolated static func detail(mode: UInt8, size: Int) -> String {
        "\(LXMFAudioMode.name(mode)) (mode 0x" + String(format: "%02x", mode) + ") \(size) B"
    }

    /// Keeps the decoded audio of a note, dropping the oldest beyond the cache limit.
    private func remember(key: String, _ result: Decoded) {
        levels[key] = result.levels
        playableLevels[key] = result.playableLevels
        durations[key] = result.duration
        leads[key] = result.lead
        openingLeads[key] = .some(result.openingLead)
        decoded[key] = result.wav
        typeHints[key] = result.fileTypeHint
        decodedOrder.removeAll { $0 == key }
        decodedOrder.append(key)
        while decodedOrder.count > Self.cacheLimit {
            let oldest = decodedOrder.removeFirst()
            decoded[oldest] = nil
            typeHints[oldest] = nil
        }
    }

    /// Posts one VoiceOver announcement.
    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    /// A decoded note: the WAV, the waveforms of the whole note and of its playable part,
    /// the duration and the opening silence that playback may skip.
    struct Decoded: Sendable {
        /// The whole note as 16-bit WAV.
        let wav: Data
        /// Waveform of the whole note.
        let levels: [Float]
        /// Waveform after the opening silence.
        let playableLevels: [Float]
        /// The whole duration in seconds.
        let duration: TimeInterval
        /// Seconds of opening silence that may be skipped (0 when none).
        let lead: TimeInterval
        /// The measured opening silence before the first sound, if any.
        let openingLead: TimeInterval?
        /// The type identifier of `wav` when it is not WAV (an audio file played as it is).
        var fileTypeHint: String? = nil
    }

    /// Turns encoded bytes into playable audio, off the main actor.
    typealias Decoder = @Sendable (Data) async -> Result<Decoded, Failure>

    /// Decodes Ogg Opus to WAV, waveform levels, duration and opening silence, off the main
    /// actor.
    nonisolated private static func decode(_ data: Data) async -> Result<Decoded, Failure> {
        await Task.detached(priority: .userInitiated) {
            let samples: [Float]
            do {
                samples = try OpusVoiceCodec.decode(data)
            } catch {
                return .failure(.decode(String(describing: error)))
            }
            guard !samples.isEmpty else { return .failure(.decode("no samples")) }
            let levels = VoiceWaveform.bars(fromLevels: OpusVoiceCodec.levels(samples, count: VoiceWaveform.barCount))
            let opening = OpeningSilence.analyze(samples, sampleRate: OpusVoiceCodec.sampleRate)
            let playable = opening.trimSamples > 0
                ? VoiceWaveform.bars(fromLevels: OpusVoiceCodec.levels(opening.trimmed(samples), count: VoiceWaveform.barCount))
                : levels
            return .success(Decoded(
                wav: OpusVoiceCodec.wav(samples), levels: levels, playableLevels: playable,
                duration: Double(samples.count) / OpusVoiceCodec.sampleRate, lead: opening.trim,
                openingLead: opening.lead
            ))
        }.value
    }

    /// Routes playback to the speaker, ducking nothing else for longer than the note.
    private func activateSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try? session.setCategory(.playback, mode: .spokenAudio)
        }
        try? session.setActive(true)
        #endif
    }

    /// Lets other audio resume.
    private func deactivateSession() {
        #if os(iOS)
        if AVAudioSession.sharedInstance().category == .playback {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
    }
}

extension VoiceNotePlayer: AVAudioPlayerDelegate {
    /// Rewinds the note when it ends.
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            guard let current = self.player, ObjectIdentifier(current) == finished else { return }
            // Replay starts at the playable start, after any skipped opening.
            self.player?.currentTime = self.currentRange?.offset ?? 0
            self.stopTicker()
            self.isPlaying = false
            self.position = 0
            self.announce("Playback finished.")
        }
    }
}

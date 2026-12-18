// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// The opening pause of a voice note (RM-086): how long the take stays quiet before the
/// first reliable sound, measured on the device from sound levels only (no speech
/// recognition), and how much of it may be cut.
///
/// The take is read in short blocks of `blockDuration`. The noise floor is a low percentile
/// of the block levels and the peak is the loudest stretch of `sustainBlocks` blocks. A take
/// whose peak stays below `silentPeak` is silent; one whose peak stands less than
/// `minimumContrast` above the floor is uncertain. Otherwise the first sound is the first
/// block above the threshold (`floorRise` above the floor, never below `thresholdFloor`) that
/// starts a stretch where `sustainNeeded` of `sustainBlocks` blocks are above it, so that a
/// single click does not count. `margin` is kept before it. Only the prefix is ever cut: every
/// later pause and the tail stay. Silent, uncertain and too-short takes are kept whole.
public struct OpeningSilence: Equatable, Sendable {
    /// What the analysis found.
    public enum Outcome: Equatable, Sendable {
        /// Sound starts `lead` seconds into the take.
        case sound(lead: TimeInterval)
        /// The take holds no sound above `silentPeak`.
        case silent
        /// Sound and noise could not be told apart reliably.
        case uncertain
        /// The take is shorter than the recorder minimum.
        case tooShort
    }

    /// Length of one measured block.
    public static let blockDuration: TimeInterval = 0.02
    /// Sound kept before the first reliable sound.
    public static let margin: TimeInterval = 0.2
    /// A measured lead above this counts toward the one-time suggestion.
    public static let suggestionThreshold: TimeInterval = 1.0
    /// A cut shorter than this is not worth making.
    public static let minimumTrim: TimeInterval = 0.1
    /// The share of blocks below which the noise floor sits (a percentile, 0 to 1).
    public static let floorPercentile = 0.1
    /// How far above the floor a block must rise to count as sound, in dB.
    public static let floorRise: Float = 12
    /// The lowest threshold, in dBFS, so that a very clean floor does not make hiss count.
    public static let thresholdFloor: Float = -55
    /// How far the peak must stand above the floor for a reliable decision, in dB.
    public static let minimumContrast: Float = 18
    /// A take whose peak stays below this, in dBFS, is silent.
    public static let silentPeak: Float = -50
    /// The stretch, in blocks, that confirms the first sound (100 ms).
    public static let sustainBlocks = 5
    /// How many blocks of the stretch must be above the threshold.
    public static let sustainNeeded = 4

    /// What the analysis found.
    public let outcome: Outcome
    /// Samples to remove from the start; 0 keeps the take whole.
    public let trimSamples: Int
    /// The sample rate of the analysed samples.
    public let sampleRate: Double

    /// The measured lead before the first sound, before the margin is subtracted; nil when no
    /// reliable sound was found.
    public var lead: TimeInterval? {
        if case .sound(let lead) = outcome { return lead }
        return nil
    }

    /// Seconds removed from the start; 0 keeps the take whole.
    public var trim: TimeInterval {
        sampleRate > 0 ? Double(trimSamples) / sampleRate : 0
    }

    /// Whether the lead is long enough to count toward the suggestion.
    public var countsTowardSuggestion: Bool {
        (lead ?? 0) > Self.suggestionThreshold
    }

    /// Analyses `samples`.
    ///
    /// - Parameters:
    ///   - samples: Mono samples of the complete take, before compression.
    ///   - sampleRate: Their sample rate.
    ///   - minimumDuration: The shortest take that may remain after a cut.
    /// - Returns: The outcome and the samples to cut.
    public static func analyze(
        _ samples: [Float], sampleRate: Double, minimumDuration: TimeInterval = VoiceRecorderFlow.minimumDuration
    ) -> OpeningSilence {
        let block = Int(blockDuration * sampleRate)
        guard sampleRate > 0, block > 0, Double(samples.count) / sampleRate >= minimumDuration,
              samples.count >= block * sustainBlocks else {
            return OpeningSilence(outcome: .tooShort, trimSamples: 0, sampleRate: sampleRate)
        }
        let levels = blockLevels(samples, block: block)
        let sorted = levels.sorted()
        let floor = sorted[min(sorted.count - 1, Int(Double(sorted.count) * floorPercentile))]
        let peak = sustainedPeak(levels)
        if peak < silentPeak {
            return OpeningSilence(outcome: .silent, trimSamples: 0, sampleRate: sampleRate)
        }
        guard peak - floor >= minimumContrast else {
            return OpeningSilence(outcome: .uncertain, trimSamples: 0, sampleRate: sampleRate)
        }
        let threshold = max(floor + floorRise, thresholdFloor)
        guard let onset = firstSound(levels, threshold: threshold) else {
            return OpeningSilence(outcome: .uncertain, trimSamples: 0, sampleRate: sampleRate)
        }
        let onsetSample = onset * block
        let lead = Double(onsetSample) / sampleRate
        var trim = max(0, onsetSample - Int(margin * sampleRate))
        if Double(trim) / sampleRate < minimumTrim || Double(samples.count - trim) / sampleRate < minimumDuration {
            trim = 0
        }
        return OpeningSilence(outcome: .sound(lead: lead), trimSamples: trim, sampleRate: sampleRate)
    }

    /// The samples that remain after the cut.
    public func trimmed(_ samples: [Float]) -> [Float] {
        guard trimSamples > 0, trimSamples < samples.count else { return samples }
        return Array(samples[trimSamples...])
    }

    /// The level of each whole block in dBFS (mean power; digital silence is -120).
    private static func blockLevels(_ samples: [Float], block: Int) -> [Float] {
        let count = samples.count / block
        var levels = [Float](repeating: -120, count: count)
        samples.withUnsafeBufferPointer { buffer in
            for index in 0 ..< count {
                var power: Float = 0
                let start = index * block
                for sample in buffer[start ..< start + block] {
                    power += sample * sample
                }
                power /= Float(block)
                levels[index] = power > 1e-12 ? 10 * log10(power) : -120
            }
        }
        return levels
    }

    /// The loudest stretch of `sustainBlocks` blocks, in dBFS of its mean power.
    private static func sustainedPeak(_ levels: [Float]) -> Float {
        guard levels.count >= sustainBlocks else { return levels.max() ?? -120 }
        let powers = levels.map { powf(10, $0 / 10) }
        var window = powers[0 ..< sustainBlocks].reduce(0, +)
        var best = window
        for index in sustainBlocks ..< powers.count {
            window += powers[index] - powers[index - sustainBlocks]
            best = max(best, window)
        }
        let mean = best / Float(sustainBlocks)
        return mean > 1e-12 ? 10 * log10(mean) : -120
    }

    /// The first block above `threshold` that starts a sustained stretch.
    private static func firstSound(_ levels: [Float], threshold: Float) -> Int? {
        guard levels.count >= sustainBlocks else { return nil }
        for index in 0 ... levels.count - sustainBlocks where levels[index] >= threshold {
            let above = levels[index ..< index + sustainBlocks].filter { $0 >= threshold }.count
            if above >= sustainNeeded { return index }
        }
        return nil
    }
}

/// The playable part of a voice note when its opening pause is skipped on playback (RM-086):
/// the slider, the times and VoiceOver work in positions from zero over the playable range,
/// and the player is moved to `offset + position` in the full file, which stays unchanged.
public struct VoicePlaybackRange: Equatable, Sendable {
    /// Seconds skipped at the start of the file; 0 plays it whole.
    public let offset: TimeInterval
    /// The duration of the whole file.
    public let fullDuration: TimeInterval

    /// Creates a range; the offset is clamped to the file.
    public init(offset: TimeInterval = 0, fullDuration: TimeInterval) {
        let full = max(0, fullDuration.isFinite ? fullDuration : 0)
        self.fullDuration = full
        self.offset = min(max(0, offset.isFinite ? offset : 0), full)
    }

    /// The length shown and seeked: the file after the offset.
    public var playableDuration: TimeInterval {
        fullDuration - offset
    }

    /// The time in the file for a playable position (slider zero is the offset).
    public func playerTime(for position: TimeInterval) -> TimeInterval {
        offset + min(max(0, position), playableDuration)
    }

    /// The playable position for a time in the file; the skipped part maps to zero.
    public func position(forPlayerTime time: TimeInterval) -> TimeInterval {
        min(max(0, time - offset), playableDuration)
    }

    /// The range with a new offset, when Skip pause at the start changed while the note stayed
    /// loaded (finished or paused), and where the player resumes in the file. A note at its
    /// playable start (finished, rewound or never moved) starts at the new start; a note paused
    /// later keeps its place in the file, moved into the new range if it was in the skipped part.
    ///
    /// - Parameters:
    ///   - offset: The new offset.
    ///   - time: The player's current time in the file.
    public func replacing(offset: TimeInterval, atPlayerTime time: TimeInterval) -> (range: VoicePlaybackRange, playerTime: TimeInterval) {
        let range = VoicePlaybackRange(offset: offset, fullDuration: fullDuration)
        let atStart = position(forPlayerTime: time) <= 1e-6
        return (range, atStart ? range.offset : range.playerTime(for: range.position(forPlayerTime: time)))
    }

    /// Wall-clock seconds left at `rate`, rounded up to whole seconds and capped at the
    /// displayed (whole-second) duration: 4 s of audio left at 1.5× is 3.
    public func secondsLeft(at position: TimeInterval, rate: Double) -> Int {
        let left = max(0, playableDuration - min(max(0, position), playableDuration)) / max(rate, 0.01)
        let rounded = Int((left - 1e-6).rounded(.up))
        return max(0, min(rounded, Int(playableDuration.rounded(.down))))
    }
}

/// The playback speed of voice notes in chats (RM-087): 1× → 1.5× → 2× → 1×, one rate per
/// device, with pitch preserved by the player.
public enum VoicePlaybackSpeed: Double, CaseIterable, Equatable, Sendable {
    /// Normal speed.
    case normal = 1
    /// One and a half times.
    case faster = 1.5
    /// Twice.
    case fastest = 2

    /// Creates the speed stored as `value`, or normal for anything else.
    public init(storedValue value: Double) {
        self = VoicePlaybackSpeed(rawValue: value) ?? .normal
    }

    /// The next speed of the cycle, back to 1× after 2×.
    public var next: VoicePlaybackSpeed {
        switch self {
        case .normal: .faster
        case .faster: .fastest
        case .fastest: .normal
        }
    }

    /// One step up or down, stopping at the ends (the VoiceOver adjustable action).
    public func stepped(up: Bool) -> VoicePlaybackSpeed {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return self }
        return all[min(all.count - 1, max(0, index + (up ? 1 : -1)))]
    }

    /// The button label: "1×", "1.5×", "2×".
    public var label: String {
        switch self {
        case .normal: "1×"
        case .faster: "1.5×"
        case .fastest: "2×"
        }
    }

    /// The VoiceOver value: "1 time", "1.5 times", "2 times".
    public var spokenValue: String {
        switch self {
        case .normal: "1 time"
        case .faster: "1.5 times"
        case .fastest: "2 times"
        }
    }
}

/// The one-time suggestion "Skip the pause at the start?" (RM-086): offered once above the
/// composer at the first voice note with more than `OpeningSilence.suggestionThreshold` of
/// opening silence, either a fresh recording accepted for sending or a received note being
/// played. (The board asked for the third sent take; the owner chose the first paused note,
/// received notes included.)
public struct VoicePauseSuggestion: Codable, Equatable, Sendable {
    /// Qualifying notes needed before the suggestion.
    public static let requiredNotes = 1
    /// How many take ids are remembered to count each recording once.
    static let rememberedTakes = 8

    /// Qualifying notes sent or played so far, across chats.
    public private(set) var qualifyingNotes = 0
    /// The most recent counted takes, so that one recording counts once.
    public private(set) var countedTakes: [UUID] = []
    /// Whether the card was presented. It is never offered again.
    public private(set) var wasShown = false
    /// Whether the person chose in Settings, which also suppresses the card.
    public private(set) var choseInSettings = false

    /// Creates a fresh state.
    public init() {}

    /// Counts a voice note the app accepted for sending (`AttachmentSendResult.sent`). Only a
    /// fresh recording with a measured lead above the threshold counts, once per take, while
    /// the preference is off. Drafts, refusals, retries, edited messages (no measured lead) and
    /// received notes never reach here or do not count.
    ///
    /// - Parameters:
    ///   - voice: The voice note of the sent message, if any.
    ///   - skipping: Whether Skip pause at the start is on.
    /// - Returns: Whether the note counted.
    @discardableResult
    public mutating func noteAcceptedSend(_ voice: VoiceNoteDraft?, skipping: Bool) -> Bool {
        guard !skipping, !wasShown, !choseInSettings, let voice, let take = voice.takeID,
              let lead = voice.openingSilence, lead > OpeningSilence.suggestionThreshold,
              !countedTakes.contains(take) else { return false }
        qualifyingNotes += 1
        countedTakes.append(take)
        if countedTakes.count > Self.rememberedTakes {
            countedTakes.removeFirst(countedTakes.count - Self.rememberedTakes)
        }
        return true
    }

    /// Counts a received voice note the person started playing, whose opening silence was
    /// measured in its decoded audio. It counts while the preference is off and the card was
    /// never shown, when the lead is above the threshold.
    ///
    /// - Parameters:
    ///   - lead: The measured opening silence before the first sound, before the margin; nil
    ///     when the start was silent, uncertain or too short.
    ///   - skipping: Whether Skip pause at the start is on.
    /// - Returns: Whether the note counted.
    @discardableResult
    public mutating func noteReceivedPlay(lead: TimeInterval?, skipping: Bool) -> Bool {
        guard !skipping, !wasShown, !choseInSettings, let lead, lead > OpeningSilence.suggestionThreshold else {
            return false
        }
        qualifyingNotes += 1
        return true
    }

    /// Whether the card should be offered now.
    public func shouldOffer(skipping: Bool) -> Bool {
        !skipping && !wasShown && !choseInSettings && qualifyingNotes >= Self.requiredNotes
    }

    /// Records that the card was presented.
    public mutating func markShown() {
        wasShown = true
    }

    /// Records an explicit choice in Settings.
    public mutating func markChosenInSettings() {
        choseInSettings = true
    }
}

/// The device-local voice note preferences: Skip pause at the start (off by default), the
/// playback speed and the suggestion state, kept in UserDefaults. Nothing here goes on the
/// wire.
@MainActor
@Observable
public final class VoiceNotePreferences {
    /// The preferences of this device.
    public static let shared = VoiceNotePreferences()

    /// UserDefaults key of Skip pause at the start.
    static let skipKey = "voiceNotes.skipsOpeningPause"
    /// UserDefaults key of the playback speed.
    static let speedKey = "voiceNotes.playbackSpeed"
    /// UserDefaults key of the suggestion state (JSON).
    static let suggestionKey = "voiceNotes.pauseSuggestion"

    /// Whether opening pauses are trimmed before sending and skipped on received playback.
    public private(set) var skipsOpeningPause: Bool
    /// The playback speed of chat bubbles.
    public private(set) var speed: VoicePlaybackSpeed
    /// The one-time suggestion state.
    public private(set) var suggestion: VoicePauseSuggestion

    @ObservationIgnored private let defaults: UserDefaults

    /// Loads the preferences from `defaults`.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        skipsOpeningPause = defaults.bool(forKey: Self.skipKey)
        speed = VoicePlaybackSpeed(storedValue: defaults.double(forKey: Self.speedKey))
        if let data = defaults.data(forKey: Self.suggestionKey),
           let saved = try? JSONDecoder().decode(VoicePauseSuggestion.self, from: data) {
            suggestion = saved
        } else {
            suggestion = VoicePauseSuggestion()
        }
    }

    /// Whether the suggestion card should be offered now.
    public var offersSuggestion: Bool {
        suggestion.shouldOffer(skipping: skipsOpeningPause)
    }

    /// The switch in Settings → Voice notes: an explicit choice, which also suppresses the
    /// suggestion.
    public func chooseInSettings(_ enabled: Bool) {
        suggestion.markChosenInSettings()
        setSkips(enabled)
        saveSuggestion()
    }

    /// Changes the playback speed.
    public func setSpeed(_ speed: VoicePlaybackSpeed) {
        self.speed = speed
        defaults.set(speed.rawValue, forKey: Self.speedKey)
    }

    /// Counts a voice note the app accepted for sending. See
    /// `VoicePauseSuggestion.noteAcceptedSend(_:skipping:)`.
    public func noteAcceptedSend(_ voice: VoiceNoteDraft?) {
        if suggestion.noteAcceptedSend(voice, skipping: skipsOpeningPause) {
            saveSuggestion()
        }
    }

    /// Counts a received note the person started playing. See
    /// `VoicePauseSuggestion.noteReceivedPlay(lead:skipping:)`.
    public func noteReceivedPlay(lead: TimeInterval?) {
        if suggestion.noteReceivedPlay(lead: lead, skipping: skipsOpeningPause) {
            saveSuggestion()
        }
    }

    /// Records that the card appeared.
    public func markSuggestionShown() {
        guard !suggestion.wasShown else { return }
        suggestion.markShown()
        saveSuggestion()
    }

    /// Turn On on the card: applies from the next take.
    public func acceptSuggestion() {
        suggestion.markShown()
        setSkips(true)
        saveSuggestion()
    }

    /// Not Now on the card: dismissed for good.
    public func declineSuggestion() {
        markSuggestionShown()
    }

    /// Stores Skip pause at the start.
    private func setSkips(_ enabled: Bool) {
        skipsOpeningPause = enabled
        defaults.set(enabled, forKey: Self.skipKey)
    }

    /// Stores the suggestion state.
    private func saveSuggestion() {
        if let data = try? JSONEncoder().encode(suggestion) {
            defaults.set(data, forKey: Self.suggestionKey)
        }
    }
}

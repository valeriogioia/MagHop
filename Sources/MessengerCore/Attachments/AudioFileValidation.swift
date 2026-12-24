// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation

/// The limits an audio file attachment must meet before the app offers to play it.
public enum AudioFileLimits {
    /// The longest playable file: 30 minutes.
    public static let maximumDuration: TimeInterval = 1800
    /// Channel counts accepted (mono to 7.1).
    public static let channels: ClosedRange<Int> = 1 ... 8
    /// Sample rates accepted, in hertz.
    public static let sampleRates: ClosedRange<Double> = 8000 ... 192_000
    /// The largest file checked at all: the largest message this app handles.
    public static let maximumSize = AttachmentLimitDecision.maximumMessageSize

    /// Why a file with these properties may not play, or nil when they are within limits.
    ///
    /// - Parameters:
    ///   - duration: The duration in seconds.
    ///   - channels: The channel count.
    ///   - sampleRate: The sample rate in hertz.
    public static func rejection(duration: TimeInterval, channels: Int, sampleRate: Double) -> AudioFileRejection? {
        guard sampleRate.isFinite, sampleRates.contains(sampleRate) else { return .sampleRate }
        guard self.channels.contains(channels) else { return .channels }
        guard duration.isFinite, duration > 0 else { return .empty }
        guard duration <= maximumDuration else { return .tooLong }
        return nil
    }
}

/// Why an audio file attachment is not offered for playback. It stays a plain file.
public enum AudioFileRejection: String, Equatable, Sendable {
    /// The local copy is gone.
    case missing
    /// Larger than `AudioFileLimits.maximumSize`, or empty.
    case size
    /// The bytes are not an allowlisted audio container, or do not match the file name.
    case notAudio
    /// The system could not open or decode it.
    case unreadable
    /// It holds a video or other non-audio track, or no audio track.
    case tracks
    /// No audio frames.
    case empty
    /// Longer than `AudioFileLimits.maximumDuration`.
    case tooLong
    /// A channel count outside `AudioFileLimits.channels`.
    case channels
    /// A sample rate outside `AudioFileLimits.sampleRates`.
    case sampleRate

    /// The reason as the activity log shows it.
    public var text: String {
        switch self {
        case .missing: return "local copy missing"
        case .size: return "size out of range"
        case .notAudio: return "not an allowed audio format"
        case .unreadable: return "could not be decoded"
        case .tracks: return "not audio-only"
        case .empty: return "no audio"
        case .tooLong: return "longer than 30 minutes"
        case .channels: return "unsupported channel count"
        case .sampleRate: return "unsupported sample rate"
        }
    }
}

/// What the structural check learned about a playable audio file.
public struct AudioFileFacts: Equatable, Sendable {
    /// The sniffed container.
    public var container: AudioFileContainer
    /// The duration in seconds.
    public var duration: TimeInterval
    /// The channel count.
    public var channels: Int
    /// The sample rate in hertz.
    public var sampleRate: Double
    /// The size of the checked bytes.
    public var size: Int
    /// Waveform bars from 0 to 1 (`VoiceWaveform.barCount` of them).
    public var levels: [Float]

    /// Creates the facts.
    public init(container: AudioFileContainer, duration: TimeInterval, channels: Int, sampleRate: Double, size: Int, levels: [Float]) {
        self.container = container
        self.duration = duration
        self.channels = channels
        self.sampleRate = sampleRate
        self.size = size
        self.levels = levels
    }
}

/// Whether an audio file attachment may be played.
public enum AudioFileVerdict: Equatable, Sendable {
    /// Verified audio within limits.
    case playable(AudioFileFacts)
    /// Not offered for playback.
    case rejected(AudioFileRejection)

    /// The facts of a playable file; nil when rejected.
    public var facts: AudioFileFacts? {
        if case .playable(let facts) = self { return facts }
        return nil
    }
}

/// How a file attachment shows in a bubble.
public enum AudioFileBubbleState: Equatable, Sendable {
    /// The plain file row with its existing actions.
    case fileRow
    /// An audio file being checked: the player without a usable Play control.
    case checking
    /// Verified audio: the inline player.
    case player(AudioFileFacts)

    /// Decides the bubble of a file attachment from its record and the cached verdict.
    ///
    /// - Parameters:
    ///   - attachment: The stored record.
    ///   - verdict: The verdict of the structural check, nil before it ran.
    public static func decide(_ attachment: StoredAttachment, verdict: AudioFileVerdict?) -> AudioFileBubbleState {
        guard AudioFileValidator.isCandidate(attachment) else { return .fileRow }
        switch verdict {
        case nil: return .checking
        case .playable(let facts)?: return .player(facts)
        case .rejected?: return .fileRow
        }
    }
}

/// Verifies that a file attachment really is audio, within limits, before it is handed to
/// the system player. See TECHNICAL.md, "Audio file attachments".
///
/// 1. The name's extension must be an allowlisted audio extension (a hint only).
/// 2. The sniffed container (`AudioFileSniffer`) must be allowlisted and match that hint.
/// 3. A private temporary copy, named from the sniffed type, must open with `AVURLAsset`
///    with audio tracks only, and with `AVAudioFile`, whose format and length must be within
///    `AudioFileLimits`. Every frame is then decoded once (which also draws the waveform);
///    any error rejects the file. The copy is removed afterwards.
public enum AudioFileValidator {
    /// Frames decoded per read.
    static let chunkFrames: AVAudioFrameCount = 32_768

    /// Whether a stored record may become an inline player: a file, still on this device,
    /// whose name has an allowlisted audio extension.
    public static func isCandidate(_ attachment: StoredAttachment) -> Bool {
        attachment.kind == .file && !attachment.isRemoved && attachment.usability == .ready && attachment.video == nil
            && AudioFileSniffer.hint(forName: attachment.name) != nil
    }

    /// Checks a file attachment. Slow (it decodes the whole file): call it off the main actor.
    ///
    /// - Parameters:
    ///   - name: The attachment's file name.
    ///   - data: Its bytes; nil when the local copy is gone.
    /// - Returns: The verdict.
    public static func validate(name: String, data: Data?) async -> AudioFileVerdict {
        guard let data else { return .rejected(.missing) }
        guard !data.isEmpty, data.count <= AudioFileLimits.maximumSize else { return .rejected(.size) }
        guard let container = AudioFileSniffer.candidate(name: name, data: data) else { return .rejected(.notAudio) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudioFileChecks", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("audio." + container.temporaryExtension)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: .atomic)
            #endif
        } catch {
            return .rejected(.unreadable)
        }
        // Tracks: audio only, at least one.
        do {
            let tracks = try await AVURLAsset(url: url).load(.tracks)
            guard !tracks.isEmpty, tracks.allSatisfy({ $0.mediaType == .audio }) else { return .rejected(.tracks) }
        } catch {
            return .rejected(.unreadable)
        }
        return decode(url: url, container: container, size: data.count)
    }

    /// Opens the temporary copy with `AVAudioFile`, checks its format and length, and decodes
    /// every frame into waveform levels.
    static func decode(url: URL, container: AudioFileContainer, size: Int) -> AudioFileVerdict {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            return .rejected(.unreadable)
        }
        let format = file.fileFormat
        let sampleRate = format.sampleRate
        let channels = Int(format.channelCount)
        let length = file.length
        let duration = sampleRate > 0 ? Double(length) / sampleRate : 0
        if let rejection = AudioFileLimits.rejection(duration: duration, channels: channels, sampleRate: sampleRate) {
            return .rejected(rejection)
        }
        let processing = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: chunkFrames) else {
            return .rejected(.unreadable)
        }
        let barCount = VoiceWaveform.barCount
        let framesPerBar = max(1, length / AVAudioFramePosition(barCount))
        var peaks = [Float](repeating: 0, count: barCount)
        var frame: AVAudioFramePosition = 0
        while frame < length {
            do {
                try file.read(into: buffer, frameCount: chunkFrames)
            } catch {
                return .rejected(.unreadable)
            }
            let count = Int(buffer.frameLength)
            guard count > 0 else { break }
            if let channelData = buffer.floatChannelData {
                for channel in 0 ..< Int(processing.channelCount) {
                    let samples = channelData[channel]
                    for index in 0 ..< count {
                        let bar = min(barCount - 1, Int((frame + AVAudioFramePosition(index)) / framesPerBar))
                        let value = abs(samples[index])
                        if value.isFinite, value > peaks[bar] { peaks[bar] = min(1, value) }
                    }
                }
            }
            frame += AVAudioFramePosition(count)
        }
        guard frame > 0 else { return .rejected(.empty) }
        return .playable(AudioFileFacts(
            container: container, duration: duration, channels: channels, sampleRate: sampleRate, size: size,
            levels: VoiceWaveform.bars(fromLevels: peaks)
        ))
    }
}

/// Text of the audio file bubble.
public enum AudioFileText {
    /// The label of the play control, read once with the name, size and duration:
    /// "Play, audio file, Interview.mp3, 87 KB, 3 minutes 5 seconds".
    public static func controlLabel(name: String, size: Int, duration: TimeInterval?, isPlaying: Bool) -> String {
        var label = (isPlaying ? "Pause" : "Play") + ", audio file, " + name + ", " + AttachmentSizeText.item(size)
        if let duration {
            label += ", " + VoiceNoteText.spokenDuration(duration)
        }
        return label
    }

    /// The secondary line: "Interview.mp3 · 512 KB".
    public static func detail(name: String, size: Int) -> String {
        name + " · " + AttachmentSizeText.item(size)
    }

    /// The activity log detail of a file that did not play: "MP3 file 524288 B".
    public static func logDetail(container: AudioFileContainer, size: Int) -> String {
        "\(container.displayName) file \(size) B"
    }

    /// Shown under a verified file that still failed to play.
    public static let playbackFailed = "This audio file can’t play here."
}

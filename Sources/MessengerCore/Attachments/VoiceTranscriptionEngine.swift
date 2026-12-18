// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
#if canImport(Speech)
import Speech
#endif

/// What the engine is doing for one request, reported while it works.
public enum VoiceTranscriptionPhase: Equatable, Sendable {
    /// Language resources are downloading; the fraction is set only when measured.
    case preparing(fraction: Double?)
    /// Recognising the words.
    case transcribing
}

/// The words of one recording and the language that recognised them.
public struct VoiceTranscriptionResult: Equatable, Sendable {
    /// The recognised words.
    public var text: String
    /// The identifier of the language actually used ("en-US").
    public var language: String

    /// Creates a result.
    public init(text: String, language: String) {
        self.text = text
        self.language = language
    }
}

/// A speech recogniser that works on this device only (RM-088). The app uses
/// `SpeechAnalyzerEngine`; tests and the Debug simulator use a mock.
public protocol VoiceTranscriptionEngine: Sendable {
    /// The current speech recognition access, without asking.
    func access() async -> SpeechAccess
    /// Asks the system once, when the access is not determined; returns the outcome.
    func requestAccess() async -> SpeechAccess
    /// Recognises mono samples on this device.
    ///
    /// - Parameters:
    ///   - samples: Mono float samples.
    ///   - sampleRate: Their sample rate.
    ///   - locale: The language to recognise.
    ///   - phase: Called as the work moves on, from any thread.
    /// - Throws: A `VoiceTranscriptionError`.
    func transcribe(
        samples: [Float], sampleRate: Double, locale: Locale, phase: @escaping @Sendable (VoiceTranscriptionPhase) -> Void
    ) async throws -> VoiceTranscriptionResult
}

#if canImport(Speech)
/// The system's on-device recogniser: `SpeechAnalyzer` with a `SpeechTranscriber` module.
/// It never uses a server: the module runs locally, and only the language model may
/// download, through `AssetInventory`, with its measured progress.
public struct SpeechAnalyzerEngine: VoiceTranscriptionEngine {
    /// Creates the engine.
    public init() {}

    /// The speech recognition authorization, mapped to `SpeechAccess`.
    public func access() async -> SpeechAccess {
        Self.map(SFSpeechRecognizer.authorizationStatus())
    }

    /// Asks once for speech recognition (never the microphone).
    public func requestAccess() async -> SpeechAccess {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return Self.map(current) }
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        return Self.map(status)
    }

    /// Maps a system status.
    private static func map(_ status: SFSpeechRecognizerAuthorizationStatus) -> SpeechAccess {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }

    /// Prepares the language model when needed, then recognises the samples on this device.
    public func transcribe(
        samples: [Float], sampleRate: Double, locale: Locale, phase: @escaping @Sendable (VoiceTranscriptionPhase) -> Void
    ) async throws -> VoiceTranscriptionResult {
        guard SpeechTranscriber.isAvailable else { throw VoiceTranscriptionError.languageUnavailable }
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw VoiceTranscriptionError.languageUnavailable
        }
        let transcriber = SpeechTranscriber(locale: supported, preset: .transcription)
        let modules: [any SpeechModule] = [transcriber]
        try await prepare(modules, phase: phase)
        phase(.transcribing)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules),
              let buffer = Self.buffer(samples, sampleRate: sampleRate, format: format) else {
            throw VoiceTranscriptionError.failed
        }
        let analyzer = SpeechAnalyzer(modules: modules)
        let collector = Task { () throws -> String in
            var words: [String] = []
            for try await result in transcriber.results where result.isFinal {
                words.append(String(result.text.characters))
            }
            return words.joined()
        }
        do {
            let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            continuation.yield(AnalyzerInput(buffer: buffer))
            continuation.finish()
            if let end = try await analyzer.analyzeSequence(input) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let text = try await collector.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw VoiceTranscriptionError.noSpeech }
            return VoiceTranscriptionResult(text: text, language: supported.identifier(.bcp47))
        } catch let error as VoiceTranscriptionError {
            collector.cancel()
            throw error
        } catch {
            collector.cancel()
            throw VoiceTranscriptionError.failed
        }
    }

    /// Downloads the language model when it is not installed, reporting measured progress
    /// only (nil while the size is unknown).
    private func prepare(_ modules: [any SpeechModule], phase: @escaping @Sendable (VoiceTranscriptionPhase) -> Void) async throws {
        switch await AssetInventory.status(forModules: modules) {
        case .installed:
            return
        case .unsupported:
            throw VoiceTranscriptionError.languageUnavailable
        case .supported, .downloading:
            break
        @unknown default:
            break
        }
        guard let request = try? await AssetInventory.assetInstallationRequest(supporting: modules) else { return }
        phase(.preparing(fraction: nil))
        let watcher = Task {
            while !Task.isCancelled {
                let progress = request.progress
                let measured = !progress.isIndeterminate && progress.totalUnitCount > 0
                phase(.preparing(fraction: measured ? min(1, max(0, progress.fractionCompleted)) : nil))
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        defer { watcher.cancel() }
        do {
            try await request.downloadAndInstall()
        } catch {
            throw VoiceTranscriptionError.languageUnavailable
        }
    }

    /// The samples as one buffer in the analyzer's format.
    private static func buffer(_ samples: [Float], sampleRate: Double, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = input.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { pointer in
            if let base = pointer.baseAddress {
                channel.update(from: base, count: samples.count)
            }
        }
        input.frameLength = AVAudioFrameCount(samples.count)
        if source == format { return input }
        guard let converter = AVAudioConverter(from: source, to: format) else { return nil }
        let ratio = format.sampleRate / sampleRate
        let capacity = AVAudioFrameCount(Double(samples.count) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return input
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }
}
#endif

/// The engine of this device: the system's on-device recogniser where the system has it,
/// else none (Transcribe then reports Couldn’t transcribe).
public enum SystemVoiceTranscription {
    /// The engine to use, or nil when this system has no on-device recogniser.
    public static func makeEngine() -> (any VoiceTranscriptionEngine)? {
        #if canImport(Speech)
        return SpeechAnalyzerEngine()
        #else
        return nil
        #endif
    }
}

#if DEBUG
/// A recogniser for tests and the Debug simulator, which has no speech model: it returns a
/// fixed sentence after a short, measured preparation, or the configured failure.
public struct MockVoiceTranscriptionEngine: VoiceTranscriptionEngine {
    /// The access it reports.
    public var accessValue: SpeechAccess
    /// The access a request grants.
    public var requestedAccess: SpeechAccess
    /// The words it returns.
    public var text: String
    /// The failure it throws instead, if any.
    public var failure: VoiceTranscriptionError?
    /// Seconds each step takes; 0 in tests.
    public var delay: TimeInterval

    /// Creates the mock.
    public init(
        access: SpeechAccess = .granted, requestedAccess: SpeechAccess = .granted,
        text: String = "Hey, I just got to the lake. Take the path past the bakery and I will wait for you on the bench by the boathouse.",
        failure: VoiceTranscriptionError? = nil, delay: TimeInterval = 0
    ) {
        accessValue = access
        self.requestedAccess = requestedAccess
        self.text = text
        self.failure = failure
        self.delay = delay
    }

    /// The configured access.
    public func access() async -> SpeechAccess {
        accessValue
    }

    /// The configured outcome of a request.
    public func requestAccess() async -> SpeechAccess {
        accessValue == .notDetermined ? requestedAccess : accessValue
    }

    /// Reports a short measured preparation, then returns the configured words or failure.
    public func transcribe(
        samples: [Float], sampleRate: Double, locale: Locale, phase: @escaping @Sendable (VoiceTranscriptionPhase) -> Void
    ) async throws -> VoiceTranscriptionResult {
        if delay > 0 {
            for step in 1 ... 4 {
                phase(.preparing(fraction: Double(step) / 4))
                try? await Task.sleep(nanoseconds: UInt64(delay / 4 * 1_000_000_000))
            }
        }
        phase(.transcribing)
        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        if let failure { throw failure }
        return VoiceTranscriptionResult(text: text, language: locale.identifier(.bcp47))
    }
}
#endif

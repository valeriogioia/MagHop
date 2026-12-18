// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import MessengerCore

/// Microphone authorization and capture for the voice note recorder. Capture is iOS-only;
/// elsewhere (the Mac preview, `swift test`) it reports that recording is unavailable.
@MainActor
final class VoiceCapture {
    /// Receives captured mono samples at `OpusVoiceCodec.sampleRate`, on the main actor.
    var onSamples: (([Float]) -> Void)?
    /// Called when the system interrupts the recording (a call, Siri) or the input goes away.
    var onInterruption: (() -> Void)?

    #if os(iOS)
    /// The engine that taps the microphone.
    private var engine: AVAudioEngine?
    /// Observers of session interruptions and route changes.
    private var observers: [NSObjectProtocol] = []
    #endif

    /// Creates an idle capture.
    init() {}

    /// The current microphone authorization.
    static var access: MicrophoneAccess {
        #if os(iOS)
        if AVCaptureDevice.authorizationStatus(for: .audio) == .restricted { return .restricted }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
        #else
        return .restricted
        #endif
    }

    /// Shows the system prompt and returns the resulting authorization.
    static func requestAccess() async -> MicrophoneAccess {
        #if os(iOS)
        let granted = await AVAudioApplication.requestRecordPermission()
        return granted ? .granted : access
        #else
        return .restricted
        #endif
    }

    /// Starts capturing from the microphone. On failure it releases whatever it set up and
    /// throws, so the recorder can show its failure message.
    func start() throws {
        #if os(iOS)
        stop()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            guard session.isInputAvailable else { throw CaptureError.noInput }
            let engine = AVAudioEngine()
            let input = engine.inputNode
            // The tap must use the input node's own format; a different sample rate raises an
            // Objective-C exception that Swift cannot catch. The relay converts to 48 kHz mono.
            guard let relay = VoiceTapRelay(inputFormat: input.outputFormat(forBus: 0)) else { throw CaptureError.noInput }
            // The delivery closure is `@Sendable`, so it is not main-actor isolated: it runs on
            // the audio queue and hops to the main actor itself.
            let deliver: @Sendable ([Float]) -> Void = { [weak self] samples in
                Task { @MainActor in
                    self?.onSamples?(samples)
                }
            }
            input.installTap(onBus: 0, bufferSize: 4_800, format: relay.inputFormat, block: relay.tapBlock(deliver: deliver))
            self.engine = engine
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onInterruption?() }
            },
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: self.engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onInterruption?() }
            },
        ]
        #else
        throw CaptureError.unavailable
        #endif
    }

    /// Stops capturing and releases the microphone.
    func stop() {
        #if os(iOS)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// Why capture could not start.
    enum CaptureError: Error {
        /// No microphone input is available.
        case noInput
        /// This platform does not record voice notes.
        case unavailable
    }
}

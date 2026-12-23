// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import MessengerCore

/// Microphone authorization and capture for the voice note recorder, on iOS (with the audio
/// session) and on the Mac (`AVCaptureDevice` authorization, the engine's input node).
/// Elsewhere (`swift test` on Linux) it reports that recording is unavailable.
@MainActor
final class VoiceCapture {
    #if DEBUG
    /// The microphone state a `--screen mac-record-*` run pretends to have, so the recorder's
    /// states can be shown without the system prompt or a real microphone; nil uses the system.
    static var simulatedAccess: MicrophoneAccess?
    /// Seconds after which a simulated take stops by itself, as Stop would, so review shows
    /// without a click (`--screen mac-record-review`); nil records until Stop.
    static var simulatedTakeLength: TimeInterval?
    /// The fake take of a simulated run: a timer delivering a synthetic signal.
    private var simulation: Timer?
    /// The chunks the simulation has delivered.
    private var simulationTick = 0
    #endif

    /// Receives captured mono samples at `OpusVoiceCodec.sampleRate`, on the main actor.
    var onSamples: (([Float]) -> Void)?
    /// Called when the system interrupts the recording (a call, Siri) or the input goes away.
    var onInterruption: (() -> Void)?

    #if os(iOS) || os(macOS)
    /// The engine that taps the microphone.
    private var engine: AVAudioEngine?
    /// Observers of session interruptions and route changes.
    private var observers: [NSObjectProtocol] = []
    #endif

    /// Creates an idle capture.
    init() {}

    /// The current microphone authorization.
    static var access: MicrophoneAccess {
        #if DEBUG
        if let simulatedAccess { return simulatedAccess }
        #endif
        #if os(iOS)
        if AVCaptureDevice.authorizationStatus(for: .audio) == .restricted { return .restricted }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
        #elseif os(macOS)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .undetermined
        @unknown default: return .denied
        }
        #else
        return .restricted
        #endif
    }

    /// Shows the system prompt and returns the resulting authorization.
    static func requestAccess() async -> MicrophoneAccess {
        #if DEBUG
        // A simulated run never shows the real prompt: it answers as Don't Allow would.
        if simulatedAccess == .undetermined {
            simulatedAccess = .denied
            return .denied
        }
        if let simulatedAccess { return simulatedAccess }
        #endif
        #if os(iOS)
        let granted = await AVAudioApplication.requestRecordPermission()
        return granted ? .granted : access
        #elseif os(macOS)
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        return granted ? .granted : access
        #else
        return .restricted
        #endif
    }

    /// Starts capturing from the microphone. On failure it releases whatever it set up and
    /// throws, so the recorder can show its failure message.
    func start() throws {
        VideoPlaybackController.shared.pause()
        #if DEBUG
        if Self.simulatedAccess != nil {
            startSimulation()
            return
        }
        #endif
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
        #elseif os(macOS)
        stop()
        // No audio session on the Mac: the engine's input node is the default input device.
        guard AVCaptureDevice.default(for: .audio) != nil else { throw CaptureError.noInput }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        guard let relay = VoiceTapRelay(inputFormat: input.outputFormat(forBus: 0)) else { throw CaptureError.noInput }
        let deliver: @Sendable ([Float]) -> Void = { [weak self] samples in
            Task { @MainActor in
                self?.onSamples?(samples)
            }
        }
        input.installTap(onBus: 0, bufferSize: 4_800, format: relay.inputFormat, block: relay.tapBlock(deliver: deliver))
        self.engine = engine
        do {
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            throw error
        }
        // A device that goes away or changes format (a headset unplugged) stops the take.
        observers = [
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onInterruption?() }
            },
        ]
        #else
        throw CaptureError.unavailable
        #endif
    }

    /// Stops capturing and releases the microphone.
    func stop() {
        #if DEBUG
        simulation?.invalidate()
        simulation = nil
        #endif
        #if os(macOS)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        #elseif os(iOS)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    #if DEBUG
    /// Delivers a synthetic, speech-like signal every 0.1 s instead of the microphone, for the
    /// screenshots of a simulated run.
    private func startSimulation() {
        stop()
        simulationTick = 0
        let chunk = Int(OpusVoiceCodec.sampleRate / 10)
        simulation = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.simulationTick += 1
                let tick = self.simulationTick
                let level = Float(0.08 + 0.3 * abs(sin(Double(tick) * 0.7)) * (tick % 9 < 6 ? 1 : 0.15))
                let samples = (0..<chunk).map { index in
                    level * Float(sin(Double(index) * 0.06 + Double(tick)))
                }
                self.onSamples?(samples)
                if let length = Self.simulatedTakeLength, Double(tick) / 10 >= length {
                    self.onInterruption?()
                }
            }
        }
    }
    #endif

    /// Why capture could not start.
    enum CaptureError: Error {
        /// No microphone input is available.
        case noInput
        /// This platform does not record voice notes.
        case unavailable
    }
}

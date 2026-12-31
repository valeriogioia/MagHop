// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// The radio the user chose, and how to reach it.
public struct RadioConfiguration: Codable, Equatable, Sendable {
    /// The way from this device to the radio.
    public enum Way: Codable, Equatable, Sendable {
        /// Over Bluetooth, by the identifier the system gave the radio on this device.
        case bluetooth(id: UUID, name: String)
        /// Over Wi-Fi, by its address.
        case wifi(host: String, port: UInt16)
    }

    public var way: Way
    /// What the radio is asked for. Its own airtime limit always follows the band.
    public var settings: RNodeSettings {
        didSet { limitAirtime() }
    }

    /// Creates a configuration.
    public init(way: Way, settings: RNodeSettings) {
        self.way = way
        self.settings = settings
        limitAirtime()
    }

    /// Sets the limit of the band in the radio too, as the last stop behind our own count.
    private mutating func limitAirtime() {
        // Zero would mean no limit, so a radio that may only listen gets the lowest one.
        let limit = max(1, UInt16((RadioBand.dutyCycle(for: settings) * 10_000).rounded()))
        if settings.longAirtimeLimit != limit { settings.longAirtimeLimit = limit }
    }
}

/// The radio of this device: remembers the chosen one, connects it to the engine, and connects again
/// when the connection breaks.
///
/// New settings replace the earlier ones only once the radio confirmed them (`apply`).
///
/// The choice and the airtime belong to the device, so they stay when the identity is replaced.
@MainActor
@Observable
public final class RadioModel {
    /// Where the radio stands.
    public enum State: Equatable, Sendable {
        /// No radio is chosen, or it is turned off.
        case off
        case connecting
        /// The radio is on with these settings.
        case connected(RNodeSettings)
        /// The connection ended. `retryAt` says when the next one starts by itself.
        case failed(RadioFailure, retryAt: Date?)
    }

    /// Messages wait because of the airtime.
    public struct AirtimeWait: Equatable, Sendable {
        /// When the next packet can go, when that is known.
        public let until: Date?
    }

    /// Seconds before each new try to connect; the last one repeats.
    nonisolated static let retryDelays: [TimeInterval] = [5, 15, 30, 60]

    /// What is written to the disk. The name of each value is that of `RadioConfiguration`, so earlier
    /// files still open.
    private struct Saved: Codable {
        let way: RadioConfiguration.Way
        let settings: RNodeSettings
        /// Whether a radio confirmed the settings; missing in earlier files.
        let isConfirmed: Bool?
    }

    public private(set) var state = State.off
    /// Why the radio is away. It stays while a new attempt runs, until the radio is on again or another
    /// one is chosen.
    public private(set) var failure: RadioFailure?
    /// Set while messages wait for airtime.
    public private(set) var airtimeWait: AirtimeWait?
    /// A lower transmit power that the radio chose at the latest connection.
    public private(set) var powerReduction: RNodeSession.PowerReduction?
    /// The chosen radio, with the settings it confirmed last, or those it was first asked for.
    public private(set) var configuration: RadioConfiguration?
    /// Whether the radio confirmed the settings in `configuration`.
    public private(set) var isConfirmed = false
    /// Settings that were applied and not confirmed: they stay as a draft.
    public private(set) var draft: RNodeSettings?
    /// Why the radio did not take `draft` over, while it goes on with its earlier settings.
    public private(set) var applyFailure: RadioFailure?
    /// Whether the radio is asked for new settings now.
    public private(set) var isApplying = false

    /// Called when a radio was chosen or forgotten.
    @ObservationIgnored var onChoice: (@MainActor () -> Void)?
    /// Hands a radio with these settings to the engine, and tells what happens to it.
    @ObservationIgnored private let open: @MainActor (RadioConfiguration) async -> AsyncStream<RadioStatus>
    /// Takes the radio from the engine.
    @ObservationIgnored private let stop: @MainActor () async -> Void
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let delays: [TimeInterval]
    @ObservationIgnored private var run: Task<Void, Never>?
    /// Tells the present run from earlier ones that still end.
    @ObservationIgnored private var runNumber = 0

    /// Creates the model of the radio saved in `directory`, without connecting it.
    ///
    /// - Parameters:
    ///   - store: Holds the airtime. The process has one, or two models would overwrite each other's.
    ///   - transport: Makes the way to a radio. Called only when a radio is connected, since the
    ///     system may ask for a permission then.
    public convenience init(
        engine: LXMFMessengerEngine, directory: URL, store: RadioStore,
        transport: @escaping @MainActor (RadioConfiguration.Way) -> any RadioTransport
    ) {
        self.init(engine: engine, directory: directory, store: store) { configuration in
            RadioConnection(settings: configuration.settings, transport: transport(configuration.way))
        }
    }

    /// Creates the model with connections made by `line` and other waits, for tests.
    convenience init(
        engine: LXMFMessengerEngine, directory: URL, store: RadioStore, delays: [TimeInterval] = RadioModel.retryDelays,
        line: @escaping @MainActor (RadioConfiguration) -> any RadioLine
    ) {
        self.init(directory: directory, delays: delays) { configuration in
            await engine.core.useRadio(line(configuration), store: store)
        } stop: {
            await engine.stopRadio()
        }
    }

    /// Creates the model of the radio saved in `directory`, with an engine behind `open` and `stop`.
    init(
        directory: URL, delays: [TimeInterval], open: @escaping @MainActor (RadioConfiguration) async -> AsyncStream<RadioStatus>,
        stop: @escaping @MainActor () async -> Void
    ) {
        self.open = open
        self.stop = stop
        self.delays = delays
        file = directory.appendingPathComponent("radio.json")
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        configuration = saved.map { RadioConfiguration(way: $0.way, settings: $0.settings) }
        isConfirmed = saved?.isConfirmed ?? false
    }

    deinit {
        // The task keeps the engine alive, and with it the radio.
        run?.cancel()
    }

    /// Connects the saved radio, at launch. Does nothing without one.
    public func connectSaved() {
        if run == nil, configuration != nil { connect() }
    }

    /// Chooses a radio, saves the choice and connects.
    public func use(_ configuration: RadioConfiguration) {
        self.configuration = configuration
        isConfirmed = false
        failure = nil
        discardDraft()
        save()
        connect()
        onChoice?()
    }

    /// Asks the chosen radio for other settings. Once it confirmed them they are saved. When it does not,
    /// the radio goes back to the earlier ones, if it had confirmed those; the new ones stay in `draft`
    /// and the reason in `applyFailure`.
    public func apply(_ settings: RNodeSettings) {
        guard var configuration else { return }
        configuration.settings = settings
        discardDraft()
        if isConfirmed {
            connect(changingTo: configuration)
        } else {
            // There is nothing to go back to.
            self.configuration = configuration
            save()
            connect()
        }
    }

    /// Forgets the settings that were not confirmed, and why.
    public func discardDraft() {
        draft = nil
        applyFailure = nil
    }

    /// Connects the chosen radio now, without waiting for the next try. An attempt that runs goes on.
    public func reconnect() {
        guard state != .connecting else { return }
        connect()
    }

    /// Bluetooth can be used again: connects now when the radio waited only for that.
    public func bluetoothReturned() {
        guard case .failed(let failure, _) = state, failure == .transport(.bluetoothOff) || failure == .transport(.notAllowed) else { return }
        connect()
    }

    /// The app is in front again, perhaps from the settings of the system: asks once more for a
    /// permission that was missing.
    public func checkPermission() {
        guard case .failed(.transport(.notAllowed), _) = state else { return }
        connect()
    }

    /// Turns the radio off and forgets it. The airtime it used still counts.
    public func remove() {
        configuration = nil
        isConfirmed = false
        failure = nil
        discardDraft()
        save()
        let earlier = run
        earlier?.cancel()
        runNumber += 1
        clear()
        isApplying = false
        state = .off
        // The next connection waits for this one to end.
        run = Task { [stop] in
            await earlier?.value
            await stop()
        }
        onChoice?()
    }

    // MARK: - Connection

    /// Connects the chosen radio, and again after a failure that may pass.
    ///
    /// - Parameter change: The same radio with other settings to try first.
    private func connect(changingTo change: RadioConfiguration? = nil) {
        guard let configuration else { return }
        let earlier = run
        earlier?.cancel()
        runNumber += 1
        let number = runNumber
        clear()
        isApplying = change != nil
        state = .connecting
        run = Task { [weak self, open, delays] in
            // One radio takes one connection: the earlier one must be gone.
            await earlier?.value
            var asked = change ?? configuration
            var failures = 0
            while !Task.isCancelled {
                guard self != nil else { return }
                var failure: RadioFailure?
                for await status in await open(asked) {
                    if case .on = status { failures = 0 }
                    if case .off(let reason) = status { failure = reason }
                    guard let self, self.runNumber == number else { break }
                    self.take(status, asked: asked)
                }
                // Ended without a failure: somebody turned it off or took its place.
                guard !Task.isCancelled, let failure else { return }
                if self?.keepsEarlierSettings(asked.settings, after: failure, number: number) == true {
                    asked = configuration
                    continue
                }
                // What the radio confirmed is what it is asked for from now on.
                if self?.runNumber == number, let confirmed = self?.configuration { asked = confirmed }
                let delay = failure.isTemporary ? delays[min(failures, delays.count - 1)] : nil
                self?.failed(failure, retryAfter: delay, number: number)
                guard let delay else { return }
                failures += 1
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.state = .connecting
            }
        }
    }

    /// Follows the radio, which was asked for `asked`.
    private func take(_ status: RadioStatus, asked: RadioConfiguration) {
        switch status {
        case .on(let settings):
            state = .connected(settings)
            failure = nil
            isApplying = false
            // The radio may have less power than it was asked for. Other values may only be rounded.
            var confirmed = asked
            confirmed.settings.txPower = settings.txPower
            guard !isConfirmed || configuration != confirmed else { break }
            configuration = confirmed
            isConfirmed = true
            save()
        case .powerReduced(let reduction): powerReduction = reduction
        case .waitingForAirtime(let until): airtimeWait = AirtimeWait(until: until)
        case .resumed: airtimeWait = nil
        case .off(let failure):
            clear()
            if failure == nil {
                state = .off
                self.failure = nil
                isApplying = false
            }
        }
    }

    /// Whether the radio goes back to its earlier settings, because it did not confirm `settings`.
    private func keepsEarlierSettings(_ settings: RNodeSettings, after failure: RadioFailure, number: Int) -> Bool {
        guard runNumber == number, isApplying else { return false }
        isApplying = false
        draft = settings
        applyFailure = failure
        state = .connecting
        return true
    }

    /// Shows why the connection ended.
    private func failed(_ failure: RadioFailure, retryAfter delay: TimeInterval?, number: Int) {
        guard runNumber == number else { return }
        self.failure = failure
        switch failure {
        case .session(.settingsRejected), .session(.invalidSettings):
            // Settings the radio refuses are none to go back to.
            isConfirmed = false
            save()
        default: break
        }
        state = .failed(failure, retryAt: delay.map { Date().addingTimeInterval($0) })
    }

    /// Forgets what belonged to one connection.
    private func clear() {
        airtimeWait = nil
        powerReduction = nil
    }

    /// Writes the choice.
    private func save() {
        let saved = configuration.map { Saved(way: $0.way, settings: $0.settings, isConfirmed: isConfirmed) }
        guard let saved, let data = try? JSONEncoder().encode(saved) else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

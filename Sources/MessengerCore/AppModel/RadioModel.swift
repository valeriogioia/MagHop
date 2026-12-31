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

    public private(set) var state = State.off
    /// Set while messages wait for airtime.
    public private(set) var airtimeWait: AirtimeWait?
    /// A lower transmit power that the radio chose at the latest connection.
    public private(set) var powerReduction: RNodeSession.PowerReduction?
    /// The chosen radio.
    public private(set) var configuration: RadioConfiguration?

    /// Called when a radio was chosen or forgotten.
    @ObservationIgnored var onChoice: (@MainActor () -> Void)?
    @ObservationIgnored private let engine: LXMFMessengerEngine
    @ObservationIgnored private let store: RadioStore
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let line: @MainActor (RadioConfiguration) -> any RadioLine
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
    init(
        engine: LXMFMessengerEngine, directory: URL, store: RadioStore, delays: [TimeInterval] = RadioModel.retryDelays,
        line: @escaping @MainActor (RadioConfiguration) -> any RadioLine
    ) {
        self.engine = engine
        self.store = store
        self.line = line
        self.delays = delays
        file = directory.appendingPathComponent("radio.json")
        configuration = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(RadioConfiguration.self, from: $0) }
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
        save()
        connect()
        onChoice?()
    }

    /// Connects the chosen radio now, without waiting for the next try.
    public func reconnect() {
        connect()
    }

    /// Turns the radio off and forgets it. The airtime it used still counts.
    public func remove() {
        configuration = nil
        save()
        let earlier = run
        earlier?.cancel()
        runNumber += 1
        clear()
        state = .off
        // The next connection waits for this one to end.
        run = Task { [engine] in
            await earlier?.value
            await engine.stopRadio()
        }
        onChoice?()
    }

    // MARK: - Connection

    /// Connects the chosen radio, and again after a failure that may pass.
    private func connect() {
        guard let configuration else { return }
        let earlier = run
        earlier?.cancel()
        runNumber += 1
        let number = runNumber
        clear()
        state = .connecting
        run = Task { [weak self, engine, store, delays] in
            // One radio takes one connection: the earlier one must be gone.
            await earlier?.value
            var failures = 0
            while !Task.isCancelled {
                guard let line = self?.line(configuration) else { return }
                let statuses = await engine.core.useRadio(line, store: store)
                var failure: RadioFailure?
                for await status in statuses {
                    if case .on = status { failures = 0 }
                    if case .off(let reason) = status { failure = reason }
                    guard let self, self.runNumber == number else { break }
                    self.take(status)
                }
                // Ended without a failure: somebody turned it off or took its place.
                guard !Task.isCancelled, let failure else { return }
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

    /// Follows the radio.
    private func take(_ status: RadioStatus) {
        switch status {
        case .on(let settings): state = .connected(settings)
        case .powerReduced(let reduction): powerReduction = reduction
        case .waitingForAirtime(let until): airtimeWait = AirtimeWait(until: until)
        case .resumed: airtimeWait = nil
        case .off(let failure):
            clear()
            if failure == nil { state = .off }
        }
    }

    /// Shows why the connection ended.
    private func failed(_ failure: RadioFailure, retryAfter delay: TimeInterval?, number: Int) {
        guard runNumber == number else { return }
        state = .failed(failure, retryAt: delay.map { Date().addingTimeInterval($0) })
    }

    /// Forgets what belonged to one connection.
    private func clear() {
        airtimeWait = nil
        powerReduction = nil
    }

    /// Writes the choice.
    private func save() {
        guard let configuration, let data = try? JSONEncoder().encode(configuration) else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

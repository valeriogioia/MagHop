// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("The radio of this device")
@MainActor
struct RadioModelTests {
    /// SF8 at 125 kHz in the band of 1 %, without a limit in the radio.
    private static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)
    private static let way = RadioConfiguration.Way.wifi(host: "radio.local", port: 7633)

    /// A model with pretended connections, and those it made.
    @MainActor
    private final class Bench {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("radio-model-\(UUID().uuidString)")
        let store = RadioStore()
        let clock = ManualClock()
        private(set) var lines: [FakeLine] = []

        /// Creates a model as at a start of the app.
        func model() -> RadioModel {
            let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(), now: clock.now)
            return RadioModel(engine: engine, directory: directory, store: store, delays: [0.05]) { [unowned self] _ in
                let line = FakeLine(clock: clock)
                lines.append(line)
                return line
            }
        }

        /// Waits until the connection `number` was made and started, and turns its radio on.
        func turnOn(_ number: Int) async {
            #expect(await until { self.lines.count == number })
            #expect(await until { self.lines[number - 1].state.withLock { $0.continuation != nil } })
            lines[number - 1].say(.session(.ready(RadioModelTests.settings)))
        }

        /// Removes the files.
        func finish() { try? FileManager.default.removeItem(at: directory) }
    }

    /// The limit of the band goes to the radio too.
    @Test func limitsTheRadioByItsBand() {
        var configuration = RadioConfiguration(way: Self.way, settings: Self.settings)
        #expect(configuration.settings.longAirtimeLimit == 100)
        configuration.settings.frequency = 869_525_000
        #expect(configuration.settings.longAirtimeLimit == 1000)
    }

    /// The choice is remembered, connected again after a restart, and gone once removed.
    @Test func remembersTheRadio() async {
        let bench = Bench()
        let first = bench.model()
        first.connectSaved()
        #expect(first.state == .off)
        first.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { first.state == .connected(Self.settings) })

        let second = bench.model()
        #expect(second.configuration == first.configuration)
        second.connectSaved()
        await bench.turnOn(2)
        #expect(await until { second.state == .connected(Self.settings) })
        second.remove()
        #expect(second.state == .off)
        #expect(await until { bench.lines[1].reading == nil })
        #expect(bench.model().configuration == nil)
        bench.finish()
    }

    /// A broken connection is made again; one the user has to do something about is not.
    @Test func connectsAgainOnlyWhenItHelps() async throws {
        let bench = Bench()
        let model = bench.model()
        model.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model.state == .connected(Self.settings) })
        bench.lines[0].say(.closed(.lost(nil)))
        await bench.turnOn(2)
        #expect(await until { model.state == .connected(Self.settings) })
        bench.lines[1].say(.closed(.pairingRemoved))
        #expect(await until { model.state == .failed(.transport(.pairingRemoved), retryAt: nil) })
        try await Task.sleep(for: .milliseconds(200))
        #expect(bench.lines.count == 2)
        bench.finish()
    }

    /// Discarding the model turns the radio off: the engine of another identity needs it.
    @Test func letsGoOfTheRadio() async {
        let bench = Bench()
        var model: RadioModel? = bench.model()
        model?.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model?.state == .connected(Self.settings) })
        model = nil
        #expect(await until { bench.lines[0].reading == nil })
        bench.finish()
    }
}

/// Polls a condition on the main actor for up to 20 seconds.
@MainActor
private func until(_ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

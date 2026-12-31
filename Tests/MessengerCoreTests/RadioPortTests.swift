// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import os
import RNSKit
import Testing

/// A radio that takes packets one at a time, on the clock of the test.
final class FakeLine: RadioLine {
    /// What the lock protects.
    struct State {
        var reading: RadioReading?
        var sent: [Data] = []
        var freeAt = Date.distantPast
        var error: RNodeSession.SendError?
        var continuation: AsyncStream<RadioConnection.Event>.Continuation?
        /// Whether `stop()` was called.
        var isStopped = false
        /// Whether the connection ends only when the test says so, as over a slow network.
        var closesLate = false
    }

    let state = OSAllocatedUnfairLock(initialState: State())
    let clock: ManualClock

    /// Creates a radio that is off.
    init(clock: ManualClock) {
        self.clock = clock
    }

    var reading: RadioReading? { state.withLock { $0.reading } }
    var sent: [Data] { state.withLock { $0.sent } }

    func start() -> AsyncStream<RadioConnection.Event> {
        let (stream, continuation) = AsyncStream<RadioConnection.Event>.makeStream()
        state.withLock { $0.continuation = continuation }
        return stream
    }

    /// Passes an event on; the radio is on from `ready` on.
    func say(_ event: RadioConnection.Event) {
        let continuation = state.withLock { state in
            if case .session(.ready(let settings)) = event { state.reading = RadioReading(settings: settings) }
            if case .closed = event { state.reading = nil }
            return state.continuation
        }
        continuation?.yield(event)
    }

    func send(_ packet: Data) throws(RNodeSession.SendError) -> Date {
        let now = clock.now()
        let result: Result<Date, RNodeSession.SendError> = state.withLock { state in
            if let error = state.error { return .failure(error) }
            guard state.freeAt <= now else { return .failure(.busy(until: state.freeAt)) }
            state.sent.append(packet)
            state.freeAt = now.addingTimeInterval(1)
            return .success(state.freeAt)
        }
        return try result.get()
    }

    func stop() {
        let closesLate = state.withLock { state in
            state.isStopped = true
            return state.closesLate
        }
        if !closesLate { say(.closed(nil)) }
    }
}

@Suite("Our radio as the engine uses it")
struct RadioPortTests {
    /// SF8 at 125 kHz in a band of 1 %.
    private static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

    /// A radio that is on, and its port with the event `ready` already read.
    private func open(budget: RadioBudget = RadioBudget(), clock: ManualClock) async -> (RadioPort, FakeLine, AsyncStream<RadioPort.Event>) {
        let line = FakeLine(clock: clock)
        let port = RadioPort(line: line, store: RadioStore(record: .init(budget: budget)), runsTimer: false, now: { clock.now() })
        let stream = port.start()
        var events = stream.makeAsyncIterator()
        line.say(.session(.ready(Self.settings)))
        let first = await events.next()
        #expect(first == .ready(Self.settings))
        return (port, line, stream)
    }

    /// Nothing is taken before the radio is on, then packets go one after the other as the radio has
    /// room, and an urgent one passes those that still wait here.
    @Test func handsOverInTurn() async throws {
        let clock = ManualClock()
        let off = RadioPort(line: FakeLine(clock: clock), store: RadioStore(), runsTimer: false, now: { clock.now() })
        #expect(off.add(Data(count: 100), for: .text) == false)
        let (port, line, stream) = await open(clock: clock)
        var events = stream.makeAsyncIterator()
        let id = UUID()
        #expect(port.add(Data(repeating: 1, count: 100), for: .text, id: id))
        #expect(await events.next() == .handedOver(id, leavesAt: clock.now().addingTimeInterval(1)))
        port.add(Data(repeating: 2, count: 100), for: .background)
        port.add(Data(repeating: 3, count: 100), for: .confirmation(.stranger))
        #expect(line.sent.map(\.first) == [1])
        for _ in 0 ..< 2 {
            clock.advance(by: 1)
            port.pump()
        }
        #expect(line.sent.map(\.first) == [1, 3, 2])
        let airtime = try #require(Self.settings.airtime(ofPacket: 100))
        #expect(abs(port.store.record.budget.used(at: clock.now()) - 3 * airtime) < 0.001)
    }

    /// With the budget used up a text waits, the time is told once, and it goes by itself then.
    @Test func waitsForAirtime() async {
        let clock = ManualClock()
        var budget = RadioBudget()
        budget.record(.text, airtime: 34.1, at: clock.now())
        let free = clock.now().addingTimeInterval(3600)
        clock.advance(by: 60)
        let (port, line, stream) = await open(budget: budget, clock: clock)
        var events = stream.makeAsyncIterator()
        let id = UUID()
        port.add(Data(count: 200), for: .text, id: id)
        port.pump()
        #expect(await events.next() == .waiting(until: free))
        #expect(line.sent.isEmpty)
        clock.advance(by: 3540)
        port.pump()
        #expect(await events.next() == .resumed)
        #expect(await events.next() == .handedOver(id, leavesAt: free.addingTimeInterval(1)))
    }

    /// At the limit of the radio itself no time is given.
    @Test func givesNoTimeForTheRadio() async {
        let clock = ManualClock()
        let (port, line, stream) = await open(clock: clock)
        var events = stream.makeAsyncIterator()
        line.state.withLock { $0.error = .airtimeLimit }
        port.add(Data(count: 200), for: .text)
        #expect(await events.next() == .waiting(until: nil))
        #expect(port.store.record.budget.used(at: clock.now()) == 0)
    }

    /// A packet that is taken back does not go, and one the radio cannot carry is reported.
    @Test func takesPacketsBack() async {
        let clock = ManualClock()
        let (port, line, stream) = await open(clock: clock)
        var events = stream.makeAsyncIterator()
        #expect(port.add(Data(count: 600), for: .text) == false)
        let id = UUID()
        port.add(Data(count: 20), for: .background, id: id, delay: 2)
        port.remove(id)
        clock.advance(by: 3)
        port.pump()
        #expect(line.sent.isEmpty)
        line.state.withLock { $0.error = .invalidLength(20) }
        port.add(Data(count: 20), for: .text, id: id)
        #expect(await events.next() == .dropped(id))
    }

    /// What is heard is passed on, and the end tells the reason of the session before the one of the
    /// connection.
    @Test func reportsTheEnd() async {
        let clock = ManualClock()
        let (_, line, stream) = await open(clock: clock)
        var events = stream.makeAsyncIterator()
        line.say(.session(.packet(Data([1, 2]), .init(rssi: -90, snr: 5))))
        #expect(await events.next() == .heard(Data([1, 2]), .init(rssi: -90, snr: 5)))
        line.say(.session(.failed(.restarted)))
        line.say(.closed(nil))
        #expect(await events.next() == .closed(.session(.restarted)))
        #expect(await events.next() == nil)
    }

    /// The airtime outlives the app, and a file that cannot be read never gives a fresh hour.
    @Test func keepsTheAirtimeInItsFile() async throws {
        let clock = ManualClock()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("radio-\(UUID().uuidString)/airtime.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = RadioStore(file: file, wall: { clock.now() })
        #expect(store.record == RadioStore.Record())
        let line = FakeLine(clock: clock)
        let port = RadioPort(line: line, store: store, runsTimer: false, now: { clock.now() })
        var events = port.start().makeAsyncIterator()
        line.say(.session(.ready(Self.settings)))
        #expect(await events.next() == .ready(Self.settings))
        port.add(Data(count: 200), for: .text)
        let used = store.record.budget.used(at: clock.now())
        #expect(used > 0)
        #expect(RadioStore(file: file, wall: { clock.now() }).record.budget.used(at: clock.now()) == used)

        try Data("no record".utf8).write(to: file)
        for _ in 0 ..< 2 {
            let damaged = RadioStore(file: file, wall: { clock.now() }).record.budget
            #expect(damaged.decision(for: .confirmation(.stranger), airtime: 0.1, limit: RadioBudget.wideLimit, at: clock.now()) != .now)
            #expect(damaged.used(at: clock.now().addingTimeInterval(3601)) == 0)
        }
    }

    /// A clock that is set changes nothing while the app runs. After a restart the shorter of the two
    /// times counts, and the hour before a restart of the device counts again for an hour at most.
    @Test func believesNoClockThatWasSet() throws {
        let wall = ManualClock()
        let uptime = OSAllocatedUnfairLock(initialState: 5000.0)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("radio-\(UUID().uuidString)/airtime.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        /// Opens the store as a start of the app does.
        func open() -> RadioStore { RadioStore(file: file, wall: { wall.now() }, uptime: { uptime.withLock { $0 } }) }
        /// Seconds used, on the clock of the store.
        func used(_ store: RadioStore) -> TimeInterval { store.record.budget.used(at: store.time(at: wall.now())) }

        let store = open()
        store.update { $0.budget.record(.text, airtime: 30, at: store.time(at: wall.now())) }
        wall.advance(by: 86_400)
        #expect(used(store) == 30)
        wall.advance(by: -2 * 86_400)
        #expect(used(store) == 30)
        uptime.withLock { $0 += 1800 }
        #expect(used(store) == 30)

        // Set forward by a day between two starts, then back by two.
        wall.advance(by: 86_400)
        #expect(used(open()) == 30)
        wall.advance(by: -2 * 86_400)
        let later = open()
        #expect(used(later) == 30)
        uptime.withLock { $0 += 3601 }
        #expect(used(later) == 0)

        // The device restarted: nothing says how long it was off but the clock that anybody can set.
        later.update { $0.budget.record(.text, airtime: 20, at: later.time(at: wall.now())) }
        wall.advance(by: 86_400)
        uptime.withLock { $0 = 60 }
        let restarted = open()
        #expect(used(restarted) == 20)
        uptime.withLock { $0 += 3541 }
        #expect(used(restarted) == 0)
    }

    /// Entries from the future, left by a clock that was set back, block for an hour at most.
    @Test func correctsTheFuture() async {
        let clock = ManualClock()
        let (port, line, _) = await open(budget: .usedUp(at: clock.now().addingTimeInterval(86_400)), clock: clock)
        port.add(Data(count: 200), for: .text)
        for _ in 0 ..< 61 {
            clock.advance(by: 60)
            port.pump()
        }
        #expect(line.sent.count == 1)
    }

    /// A packet that is longer than its use may ever be is refused, and the others go.
    @Test func refusesWhatNeverFits() async {
        let clock = ManualClock()
        let line = FakeLine(clock: clock)
        let port = RadioPort(line: line, store: RadioStore(), runsTimer: false, now: { clock.now() })
        var events = port.start().makeAsyncIterator()
        // A packet of 500 bytes takes longer than the 34.2 s that texts have in an hour.
        line.say(.session(.ready(RNodeSettings(frequency: 867_200_000, bandwidth: 62_500, txPower: 14, spreadingFactor: 12, codingRate: 5))))
        _ = await events.next()
        #expect(!port.add(Data(count: 500), for: .text))
        #expect(!port.fits(500, for: .text) && port.fits(100, for: .text))
        #expect(port.add(Data(count: 100), for: .text))
        #expect(line.sent.map(\.count) == [100])
    }

    /// A confirmation that waited for too long is reported, so that it does not count as sent.
    @Test func reportsExpiredConfirmations() async {
        let clock = ManualClock()
        let (port, line, stream) = await open(clock: clock)
        var events = stream.makeAsyncIterator()
        line.state.withLock { $0.error = .airtimeLimit }
        let id = UUID()
        port.add(Data(count: 100), for: .confirmation(.stranger), id: id)
        #expect(await events.next() == .waiting(until: nil))
        clock.advance(by: 61)
        port.pump()
        #expect(await events.next() == .dropped(id))
    }
}

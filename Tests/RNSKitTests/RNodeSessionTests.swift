// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import RNSKit
import Testing

@Suite("RNode radio")
struct RNodeSessionTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static let settings = RNodeSettings(
        frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5,
        longAirtimeLimit: 100
    )

    /// A session and a radio, connected, with a clock.
    private struct Bench {
        var session: RNodeSession
        var radio = FakeRNode()
        var now = RNodeSessionTests.start
        var events: [RNodeSession.Event] = []

        /// Creates a bench that has not started.
        init(settings: RNodeSettings = RNodeSessionTests.settings, keepalive: TimeInterval? = nil) {
            session = RNodeSession(settings: settings, keepaliveInterval: keepalive)
        }

        /// Carries the bytes of an output to the radio, its answers back, and so on until it is quiet.
        mutating func exchange(_ output: RNodeSession.Output) {
            var output = output
            while true {
                events += output.events
                guard !output.bytes.isEmpty else { return }
                let answer = radio.answer(output.bytes)
                output = session.receive(answer, at: now)
            }
        }

        /// Starts the session.
        mutating func start() {
            exchange(session.start(at: now))
        }

        /// Lets time pass with four ticks a second.
        mutating func wait(_ seconds: TimeInterval) {
            for _ in 0 ..< Int(seconds * 4) {
                now += 0.25
                exchange(session.tick(at: now))
            }
        }

        /// Lets the radio say something by itself.
        mutating func hear(_ command: UInt8, _ value: [UInt8]) {
            exchange(session.receive(FakeRNode.frame(command, value), at: now))
        }

        /// The failure of the session, if any.
        var failure: RNodeSession.Failure? {
            if case .failed(let failure) = session.state { return failure }
            return nil
        }
    }

    // MARK: - Detection and settings

    @Test("A radio is found, configured, and turned on after it confirmed every setting")
    func becomesReady() {
        var bench = Bench()
        bench.start()
        let device = RNodeSession.Device(
            firmware: .init(major: 1, minor: 86), board: 0x3F, platform: 0x80, microcontroller: 0x81
        )
        #expect(bench.events == [.detected(device), .ready(Self.settings)])
        #expect(bench.session.state == .ready(Self.settings))
        #expect(bench.radio.isOn)
        #expect(bench.radio.longLimit == 100)
        // On only after the last setting.
        #expect(bench.radio.commands.suffix(8) == [1, 2, 3, 4, 5, 0x0B, 0x0C, 6])
    }

    @Test("The commands are those of the reference")
    func commandsMatchReference() throws {
        let vectors = try RNodeVectors.load()
        for vector in vectors.settings {
            let expected = try bytes(vector.commands)
            var session = RNodeSession(settings: vector.value)
            var radio = FakeRNode()
            let question = session.start(at: Self.start)
            let written = session.receive(radio.answer(question.bytes), at: Self.start).bytes
            #expect(written == expected, "\(vector.frequency)")
            let bitrate = try #require(vector.value.nominalBitrate)
            #expect(abs(bitrate - vector.bitrate) < 0.01)
        }
        var bench = Bench()
        bench.start()
        #expect(bench.session.stop(at: bench.now).bytes.hex == vectors.leaving)
        #expect(bench.session.state == .stopped)
    }

    @Test("A radio left on with a power below its amplifier table is turned off first")
    func radioLeftOn() {
        var settings = Self.settings
        settings.txPower = 5
        var bench = Bench(settings: settings)
        bench.radio.isOn = true
        bench.start()
        #expect(bench.session.state == .ready(settings))
    }

    @Test("A setting the radio does not take over ends the session, with the radio off")
    func rejectedSettings() {
        for power: UInt8 in [15, 0xFF] {
            var bench = Bench()
            bench.radio.behavior.reportedPower = power
            bench.start()
            #expect(bench.failure == .settingsRejected([.txPower]))
            #expect(bench.session.reportedSettings?.txPower == power)
            #expect(bench.session.powerReduction == nil)
            #expect(!bench.radio.isOn)
        }

        var bench = Bench()
        bench.radio.behavior.frequencyOffset = 101
        bench.start()
        #expect(bench.failure == .settingsRejected([.frequency]))

        bench = Bench()
        bench.radio.behavior.frequencyOffset = -100
        bench.start()
        #expect(bench.failure == nil)
    }

    @Test("A frequency that the chip rounds stays the one asked for", arguments: [-61, 61])
    func roundedFrequency(offset: Int) {
        let settings = RNodeSettings(frequency: 869_525_000, bandwidth: 250_000, txPower: 14, spreadingFactor: 8, codingRate: 5)
        var bench = Bench(settings: settings)
        bench.radio.behavior.frequencyOffset = offset
        bench.start()
        #expect(bench.session.state == .ready(settings))
        #expect(bench.events.last == .ready(settings))
        #expect(bench.session.reportedSettings?.frequency == UInt32(869_525_000 + offset))
        // Told again it is no change.
        bench.hear(0x01, FakeRNode.four(UInt32(869_525_000 + offset)))
        #expect(bench.session.state == .ready(settings))
    }

    @Test("A lower transmit power that the radio confirms is taken over, and told once")
    func reducedPower() {
        var settings = Self.settings
        settings.txPower = 20
        var bench = Bench(settings: settings)
        bench.radio.behavior.maximumPower = 17
        bench.start()
        var confirmed = settings
        confirmed.txPower = 17
        let reduction = RNodeSession.PowerReduction(requested: 20, confirmed: 17)
        #expect(bench.session.state == .ready(confirmed))
        #expect(bench.events.suffix(2) == [.ready(confirmed), .powerReduced(reduction)])
        #expect(bench.session.powerReduction == reduction)
        #expect(bench.session.settings.txPower == 20)

        // The same value again changes nothing, any other one is an unexpected change.
        let count = bench.events.count
        bench.hear(0x03, [17])
        #expect(bench.events.count == count)
        for power: UInt8 in [16, 20] {
            var changed = bench
            changed.hear(0x03, [power])
            #expect(changed.failure == .settingsChanged([.txPower]))
            #expect(changed.session.powerReduction == nil)
        }
    }

    @Test("A transmit power without an answer is not taken for a reduction")
    func missingPower() {
        var bench = Bench()
        bench.radio.behavior.unanswered = [0x03]
        bench.start()
        bench.wait(7)
        #expect(bench.failure == .settingsNotConfirmed)
        #expect(bench.session.powerReduction == nil)
        #expect(!bench.radio.isOn)
    }

    @Test("Every airtime limit of the firmware's fractions is accepted, but never a missing one")
    func airtimeLimits() {
        for limit: UInt16 in 1 ... 2_500 {
            var settings = Self.settings
            settings.longAirtimeLimit = limit
            var bench = Bench(settings: settings)
            bench.start()
            let reported = bench.radio.longLimit
            #expect((bench.failure == nil) == (reported > 0), "limit \(limit), reported \(reported)")
        }
    }

    @Test("Settings outside their range are refused before anything is written")
    func invalidSettings() {
        var bench = Bench(settings: RNodeSettings(
            frequency: 1, bandwidth: 0, txPower: 99, spreadingFactor: 13, codingRate: 4, longAirtimeLimit: 10_000
        ))
        bench.start()
        #expect(bench.failure == .invalidSettings([
            .frequency, .bandwidth, .txPower, .spreadingFactor, .codingRate, .longAirtimeLimit,
        ]))
        #expect(bench.radio.commands.isEmpty)
        #expect(bench.session.settings.airtime(ofPacket: 10) == nil)
    }

    @Test("Silence, old firmware, a missing answer and a radio that stays off each have their failure")
    func failuresBeforeReady() {
        var bench = Bench()
        bench.radio.behavior.unanswered = [0x08]
        bench.start()
        bench.wait(4.5)
        #expect(bench.failure == nil)
        #expect(bench.radio.commands.filter { $0 == 0x08 }.count == 4)
        bench.wait(1)
        #expect(bench.failure == .notDetected)

        bench = Bench()
        bench.radio.behavior.version = [1, 51]
        bench.start()
        #expect(bench.failure == .firmwareTooOld(.init(major: 1, minor: 51)))

        bench = Bench()
        bench.radio.behavior.unanswered = [0x05]
        bench.start()
        bench.wait(3)
        #expect(bench.session.state == .configuring)
        bench.radio.behavior.unanswered = []
        bench.wait(2)
        #expect(bench.session.state == .ready(Self.settings))

        bench = Bench()
        bench.radio.behavior.unanswered = [0x05]
        bench.start()
        bench.wait(7)
        #expect(bench.failure == .settingsNotConfirmed)
        #expect(!bench.radio.isOn)

        bench = Bench()
        bench.radio.behavior.turnsOn = false
        bench.start()
        #expect(bench.failure == .radioOff)
    }

    @Test("A restart, a radio turned off, a fatal error or a changed setting ends a ready session")
    func failuresWhenReady() {
        let cases: [(UInt8, [UInt8], RNodeSession.Failure)] = [
            (0x55, [0xF8], .restarted), (0x06, [0], .radioOff), (0x90, [2], .hardware(2)),
            (0x04, [9], .settingsChanged([.spreadingFactor])),
        ]
        for (command, value, failure) in cases {
            var bench = Bench()
            bench.start()
            bench.hear(command, value)
            #expect(bench.failure == failure)
            #expect(bench.events.last == .failed(failure))
            #expect(throws: RNodeSession.SendError.notReady) { try bench.session.send(Data([1]), at: bench.now) }
        }
        var bench = Bench()
        bench.start()
        bench.hear(0x90, [5])
        #expect(bench.events.last == .warning(5))
        #expect(bench.failure == nil)
    }

    // MARK: - Packets

    @Test("Packets go both ways, with the signal of each one heard")
    func packets() throws {
        var bench = Bench()
        bench.start()
        let packet = Data([0xC0, 0xDB, 1, 2])
        bench.exchange(try bench.session.send(packet, at: bench.now))
        #expect(bench.radio.packets == [[UInt8](packet)])

        bench.hear(0x23, [57])
        bench.hear(0x24, [0xEC])
        bench.hear(0x00, [9, 0xC0])
        bench.hear(0x00, [8])
        #expect(bench.events.suffix(2) == [
            .packet(Data([9, 0xC0]), .init(rssi: -100, snr: -5)), .packet(Data([8]), .init(rssi: nil, snr: nil)),
        ])
        #expect(bench.session.statistics.packetsReceived == 2)
        #expect(bench.session.statistics.packetsSent == 1)
        for length in [0, 509] {
            #expect(throws: RNodeSession.SendError.invalidLength(length)) {
                try bench.session.send(Data(count: length), at: bench.now)
            }
        }
    }

    @Test("The radio never holds more than two full packets, and takes the next one in time")
    func holdsFewPackets() throws {
        var bench = Bench()
        bench.start()
        let packet = Data(repeating: 1, count: 500)
        _ = try bench.session.send(packet, at: bench.now)
        _ = try bench.session.send(packet, at: bench.now)
        let error = #expect(throws: RNodeSession.SendError.self) { try bench.session.send(packet, at: bench.now) }
        guard case .busy(let until) = error else {
            Issue.record("expected busy, got \(String(describing: error))")
            return
        }
        let airtime = try #require(Self.settings.airtime(ofPacket: 500))
        let wait = until.timeIntervalSince(bench.now)
        #expect(wait > airtime && wait < airtime + 1)
        #expect(throws: RNodeSession.SendError.self) {
            try bench.session.send(packet, at: until.addingTimeInterval(-0.01))
        }
        #expect(throws: Never.self) { try bench.session.send(packet, at: until) }
    }

    @Test("At its airtime limit the radio gets nothing, and what it holds stays there")
    func airtimeLimitReached() throws {
        var bench = Bench()
        bench.start()
        let packet = Data(repeating: 1, count: 500)
        _ = try bench.session.send(packet, at: bench.now)
        _ = try bench.session.send(packet, at: bench.now)
        bench.hear(0x25, [0, 0, 0, 100, 0, 0, 0, 0, 60, 50, 0xFF])
        #expect(bench.session.isAtAirtimeLimit)
        #expect(throws: RNodeSession.SendError.airtimeLimit) { try bench.session.send(packet, at: bench.now) }
        bench.wait(60)
        bench.hear(0x25, [0, 0, 0, 99, 0, 0, 0, 0, 60, 50, 0xFF])
        #expect(!bench.session.isAtAirtimeLimit)
        #expect(throws: RNodeSession.SendError.self) { try bench.session.send(packet, at: bench.now) }
        bench.wait(4)
        #expect(throws: Never.self) { try bench.session.send(packet, at: bench.now) }
    }

    @Test("A full queue is asked for room until it has some")
    func fullQueue() throws {
        var bench = Bench()
        bench.start()
        bench.radio.hasRoom = false
        bench.hear(0x90, [4])
        bench.wait(3)
        #expect(bench.radio.commands.filter { $0 == 0x0F }.count == 3)
        #expect(throws: RNodeSession.SendError.self) { try bench.session.send(Data([1]), at: bench.now) }
        bench.radio.hasRoom = true
        bench.wait(1)
        #expect(throws: Never.self) { try bench.session.send(Data([1]), at: bench.now) }
        bench.wait(3)
        #expect(bench.radio.commands.filter { $0 == 0x0F }.count == 4)
    }

    // MARK: - Connection over Wi-Fi

    @Test("Over Wi-Fi a quiet connection gets keepalives in time, and a dead one is noticed")
    func keepalive() {
        var bench = Bench(keepalive: RNodeSession.wifiKeepaliveInterval)
        bench.start()
        let before = bench.radio.commands.count
        bench.wait(60)
        #expect(bench.failure == nil)
        #expect(bench.radio.commands.count - before == 17)
        bench.radio.behavior.unanswered = [0x08]
        bench.wait(14)
        #expect(bench.failure == nil)
        bench.wait(5)
        #expect(bench.failure == .silent)
    }

    @Test("Over Bluetooth nothing is written while nothing happens")
    func noKeepaliveOverBluetooth() {
        var bench = Bench()
        bench.start()
        let before = bench.radio.commands.count
        bench.wait(120)
        #expect(bench.radio.commands.count == before)
        #expect(bench.failure == nil)
    }

    // MARK: - Reports

    @Test("Reports about channel, preamble, battery and temperature are kept")
    func reports() {
        var bench = Bench()
        bench.start()
        bench.hear(0x25, [0x01, 0x4D, 0, 50, 0x27, 0x10, 0xFF, 0xFF, 57, 40, 0xFF])
        bench.hear(0x26, [8, 0, 1, 0xE8, 0, 18, 0, 37, 0, 24, 0, 48])
        bench.hear(0x27, [2, 200])
        bench.hear(0x29, [155])
        let statistics = bench.session.statistics
        #expect(statistics.shortAirtime == 0.0333)
        #expect(statistics.longAirtime == 0.005)
        #expect(statistics.shortChannelLoad == 1)
        #expect(statistics.longChannelLoad == 1)
        #expect(statistics.currentRSSI == -100)
        #expect(statistics.noiseFloor == -117)
        #expect(statistics.preambleSymbols == 18)
        #expect(statistics.batteryState == .charging)
        #expect(statistics.batteryPercent == 100)
        #expect(statistics.temperature == 35)
        bench.hear(0x26, [8, 0, 1, 0xE8, 0xFF, 0xFF, 0, 37, 0, 24, 0, 48])
        #expect(bench.session.statistics.preambleSymbols == nil)
    }

    // MARK: - Airtime

    @Test("Airtime follows Semtech's formula")
    func airtime() throws {
        // By hand, for SF7, 125 kHz, 4/5: 1.024 ms a symbol, a preamble of 24 symbols (24 ms).
        // 10 bytes and the header: 24 + 4.25 + 8 + ceil((88 + 16 - 28 + 28) / 28) * 5 = 56.25 symbols.
        var settings = Self.settings
        settings.spreadingFactor = 7
        #expect(settings.expectedPreambleSymbols == 24)
        #expect(abs(try #require(settings.airtime(ofPacket: 10)) - 0.0576) < 0.000_001)
        // SF12 with the low data rate optimization: 32.768 ms, 18 + 4.25 + 8 + ceil(84 / 40) * 5.
        settings.spreadingFactor = 12
        #expect(abs(try #require(settings.airtime(ofPacket: 10)) - 45.25 * 0.032_768) < 0.000_001)
        // SF11 at 125 kHz stays without it in the firmware: ceil(88 / 44) = 2 blocks of 5.
        settings.spreadingFactor = 11
        #expect(abs(try #require(settings.airtime(ofPacket: 10)) - 40.25 * 0.016_384) < 0.000_001)
    }

    @Test("A packet over 254 bytes costs a second frame")
    func splitAirtime() throws {
        let one = try #require(Self.settings.airtime(ofPacket: 254))
        let two = try #require(Self.settings.airtime(ofPacket: 255))
        let smallest = try #require(Self.settings.airtime(ofPacket: 1))
        #expect(abs(two - one - smallest) < 0.000_001)
        #expect(abs(try #require(Self.settings.airtime(ofPacket: 500)) - 1.43) < 0.01)
    }

    // MARK: - Hostile input

    @Test("Random and damaged bytes never crash a session, and never make an unconfirmed radio ready")
    func hostileBytes() throws {
        var generator = SeededGenerator(seed: FuzzSettings.seed)
        let commands: [UInt8] = [
            0, 1, 2, 3, 4, 5, 6, 8, 0x0A, 0x0B, 0x0C, 0x0F, 0x23, 0x24, 0x25, 0x26, 0x27, 0x29, 0x47, 0x50, 0x55, 0x90,
        ]
        for iteration in 0 ..< FuzzSettings.iterations {
            var bench = Bench(keepalive: iteration.isMultiple(of: 2) ? 3.5 : nil)
            if iteration.isMultiple(of: 3) { bench.start() } else { _ = bench.session.start(at: bench.now) }
            for _ in 0 ..< 40 {
                let length = Int(generator.next() % 14)
                var input = generator.data(count: length)
                if generator.next() % 4 != 0 {
                    input = FakeRNode.frame(commands[Int(generator.next() % UInt64(commands.count))], [UInt8](input))
                }
                bench.now += Double(generator.next() % 1_000) / 500 - 0.2
                _ = bench.session.receive(offsetSlice(input), at: bench.now)
                _ = bench.session.tick(at: bench.now)
                _ = try? bench.session.send(generator.data(count: Int(generator.next() % 600)), at: bench.now)
                if case .ready(let confirmed) = bench.session.state {
                    #expect(confirmed.spreadingFactor == 8 && confirmed.bandwidth == 125_000)
                }
            }
            _ = bench.session.stop(at: bench.now)
        }
    }
}

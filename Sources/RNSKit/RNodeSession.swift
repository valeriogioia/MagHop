// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The commands of an RNode radio that MagHop uses.
enum RNodeCommand: UInt8 {
    case data = 0x00
    case frequency = 0x01
    case bandwidth = 0x02
    case txPower = 0x03
    case spreadingFactor = 0x04
    case codingRate = 0x05
    case radioState = 0x06
    case detect = 0x08
    case leave = 0x0A
    case shortAirtimeLimit = 0x0B
    case longAirtimeLimit = 0x0C
    case ready = 0x0F
    case packetRSSI = 0x23
    case packetSNR = 0x24
    case channelStatistics = 0x25
    case physicalParameters = 0x26
    case battery = 0x27
    case temperature = 0x29
    case board = 0x47
    case platform = 0x48
    case microcontroller = 0x49
    case firmwareVersion = 0x50
    case reset = 0x55
    case error = 0x90
}

/// The conversation with one RNode radio over one connection, without the connection itself.
///
/// The caller owns the byte stream (Bluetooth LE, TCP, or a test) and the clock. It writes
/// `Output.bytes` in order, passes on what arrives, and calls `tick(at:)` about four times a
/// second. A session serves one connection: after a failure or `stop()`, start a new one.
///
/// The conversation has three parts:
/// 1. *Detecting*: is this an RNode, and is its firmware recent enough?
/// 2. *Configuring*: the radio is turned off if an earlier session left it on, gets every
///    setting, and is turned on only when it reported each of them back.
/// 3. *Ready*: packets go both ways.
///
/// Turning it off first matters on boards with a power amplifier: while such a radio is on, it
/// answers a small transmit power with the lowest one of its amplifier table.
///
/// A radio that cannot reach the transmit power asked for takes over a lower one and reports it.
/// That is no failure: the session goes on with the lower one and says so (`PowerReduction`).
/// More power than asked for is refused, as is any other setting that differs.
///
/// Every byte from the radio is untrusted: a value of the wrong length is ignored.
public struct RNodeSession: Sendable {
    // MARK: - Types

    /// The version of the firmware.
    public struct FirmwareVersion: Sendable, Equatable, Comparable, CustomStringConvertible {
        public let major: UInt8
        public let minor: UInt8

        /// Creates a version.
        public init(major: UInt8, minor: UInt8) {
            self.major = major
            self.minor = minor
        }

        public var description: String { "\(major).\(minor)" }

        /// Orders versions by major, then minor number.
        public static func < (left: Self, right: Self) -> Bool {
            (left.major, left.minor) < (right.major, right.minor)
        }
    }

    /// What the radio said about itself.
    public struct Device: Sendable, Equatable {
        public let firmware: FirmwareVersion
        /// Code of the board, for example `0x3F` for a Heltec LoRa32 V4; nil when not reported.
        public let board: UInt8?
        /// Code of the platform, for example `0x80` for ESP32; nil when not reported.
        public let platform: UInt8?
        /// Code of the microcontroller; nil when not reported.
        public let microcontroller: UInt8?
    }

    /// Where the conversation is.
    public enum State: Sendable, Equatable {
        case idle
        case detecting
        case configuring
        /// Packets go both ways. Carries the settings as the radio reported them.
        case ready(RNodeSettings)
        case failed(Failure)
        case stopped
    }

    /// Why a session ended. The caller closes the connection.
    public enum Failure: Error, Sendable, Equatable {
        /// These settings are outside their range; nothing was sent.
        case invalidSettings([RNodeSettings.Field])
        /// Nothing on this connection answered like an RNode.
        case notDetected
        /// The firmware is older than `minimumFirmware`.
        case firmwareTooOld(FirmwareVersion)
        /// The radio did not take these settings over: it reported other values, which are in
        /// `reportedSettings`. A lower transmit power is none of them.
        case settingsRejected([RNodeSettings.Field])
        /// The radio reported other values for these settings than those it had confirmed, without
        /// being asked: something else changed them.
        case settingsChanged([RNodeSettings.Field])
        /// The radio did not report every setting, or that it is on, in time.
        case settingsNotConfirmed
        /// The radio did not turn on, or turned off.
        case radioOff
        /// The radio restarted and lost its settings.
        case restarted
        /// The radio reported an error it does not recover from. Carries its code.
        case hardware(UInt8)
        /// Nothing arrived for too long.
        case silent
    }

    /// A transmit power that the radio took over lower than asked for, in dBm.
    public struct PowerReduction: Sendable, Equatable {
        public let requested: UInt8
        public let confirmed: UInt8

        /// Creates a record of two powers.
        public init(requested: UInt8, confirmed: UInt8) {
            self.requested = requested
            self.confirmed = confirmed
        }
    }

    /// How a packet was heard.
    public struct Reception: Sendable, Equatable {
        /// Signal strength in dBm.
        public let rssi: Int?
        /// Signal to noise ratio in dB.
        public let snr: Double?

        /// Creates a reception.
        public init(rssi: Int?, snr: Double?) {
            self.rssi = rssi
            self.snr = snr
        }
    }

    /// Something the caller should know.
    public enum Event: Sendable, Equatable {
        /// The radio answered, before it was configured.
        case detected(Device)
        /// The radio is on with these settings, as it reported them.
        case ready(RNodeSettings)
        /// The radio is on, with less power than asked for. Comes once, right after `ready`.
        case powerReduced(PowerReduction)
        /// A packet arrived by radio.
        case packet(Data, Reception)
        /// The radio reported a problem and goes on. Carries its code.
        case warning(UInt8)
        /// The session ended.
        case failed(Failure)
    }

    /// What one call asks of the caller.
    public struct Output: Sendable, Equatable {
        /// Bytes to write to the radio, in order; often empty.
        public var bytes = Data()
        /// Events, in order.
        public var events: [Event] = []

        /// Creates an output that asks for nothing.
        public init() {}
    }

    /// Why a packet was not taken. It was not sent, and the caller keeps it.
    public enum SendError: Error, Sendable, Equatable {
        /// The session is not ready.
        case notReady
        /// The packet is empty or longer than `maximumPacketLength`.
        case invalidLength(Int)
        /// The radio still holds earlier packets; try again at this time.
        case busy(until: Date)
        /// The radio reached one of its airtime limits and holds its packets back.
        case airtimeLimit
    }

    /// The state of a battery.
    public enum BatteryState: UInt8, Sendable {
        case unknown = 0
        case discharging = 1
        case charging = 2
        case charged = 3
    }

    /// Counters and the latest reports of the radio. A report is nil until it arrived.
    public struct Statistics: Sendable, Equatable {
        /// Packets handed to the radio.
        public internal(set) var packetsSent = 0
        /// Bytes of these packets, without framing.
        public internal(set) var bytesSent = 0
        /// Seconds of airtime of these packets, calculated.
        public internal(set) var airtimeSent: TimeInterval = 0
        /// Packets heard.
        public internal(set) var packetsReceived = 0
        /// Bytes of these packets, without framing.
        public internal(set) var bytesReceived = 0
        /// Share of about the last 15 seconds that this radio transmitted, 0 to 1.
        public internal(set) var shortAirtime: Double?
        /// Share of the last hour that this radio transmitted, 0 to 1.
        public internal(set) var longAirtime: Double?
        /// Share of about the last 15 seconds that the channel was in use by anybody, 0 to 1.
        public internal(set) var shortChannelLoad: Double?
        /// Share of the last hour that the channel was in use by anybody, 0 to 1.
        public internal(set) var longChannelLoad: Double?
        /// Signal strength on the channel now, in dBm.
        public internal(set) var currentRSSI: Int?
        /// Signal strength without anybody transmitting, in dBm.
        public internal(set) var noiseFloor: Int?
        /// Symbols of the preamble.
        public internal(set) var preambleSymbols: Int?
        public internal(set) var batteryState: BatteryState?
        /// Charge of the battery, 0 to 100.
        public internal(set) var batteryPercent: Int?
        /// Temperature of the board in degrees Celsius.
        public internal(set) var temperature: Int?
    }

    // MARK: - Constants

    /// Longest packet an RNode carries, in bytes. Reticulum uses at most
    /// `LinkRequest.defaultMTU` of them on such an interface.
    public static let maximumPacketLength = KISS.Deframer.maximumValueLength
    /// Oldest firmware the reference `RNodeInterface` works with.
    public static let minimumFirmware = FirmwareVersion(major: 1, minor: 52)
    /// Seconds to wait for the radio to say who it is.
    public static let detectTimeout: TimeInterval = 5
    /// Seconds until the first question is asked again.
    static let detectRetryInterval: TimeInterval = 1.5
    /// Seconds each step of the configuration may take.
    public static let configurationTimeout: TimeInterval = 6
    /// Seconds until the commands of a step are sent again.
    static let configurationRetryInterval: TimeInterval = 2
    /// Seconds without a byte to the radio after which a keepalive goes out, for a connection
    /// over Wi-Fi: the firmware closes one that is silent for 6.5 s.
    public static let wifiKeepaliveInterval: TimeInterval = 3.5
    /// Seconds without a byte from the radio, beyond what it needs to transmit, after which a
    /// connection with keepalives counts as lost.
    static let silenceTimeout: TimeInterval = 15
    /// Most bytes handed to the radio and not transmitted yet, by our estimate. Its own queue
    /// holds 5,120 bytes at least and loses the rest without a word. Two full packets keep it
    /// busy, and still let an urgent packet go soon.
    static let maximumBytesInRadio = 2 * maximumPacketLength
    /// Seconds between two questions whether a full queue has room again.
    static let readyRetryInterval: TimeInterval = 1

    private static let detectRequest: UInt8 = 0x73
    private static let detectResponse: UInt8 = 0x46
    private static let resetCode: UInt8 = 0xF8
    /// Asks for the state of the radio instead of changing it, and is the value of `leave`.
    private static let query: UInt8 = 0xFF
    /// The radio reports signal strengths as dBm plus this.
    private static let rssiOffset = 157
    /// The radio reports temperatures as degrees plus this.
    private static let temperatureOffset = 120
    /// Most Hz between the frequency asked for and the one reported, as in the reference: the
    /// chip counts in steps of its own, 61 Hz with an SX127x and 1 Hz with an SX126x.
    private static let frequencyTolerance: UInt32 = 100
    /// Preambles that are believed, in symbols: the firmware needs 375 at most (24 ms at SF5 and
    /// 500 kHz). A damaged report must not make every packet count as minutes of airtime.
    private static let preambleRange = 6 ... 400
    private static let queueFullError: UInt8 = 0x04
    /// Errors the radio does not recover from: it could not start, or could not transmit.
    private static let fatalErrors: Set<UInt8> = [0x01, 0x02]

    // MARK: - State

    /// The settings asked for.
    public let settings: RNodeSettings
    /// Seconds between keepalives, or nil when the connection reports its own end (Bluetooth LE).
    public let keepaliveInterval: TimeInterval?
    /// Where the conversation is.
    public private(set) var state = State.idle
    /// The radio, once it was detected.
    public private(set) var device: Device?
    /// The lower transmit power that the radio confirmed, or nil when it took over the one asked for
    /// or is not ready.
    public var powerReduction: PowerReduction? {
        guard case .ready(let confirmed) = state, confirmed.txPower < settings.txPower else { return nil }
        return PowerReduction(requested: settings.txPower, confirmed: confirmed.txPower)
    }

    /// Counters and the latest reports.
    public private(set) var statistics = Statistics()

    /// The steps of the configuration.
    private enum Step {
        case turningOff
        case settings
        case turningOn
    }

    /// The settings the radio reported since they were last sent.
    private struct Reports {
        var frequency: UInt32?
        var bandwidth: UInt32?
        var txPower: UInt8?
        var spreadingFactor: UInt8?
        var codingRate: UInt8?
        var shortAirtimeLimit: UInt16?
        var longAirtimeLimit: UInt16?
    }

    /// A packet the radio holds, by our estimate.
    private struct HeldPacket {
        let length: Int
        var leavesAt: Date
    }

    private var deframer = KISS.Deframer()
    private var step = Step.turningOff
    private var stepStartedAt = Date.distantPast
    private var lastRequestAt = Date.distantPast
    private var lastWriteAt = Date.distantPast
    private var lastByteAt = Date.distantPast
    private var isRNode = false
    private var firmware: FirmwareVersion?
    private var board: UInt8?
    private var platform: UInt8?
    private var microcontroller: UInt8?
    private var isRadioOn: Bool?
    private var reports = Reports()
    private var packetRSSI: Int?
    private var packetSNR: Double?
    private var held: [HeldPacket] = []
    private var heldUpdatedAt = Date.distantPast
    private var isQueueFull = false
    private var lastReadyQuestionAt = Date.distantPast

    /// Creates a session for one connection.
    ///
    /// - Parameters:
    ///   - settings: The settings the radio must take over.
    ///   - keepaliveInterval: `wifiKeepaliveInterval` for a connection over Wi-Fi, nil for
    ///     Bluetooth LE.
    public init(settings: RNodeSettings, keepaliveInterval: TimeInterval? = nil) {
        self.settings = settings
        self.keepaliveInterval = keepaliveInterval
    }

    // MARK: - Calls

    /// Begins the conversation. Call once, when the connection is open.
    public mutating func start(at now: Date) -> Output {
        var output = Output()
        guard state == .idle else { return output }
        let invalid = settings.invalidFields
        guard invalid.isEmpty else {
            fail(.invalidSettings(invalid), &output)
            return output
        }
        state = .detecting
        stepStartedAt = now
        lastByteAt = now
        askWhoIsThere(&output, at: now)
        return output
    }

    /// Takes the bytes that arrived, in chunks of any size.
    public mutating func receive(_ bytes: Data, at now: Date) -> Output {
        var output = Output()
        guard isActive, !bytes.isEmpty else { return output }
        lastByteAt = now
        updateHeldPackets(at: now)
        for frame in deframer.feed(bytes) {
            guard isActive else { break }
            handle(frame, &output, at: now)
        }
        return output
    }

    /// Runs the timers.
    public mutating func tick(at now: Date) -> Output {
        var output = Output()
        updateHeldPackets(at: now)
        switch state {
        case .idle, .failed, .stopped:
            break
        case .detecting:
            if now.timeIntervalSince(stepStartedAt) >= Self.detectTimeout {
                fail(.notDetected, &output)
            } else if now.timeIntervalSince(lastRequestAt) >= Self.detectRetryInterval {
                askWhoIsThere(&output, at: now)
            }
        case .configuring:
            if now.timeIntervalSince(stepStartedAt) >= Self.configurationTimeout {
                fail(.settingsNotConfirmed, &output)
            } else if now.timeIntervalSince(lastRequestAt) >= Self.configurationRetryInterval {
                requestStep(&output, at: now)
            }
        case .ready:
            keepAlive(&output, at: now)
        }
        return output
    }

    /// Hands one packet to the radio.
    ///
    /// The radio takes few packets at a time, see `SendError.busy`. That the bytes were written
    /// does not say that the packet was transmitted, and even less that somebody heard it.
    public mutating func send(_ packet: Data, at now: Date) throws(SendError) -> Output {
        guard case .ready(let confirmed) = state else { throw .notReady }
        guard let airtime = confirmed.airtime(
            ofPacket: packet.count, preambleSymbols: statistics.preambleSymbols
        ) else { throw .invalidLength(packet.count) }
        updateHeldPackets(at: now)
        guard !isAtAirtimeLimit else { throw .airtimeLimit }
        guard !isQueueFull else { throw .busy(until: now.addingTimeInterval(Self.readyRetryInterval)) }
        if let freeAt = timeWithRoom(for: packet.count) { throw .busy(until: freeAt) }
        let begins = max(held.last?.leavesAt ?? now, now)
        held.append(HeldPacket(
            length: packet.count, leavesAt: begins.addingTimeInterval(airtime + Self.channelWait(confirmed))
        ))
        statistics.packetsSent += 1
        statistics.bytesSent += packet.count
        statistics.airtimeSent += airtime
        var output = Output()
        write(.data, packet, &output, at: now)
        return output
    }

    /// Ends the conversation: turns the radio off and says goodbye. Write the bytes, then close
    /// the connection.
    public mutating func stop(at now: Date) -> Output {
        var output = Output()
        guard isActive else {
            if state == .idle { state = .stopped }
            return output
        }
        state = .stopped
        held = []
        write(.radioState, Data([0]), &output, at: now)
        write(.leave, Data([Self.query]), &output, at: now)
        return output
    }

    // MARK: - Writing

    /// Whether bytes still go both ways.
    private var isActive: Bool {
        switch state {
        case .detecting, .configuring, .ready: true
        case .idle, .failed, .stopped: false
        }
    }

    /// Adds one command to the output.
    private mutating func write(_ command: RNodeCommand, _ value: Data, _ output: inout Output, at now: Date) {
        output.bytes.append(KISS.frame(command: command.rawValue, value: value))
        lastWriteAt = now
    }

    /// Asks who is there, which firmware runs, and whether the radio is on.
    private mutating func askWhoIsThere(_ output: inout Output, at now: Date) {
        lastRequestAt = now
        write(.detect, Data([Self.detectRequest]), &output, at: now)
        write(.platform, Data([0]), &output, at: now)
        write(.microcontroller, Data([0]), &output, at: now)
        write(.board, Data([0]), &output, at: now)
        // The two answers that complete the detection come last, so that the others are known.
        write(.firmwareVersion, Data([0]), &output, at: now)
        write(.radioState, Data([Self.query]), &output, at: now)
    }

    /// Starts one step of the configuration.
    private mutating func begin(_ next: Step, _ output: inout Output, at now: Date) {
        state = .configuring
        step = next
        stepStartedAt = now
        requestStep(&output, at: now)
    }

    /// Sends the commands of the current step, also again when an answer is missing.
    private mutating func requestStep(_ output: inout Output, at now: Date) {
        lastRequestAt = now
        switch step {
        case .turningOff:
            write(.radioState, Data([0]), &output, at: now)
        case .settings:
            // Only what is reported from here on confirms a setting.
            reports = Reports()
            write(.frequency, Self.bigEndian(settings.frequency), &output, at: now)
            write(.bandwidth, Self.bigEndian(settings.bandwidth), &output, at: now)
            write(.txPower, Data([settings.txPower]), &output, at: now)
            write(.spreadingFactor, Data([settings.spreadingFactor]), &output, at: now)
            write(.codingRate, Data([settings.codingRate]), &output, at: now)
            // Also without a limit: the radio may still have one from an earlier session.
            write(.shortAirtimeLimit, Self.bigEndian(settings.shortAirtimeLimit), &output, at: now)
            write(.longAirtimeLimit, Self.bigEndian(settings.longAirtimeLimit), &output, at: now)
        case .turningOn:
            write(.radioState, Data([1]), &output, at: now)
        }
    }

    /// Keeps a quiet connection open, notices a dead one, and asks a full radio for room.
    private mutating func keepAlive(_ output: inout Output, at now: Date) {
        if isQueueFull, now.timeIntervalSince(lastReadyQuestionAt) >= Self.readyRetryInterval {
            lastReadyQuestionAt = now
            write(.ready, Data([0]), &output, at: now)
        }
        guard let keepaliveInterval else { return }
        // The radio answers nothing while it transmits. One that holds its packets back answers.
        if held.isEmpty || holdsPacketsBack, now.timeIntervalSince(lastByteAt) >= Self.silenceTimeout {
            fail(.silent, &output)
        } else if now.timeIntervalSince(lastWriteAt) >= keepaliveInterval {
            write(.detect, Data([Self.detectRequest]), &output, at: now)
        }
    }

    /// Ends the session with a failure.
    private mutating func fail(_ failure: Failure, _ output: inout Output) {
        state = .failed(failure)
        held = []
        output.events.append(.failed(failure))
    }

    // MARK: - Reading

    /// Handles one frame of the radio. Unknown commands and values of the wrong length are ignored.
    private mutating func handle(_ frame: KISS.Frame, _ output: inout Output, at now: Date) {
        guard let command = RNodeCommand(rawValue: frame.command) else { return }
        let value = [UInt8](frame.value)
        switch command {
        case .data:
            receivePacket(frame.value, &output)
        case .packetRSSI:
            guard value.count == 1 else { return }
            packetRSSI = Int(value[0]) - Self.rssiOffset
        case .packetSNR:
            guard value.count == 1 else { return }
            packetSNR = Double(Int8(bitPattern: value[0])) / 4
        case .detect, .firmwareVersion, .platform, .microcontroller, .board:
            handleIdentity(command, value)
            finishDetection(&output, at: now)
        case .radioState:
            guard value.count == 1 else { return }
            isRadioOn = value[0] != 0
            handleRadioState(isOn: value[0] != 0, &output, at: now)
        case .frequency, .bandwidth, .txPower, .spreadingFactor, .codingRate, .shortAirtimeLimit, .longAirtimeLimit:
            handleSetting(command, value)
            checkSettings(&output, at: now)
        case .ready:
            guard value.count == 1 else { return }
            isQueueFull = value[0] == 0
        case .channelStatistics, .physicalParameters, .battery, .temperature:
            handleStatistics(command, value)
        case .reset:
            // A radio that has just started says so too: only a configured one lost something.
            guard value == [Self.resetCode], state != .detecting else { return }
            fail(.restarted, &output)
        case .error:
            guard value.count == 1 else { return }
            handleError(value[0], &output, at: now)
        case .leave:
            break
        }
    }

    /// Passes a packet on, with the signal reports that came just before it.
    private mutating func receivePacket(_ packet: Data, _ output: inout Output) {
        let reception = Reception(rssi: packetRSSI, snr: packetSNR)
        packetRSSI = nil
        packetSNR = nil
        guard case .ready = state, !packet.isEmpty else { return }
        statistics.packetsReceived += 1
        statistics.bytesReceived += packet.count
        output.events.append(.packet(packet, reception))
    }

    /// Keeps what the radio says about itself.
    private mutating func handleIdentity(_ command: RNodeCommand, _ value: [UInt8]) {
        guard state == .detecting else { return }
        switch command {
        case .detect where value == [Self.detectResponse]: isRNode = true
        case .firmwareVersion where value.count == 2: firmware = FirmwareVersion(major: value[0], minor: value[1])
        case .platform where value.count == 1: platform = value[0]
        case .microcontroller where value.count == 1: microcontroller = value[0]
        case .board where value.count == 1: board = value[0]
        default: break
        }
    }

    /// Goes on to the configuration once the radio answered everything that is needed.
    private mutating func finishDetection(_ output: inout Output, at now: Date) {
        guard state == .detecting, isRNode, let firmware, let isRadioOn else { return }
        guard firmware >= Self.minimumFirmware else {
            fail(.firmwareTooOld(firmware), &output)
            return
        }
        let found = Device(firmware: firmware, board: board, platform: platform, microcontroller: microcontroller)
        device = found
        output.events.append(.detected(found))
        begin(isRadioOn ? .turningOff : .settings, &output, at: now)
    }

    /// Reacts to a report that the radio is on or off.
    ///
    /// The radio answers in order, so an answer to an earlier question never arrives after the
    /// answer to the step before, and cannot be taken for the one that is awaited.
    private mutating func handleRadioState(isOn: Bool, _ output: inout Output, at now: Date) {
        switch state {
        case .detecting:
            finishDetection(&output, at: now)
        case .configuring where step == .turningOff && !isOn:
            begin(.settings, &output, at: now)
        case .configuring where step == .turningOn:
            guard isOn, var confirmed = reportedSettings else {
                fail(.radioOff, &output)
                return
            }
            // The one asked for counts, not where the chip tuned to: a channel may touch the edge of its
            // band, and a report some Hz beside it must not move it into the next one.
            confirmed.frequency = settings.frequency
            state = .ready(confirmed)
            output.events.append(.ready(confirmed))
            if let powerReduction { output.events.append(.powerReduced(powerReduction)) }
        case .ready where !isOn:
            fail(.radioOff, &output)
        default:
            break
        }
    }

    /// Keeps the value the radio reported for one setting.
    private mutating func handleSetting(_ command: RNodeCommand, _ value: [UInt8]) {
        switch (command, value.count) {
        case (.frequency, 4): reports.frequency = Self.integer(value)
        case (.bandwidth, 4): reports.bandwidth = Self.integer(value)
        case (.txPower, 1): reports.txPower = value[0]
        case (.spreadingFactor, 1): reports.spreadingFactor = value[0]
        case (.codingRate, 1): reports.codingRate = value[0]
        case (.shortAirtimeLimit, 2): reports.shortAirtimeLimit = UInt16(Self.integer(value))
        case (.longAirtimeLimit, 2): reports.longAirtimeLimit = UInt16(Self.integer(value))
        default: break
        }
    }

    /// The settings as the radio last reported them, or nil while one is missing. In a session that
    /// failed, they show what the radio answered.
    public var reportedSettings: RNodeSettings? {
        guard let frequency = reports.frequency, let bandwidth = reports.bandwidth, let txPower = reports.txPower,
              let spreadingFactor = reports.spreadingFactor, let codingRate = reports.codingRate,
              let short = reports.shortAirtimeLimit, let long = reports.longAirtimeLimit else { return nil }
        return RNodeSettings(
            frequency: frequency, bandwidth: bandwidth, txPower: txPower, spreadingFactor: spreadingFactor,
            codingRate: codingRate, shortAirtimeLimit: short, longAirtimeLimit: long
        )
    }

    /// Compares the reported settings with the ones asked for, and turns the radio on when it took
    /// all of them over. Once it is ready, they must stay what it had confirmed.
    private mutating func checkSettings(_ output: inout Output, at now: Date) {
        if state == .detecting || (state == .configuring && step == .turningOff) { return }
        guard let reported = reportedSettings else { return }
        if case .ready(let confirmed) = state {
            let changed = RNodeSettings.Field.allCases.filter {
                !Self.matches($0, reported, confirmed) || ($0 == .txPower && reported.txPower != confirmed.txPower)
            }
            if !changed.isEmpty { fail(.settingsChanged(changed), &output) }
            return
        }
        let wrong = RNodeSettings.Field.allCases.filter { !Self.matches($0, reported, settings) }
        guard wrong.isEmpty else {
            fail(.settingsRejected(wrong), &output)
            return
        }
        if state == .configuring, step == .settings {
            begin(.turningOn, &output, at: now)
        }
    }

    /// Whether the radio took one setting over. It may reduce the transmit power, never raise it.
    private static func matches(
        _ field: RNodeSettings.Field, _ reported: RNodeSettings, _ wanted: RNodeSettings
    ) -> Bool {
        switch field {
        case .frequency:
            max(reported.frequency, wanted.frequency) - min(reported.frequency, wanted.frequency) <= frequencyTolerance
        case .bandwidth: reported.bandwidth == wanted.bandwidth
        case .txPower: reported.txPower <= wanted.txPower && RNodeSettings.txPowerRange.contains(reported.txPower)
        case .spreadingFactor: reported.spreadingFactor == wanted.spreadingFactor
        case .codingRate: reported.codingRate == wanted.codingRate
        case .shortAirtimeLimit: matchesLimit(reported.shortAirtimeLimit, wanted.shortAirtimeLimit)
        case .longAirtimeLimit: matchesLimit(reported.longAirtimeLimit, wanted.longAirtimeLimit)
        }
    }

    /// Whether an airtime limit was taken over. The radio computes with fractions, so its answer
    /// may be one hundredth of a percent lower, but never zero, which is no limit.
    private static func matchesLimit(_ reported: UInt16, _ wanted: UInt16) -> Bool {
        reported == wanted || (reported > 0 && Int(reported) == Int(wanted) - 1)
    }

    /// Reacts to an error code.
    private mutating func handleError(_ code: UInt8, _ output: inout Output, at now: Date) {
        guard state != .detecting else { return }
        if Self.fatalErrors.contains(code) {
            fail(.hardware(code), &output)
            return
        }
        if code == Self.queueFullError {
            isQueueFull = true
            lastReadyQuestionAt = now
        }
        output.events.append(.warning(code))
    }

    /// Keeps the latest reports about channel, preamble, battery and temperature. Older firmware
    /// may send fewer values, so only the leading ones are required.
    private mutating func handleStatistics(_ command: RNodeCommand, _ value: [UInt8]) {
        switch command {
        case .channelStatistics:
            guard value.count >= 8 else { return }
            statistics.shortAirtime = Self.share(value[0 ..< 2])
            statistics.longAirtime = Self.share(value[2 ..< 4])
            statistics.shortChannelLoad = Self.share(value[4 ..< 6])
            statistics.longChannelLoad = Self.share(value[6 ..< 8])
            guard value.count >= 10 else { return }
            statistics.currentRSSI = Int(value[8]) - Self.rssiOffset
            statistics.noiseFloor = Int(value[9]) - Self.rssiOffset
        case .physicalParameters:
            guard value.count >= 6 else { return }
            let symbols = Int(Self.integer(value[4 ..< 6]))
            statistics.preambleSymbols = Self.preambleRange.contains(symbols) ? symbols : nil
        case .battery:
            guard value.count == 2 else { return }
            statistics.batteryState = BatteryState(rawValue: value[0]) ?? .unknown
            statistics.batteryPercent = min(Int(value[1]), 100)
        case .temperature:
            guard value.count == 1 else { return }
            let degrees = Int(value[0]) - Self.temperatureOffset
            statistics.temperature = (-30 ... 90).contains(degrees) ? degrees : nil
        default:
            break
        }
    }

    // MARK: - What the radio holds

    /// When the last packet handed over will have left the radio, by calculation and on a quiet
    /// channel. Nil when the radio holds none. An answer cannot come earlier.
    public var expectedDeparture: Date? { held.last?.leavesAt }

    /// Whether the radio holds its packets back because it reached an airtime limit.
    public var isAtAirtimeLimit: Bool {
        guard case .ready(let confirmed) = state else { return false }
        return Self.isReached(confirmed.shortAirtimeLimit, by: statistics.shortAirtime)
            || Self.isReached(confirmed.longAirtimeLimit, by: statistics.longAirtime)
    }

    /// Whether the packets in the radio stay there for now.
    private var holdsPacketsBack: Bool { isAtAirtimeLimit || isQueueFull }

    /// Whether a share of the time reached a limit in hundredths of a percent; zero is no limit.
    private static func isReached(_ limit: UInt16, by share: Double?) -> Bool {
        guard limit > 0, let share else { return false }
        return Int((share * 10_000).rounded()) >= Int(limit)
    }

    /// When the radio will have room for a packet of `length` bytes, or nil when it has now.
    private func timeWithRoom(for length: Int) -> Date? {
        var total = held.reduce(length) { $0 + $1.length }
        var freeAt: Date?
        for packet in held where total > Self.maximumBytesInRadio {
            total -= packet.length
            freeAt = packet.leavesAt
        }
        return freeAt
    }

    /// Forgets the packets that have left the radio by now. While it holds them back, none leaves.
    private mutating func updateHeldPackets(at now: Date) {
        let passed = max(0, now.timeIntervalSince(heldUpdatedAt))
        heldUpdatedAt = now
        guard !held.isEmpty else { return }
        if holdsPacketsBack {
            for index in held.indices {
                held[index].leavesAt.addTimeInterval(passed)
            }
        }
        held.removeAll { $0.leavesAt <= now }
    }

    /// Seconds a packet waits for a free channel on average, by the rules of the firmware on a quiet
    /// channel: 2 slots, then 7 on average, of 12 symbols each but at least 24 ms and at most 100.
    private static func channelWait(_ settings: RNodeSettings) -> TimeInterval {
        min(max((settings.symbolTime ?? 0) * 12, 0.024), 0.1) * 9
    }

    // MARK: - Numbers

    /// The bytes of an integer, the highest first.
    private static func bigEndian<Value: FixedWidthInteger>(_ value: Value) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    /// The integer in at most four bytes, the highest first.
    private static func integer(_ bytes: some Collection<UInt8>) -> UInt32 {
        bytes.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// The share of the time, 0 to 1, in two bytes that count hundredths of a percent.
    private static func share(_ bytes: some Collection<UInt8>) -> Double {
        min(Double(integer(bytes)) / 10_000, 1)
    }
}

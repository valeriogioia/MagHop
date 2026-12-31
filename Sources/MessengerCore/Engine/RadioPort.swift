// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What a radio that is on says about itself.
struct RadioReading: Equatable, Sendable {
    /// The settings the radio confirmed.
    let settings: RNodeSettings
    /// Symbols of its preamble, or nil when it did not say.
    var preambleSymbols: Int?
    var report = RadioBudget.RadioReport()
}

/// The connection to a radio, as `RadioPort` needs it: `RadioConnection`, or a pretended one in tests.
protocol RadioLine: Sendable {
    /// Connects and sets the radio. Called once.
    func start() -> AsyncStream<RadioConnection.Event>
    /// Hands one packet over, and returns when it will have left the radio.
    func send(_ packet: Data) throws(RNodeSession.SendError) -> Date
    /// Turns the radio off and disconnects.
    func stop()
    /// The latest words of the radio, or nil while it is not on.
    var reading: RadioReading? { get }
}

extension RadioConnection: RadioLine {
    var reading: RadioReading? {
        let session = snapshot
        guard case .ready(let settings) = session.state else { return nil }
        let statistics = session.statistics
        return RadioReading(settings: settings, preambleSymbols: statistics.preambleSymbols, report: .init(
            longAirtime: statistics.longAirtime, channelLoad: statistics.shortChannelLoad, isAtLimit: session.isAtAirtimeLimit
        ))
    }
}

/// Our radio as the engine uses it: takes packets with what they are for, and lets each go when its
/// turn comes, the radio has room and the budget allows it.
///
/// It is no server, and the engine never treats it as one. Every packet for it is handed over by a
/// line that says `RadioBudget.Use`, so nothing goes out by radio only because it goes to all servers.
///
/// All mutable state is confined to a private serial queue, so that the engine knows at once whether
/// a packet was taken.
final class RadioPort: @unchecked Sendable {
    /// Something the engine should know.
    enum Event: Equatable, Sendable {
        /// The radio is on with these settings.
        case ready(RNodeSettings)
        /// The radio took over a lower transmit power than asked for.
        case powerReduced(RNodeSession.PowerReduction)
        /// A packet arrived by radio.
        case heard(Data, RNodeSession.Reception)
        /// The radio took a packet, which will have left it at this time.
        case handedOver(UUID, leavesAt: Date)
        /// A packet will not go: it is too long for the radio, or too many others waited.
        case dropped(UUID)
        /// Packets wait because of the airtime. The time is given only when it is known.
        case waiting(until: Date?)
        /// The packets go on.
        case resumed
        /// The connection ended. The packets that waited are dropped without a word.
        case closed(RadioFailure?)
    }

    /// Seconds between two looks while nobody knows when the packets may go.
    static let lookInterval: TimeInterval = 15

    private let line: any RadioLine
    /// Holds the airtime of the last hour, and more that outlives the app.
    let store: RadioStore
    private let now: @Sendable () -> Date
    private let runsTimer: Bool
    private let queue = DispatchQueue(label: "MessengerCore.RadioPort")
    // Queue-confined state.
    private var waiting = RadioQueue()
    private var continuation: AsyncStream<Event>.Continuation?
    private var timer: DispatchWorkItem?
    private var failure: RNodeSession.Failure?
    /// What was last told about waiting: nil when nothing waits for airtime.
    private var toldWait: Date??

    /// Creates a port to a radio that is not connected yet.
    ///
    /// - Parameters:
    ///   - store: Holds the airtime used before, and keeps what this radio uses.
    ///   - runsTimer: False for tests, which call `pump()` themselves.
    init(line: any RadioLine, store: RadioStore, runsTimer: Bool = true, now: @escaping @Sendable () -> Date = { Date() }) {
        self.line = line
        self.store = store
        self.runsTimer = runsTimer
        self.now = now
    }

    /// Connects and sets the radio. Call once.
    func start() -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        queue.sync { self.continuation = continuation }
        let events = line.start()
        Task {
            for await event in events {
                self.queue.sync { self.take(event) }
            }
        }
        return stream
    }

    /// Turns the radio off and disconnects.
    func stop() {
        line.stop()
    }

    /// Takes a packet. While the radio is not on nothing is taken: the engine keeps its messages.
    ///
    /// - Parameter delay: Seconds the packet waits first, see `RadioQueue.backgroundSpread`.
    /// - Returns: Whether the packet waits for its turn now.
    @discardableResult
    func add(_ packet: Data, for use: RadioBudget.Use, id: UUID = UUID(), delay: TimeInterval = 0) -> Bool {
        queue.sync {
            guard let reading = line.reading,
                  let airtime = reading.settings.airtime(ofPacket: packet.count, preambleSymbols: reading.preambleSymbols) else { return false }
            if let dropped = waiting.add(packet, for: use, airtime: airtime, delay: delay, id: id, at: now()) {
                continuation?.yield(.dropped(dropped.id))
            }
            handOver()
            return true
        }
    }

    /// Takes a packet back that nobody needs any more, if it did not leave yet.
    func remove(_ id: UUID) {
        queue.sync {
            waiting.remove(id)
            handOver()
        }
    }

    /// Whether a packet waits for airtime, and until when if that is known for it.
    func wait(of id: UUID) -> RadioBudget.Decision {
        queue.sync {
            guard let reading = line.reading else { return .now }
            return waiting.wait(
                of: id, budget: store.record.budget, limit: RadioBudget.limit(for: reading.settings), radio: reading.report, at: now()
            )
        }
    }

    /// Looks at the packets again. The port does so by itself when it is time.
    func pump() {
        queue.sync { handOver() }
    }

    // MARK: - Steps

    /// Hands over what may go now, and looks again when the next one may. Runs on the queue.
    private func handOver() {
        timer?.cancel()
        timer = nil
        guard let reading = line.reading else { return }
        let limit = RadioBudget.limit(for: reading.settings)
        while true {
            let time = now()
            switch waiting.next(budget: store.record.budget, limit: limit, radio: line.reading?.report ?? reading.report, at: time) {
            case .empty:
                tell(nil)
                return
            case .wait(let until):
                // A short random delay is no wait for airtime.
                let isDelay = waiting.items.allSatisfy { $0.notBefore > time }
                tell(isDelay ? nil : .some(until))
                look(at: until ?? time.addingTimeInterval(Self.lookInterval))
                return
            case .send(let item):
                do throws(RNodeSession.SendError) {
                    let leavesAt = try line.send(item.packet)
                    store.update { $0.budget.record(item.use, airtime: item.airtime, at: time) }
                    waiting.remove(item.id)
                    tell(nil)
                    continuation?.yield(.handedOver(item.id, leavesAt: leavesAt))
                } catch {
                    switch error {
                    case .busy(let until):
                        look(at: until)
                        return
                    case .airtimeLimit:
                        tell(.some(nil))
                        look(at: time.addingTimeInterval(Self.lookInterval))
                        return
                    case .notReady:
                        return
                    case .invalidLength:
                        waiting.remove(item.id)
                        continuation?.yield(.dropped(item.id))
                    }
                }
            }
        }
    }

    /// Follows the connection. Runs on the queue.
    private func take(_ event: RadioConnection.Event) {
        switch event {
        case .session(.ready(let settings)):
            continuation?.yield(.ready(settings))
            handOver()
        case .session(.packet(let packet, let reception)):
            continuation?.yield(.heard(packet, reception))
        case .session(.failed(let failure)):
            self.failure = failure
        case .session(.powerReduced(let reduction)):
            continuation?.yield(.powerReduced(reduction))
        case .session(.detected), .session(.warning):
            break
        case .closed(let reason):
            timer?.cancel()
            timer = nil
            waiting = RadioQueue()
            continuation?.yield(.closed(failure.map(RadioFailure.session) ?? reason.map(RadioFailure.transport)))
            continuation?.finish()
            continuation = nil
        }
    }

    /// Tells about waiting for airtime, once per change. Runs on the queue.
    private func tell(_ wait: Date??) {
        guard wait != toldWait else { return }
        toldWait = wait
        switch wait {
        case .none: continuation?.yield(.resumed)
        case .some(let until): continuation?.yield(.waiting(until: until))
        }
    }

    /// Looks at the packets again at a time. Runs on the queue.
    private func look(at time: Date) {
        guard runsTimer else { return }
        let timer = DispatchWorkItem { [weak self] in self?.handOver() }
        self.timer = timer
        queue.asyncAfter(deadline: .now() + max(time.timeIntervalSince(now()), 0.02), execute: timer)
    }
}

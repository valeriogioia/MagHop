// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One connection to an RNode radio: runs an `RNodeSession` over a `RadioTransport`.
///
/// All mutable state is confined to a private serial queue.
public final class RadioConnection: @unchecked Sendable {
    /// Something the caller should know.
    public enum Event: Sendable, Equatable {
        /// An event of the session. After `failed` the connection closes by itself.
        case session(RNodeSession.Event)
        /// The connection ended, by the session or `stop()` when there is no failure. The last event.
        case closed(RadioTransportFailure?)
    }

    /// Seconds between two looks at the timers of the session.
    static let tickInterval: TimeInterval = 0.25

    private let transport: any RadioTransport
    private let queue = DispatchQueue(label: "RNSKit.RadioConnection")
    private var session: RNodeSession
    private var continuation: AsyncStream<Event>.Continuation?
    private var timer: DispatchSourceTimer?
    private var isStarted = false

    /// Creates a connection that has not started.
    public init(settings: RNodeSettings, transport: any RadioTransport) {
        self.transport = transport
        session = RNodeSession(settings: settings, keepaliveInterval: transport.keepaliveInterval)
    }

    /// A copy of the session: its state, statistics, and the settings the radio confirmed.
    public var snapshot: RNodeSession {
        queue.sync { session }
    }

    /// Connects and configures the radio. Call once.
    public func start() -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        continuation.onTermination = { [weak self] _ in self?.stop() }
        queue.async {
            guard !self.isStarted else {
                continuation.finish()
                return
            }
            self.isStarted = true
            self.continuation = continuation
            let events = self.transport.open()
            Task {
                for await event in events {
                    self.queue.sync { self.handle(event) }
                }
            }
        }
        return stream
    }

    /// Hands one packet to the radio. See `RNodeSession.send`: a packet that is not taken stays with
    /// the caller. Do not call it from the queue of the transport.
    ///
    /// - Returns: When the packet will have left the radio, see `RNodeSession.expectedDeparture`.
    @discardableResult
    public func send(_ packet: Data) throws(RNodeSession.SendError) -> Date {
        let result: Result<Date, RNodeSession.SendError> = queue.sync {
            do throws(RNodeSession.SendError) {
                let now = Date()
                perform(try session.send(packet, at: now))
                return .success(session.expectedDeparture ?? now)
            } catch {
                return .failure(error)
            }
        }
        return try result.get()
    }

    /// Turns the radio off and closes the connection.
    public func stop() {
        queue.async {
            self.perform(self.session.stop(at: Date()))
            self.transport.close()
        }
    }

    /// Follows the transport. Runs on the queue.
    private func handle(_ event: RadioTransportEvent) {
        switch event {
        case .opened:
            perform(session.start(at: Date()))
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.tickInterval, repeating: Self.tickInterval)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.perform(self.session.tick(at: Date()))
            }
            timer.resume()
            self.timer = timer
        case .received(let bytes):
            perform(session.receive(bytes, at: Date()))
        case .closed(let failure):
            timer?.cancel()
            timer = nil
            // Nothing can be written any more: this only ends the session.
            _ = session.stop(at: Date())
            let continuation = continuation
            self.continuation = nil
            continuation?.yield(.closed(failure))
            continuation?.finish()
        }
    }

    /// Does what the session asks for. Runs on the queue.
    private func perform(_ output: RNodeSession.Output) {
        transport.write(output.bytes)
        for event in output.events {
            continuation?.yield(.session(event))
            if case .failed = event { transport.close() }
        }
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import os

/// The packets waiting to be written to one connection, in two lanes.
///
/// The parts of a file go in the bulk lane, together with the hashmap updates, which must stay
/// in their place among the parts. Everything else (messages, proofs, keepalives, announces,
/// part requests) goes first, so that a file never holds up a short message. Each lane keeps
/// its order.
///
/// The first lane alone is not enough on a slow connection: the receiver may ask for a megabyte of
/// large parts at once, and what the system has taken cannot be overtaken any more. So the queue
/// measures how fast the rounds of large parts leave (`noteAnswer(on:rtt:)`) and hands over only
/// what the connection carries in `lead`. Parts of links with the default MTU are not held back:
/// a round of them is 35 kB at most.
///
/// One task reads the queue with `nextBatch()`; any thread may add to it.
final class SendQueue: Sendable {
    /// Most bytes of packets written at once. Small, so that a packet of the first lane waits
    /// for little of the bulk lane, and enough to join a round of 500-byte parts in few writes.
    static let batchSize = 16384
    /// How far the large parts handed to the system may run ahead of the connection.
    static let lead = Duration.milliseconds(200)
    /// Rounds whose rates are kept; the fastest one counts, so that one slow round does not
    /// hold back a fast connection.
    static let keptRates = 4
    /// Lowest rate the large parts are held back to, in bytes per second.
    static let minimumRate = 8192.0

    /// The large parts sent on a link since its receiver last answered.
    private struct Round {
        /// When the first one was taken.
        let start: ContinuousClock.Instant
        /// Bytes of large parts taken on the connection before the first one, over every link.
        let before: Int
        /// The same after the last one.
        var after: Int
    }

    /// What the lock protects.
    private struct State {
        /// Packets that go first.
        var urgent: [OutgoingPacket] = []
        /// Parts of resources and their hashmap updates.
        var bulk: [OutgoingPacket] = []
        /// Packets of `bulk` already taken; the array is trimmed from time to time.
        var bulkTaken = 0
        /// Bytes of large parts taken so far, over every link.
        var largeBytes = 0
        /// The round in progress on each link.
        var rounds: [Data: Round] = [:]
        /// The rates of the last rounds, in bytes per second.
        var rates: [Double] = []
        /// When the connection will have carried the large parts taken so far.
        var clear: ContinuousClock.Instant?
        /// Whether the packets wait, whatever their lane.
        var held = false
        /// Whether no more packets are accepted.
        var finished = false
        /// The reader, while it waits for a packet.
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Adds a packet. Returns false when the queue is finished.
    @discardableResult
    func add(_ packet: OutgoingPacket) -> Bool {
        let (added, waiter) = state.withLock { state -> (Bool, CheckedContinuation<Void, Never>?) in
            guard !state.finished else { return (false, nil) }
            if packet.bulkLink == nil {
                state.urgent.append(packet)
            } else {
                state.bulk.append(packet)
            }
            defer { state.waiter = nil }
            return (true, state.waiter)
        }
        waiter?.resume()
        return added
    }

    /// Makes every packet wait while the connection can carry nothing, or lets them leave again.
    /// Those of a finished queue never wait: its connection refuses them.
    func hold(_ held: Bool) {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
            guard state.held != held else { return nil }
            state.held = held
            guard !held else { return nil }
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume()
    }

    /// Accepts no more packets. The reader still gets the ones already added.
    func finish() {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.finished = true
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume()
    }

    /// Whether parts of the resources of a link still wait to be written.
    func holdsParts(of linkID: Data) -> Bool {
        state.withLock { state in
            state.bulk[state.bulkTaken...].contains { $0.bulkLink == linkID }
        }
    }

    /// Bytes of the parts of a link that still wait to be written, hashmap updates included.
    func waitingBytes(of linkID: Data) -> Int {
        state.withLock { state in
            state.bulk[state.bulkTaken...].reduce(0) { $1.bulkLink == linkID ? $0 + $1.raw.count : $0 }
        }
    }

    /// Drops the parts that still wait for a link that closed, or whose resource was cancelled: its
    /// peer would ignore them.
    func dropParts(of linkID: Data) {
        state.withLock { state in
            state.bulk.removeFirst(state.bulkTaken)
            state.bulkTaken = 0
            state.bulk.removeAll { $0.bulkLink == linkID }
            state.rounds[linkID] = nil
        }
    }

    /// Takes the answer of a receiver to the parts of a link: it asks for more, or proves the
    /// segment, once all of them arrived. The time they took, without the round trip, gives the
    /// rate of the connection.
    ///
    /// - Parameters:
    ///   - linkID: The link that answered.
    ///   - rtt: The round-trip time of the link, in seconds.
    func noteAnswer(on linkID: Data, rtt: TimeInterval) {
        state.withLock { state in
            // While parts still wait here, the answer is about an earlier round.
            guard let round = state.rounds[linkID],
                  !state.bulk[state.bulkTaken...].contains(where: { $0.bulkLink == linkID }) else { return }
            state.rounds[linkID] = nil
            let elapsed = (ContinuousClock.now - round.start) / .seconds(1) - (rtt.isFinite ? max(0, rtt) : 0)
            state.rates.append(max(Self.minimumRate, Double(round.after - round.before) / max(elapsed, 0.001)))
            if state.rates.count > Self.keptRates { state.rates.removeFirst() }
        }
    }

    /// The next packets to write together, at most `batchSize` bytes unless one packet alone
    /// is longer; waits for one when there is none, or when the parts have to wait. Nil when the queue is finished and empty,
    /// or the task is cancelled.
    func nextBatch() async -> [OutgoingPacket]? {
        while !Task.isCancelled {
            let (batch, wait, finished) = state.withLock { state in
                let now = ContinuousClock.now
                return (Self.take(from: &state, at: now), Self.partDelay(state, at: now), state.finished)
            }
            if !batch.isEmpty { return batch }
            if finished { return nil }
            // Ends the wait below when the next part may go.
            let timer = wait.map { wait in
                Task { [weak self] in
                    try? await Task.sleep(for: wait)
                    self?.wake()
                }
            }
            defer { timer?.cancel() }
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let ready = state.withLock { state -> Bool in
                        // Something changed since the look above, or the task was cancelled.
                        let partReady = state.bulkTaken < state.bulk.count && Self.partDelay(state, at: .now) == nil
                        if Task.isCancelled || state.finished || (!state.held && (!state.urgent.isEmpty || partReady)) {
                            return true
                        }
                        state.waiter = continuation
                        return false
                    }
                    if ready { continuation.resume() }
                }
            } onCancel: {
                wake()
            }
        }
        return nil
    }

    /// Lets the reader look at the queue again, if it waits.
    private func wake() {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume()
    }

    /// How long the next part has to wait for the connection, or nil when it may go now or there
    /// is none. When the queue ends nothing waits.
    private static func partDelay(_ state: State, at now: ContinuousClock.Instant) -> Duration? {
        guard !state.finished, !state.held, !state.rates.isEmpty, state.bulkTaken < state.bulk.count, let clear = state.clear,
              state.bulk[state.bulkTaken].raw.count > LinkRequest.defaultMTU else { return nil }
        let ahead = clear - now
        return ahead > lead ? ahead - lead : nil
    }

    /// Records that a part is handed to the system.
    private static func noteTaken(_ packet: OutgoingPacket, in state: inout State, at now: ContinuousClock.Instant) {
        let size = packet.raw.count
        guard size > LinkRequest.defaultMTU, let linkID = packet.bulkLink else { return }
        let before = state.largeBytes
        state.largeBytes += size
        state.rounds[linkID, default: Round(start: now, before: before, after: before)].after = state.largeBytes
        if let rate = state.rates.max() {
            state.clear = max(state.clear ?? now, now) + .seconds(Double(size) / rate)
        }
    }

    /// Takes the packets of one write: the first lane, then the bulk lane while they fit and
    /// the connection is ready for them.
    private static func take(from state: inout State, at now: ContinuousClock.Instant) -> [OutgoingPacket] {
        guard !state.held || state.finished else { return [] }
        var batch: [OutgoingPacket] = []
        var size = 0
        var urgentTaken = 0
        for packet in state.urgent {
            guard batch.isEmpty || size + packet.raw.count <= batchSize else { break }
            batch.append(packet)
            size += packet.raw.count
            urgentTaken += 1
        }
        state.urgent.removeFirst(urgentTaken)
        guard state.urgent.isEmpty else { return batch }
        while state.bulkTaken < state.bulk.count, partDelay(state, at: now) == nil {
            let packet = state.bulk[state.bulkTaken]
            guard batch.isEmpty || size + packet.raw.count <= batchSize else { break }
            noteTaken(packet, in: &state, at: now)
            batch.append(packet)
            size += packet.raw.count
            state.bulkTaken += 1
        }
        if state.bulkTaken == state.bulk.count || state.bulkTaken >= 256 {
            state.bulk.removeFirst(state.bulkTaken)
            state.bulkTaken = 0
        }
        return batch
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import os

/// What the tracks of a media job do: whether they still move, and whether one reads or appends
/// right now.
///
/// `AVAssetReader.cancelReading()` must not be called while a track is in
/// `copyNextSampleBuffer()`: that call can then wait for ever. `AVAssetWriter.cancelWriting()` must
/// not be called while a track appends a sample: that ends the app. So a job that ends early first
/// closes both, which lets the running calls finish and starts no new one.
final class MediaActivity: Sendable {
    /// The state behind the lock.
    private struct State {
        /// Grows with everything that is done.
        var steps = 0
        /// How many tracks read right now.
        var reads = 0
        /// How many tracks append right now.
        var appends = 0
        /// Whether the first picture has arrived.
        var hasStarted = false
        /// Whether no read and no append may start any more.
        var isClosed = false
        /// Waits for the last call.
        var closing: CheckedContinuation<Void, Never>?
        /// Whether no track reads or appends.
        var isQuiet: Bool { reads == 0 && appends == 0 }

        /// Takes the waiting end of the job when it has nothing to wait for any more.
        mutating func takeClosing() -> CheckedContinuation<Void, Never>? {
            guard isQuiet else { return nil }
            defer { closing = nil }
            return closing
        }
    }

    /// The state, for any thread.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Grows with everything the job does; the same number for long means that it is stuck.
    var steps: Int { state.withLock { $0.steps } }

    /// Whether the first picture has arrived. Until then the reader may have to decode everything
    /// from the key frame before the chosen part, without a sign of life.
    var hasStarted: Bool { state.withLock { $0.hasStarted } }

    /// Notes that something was done.
    func step() {
        state.withLock { $0.steps += 1 }
    }

    /// Notes that a picture has arrived.
    func start() {
        state.withLock { $0.hasStarted = true }
    }

    /// Announces a read; `endRead()` must follow.
    ///
    /// - Throws: `CancellationError` after `close(seconds:)`.
    func beginRead() throws {
        try state.withLock { state in
            if state.isClosed { throw CancellationError() }
            state.reads += 1
        }
    }

    /// Ends a read.
    func endRead() {
        state.withLock { state in
            state.reads -= 1
            state.steps += 1
            return state.takeClosing()
        }?.resume()
    }

    /// Runs `body`, which gives something to the writer and must not wait for it.
    ///
    /// - Throws: `CancellationError` after `close(seconds:)`, or the error of `body`.
    func append<Value>(_ body: () throws -> Value) throws -> Value {
        try state.withLock { state in
            if state.isClosed { throw CancellationError() }
            state.appends += 1
        }
        defer {
            state.withLock { state in
                state.appends -= 1
                return state.takeClosing()
            }?.resume()
        }
        return try body()
    }

    /// Lets no read and no append start any more, and waits for the running ones, `seconds` at
    /// most. It also waits in a task that is cancelled.
    ///
    /// - Returns: Whether no track reads any more, and whether none appends. Only then the reader,
    ///   or the writer, may be cancelled.
    func close(seconds: Double) async -> (reader: Bool, writer: Bool) {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let isQuiet = state.withLock { state in
                state.isClosed = true
                if !state.isQuiet { state.closing = continuation }
                return state.isQuiet
            }
            if isQuiet { return continuation.resume() }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                state.withLock { state in
                    defer { state.closing = nil }
                    return state.closing
                }?.resume()
            }
        }
        return state.withLock { ($0.reads == 0, $0.appends == 0) }
    }
}

/// The end of a job, which can come from the job, its time limit or its cancellation: the first
/// one counts.
private final class MediaOutcome: Sendable {
    /// The state behind the lock.
    private struct State {
        /// The first end, once there is one.
        var result: Result<Void, any Error>?
        /// Waits for it.
        var waiting: CheckedContinuation<Void, any Error>?
        /// Whether the job was stopped because it was stuck.
        var isStuck = false
    }

    /// The state, for any thread.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Notes that the job is stuck: its end is then an interruption, not a cancellation.
    func markStuck() {
        state.withLock { $0.isStuck = true }
    }

    /// Ends the job, unless it has ended.
    func finish(_ result: Result<Void, any Error>) {
        let waiting = state.withLock { state -> (CheckedContinuation<Void, any Error>, Result<Void, any Error>)? in
            guard state.result == nil else { return nil }
            var result = result
            if state.isStuck, case .failure = result { result = .failure(VideoPreparationError.interrupted) }
            state.result = result
            defer { state.waiting = nil }
            return state.waiting.map { ($0, result) }
        }
        if let (continuation, result) = waiting { continuation.resume(with: result) }
    }

    /// Waits for the end.
    func value() async throws {
        try await withCheckedThrowingContinuation { continuation in
            let result = state.withLock { state in
                if state.result == nil { state.waiting = continuation }
                return state.result
            }
            if let result { continuation.resume(with: result) }
        }
    }
}

/// Runs a media job on a thread of its own, and stops it when nothing moves for `limit` seconds,
/// or for four times as long before the first picture.
///
/// It counts only time in which the app runs, so a suspended app does not lose its job. The
/// system frameworks do not promise to stop when they are asked to: `grace` seconds after a stop
/// or a cancellation this returns also when the job does not, so that the next one can start.
///
/// - Throws: `VideoPreparationError.interrupted` for a job that was stuck, `CancellationError`, or
///   the error of the job.
func withStallLimit(
    seconds limit: Double, grace: Double, activity: MediaActivity, _ work: @escaping @Sendable () async throws -> Void
) async throws {
    let outcome = MediaOutcome()
    let worker = Task(executorPreference: MediaThread()) { try await work() }
    let watch = Task {
        let pause = min(0.25, limit / 10)
        var seen = activity.steps, quiet = 0.0
        while quiet < (activity.hasStarted ? limit : 4 * limit) {
            let before = ContinuousClock.now
            try await Task.sleep(for: .seconds(pause))
            let steps = activity.steps
            // A pause that took far too long was a suspension: the job gets its time again.
            let wasSuspended = ContinuousClock.now - before > .seconds(pause + 5)
            quiet = steps == seen && !wasSuspended ? quiet + pause : 0
            seen = steps
        }
        outcome.markStuck()
        worker.cancel()
        try? await Task.sleep(for: .seconds(grace))
        outcome.finish(.failure(VideoPreparationError.interrupted))
    }
    Task {
        outcome.finish(await worker.result)
        watch.cancel()
    }
    try await withTaskCancellationHandler {
        try await outcome.value()
    } onCancel: {
        worker.cancel()
        Task {
            try? await Task.sleep(for: .seconds(grace))
            outcome.finish(.failure(CancellationError()))
        }
    }
}

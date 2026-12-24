// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import os

/// A thread for a task that calls the media system.
///
/// `AVAssetReader.start()` blocks its thread until other threads of the system answer, and so
/// does `AVAssetReaderOutput.Provider.next()`, although it is asynchronous. On the threads of the
/// Swift concurrency pool, of which there is one for each core, a few videos would block each
/// other for ever, and with them everything else in the app. So each job and each of its tracks
/// runs here, on a thread of its own:
///
///     try await withTaskExecutorPreference(MediaThread()) { ... }
final class MediaThread: TaskExecutor {
    /// A serial queue, which gets a thread also when other threads are blocked.
    private let queue = DispatchQueue(label: "app.maghop.media")

    /// Runs the next piece of a task on this thread.
    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}

/// Lets one job run at a time; the others wait in their order, and can be cancelled meanwhile.
final class MediaTurns: Sendable {
    /// A job that waits.
    private struct Waiting {
        /// Its number.
        let id: UUID
        /// Lets it go on.
        let turn: CheckedContinuation<Void, any Error>
    }

    /// Who has the turn and who waits.
    private struct State {
        /// Whether a job runs.
        var isTaken = false
        /// The jobs that wait, the first one first.
        var waiting: [Waiting] = []
    }

    /// The state, for any thread.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Runs a job when it is its turn.
    ///
    /// - Throws: `CancellationError` when it is cancelled while it waits, or the error of the job.
    func run<Value: Sendable>(_ job: () async throws -> Value) async throws -> Value {
        try await take()
        defer { release() }
        try Task.checkCancellation()
        return try await job()
    }

    /// Waits for the turn.
    private func take() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { turn in
                let isReady = state.withLock { state in
                    // Checked inside the lock: a later cancellation finds the job in the list.
                    if Task.isCancelled { return false as Bool? }
                    if !state.isTaken {
                        state.isTaken = true
                        return true
                    }
                    state.waiting.append(Waiting(id: id, turn: turn))
                    return nil
                }
                if let isReady { turn.resume(with: isReady ? .success(()) : .failure(CancellationError())) }
            }
        } onCancel: {
            let cancelled = state.withLock { state in
                state.waiting.firstIndex { $0.id == id }.map { state.waiting.remove(at: $0) }
            }
            cancelled?.turn.resume(throwing: CancellationError())
        }
    }

    /// Gives the turn to the next job.
    private func release() {
        let next = state.withLock { state -> Waiting? in
            if state.waiting.isEmpty {
                state.isTaken = false
                return nil
            }
            return state.waiting.removeFirst()
        }
        next?.turn.resume()
    }
}

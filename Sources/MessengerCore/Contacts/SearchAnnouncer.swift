// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// A count for VoiceOver after a search was edited. Each has its own number, so the same words
/// are spoken again after another edit.
public struct SearchAnnouncement: Equatable, Sendable {
    /// Counts the announcements of the search.
    public let number: Int
    /// The words to speak, politely.
    public let text: String
}

/// Speaks the count of a search once, after its edits pause. Shared by the search of active
/// peers and of saved contacts.
@MainActor
@Observable
final class SearchAnnouncer {
    /// How long after the last edit the count is spoken.
    static let delay = Duration.milliseconds(400)

    /// The latest count to speak.
    private(set) var latest: SearchAnnouncement?
    /// The count waiting for the end of the edits.
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private let clock: any Clock<Duration>

    /// Creates an announcer that waits on `clock`.
    init(clock: any Clock<Duration>) {
        self.clock = clock
    }

    /// Takes `words` and speaks them `delay` after the last call; an earlier wait is dropped.
    func schedule(_ words: @escaping @MainActor () -> String?) {
        pending?.cancel()
        pending = Task { [weak self, clock] in
            try? await clock.sleep(for: Self.delay)
            guard !Task.isCancelled, let self else { return }
            pending = nil
            guard let text = words() else { return }
            latest = SearchAnnouncement(number: (latest?.number ?? 0) + 1, text: text)
        }
    }

    /// Drops a count that was not spoken yet.
    func cancel() {
        pending?.cancel()
        pending = nil
    }
}

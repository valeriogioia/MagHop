// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import SwiftUI

/// The element that VoiceOver was on, among those that a new pose of iPhone Duo builds again in
/// another place: a message that crosses the fold, or a chat whose list moves beside the
/// conversation (design/duo/README.md: retain the accessibility focus).
struct SpokenPlace<Value: Hashable> {
    /// How long after the focus was lost a new pose still counts as the reason.
    static var grace: TimeInterval { 1 }

    /// The last element with the focus.
    private var value: Value?
    /// When the focus left it; nil while it is there, or when it went away with its view.
    private var leftAt: Date?

    /// Creates a place without a focus.
    init() {}

    /// Follows the focus; nil when it left for an element that is not followed.
    mutating func follow(_ focused: Value?, now: Date = Date()) {
        if let focused {
            value = focused
            leftAt = nil
        } else if leftAt == nil {
            leftAt = now
        }
    }

    /// The element that a new pose took the focus from; nil when it was elsewhere before.
    func interrupted(now: Date = Date()) -> Value? {
        guard let leftAt else { return value }
        return now.timeIntervalSince(leftAt) < Self.grace ? value : nil
    }
}

extension View {
    /// Brings the VoiceOver focus back to the same element after a change of `pose` moved it.
    /// Only on iPhone Duo; elsewhere it does nothing.
    func keepsSpokenPlace<Value: Hashable>(
        _ focus: AccessibilityFocusState<Value?>.Binding, pose: [Bool]
    ) -> some View {
        modifier(SpokenPlaceKeeper(focus: focus, pose: pose))
    }
}

/// See `keepsSpokenPlace(_:pose:)`.
private struct SpokenPlaceKeeper<Value: Hashable>: ViewModifier {
    let focus: AccessibilityFocusState<Value?>.Binding
    let pose: [Bool]
    @ViewState private var place = SpokenPlace<Value>()
    @Environment(\.isDuo) private var isDuo

    /// The content, unchanged.
    func body(content: Content) -> some View {
        content
            .onChange(of: focus.wrappedValue) { _, focused in
                if isDuo { place.follow(focused) }
            }
            .onChange(of: pose) {
                guard isDuo, let spoken = place.interrupted() else { return }
                Task { @MainActor in
                    // After the system's own move to the changed screen.
                    try? await Task.sleep(for: .milliseconds(600))
                    focus.wrappedValue = spoken
                }
            }
    }
}

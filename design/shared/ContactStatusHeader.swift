// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The host supplies validated text for this destination or nil for hidden and expired notes.
struct MagHopContactNote {
    let text: String
    let isPublic: Bool

    var source: String { isPublic ? "Public" : "Shared privately" }
    var isolatedText: String { "\u{2068}\(text)\u{2069}" }
}

/// The same profile header fits the Mac inspector and both iPad contact presentations.
@available(iOS 26, macOS 26, *)
struct ContactStatusHeader: View {
    let name: String
    let note: MagHopContactNote?
    let activity: String

    var body: some View {
        VStack(spacing: 4) {
            Text(verbatim: name)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            if let note {
                VStack(spacing: 6) {
                    Text(verbatim: note.isolatedText)
                        .font(.body)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) {
                            source(note)
                            Text("·")
                            Text(verbatim: activity)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: 2) {
                            source(note)
                            Text(verbatim: activity)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "Personal status. \(note.isolatedText). \(note.source). \(activity)"))
            } else {
                Text(verbatim: activity).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Keep a visible source label alongside the symbol at every text size.
    private func source(_ note: MagHopContactNote) -> some View {
        HStack(spacing: 4) {
            Image(systemName: note.isPublic ? "globe" : "lock")
            Text(verbatim: note.source)
        }
    }
}

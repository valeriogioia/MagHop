// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// A question about a file and our radio, with what follows from the answer.
struct RadioFileRequest {
    /// What is asked.
    let question: RadioFileQuestion
    /// The message in the chat that it is about; nil for the draft.
    var messageID: UUID?
    /// What Cancel does, when it does more than close the question.
    var cancel: (() -> Void)?
    /// Takes the answer: whether the message goes by radio, or else waits for a server.
    let answer: (_ byRadio: Bool) -> Void
}

extension View {
    /// Shows Send by radio? or File too large for radio while there is a request
    /// (design/radio-send/README.md).
    func radioFileAlert(_ request: Binding<RadioFileRequest?>) -> some View {
        modifier(RadioFileAlert(request: request))
    }
}

/// The question itself, in a system alert.
///
/// On iPhone and iPad the system draws the label of the default button in the tint of the screen, on a
/// fill that is nearly the same. So the alert gets no tint, and the screen under it keeps its own.
private struct RadioFileAlert: ViewModifier {
    @Binding var request: RadioFileRequest?
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The screen under the alert.
    func body(content: Content) -> some View {
        #if os(iOS)
        alert(over: content.tint(theme == .pop ? theme.palette(for: scheme).accent : MagHopStyle.accent)).tint(nil)
        #else
        alert(over: content)
        #endif
    }

    /// A screen with the alert.
    private func alert(over content: some View) -> some View {
        content.alert(
            request?.question.title ?? "",
            isPresented: Binding { request != nil } set: { if !$0 { request = nil } },
            presenting: request
        ) { asked in
            if asked.question.hasServer {
                Button(RadioFileQuestion.waitTitle) { asked.answer(false) }
                    .keyboardShortcut(.defaultAction)
            }
            if !asked.question.isTooLarge {
                Button(RadioFileQuestion.radioTitle) { asked.answer(true) }
            }
            Button(asked.question.cancelTitle, role: .cancel) { asked.cancel?() }
        } message: { asked in
            Text(asked.question.message)
        }
    }
}

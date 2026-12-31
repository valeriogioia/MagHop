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
        alert(
            request.wrappedValue?.question.title ?? "",
            isPresented: Binding { request.wrappedValue != nil } set: { if !$0 { request.wrappedValue = nil } },
            presenting: request.wrappedValue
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

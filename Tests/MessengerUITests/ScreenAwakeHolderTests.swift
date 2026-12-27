// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import MessengerUI
import Testing

@MainActor
@Suite("Screen kept on")
struct ScreenAwakeHolderTests {
    /// The values given to the system, in order.
    final class Timer {
        var values: [Bool] = []
    }

    /// Stands for a window.
    final class Window {}

    let timer = Timer()
    let first = Window()
    let second = Window()

    /// A holder that records what it gives to the system.
    func makeHolder() -> ScreenAwakeHolder {
        ScreenAwakeHolder { [timer] in timer.values.append($0) }
    }

    @Test("The screen stays on for the work only, and is set once per change")
    func work() {
        let holder = makeHolder()
        holder.windowDidActivate(ObjectIdentifier(first))
        #expect(timer.values.isEmpty)
        holder.begin(reason: "sending an attachment")
        holder.begin(reason: "sending an attachment")
        #expect(timer.values == [true])
        holder.end()
        holder.end()
        #expect(timer.values == [true, false])
    }

    @Test("Work in the background never touches the idle timer")
    func background() {
        let holder = makeHolder()
        holder.begin(reason: "receiving an attachment")
        holder.end()
        #expect(timer.values.isEmpty)
    }

    @Test("Leaving the app in the middle of a transfer releases the screen, and coming back holds it again")
    func returnToForeground() {
        let holder = makeHolder()
        holder.windowDidActivate(ObjectIdentifier(first))
        holder.begin(reason: "sending an attachment")
        holder.windowDidLeave(ObjectIdentifier(first))
        #expect(timer.values == [true, false])
        holder.windowDidLeave(ObjectIdentifier(first))
        holder.windowDidActivate(ObjectIdentifier(first))
        #expect(holder.isKeepingOn)
        holder.windowDidLeave(ObjectIdentifier(first))
        // The work ends while the app is away.
        holder.end()
        holder.windowDidActivate(ObjectIdentifier(first))
        #expect(timer.values == [true, false, true, false])
    }

    @Test("With several windows the screen stays on until the last one leaves")
    func severalWindows() {
        let holder = makeHolder()
        holder.begin(reason: "sending an attachment")
        holder.windowDidActivate(ObjectIdentifier(first))
        holder.windowDidActivate(ObjectIdentifier(second))
        holder.windowDidLeave(ObjectIdentifier(first))
        #expect(timer.values == [true])
        holder.windowDidLeave(ObjectIdentifier(second))
        #expect(timer.values == [true, false])
    }

    @Test("Policy and holder together: a transfer keeps the screen on until the engine is gone")
    func withPolicy() {
        let holder = makeHolder()
        holder.windowDidActivate(ObjectIdentifier(first))
        let policy = BackgroundActivityPolicy(holder: holder, scope: .cutOffByLock)
        let id = UUID()
        policy.observe(.connection(.connected))
        policy.observe(.outboundTransfer(id: id, .progress(TransferProgress(completed: 1, total: 9))))
        #expect(timer.values == [true])
        policy.endAll()
        #expect(timer.values == [true, false])
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import SwiftUI

/// Covers every sheet of the Mac app while App Lock is locked or covering. The windows draw
/// the lock screen or the cover in SwiftUI (`AppLockGuard`, `MagHopSettingsWindow`), but a
/// sheet is a window of its own above them: each one gets an opaque child window with the app
/// mark, so no chat, name or field shows until the app unlocks.
@MainActor
enum MacSheetCover {
    /// The cover windows, by the sheet they cover.
    private static var covers: [ObjectIdentifier: NSWindow] = [:]

    /// Covers all sheets when `covered`, else removes every cover.
    static func update(covered: Bool) {
        guard covered else {
            for (_, cover) in covers {
                cover.parent?.removeChildWindow(cover)
                cover.orderOut(nil)
            }
            covers.removeAll()
            return
        }
        for sheet in NSApp.windows where sheet.sheetParent != nil && sheet.isVisible {
            let id = ObjectIdentifier(sheet)
            guard covers[id] == nil else { continue }
            let cover = NSWindow(contentRect: sheet.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            cover.isReleasedWhenClosed = false
            cover.contentView = NSHostingView(rootView: AppLockCover().magHopAppearance())
            cover.setFrame(sheet.frame, display: true)
            sheet.addChildWindow(cover, ordered: .above)
            covers[id] = cover
        }
    }
}
#endif

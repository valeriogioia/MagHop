// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Access to the system clipboard on iOS and macOS.
enum Clipboard {
    #if os(macOS)
    /// The pasteboard to write to: the system's, or one of its own in tests.
    @MainActor static var pasteboard = NSPasteboard.general
    #endif

    /// Replaces the clipboard content with a text.
    ///
    /// - Returns: Whether the clipboard changed, so success is reported only after writing.
    ///   The check reads the change count only, which never triggers the paste prompt.
    @MainActor
    @discardableResult
    static func copy(_ text: String) -> Bool {
        #if os(iOS)
        let before = UIPasteboard.general.changeCount
        UIPasteboard.general.string = text
        return UIPasteboard.general.changeCount != before
        #elseif os(macOS)
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
        #else
        return false
        #endif
    }

    /// The clipboard's text, read only when the user asks (Paste address), or nil.
    @MainActor
    static func pastedText() -> String? {
        #if os(iOS)
        return UIPasteboard.general.string
        #elseif os(macOS)
        return NSPasteboard.general.string(forType: .string)
        #else
        return nil
        #endif
    }
}

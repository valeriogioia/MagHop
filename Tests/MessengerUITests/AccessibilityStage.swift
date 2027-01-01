// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerUI
import SwiftUI
import Testing

/// An open window with the screens under test, read and pressed as VoiceOver does.
@MainActor
final class AccessibilityStage {
    /// A window that may stay outside every display (see `MacSetupRouteTests`).
    final class FarWindow: NSWindow {
        /// Keeps the place the test chose.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    let window = FarWindow(
        contentRect: CGRect(x: 0, y: 0, width: 390, height: 844), styleMask: [.titled], backing: .buffered, defer: false
    )

    /// Shows `view`.
    init(_ view: some View) {
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view
            .environment(\.magHopTheme, .pop)
            .environment(\.colorScheme, .light)
            .frame(width: 390, height: 844))
        window.alphaValue = 0
        window.orderFrontRegardless()
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
    }

    /// Takes the window away.
    func close() {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.contentView = nil
        window.orderOut(nil)
    }

    /// The first element whose spoken words start with `label`, or are `label`, in the sheet if one is open; nil while
    /// there is none.
    func element(_ label: String, isExact: Bool = false, tries: Int = 60) async throws -> AnyObject? {
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        func find(in element: AnyObject) -> AnyObject? {
            let value = (element as? NSObject)?.value(forKey: "accessibilityValue") as? String
            let words = [element.accessibilityLabel?(), value].compactMap { $0 }
            if words.contains(where: { isExact ? $0 == label : $0.hasPrefix(label) }) { return element }
            for child in element.accessibilityChildren?() ?? [] {
                if let found = find(in: child as AnyObject) { return found }
            }
            return nil
        }
        for _ in 0..<tries {
            NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
            window.attachedSheet?.alphaValue = 0
            let shown = window.attachedSheet ?? window
            shown.contentView?.layoutSubtreeIfNeeded()
            if let content = shown.contentView, let found = find(in: content) { return found }
            try await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    /// Whether `label` shows now or soon.
    func shows(_ label: String) async throws -> Bool { try await element(label) != nil }

    /// Whether `label` is not there.
    func lacks(_ label: String) async throws -> Bool { try await element(label, tries: 1) == nil }

    /// Presses the element with these words, or the row that starts with them, `times` in a row.
    func press(_ label: String, times: Int = 1) async throws {
        let exact = try await element(label, isExact: true, tries: 10)
        let found = if let exact { exact } else { try #require(try await element(label), "\(label) shows") }
        for _ in 0..<times { _ = found.accessibilityPerformPress?() }
    }

    /// Types `text` in the field of the sheet with this placeholder, in place of what it has, and presses
    /// Return. The pages of a stack in a sheet can't be read as VoiceOver does here: AppKit never ends.
    func submit(_ text: String, in placeholder: String) async throws {
        func field(in view: NSView?) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.placeholderAttributedString?.string == placeholder
                || field.placeholderString == placeholder { return field }
            return view?.subviews.lazy.compactMap { field(in: $0) }.first
        }
        for _ in 0..<60 {
            if let sheet = window.attachedSheet, let found = field(in: sheet.contentView), sheet.makeFirstResponder(found),
               let editor = found.currentEditor() as? NSTextView {
                editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
                try await Task.sleep(for: .milliseconds(150))
                editor.insertNewline(nil)
                try await Task.sleep(for: .milliseconds(150))
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("no field \(placeholder)")
    }

    /// Waits until the sheet has gone.
    func sheetGoes() async throws -> Bool {
        for _ in 0..<60 {
            if window.attachedSheet == nil { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}
#endif

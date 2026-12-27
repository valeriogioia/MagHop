// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import SwiftUI

/// How tall a sheet of the main window is: as tall as its screen's content, so nothing scrolls
/// while the display has room.
enum MacSheetHeight {
    /// The shortest sheet, for a screen with little content.
    static let minimum: CGFloat = 420
    /// The room kept free on the display around the tallest sheet: AppKit keeps a sheet about
    /// 32 pt below the menu bar.
    static let margin: CGFloat = 48
    /// The height of the bar with Done, which macOS adds below the sheet's content.
    static let barHeight: CGFloat = 65
    /// How much shorter the content must become before the sheet shrinks, so a line that comes
    /// and goes (a countdown, a notice that wraps) does not make it jump.
    static let shrinkThreshold: CGFloat = 40

    /// The height of a sheet's content.
    ///
    /// - Parameters:
    ///   - content: The height that shows the whole content without scrolling.
    ///   - current: The height the sheet has now; nil for a height of its own.
    ///   - tallest: The most the display allows, from `tallest(display:roomBelowTop:)`.
    ///   - keepsHeight: Whether the content never shrinks the sheet: that of a screen pushed on
    ///     the first one, so stepping into a short form and back does not make it jump, and that
    ///     of a list while the user searches it.
    /// - Returns: `content` between `minimum` and `tallest`; a display shorter than the minimum
    ///   wins over it. A sheet that is only a little taller than its content keeps its height.
    static func fitting(content: CGFloat, current: CGFloat?, tallest: CGFloat, keepsHeight: Bool = false) -> CGFloat {
        let fitted = min(max(content.rounded(.up), minimum), tallest)
        guard let current else { return fitted }
        let kept = min(current, tallest)
        return kept > fitted && (keepsHeight || kept - fitted < shrinkThreshold) ? kept : fitted
    }

    /// The most a display allows for a sheet's content, above the bar with Done.
    ///
    /// - Parameters:
    ///   - display: The height between the menu bar and the Dock.
    ///   - roomBelowTop: For an open sheet, the height from its top edge down to the Dock: macOS
    ///     keeps the top edge in place, so the sheet grows only downward. nil before it opens,
    ///     when macOS places it where it fits.
    static func tallest(display: CGFloat, roomBelowTop: CGFloat?) -> CGFloat {
        let whole = display - margin
        return max(min(whole, roomBelowTop ?? whole) - barHeight, 0).rounded(.down)
    }

    /// The most the display allows for `sheet`, or for a sheet that is about to open.
    @MainActor static func tallest(for sheet: NSWindow?) -> CGFloat {
        let attached = sheet?.sheetParent == nil ? nil : sheet
        guard let visible = (attached?.screen ?? NSScreen.main)?.visibleFrame else {
            return tallest(display: 800, roomBelowTop: nil)
        }
        return tallest(display: visible.height, roomBelowTop: attached.map { $0.frame.maxY - visible.minY })
    }
}

/// The window that shows a view: a sheet's, for the room it has on the display.
@MainActor
final class MacSheetWindow {
    /// The window, once the sheet's content is in it.
    fileprivate(set) weak var window: NSWindow?
}

/// What a screen tells the Mac sheet that shows it.
struct MacSheetContent: Equatable {
    /// The height that shows the whole screen without scrolling.
    let height: CGFloat
    /// Whether the screen is pushed on the sheet's first one.
    let isPushed: Bool
    /// Whether less content leaves the sheet as tall as it is (`MacSheetKeepsHeight`).
    var keepsHeight = false
}

extension EnvironmentValues {
    /// In a sheet of the Mac's main window, tells the sheet the height that shows the current
    /// screen without scrolling, and whether it may shrink the sheet; nil elsewhere.
    @Entry var reportMacSheetContent: (@MainActor (MacSheetContent) -> Void)?
}

extension View {
    /// Fills in `sheet` with the window that shows this view.
    func readsMacSheetWindow(_ sheet: MacSheetWindow) -> some View {
        background(MacSheetWindowReader(sheet: sheet))
    }

    /// Reports the content height of this scrolling screen to the Mac sheet that shows it, when
    /// it appears and whenever it changes. Does nothing outside a sheet.
    func reportsMacSheetContent() -> some View {
        modifier(MacSheetContentReporter())
    }

    /// Prepares a Mac Settings screen that a link pushes directly instead of through a route:
    /// its title leads with the round Back button, and it sizes the sheet that shows it.
    func macPushedPane() -> some View {
        reportsMacSheetContent()
            .environment(\.magHopSettingsPushed, true)
    }
}

/// Hosts the invisible view that knows the sheet's window.
private struct MacSheetWindowReader: NSViewRepresentable {
    let sheet: MacSheetWindow

    /// The invisible view.
    func makeNSView(context: Context) -> MacSheetWindowReaderView {
        let view = MacSheetWindowReaderView()
        view.sheet = sheet
        return view
    }

    /// Keeps the holder current.
    func updateNSView(_ view: MacSheetWindowReaderView, context: Context) {
        view.sheet = sheet
    }
}

/// Hands its window to the sheet.
private final class MacSheetWindowReaderView: NSView {
    var sheet: MacSheetWindow?

    /// Notes the window the view is in.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sheet?.window = window
    }
}

/// Measures the scroll view of a screen for `reportsMacSheetContent()`.
private struct MacSheetContentReporter: ViewModifier {
    @Environment(\.reportMacSheetContent) private var report
    /// Whether the screen is pushed on the sheet's first one.
    @Environment(\.magHopSettingsPushed) private var isPushed
    /// The last measured height, reported again when the screen comes back after a pop.
    @ViewState private var measured: CGFloat?
    /// Whether the screen is the visible one of its stack.
    @ViewState private var isShown = false
    /// Whether the screen asks to keep the sheet's height.
    @ViewState private var keepsHeight = false

    /// The screen with its measurement.
    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
            } action: { _, height in
                measured = height
                if isShown { send(height) }
            }
            .onPreferenceChange(MacSheetKeepsHeight.self) { keeps in
                keepsHeight = keeps
            }
            .onChange(of: keepsHeight) { _, keeps in
                // The content of the end of a search was measured before.
                if isShown, !keeps, let measured { send(measured) }
            }
            .onAppear {
                isShown = true
                if let measured { send(measured) }
            }
            .onDisappear {
                isShown = false
            }
    }

    /// Reports a height, once there is one.
    private func send(_ height: CGFloat) {
        guard height > 0 else { return }
        report?(MacSheetContent(height: height, isPushed: isPushed, keepsHeight: keepsHeight))
    }
}
#endif

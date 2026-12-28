// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI

extension View {
    /// Opens the menu of a contact with a secondary click, and with Shift-F10 while the row has the
    /// keyboard, which the menu of SwiftUI does not offer.
    ///
    /// - Parameters:
    ///   - commands: What the menu offers.
    ///   - focus: Gives the row the keyboard before the menu opens.
    ///   - perform: Carries out a command.
    func macContactMenu(
        _ commands: [SavedContactCommand], focus: @escaping () -> Void, perform: @escaping (SavedContactCommand) -> Void
    ) -> some View {
        modifier(MacContactMenuModifier(commands: commands, focus: focus, perform: perform))
    }
}

/// The two ways into the menu of `macContactMenu(_:focus:perform:)`.
private struct MacContactMenuModifier: ViewModifier {
    let commands: [SavedContactCommand]
    let focus: () -> Void
    let perform: (SavedContactCommand) -> Void

    /// Where the row is in the window, from the top.
    @ViewState private var frame = CGRect.zero

    /// The row.
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onKeyPress(phases: .down) { press in
                guard MacContactMenu.opens(characters: press.characters, modifiers: press.modifiers) else { return .ignored }
                open(at: Self.screenPoint(under: frame))
                return .handled
            }
            .onMacSecondaryClick {
                focus()
                open(at: Self.clickPoint)
            }
    }

    /// Shows the menu once the event that asked for it is over. It waits in the run loop, not in
    /// the main queue, which would hold back the rest of the app while the menu is open.
    private func open(at point: NSPoint) {
        RunLoop.main.perform(inModes: [.default]) {
            MainActor.assumeIsolated {
                let menu = MacContactMenu.make(commands, perform: perform)
                // Light or dark as chosen in the app, also when the system is the other.
                menu.appearance = NSApp.keyWindow?.effectiveAppearance
                menu.popUp(positioning: nil, at: point, in: nil)
            }
        }
    }

    /// The point on the screen of the click being handled.
    private static var clickPoint: NSPoint {
        guard let event = NSApp.currentEvent, let window = event.window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    /// The point on the screen under the name of a row.
    private static func screenPoint(under frame: CGRect) -> NSPoint {
        guard let window = NSApp.keyWindow, let content = window.contentView else { return NSEvent.mouseLocation }
        let inWindow = NSPoint(x: frame.minX + 56, y: content.bounds.height - frame.maxY + 6)
        return window.convertPoint(toScreen: inWindow)
    }
}

/// The menu of a contact.
@MainActor
enum MacContactMenu {
    /// F10 as a key press reports it.
    static let f10 = Character(UnicodeScalar(UInt16(NSF10FunctionKey))!)

    /// Whether a key opens the menu: Shift-F10.
    static func opens(characters: String, modifiers: EventModifiers) -> Bool {
        characters == String(f10) && modifiers.isSuperset(of: .shift) && modifiers.isDisjoint(with: [.command, .option, .control])
    }

    /// The menu, with the red command apart at the end.
    static func make(_ commands: [SavedContactCommand], perform: @escaping (SavedContactCommand) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.delegate = MacContactMenuColors.shared
        for command in commands {
            if command.isDestructive, !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(MacContactMenuItem(command, perform: perform))
        }
        return menu
    }
}

/// Takes the red off the command under the pointer, where the menu draws white on its own color.
@MainActor
private final class MacContactMenuColors: NSObject, NSMenuDelegate {
    static let shared = MacContactMenuColors()

    /// Colors every command for its new state.
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for case let command as MacContactMenuItem in menu.items { command.color(isHighlighted: command === item) }
    }
}

/// One command of the menu, which carries itself out.
private final class MacContactMenuItem: NSMenuItem {
    private let command: SavedContactCommand
    private let run: () -> Void

    /// Creates the item of `command`.
    init(_ command: SavedContactCommand, perform: @escaping (SavedContactCommand) -> Void) {
        self.command = command
        run = { perform(command) }
        super.init(title: command.title, action: #selector(choose), keyEquivalent: "")
        target = self
        color(isHighlighted: false)
    }

    /// Shows a destructive command in red, except on the color of the highlight. macOS 27 hides the
    /// symbols of a menu unless they are asked for.
    func color(isHighlighted: Bool) {
        let size = NSImage.SymbolConfiguration(scale: .medium)
        var symbol = size
        if command.isDestructive {
            let color = isHighlighted ? NSColor.selectedMenuItemTextColor : .systemRed
            attributedTitle = NSAttributedString(string: command.title, attributes: [
                .foregroundColor: color, .font: NSFont.menuFont(ofSize: 0),
            ])
            symbol = size.applying(.init(paletteColors: [color]))
        }
        image = NSImage(systemSymbolName: command.systemImage, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbol)
        if #available(macOS 27.0, *) { preferredImageVisibility = .visible }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("Not used from a nib")
    }

    /// Carries out the command.
    @objc private func choose() {
        run()
    }
}

/// The question before a contact is removed (`contacts-remove` of design/macos): Cancel has the
/// keyboard, and Escape answers it too. A change that could not be saved stays here with Try again.
struct MacRemoveContactSheet: View {
    let question: ContactRemovalQuestion
    /// Removes the contact; false when it could not be saved.
    let remove: (Data) -> Bool

    @Environment(\.dismiss) private var dismiss
    @FocusState private var control: MacContactsControl?
    @ViewState private var showsControlFocus = true
    @ViewState private var hasFailed = false

    /// The title, what stays and what ends, and the two answers.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(question.title)
                .font(.system(size: 17, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(question.message)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .padding(.top, 10)
            if hasFailed {
                Text(SavedContactText.removeFailed)
                    .font(.system(size: 13))
                    .foregroundStyle(MagHopStyle.error)
                    .padding(.top, 10)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                answer("Cancel", control: .cancel, kind: .plain) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                answer(hasFailed ? "Try again" : "Remove", control: .confirm, kind: .danger, action: confirm)
            }
            .padding(.top, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(21)
        .frame(width: 360)
        .background(MagHopSurface.group.ignoresSafeArea())
        .onKeyPress(phases: .down) { press in
            // Shift-Tab types the back tab.
            guard press.key == .tab || press.characters == "\u{19}", !NSApp.isFullKeyboardAccessEnabled else { return .ignored }
            showsControlFocus = true
            control = MacContactsControl.next(
                after: control, in: [.cancel, .confirm], isBackward: press.modifiers.contains(.shift)
            )
            return .handled
        }
        // Not `defaultFocus`, which would hold the focus on Cancel against Tab.
        .onAppear { control = .cancel }
    }

    /// One of the two answers.
    private func answer(
        _ title: String, control place: MacContactsControl, kind: MacPanelButtonStyle.Kind, action: @escaping () -> Void
    ) -> some View {
        Button(title, action: action)
            .buttonStyle(.macPanel(kind))
            .modifier(MacContactsControlKeyboard(
                place: place, focus: $control, showsFocus: $showsControlFocus, action: action
            ))
    }

    /// Removes the contact and closes, or says that it is still there.
    private func confirm() {
        guard !remove(question.destination) else {
            dismiss()
            return
        }
        hasFailed = true
        AccessibilityNotification.Announcement(SavedContactText.removeFailed).post()
    }
}
#endif

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

// Screens and actions that iPhone and iPad draw full width and the Mac Settings grid draws
// compact, for the shared network screens (Connection, servers, Offline delivery) and the
// other screens a Mac Settings pane pushes.

/// An action at the end of a screen.
struct ScreenAction {
    /// The button's title.
    let title: LocalizedStringKey
    /// Whether the action can run now.
    var isEnabled = true
    /// Whether Return runs it on the Mac: the action that ends a form.
    var isDefault = false
    /// What VoiceOver reads instead of the title.
    var spokenTitle: String?
    /// What VoiceOver says the action does.
    var hint: String?
    /// What the button does.
    let action: () -> Void
}

/// The actions at the end of a screen: the full-width primary button above the quiet one, or
/// in a Mac Settings pane (and where `magHopPanelActions` is on) Mac panel buttons side by side,
/// the quiet one first.
struct ScreenActions: View {
    var primary: ScreenAction?
    var secondary: ScreenAction?
    /// Another quiet action: below the secondary one, or first on a Mac line.
    var tertiary: ScreenAction?
    /// Whether the secondary action is Cancel, which Esc runs on the Mac.
    var secondaryIsCancel = false

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.magHopPanelActions) private var panelActions

    /// The buttons.
    var body: some View {
        #if os(macOS)
        if settingsPane || panelActions {
            panelButtons
        } else {
            standardButtons
        }
        #else
        standardButtons
        #endif
    }

    /// The full-width buttons, stacked by the screen's footer.
    @ViewBuilder
    private var standardButtons: some View {
        if let primary {
            MagHopPrimaryButton(title: primary.title, action: primary.action)
                .modifier(ScreenActionTraits(action: primary))
        }
        if let secondary {
            MagHopSecondaryButton(title: secondary.title, action: secondary.action)
                .modifier(ScreenActionTraits(action: secondary))
        }
        if let tertiary {
            MagHopSecondaryButton(title: tertiary.title, action: tertiary.action)
                .modifier(ScreenActionTraits(action: tertiary))
        }
    }

    #if os(macOS)
    /// The Mac panel buttons on one line.
    private var panelButtons: some View {
        HStack(spacing: 8) {
            if let tertiary {
                Button(tertiary.title, action: tertiary.action)
                    .buttonStyle(.macPanel(.plain))
                    .modifier(ScreenActionTraits(action: tertiary))
            }
            if let secondary {
                Button(secondary.title, action: secondary.action)
                    .buttonStyle(.macPanel(.plain))
                    .modifier(ScreenActionTraits(action: secondary))
                    .keyboardShortcut(secondaryIsCancel ? .cancelAction : nil)
            }
            if let primary {
                Button(primary.title, action: primary.action)
                    .buttonStyle(.macPanel(.main))
                    .modifier(ScreenActionTraits(action: primary))
                    .keyboardShortcut(primary.isDefault ? .defaultAction : nil)
            }
        }
    }
    #endif
}

/// Whether an action can run, and what VoiceOver reads for it.
private struct ScreenActionTraits: ViewModifier {
    let action: ScreenAction

    /// The button with its state, label and hint.
    func body(content: Content) -> some View {
        content
            .disabled(!action.isEnabled)
            .accessibilityLabel(action.spokenTitle.map { Text(verbatim: $0) } ?? Text(action.title))
            .accessibilityHint(Text(verbatim: action.hint ?? ""))
    }
}

extension EnvironmentValues {
    /// Whether `ScreenActions` draws Mac panel buttons outside a Mac Settings pane too, as in
    /// the footer of a Mac sheet. Ignored on iOS.
    @Entry var magHopPanelActions = false
}

/// A `ContactScreen` with its actions, or in a Mac Settings pane the pane's grid: the pane
/// title (led by the round Back when pushed) with its note, the content, and the actions on the
/// trailing edge below it.
struct SettingsContactScreen<Content: View>: View {
    let title: String
    var message: String?
    var hero: String?
    /// The name of the screen for navigation and VoiceOver outside the pane; the title by
    /// default.
    var barTitle: String?
    /// The actions; nil for a screen without a footer.
    var actions: ScreenActions?
    @ViewBuilder let content: () -> Content

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.magHopPanelActions) private var panelActions

    /// The screen.
    var body: some View {
        if settingsPane {
            SettingsPaneScroll(title: title, note: message) {
                content()
                if let actions, actions.primary != nil || actions.secondary != nil {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        actions
                    }
                }
            }
        } else if let actions {
            ContactScreen(title: title, message: message, hero: hero, barTitle: barTitle, content: content) {
                #if os(macOS)
                if panelActions {
                    actions
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    actions
                }
                #else
                actions
                #endif
            }
        } else {
            ContactScreen(title: title, message: message, hero: hero, barTitle: barTitle, content: content)
        }
    }
}

/// The scrolling body of a Mac Settings pane: the 22 pt title with an optional note under it,
/// then the content 22 pt apart on the grid's insets.
struct SettingsPaneScroll<Content: View>: View {
    let title: String
    var note: String?
    /// Whether a short notice stands in place of the title, which keeps its room.
    var isTitleCovered = false
    /// Whether the content never becomes shorter, as during a search: the end of a shorter one
    /// would pull a pane that is scrolled down, with the field in it.
    var keepsHeight = false
    @ViewBuilder let content: () -> Content

    /// The pane.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        // Before the title's style, which adds the Back button beside it.
                        .opacity(isTitleCovered ? 0 : 1)
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let note {
                        Text(note)
                            .magHopSettingsNote()
                    }
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
            .modifier(KeptHeight(isOn: keepsHeight))
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }
}

/// Keeps a view as tall as it was at its tallest while `isOn`.
private struct KeptHeight: ViewModifier {
    let isOn: Bool
    /// The height now, or the tallest one since `isOn`.
    @ViewState private var height: CGFloat = 0

    /// The view at the top of the height it keeps.
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
                height = isOn ? max(height, measured) : measured
            }
            .onChange(of: isOn) { _, isOn in
                if !isOn { height = 0 }
            }
            .frame(minHeight: isOn ? height : nil, alignment: .top)
    }
}

/// Why an entry or an action failed, under a field or a group of a Mac Settings pane: the
/// grid's 12 pt note in the red of failures (`.net-feedback` in design/macos/network.css).
struct SettingsPaneError: View {
    let text: String

    /// The reason.
    var body: some View {
        Text(text)
            .font(.system(size: MagHopStyle.settingsNoteSize))
            .foregroundStyle(MagHopTone.badText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 3)
    }
}

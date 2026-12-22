// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// "Choose a server" (`mvp-serverChoice`, and `server-choice` on iPad): Prometheus One, selected
/// at first, or a custom server. Selecting only changes the primary action: Connect saves and
/// connects, Continue opens the form.
struct ServerChoiceStep: View {
    @Bindable var setup: FirstServerSetup
    /// Goes back to the name step, for the panel's own Back.
    let back: () -> Void
    /// The primary action for the current selection.
    let proceed: () -> Void

    /// The title, the two options, and the primary action.
    var body: some View {
        SetupStepScreen(
            title: "Choose a server",
            message: "If you’re not sure, use Prometheus One.",
            actionTitle: LocalizedStringKey(setup.choice.actionTitle),
            actionEnabled: !setup.isSaving,
            systemImage: "globe",
            back: back,
            action: proceed
        ) {
            ServerChoiceGroup(selection: $setup.choice)
        }
    }
}

/// The single-selection group of the two servers. Each option is one VoiceOver button with its
/// name, description and selected state; with a hardware keyboard, the arrow keys move the
/// selection while the group has the focus.
struct ServerChoiceGroup: View {
    @Binding var selection: FirstServerChoice

    @FocusState private var focused: Bool
    @Environment(\.setupPanel) private var panel

    /// The two options.
    var body: some View {
        VStack(spacing: panel ? 12 : 14) {
            option(.defaultServer, title: DefaultServer.name, detail: DefaultServer.address)
            option(.custom, title: "Custom server", detail: "Use your own address and port.")
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            selection = press.key == .upArrow ? .defaultServer : .custom
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Server")
    }

    /// One option, focused when it is the selected one of a focused group.
    private func option(_ choice: FirstServerChoice, title: String, detail: String) -> some View {
        ServerOptionRow(title: title, detail: detail, isSelected: selection == choice, isFocused: focused && selection == choice) {
            selection = choice
        }
    }
}

/// One server option (`.setup-server` in the design, `.net-server-option` on iPad): the name over
/// its description, and a check in a circle. The whole row is the target.
struct ServerOptionRow: View {
    let title: String
    let detail: String
    let isSelected: Bool
    let isFocused: Bool
    let select: () -> Void

    @Environment(\.setupPanel) private var panel
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The row with its outline.
    var body: some View {
        let palette = theme.palette(for: scheme)
        // The iPad and Mac panel selects in Pop's action color, the iPhone in the link color.
        let selection = panel && theme == .pop ? palette.action : palette.accent
        let check = panel && theme == .pop ? palette.actionText : palette.surface
        let shape = RoundedRectangle(cornerRadius: panel ? (theme == .pop ? 14 : 17) : MagHopStyle.groupRadius, style: .continuous)
        Button(action: select) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(palette.muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    Circle()
                        .fill(isSelected ? selection : .clear)
                    Circle()
                        .strokeBorder(isSelected ? .clear : palette.muted, lineWidth: 1.5)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(check)
                    }
                }
                .frame(width: 24, height: 24)
            }
            .padding(.horizontal, panel ? 18 : 16)
            .padding(.vertical, 14)
            .frame(minHeight: 77)
            .background(isSelected && panel ? selection.opacity(0.06) : .clear, in: shape)
            .background(MagHopSurface.group, in: shape)
            .overlay {
                shape.strokeBorder(isSelected ? selection : palette.hairline, lineWidth: isSelected ? 2 : 1)
            }
            .overlay {
                if isFocused {
                    shape.inset(by: -4).strokeBorder(palette.accent.opacity(0.3), lineWidth: 3)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A server step of the first-launch setup: the step screen on iPhone and in narrow iPad windows,
/// or a centered panel with Back beside the primary action in a wide window (design/ipad, `setup`
/// and `server-choice`; see `setupPanel`).
struct SetupStepScreen<Content: View>: View {
    let title: String
    let message: String
    /// The panel's own text, where its board differs; nil uses `message`.
    var panelMessage: String?
    let actionTitle: LocalizedStringKey
    let actionEnabled: Bool
    /// The hero symbol.
    let systemImage: String
    /// Whether the step screen shows the hero symbol too, as the panel always does.
    var showsSymbolOnPhone = true
    let back: () -> Void
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.setupPanel) private var panel
    @Environment(\.magHopTheme) private var theme

    /// The step in the layout of the window.
    var body: some View {
        if panel {
            panelBody
        } else {
            StepScreen(
                title: title,
                message: message,
                actionTitle: actionTitle,
                actionEnabled: actionEnabled,
                leading: showsSymbolOnPhone ? .symbol(systemImage) : .none,
                action: action,
                content: content
            )
        }
    }

    /// The centered panel, scrolling when the window is short or the keyboard is up.
    private var panelBody: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Image(systemName: systemImage)
                        .font(.system(size: 26))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .frame(width: 60, height: 60)
                        .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityHidden(true)
                        .padding(.bottom, 16)
                    Text(title)
                        .font(.title.weight(theme.titleWeight))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 8)
                    Text(panelMessage ?? message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 390)
                        .padding(.bottom, 22)
                    content()
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 10) {
                        SetupPanelButton(title: "Back", isPrimary: false, action: back)
                            .keyboardShortcut(.cancelAction)
                        SetupPanelButton(title: actionTitle, isPrimary: true, action: action)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!actionEnabled)
                    }
                    .padding(.top, 20)
                }
                .multilineTextAlignment(.center)
                .padding(36)
                .frame(maxWidth: 528)
                .background(MagHopSurface.background, in: panelShape)
                .overlay { panelShape.strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
                .background { panelShape.fill(.black.opacity(0.18)).blur(radius: 34).offset(y: 20) }
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .navigationBarHiddenOnIOS()
    }

    /// The outline of the panel.
    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 34, style: .continuous)
    }
}

/// A button of the setup panel's footer: the action in the theme's color, or a quiet Back.
struct SetupPanelButton: View {
    let title: LocalizedStringKey
    let isPrimary: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    /// The capsule with its title.
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isPrimary ? AnyShapeStyle(MagHopThemedStyle.actionText) : AnyShapeStyle(.primary))
                .padding(.horizontal, isPrimary ? 24 : 16)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .background(isPrimary ? MagHopThemedStyle.action : MagHopThemedStyle.group, in: Capsule())
                .overlay {
                    if !isPrimary {
                        Capsule().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.55)
    }
}

extension EnvironmentValues {
    /// Whether the server steps of the first-launch setup show as a centered panel. Set by
    /// `OnboardingFlow`; the same form inside Settings keeps the step screen.
    @Entry var setupPanel = false
}

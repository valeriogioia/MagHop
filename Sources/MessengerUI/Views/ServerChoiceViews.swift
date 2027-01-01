// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// "Choose a server" (`mvp-serverChoice`, and `server-choice` on iPad): Prometheus One, selected
/// at first, or a custom server. Where a radio can be used it is "Choose a connection", with LoRa radio
/// as the third option (`first-choice` in design/radio). Selecting only changes the primary action:
/// Connect saves and connects, Continue opens the next step.
struct ServerChoiceStep: View {
    @Bindable var setup: FirstServerSetup
    /// Whether LoRa radio says here what a radio can’t do; the guided setup says it on Add radio.
    var showsLimits = true
    /// Goes back to the name step, for the panel's own Back.
    let back: () -> Void
    /// The primary action for the current selection.
    let proceed: () -> Void

    /// The title, the two options, and the primary action.
    var body: some View {
        SetupStepScreen(
            title: setup.choices.contains(.radio) ? "Choose a connection" : "Choose a server",
            message: "If you’re not sure, use Prometheus One.",
            actionTitle: LocalizedStringKey(setup.choice.actionTitle),
            actionEnabled: !setup.isSaving,
            systemImage: "globe",
            back: back,
            action: proceed
        ) {
            ServerChoiceGroup(selection: $setup.choice, choices: setup.choices, showsLimits: showsLimits)
        }
    }
}

/// The sizes of the setup panel, in points: the iPad boards, or the smaller Mac ones
/// (`.net-intro` and `.net-server-option` in design/ipad and design/macos).
enum SetupPanelMetrics {
    #if os(macOS)
    static let width: CGFloat = 482
    static let titleSize: CGFloat = 28
    static let messageFont = Font.system(size: 14)
    static let messageWidth: CGFloat = 358
    static let optionTitleFont = Font.system(size: 13.5, weight: .semibold)
    static let optionDetailFont = Font.system(size: 12)
    static let optionHeight: CGFloat = 64
    static let optionInset: CGFloat = 16
    static let optionPadding: CGFloat = 10
    static let optionGap: CGFloat = 10
    static let checkSize: CGFloat = 20
    static let buttonFont = Font.system(size: 13, weight: .semibold)
    static let buttonHeight: CGFloat = 34
    static let actionWidth: CGFloat = 148
    static let headingFont = Font.system(size: 15, weight: .bold)
    #else
    static let width: CGFloat = 528
    static let radius: CGFloat = 34
    static let titleSize: CGFloat = 0
    static let messageFont = Font.callout
    static let messageWidth: CGFloat = 390
    static let optionTitleFont = Font.body.weight(.semibold)
    static let optionDetailFont = Font.subheadline
    static let optionHeight: CGFloat = 77
    static let optionInset: CGFloat = 18
    static let optionPadding: CGFloat = 14
    static let optionGap: CGFloat = 12
    static let checkSize: CGFloat = 24
    static let buttonFont = Font.subheadline.weight(.semibold)
    static let buttonHeight: CGFloat = MagHopStyle.minimumTarget
    static let actionWidth: CGFloat = 0
    static let headingFont = Font.headline.bold()
    #endif

    /// The title in the theme's weight, scaling with the text size on iPad.
    static func titleFont(_ weight: Font.Weight) -> Font {
        titleSize > 0 ? .system(size: titleSize, weight: weight) : .title.weight(weight)
    }
}

/// The single-selection group of the servers, and of a radio where one can be used. Each option is one VoiceOver button with its
/// name, description and selected state; with a hardware keyboard, the arrow keys move the
/// selection while the group has the focus.
struct ServerChoiceGroup: View {
    @Binding var selection: FirstServerChoice
    /// The options, in their order.
    var choices = FirstServerChoice.servers
    /// See `ServerChoiceStep.showsLimits`.
    var showsLimits = true

    @FocusState private var focused: Bool
    @Environment(\.setupPanel) private var panel

    /// The options, and under them what a radio can’t do while it is selected.
    var body: some View {
        VStack(spacing: panel ? SetupPanelMetrics.optionGap : 14) {
            ForEach(choices, id: \.self) { option($0) }
            if selection == .radio, showsLimits {
                Text(RelayPresentation.radioNote)
                    .font(panel ? SetupPanelMetrics.optionDetailFont : .subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
        .focusable()
        .focused($focused)
        #if os(macOS)
        // The keyboard starts on the selected option, as on the board.
        .onAppear { focused = true }
        #endif
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            let next = selection.neighbor(in: choices, isBelow: press.key == .downArrow)
            if next != selection {
                selection = next
                // The keyboard moves the selection without the focus of VoiceOver.
                let words = [Self.title(of: next), Self.detail(of: next)] + (next == .radio && showsLimits ? [RelayPresentation.radioNote] : [])
                AccessibilityNotification.Announcement(words.joined(separator: ", ")).post()
            }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(choices.contains(.radio) ? "Connection" : "Server")
    }

    /// One option, focused when it is the selected one of a focused group.
    private func option(_ choice: FirstServerChoice) -> some View {
        let isSelected = selection == choice
        return ServerOptionRow(
            title: Self.title(of: choice), detail: Self.detail(of: choice), isSelected: isSelected, isFocused: focused && isSelected
        ) {
            selection = choice
        }
    }

    /// The name of an option.
    private static func title(of choice: FirstServerChoice) -> String {
        switch choice {
        case .defaultServer: DefaultServer.name
        case .custom: "Custom server"
        case .radio: "LoRa radio"
        }
    }

    /// The line under the name.
    private static func detail(of choice: FirstServerChoice) -> String {
        switch choice {
        case .defaultServer: DefaultServer.address
        case .custom: "Use your own address and port."
        case .radio: "Use an RNode over Bluetooth or Wi-Fi."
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
        let checkSize = panel ? SetupPanelMetrics.checkSize : 24
        Button(action: select) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(panel ? SetupPanelMetrics.optionTitleFont : .body.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    Text(detail)
                        .font(panel ? SetupPanelMetrics.optionDetailFont : .subheadline)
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
                .frame(width: checkSize, height: checkSize)
            }
            .padding(.horizontal, panel ? SetupPanelMetrics.optionInset : 16)
            .padding(.vertical, panel ? SetupPanelMetrics.optionPadding : 14)
            .frame(minHeight: panel ? SetupPanelMetrics.optionHeight : 77)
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
        // The new element has lost the press of the button.
        .accessibilityAction { select() }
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

    /// The centered panel.
    private var panelBody: some View {
        SetupPanelPage {
            SetupPanelHeader(title: title, message: panelMessage ?? message, systemImage: systemImage)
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
        .navigationBarHiddenOnIOS()
        #if os(macOS)
        // The panel has its own Back.
        .navigationBarBackButtonHidden(true)
        #endif
    }
}

/// The symbol, the title and the sentence at the top of a setup panel.
struct SetupPanelHeader: View {
    let title: String
    let message: String?
    let systemImage: String

    @Environment(\.magHopTheme) private var theme

    /// The three parts, centered.
    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: systemImage)
                .font(.system(size: 26))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 60, height: 60)
                .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
                .padding(.bottom, 16)
            Text(title)
                .font(SetupPanelMetrics.titleFont(theme.titleWeight))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 8)
            if let message {
                Text(message)
                    .font(SetupPanelMetrics.messageFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: SetupPanelMetrics.messageWidth)
            }
        }
        .padding(.bottom, 22)
    }
}

/// The page of a setup panel: the content in a centered card in a wide iPad window, on the window itself
/// on the Mac, scrolling when the window is short or the keyboard is up; or the whole of a sheet.
struct SetupPanelPage<Content: View>: View {
    /// Whether the content stands in a card in the middle of the window; false in a sheet, which has an
    /// edge of its own and starts at the top.
    var isCard = true
    @ViewBuilder let content: () -> Content

    /// The page.
    var body: some View {
        Group {
            if isCard {
                GeometryReader { proxy in
                    scroll(minHeight: proxy.size.height)
                }
            } else {
                scroll(minHeight: nil)
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }

    /// The content with its margins, at least as tall as the window it is centered in.
    private func scroll(minHeight: CGFloat?) -> some View {
        ScrollView {
            VStack(spacing: 0, content: content)
                .multilineTextAlignment(.center)
                .padding(36)
                .frame(maxWidth: SetupPanelMetrics.width)
                #if os(iOS)
                // On the Mac the window itself is the panel.
                .background {
                    if isCard {
                        panelShape.fill(.black.opacity(0.18)).blur(radius: 34).offset(y: 20)
                        panelShape.fill(MagHopSurface.background)
                    }
                }
                .overlay {
                    if isCard { panelShape.strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
                }
                #endif
                .padding(isCard ? 24 : 0)
                .frame(maxWidth: .infinity, minHeight: minHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
    }

    #if os(iOS)
    /// The outline of the card.
    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SetupPanelMetrics.radius, style: .continuous)
    }
    #endif
}

/// A button of the setup panel's footer: the action in the theme's color, or a quiet Back.
struct SetupPanelButton: View {
    /// How wide the button is.
    enum Layout {
        /// Beside Back: the primary action has a least width.
        case footer
        /// A recovery action: the whole width on iPad, its natural width on the Mac.
        case panelAction
    }

    let title: LocalizedStringKey
    let isPrimary: Bool
    var layout = Layout.footer
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    /// The capsule with its title.
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(SetupPanelMetrics.buttonFont)
                .foregroundStyle(isPrimary ? AnyShapeStyle(MagHopThemedStyle.actionText) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, layout == .panelAction ? 14 : isPrimary ? 24 : 16)
                .frame(minWidth: minWidth, maxWidth: fillsWidth ? .infinity : nil, minHeight: minHeight)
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

    /// The least width.
    private var minWidth: CGFloat {
        isPrimary && layout == .footer ? SetupPanelMetrics.actionWidth : 0
    }

    /// The least height: the wide buttons of iPad are a little taller.
    private var minHeight: CGFloat {
        fillsWidth ? 48 : SetupPanelMetrics.buttonHeight
    }

    /// Whether the button takes the whole width.
    private var fillsWidth: Bool {
        #if os(macOS)
        false
        #else
        layout == .panelAction
        #endif
    }
}

/// A quiet action of a setup panel, in words: the whole width on iPad, its own width on the Mac.
struct SetupPanelQuietButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    /// The words in the accent color.
    var body: some View {
        #if os(macOS)
        Button(action: action) {
            Text(title)
                .font(SetupPanelMetrics.buttonFont)
                .foregroundStyle(MagHopThemedStyle.accent)
                .padding(.horizontal, 14)
                .frame(minHeight: SetupPanelMetrics.buttonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #else
        MagHopSecondaryButton(title: title, action: action)
        #endif
    }
}

extension EnvironmentValues {
    /// Whether the server steps of the first-launch setup show as a centered panel. Set by
    /// `OnboardingFlow`; the same form inside Settings keeps the step screen.
    @Entry var setupPanel = false
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Status tones of the MVP boards. Each tone also has a text label, so meaning never depends on
/// color alone.
enum MagHopTone {
    /// Connected, valid.
    case good
    /// Recovering: connection lost, retrying.
    case warning
    /// Failed or blocked.
    case bad
    /// In progress.
    case progress
    /// Off or unknown.
    case neutral

    /// Amber text of warnings (the retry notice), readable in Light and Dark.
    static let warningText = MagHopSurface.adaptive(light: 0x7A4E00, dark: 0xF2C46D)
    /// Amber background of the retry notice.
    static let warningFill = MagHopSurface.adaptive(light: 0xFDF1DA, dark: 0x3A2E15)
    /// Blue background of informational notices.
    static let infoFill = MagHopSurface.adaptive(light: 0xE8F0FD, dark: 0x1B2A44)
    /// Red-tinted background of the invalid-signature card.
    static let badFill = MagHopSurface.adaptive(light: 0xFDECEC, dark: 0x3B2426)
    /// Red text of failures, readable on both backgrounds.
    static let badText = MagHopSurface.adaptive(light: 0xA12729, dark: 0xFF9A96)

    /// The color of the dot and of the status text.
    var color: Color {
        switch self {
        case .good: MagHopStyle.connected
        case .warning: Self.warningText
        case .bad: Self.badText
        case .progress: MagHopStyle.accent
        case .neutral: .secondary
        }
    }

    /// The color of the dot and of the status text in the active theme: the progress tone
    /// takes the theme's accent; the semantic good, warning and bad tones are the same in
    /// every theme.
    var style: AnyShapeStyle {
        self == .progress ? AnyShapeStyle(MagHopThemedStyle.accentFill) : AnyShapeStyle(color)
    }

    /// The tone of a connection phase.
    init(_ phase: ConnectionPhase) {
        switch phase {
        case .connected: self = .good
        case .lost: self = .warning
        // A public hub that waits on purpose: amber, like the other waits of the hub guard.
        case .delayed: self = .warning
        case .unreachable where phase.isGuardWait: self = .warning
        case .unreachable, .localNetworkDenied: self = .bad
        case .connecting: self = .progress
        case .off: self = .neutral
        }
    }
}

/// A colored dot with a status text, read as one element.
struct StatusLabel: View {
    let tone: MagHopTone
    let text: String
    var font: Font = .subheadline.weight(.semibold)

    /// The dot and the text.
    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tone.style)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            Text(text)
                .font(font)
                .foregroundStyle(tone == .neutral ? AnyShapeStyle(Color.secondary) : tone.style)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The small heading above a group of rows.
struct SectionTitle: View {
    let text: String
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The heading text: in a Mac Settings pane the grid's 13 pt bold group heading in the
    /// primary color (design/macos/prefs.css `.pref-group-title`).
    var body: some View {
        if settingsPane {
            Text(text)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.primary)
                .padding(.leading, 3)
                .accessibilityAddTraits(.isHeader)
        } else {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// A row of a group: symbol, title, optional subtitle, an optional trailing value, and a
/// chevron when it opens something.
struct CardRow: View {
    let systemImage: String?
    let title: String
    var subtitle: String?
    var showsChevron = false
    /// The symbol's color; nil uses the theme's accent.
    var tint: Color?
    /// A short value aligned to the trailing edge, such as a time.
    var value: String?
    /// The symbol before the value, such as the globe of Everyone. Such a value is a choice, in the
    /// color of text.
    var valueImage: String?
    /// The title color; nil for the primary text color, the accent for an action row.
    var titleTint: Color?
    /// The subtitle's color; nil for the secondary one. What the person wrote has the primary one.
    var subtitleTint: Color?
    /// Whether the symbol stays in a Mac Settings pane that drops row symbols, as Show my code
    /// does on the Profile board.
    var keepsSymbolInSettingsPane = false

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.magHopSettingsRowSymbols) private var settingsRowSymbols
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The symbol, the two lines, and the chevron; the Mac Settings grid's row in a pane.
    var body: some View {
        if settingsPane {
            settingsBody
        } else {
            standardBody
        }
    }

    /// The Mac Settings grid's row (design/macos/prefs.css `.pref-row`): 12 pt sides, a 43 pt
    /// minimum height, the 13 pt title, a 12 pt subtitle and the 13 pt value on the trailing
    /// edge, which moves under the title at accessibility text sizes. The leading symbol shows
    /// only where the pane's board has one.
    private var settingsBody: some View {
        let stacksValue = typeSize.isAccessibilitySize
        return HStack(spacing: 10) {
            if let systemImage, settingsRowSymbols || keepsSymbolInSettingsPane {
                Image(systemName: systemImage)
                    .font(.system(size: 15))
                    .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(MagHopThemedStyle.accent))
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(titleTint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if stacksValue, let value {
                    Text(value)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if !stacksValue, let value {
                if let valueImage {
                    Image(systemName: valueImage)
                        .font(.system(size: 13))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .accessibilityHidden(true)
                }
                // A value with a symbol is a choice, which the board has in the color of text.
                Text(value)
                    .font(.system(size: 13, weight: valueImage == nil ? .regular : .medium))
                    .foregroundStyle(valueImage == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .multilineTextAlignment(.trailing)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, MagHopStyle.settingsRowInset)
        .padding(.vertical, 7)
        .frame(minHeight: MagHopStyle.settingsRowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The standard row.
    private var standardBody: some View {
        HStack(spacing: 14) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 18))
                    .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(MagHopThemedStyle.accent))
                    .frame(width: 26)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(titleTint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(subtitleTint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let value {
                if let valueImage {
                    Image(systemName: valueImage)
                        .font(.subheadline)
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(.subheadline.weight(valueImage == nil ? .regular : .semibold))
                    .foregroundStyle(valueImage == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .multilineTextAlignment(.trailing)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 62)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A row of a Settings group with a choice on its trailing edge (`select` in design/macos/prefs.js and
/// design/ipad/shared/prefs.js): the title, and a system menu sized to the current choice. VoiceOver reads
/// one menu with the title and its value.
struct SettingsPickerRow<Value: Hashable>: View {
    let title: String
    let selection: Binding<Value>
    let choices: [Value]
    /// The text of a choice in the menu.
    let label: (Value) -> String
    /// What the choice decides, for VoiceOver.
    var hint: String?

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The title, the flexible gap and the menu.
    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Picker(title, selection: selection) {
                ForEach(choices, id: \.self) { choice in
                    Text(label(choice)).tag(choice)
                }
            }
            .pickerStyle(.menu)
            .tint(MagHopThemedStyle.accent)
            .labelsHidden()
            .fixedSize()
            .accessibilityHint(hint.map { Text($0) } ?? Text(""))
        }
        .magHopGroupRowInsets(minHeight: 52)
    }
}

/// A rounded notice with a symbol: amber for the retry notice, blue for information.
struct CalloutBox: View {
    let systemImage: String
    let text: String
    var tone: MagHopTone = .progress
    /// A bold first line, as on the import warnings; nil for a single paragraph.
    var title: String?

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The symbol and the text on the tinted background, in the Mac Settings grid's 13 pt and
    /// 14 pt corners inside a pane (`.net-notice` in design/macos/network.css).
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let title {
                    Text(title)
                        .font(settingsPane ? .system(size: 13, weight: .semibold) : .subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .font(settingsPane ? .system(size: 13) : .subheadline)
        .foregroundStyle(tone == .warning ? AnyShapeStyle(MagHopTone.warningText) : AnyShapeStyle(MagHopThemedStyle.accent))
        .padding(.horizontal, settingsPane ? 15 : 16)
        .padding(.vertical, settingsPane ? 13 : 14)
        .background(
            tone == .warning ? AnyShapeStyle(MagHopTone.warningFill) : AnyShapeStyle(MagHopThemedStyle.infoFill),
            in: RoundedRectangle(cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : 16, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

/// The rounded square holding a large symbol above a title.
struct HeroIcon: View {
    let systemImage: String

    /// The tinted square with the symbol.
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 30, weight: .regular))
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(width: 72, height: 72)
            .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A centered empty state: symbol, title, and message.
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    /// The symbol, the title, and the message, centered.
    var body: some View {
        VStack(spacing: 12) {
            HeroIcon(systemImage: systemImage)
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
    }
}

/// The quiet text button placed under a primary action, for example "Open chats".
struct MagHopSecondaryButton: View {
    let title: LocalizedStringKey
    /// The text color: nil for the theme's accent, or red for a destructive choice.
    var tint: Color? = nil
    let action: () -> Void

    /// The full-width accent text button.
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(MagHopThemedStyle.accent))
    }
}

/// A full LXMF address in a card: all 32 digits in monospaced, wrapping text, and one labelled
/// Copy action that copies the unbroken lowercase address and announces success after writing.
struct AddressCard: View {
    let address: Data

    @ViewState private var copied = false

    /// The address, the copy status, and the copy symbol, as one button.
    var body: some View {
        let full = PeerPresentation.fullAddress(address)
        Button {
            copy(full)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    // Invisible break opportunities every four digits, so a long line wraps
                    // between groups instead of hyphenating; copying uses `full`, unbroken.
                    Text(Self.wrappable(full))
                        .font(.body.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.layoutDirection, .leftToRight)
                    Text(copied ? "Copied to clipboard" : "Copy address")
                        .font(.subheadline)
                        .foregroundStyle(copied ? MagHopStyle.connected : .secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 18))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(width: 28)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Copy full LXMF address, \(full)")
        .accessibilityValue(copied ? "Copied" : "")
        .accessibilityAddTraits(.isButton)
    }

    /// The address with a zero-width space after every fourth digit.
    static func wrappable(_ address: String) -> String {
        var result = ""
        for (index, character) in address.enumerated() {
            if index > 0, index % 4 == 0 {
                result.append("\u{200B}")
            }
            result.append(character)
        }
        return result
    }

    /// Writes the address to the clipboard, then shows and announces the confirmation.
    private func copy(_ full: String) {
        guard Clipboard.copy(full) else {
            AccessibilityNotification.Announcement("The address could not be copied.").post()
            return
        }
        copied = true
        AccessibilityNotification.Announcement("Address copied to clipboard.").post()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            copied = false
        }
    }
}

/// A capsule filter chip, such as All and Unread in Chats. Pop fills the selected chip with
/// cobalt and the others with the quiet fill; Glass outlines the selected chip in blue in Light
/// and fills it with a deep blue under white text in Dark; on iPhone Duo it has the fill of the
/// selected chat in both. The selected state is exposed to VoiceOver as a trait.
struct MagHopFilterChip: View {
    let title: String
    /// A count after the title; hidden when nil or zero.
    var count: Int?
    let isSelected: Bool
    /// Whether the chip hugs its title, in the iPad's column beside the conversation.
    var isNarrow = false
    let select: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isDuo) private var isDuo

    /// The chip with its title and optional count, in a 44 pt tall target.
    var body: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        let fill = Self.selectedFill(theme: theme, scheme: scheme, isPhone: MagHopDevice.isPhone, isDuo: isDuo)
        Button(action: select) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
            }
            .magHopSupportingText(otherwise: foreground(pop: pop, palette: palette, isFilled: fill != nil), isTinted: pop || isSelected)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, isNarrow ? 12 : pop ? 17 : 14)
            .frame(minWidth: pop && !isNarrow ? 74 : nil, minHeight: 36)
            .background(background(pop: pop, palette: palette, selectedFill: fill), in: Capsule())
            .overlay {
                Capsule().strokeBorder(stroke(pop: pop, isFilled: fill != nil), lineWidth: 1)
            }
            .frame(minHeight: MagHopStyle.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The opaque fill of the selected chip under white text; nil where Glass Light tints and
    /// outlines the chip instead. Glass Dark is deeper on iPhone than the selection of the iPad.
    /// Glass on iPhone Duo fills it like the selected chat (design/duo/list.css, `--chosen`).
    static func selectedFill(theme: MagHopTheme, scheme: ColorScheme, isPhone: Bool, isDuo: Bool = false) -> Color? {
        let palette = theme.palette(for: scheme)
        if theme == .pop { return palette.filterSelected }
        if isDuo { return PadSelection.fill(theme: theme, scheme: scheme) }
        guard scheme == .dark else { return nil }
        return isPhone ? palette.filterSelected : PadSelection.fill(theme: theme, scheme: scheme)
    }

    /// The text color.
    private func foreground(pop: Bool, palette: MagHopPalette, isFilled: Bool) -> AnyShapeStyle {
        if isSelected {
            if isDuo, !pop { return AnyShapeStyle(.white) }
            return AnyShapeStyle(isFilled ? palette.filterSelectedText : MagHopStyle.accent)
        }
        return pop ? AnyShapeStyle(palette.ink) : AnyShapeStyle(.secondary)
    }

    /// The capsule fill.
    private func background(pop: Bool, palette: MagHopPalette, selectedFill: Color?) -> Color {
        if isSelected {
            return selectedFill ?? MagHopStyle.accent.opacity(0.12)
        }
        return pop ? palette.fill : Color.clear
    }

    /// The capsule outline; Pop and a filled chip have none.
    private func stroke(pop: Bool, isFilled: Bool) -> Color {
        if isSelected {
            return isFilled ? .clear : MagHopStyle.accent.opacity(0.45)
        }
        return pop ? .clear : Color.secondary.opacity(0.3)
    }
}

/// The unread count of a conversation: lime with dark ink in Pop, blue with white in Glass.
/// Counts above 99 show "99+". Decorative for VoiceOver: the row's label says the count.
struct MagHopUnreadBadge: View {
    let count: Int

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isDuo) private var isDuo

    /// The capsule with the count.
    var body: some View {
        let palette = theme.palette(for: scheme)
        let pop = theme == .pop
        Text(count > 99 ? "99+" : "\(count)")
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(pop ? palette.unreadBadgeText : .white)
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 22)
            .background(pop ? palette.unreadBadge : isDuo ? palette.action : MagHopStyle.accent, in: Capsule())
            .accessibilityHidden(true)
    }
}

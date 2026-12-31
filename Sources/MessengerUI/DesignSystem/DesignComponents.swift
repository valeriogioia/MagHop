// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Semantic backgrounds of the design system, adaptive in Light and Dark and themed: Pop
/// draws them from its palette, Glass keeps the original system colors (see docs/theming.md).
enum MagHopSurface {
    /// The screen background behind grouped content.
    static let background = MagHopThemedStyle.canvas
    /// The background of a group of rows.
    static let group = MagHopThemedStyle.group
    /// The background of a text field.
    static let field = MagHopThemedStyle.field

    #if canImport(UIKit)
    /// The original screen background, kept by Glass.
    static let systemBackground = Color(uiColor: .systemGroupedBackground)
    /// The original background of a group of rows and of a text field, kept by Glass.
    static let systemGroup = Color(uiColor: .secondarySystemGroupedBackground)

    /// A color with one value in Light and another in Dark.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            uiColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    /// A UIKit color from a 24-bit RGB value.
    private static func uiColor(_ rgb: UInt32) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    #else
    /// A color with one value in Light and another in Dark.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            nsColor(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }

    /// An AppKit color from a 24-bit RGB value.
    private static func nsColor(_ rgb: UInt32) -> NSColor {
        NSColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    /// The original screen background, kept by Glass.
    static let systemBackground = Color(nsColor: .windowBackgroundColor)
    /// The original background of a group of rows and of a text field, kept by Glass.
    static let systemGroup = Color(nsColor: .controlBackgroundColor)
    #endif

    /// The background of an incoming message bubble (messaging mockups).
    static let incomingBubble = adaptive(light: 0xEBEFF6, dark: 0x253246)
}

/// A circle with a peer's initials, in the tone of its address (`MagHopTheme.avatarTone`), with the
/// peer's profile photo over it once one was accepted (`mvp-profile-contacts-*`). The initials
/// show during a first download and for every peer without a usable photo, for whatever
/// reason; nothing tells the reasons apart, VoiceOver included.
struct PeerAvatar: View {
    let peer: StoredPeer
    var size: CGFloat = 52
    /// Whether Pop's initials are heavier, as in the Chats rows and the chat header (780 in the
    /// reference).
    var hasHeavyInitials = false

    /// The model whose accepted photos are shown.
    @Environment(\.profilePhotoModel) private var photoModel
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The tinted circle with the initials, and the photo over it.
    var body: some View {
        let photo = photoModel?.profilePhoto(for: peer.destination)
        initials
            .overlay {
                AvatarPhotoOverlay(
                    data: photo?.data,
                    key: ProfilePhotoThumbnails.key(owner: peer.destination.hex, revision: photo?.revision ?? 0),
                    size: size
                )
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The tinted circle with the initials.
    private var initials: some View {
        let tone = theme.avatarTone(for: peer.destination, dark: scheme == .dark)
        let weight: Font.Weight = hasHeavyInitials && theme == .pop ? .heavy : .semibold
        return Text(Formatting.initials(peer))
            .font(.system(size: size * 0.36, weight: weight))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, size * 0.08)
            .foregroundStyle(tone.text)
            .frame(width: size, height: size)
            .background(tone.fill, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A step screen of the design system: large title, helper text, scrolling content, and one
/// primary action (with an optional quiet one below it) anchored above the bottom safe area.
/// At accessibility text sizes the content scrolls between the safe area and the actions.
struct StepScreen<Content: View>: View {
    let title: String
    let message: String?
    /// The primary action's title; nil leaves only the quiet actions, as on Import identity.
    let actionTitle: LocalizedStringKey?
    let actionEnabled: Bool
    let action: () -> Void
    /// What sits above the title: nothing, the app's mark, or a hero symbol.
    var leading: StepLeading
    /// The quiet action under the primary one, if any.
    var secondary: (title: LocalizedStringKey, action: () -> Void)?
    /// A second quiet action under `secondary`, if any.
    var tertiary: (title: LocalizedStringKey, action: () -> Void)?
    /// The tint of `secondary`: nil for the theme's accent, or the destructive red of
    /// "Replace identity…".
    var secondaryTint: Color?
    /// Rows under the primary action instead of quiet buttons, as on Choose your name.
    var footer: AnyView?
    /// A status line right above the title, such as "Identity imported".
    var badge: AnyView?
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Creates a step screen.
    init(
        title: String,
        message: String?,
        actionTitle: LocalizedStringKey?,
        actionEnabled: Bool,
        leading: StepLeading = .none,
        secondary: (title: LocalizedStringKey, action: () -> Void)? = nil,
        tertiary: (title: LocalizedStringKey, action: () -> Void)? = nil,
        secondaryTint: Color? = nil,
        footer: AnyView? = nil,
        badge: AnyView? = nil,
        action: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.actionEnabled = actionEnabled
        self.leading = leading
        self.secondary = secondary
        self.tertiary = tertiary
        self.secondaryTint = secondaryTint
        self.footer = footer
        self.badge = badge
        self.action = action
        self.content = content
    }

    /// The scrolling content with the actions below.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                switch leading {
                case .none:
                    EmptyView()
                case .mark:
                    // The public-name step's mark (`LaunchLayout`).
                    MagHopMark()
                        .frame(width: LaunchLayout.markSize, height: LaunchLayout.markSize)
                        .padding(.top, LaunchLayout.markTop - 12)
                        .padding(.leading, LaunchLayout.markLeading - MagHopStyle.screenInset)
                case .symbol(let name):
                    HeroIcon(systemImage: name)
                case .result(let name, let tint):
                    ResultTile(systemImage: name, tint: tint)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if let badge {
                        badge
                    }
                    Text(title)
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let message {
                        Text(message)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content()
                if let footer, typeSize.isAccessibilitySize {
                    // Large rows would leave the page no room above the primary action.
                    footer
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(MagHopSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                if let actionTitle {
                    MagHopPrimaryButton(title: actionTitle, action: action)
                        .disabled(!actionEnabled)
                }
                if let footer, !typeSize.isAccessibilitySize {
                    footer
                        .padding(.top, 14)
                }
                if let secondary {
                    #if os(macOS)
                    MagHopSecondaryButton(title: secondary.title, tint: secondaryTint ?? MagHopStyle.accent, action: secondary.action)
                    #else
                    MagHopSecondaryButton(title: secondary.title, tint: secondaryTint, action: secondary.action)
                    #endif
                }
                if let tertiary {
                    MagHopSecondaryButton(title: tertiary.title, action: tertiary.action)
                }
            }
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.vertical, 8)
            .bottomActionsBackground()
        }
    }
}

extension View {
    /// The page color behind actions that stay at the bottom of a scrolling page.
    func bottomActionsBackground() -> some View {
        modifier(BottomActionsBackground())
    }
}

/// Lets the page show through a little, but not with Reduce Transparency, and not at accessibility
/// sizes, where the actions cover much of the page and large text behind them is hard to tell apart.
struct BottomActionsBackground: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The opacity of the page color for the two settings.
    static func opacity(reducesTransparency: Bool, typeSize: DynamicTypeSize) -> Double {
        reducesTransparency || typeSize.isAccessibilitySize ? 1 : 0.94
    }

    /// The content over the page color.
    func body(content: Content) -> some View {
        content.background(
            MagHopSurface.background.opacity(Self.opacity(reducesTransparency: reduceTransparency, typeSize: typeSize))
        )
    }
}

/// What a step screen shows above its title.
enum StepLeading {
    /// Nothing.
    case none
    /// The app's mark, where the launch screen shows it.
    case mark
    /// A hero symbol in a tinted square.
    case symbol(String)
    /// A result symbol in its tint on a plain tile, as on "Backup saved".
    case result(String, Color)
}

/// The kinds of text a field holds, which select the keyboard.
enum FieldKind {
    case text
    case host
    case port
}

/// A text field with its label above and its validation message below, keeping the entry.
struct LabeledInputField: View {
    let label: String
    @Binding var text: String
    var prompt: String = ""
    var kind: FieldKind = .text
    var error: String?
    /// What VoiceOver reads after the field, such as a note that belongs to it.
    var hint: String?
    /// Whether the Mac pane's field writes `error` under itself; false where the form writes it
    /// below a narrow field, which only turns red.
    var showsPaneError = true

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The field, compact in a Mac Settings pane.
    var body: some View {
        #if os(macOS)
        if settingsPane {
            paneBody
        } else {
            standardBody
        }
        #else
        standardBody
        #endif
    }

    #if os(macOS)
    /// The Mac Settings pane's field (`.net-field` in design/macos/network.css): the 13 pt
    /// semibold label, the one-line field, and the message.
    private var paneBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(prompt))
                .autocorrectionDisabled(kind != .text)
                .macSettingsPaneTextField(isInvalid: error != nil)
                .accessibilityLabel(label)
            if let error, showsPaneError {
                SettingsPaneError(text: error)
                    .accessibilityLabel("\(label): \(error)")
            }
        }
    }
    #endif

    /// The label, the rounded field with a clear button, and the message.
    private var standardBody: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(label, text: $text, prompt: Text(prompt))
                    .labelsHidden()
                    .font(.title3)
                    .autocorrectionDisabled(kind != .text)
                    .fieldKind(kind)
                    .accessibilityLabel(label)
                    .accessibilityHint(hint ?? "")
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear \(label)")
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 4)
            .frame(minHeight: MagHopStyle.fieldHeight)
            .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(error == nil ? Color.secondary.opacity(0.18) : MagHopStyle.error, lineWidth: 1)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(MagHopStyle.error)
                    .accessibilityLabel("\(label): \(error)")
            }
        }
    }
}

/// The label of the Mac Settings window's small secondary action, such as Add Photo… beside the
/// profile portrait (design/macos/prefs.css `.pref-hero .pref-btn`): 12 pt semibold accent
/// text in a 26 pt capsule on the group surface with a hairline edge.
struct MagHopCompactActionLabel: View {
    let title: LocalizedStringKey
    /// Whether the capsule is as tall as a touch target and follows the text size, as on iPad.
    var isTouchTarget = false

    /// The capsule and its title.
    var body: some View {
        Text(title)
            .font(isTouchTarget ? .subheadline.weight(.semibold) : .system(size: 12, weight: .semibold))
            .foregroundStyle(MagHopThemedStyle.accent)
            .padding(.horizontal, isTouchTarget ? 13 : 11)
            .padding(.vertical, 4)
            .frame(minHeight: isTouchTarget ? MagHopStyle.minimumTarget : 26)
            .background(MagHopSurface.group, in: Capsule())
            .overlay { Capsule().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
            .contentShape(Capsule())
    }
}

/// The look of a `RowGroup` or a card shaped like one.
enum RowGroupStyle {
    /// The group fill with a hairline outline and 19 pt corners, as in the design system's
    /// grouped sections.
    case standard
    /// The iPad contact pane's muted grey fill (the ink at 6 %) with no outline and 13 pt
    /// corners (`.ins-data`, `.mh-address` and `.ins-actions` on the iPad boards).
    case muted

    /// The corner radius of the group.
    var cornerRadius: CGFloat {
        switch self {
        case .standard: MagHopStyle.groupRadius
        case .muted: 13
        }
    }
}

extension View {
    /// The background and outline of a group of rows in the given style, with the style's
    /// corners unless `cornerRadius` overrides them (the Mac Settings grid's 14 pt).
    func rowGroupBackground(_ style: RowGroupStyle, cornerRadius: CGFloat? = nil) -> some View {
        modifier(RowGroupBackground(style: style, cornerRadius: cornerRadius))
    }
}

/// Draws a group's fill and, in the standard style, its hairline outline.
private struct RowGroupBackground: ViewModifier {
    let style: RowGroupStyle
    /// Corners that replace the style's own, or nil.
    var cornerRadius: CGFloat?

    /// The content on the group's fill.
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius ?? style.cornerRadius, style: .continuous)
        switch style {
        case .standard:
            content
                .background(MagHopSurface.group, in: shape)
                .overlay {
                    shape.strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                }
        case .muted:
            content
                .background(MagHopThemedStyle.mutedFill, in: shape)
        }
    }
}

/// A rounded group of rows, as in the design system's grouped sections.
struct RowGroup<Content: View>: View {
    /// Whether rows are built only as they scroll into view, for long lists.
    var isLazy = false
    /// The outlined group of full screens, or the iPad contact pane's muted group.
    var style: RowGroupStyle = .standard
    @ViewBuilder let content: () -> Content
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The rows on the group background, with the Mac Settings grid's 14 pt corners in a pane.
    var body: some View {
        let radius = settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius
        rows
            .rowGroupBackground(style, cornerRadius: style == .standard ? radius : nil)
    }

    /// The rows, stacked eagerly or lazily.
    @ViewBuilder
    private var rows: some View {
        if isLazy {
            LazyVStack(alignment: .leading, spacing: 0) {
                content()
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
        }
    }
}

/// The connection state as a colored dot with its label, like `MagHopConnectionStatus`
/// but covering every engine state (connecting, reconnecting, disconnected).
struct ConnectionStatusLabel: View {
    let status: ConnectionStatus
    var font: Font = .headline

    /// The dot and the label, read together by VoiceOver.
    var body: some View {
        HStack(spacing: MagHopStyle.actionGap) {
            Circle()
                .fill(status == .connecting ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(color))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(Formatting.connectionLabel(status))
                .font(font)
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }

    /// The color of the state; the label always carries the meaning.
    private var color: Color {
        switch status {
        case .connected: MagHopStyle.connected
        case .connecting: MagHopStyle.accent
        case .waitingToReconnect: MagHopStyle.error
        case .disconnected: .secondary
        }
    }
}

/// Our own address in SF Mono with a copy button; confirms the copy for 2.6 seconds.
struct OwnAddressRow: View {
    let address: Data

    @ViewState private var copied = false

    /// The label, the address, and the copy button.
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Your address")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(address.hex)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if copied {
                    Text("Copied to clipboard")
                        .font(.footnote)
                        .foregroundStyle(MagHopStyle.connected)
                }
            }
            Spacer(minLength: 0)
            Button {
                copy()
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 19))
                    .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
            }
            .buttonStyle(.borderless)
            .tint(MagHopThemedStyle.accent)
            .accessibilityLabel("Copy address")
        }
    }

    /// Copies the address and shows the confirmation for 2.6 seconds.
    private func copy() {
        Clipboard.copy(address.hex)
        copied = true
        AccessibilityNotification.Announcement("Copied to clipboard").post()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            copied = false
        }
    }
}

extension View {
    /// The inset grouped list of the design system's settings and peer lists (iOS only), on
    /// the theme's canvas in Pop and with its row surfaces.
    @ViewBuilder
    func insetGroupedList() -> some View {
        #if os(iOS)
        self.listStyle(.insetGrouped).modifier(MagHopListCanvas())
        #else
        self
        #endif
    }
}

/// Pop replaces the system grouped background of a list with its canvas; Glass keeps it.
private struct MagHopListCanvas: ViewModifier {
    @Environment(\.magHopTheme) private var theme

    /// The list on the theme's canvas. One view tree for both themes, so that a switch keeps
    /// the scroll position.
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(theme == .pop ? .hidden : .automatic)
            .background(MagHopSurface.background.ignoresSafeArea())
    }
}

private extension View {
    /// Configures the keyboard and capitalization for a kind of field on iOS.
    @ViewBuilder
    func fieldKind(_ kind: FieldKind) -> some View {
        #if os(iOS)
        switch kind {
        case .text:
            self
        case .host:
            self
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .textContentType(.URL)
        case .port:
            self
                .keyboardType(.numberPad)
        }
        #else
        self
        #endif
    }
}

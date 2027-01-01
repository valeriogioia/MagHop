// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// "My contact card" (`mvp-identity-card` and `mvp-identity-states` boards), opened by Show my
/// code from Settings → Identity, Add contact and the empty Chats: the public name with the
/// initials avatar, the QR code of the `lxmf.delivery` address, the full address (a tap copies
/// it), the MagHop seal, the reachability notes, and Share.
///
/// Everything is generated on the device, so the card works offline. Screen brightness is left
/// at the user's setting.
struct MyContactCardView: View {
    @Bindable var model: MessengerModel
    /// A state to show at once, for screenshots (`--screen my-card-…`).
    var screenshot: IdentityScreenshot?

    /// Whether the "Address copied" confirmation is on screen.
    @ViewState private var copied = false
    /// The pending removal of the confirmation.
    @ViewState private var copyReset: Task<Void, Never>?
    /// Whether the share sheet is open, so it is not opened twice.
    @ViewState private var isSharing = false
    /// The VoiceOver focus, returned to Share when the share sheet closes.
    @AccessibilityFocusState private var focus: Focus?
    /// The active theme: Pop draws the cobalt card (`mvp-identity-card`).
    @Environment(\.magHopTheme) private var theme
    @Environment(\.magHopSettingsPane) private var settingsPane
    /// The text size of the address: 15 pt at the default size.
    @ScaledMetric(relativeTo: .subheadline) private var addressSize: CGFloat = 15

    /// Whether the card is drawn in Pop's cobalt style.
    private var pop: Bool {
        theme == .pop
    }

    /// The elements VoiceOver focus is moved to.
    private enum Focus: Hashable {
        case share
    }

    /// The card on screen: the model's, or the screenshot's fixture.
    private var card: ContactCardPresentation {
        screenshot?.card(from: model.contactCard) ?? model.contactCard
    }

    /// The note under the card, if any.
    private var notice: ContactCardNotice? {
        let evidence = screenshot?.firstAnnounce(from: model.firstAnnounce) ?? model.firstAnnounce
        return ContactCardNotice(isOnline: model.connection == .connected, firstAnnounce: evidence)
    }

    /// The card, the notes, and Share above the bottom safe area.
    var body: some View {
        Group {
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
        .task {
            switch screenshot {
            case .copied?: copy(keepsConfirmation: true)
            case .share?: share()
            default: break
            }
        }
        .onDisappear {
            copyReset?.cancel()
        }
    }

    /// The card on iPhone and iPad, and outside the Mac Settings window.
    private var standardBody: some View {
        ContactScreen(title: "My contact card") {
            cardView
            notes
        } footer: {
            shareButton
        }
    }

    #if os(macOS)
    /// The Mac Settings pane (`card` board): one centered column with the avatar, the public
    /// name, the QR code on white, the copyable address, the notes and Share….
    private var paneBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("My contact card")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 10) {
                    OwnProfileAvatar(model: model, size: 44, onCard: true)
                        .accessibilityHidden(true)
                    Text(card.title)
                        .font(.system(size: 18, weight: .bold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityActions { cardActions }
                    ContactCardQRCode(payload: card.qrPayload, side: 160)
                        .padding(12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                        }
                    MacAddressCopyButton(address: card.address)
                        .padding(.top, 2)
                    VStack(spacing: 6) {
                        Text(model.ownProfilePhoto == nil ? ContactCardPresentation.privacyText : ContactCardPresentation.privacyTextWithPhoto)
                        if let notice {
                            Text(notice.text)
                        }
                    }
                    .font(.system(size: MagHopStyle.settingsNoteSize))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    Button {
                        share()
                    } label: {
                        Label("Share…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.macPanel(.main))
                    .disabled(isSharing)
                    .accessibilityFocused($focus, equals: .share)
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }
    #endif

    // MARK: - Card

    /// The rounded card: profile, QR code, address, and seal. Pop draws it in cobalt in Light,
    /// and in graphite with a cobalt name strip in Dark; Glass keeps the system group surface.
    /// The shared PNG is drawn separately and stays white (`ContactCardShare`).
    private var cardView: some View {
        VStack(alignment: .leading, spacing: 0) {
            profile
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, pop ? 16 : 0)
                .background(MagHopCardStyle.strip)
            ContactCardQRCode(payload: card.qrPayload)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, pop ? 12 : 16)
                .padding(.horizontal, 20)
            if pop {
                // Pop's rule above the address; Glass has none.
                Rectangle()
                    .fill(MagHopCardStyle.edge)
                    .frame(height: 1)
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .accessibilityHidden(true)
            }
            addressButton
            Divider()
                .overlay(MagHopCardStyle.edge)
            seal
        }
        .background(MagHopCardStyle.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(MagHopCardStyle.cardStroke, lineWidth: 1)
        }
    }

    /// The avatar and the public name, or "No public name"; VoiceOver reads the name and offers
    /// Copy address and Share.
    private var profile: some View {
        HStack(alignment: .center, spacing: 14) {
            if screenshot == nil {
                // The personal card may show the owner's photo, whatever its audience; the
                // shared PNG and text are drawn from initials only (`ContactCardSharing`).
                OwnProfileAvatar(model: model, onCard: true)
            } else {
                OwnCardAvatar(initials: card.initials, onCard: true)
            }
            Text(card.title)
                .font(pop ? .title2.weight(theme.titleWeight) : .title3.weight(.semibold))
                .foregroundStyle(MagHopCardStyle.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityActions { cardActions }
            Spacer(minLength: 0)
        }
    }

    /// The label and the copy symbol above the address, which has the whole row; one tap anywhere
    /// copies all 32 digits.
    private var addressButton: some View {
        Button {
            copy()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                // Both states take their space, so the address stays in place when one replaces
                // the other.
                ZStack {
                    addressHeading("LXMF address", systemImage: "doc.on.doc", label: .label, symbol: .glyph)
                        .opacity(copied ? 0 : 1)
                    addressHeading("Address copied", systemImage: "checkmark", label: .copied, symbol: .copied)
                        .opacity(copied ? 1 : 0)
                }
                ContactCardAddress(card: card, size: addressSize, weight: pop ? .semibold : .medium)
                    .foregroundStyle(MagHopCardStyle.text)
            }
            .padding(.horizontal, 20)
            .padding(.top, pop ? 10 : 16)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("LXMF address, \(Text(card.spokenAddress).speechSpellsOutCharacters())"))
        .accessibilityValue(copied ? "Copied" : "")
        .accessibilityHint("Copies the address")
        .accessibilityActions { cardActions }
    }

    /// The line above the address: what it is, or the confirmation, with its symbol at the end.
    private func addressHeading(
        _ title: LocalizedStringKey, systemImage: String, label: MagHopCardStyle, symbol: MagHopCardStyle
    ) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(label)
            Spacer(minLength: 8)
            Image(systemName: systemImage)
                .foregroundStyle(symbol)
        }
        .font(.footnote.weight(.semibold))
    }

    /// The app's mark and name (MagHop) at the bottom of the card; decorative.
    private var seal: some View {
        HStack(spacing: 10) {
            MagHopMark()
                .frame(width: 24, height: 24)
                .background {
                    // Pop's white glow behind the mark, which keeps it legible on cobalt.
                    Ellipse()
                        .fill(RadialGradient(
                            stops: [
                                .init(color: .white, location: 0.28),
                                .init(color: .white.opacity(0.8), location: 0.44),
                                .init(color: .white.opacity(0), location: 0.72),
                            ],
                            center: .center, startRadius: 0, endRadius: 21
                        ))
                        .frame(width: 42, height: 38)
                        .opacity(pop ? 1 : 0)
                }
            Text("MagHop")
                .font(pop ? .title3.weight(theme.titleWeight) : .subheadline.weight(.semibold))
                .foregroundStyle(MagHopCardStyle.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .accessibilityHidden(true)
    }

    /// The named VoiceOver actions of the card.
    @ViewBuilder
    private var cardActions: some View {
        Button("Copy address") {
            copy()
        }
        Button("Share") {
            share()
        }
    }

    // MARK: - Notes and Share

    /// "Anyone with this address can message you." (with "Shared cards use your initials." when
    /// the owner has a photo) and the reachability note.
    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.ownProfilePhoto == nil ? ContactCardPresentation.privacyText : ContactCardPresentation.privacyTextWithPhoto)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let notice {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: notice.isAboutConnection ? "wifi" : "info.circle")
                        .accessibilityHidden(true)
                    Text(notice.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline)
                .foregroundStyle(.primary.opacity(0.8))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 4)
    }

    /// The primary Share button, with the share symbol.
    private var shareButton: some View {
        CardShareButton {
            share()
        }
        .disabled(isSharing)
        .accessibilityFocused($focus, equals: .share)
    }

    // MARK: - Actions

    /// Copies the unbroken address, then shows "Address copied" for two seconds and announces it
    /// once. Nothing is shown when the pasteboard was not written. `keepsConfirmation` leaves the
    /// confirmation on screen, for the screenshot of the copied state.
    private func copy(keepsConfirmation: Bool = false) {
        guard Clipboard.copy(card.address) else {
            AccessibilityNotification.Announcement("The address could not be copied.").post()
            return
        }
        copied = true
        AccessibilityNotification.Announcement("Address copied.").post()
        copyReset?.cancel()
        guard !keepsConfirmation else { return }
        copyReset = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    /// Opens the share sheet with the card's PNG and text; focus returns to Share afterwards.
    private func share() {
        guard !isSharing else { return }
        #if canImport(UIKit)
        isSharing = true
        ContactCardSharing.present(card) {
            isSharing = false
            focus = .share
        }
        #elseif os(macOS)
        // The Mac share menu with the initials-only PNG and the text; only Copy writes the
        // clipboard (audit 07). The PNG's folder goes at the next share or with the process.
        var items: [Any] = []
        if let file = ContactCardExport.pngFile(for: card) { items.append(file) }
        items.append(card.shareText)
        MacFileSaver.share(items: items)
        focus = .share
        #endif
    }
}

/// The initials avatar of the owner, in the blue tone of the boards; decorative. In Pop it takes
/// the soft accent, and lime with ink on the personal card (`onCard`).
struct OwnCardAvatar: View {
    let initials: String
    var size: CGFloat = 44
    /// Whether the avatar sits on the personal card's name strip.
    var onCard = false

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The tinted circle with the initials.
    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.36, weight: theme == .pop ? .heavy : .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, size * 0.08)
            .foregroundStyle(colors.text)
            .frame(width: size, height: size)
            .background(colors.fill, in: Circle())
            .accessibilityHidden(true)
    }

    /// The initials color and the circle fill of the theme.
    private var colors: (text: Color, fill: Color) {
        guard theme == .pop else {
            return (MagHopSurface.adaptive(light: 0x0B5BD3, dark: 0xA9C5FF), MagHopSurface.adaptive(light: 0xE3ECFC, dark: 0x22345A))
        }
        let palette = theme.palette(for: scheme)
        return onCard ? (palette.inkOnLime, palette.lime) : (palette.accent, palette.softAccent)
    }
}

/// The primary capsule button of the card, "Share" with the share symbol, in the style of
/// `MagHopPrimaryButton`: a solid capsule in Pop, Liquid Glass in Glass.
struct CardShareButton: View {
    let action: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    /// The capsule button.
    private var button: some View {
        Button(action: action) {
            Label("Share", systemImage: "square.and.arrow.up")
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
        }
        .buttonBorderShape(.capsule)
        .tint(MagHopThemedStyle.accentFill)
    }

    /// Pop: a solid capsule. Glass: Liquid Glass.
    var body: some View {
        let colors = theme.palette(for: scheme)
        if theme == .pop {
            button.buttonStyle(.plain)
                .foregroundStyle(enabled ? colors.actionText : colors.ink.opacity(0.65))
                .background(enabled ? colors.action : colors.surface, in: Capsule())
                .contentShape(Capsule())
        } else {
            button.buttonStyle(.glassProminent)
        }
    }
}

/// The colors of the personal card (`mvp-identity-card`, `.id-pass` in the HTML reference) and
/// of the profile photo badge. Pop: a cobalt card with white text in Light; in Dark a graphite
/// card with a gray outline and a cobalt name strip; a lime confirmation. Glass returns the
/// original colors, so its card is unchanged.
struct MagHopCardStyle: ShapeStyle {
    /// The roles.
    enum Role: Sendable {
        /// The card's fill.
        case card
        /// The card's outline.
        case cardStroke
        /// The fill behind the avatar and the name.
        case strip
        /// The name, the address and the seal.
        case text
        /// "LXMF address".
        case label
        /// The copy symbol.
        case glyph
        /// "Address copied" and its checkmark.
        case copied
        /// The rules between the sections of the card.
        case edge
        /// The badge on the profile photo (Add Photo, Edit Photo).
        case badge
    }

    /// The role resolved.
    let role: Role

    /// The cobalt of Pop.
    private static let cobalt = MagHopPalette.color(0x0A32E5)

    /// The color of the role in the environment's theme and color scheme.
    func resolve(in environment: EnvironmentValues) -> Color {
        let theme = environment.magHopTheme
        let dark = environment.colorScheme == .dark
        guard theme == .pop else {
            switch role {
            case .card: return MagHopSurface.systemGroup
            case .cardStroke: return Color.secondary.opacity(0.2)
            case .strip, .edge: return .clear
            case .text: return .primary
            case .label: return .secondary
            case .glyph, .badge: return MagHopStyle.accent
            case .copied: return MagHopStyle.connected
            }
        }
        let palette = theme.palette(for: environment.colorScheme)
        switch role {
        case .card: return dark ? MagHopPalette.color(0x17181D) : Self.cobalt
        case .cardStroke: return dark ? MagHopPalette.color(0x9597A4) : Self.cobalt
        case .strip, .badge: return Self.cobalt
        case .text, .label, .glyph: return .white
        case .copied: return palette.lime
        case .edge: return Color.white.opacity(0.53)
        }
    }

    /// The card's fill.
    static let card = MagHopCardStyle(role: .card)
    /// The card's outline.
    static let cardStroke = MagHopCardStyle(role: .cardStroke)
    /// The fill behind the avatar and the name.
    static let strip = MagHopCardStyle(role: .strip)
    /// The name, the address and the seal.
    static let text = MagHopCardStyle(role: .text)
    /// "LXMF address".
    static let label = MagHopCardStyle(role: .label)
    /// The copy symbol.
    static let glyph = MagHopCardStyle(role: .glyph)
    /// "Address copied" and its checkmark.
    static let copied = MagHopCardStyle(role: .copied)
    /// The rules between the sections of the card.
    static let edge = MagHopCardStyle(role: .edge)
    /// The badge on the profile photo.
    static let badge = MagHopCardStyle(role: .badge)
}

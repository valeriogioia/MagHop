// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// What to do with an active peer (`mvp-active-peers`, `mvp-peer-actions`, `peer-*`): the
/// person with the full address and the actions, Review contact, and on iPad and Mac the Unblock
/// confirmation. It fills whatever holds it: a sheet, a popover, or a pane.
struct ActivePeerChoiceView: View {
    @Bindable var peers: ActivePeerActionsModel
    /// Opens what Message or Contact details returned.
    let follow: (ActivePeerAction, Data) -> Void
    /// Told the height the content wants, for the size of the sheet or the popover.
    var reportHeight: (CGFloat) -> Void = { _ in }

    @Environment(\.magHopTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var nameFocused: Bool
    @AccessibilityFocusState private var headingFocused: Bool

    /// Whether the iPhone layout is used.
    private var isPhone: Bool { MagHopDevice.isPhone }

    /// Whether the Mac's fixed sizes are used; iPad scales with the text size.
    private var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// The height of the bar with Back and Close on iPhone.
    private static let barHeight: CGFloat = 54

    /// The content, refreshed every ten seconds for the last-heard time.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            ScrollView {
                panel(now: context.date)
                    .padding(.horizontal, isPhone ? 21 : 17)
                    .padding(.top, isPhone ? 0 : 20)
                    .padding(.bottom, isPhone ? 12 : 17)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        reportHeight($0 + (isPhone ? Self.barHeight : 0))
                    }
            }
            .scrollBounceBehavior(.basedOnSize)
            #if DEBUG
            .defaultScrollAnchor(ActivePeerScreenshot.choiceAnchor)
            #endif
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if isPhone { phoneBar }
        }
        .overlay(alignment: .topTrailing) {
            if !isPhone { closeButton.padding(isMac ? 10 : 5) }
        }
        .background { escape }
        .background(MagHopSurface.group.ignoresSafeArea())
        .onAppear { focusStep() }
        .onChange(of: peers.step) { focusStep() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { peers.stepBack() }
    }

    // MARK: - Panel

    /// The person, the address, and what the step asks.
    private func panel(now: Date) -> some View {
        VStack(spacing: 0) {
            hero(now: now)
            address
            switch shownStep {
            case .choice: choice
            case .review: review
            case .confirmUnblock: confirmation
            }
        }
        .frame(maxWidth: isPhone || dynamicTypeSize.isAccessibilitySize ? .infinity : 340)
    }

    /// The step drawn: on iPhone an alert confirms Unblock over the choice.
    private var shownStep: ActivePeerActionsModel.Step {
        isPhone && peers.step == .confirmUnblock ? .choice : peers.step
    }

    /// The photo or initials, the title of the step, the personal status in full, the state, and the
    /// last-heard time after the source of the status.
    private func hero(now: Date) -> some View {
        let heard = ActivePeerText.lastHeard(peers.lastHeard, now: now)
        let status = shownStep == .choice ? peers.personalStatus(at: now) : nil
        return VStack(spacing: 4) {
            if let destination = peers.shown?.destination, !(isPhone && shownStep == .review) {
                PeerAvatar(
                    peer: StoredPeer(destination: destination, displayName: peers.name),
                    size: isMac ? 54 : 62
                )
                .padding(.bottom, 6)
            }
            Text(verbatim: heading)
                .font(isMac ? .system(size: 19, weight: theme.titleWeight) : .title2.weight(theme.titleWeight))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headingFocused)
            if let status {
                Text(verbatim: status.isolatedText)
                    .font(isMac ? .system(size: 15) : .body)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(status.noteAccessibilityLabel)
            }
            if shownStep == .choice {
                if peers.state == .blocked {
                    BlockedLabel()
                } else if let state = peers.state.label {
                    Text(state)
                        .font(isMac ? .system(size: 12, weight: .semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                caption(status?.secondaryLine(activity: heard) ?? heard)
            } else if shownStep == .review, !isPhone {
                caption("\(peers.title) · \(heard)")
            }
        }
        .frame(maxWidth: .infinity)
        // The Close button stays clear of a long name.
        .padding(.horizontal, isPhone ? 0 : 26)
    }

    /// The title of the step.
    private var heading: String {
        switch shownStep {
        case .choice: peers.title
        case .review: "Review contact"
        case .confirmUnblock: ActivePeerText.unblockTitle(peers.title)
        }
    }

    /// The full address: in a card on iPhone, between two lines elsewhere. It always reads left
    /// to right, and VoiceOver reads it in groups of four digits.
    @ViewBuilder
    private var address: some View {
        if let destination = peers.shown?.destination {
            VStack(alignment: isPhone ? .leading : .center, spacing: 4) {
                Text("LXMF address")
                    .font(isMac ? .system(size: 12, weight: .semibold) : .footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                digits(PeerPresentation.fullAddress(destination))
                    .environment(\.layoutDirection, .leftToRight)
            }
            .frame(maxWidth: .infinity, alignment: isPhone ? .leading : .center)
            .padding(.horizontal, isPhone ? 15 : 0)
            .padding(.vertical, isPhone ? 13 : 10)
            .overlay {
                if isPhone {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                }
            }
            .overlay(alignment: .top) { if !isPhone { Divider() } }
            .overlay(alignment: .bottom) { if !isPhone { Divider() } }
            .padding(.top, isPhone ? 18 : 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("LXMF address, \(ActivePeerText.spokenAddress(destination))")
        }
    }

    /// The 32 digits: selectable and unbroken, or at the largest sizes with invisible places to
    /// wrap between groups.
    @ViewBuilder
    private func digits(_ full: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            Text(AddressCard.wrappable(full))
                .font(.system(.callout, design: .monospaced))
                .multilineTextAlignment(isPhone ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
        } else if isPhone {
            Text(verbatim: full)
                .font(.system(.subheadline, design: .monospaced))
                .minimumScaleFactor(0.8)
                .lineLimit(1)
                .textSelection(.enabled)
        } else {
            let font: Font = isMac ? .system(size: 14, design: .monospaced) : .system(.callout, design: .monospaced)
            // Broken here, since the system breaks it with a hyphen. Pasting an address drops
            // the line break.
            Text(verbatim: "\(full.prefix(16))\n\(full.dropFirst(16))")
                .font(font)
                .multilineTextAlignment(.center)
                .fixedSize()
                .textSelection(.enabled)
        }
    }

    // MARK: - Steps

    /// The caution, the wait for a connection, and the actions offered now.
    @ViewBuilder
    private var choice: some View {
        if peers.waitsForConnection, !isPhone {
            Text(ActivePeerText.waiting)
                .font(isMac ? .system(size: 13, weight: .semibold) : .subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
        note(ActivePeerText.caution)
        if peers.waitsForConnection, isPhone {
            CalloutBox(systemImage: "clock", text: ActivePeerText.waiting)
                .padding(.top, 10)
        }
        failureText
        let actions = peers.state.actions
        VStack(spacing: isPhone ? 4 : 8) {
            ForEach(actions) { action in
                command(action.title, isMain: action == .message, isSoft: !isPhone || action == .unblock) {
                    perform(action)
                }
                .keyboardShortcut(action == actions.first ? .defaultAction : nil)
            }
        }
        .padding(.top, isPhone ? 18 : 16)
    }

    /// The local name, blank unless one was announced, and Save contact.
    private var review: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Contact name")
                .font(isMac ? .system(size: 13, weight: .semibold) : .subheadline.weight(.semibold))
                .foregroundStyle(isPhone ? Color.secondary : Color.primary)
                .padding(.leading, isPhone ? 4 : 0)
                .accessibilityHidden(true)
            nameField
                .padding(.top, 6)
            note(ActivePeerText.savedLocally)
            failureText
            VStack(spacing: 8) {
                command("Save contact", isMain: true, isSoft: false, perform: save)
                    .disabled(!peers.canSave)
                    .keyboardShortcut(.defaultAction)
                if !isPhone {
                    command("Cancel", isMain: false, isSoft: true) { peers.stepBack() }
                }
            }
            .padding(.top, isPhone ? 18 : 16)
        }
        .padding(.top, isPhone ? 18 : 12)
    }

    /// The field of the contact name.
    private var nameField: some View {
        let shape = RoundedRectangle(cornerRadius: isPhone ? 17 : 10, style: .continuous)
        return TextField("Contact name", text: $peers.draftName, prompt: Text("Enter a name"))
            .textFieldStyle(.plain)
            .font(isMac ? .system(size: 13) : .body)
            .focused($nameFocused)
            .submitLabel(.done)
            .onSubmit(save)
            .padding(.horizontal, isPhone ? 15 : 11)
            .frame(minHeight: isMac ? 33 : isPhone ? 48 : MagHopStyle.minimumTarget)
            .background(isPhone ? MagHopSurface.field : MagHopSurface.background, in: shape)
            .overlay {
                shape.strokeBorder(
                    nameFocused ? MagHopThemedStyle.accent : MagHopThemedStyle.groupStroke, lineWidth: nameFocused ? 2 : 1
                )
            }
            .accessibilityLabel("Contact name")
            .accessibilityHint(ActivePeerText.savedLocally)
    }

    /// Unblock on iPad and Mac: Cancel first, and on Return.
    @ViewBuilder
    private var confirmation: some View {
        note(ActivePeerText.unblockMessage)
        VStack(spacing: 8) {
            command("Cancel", isMain: true, isSoft: false) { peers.stepBack() }
                .keyboardShortcut(.defaultAction)
            command("Unblock", isMain: false, isSoft: true) {
                Task { await unblockActivePeer(peers) }
            }
            .disabled(peers.isWorking)
        }
        .padding(.top, 16)
    }

    // MARK: - Pieces

    /// The last-heard line under the title.
    private func caption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(isMac ? .system(size: 13) : .subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A line of explanation: leading on iPhone, centered elsewhere.
    private func note(_ text: String) -> some View {
        Text(text)
            .font(isMac ? .system(size: 13) : .subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(isPhone ? .leading : .center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: isPhone ? .leading : .center)
            .padding(.horizontal, isPhone ? 6 : 0)
            .padding(.top, 10)
    }

    /// Why the last save or unblock did not work.
    @ViewBuilder
    private var failureText: some View {
        if let failure = peers.failure {
            Label(failure, systemImage: "exclamationmark.circle")
                .font(isMac ? .system(size: 12) : .footnote)
                .foregroundStyle(MagHopTone.badText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }

    /// An action: the design system's buttons on iPhone, the popover's shorter capsules on iPad
    /// and Mac.
    @ViewBuilder
    private func command(_ title: String, isMain: Bool, isSoft: Bool, perform: @escaping () -> Void) -> some View {
        if isPhone, isMain {
            MagHopPrimaryButton(title: LocalizedStringKey(title), action: perform)
        } else if isPhone, !isSoft {
            MagHopSecondaryButton(title: LocalizedStringKey(title), action: perform)
        } else {
            Button(title, action: perform)
                .buttonStyle(ActivePeerCommandStyle(isMain: isMain))
        }
    }

    /// Back in Review contact, Close otherwise, beside the sheet's grip.
    private var phoneBar: some View {
        HStack {
            if shownStep == .review {
                roundButton("chevron.left", label: "Back") { peers.stepBack() }
            }
            Spacer(minLength: 0)
            if shownStep != .review {
                roundButton("xmark", label: "Close") { peers.close() }
            }
        }
        .padding(.horizontal, 13)
        .padding(.top, 10)
        .frame(height: Self.barHeight)
        .background(MagHopSurface.group)
    }

    /// Close on the popover.
    private var closeButton: some View {
        Button { peers.close() } label: {
            Image(systemName: "xmark")
                .font(.system(size: isMac ? 11 : 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: isMac ? 29 : 44, height: isMac ? 29 : 44)
                .background(MagHopThemedStyle.mutedFill, in: Circle())
                // Large text scrolls under the button.
                .background(MagHopSurface.group, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }

    /// A round button of the sheet.
    private func roundButton(_ symbol: String, label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .background(MagHopSurface.group, in: Circle())
                .overlay { Circle().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Escape: one step back, and from the choice back to the list.
    private var escape: some View {
        Button("Back") { peers.stepBack() }
            .keyboardShortcut(.cancelAction)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }

    // MARK: - Actions

    /// Runs an action and opens what it leads to.
    private func perform(_ action: ActivePeerAction) {
        guard let destination = peers.perform(action) else { return }
        follow(action, destination)
    }

    /// Saves the contact, announced once.
    private func save() {
        if peers.saveContact() {
            AccessibilityNotification.Announcement("Contact saved").post()
        }
    }

    /// The heading for VoiceOver; on iPad and Mac also the name field for the keyboard.
    private func focusStep() {
        nameFocused = peers.step == .review && !isPhone
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            headingFocused = true
        }
    }
}

/// Unblocks after the confirmation and announces it.
@MainActor
func unblockActivePeer(_ peers: ActivePeerActionsModel) async {
    let name = peers.title
    if await peers.confirmUnblock() {
        AccessibilityNotification.Announcement("\(name) unblocked.").post()
    }
}

/// The capsules of the choice (`.ap-command`): the action fill for the main one, the soft fill
/// for the other.
struct ActivePeerCommandStyle: ButtonStyle {
    let isMain: Bool
    @Environment(\.isEnabled) private var isEnabled

    /// The capsule: 35 pt on the Mac, 44 pt on iPad, 49 pt on iPhone, taller when the title wraps.
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        let font = Font.system(size: 14, weight: .semibold)
        let height: CGFloat = 35
        #else
        let font = Font.headline
        let height: CGFloat = MagHopDevice.isPhone ? MagHopStyle.actionHeight : MagHopStyle.minimumTarget
        #endif
        return configuration.label
            .font(font)
            .multilineTextAlignment(.center)
            .foregroundStyle(isMain ? MagHopThemedStyle.actionText : MagHopThemedStyle.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(isMain ? MagHopThemedStyle.action : MagHopThemedStyle.infoFill, in: Capsule())
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

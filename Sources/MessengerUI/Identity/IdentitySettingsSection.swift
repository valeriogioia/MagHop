// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// The Identity section of Settings (`mvp-person`, `mvp-identity-backup` and
/// `mvp-identity-removal` boards): Show my code, the copyable address, Back up identity (when a
/// backup flow is provided), Import identity (`mvp-import-replace` board: replaces the identity
/// with a private key from another app, through the deletion path), and Delete identity…, which
/// opens the native confirmation. Its Back up first leaves the deletion: a later deletion needs
/// a new tap and a new confirmation.
///
/// Deletion shows "Identity deleted" only after it happened (the app's root swaps the screens);
/// a failure shows "Couldn't delete identity" over Settings, and another attempt needs a new
/// confirmation.
///
/// In the Mac Settings window the pane follows the `identity` and `deleteIdentity` boards: the
/// avatar, the public name and the copyable address, Show my code, Manage identity with Back up
/// identity and Import identity…, and Delete identity…, which opens the Mac confirmation panel.
struct IdentitySettingsSection: View {
    @Bindable var model: MessengerModel
    /// Opens the identity backup ("Back up identity" and "Back up first" in the alert); nil
    /// hides both until the backup flow exists.
    var backUp: (() -> Void)?
    /// A state to show at once, for screenshots.
    var screenshot: IdentityScreenshot?

    /// Whether the deletion alert is open.
    @ViewState private var confirmsDeletion = false
    /// VoiceOver focus, returned to Delete identity… when the alert is cancelled.
    @AccessibilityFocusState private var deleteRowFocused: Bool
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The rows of the section.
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

    /// The rows on iPhone and iPad, and outside the Mac Settings window.
    private var standardBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            RowGroup {
                NavigationLink(value: MainRoute.myCard) {
                    CardRow(systemImage: "qrcode", title: "Show my code", showsChevron: true)
                }
                .buttonStyle(.plain)
            }
            RowGroup {
                AddressCard(address: model.ownDestination)
            }
            if let backUp {
                RowGroup {
                    Button(action: backUp) {
                        CardRow(
                            systemImage: "lock.doc",
                            title: "Back up identity",
                            subtitle: "Save an encrypted file",
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            if model.canDeleteIdentity {
                RowGroup {
                    NavigationLink(value: MainRoute.importIdentity(pinVerified: false)) {
                        CardRow(
                            systemImage: "square.and.arrow.down",
                            title: "Import identity",
                            subtitle: "Private key from another app",
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.identityDeletion.isIdentityActive)
                }
                RowGroup {
                    deleteButton
                }
            }
        }
        .alert("Delete this identity?", isPresented: $confirmsDeletion) {
            Button("Cancel", role: .cancel) {
                deleteRowFocused = true
            }
            if let backUp {
                Button("Back up first", action: backUp)
            }
            Button("Delete identity", role: .destructive) {
                Task { await model.deleteIdentity() }
            }
        } message: {
            Text(IdentityDeletionText.alertMessage(suffix: model.contactCard.addressSuffix))
        }
        .task {
            switch screenshot {
            case .deleteAlert?:
                confirmsDeletion = true
            case .deleted?, .deleteFailed?:
                await model.deleteIdentity()
            case .backUpFirst?:
                // The alert, then the same action as its Back up first button.
                confirmsDeletion = true
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                confirmsDeletion = false
                backUp?()
            default:
                break
            }
        }
    }

    #if os(macOS)
    /// The Mac Settings pane (`identity` board).
    private var paneBody: some View {
        VStack(alignment: .leading, spacing: 22) {
            MacIdentityHeader(model: model)
            RowGroup {
                NavigationLink(value: MainRoute.myCard) {
                    CardRow(systemImage: "qrcode", title: "Show my code", showsChevron: true)
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle(text: "Manage identity")
                RowGroup {
                    if let backUp {
                        Button(action: backUp) {
                            CardRow(systemImage: "square.and.arrow.down", title: "Back up identity", showsChevron: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Save an encrypted file")
                    }
                    if model.canDeleteIdentity {
                        if backUp != nil {
                            Divider().magHopGroupDividerInsets(leading: 16)
                        }
                        NavigationLink(value: MainRoute.importIdentity(pinVerified: false)) {
                            CardRow(systemImage: "square.and.arrow.up", title: "Import identity…", showsChevron: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(!model.identityDeletion.isIdentityActive)
                        .accessibilityHint("Private key from another app")
                    }
                }
                Text("Use Import for an unencrypted private key from another app. To restore an encrypted MagHop backup, choose Restore from backup during setup.")
                    .magHopSettingsNote()
                    .padding(.top, 4)
            }
            if model.canDeleteIdentity {
                RowGroup {
                    paneDeleteButton
                }
            }
        }
        .sheet(isPresented: $confirmsDeletion, onDismiss: { deleteRowFocused = true }) {
            MacDeleteIdentitySheet(model: model, backUp: backUp) {
                confirmsDeletion = false
            }
        }
    }

    /// The Mac pane's Delete identity… row: the red trash and title with a chevron; progress
    /// while the deletion runs.
    private var paneDeleteButton: some View {
        let isDeleting = model.identityDeletion == .deleting
        return Button {
            confirmsDeletion = true
        } label: {
            HStack(spacing: 10) {
                if isDeleting {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 20)
                } else {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .frame(width: 20)
                        .accessibilityHidden(true)
                }
                Text(isDeleting ? "Deleting identity…" : "Delete identity…")
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(MagHopTone.badText)
            .padding(.horizontal, MagHopStyle.settingsRowInset)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.settingsRowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDeleting || !model.identityDeletion.isIdentityActive)
        .accessibilityFocused($deleteRowFocused)
    }
    #endif

    /// "Delete identity…" in red; while the deletion runs it shows progress and is disabled.
    private var deleteButton: some View {
        let isDeleting = model.identityDeletion == .deleting
        return Button {
            confirmsDeletion = true
        } label: {
            HStack(spacing: 14) {
                if isDeleting {
                    ProgressView()
                        .frame(width: 26)
                } else {
                    Image(systemName: "trash")
                        .font(.system(size: 18))
                        .frame(width: 26)
                        .accessibilityHidden(true)
                }
                Text(isDeleting ? "Deleting identity…" : "Delete identity…")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(MagHopTone.badText)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDeleting || !model.identityDeletion.isIdentityActive)
        .accessibilityFocused($deleteRowFocused)
    }
}

/// The texts of the deletion flow.
enum IdentityDeletionText {
    /// The warning of the confirmation alert.
    static let warning = "This removes the identity from this device. Without a backup of your private key, you cannot recover this identity or use its address again."

    /// The alert message: the address suffix, then the warning.
    static func alertMessage(suffix: String) -> String {
        "Address ending in \(suffix)\n\n\(warning)"
    }
}

/// "Identity deleted": shown only after the identity was removed, at the app's root, also after
/// a relaunch until the user chooses Set up MagHop, which starts the first-launch setup.
struct IdentityDeletedView: View {
    /// Starts the setup with a new identity.
    let setUp: () -> Void

    /// The result and its one action.
    var body: some View {
        NavigationStack {
            ContactScreen(title: "Identity deleted", message: "Your identity was removed from this device.") {
                EmptyView()
            } footer: {
                MagHopPrimaryButton(title: "Set up MagHop", action: setUp)
            }
        }
    }
}

/// "Couldn't delete identity": the identity is intact; Back to Settings closes the screen.
struct IdentityDeletionFailedView: View {
    /// Returns to Settings.
    let backToSettings: () -> Void

    /// The result and its one action.
    var body: some View {
        NavigationStack {
            ContactScreen(title: "Couldn’t delete identity", message: "The identity could not be removed from this device.") {
                EmptyView()
            } footer: {
                MagHopPrimaryButton(title: "Back to Settings", action: backToSettings)
            }
        }
    }
}

extension View {
    /// Covers the screen with "Couldn't delete identity" while the model reports a failed
    /// deletion.
    func identityDeletionFailure(_ model: MessengerModel) -> some View {
        let isPresented = Binding(
            get: { model.identityDeletion == .failed },
            set: { if !$0 { model.dismissDeletionFailure() } }
        )
        #if os(iOS)
        return fullScreenCover(isPresented: isPresented) {
            IdentityDeletionFailedView { model.dismissDeletionFailure() }
        }
        #else
        return sheet(isPresented: isPresented) {
            IdentityDeletionFailedView { model.dismissDeletionFailure() }
        }
        #endif
    }
}

#if os(macOS)
/// The top of the Mac Identity pane (`identity` board, `.pref-hero`): the 54 pt avatar beside
/// the public name and the copyable address.
struct MacIdentityHeader: View {
    let model: MessengerModel

    /// The avatar, the name and the address.
    var body: some View {
        let name = model.settings.displayName
        HStack(spacing: 16) {
            OwnProfileAvatar(model: model, size: 54)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(name.isEmpty ? "No public name" : name)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(name.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .fixedSize(horizontal: false, vertical: true)
                MacAddressCopyButton(address: PeerPresentation.fullAddress(model.ownDestination))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}

/// The full address in accent monospaced digits with a copy symbol (`.pref-address` in
/// design/macos/prefs.css), on the Identity pane and My contact card: one click copies all 32
/// digits and confirms it for 2.6 seconds.
struct MacAddressCopyButton: View {
    /// The unbroken lowercase address.
    let address: String

    @ViewState private var copied = false

    /// The digits and the copy symbol, as one button.
    var body: some View {
        Button(action: copy) {
            HStack(spacing: 6) {
                Text(AddressCard.wrappable(address))
                    .font(.system(size: 12, design: .monospaced))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.layoutDirection, .leftToRight)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(copied ? AnyShapeStyle(MagHopStyle.connected) : AnyShapeStyle(MagHopThemedStyle.accent))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy address")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Copy address \(Text(verbatim: address).speechSpellsOutCharacters())"))
        .accessibilityValue(copied ? "Copied" : "")
        .accessibilityAddTraits(.isButton)
    }

    /// Writes the address to the clipboard, then shows and announces the confirmation.
    private func copy() {
        guard Clipboard.copy(address) else {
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

/// Delete this identity? on the Mac (`deleteIdentity` board): the name and the address suffix
/// with the consequence, then Cancel, Back up first (when the backup flow exists) and the
/// destructive Delete identity. Esc cancels and Return never confirms. Back up first leaves the
/// deletion; a later deletion needs a new confirmation.
struct MacDeleteIdentitySheet: View {
    let model: MessengerModel
    /// Opens the identity backup; nil hides Back up first.
    let backUp: (() -> Void)?
    /// Closes the sheet.
    let close: () -> Void

    /// The title, the message and the actions.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Delete this identity?")
                .font(.system(size: 18, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(Self.message(name: model.settings.displayName, suffix: model.contactCard.addressSuffix))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel", action: close)
                    .buttonStyle(.macPanel(.plain))
                    .keyboardShortcut(.cancelAction)
                if let backUp {
                    Button("Back up first") {
                        close()
                        backUp()
                    }
                    .buttonStyle(.macPanel(.plain))
                }
                Button("Delete identity", role: .destructive) {
                    close()
                    Task { await model.deleteIdentity() }
                }
                .buttonStyle(.macPanel(.danger))
            }
            .padding(.top, 10)
        }
        .padding(21)
        .frame(width: 404)
        .background(MagHopSurface.group.ignoresSafeArea())
    }

    /// The message: who is removed, by name and address suffix, and the consequence.
    static func message(name: String, suffix: String) -> String {
        let who = name.isEmpty ? "This identity (…\(suffix))" : "\(name) (…\(suffix))"
        return "Remove \(who) from this device? Without a backup of your private key, you can’t recover this identity or use its address again."
    }
}
#endif

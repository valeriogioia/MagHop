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

    /// The rows of the section.
    var body: some View {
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

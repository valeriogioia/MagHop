// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Privacy (`mvp-receipt-privacy-*` board): one reciprocal Send delivery receipts
/// switch for every contact, without a dialog, with its implications beside it; above it, the
/// Profile Photo audience (`mvp-profile-privacy-*`), which is independent of receipts. The first
/// group holds App Lock, Blocked contacts and Notification previews, the device's preview
/// choice, which App Lock never changes (`mvp-notification-previews-*`). Backups, after the
/// delivery sections, holds Include chats in device backups (`mvp-chat-backups-*`).
struct PrivacySettingsView: View {
    @Bindable var model: MessengerModel
    /// Include chats in device backups, for the model's data directory.
    @ViewState private var backups: DeviceBackupSettings
    /// Inside the Mac Settings window, values sit on the trailing edge (review 14).
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// Opens Privacy for `model`.
    init(model: MessengerModel) {
        self.model = model
        _backups = ViewState(initialValue: DeviceBackupSettings(locations: .standard(storeDirectory: model.storeDirectory)))
    }

    /// The two sections and their explanations.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Privacy")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                RowGroup {
                    NavigationLink(value: MainRoute.appLock) {
                        AppLockPrivacyRow()
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 56)
                    NavigationLink(value: MainRoute.blockedContacts) {
                        CardRow(
                            systemImage: "nosign",
                            title: "Blocked contacts",
                            subtitle: settingsPane ? nil : Self.blockedSummary(model.blockedDestinations.count),
                            showsChevron: true,
                            value: settingsPane ? Self.blockedSummary(model.blockedDestinations.count) : nil
                        )
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 56)
                    NavigationLink(value: MainRoute.notificationPreviews) {
                        CardRow(
                            systemImage: "bell",
                            title: "Notification previews",
                            subtitle: settingsPane ? nil : NotificationPreviewEnvironment.settings.preview.title,
                            showsChevron: true,
                            value: settingsPane ? NotificationPreviewEnvironment.settings.preview.title : nil
                        )
                    }
                    .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Profile")
                    RowGroup {
                        ProfilePhotoAudienceRow(model: model)
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Offline delivery")
                    RowGroup {
                        Toggle(isOn: Binding(
                            get: { model.sendsDeliveryReceipts },
                            set: { enabled in Task { await model.setSendsDeliveryReceipts(enabled) } }
                        )) {
                            Text("Send delivery receipts")
                                .font(.body.weight(.semibold))
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 58)
                        .accessibilityHint(Self.explanation(enabled: model.sendsDeliveryReceipts).joined(separator: " "))
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Self.explanation(enabled: model.sendsDeliveryReceipts), id: \.self) { paragraph in
                            Text(paragraph)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Direct delivery")
                    Text("The protocol always sends direct delivery proofs.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                DeviceBackupSection(settings: backups)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }

    /// The count under Blocked contacts: "None", "1 address", "3 addresses".
    static func blockedSummary(_ count: Int) -> String {
        switch count {
        case 0: return "None"
        case 1: return "1 address"
        default: return "\(count) addresses"
        }
    }

    /// The paragraphs under the switch for its current value.
    static func explanation(enabled: Bool) -> [String] {
        if enabled {
            return [
                "Receipts tell senders when you were online and collected messages from a relay. They don’t show whether you read them.",
                "When off, you won’t send or request receipts. New offline messages you send will stay at “Stored for delivery.”",
            ]
        }
        return [
            "You won’t send or request receipts. New offline messages you send will stay at “Stored for delivery.”",
            "Earlier requests can still be answered. Turning this on shares when you collect messages from a relay.",
        ]
    }
}

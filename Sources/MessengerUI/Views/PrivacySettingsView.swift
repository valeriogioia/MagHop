// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Privacy (`mvp-receipt-privacy-*` board): one reciprocal Send delivery receipts
/// switch for every contact, without a dialog, with its implications beside it; above it, the
/// Profile Photo audience (`mvp-profile-privacy-*`), which is independent of receipts, and the
/// Remove metadata switch for photos and videos (`mvp-video-privacy-*`). The first
/// group holds App Lock, Blocked contacts and Notification previews, the device's preview
/// choice, which App Lock never changes (`mvp-notification-previews-*`). Backups, after the
/// delivery sections, holds Include chats in device backups (`mvp-chat-backups-*`). In the Mac
/// Settings window the pane follows the `privacy` board instead: Mac backups joins the first
/// group and opens its own screen, Notification previews opens the Notifications pane, and the
/// Profile photo audience is an inline menu.
struct PrivacySettingsView: View {
    @Bindable var model: MessengerModel
    /// Include chats in device backups, for the model's data directory.
    @ViewState private var backups: DeviceBackupSettings
    /// Inside the Mac Settings window, values sit on the trailing edge (review 14).
    @Environment(\.magHopSettingsPane) private var settingsPane
    /// Whether chats are included in Mac backups, for the Mac backups row's value; it follows
    /// the switch on the Mac backups screen, which saves the choice under this key.
    @AppStorage(DeviceBackupSettings.defaultsKey) private var backupsIncludeChats = false

    #if os(iOS)
    /// Whether the status editor is open at Status privacy.
    @ViewState private var choosesStatusAudience = false
    @Environment(\.isDuo) private var isDuo
    #endif

    /// The layout of the window: on iPhone the media switch comes last, as on its board.
    @Environment(\.windowLayout) private var windowLayout

    #if DEBUG
    /// Whether it opens scrolled to its end (`--screen privacy-media`).
    static var opensAtEnd = false
    #endif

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
                if settingsPane {
                    paneSections
                } else {
                    standardSections
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        #if DEBUG
        .defaultScrollAnchor(Self.opensAtEnd ? .bottom : nil)
        #endif
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }

    /// The sections on iPhone and iPad.
    @ViewBuilder
    private var standardSections: some View {
        RowGroup {
            NavigationLink(value: MainRoute.appLock) {
                AppLockPrivacyRow()
            }
            .buttonStyle(.plain)
            Divider().magHopGroupDividerInsets(leading: 56)
            NavigationLink(value: MainRoute.blockedContacts) {
                CardRow(
                    systemImage: "nosign",
                    title: "Blocked contacts",
                    subtitle: Self.blockedSummary(model.blockedDestinations.count),
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
            Divider().magHopGroupDividerInsets(leading: 56)
            NavigationLink(value: MainRoute.notificationPreviews) {
                CardRow(
                    systemImage: "bell",
                    title: "Notification previews",
                    subtitle: NotificationPreviewEnvironment.settings.preview.title,
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
        }
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Profile")
            RowGroup {
                #if os(iOS)
                if isDuo {
                    // The board of iPhone Duo; the others have it in the profile alone.
                    Button {
                        choosesStatusAudience = true
                    } label: {
                        CardRow(
                            systemImage: "bubble.left", title: "Status privacy", showsChevron: true, value: model.ownStatus.audience.title
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Who can see your personal status")
                    .personalStatusEditor(isPresented: $choosesStatusAudience) {
                        PersonalStatusEditor(model: model, choosesAudience: true) { choosesStatusAudience = false }
                    }
                    Divider().magHopGroupDividerInsets(leading: 56)
                }
                #endif
                ProfilePhotoAudienceRow(model: model)
            }
        }
        if windowLayout?.isSplit == true { mediaSection }
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Offline delivery")
            receiptsGroup(explanation: Self.explanation(enabled: model.sendsDeliveryReceipts))
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Self.explanation(enabled: model.sendsDeliveryReceipts), id: \.self) { paragraph in
                    Text(paragraph)
                }
            }
            .magHopSettingsNote()
            .padding(.top, 4)
            .accessibilityHidden(true)
        }
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Direct delivery")
            Text("The protocol always sends direct delivery proofs.")
                .magHopSettingsNote()
        }
        DeviceBackupSection(settings: backups)
        if windowLayout?.isSplit != true { mediaSection }
    }

    /// The Mac Settings pane's sections (`privacy` board, review 14): App Lock, Blocked
    /// contacts, Notification previews (which opens the Notifications pane) and Mac backups with
    /// their values on the trailing edge; the Profile photo audience as an inline menu with who
    /// sees the photo; Send delivery receipts with its notes.
    @ViewBuilder
    private var paneSections: some View {
        RowGroup {
            NavigationLink(value: MainRoute.appLock) {
                AppLockPrivacyRow()
            }
            .buttonStyle(.plain)
            Divider().magHopGroupDividerInsets(leading: 56)
            NavigationLink(value: MainRoute.blockedContacts) {
                CardRow(
                    systemImage: "nosign",
                    title: "Blocked contacts",
                    showsChevron: true,
                    value: Self.blockedSummary(model.blockedDestinations.count)
                )
            }
            .buttonStyle(.plain)
            Divider().magHopGroupDividerInsets(leading: 56)
            Button(action: openNotificationsPane) {
                CardRow(
                    systemImage: "bell",
                    title: "Notification previews",
                    showsChevron: true,
                    value: NotificationPreviewEnvironment.settings.preview.title
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Notifications")
            Divider().magHopGroupDividerInsets(leading: 56)
            NavigationLink(value: MainRoute.deviceBackups) {
                CardRow(
                    systemImage: "externaldrive",
                    title: DeviceBackupText.explanationTitle,
                    showsChevron: true,
                    value: backupsIncludeChats ? "Chats included" : "Chats excluded"
                )
            }
            .buttonStyle(.plain)
        }
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Profile")
            RowGroup {
                SettingsPickerRow(
                    title: "Profile photo",
                    selection: Binding(get: { model.profilePhotoAudience }, set: { model.setProfilePhotoAudience($0) }),
                    choices: ProfilePhotoAudience.allCases,
                    label: \.title,
                    hint: "Who can see your photo"
                )
            }
            Text(MyProfileView.photoPolicy(model.profilePhotoAudience))
                .magHopSettingsNote()
                .padding(.top, 4)
        }
        mediaSection
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Offline delivery")
            receiptsGroup(explanation: Self.paneExplanation(enabled: model.sendsDeliveryReceipts))
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Self.paneExplanation(enabled: model.sendsDeliveryReceipts), id: \.self) { paragraph in
                    Text(paragraph)
                }
            }
            .magHopSettingsNote()
            .padding(.top, 4)
            .accessibilityHidden(true)
        }
    }

    /// Photos and videos: the Remove metadata switch with what it does.
    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Photos and videos")
            RowGroup {
                Toggle(isOn: Binding(get: { model.removesMediaMetadata }, set: { model.setRemovesMediaMetadata($0) })) {
                    Text("Remove metadata")
                        .font(.body.weight(.semibold))
                }
                .magHopSwitch()
                .magHopGroupRowInsets(minHeight: 58)
                .accessibilityHint(Self.mediaMetadataNote)
            }
            Text(Self.mediaMetadataNote)
                .magHopSettingsNote()
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
    }

    /// The note under Remove metadata. Files on iPhone and iPad sends a photo or a video as the file
    /// it is; the Mac has one button for all files, whose photos and videos follow the switch.
    static var mediaMetadataNote: String {
        let note = "Removes the date, location and camera details from photos and videos you send. When off, recipients can see these details."
        #if os(macOS)
        return note
        #else
        return note + " Photos and videos added from Files keep their original details."
        #endif
    }

    /// The group with the Send delivery receipts switch, which reads `explanation` as its hint.
    private func receiptsGroup(explanation: [String]) -> some View {
        RowGroup {
            Toggle(isOn: Binding(
                get: { model.sendsDeliveryReceipts },
                set: { enabled in Task { await model.setSendsDeliveryReceipts(enabled) } }
            )) {
                Text("Send delivery receipts")
                    .font(.body.weight(.semibold))
            }
            .magHopSwitch()
            .magHopGroupRowInsets(minHeight: 58)
            .accessibilityHint(explanation.joined(separator: " "))
        }
    }

    /// Shows the Notifications pane of the Mac Settings window, where the preview choice lives
    /// (`privacy` board); nothing elsewhere.
    private func openNotificationsPane() {
        #if os(macOS)
        MacAppState.shared.settingsPane = .notifications
        #endif
    }

    /// The count under Blocked contacts: "None", "1 address", "3 addresses".
    static func blockedSummary(_ count: Int) -> String {
        switch count {
        case 0: return "None"
        case 1: return "1 address"
        default: return "\(count) addresses"
        }
    }

    /// The Mac pane's notes under the switch for its current value (`privacy` board).
    static func paneExplanation(enabled: Bool) -> [String] {
        [
            enabled
                ? "Let senders know when you collect their messages from a relay."
                : "Neither side will get receipts for new messages stored on a relay.",
            "Direct messages always send a delivery proof.",
        ]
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

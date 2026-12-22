// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The texts of Include chats in device backups (`mvp-chat-backups-*` boards). They never infer
/// whether iCloud or a computer backup is encrypted, and never imply that MagHop runs a backup.
enum DeviceBackupText {
    #if os(macOS)
    // The Mac backups flow (design/macos/README.md#mac-backups, audit 19).
    /// The switch label.
    static let title = "Include chats in Mac backups"
    /// The hint while off.
    static let excludedHint = "New Mac backups won’t include chats. An excluded chat can’t be restored from that backup."
    /// The hint while on.
    static let includedHint = "Anyone restoring a backup may read your chats."
    /// The protection note shown while on.
    static let protectionNote = "Encrypt your Mac backups. MagHop runs no backups, and some backup tools ignore what macOS excludes."
    /// The title of the On → Off confirmation.
    static let confirmTitle = "Keep chats out of Mac backups?"
    /// The paragraphs of the confirmation.
    static let confirmMessage = [
        "MagHop will ask macOS to leave chats, contacts and attachments out of future backups. You can’t recover them from a backup that leaves them out.",
        "Files on this Mac and earlier backups will stay as they are.",
    ]
    /// The confirmation's action.
    static var confirmAction: LocalizedStringKey { "Exclude chats" }
    /// The title of the explanation screen.
    static let explanationTitle = "Mac backups"
    #else
    /// The switch label.
    static let title = "Include chats in device backups"
    /// The hint while off.
    static let excludedHint = "New backups won’t include chats."
    /// The hint while on.
    static let includedHint = "Anyone restoring a backup may read your chats."
    /// The protection note shown while on.
    static let protectionNote = "iCloud Backup is end-to-end encrypted only with Advanced Data Protection. Encrypt computer backups separately."
    /// The title of the On → Off confirmation.
    static let confirmTitle = "Keep chats out of backups?"
    /// The paragraphs of the confirmation.
    static let confirmMessage = [
        "Your next iCloud or computer backup won’t include chats, contacts or attachments. Nothing will be deleted from this device or earlier backups.",
        "Restoring that backup won’t bring your chats back. A direct transfer between devices may work, but isn’t guaranteed.",
    ]
    /// The confirmation's action.
    static var confirmAction: LocalizedStringKey { "Keep out of backups" }
    /// The title of the explanation screen.
    static let explanationTitle = "Device backups"
    #endif
    /// Shown when the flags could not be changed; the last applied state stays.
    static let failure = "Backup settings couldn’t be changed. Try again."

    /// The paragraphs under the switch for its current value.
    static func hints(included: Bool) -> [String] {
        included ? [includedHint, protectionNote] : [excludedHint]
    }
}

/// Settings → Privacy → Backups: the Include chats in device backups switch with its hints and
/// the separate How backups work link (`cbOff`, `cbOn`, `largeCb`). Turning it on applies at
/// once; turning it off asks first (`cbConfirm`), keeping the switch on until confirmed.
struct DeviceBackupSection: View {
    let settings: DeviceBackupSettings

    /// Whether the confirmation is shown.
    @ViewState private var isConfirming = false
    /// Whether a change is being applied.
    @ViewState private var isWorking = false
    /// Whether the last change failed.
    @ViewState private var failed = false
    /// VoiceOver focus on the switch, restored after the confirmation.
    @AccessibilityFocusState private var switchFocused: Bool
    /// On the Mac backups screen of the Settings window the screen owns the title and the
    /// explanation, so the heading and the link are left out (`chat-backups` board).
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The heading, the switch, its hints and the link.
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !settingsPane {
                SectionTitle(text: "Backups")
                    .accessibilityAddTraits(.isHeader)
            }
            RowGroup {
                Toggle(isOn: Binding(
                    get: { settings.includesChats },
                    set: { include in
                        if include {
                            Task { await apply(true) }
                        } else {
                            isConfirming = true
                        }
                    }
                )) {
                    Text(DeviceBackupText.title)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .magHopSwitch()
                .disabled(isWorking)
                .magHopGroupRowInsets(vertical: 8, minHeight: 58)
                .accessibilityHint(accessibilityHint)
                .accessibilityFocused($switchFocused)
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(DeviceBackupText.hints(included: settings.includesChats), id: \.self) { paragraph in
                    Text(paragraph)
                }
                if failed {
                    Text(DeviceBackupText.failure)
                        .foregroundStyle(MagHopTone.badText)
                }
            }
            .magHopSettingsNote()
            .padding(.top, 4)
            .accessibilityHidden(true)
            if !settingsPane {
                howBackupsWork
            }
        }
        .sheet(isPresented: $isConfirming, onDismiss: restoreFocus) {
            DeviceBackupConfirmationSheet {
                isConfirming = false
                Task { await apply(false) }
            }
        }
    }

    /// How backups work, which opens the explanation.
    private var howBackupsWork: some View {
        NavigationLink(value: MainRoute.deviceBackups) {
            HStack(spacing: 6) {
                Text("How backups work")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(MagHopThemedStyle.accent)
            .padding(.horizontal, 4)
            .frame(minHeight: MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The hints under the switch, read with it, and the failure when the last change failed.
    private var accessibilityHint: String {
        var lines = DeviceBackupText.hints(included: settings.includesChats)
        if failed { lines.append(DeviceBackupText.failure) }
        return lines.joined(separator: " ")
    }

    /// Applies a new state; on failure the switch keeps the last applied one.
    private func apply(_ include: Bool) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await settings.setIncludesChats(include)
            failed = false
        } catch {
            failed = true
            AccessibilityNotification.Announcement(DeviceBackupText.failure).post()
        }
    }

    /// Returns VoiceOver to the switch once the sheet is gone, which then reads its state.
    private func restoreFocus() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            switchFocused = true
        }
    }
}

/// Keep chats out of backups? (`cbConfirm`): a bottom sheet with no destructive styling, a Mac
/// panel on the Mac. Cancel, a swipe down and Escape leave the switch on; the sheet is modal, so
/// VoiceOver stays inside.
struct DeviceBackupConfirmationSheet: View {
    /// Called by Keep out of backups.
    let confirm: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The measured height of the content, for the detent.
    @ViewState private var contentHeight: CGFloat = 340

    /// The sheet: a Mac panel on the Mac, a bottom sheet elsewhere.
    var body: some View {
        #if os(macOS)
        macPanel
        #else
        bottomSheet
        #endif
    }

    #if os(macOS)
    /// The Mac panel (`chat-backup-confirm` board): the title, both paragraphs, then Cancel and
    /// Exclude chats. Esc cancels; Return does nothing, so the exclusion is always a click.
    private var macPanel: some View {
        MacSettingsPanel(title: DeviceBackupText.confirmTitle) {
            ForEach(DeviceBackupText.confirmMessage, id: \.self) { paragraph in
                MacSettingsPanelNote(text: paragraph)
            }
        } actions: {
            Button("Cancel") { dismiss() }
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button(DeviceBackupText.confirmAction, action: confirm)
                .buttonStyle(.macPanel(.main))
        }
    }
    #endif

    /// The bottom sheet of iPhone and iPad.
    private var bottomSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(DeviceBackupText.confirmTitle)
                    .font(.title2.weight(theme.titleWeight))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                ForEach(DeviceBackupText.confirmMessage, id: \.self) { paragraph in
                    Text(paragraph)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 8) {
                    MagHopPrimaryButton(title: DeviceBackupText.confirmAction, action: confirm)
                    MagHopSecondaryButton(title: "Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(MagHopSurface.group.ignoresSafeArea())
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(min(contentHeight + 12, 700)), .large])
        .presentationDragIndicator(.visible)
        .accessibilityAction(.escape) { dismiss() }
    }
}

/// Privacy → How backups work (`cbDetails`): what the switch covers, when a change applies,
/// who can read included chats, and the separate identity backup.
struct DeviceBackupsView: View {
    /// The groups of the explanation.
    #if os(macOS)
    private static let groups: [(title: String, lines: [String])] = [
        ("What the switch covers", [
            "Messages, contacts and saved names, photos, files, voice notes, drafts and reactions.",
            "Your identity key, transcripts, received profile photos, heard peers and activity log always stay out of Mac backups.",
        ]),
        ("When it changes", [
            "Changes apply to your next Mac backup. Earlier copies and the files on this Mac stay the same.",
            "Excluded chats won’t return on restore. Files you save to a folder follow that folder’s backups.",
        ]),
        ("Who can read your chats", [
            "Anyone restoring a backup may read included chats. Encrypt your Mac backups. MagHop runs no backups, and some backup tools ignore what macOS excludes.",
        ]),
    ]
    #else
    private static let groups: [(title: String, lines: [String])] = [
        ("What the switch covers", [
            "Messages, contacts and saved names, photos, files, voice notes, drafts and reactions.",
            "Your identity key, transcripts, received profile photos, heard peers and activity log always stay out of device backups.",
        ]),
        ("When it changes", [
            "Changes apply to your next iCloud or computer backup. Earlier copies stay the same.",
            "Excluded chats won’t return on restore. Direct transfer between devices may work.",
        ]),
        ("Who can read your chats", [
            "Anyone restoring a backup may read included chats. iCloud Backup is end-to-end encrypted only with Advanced Data Protection. Encrypt computer backups separately.",
        ]),
    ]
    #endif

    /// The title and the groups.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(DeviceBackupText.explanationTitle)
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                ForEach(Self.groups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 7) {
                        SectionTitle(text: group.title)
                            .accessibilityAddTraits(.isHeader)
                        RowGroup {
                            ForEach(Array(group.lines.enumerated()), id: \.offset) { index, line in
                                if index > 0 {
                                    Divider().padding(.leading, 16)
                                }
                                Text(line)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Identity backup")
                        .accessibilityAddTraits(.isHeader)
                    Text("Your encrypted identity backup never includes chats.")
                        .magHopSettingsNote()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }
}

#if os(macOS)
/// Settings → Privacy → Mac backups in the Mac Settings window (`chat-backups` board): the
/// Include chats in Mac backups switch with its hints, what the switch covers, when a change
/// applies, and Back up identity…, which opens the separate encrypted identity backup in the
/// Identity pane.
struct MacBackupsView: View {
    /// The Mac backups choice, for the model's data directory.
    @ViewState private var settings: DeviceBackupSettings
    /// Whether the identity's key store is known, which offers Back up identity….
    let canBackUpIdentity: Bool
    /// Opens Back up identity.
    let backUpIdentity: () -> Void

    /// Opens Mac backups for `model`.
    init(model: MessengerModel, canBackUpIdentity: Bool, backUpIdentity: @escaping () -> Void) {
        _settings = ViewState(initialValue: DeviceBackupSettings(locations: .standard(storeDirectory: model.storeDirectory)))
        self.canBackUpIdentity = canBackUpIdentity
        self.backUpIdentity = backUpIdentity
    }

    /// The title, the switch and the explanation.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(DeviceBackupText.explanationTitle)
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                DeviceBackupSection(settings: settings)
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "What this covers")
                    Text("Messages, contacts, saved names, attachments and reactions. MagHop always asks macOS to exclude transcripts, profile photos, heard peers and the activity log.")
                        .magHopSettingsNote()
                }
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(text: "When this applies")
                    Text("This affects future backups that respect macOS exclusions. Other backup tools may copy these files. Changing this setting leaves earlier backups and files on this Mac in place.")
                        .magHopSettingsNote()
                    Text("MagHop doesn’t run a backup for you. To save your identity key, make a separate encrypted backup.")
                        .magHopSettingsNote()
                }
                if canBackUpIdentity {
                    HStack {
                        Spacer(minLength: 0)
                        Button("Back up identity…", action: backUpIdentity)
                            .buttonStyle(.macPanel(.plain))
                            .accessibilityHint("Opens Back up identity in Identity")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }
}
#endif

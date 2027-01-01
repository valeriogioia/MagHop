// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Settings (`mvp-settings`): the Profile card first; Preferences with Appearance
/// (`mvp-appearance`), Voice notes (`mvp-voice-settings`), Notifications (`mvp-notifications`),
/// Privacy, Help and Licenses. Connection includes the server list, the connection status,
/// the activity log and Connect/Disconnect, which keeps chats and contacts. Identity includes
/// Show my code, the full, copyable address, and Delete identity… (`mvp-identity-removal`).
/// The server list and Licenses have no mockups yet.
///
/// Privacy opens Send delivery receipts (`mvp-receipt-privacy-*`). App lock, below it, opens the
/// PIN and Face ID settings (`face-id-01-settings`, in the MVP style). Identity import is
/// designed but outside the MVP.
struct SettingsView: View {
    @Bindable var model: MessengerModel
    /// An identity state to show at once, for screenshots (`--screen delete-identity`, …).
    var screenshot: IdentityScreenshot?
    /// Opens Back up identity; nil hides it.
    var backUp: (() -> Void)?

    /// The theme and color scheme, summarized in the Appearance row.
    @MagHopAppearanceStorage private var appearance
    /// The active theme: Pop draws the heavy title in the content.
    @Environment(\.magHopTheme) private var theme
    /// The space on a half-open iPhone Duo, where the appearance controls stand below the fold.
    @Environment(\.duoFoldedPage) private var foldedPage
    /// The notification permission, summarized in the Notifications row.
    @ViewState private var authorization = NotificationAuthorization()
    @Environment(\.scenePhase) private var scenePhase

    /// The sections of the settings.
    var body: some View {
        ScrollViewReader { proxy in
            sections
                .task {
                    // Screenshots of the deletion flow show the Identity section.
                    if screenshot != nil {
                        proxy.scrollTo(Self.identitySectionID, anchor: .bottom)
                    }
                }
        }
        .identityDeletionFailure(model)
        .task { await authorization.refresh() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await authorization.refresh() }
        }
    }

    /// The scroll position of the Identity section.
    private static let identitySectionID = "identity"

    /// The scrolling sections. On a half-open iPhone Duo they stay above the fold, with the
    /// appearance controls below it (`seated-settings` board).
    private var sections: some View {
        let showsAppearance = foldedPage?.holdsSections == true
        return DuoFoldingPage(spacing: 22, insets: EdgeInsets(top: 8, leading: 20, bottom: 24, trailing: 20)) {
            VStack(alignment: .leading, spacing: 10) {
                if theme == .pop {
                    // Pop's heavy title (`mvp-settings`); Glass keeps the system large title.
                    Text("Settings")
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                section("Profile") {
                    RowGroup {
                        NavigationLink(value: MainRoute.myProfile) {
                            ProfileSettingsRow(model: model)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            section("Preferences") {
                RowGroup {
                    if !showsAppearance {
                        appearanceRow
                        Divider().padding(.leading, 56)
                    }
                    VoiceNoteSettingsRow()
                    Divider().padding(.leading, 56)
                    NavigationLink(value: MainRoute.notifications) {
                        CardRow(
                            systemImage: "bell",
                            title: "Notifications",
                            subtitle: authorization.status == .unknown ? nil : authorization.status.label,
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 56)
                    NavigationLink(value: MainRoute.privacy) {
                        CardRow(
                            systemImage: "lock",
                            title: "Privacy",
                            subtitle: model.sendsDeliveryReceipts ? "Delivery receipts on" : "Delivery receipts off",
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 56)
                    NavigationLink(value: MainRoute.help) {
                        CardRow(systemImage: "questionmark.circle", title: "Help", showsChevron: true)
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 56)
                    NavigationLink(value: MainRoute.licenses) {
                        CardRow(systemImage: "doc.text", title: "Licenses", showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }
            }

            section("Connection") {
                RowGroup {
                    NavigationLink(value: MainRoute.servers) {
                        CardRow(
                            systemImage: "globe",
                            title: "Servers",
                            subtitle: model.settings.servers.summary,
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 56)
                    NavigationLink(value: MainRoute.connection) {
                        CardRow(
                            systemImage: "wifi",
                            title: model.overallLabel(now: Date()),
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Connection status, \(model.overallLabel(now: Date()))")
                    Divider().padding(.leading, 56)
                    offlineDeliveryRow
                    Divider().padding(.leading, 56)
                    activityLogRow
                    // Without a server there is only the radio, which has its own row in Connection.
                    if !model.settings.servers.isEmpty {
                        Divider().padding(.leading, 16)
                        connectionButton
                    }
                }
            }

            section("Identity") {
                IdentitySettingsSection(model: model, backUp: backUp, screenshot: screenshot)
            }
            .id(Self.identitySectionID)

            #if DEBUG
            // Not on the boards, so not in the mock runs that are compared with them.
            if !MessengerLaunchOptions.current.useMockEngine {
                section("Development") { RadioTrialRow(radio: model.radio) }
            }
            #endif

            if showsAppearance {
                MagHopAppearancePicker(showsSample: false)
                    .startsBelowFold()
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopSettingsTitle("Settings")
    }

    /// Appearance, summarizing both choices, for example "Pop · System" (`mvp-appearance`).
    private var appearanceRow: some View {
        NavigationLink(value: MainRoute.appearance) {
            CardRow(
                systemImage: "circle.lefthalf.filled",
                title: "Appearance",
                showsChevron: true,
                value: appearance.summary
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Appearance")
        .accessibilityValue("\(appearance.theme.title), \(appearance.colorScheme.title)")
    }

    /// A titled section.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: title)
            content()
        }
    }

    /// Offline delivery, with the relay mode and the current relay or its problem: the same
    /// preference as the row of Connection.
    private var offlineDeliveryRow: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            NavigationLink(value: MainRoute.offlineDelivery) {
                CardRow(
                    systemImage: "tray",
                    title: "Offline delivery",
                    subtitle: model.offlineDeliverySummary(now: context.date),
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
        }
    }

    /// Activity log, with the warnings of the last hour when there are any. Refreshed as
    /// events arrive and every half minute, as warnings age out of the hour.
    private var activityLogRow: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            NavigationLink(value: MainRoute.activityLog) {
                CardRow(
                    systemImage: "waveform.path.ecg",
                    title: "Activity log",
                    subtitle: ActivityPresentation.warningSubtitle(count: ActivityLog.shared(for: model).warningCount(now: context.date)),
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)
        }
    }

    /// Disconnect while the connection is enabled, Connect otherwise. Disconnecting keeps the
    /// chats and the contacts.
    private var connectionButton: some View {
        let enabled = model.settings.connectionEnabled
        return Button {
            Task {
                if enabled {
                    await model.disconnect()
                    AccessibilityNotification.Announcement("Disconnected").post()
                } else {
                    // Turns the first server on when every server is off.
                    await ServersModel(model: model).connectAll()
                }
            }
        } label: {
            Text(enabled ? "Disconnect" : "Connect")
                .font(.body.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(enabled ? "Your chats and contacts stay on this device" : "")
    }
}

/// A settings row: symbol, title, and the current value below it.
struct SettingsRow: View {
    let systemImage: String
    let title: String
    let subtitle: String

    /// The symbol and the two lines.
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 21))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

/// "Edit public name": changes the display name without changing the address; saving trims
/// it and announces it, going back keeps the previous name.
struct DisplayNameSettingsView: View {
    @Bindable var model: MessengerModel
    /// What was typed so far, which outlives this view when an iPad window changes its layout.
    let editing: DisplayNameEditing

    @ViewState private var form: SettingsForm
    @Environment(\.dismiss) private var dismiss

    /// Creates the screen with the name being typed, or the saved one.
    init(model: MessengerModel, editing: DisplayNameEditing) {
        self.model = model
        self.editing = editing
        _form = ViewState(initialValue: editing.form(for: model))
    }

    /// The name step with a Save action.
    var body: some View {
        DisplayNameStep(
            form: $form,
            actionTitle: "Save",
            title: "Edit public name",
            message: "This name is shared with peers when you announce."
        ) {
            Task {
                if await model.apply(form) {
                    dismiss()
                }
            }
        }
        .magHopNavigationTitle()
        .onChange(of: form.displayName) { _, name in editing.text = name }
    }
}

/// The public name while it is being edited, kept outside its screen as `PersonalStatusEditing` keeps
/// the status: the screen is built again when an iPad window changes between its layouts.
@MainActor
final class DisplayNameEditing {
    /// What was typed; nil until something was, and once the screen is left.
    var text: String?

    /// The form with the name being typed, or the saved one.
    func form(for model: MessengerModel) -> SettingsForm {
        var form = SettingsForm(settings: model.settings)
        if let text { form.displayName = text }
        return form
    }
}

/// Changes the server that failed, opened from its connection: Connect saves it, keeping its
/// place in the list, and tries it now. In a Mac Settings pane it is the Edit server form of
/// design/macos/network.js, whose action stays Connect.
struct ServerSettingsView: View {
    let model: MessengerModel
    /// Leaves the form once the server is saved; nil goes back to the screen before it.
    var saved: (() -> Void)?

    @ViewState private var draft: ServerDraft
    @ViewState private var isSaving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsPane) private var settingsPane
    /// The server being changed: the one that failed when the form opened, whatever happens meanwhile.
    @ViewState private var serverID: UUID

    /// Creates the screen with the saved server.
    init(model: MessengerModel, saved: (() -> Void)? = nil) {
        self.model = model
        self.saved = saved
        let server = model.serverToRepair
        _serverID = ViewState(initialValue: server.id)
        _draft = ViewState(initialValue: ServerDraft(server: server))
    }

    /// The server step.
    var body: some View {
        #if os(macOS)
        MacLocalNetworkGate(servers: ServersModel(model: model), draft: draft, heading: "Edit server", save: save) { submit in
            if settingsPane {
                paneForm(submit)
            } else {
                step(submit)
            }
        }
        .magHopNavigationTitle()
        #else
        step(save)
            .magHopNavigationTitle()
        #endif
    }

    /// The message when another saved server has the address.
    private var duplicateError: String? {
        draft.duplicateError(in: model.settings.servers, editing: serverID)
    }

    /// The fields and Connect.
    private func step(_ submit: @escaping () -> Void) -> some View {
        ServerSetupStep(draft: $draft, duplicateError: duplicateError, connect: submit)
    }

    #if os(macOS)
    /// The Mac Settings pane: the fields, then Cancel and Connect.
    private func paneForm(_ submit: @escaping () -> Void) -> some View {
        SettingsContactScreen(
            title: "Edit server",
            message: "Enter the address of your Reticulum server.",
            actions: ScreenActions(
                primary: ScreenAction(title: "Connect", isEnabled: draft.isValid && duplicateError == nil, isDefault: true, action: submit),
                secondary: ScreenAction(title: "Cancel") { dismiss() },
                secondaryIsCancel: true
            )
        ) {
            MacServerFields(
                host: $draft.host, port: $draft.port, name: $draft.name,
                hostError: draft.trimmedHost.isEmpty ? nil : draft.hostError ?? duplicateError,
                portError: draft.portError, nameError: draft.nameError,
                isLocal: draft.isLocalNetworkHost
            )
        }
    }
    #endif

    /// Saves the server, connects to it now, and goes back.
    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            if await ServersModel(model: model).updateAndConnect(serverID, with: draft).isSaved {
                if let saved { saved() } else { dismiss() }
            }
            isSaving = false
        }
    }
}

/// The Profile row of the settings (`mvp-profile-photo` board): the owner's photo or initials,
/// the public name, and "Edit profile"; it opens My profile, where the name and the photo are
/// changed.
struct ProfileSettingsRow: View {
    let model: MessengerModel

    /// The avatar, the two lines, and the chevron.
    var body: some View {
        HStack(spacing: 14) {
            OwnProfileAvatar(model: model, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.settings.displayName.isEmpty ? "No public name" : model.settings.displayName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Edit profile")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The title of a settings screen with a large title. Pop shows its heavy title in the
    /// content (`mvp-person`), so the bar keeps only the back button and names the screen for
    /// navigation and VoiceOver; Glass keeps the system large title. Only values change between
    /// the themes, so a switch keeps the navigation and the scroll position.
    func magHopSettingsTitle(_ title: String) -> some View {
        modifier(MagHopSettingsTitleModifier(title: title))
    }

    /// The inline bar title of a screen such as the activity log (`mvp-activity-log`): heavy in
    /// Pop, the system's in Glass.
    func magHopInlineTitle(_ title: String) -> some View {
        modifier(MagHopInlineTitleModifier(title: title))
    }
}

/// Applies `magHopSettingsTitle(_:)`.
private struct MagHopSettingsTitleModifier: ViewModifier {
    let title: String
    @Environment(\.magHopTheme) private var theme

    /// The content with the bar title of the theme.
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(theme == .pop ? .inline : .automatic)
            .toolbar {
                if theme == .pop {
                    ToolbarItem(placement: .principal) {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .accessibilityHidden(true)
                    }
                }
            }
        #else
        content.navigationTitle(title)
        #endif
    }
}

/// Applies `magHopInlineTitle(_:)`.
private struct MagHopInlineTitleModifier: ViewModifier {
    let title: String
    @Environment(\.magHopTheme) private var theme

    /// The content with the inline bar title of the theme.
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if theme == .pop {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(.headline.weight(theme.titleWeight))
                            .lineLimit(1)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
        #else
        content.navigationTitle(title)
        #endif
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Notifications where the app has Instant notifications (`mvp-instant-states` boards,
/// and `instant-*` on iPad and iPhone Duo): the system permission, the switch right under it with
/// one note and What our server sees, then the previews and the action for the permission. The
/// three choices do not depend on each other. The permission is read again on every return.
struct InstantNotificationSettingsView: View {
    let model: MessengerModel
    let instant: InstantNotifications
    let previews: NotificationPreviewSettings
    let authorization: NotificationAuthorization

    /// A control that opened another page and gets VoiceOver back.
    private enum Focus: Hashable {
        case toggle
        case explanation
        case server
    }

    @AccessibilityFocusState private var focus: Focus?
    /// The control to return to when this page shows again.
    @ViewState private var returnFocus: Focus?
    /// Whether the review of MagHop's server is open, in the pane of iPad.
    @ViewState private var reviewsServer = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isPadSettingsPane) private var isPane
    @Environment(\.isDuo) private var isDuo
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.pushRoute) private var pushRoute

    /// The one note under the switch.
    private var note: InstantNotificationNote {
        instant.note(hasMagHopServer: model.hasMagHopServer, hasServer: !model.settings.servers.isEmpty)
    }

    /// The page of the device.
    var body: some View {
        ScrollView {
            Group {
                if isPane {
                    paneContent
                } else {
                    pageContent
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 0)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if !isPane, !isDuo, let action {
                MagHopPrimaryButton(title: LocalizedStringKey(action.title), action: action.perform)
                    .magHopScreenInsets()
                    .padding(.vertical, 8)
                    .modifier(InstantNotificationFooter())
            }
        }
        .magHopNavigationTitle()
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await refresh() }
        }
        .onChange(of: note) { _, note in
            AccessibilityNotification.Announcement(note.text).post()
        }
        .onAppear(perform: restoreFocus)
        .sheet(isPresented: $reviewsServer, onDismiss: restoreFocus) {
            AddMagHopServerView(model: model, style: .sheet, close: closeReview)
                .presentationSizing(.fitted)
        }
    }

    // MARK: - Layouts

    /// The page of iPhone, and of the closed iPhone Duo, where the note stands under the group.
    private var pageContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                if !isDuo, !typeSize.isAccessibilitySize {
                    InstantNotificationSymbol()
                        .padding(.top, 12)
                }
                title
            }
            if isDuo {
                VStack(alignment: .leading, spacing: 6) {
                    RowGroup { choices }
                    explanation
                        .padding(.horizontal, 6)
                }
                previewLink
                if let action {
                    MagHopSecondaryButton(title: LocalizedStringKey(action.title), action: action.perform)
                }
            } else {
                RowGroup {
                    choices
                    explanation
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                }
                if note == .otherServers {
                    RowGroup {
                        Button(action: openReview) {
                            CardRow(systemImage: "globe", title: InstantNotificationText.addServer, showsChevron: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityFocused($focus, equals: .server)
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    previewLink
                    Text("Changing previews won’t turn notifications on or off.")
                        .magHopSettingsNote()
                        .padding(.top, 4)
                }
            }
        }
    }

    /// The Notifications pane of iPad: the action of the permission in its own group, and the
    /// preview choices with the sample on the same page.
    private var paneContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            title
            VStack(alignment: .leading, spacing: 6) {
                RowGroup { choices }
                explanation
                    .padding(.horizontal, 6)
            }
            if let action {
                RowGroup {
                    Button(action: action.perform) {
                        CardRow(systemImage: nil, title: action.title, showsChevron: true, titleTint: accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle(text: "Notification previews")
                NotificationPreviewChoices(settings: previews)
            }
            NotificationSampleWall(notification: .sample(for: previews.preview))
        }
    }

    // MARK: - Parts

    /// The title of the page.
    private var title: some View {
        Text("Notifications")
            .magHopLargeTitle()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    /// The permission, then the switch.
    @ViewBuilder
    private var choices: some View {
        permission
        Divider().magHopGroupDividerInsets(leading: 16)
        InstantNotificationSwitch(
            isOn: Binding(get: { instant.isEnabled }, set: { instant.setEnabled($0) }),
            note: note.text,
            isDimmed: instant.permission == .denied
        )
        .accessibilityFocused($focus, equals: .toggle)
    }

    /// Message notifications and what the system allows, under each other in large text.
    private var permission: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text("Message notifications")
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(statusLabel)
                .foregroundStyle(statusStyle)
        }
        .fixedSize(horizontal: false, vertical: true)
        .magHopGroupRowInsets(vertical: 10, minHeight: 54)
        .accessibilityElement(children: .combine)
    }

    /// The tone of the state: on iPad green while notifications are on, and the ink otherwise.
    private var statusStyle: AnyShapeStyle {
        guard isPane else { return AnyShapeStyle(.secondary) }
        return authorization.status == .authorized ? AnyShapeStyle(MagHopStyle.connected) : AnyShapeStyle(.primary)
    }

    /// The state of the permission; iPad and iPhone Duo say Not set.
    private var statusLabel: String {
        authorization.status == .notRequested && (isPane || isDuo) ? "Not set" : authorization.status.label
    }

    /// The note, which VoiceOver reads with the switch, and What our server sees; on iPad and
    /// iPhone Duo also Add MagHop server.
    private var explanation: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(note.text)
                .font(.subheadline)
                .foregroundStyle(InstantNotificationTextStyle())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            Button {
                returnFocus = .explanation
                pushRoute?(.instantNotificationDetails)
            } label: {
                InstantNotificationLinkLabel(title: InstantNotificationText.explanation)
            }
            .buttonStyle(.plain)
            .accessibilityFocused($focus, equals: .explanation)
            if note == .otherServers, isPane || isDuo {
                Button(action: openReview) {
                    InstantNotificationLinkLabel(title: InstantNotificationText.addServer)
                }
                .buttonStyle(.plain)
                .accessibilityFocused($focus, equals: .server)
            }
        }
    }

    /// The link to the picker of Notification previews.
    private var previewLink: some View {
        RowGroup {
            NavigationLink(value: MainRoute.notificationPreviews) {
                let isOneLine = isDuo && !typeSize.isAccessibilitySize
                CardRow(
                    systemImage: isDuo ? nil : "bell", title: "Notification previews",
                    subtitle: isOneLine ? nil : previews.preview.title, showsChevron: true,
                    value: isOneLine ? previews.preview.title : nil
                )
            }
            .buttonStyle(.plain)
        }
    }

    /// The accent of an action row.
    private var accent: Color {
        theme.palette(for: scheme).accent
    }

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    // MARK: - Actions

    /// The action of the permission: the system question once, else the Settings app.
    private var action: (title: String, perform: () -> Void)? {
        switch authorization.status {
        case .unknown:
            return nil
        case .notRequested:
            return ("Enable notifications", { Task { await authorization.request() } })
        case .denied:
            return ("Open Settings", authorization.openSystemSettings)
        case .authorized, .provisional:
            return ("Manage in Settings", authorization.openSystemSettings)
        }
    }

    /// Reads the permission for the page and for the link.
    private func refresh() async {
        await authorization.refresh()
        await instant.refresh()
    }

    /// Opens the review of MagHop's server: a sheet over the pane of iPad, a page elsewhere.
    private func openReview() {
        returnFocus = .server
        if isPane, !isDuo {
            reviewsServer = true
        } else {
            pushRoute?(.addMagHopServer)
        }
    }

    /// Closes the review; an added server moves VoiceOver to the switch.
    private func closeReview(isAdded: Bool) {
        if isAdded { returnFocus = .toggle }
        reviewsServer = false
    }

    /// Puts VoiceOver back where another page was opened, or on the switch when that control is
    /// gone, once this page is there again.
    private func restoreFocus() {
        guard let target = returnFocus else { return }
        returnFocus = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            focus = target == .server && note != .otherServers ? .toggle : target
        }
    }
}

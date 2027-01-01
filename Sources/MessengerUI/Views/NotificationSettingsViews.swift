// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Notifications (`mvp-notifications` board): the system permission, the row that
/// opens the same Notification previews picker as Privacy, and the action of the state (Enable
/// notifications, Open Settings or Manage in Settings). The permission is read again whenever
/// the app returns, even when nothing changed. Choosing a preview never asks for it. In the Mac
/// Settings window the pane follows the `notifications` board: the permission and its action in
/// one group, and the three preview choices inline above the sample alert. Where the app has
/// Instant notifications, their switch follows the permission (`mvp-instant-states` boards).
struct NotificationSettingsView: View {
    let previews: NotificationPreviewSettings
    /// The model with Instant notifications and the servers; nil without them.
    var model: MessengerModel?

    @ViewState private var authorization: NotificationAuthorization
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// Opens Notifications on the system's permission, or on a fixed `authorization` for
    /// previews and renders.
    init(
        previews: NotificationPreviewSettings, model: MessengerModel? = nil,
        authorization: NotificationAuthorization = NotificationAuthorization()
    ) {
        self.previews = previews
        self.model = model
        _authorization = ViewState(initialValue: authorization)
    }

    /// The permission, the rows and the action, with the switch of Instant notifications where
    /// the app has them.
    var body: some View {
        if let model, let instant = model.instantNotifications, instant.isAvailable {
            InstantNotificationSettingsView(model: model, instant: instant, previews: previews, authorization: authorization)
        } else {
            permissionBody
        }
    }

    /// The permission, the rows and the action.
    private var permissionBody: some View {
        ScrollView {
            if settingsPane {
                paneContent
            } else {
                standardContent
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if !settingsPane, let action {
                MagHopPrimaryButton(title: LocalizedStringKey(action.title), action: action.perform)
                    .magHopScreenInsets()
                    .padding(.vertical, 8)
            }
        }
        .magHopNavigationTitle()
        .task { await authorization.refresh() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await authorization.refresh() }
        }
    }

    /// The standard screen: the bell, the title over the permission, and the two rows.
    private var standardContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "bell")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 72, height: 72)
                .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
                .padding(.top, 12)
            VStack(alignment: .leading, spacing: 6) {
                Text("Notifications")
                    .magHopLargeTitle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                statusLabel
            }
            VStack(alignment: .leading, spacing: 7) {
                RowGroup {
                    CardRow(
                        systemImage: "message",
                        title: "Message notifications",
                        subtitle: authorization.status == .denied
                            ? Self.turnOnHint
                            : Self.alertHint
                    )
                    Divider().magHopGroupDividerInsets(leading: 56)
                    NavigationLink(value: MainRoute.notificationPreviews) {
                        CardRow(
                            systemImage: "bell",
                            title: "Notification previews",
                            subtitle: previews.preview.title,
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                }
                Text("Changing previews won’t turn notifications on or off.")
                    .magHopSettingsNote()
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magHopScreenInsets(top: 0)
        .padding(.bottom, 24)
    }

    /// The Mac Settings pane (`notifications` board, review 15): the title where the other panes
    /// have theirs; the permission with the action of its state right under it; the three
    /// preview choices inline; and the fictional sample alert of the current choice.
    private var paneContent: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Notifications")
                .magHopLargeTitle()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 7) {
                RowGroup {
                    permissionRow
                    if let action {
                        Divider().magHopGroupDividerInsets(leading: 16)
                        actionRow(action)
                    }
                }
                if let hint = paneHint {
                    Text(hint)
                        .magHopSettingsNote()
                        .padding(.top, 4)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle(text: "Notification previews")
                RowGroup {
                    ForEach(Array(NotificationPreview.allCases.enumerated()), id: \.element) { index, choice in
                        if index > 0 {
                            Divider().magHopGroupDividerInsets(leading: 16)
                        }
                        previewChoiceRow(choice)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Notification previews")
                VStack(alignment: .leading, spacing: 10) {
                    Text(NotificationPreviewsView.appLockNote)
                    if previews.preview == .hidden {
                        Text("You’ll still get a “New message” alert if notifications are on.")
                    }
                }
                .magHopSettingsNote()
                .padding(.top, 4)
            }
            NotificationSampleWall(notification: .sample(for: previews.preview))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magHopScreenInsets(top: 0)
        .padding(.bottom, 24)
    }

    /// Notifications and the state as read, on the trailing edge: green only when allowed.
    private var permissionRow: some View {
        HStack(spacing: 10) {
            Text("Notifications")
                .font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(authorization.status.label)
                .font(.system(size: 13, weight: authorization.status == .authorized ? .semibold : .regular))
                .foregroundStyle(authorization.status == .authorized ? AnyShapeStyle(MagHopStyle.connected) : AnyShapeStyle(.secondary))
                .multilineTextAlignment(.trailing)
        }
        .magHopGroupRowInsets(minHeight: MagHopStyle.settingsRowHeight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Notifications, \(authorization.status.label)")
    }

    /// The action of the state as a row: Enable notifications in the accent, or the System
    /// Settings link with the arrow that it opens another app.
    private func actionRow(_ action: (title: String, perform: () -> Void)) -> some View {
        let opensSystemSettings = authorization.status != .notRequested
        return Button(action: action.perform) {
            HStack(spacing: 10) {
                Text(action.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(opensSystemSettings ? AnyShapeStyle(.primary) : AnyShapeStyle(MagHopThemedStyle.accent))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if opensSystemSettings {
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .magHopGroupRowInsets(minHeight: MagHopStyle.settingsRowHeight)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(opensSystemSettings ? "Opens System Settings" : "Asks macOS to allow notifications")
    }

    /// The note under the permission while alerts are off; none once they are allowed.
    private var paneHint: String? {
        switch authorization.status {
        case .notRequested: return Self.alertHint
        case .denied: return Self.turnOnHint
        case .unknown, .authorized, .provisional: return nil
        }
    }

    /// One preview choice in the pane: the whole row selects it at once, never asking for the
    /// permission; the radio mark and the selected trait show the current one.
    private func previewChoiceRow(_ choice: NotificationPreview) -> some View {
        let selected = choice == previews.preview
        return Button {
            guard !selected else { return }
            previews.select(choice)
            AccessibilityNotification.Announcement(MessageNotification.sample(for: choice).accessibilityText).post()
        } label: {
            HStack(spacing: 10) {
                Text(choice.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                SettingsRadioMark(isSelected: selected)
            }
            .magHopGroupRowInsets(minHeight: MagHopStyle.settingsRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    /// The dot and the state: green when on.
    private var statusLabel: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(authorization.status == .authorized ? AnyShapeStyle(MagHopStyle.connected) : AnyShapeStyle(.secondary))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(authorization.status.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(authorization.status == .authorized ? AnyShapeStyle(MagHopStyle.connected) : AnyShapeStyle(.secondary))
        }
        .opacity(authorization.status == .unknown ? 0 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Permission, \(authorization.status.label)")
    }

    #if os(macOS)
    /// The hint of the Message notifications row while they are off.
    private static let turnOnHint = "Turn on notifications in System Settings to get alerts for new messages."
    /// The hint of the Message notifications row.
    private static let alertHint = "Get an alert when a message arrives while you use another app."
    /// The titles of the Mac board, which opens System Settings.
    private static let openTitle = "Open System Settings…"
    private static let manageTitle = "Manage in System Settings…"
    #else
    private static let turnOnHint = "Turn on notifications in Settings to get alerts for new messages."
    private static let alertHint = "Get an alert when a message arrives while the app is in the background."
    private static let openTitle = "Open Settings"
    private static let manageTitle = "Manage in Settings"
    #endif

    /// The action of the state, if any: the prompt once, else the Settings app.
    private var action: (title: String, perform: () -> Void)? {
        switch authorization.status {
        case .unknown:
            return nil
        case .notRequested:
            return ("Enable notifications", { Task { await authorization.request() } })
        case .denied:
            return (Self.openTitle, authorization.openSystemSettings)
        case .authorized, .provisional:
            return (Self.manageTitle, authorization.openSystemSettings)
        }
    }
}

/// Settings → Privacy → Notification previews (`mvp-notification-previews` board), also opened
/// from Settings → Notifications: a fixed sample alert above the three choices. A choice applies
/// at once and updates the sample, including what VoiceOver reads; it never asks for the
/// notification permission. A stricter choice removes the alerts already delivered.
struct NotificationPreviewsView: View {
    let settings: NotificationPreviewSettings

    #if os(macOS)
    /// The note under the choices, in the Mac board's words.
    static let appLockNote = "Also applies when App Lock is on. macOS may hide more."
    #else
    static let appLockNote = "This choice also applies when App Lock is on. iOS may hide more."
    #endif

    /// The sample, the choices and the hints.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Notification previews")
                    .magHopLargeTitle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                NotificationSampleWall(notification: .sample(for: settings.preview))
                NotificationPreviewChoices(settings: settings)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }
}

/// The three choices of Notification previews and their notes, in the picker and in the
/// Notifications pane of iPad.
struct NotificationPreviewChoices: View {
    let settings: NotificationPreviewSettings

    /// The choices and the hints.
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            RowGroup {
                ForEach(Array(NotificationPreview.allCases.enumerated()), id: \.element) { index, choice in
                    if index > 0 {
                        Divider().magHopGroupDividerInsets(leading: 16)
                    }
                    choiceRow(choice)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Show in notifications")
            VStack(alignment: .leading, spacing: 10) {
                Text(NotificationPreviewsView.appLockNote)
                if settings.preview == .hidden {
                    Text("You’ll still get a “New message” alert if notifications are on.")
                }
            }
            .magHopSettingsNote()
            .padding(.top, 4)
        }
    }

    /// One choice: the whole row selects it; the checkmark and the selected trait mark it.
    private func choiceRow(_ choice: NotificationPreview) -> some View {
        let selected = choice == settings.preview
        return Button {
            guard !selected else { return }
            settings.select(choice)
            AccessibilityNotification.Announcement(MessageNotification.sample(for: choice).accessibilityText).post()
        } label: {
            HStack(spacing: 12) {
                Text(choice.title)
                    .font(.body.weight(selected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The sample alert on its wallpaper (`np-wall`): the app icon, the title and body the choice
/// allows, and "now". VoiceOver reads only the shown title and body. At accessibility text sizes
/// the lines wrap and "now" goes away. In a Mac Settings pane the banner stands alone, centered
/// on the pane and at most 336 pt wide, as macOS shows alerts (`notifications` board, `.pref-banner`).
struct NotificationSampleWall: View {
    let notification: MessageNotification

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The wallpaper and the banner, or the bare banner in a Mac Settings pane.
    var body: some View {
        Group {
            if settingsPane {
                banner
                    .frame(maxWidth: 336)
                    .padding(.top, 10)
                    .frame(maxWidth: .infinity)
            } else {
                banner
                    .padding(.horizontal, 12)
                    .padding(.vertical, typeSize.isAccessibilitySize ? 14 : 25)
                    .frame(maxWidth: .infinity)
                    .background {
                        Self.wallpaper
                            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notification.accessibilityText)
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// The banner of the alert: 40 pt icon and 24 pt corners, or the Mac pane's 32 pt icon and
    /// 16 pt corners with 13 pt text.
    private var banner: some View {
        let icon: CGFloat = settingsPane ? 32 : (typeSize.isAccessibilitySize ? 34 : 40)
        let radius: CGFloat = settingsPane ? 16 : 24
        return HStack(alignment: .center, spacing: settingsPane ? 14 : 10) {
            NotificationSampleIcon()
                .frame(width: icon, height: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(notification.displayTitle)
                    .font(settingsPane ? .system(size: 13, weight: .bold) : .subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(notification.body)
                    .font(settingsPane ? .system(size: 13) : .subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.primary)
            Spacer(minLength: 6)
            if !typeSize.isAccessibilitySize {
                Text("now")
                    .font(settingsPane ? .system(size: 11) : .caption)
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(settingsPane ? 14 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
        .shadow(color: Color(red: 0.03, green: 0.08, blue: 0.16).opacity(settingsPane ? 0.12 : 0.15), radius: settingsPane ? 10 : 14, y: settingsPane ? 4 : 7)
    }

    /// The wallpaper of the board's sample: teal low on the left, blue high on the right, on
    /// a deep navy. The same in every theme and scheme, like a Lock Screen photo.
    private static var wallpaper: some View {
        ZStack {
            Color(red: 0x15 / 255, green: 0x27 / 255, blue: 0x44 / 255)
            RadialGradient(
                colors: [Color(red: 0x49 / 255, green: 0x85 / 255, blue: 0x99 / 255), .clear],
                center: UnitPoint(x: 0.02, y: 0.74),
                startRadius: 0,
                endRadius: 220
            )
            RadialGradient(
                colors: [Color(red: 0x28 / 255, green: 0x47 / 255, blue: 0x7C / 255), .clear],
                center: UnitPoint(x: 0.85, y: 0.2),
                startRadius: 0,
                endRadius: 260
            )
        }
    }
}

/// The app icon in the sample alert: Pop's mark on the cobalt tile of the Home Screen icon, the
/// same in every theme. Decorative.
struct NotificationSampleIcon: View {
    /// The tile and the mark.
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                .fill(Color(red: 0x0A / 255, green: 0x32 / 255, blue: 0xE5 / 255))
                .overlay {
                    PopLaunchMark(dark: true)
                        .padding(side * 0.04)
                }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The radio mark of a Mac Settings choice row (`notifications` board, `.pref-radio`): an empty
/// 16 pt ring, or the accent disc with a white center when selected. Decorative: the row
/// carries the selected trait.
struct SettingsRadioMark: View {
    let isSelected: Bool

    /// The ring or the filled disc.
    var body: some View {
        ZStack {
            if isSelected {
                Circle()
                    .fill(MagHopThemedStyle.accentFill)
                Circle()
                    .fill(.white)
                    .frame(width: 6, height: 6)
            } else {
                Circle()
                    .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

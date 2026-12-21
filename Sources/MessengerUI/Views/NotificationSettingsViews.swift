// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Notifications (`mvp-notifications` board): the system permission, the row that
/// opens the same Notification previews picker as Privacy, and the action of the state (Enable
/// notifications, Open Settings or Manage in Settings). The permission is read again whenever
/// the app returns, even when nothing changed. Choosing a preview never asks for it.
struct NotificationSettingsView: View {
    let previews: NotificationPreviewSettings

    @ViewState private var authorization = NotificationAuthorization()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The permission, the rows and the action.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // In a Mac Settings pane the heading lines up with the other panes (review 15).
                if !settingsPane {
                    Image(systemName: "bell")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .frame(width: 72, height: 72)
                        .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityHidden(true)
                        .padding(.top, 12)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Notifications")
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    statusLabel
                }
                // In a Mac Settings pane the action stays beside the permission status
                // (review 15) instead of at the bottom of the window.
                if settingsPane, let action {
                    MagHopPrimaryButton(title: LocalizedStringKey(action.title), action: action.perform)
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
                        Divider().padding(.leading, 56)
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
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 0)
            .padding(.bottom, 24)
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
    private static let appLockNote = "Also applies when App Lock is on. macOS may hide more."
    #else
    private static let appLockNote = "This choice also applies when App Lock is on. iOS may hide more."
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
                VStack(alignment: .leading, spacing: 7) {
                    RowGroup {
                        ForEach(Array(NotificationPreview.allCases.enumerated()), id: \.element) { index, choice in
                            if index > 0 {
                                Divider().padding(.leading, 16)
                            }
                            choiceRow(choice)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Show in notifications")
                    VStack(alignment: .leading, spacing: 10) {
                        Text(Self.appLockNote)
                        if settings.preview == .hidden {
                            Text("You’ll still get a “New message” alert if notifications are on.")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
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
/// the lines wrap and "now" goes away.
struct NotificationSampleWall: View {
    let notification: MessageNotification

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The wallpaper and the banner.
    var body: some View {
        banner
            .padding(.horizontal, 12)
            .padding(.vertical, typeSize.isAccessibilitySize ? 14 : 25)
            .frame(maxWidth: .infinity)
            .background {
                Self.wallpaper
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(notification.accessibilityText)
            .accessibilityAddTraits(.updatesFrequently)
    }

    /// The banner of the alert.
    private var banner: some View {
        HStack(alignment: .center, spacing: 10) {
            NotificationSampleIcon()
                .frame(width: typeSize.isAccessibilitySize ? 34 : 40, height: typeSize.isAccessibilitySize ? 34 : 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(notification.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(notification.body)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.primary)
            Spacer(minLength: 6)
            if !typeSize.isAccessibilitySize {
                Text("now")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
        .shadow(color: Color(red: 0.03, green: 0.08, blue: 0.16).opacity(0.15), radius: 14, y: 7)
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

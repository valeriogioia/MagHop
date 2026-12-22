// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

// Offline delivery in a Settings pane beside the sidebar (`relay` and `relay-off` boards of
// design/ipad/shared/network.js and design/macos/network.js): the relay in use above the choice, with its address behind
// Details, and what each mode does under its name.

/// Marks the screens of the iPad Settings pane beside the sidebar.
private struct PadSettingsPaneKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the view is in the iPad Settings pane beside the sidebar; false on iPhone and in
    /// the narrow sheet, which show the phone screens.
    var isPadSettingsPane: Bool {
        get { self[PadSettingsPaneKey.self] }
        set { self[PadSettingsPaneKey.self] = newValue }
    }
}

/// The relay in use: its name, address fragment and path, and Details, which shows the full
/// address to copy with the last check and deposit. In Off, that only direct delivery is used.
struct RelayPaneHeader: View {
    @Bindable var model: MessengerModel
    let now: Date

    @ViewState private var showsDetails = false
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The header, then the details while they are open.
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let current = model.currentRelayDestination {
                let summary = model.relaySummary(current)
                Button {
                    showsDetails.toggle()
                } label: {
                    face(title: summary.displayName, detail: "\(RelayPresentation.shortAddress(current)) · \(route(of: summary))", opensDetails: true)
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsDetails ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows the relay’s full address")
                if showsDetails {
                    RowGroup {
                        RelayAddressBlock(destination: current)
                        Divider().magHopGroupDividerInsets(leading: 16)
                        RelayFactRow(label: "Last successful check", value: RelayPresentation.lastCheck(summary.lastSuccessfulCheck, now: now))
                        Divider().magHopGroupDividerInsets(leading: 16)
                        RelayFactRow(label: "Last deposit", value: RelayPresentation.lastDeposit(summary.lastDeposit, now: now))
                    }
                }
            } else if model.usesRelays {
                face(title: "No relay available", detail: "You can still chat directly.", opensDetails: false)
            } else {
                face(title: RelayPresentation.offTitle, detail: RelayPresentation.offDetail, opensDetails: false)
            }
        }
    }

    /// The path to the relay, or why there is none.
    private func route(of summary: RelaySummary) -> String {
        guard model.connection == .connected else { return "Disconnected" }
        return summary.isHeard ? RelayPresentation.path(summary.hops) : "Not heard yet"
    }

    /// The symbol, the two lines, and Details when the relay has some.
    private func face(title: String, detail: String, opensDetails: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "tray")
                .font(.system(size: settingsPane ? 22 : 20))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 44, height: 44)
                .background(MagHopStyle.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(settingsPane ? .system(size: 18, weight: .bold) : .title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(settingsPane ? .system(size: MagHopStyle.settingsNoteSize) : .subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if opensDetails {
                HStack(spacing: 6) {
                    Text("Details")
                        .font(settingsPane ? .system(size: 12) : .subheadline)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .rotationEffect(.degrees(showsDetails ? 90 : 0))
                }
                .foregroundStyle(MagHopThemedStyle.accent)
                .accessibilityHidden(true)
            }
        }
        .frame(minHeight: MagHopStyle.minimumTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Off, Automatic or Manual in a pane: a check mark before the selected one, the title with what
/// the mode does, and a chevron when it opens the relay list.
struct RelayPaneModeRow: View {
    let mode: RelaySelectionMode
    let isSelected: Bool

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The check mark, the two lines and the chevron.
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark")
                .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .opacity(isSelected ? 1 : 0)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(RelayPresentation.modeTitle(mode))
                    .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(RelayPresentation.modeDetail(mode))
                    .font(settingsPane ? .system(size: 12) : .subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if mode == .manual {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .magHopGroupRowInsets(vertical: 10, minHeight: 52)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

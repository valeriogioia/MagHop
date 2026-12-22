// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// RM-060, choosing the offline inbox relay (`mvp-offline-relay-*`, `mvp-offline-address-*`,
// `mvp-offline-problems-*`, `mvp-offline-switch-*` and `mvp-offline-access-*` boards). Settings ›
// Connection › Offline delivery and the Offline delivery row of Connection open the same
// screen. The steps are routes of the main stack, so a confirmation returns to it. In a Mac
// Settings pane they follow the `relay` board of design/macos/network.js.

/// What the relay screens need from the main navigation stack.
struct RelayNavigation {
    /// Pushes a screen.
    let open: (MainRoute) -> Void
    /// Returns to Offline delivery after a change.
    let finish: () -> Void
}

/// Offline delivery: Off, Automatic (with Prefer MagHop inboxes) or Manual, the current relay
/// with its last check and deposit, the previous relay still collected, and the privacy note. The
/// problem of a chosen relay comes first, with that relay. In Off only the choice is shown.
struct OfflineDeliveryView: View {
    @Bindable var model: MessengerModel
    let navigation: RelayNavigation

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.isPadSettingsPane) private var isPadPane

    /// The screen, refreshed every 30 seconds for the relative times.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            #if os(macOS)
            if settingsPane {
                paneContent(now: context.date)
            } else {
                content(now: context.date)
            }
            #else
            content(now: context.date)
            #endif
        }
    }

    #if os(macOS)
    /// The Mac Settings pane at a given time (`relay` and `relay-off` boards of
    /// design/macos/network.js): the arrangement of the iPad pane in the Mac grid, with the
    /// action of a chosen relay's problem right below it.
    private func paneContent(now: Date) -> some View {
        SettingsPaneScroll(title: "Offline delivery") {
            paneSections(
                mode: model.relaySelectionMode, notice: model.relayNotice(now: now), previous: previousRelay(now: now), now: now
            )
        }
    }
    #endif

    /// The previous relay still checked, unless it is the relay in use again.
    private func previousRelay(now: Date) -> PreviousRelayCollection? {
        model.previousRelay(now: now).flatMap { $0.destination == model.currentRelayDestination ? nil : $0 }
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        let notice = model.relayNotice(now: now)
        let previous = previousRelay(now: now)
        let mode = model.relaySelectionMode
        return ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Offline delivery")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    if notice == nil, previous == nil, mode != .off, !isPadPane {
                        Text(RelayPresentation.lede)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if isPadPane {
                    paneSections(mode: mode, notice: notice, previous: previous, now: now)
                } else {
                    phoneSections(mode: mode, notice: notice, previous: previous, now: now)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .contactNavigationTitle("Offline delivery")
        .safeAreaInset(edge: .bottom) {
            footer(notice: notice)
        }
    }

    /// The iPhone screen under its title: the relay with a problem first, else the choice first.
    /// In Off, only the choice.
    @ViewBuilder
    private func phoneSections(mode: RelaySelectionMode, notice: RelayNotice?, previous: PreviousRelayCollection?, now: Date) -> some View {
        if let notice {
            currentRelaySection(notice: notice, now: now)
            RelayNoticeCallout(notice: notice, now: now)
        }
        selectionSection(notice: notice)
        if mode == .automatic {
            preferenceSection
        }
        if mode != .off {
            if notice == nil {
                currentRelaySection(notice: nil, now: now)
            }
            if let previous {
                previousSection(previous, now: now)
            }
            RelayPrivacyNote()
        }
    }

    /// The iPad or Mac Settings pane under its title: the relay in use, the choice with what each mode
    /// does, the previous relay, and what the operator sees.
    @ViewBuilder
    private func paneSections(mode: RelaySelectionMode, notice: RelayNotice?, previous: PreviousRelayCollection?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            RelayPaneHeader(model: model, now: now)
            if let notice {
                RelayNoticeCallout(notice: notice, now: now)
            } else if mode != .off {
                RelayHint(text: RelayPresentation.paneLede)
            }
            // The iPad pane keeps the action at the bottom, like the iPhone screen.
            if settingsPane, let action = noticeAction(notice: notice) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    ScreenActions(primary: action)
                }
            }
        }
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Relay selection")
            RowGroup {
                Button(action: selectOff) {
                    RelayPaneModeRow(mode: .off, isSelected: mode == .off)
                }
                .buttonStyle(.plain)
                Divider().magHopGroupDividerInsets(leading: 16)
                Button(action: selectAutomatic) {
                    RelayPaneModeRow(mode: .automatic, isSelected: mode == .automatic)
                }
                .buttonStyle(.plain)
                Divider().magHopGroupDividerInsets(leading: 16)
                NavigationLink(value: MainRoute.chooseRelay) {
                    RelayPaneModeRow(mode: .manual, isSelected: mode == .manual)
                }
                .buttonStyle(.plain)
            }
            if mode == .automatic {
                RowGroup {
                    preferenceToggle(
                        detail: model.prefersMagHopInboxes ? preferenceHint : RelayPresentation.paneAnyRelayHint
                    )
                }
                .padding(.top, 4)
            }
        }
        if let previous {
            previousSection(previous, now: now)
        }
        ContactCallout(systemImage: "info.circle", text: mode == .off ? RelayPresentation.paneOffNote : RelayPresentation.paneNote)
    }

    /// "Current relay": the relay with its address fragment, then its last check and deposit,
    /// or its full address while it was never heard; "No relay available" without one.
    private func currentRelaySection(notice: RelayNotice?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Current relay")
            RowGroup {
                if let current = model.currentRelayDestination {
                    let summary = model.relaySummary(current)
                    NavigationLink(value: MainRoute.relayDetail(current)) {
                        CardRow(
                            systemImage: "tray", title: summary.displayName,
                            subtitle: RelayPresentation.shortAddress(current), showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the relay’s full address and limits")
                    Divider().padding(.leading, 16)
                    if case .notHeardYet = notice {
                        RelayAddressBlock(destination: current)
                    } else {
                        RelayFactRow(label: "Last successful check", value: RelayPresentation.lastCheck(summary.lastSuccessfulCheck, now: now))
                        Divider().padding(.leading, 16)
                        RelayFactRow(label: "Last deposit", value: RelayPresentation.lastDeposit(summary.lastDeposit, now: now))
                    }
                } else {
                    NavigationLink(value: MainRoute.chooseRelay) {
                        CardRow(systemImage: "tray", title: "No relay available", subtitle: "You can still chat directly.", showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// "Relay selection": Off, Automatic and Manual, with the hint of the current mode. Off and
    /// Automatic from Off apply at once; leaving Manual for Automatic asks first, and Manual goes
    /// through the relay list.
    private func selectionSection(notice: RelayNotice?) -> some View {
        let mode = model.relaySelectionMode
        let offersAnother: Bool
        switch notice {
        case .stampCostTooHigh?, .depositRefused?: offersAnother = false
        default: offersAnother = mode == .manual
        }
        return VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Relay selection")
            RowGroup {
                Button(action: selectOff) {
                    RelayModeRow(title: "Off", subtitle: nil, isSelected: mode == .off, opensStep: false)
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 16)
                Button(action: selectAutomatic) {
                    RelayModeRow(title: "Automatic", subtitle: nil, isSelected: mode == .automatic, opensStep: false)
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 16)
                NavigationLink(value: MainRoute.chooseRelay) {
                    RelayModeRow(
                        title: "Manual", subtitle: offersAnother ? "Choose another relay" : nil, isSelected: mode == .manual,
                        opensStep: true
                    )
                }
                .buttonStyle(.plain)
            }
            switch mode {
            case .off: RelayHint(text: RelayPresentation.offHint)
            case .manual: RelayHint(text: RelayPresentation.manualHint)
            case .automatic: EmptyView()
            }
        }
    }

    /// Off, at once.
    private func selectOff() {
        guard model.usesRelays else { return }
        Task { await model.turnOffOfflineDelivery() }
    }

    /// Automatic: at once from Off, after Use Automatic? from Manual.
    private func selectAutomatic() {
        switch model.relaySelectionMode {
        case .automatic:
            return
        case .off:
            Task { await model.useAutomaticRelay(collectPrevious: false) }
        case .manual:
            navigation.open(.useAutomaticRelay)
        }
    }

    /// Prefer MagHop inboxes, in Automatic only, with what the relay in use makes of it.
    private var preferenceSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            RowGroup {
                preferenceToggle(detail: nil)
            }
            RelayHint(text: preferenceHint)
                .accessibilityHidden(true)
        }
    }

    /// The hint of the switch for its value and the relay in use.
    private var preferenceHint: String {
        RelayPresentation.preferenceHint(prefersMagHopInboxes: model.prefersMagHopInboxes, current: model.currentRelayDestination)
    }

    /// The switch itself, with `detail` under its title in a pane.
    private func preferenceToggle(detail: String?) -> some View {
        Toggle(isOn: Binding(
            get: { model.prefersMagHopInboxes },
            set: { prefers in Task { await model.setPrefersMagHopInboxes(prefers) } }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Prefer MagHop inboxes")
                    .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(settingsPane ? .system(size: 12) : .subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(MagHopStyle.accent)
        .magHopGroupRowInsets(vertical: 10, minHeight: 52)
        .accessibilityHint(detail == nil ? preferenceHint : "")
    }

    /// "Previous relay": the relay still checked for old messages, and until when.
    private func previousSection(_ previous: PreviousRelayCollection, now: Date) -> some View {
        let summary = model.relaySummary(previous.destination)
        let until = MessageInfo.describeRelative(previous.until, now: now, calendar: .current, locale: .current).lowercasedFirst
        return VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Previous relay")
            RowGroup {
                NavigationLink(value: MainRoute.stopPreviousRelay) {
                    CardRow(
                        systemImage: "tray.and.arrow.down", title: summary.displayName,
                        subtitle: "Checking for old messages until \(until).", showsChevron: true
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Stop checking this relay early")
            }
        }
    }

    /// The action of the current problem: Try again, Choose another relay, or Review attachment;
    /// nil without a problem.
    private func noticeAction(notice: RelayNotice?) -> ScreenAction? {
        switch notice {
        case .notHeardYet?, .notResponding?:
            let busy = model.inboxSync.isActive
            return ScreenAction(title: busy ? "Checking…" : "Try again", isEnabled: !busy && model.connection == .connected) {
                Task { await model.retryInboxSync() }
            }
        case .stampCostTooHigh?, .depositRefused?:
            return ScreenAction(title: "Choose another relay") { navigation.open(.chooseRelay) }
        case .messageTooLarge(_, _, let peer, _)?:
            return ScreenAction(title: "Review attachment") { navigation.open(.chat(peer)) }
        case nil:
            return nil
        }
    }

    /// The action of the current problem at the bottom of the screen.
    @ViewBuilder
    private func footer(notice: RelayNotice?) -> some View {
        if let action = noticeAction(notice: notice) {
            ScreenActions(primary: action)
                .padding(.horizontal, MagHopStyle.screenInset)
                .padding(.vertical, 8)
                .background(MagHopSurface.background.opacity(0.94))
        }
    }
}

/// Choose a relay: Enter relay address, then the heard relays in the engine's order, the current
/// one marked; an empty state when none was heard.
struct ChooseRelayView: View {
    @Bindable var model: MessengerModel

    #if os(macOS)
    /// The symbol of Enter relay address: the Mac has no camera scanning.
    private static let entrySymbol = "pencil"
    /// The ways to enter an address on the Mac.
    private static let entrySubtitle = "Type or paste an address"
    #else
    /// The symbol of Enter relay address.
    private static let entrySymbol = "qrcode.viewfinder"
    /// The ways to enter an address.
    private static let entrySubtitle = "Paste an address or scan a QR code"
    #endif

    /// The screen, refreshed every 30 seconds for the relative times.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        let relays = model.heardRelays(now: now)
        let current = model.currentRelayDestination
        return SettingsContactScreen(title: "Choose a relay") {
            RowGroup {
                NavigationLink(value: MainRoute.relayAddress) {
                    CardRow(
                        systemImage: Self.entrySymbol, title: "Enter relay address",
                        subtitle: Self.entrySubtitle, showsChevron: true
                    )
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle(text: "Heard relays")
                RowGroup {
                    if relays.isEmpty {
                        EmptyStateView(
                            systemImage: "tray", title: "No relays heard yet",
                            message: "Enter a relay address or wait for an announcement."
                        )
                    } else {
                        ForEach(Array(relays.enumerated()), id: \.element.id) { index, relay in
                            if index > 0 {
                                Divider().magHopGroupDividerInsets(leading: 16)
                            }
                            NavigationLink(value: MainRoute.relayDetail(relay.destination)) {
                                RelayListRow(relay: relay, isCurrent: relay.destination == current, now: now)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !relays.isEmpty {
                    RelayHint(text: "A higher stamp cost can slow down sending.")
                }
            }
        }
    }
}

/// One heard relay: name (Current when in use), address fragment, last heard and path, then
/// the last deposit, the message limit and the stamp cost.
struct RelayListRow: View {
    let relay: RelaySummary
    let isCurrent: Bool
    let now: Date

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The three lines and the chevron.
    var body: some View {
        let heard = RelayPresentation.lastHeard(relay.heardAt, now: now)
        let path = RelayPresentation.path(relay.heardAt == nil ? nil : relay.hops)
        let deposit = RelayPresentation.listDeposit(relay.lastDeposit, now: now)
        let limit = RelayPresentation.limit(relay.transferLimit)
        let cost = RelayPresentation.stampCost(relay.stampCost)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(relay.listName)
                        .font(settingsPane ? .system(size: 13, weight: .semibold) : .headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if isCurrent {
                        Text("Current")
                            .font(settingsPane ? .system(size: 12, weight: .semibold) : .footnote.weight(.semibold))
                            .foregroundStyle(MagHopStyle.accent)
                    }
                }
                Text("\(Text(RelayPresentation.shortAddress(relay.destination)).font(settingsPane ? .system(size: 12, weight: .semibold, design: .monospaced) : .footnote.monospaced().weight(.semibold))) · \(heard) · \(path)")
                    .font(settingsPane ? .system(size: 12) : .footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(deposit) · \(limit) · Stamp \(cost)")
                    .font(settingsPane ? .system(size: 12) : .footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 16)
        .padding(.vertical, settingsPane ? 9 : 11)
        .frame(maxWidth: .infinity, minHeight: settingsPane ? MagHopStyle.settingsRowHeight : MagHopStyle.minimumTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(relay.listName)\(isCurrent ? ", current" : ""). Last heard \(heard), \(path). "
                + "Last deposit \(deposit). Message limit \(limit). Stamp cost \(cost)."
        )
        .accessibilityAddTraits(.isButton)
    }
}

/// Relay details: the full address, what the network shows of the relay, and what it accepts,
/// before anything changes.
struct RelayDetailView: View {
    @Bindable var model: MessengerModel
    let destination: Data
    let navigation: RelayNavigation
    /// The recorded relay of a delivery (`mvp-dpRelayDetail`): the facts only, without the
    /// actions that change the relay choice.
    var isReadOnly = false

    /// The screen, refreshed every 30 seconds for the relative times.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        let summary = model.relaySummary(destination)
        let isChosen = model.relayPreference.specificDestination == destination
        let isCurrent = model.currentRelayDestination == destination
        // The recorded relay keeps an empty footer: it offers no change.
        let action: ScreenAction? = if isReadOnly {
            nil
        } else if isChosen {
            ScreenAction(title: "Choose another relay") { navigation.open(.chooseRelay) }
        } else {
            ScreenAction(title: isCurrent ? "Use in Manual mode" : "Choose this relay") { navigation.open(.confirmRelay(destination)) }
        }
        return SettingsContactScreen(title: summary.trimmedName ?? "Relay details", actions: ScreenActions(primary: action)) {
            RowGroup {
                RelayAddressBlock(destination: destination)
            }
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle(text: "Network")
                RowGroup {
                    RelayFactRow(label: "Last heard", value: RelayPresentation.lastHeard(summary.heardAt, now: now))
                    Divider().magHopGroupDividerInsets(leading: 16)
                    RelayFactRow(label: "Path", value: summary.isHeard ? RelayPresentation.path(summary.hops) : "Unknown")
                    Divider().magHopGroupDividerInsets(leading: 16)
                    RelayFactRow(label: "Last successful check", value: RelayPresentation.lastCheck(summary.lastSuccessfulCheck, now: now))
                    Divider().magHopGroupDividerInsets(leading: 16)
                    RelayFactRow(label: "Last deposit", value: RelayPresentation.lastDeposit(summary.lastDeposit, now: now))
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                SectionTitle(text: "Sending")
                RowGroup {
                    RelayFactRow(label: "Message limit", value: RelayPresentation.limit(summary.transferLimit))
                    Divider().magHopGroupDividerInsets(leading: 16)
                    RelayFactRow(label: "Stamp cost", value: RelayPresentation.stampCost(summary.stampCost))
                }
                RelayHint(
                    text: "The limit includes text and attachments. A stamp is anti-spam work your device does before sending."
                        + " A higher cost takes longer."
                )
            }
        }
    }
}

/// Use this relay? or Use Automatic?: the destination in full, what strict selection means, and
/// the 24-hour collection from the previous relay, on by default, which the owner may turn off
/// before confirming. Cancel keeps the existing choice.
struct ConfirmRelayView: View {
    @Bindable var model: MessengerModel
    /// The relay to use; nil returns to Automatic.
    let destination: Data?
    let navigation: RelayNavigation

    @ViewState private var collectsPrevious = true
    @ViewState private var isSaving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The confirmation.
    var body: some View {
        let now = Date()
        let current = model.currentRelayDestination
        // Automatic may select the same relay again; it surely keeps the MagHop inbox it prefers.
        let keepsMagHopInbox = destination == nil && model.prefersMagHopInboxes && current == MagHopInbox.destination
        let changes = current != nil && current != destination && !keepsMagHopInbox
        let summary = destination.map { model.relaySummary($0) }
        let earlier = model.previousRelay(now: now)
        SettingsContactScreen(
            title: destination == nil ? "Use Automatic?" : "Use this relay?",
            message: destination == nil ? explanation(nil) : nil,
            actions: ScreenActions(
                primary: ScreenAction(title: destination == nil ? "Use Automatic" : "Use this relay", isEnabled: !isSaving) {
                    confirm(changes: changes)
                },
                secondary: ScreenAction(title: "Cancel") { dismiss() },
                secondaryIsCancel: true
            )
        ) {
            if let destination, let summary {
                RowGroup {
                    if let name = summary.trimmedName {
                        CardRow(systemImage: "tray", title: name)
                        Divider().magHopGroupDividerInsets(leading: 16)
                    }
                    RelayAddressBlock(destination: destination)
                }
            }
            if let summary {
                VStack(alignment: .leading, spacing: 8) {
                    RelayHint(text: explanation(summary))
                    if !summary.isHeard {
                        RelayHint(text: "Messages will wait if this relay is unavailable. MagHop won’t switch automatically.")
                    }
                }
            }
            if changes, let current {
                let name = model.relaySummary(current).displayName
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Previous relay")
                    RowGroup {
                        Toggle(isOn: $collectsPrevious) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Check \(name)")
                                    .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("For 24 hours after switching")
                                    .font(settingsPane ? .system(size: 12) : .subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .tint(MagHopStyle.accent)
                        .magHopGroupRowInsets(vertical: 10, minHeight: 62)
                        .accessibilityLabel("Check \(name) for 24 hours after switching")
                    }
                    RelayHint(
                        text: collectsPrevious
                            ? "Old messages stay on this relay. Its operator can see these checks."
                            : "Messages stay on the old relay. You may miss them if checks stop."
                    )
                    if let earlier, earlier.destination != current {
                        RelayHint(text: "Checking \(model.relaySummary(earlier.destination).displayName) as a previous relay will end.")
                    }
                }
            }
        }
    }

    /// What the change means.
    private func explanation(_ summary: RelaySummary?) -> String {
        guard let summary else {
            return RelayPresentation.automaticExplanation(prefersMagHopInboxes: model.prefersMagHopInboxes)
        }
        return summary.isHeard
            ? "Only this relay will hold new offline messages. If it stops responding, messages will wait."
            : "MagHop hasn’t heard this relay yet. It will look for a path after you confirm."
    }

    /// Saves the choice, which the model announces once, and returns to Offline delivery.
    private func confirm(changes: Bool) {
        guard !isSaving else { return }
        isSaving = true
        let collect = changes && collectsPrevious
        Task {
            if let destination {
                await model.chooseRelay(destination, collectPrevious: collect)
            } else {
                await model.useAutomaticRelay(collectPrevious: collect)
            }
            navigation.finish()
        }
    }
}

/// Relay address: a typed or pasted propagation address, or Scan QR code. The entry is checked
/// on Review relay; a wrong one shows why below the field and changes nothing.
struct RelayAddressView: View {
    @Bindable var model: MessengerModel
    let navigation: RelayNavigation

    @ViewState private var text = ""
    @ViewState private var error: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The field, Paste address and Scan QR code, and Review relay. The Mac has no camera
    /// scanning; its Settings pane has Paste address under the field.
    var body: some View {
        SettingsContactScreen(
            title: "Relay address",
            message: "Enter the relay’s LXMF propagation address. Contact and server addresses won’t work.",
            actions: ScreenActions(
                primary: ScreenAction(
                    title: "Review relay",
                    isEnabled: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && error == nil,
                    isDefault: true, action: review
                ),
                secondary: settingsPane ? ScreenAction(title: "Cancel") { dismiss() } : nil,
                secondaryIsCancel: true
            )
        ) {
            #if os(macOS)
            if settingsPane {
                paneField
            } else {
                field
                entryRows
            }
            #else
            field
            entryRows
            #endif
            RelayHint(text: "You’ll review the address before changing your relay.")
        }
    }

    #if os(macOS)
    /// The Mac pane's one-line field, the reason an entry was refused, and Paste address.
    private var paneField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Relay address", text: $text, prompt: Text("32 hexadecimal digits"))
                .autocorrectionDisabled()
                .focused($focused)
                .environment(\.layoutDirection, .leftToRight)
                .onChange(of: text) { error = nil }
                .macSettingsPaneTextField(isInvalid: error != nil)
                .fontDesign(.monospaced)
                .accessibilityLabel("Relay address")
                .accessibilityHint(error ?? "32 hexadecimal digits")
            if let error {
                SettingsPaneError(text: error)
            }
            Button("Paste address", action: paste)
                .buttonStyle(.macPanel(.link))
        }
        .onAppear { focused = true }
    }
    #endif

    /// Paste address, and Scan QR code where there is a camera.
    private var entryRows: some View {
        RowGroup {
            Button(action: paste) {
                CardRow(systemImage: "doc.on.doc", title: "Paste address", showsChevron: true)
            }
            .buttonStyle(.plain)
            #if os(iOS)
            Divider().padding(.leading, 56)
            NavigationLink(value: MainRoute.scanRelay) {
                CardRow(systemImage: "qrcode.viewfinder", title: "Scan QR code", showsChevron: true)
            }
            .buttonStyle(.plain)
            #endif
        }
    }

    /// The label, the monospaced field, and the reason an entry was refused.
    private var field: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Relay address")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityHidden(true)
            TextField("Relay address", text: $text, prompt: Text("32 hexadecimal digits"), axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .lineLimit(2 ... 4)
                .autocorrectionDisabled()
                .relayAddressKeyboard()
                .focused($focused)
                .environment(\.layoutDirection, .leftToRight)
                .onChange(of: text) { _, newValue in
                    error = nil
                    // The field wraps, so Return inserts a line break: treat it as Review.
                    guard newValue.contains(where: \.isNewline) else { return }
                    text = newValue.filter { !$0.isNewline }
                    review()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(error == nil ? Color.secondary.opacity(0.18) : MagHopStyle.error, lineWidth: 1)
                }
                .accessibilityLabel("Relay address")
                .accessibilityHint(error ?? "32 hexadecimal digits")
            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(MagHopStyle.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 4)
            }
        }
    }

    /// Reads the clipboard, only on this request.
    private func paste() {
        // The shared reader, so Paste address also works on the Mac (audit 13).
        if let pasted = Clipboard.pastedText() {
            text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Checks the entry: a known relay opens its details, an unknown one the confirmation; a
    /// wrong entry shows and announces why.
    private func review() {
        switch model.checkRelayAddress(text) {
        case .empty:
            return
        case .invalid(let reason):
            error = reason
            AccessibilityNotification.Announcement(reason).post()
        case .valid(let destination):
            focused = false
            if model.relaySummary(destination).isHeard {
                navigation.open(.relayDetail(destination))
            } else {
                navigation.open(.confirmRelay(destination))
            }
        }
    }
}

/// Scan relay code: the camera, asked for only here. A propagation address opens its details
/// or the confirmation; anything else shows why and keeps scanning.
struct RelayScanView: View {
    @Bindable var model: MessengerModel
    let navigation: RelayNavigation

    @ViewState private var access = CameraAccess.current
    @ViewState private var notice: String?
    @ViewState private var lastPayload: String?
    @ViewState private var found = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    /// The scanner, or why it cannot run.
    var body: some View {
        Group {
            switch access {
            case .undetermined, .granted:
                scanner
            case .denied:
                ContactScreen(
                    title: "Camera access is off",
                    message: "Allow camera access in iOS Settings to scan a relay’s QR code.",
                    hero: "qrcode.viewfinder"
                ) {
                    EmptyView()
                } footer: {
                    MagHopPrimaryButton(title: "Open Settings", action: openSettings)
                    enterInstead
                }
            case .unavailable:
                ContactScreen(
                    title: "Camera not available",
                    message: "This device cannot scan QR codes. Enter the relay’s address instead.",
                    hero: "qrcode.viewfinder",
                    barTitle: "Scan relay code"
                ) {
                    EmptyView()
                } footer: {
                    enterInstead
                }
            }
        }
        .task {
            access = await CameraAccess.request()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, access != .undetermined {
                access = CameraAccess.current
            }
        }
        .onAppear {
            found = false
        }
    }

    /// The viewfinder with the notice of an unusable code.
    private var scanner: some View {
        ContactScreen(title: "Scan relay code", message: "Place the relay’s QR code inside the frame.") {
            ZStack {
                LinearGradient(colors: [Color(white: 0.45), Color(white: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                #if os(iOS)
                if access == .granted {
                    QRScannerView(isActive: access == .granted && !found && scenePhase == .active) { payload in
                        handle(payload)
                    }
                }
                #endif
                ViewfinderCorners()
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
                    .padding(52)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Camera viewfinder")
            RelayHint(text: "Use the relay’s propagation address. A personal contact code won’t work.")
            if let notice {
                ContactCallout(systemImage: "exclamationmark.triangle", text: notice)
            }
        } footer: {
            enterInstead
        }
    }

    /// Enter address instead: back to the field.
    private var enterInstead: some View {
        Button {
            dismiss()
        } label: {
            QuietButtonLabel(title: "Enter address instead")
        }
        .buttonStyle(.plain)
    }

    /// Checks a scanned code the same way as a typed address; never selects a relay by itself.
    private func handle(_ payload: String) {
        guard !found else { return }
        let address = MessengerModel.relayAddress(inScannedPayload: payload) ?? ""
        switch model.checkRelayAddress(address) {
        case .valid(let destination):
            found = true
            notice = nil
            AccessibilityNotification.Announcement("Relay address found.").post()
            navigation.open(model.relaySummary(destination).isHeard ? .relayDetail(destination) : .confirmRelay(destination))
        case .invalid(let reason):
            show(reason, for: payload)
        case .empty:
            show("This code does not contain a relay address. Try another code.", for: payload)
        }
    }

    /// Shows and announces a notice once per code.
    private func show(_ text: String, for payload: String) {
        guard payload != lastPayload else { return }
        lastPayload = payload
        notice = text
        AccessibilityNotification.Announcement(text).post()
    }

    /// Opens the app's page in iOS Settings.
    private func openSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
        #endif
    }
}

/// Stop checking the previous relay?: its address, what stays there, and that the current
/// choice does not change.
struct StopPreviousRelayView: View {
    @Bindable var model: MessengerModel
    let navigation: RelayNavigation

    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The confirmation.
    var body: some View {
        let previous = model.previousRelay(now: Date())
        let name = previous.map { model.relaySummary($0.destination).displayName } ?? "the previous relay"
        let current = model.currentRelayDestination.map { model.relaySummary($0).displayName }
        SettingsContactScreen(
            title: "Stop checking \(name)?",
            actions: ScreenActions(
                primary: ScreenAction(title: "Stop checking") {
                    Task {
                        await model.stopPreviousRelayCollection()
                        AccessibilityNotification.Announcement("Stopped checking \(name).").post()
                        navigation.finish()
                    }
                },
                secondary: ScreenAction(title: "Keep checking") { dismiss() },
                secondaryIsCancel: true
            )
        ) {
            if let previous {
                RowGroup {
                    RelayAddressBlock(destination: previous.destination)
                }
            }
            RelayHint(text: "Messages already there won’t move. You may miss messages you haven’t collected yet.")
            let outcome = current.map { "\($0) will stay your current relay." } ?? "Your relay selection won’t change."
            if settingsPane {
                CalloutBox(systemImage: "tray", text: outcome)
            } else {
                ContactCallout(systemImage: "tray", text: outcome)
            }
        }
    }
}

// MARK: - Components

/// The full relay address: "Relay address" and all 32 digits, wrapped in groups of four, as one
/// Copy action of exactly 32 characters. VoiceOver spells the digits in groups of four.
struct RelayAddressBlock: View {
    let destination: Data

    @ViewState private var copied = false
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The label, the copy symbol and the address.
    var body: some View {
        let full = destination.hex
        Button {
            copy(full)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(copied ? "Copied to clipboard" : "Relay address")
                        .font(settingsPane ? .system(size: 12, weight: .semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(copied ? MagHopStyle.connected : .secondary)
                    Spacer(minLength: 8)
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: settingsPane ? 13 : 16))
                        .foregroundStyle(MagHopStyle.accent)
                }
                Text(AddressCard.wrappable(full))
                    .font(settingsPane ? .system(size: 13, weight: .semibold, design: .monospaced) : .body.monospaced().weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 300, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 16)
            .padding(.vertical, settingsPane ? 9 : 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Relay address, \(RelayPresentation.spokenAddress(destination))")
        .accessibilityValue(copied ? "Copied" : "")
        .accessibilityHint("Copies the address")
        .accessibilityAddTraits(.isButton)
    }

    /// Copies the 32 characters, then shows and announces the confirmation.
    private func copy(_ full: String) {
        guard Clipboard.copy(full) else {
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

/// A label and its value on one line, stacked at accessibility sizes.
struct RelayFactRow: View {
    let label: String
    let value: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The label and the value.
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(label)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(settingsPane ? .system(size: 13) : .subheadline)
        .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 16)
        .padding(.vertical, settingsPane ? 7 : 11)
        .frame(maxWidth: .infinity, minHeight: settingsPane ? MagHopStyle.settingsRowHeight : MagHopStyle.minimumTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Off, Automatic or Manual: the title, an optional subtitle, and a check mark when selected, or
/// a chevron when it opens the relay list.
struct RelayModeRow: View {
    let title: String
    let subtitle: String?
    let isSelected: Bool
    let opensStep: Bool

    /// The text and the trailing mark.
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isSelected ? AnyShapeStyle(MagHopStyle.accent) : AnyShapeStyle(.primary))
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if isSelected || opensStep {
                Image(systemName: isSelected ? "checkmark" : "chevron.right")
                    .font(isSelected ? .body.weight(.semibold) : .footnote.weight(.semibold))
                    .foregroundStyle(isSelected ? AnyShapeStyle(MagHopStyle.accent) : AnyShapeStyle(HierarchicalShapeStyle.tertiary))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The amber notice of a chosen relay's problem; the clock for a relay not heard yet.
struct RelayNoticeCallout: View {
    let notice: RelayNotice
    let now: Date

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The symbol, the title and the explanation.
    var body: some View {
        let waiting: Bool
        if case .notHeardYet = notice { waiting = true } else { waiting = false }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: waiting ? "clock" : "exclamationmark.triangle")
                .foregroundStyle(MagHopTone.warningText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.title)
                    .font(settingsPane ? .system(size: 13, weight: .semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(MagHopTone.warningText)
                Text(notice.detail(now: now))
                    .font(settingsPane ? .system(size: 13) : .subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(MagHopTone.warningFill, in: RoundedRectangle(cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A quiet explanation under a group.
struct RelayHint: View {
    let text: String

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The text, the grid's note in a Mac Settings pane.
    var body: some View {
        Text(text)
            .font(settingsPane ? .system(size: MagHopStyle.settingsNoteSize) : .footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

/// What the relay operator can see.
struct RelayPrivacyNote: View {
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The lock and the text.
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "lock")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(RelayPresentation.privacy)
                .font(settingsPane ? .system(size: MagHopStyle.settingsNoteSize) : .footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

private extension String {
    /// The text with its first letter in lower case ("Tomorrow at 09:41" → "tomorrow at 09:41").
    var lowercasedFirst: String {
        prefix(1).lowercased() + dropFirst()
    }
}

private extension View {
    /// An ASCII keyboard without capitalization, for hexadecimal entry on iOS.
    @ViewBuilder
    func relayAddressKeyboard() -> some View {
        #if os(iOS)
        self
            .keyboardType(.asciiCapable)
            .textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}

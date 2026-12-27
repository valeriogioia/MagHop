// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The App Lock row at the top of Settings → Privacy (`lkPrivacy`): Off, PIN or PIN & Face ID.
struct AppLockPrivacyRow: View {
    @Environment(AppLockController.self) private var lock: AppLockController?

    /// The row with its current value.
    var body: some View {
        CardRow(systemImage: "lock", title: "App Lock", showsChevron: true, value: (lock?.mode ?? .off).label)
    }
}

/// Settings → Privacy → App Lock (`mvp-lock-setup`, `mvp-lock-settings`, `mvp-lock-face`):
/// the introduction while it is off, else the unlock options, Change PIN, Lock now, When you
/// switch apps (a read-only explanation of the cover) and Turn off App Lock. Notification
/// previews are a separate choice that App Lock never changes. Use Face ID, Lock after, Change PIN and Turn off first ask
/// for the current PIN; Turn off then asks for a separate confirmation.
struct AppLockSettingsView: View {
    /// The PIN flows.
    enum Flow: String, Identifiable, Hashable {
        /// Create PIN, Confirm PIN.
        case create
        /// Enter current PIN, Enter new PIN, Confirm PIN.
        case change
        /// Enter current PIN, Lock after.
        case timing
        /// Enter current PIN, then Face ID on (system prompt) or off.
        case toggleBiometrics
        /// Enter current PIN, then the Turn off App Lock? confirmation.
        case turnOff

        /// The stable identity of the flow.
        var id: String { rawValue }
    }

    @Environment(AppLockController.self) private var lock
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.magHopSettingsRowSymbols) private var settingsRowSymbols
    @ViewState private var flow: Flow?
    @ViewState private var confirmsTurnOff = false
    /// Whether the last Face ID opt-in found Face ID unavailable.
    @ViewState private var biometricsUnavailable = false
    /// The step the first flow opens at, for screenshots (Lock after without the PIN).
    private let initialStep: AppLockFlowView.Step?

    /// Creates the screen; `initialFlow` opens a PIN flow at once, at `initialStep` if given
    /// (screenshots).
    init(initialFlow: Flow? = nil, initialStep: AppLockFlowView.Step? = nil) {
        _flow = ViewState(initialValue: initialFlow)
        self.initialStep = initialFlow == nil ? nil : initialStep
    }

    /// The introduction or the settings.
    var body: some View {
        Group {
            #if os(macOS)
            if settingsPane {
                paneBody
            } else if lock.isEnabled {
                settings
            } else {
                introduction
            }
            #else
            if lock.isEnabled {
                settings
            } else {
                introduction
            }
            #endif
        }
        .standsAboveFold()
        .magHopNavigationTitle()
        .navigationDestination(item: $flow) { flow in
            AppLockFlowView(lock: lock, flow: flow, initialStep: initialStep, finish: { finish(flow) })
                .clearOfDuoFold(.split)
        }
        .alert("Turn off App Lock?", isPresented: turnOffAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Turn Off", role: .destructive, action: turnOff)
        } message: {
            Text("Anyone using this device will be able to open MagHop without a PIN\(lock.biometry == .none ? "" : " or \(lock.biometry.name)").")
        }
        #if os(macOS)
        .sheet(isPresented: turnOffPanel) {
            MacTurnOffAppLockSheet(turnOff: turnOff) { confirmsTurnOff = false }
        }
        #endif
        .onAppear { lock.refreshBiometrics() }
    }

    /// Whether the system alert asks Turn off App Lock?: everywhere but a Mac Settings pane,
    /// which asks in a Mac panel instead.
    private var turnOffAlert: Binding<Bool> {
        #if os(macOS)
        if settingsPane { return .constant(false) }
        #endif
        return $confirmsTurnOff
    }

    #if os(macOS)
    /// Whether the Mac panel asks Turn off App Lock? (`turnOff` panel of the `appLock` board).
    private var turnOffPanel: Binding<Bool> {
        settingsPane ? $confirmsTurnOff : .constant(false)
    }
    #endif

    /// Turns App Lock off after the confirmation and announces it.
    private func turnOff() {
        if lock.disable() {
            AccessibilityNotification.Announcement("App Lock is off.").post()
        }
    }

    /// App Lock off (`lkOff`).
    private var introduction: some View {
        ScrollView {
            VStack(spacing: MagHopStyle.groupGap) {
                VStack(spacing: 10) {
                    MagHopMark()
                        .frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                    Text("App Lock")
                        .magHopLargeTitle()
                        .accessibilityAddTraits(.isHeader)
                    Text("Keep your conversations private with a 6-digit PIN on this device.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 32)
                if lock.offersBiometrics {
                    RowGroup {
                        CardRow(systemImage: lock.biometry.systemImage, title: "Optional \(lock.biometry.name)", subtitle: "Set up a PIN first.")
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "When you switch apps")
                    RowGroup {
                        AppSwitcherExplanation(text: "With App Lock on, the app switcher shows only the MagHop logo. Your chats stay hidden.")
                    }
                    hint("Your app PIN is separate from your backup password. You can’t reset a forgotten PIN.")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            MagHopPrimaryButton(title: "Turn on App Lock") { flow = .create }
                .padding(.horizontal, MagHopStyle.screenInset)
                .padding(.vertical, 8)
        }
    }

    /// App Lock on (`lkPin`, `lkOn`, `lkDenied`).
    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("App Lock")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Unlock options")
                    RowGroup {
                        if lock.offersBiometrics {
                            biometricsRow
                            Divider().padding(.leading, 56)
                        }
                        Button {
                            flow = .timing
                        } label: {
                            CardRow(systemImage: "clock", title: "Lock after", showsChevron: true, value: lock.gracePeriod.label)
                        }
                        .buttonStyle(.plain)
                    }
                    if lock.biometricAvailability == .denied {
                        hint("\(lock.biometry.name) access is off. Allow it in \(SystemSettingsLink.settingsName), then turn on Use \(lock.biometry.name) here.")
                        Button(SystemSettingsLink.buttonTitle, action: openSystemSettings)
                            .font(.headline)
                            .foregroundStyle(MagHopThemedStyle.accent)
                            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                            .buttonStyle(.plain)
                    } else if biometricsUnavailable {
                        hint("\(lock.biometry.name) is unavailable. Use your PIN.")
                    } else if lock.offersBiometrics {
                        hint("Your PIN is always available if \(lock.biometry.name) can’t be used.")
                    }
                }
                RowGroup {
                    Button {
                        flow = .change
                    } label: {
                        CardRow(systemImage: "key", title: "Change PIN", showsChevron: true)
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 56)
                    Button {
                        lock.lockNow()
                    } label: {
                        CardRow(systemImage: "lock", title: "Lock now", showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "When you switch apps")
                    RowGroup {
                        AppSwitcherExplanation(text: "The app switcher shows only the MagHop logo as soon as you leave. Your chats stay hidden, even during the lock delay.")
                    }
                }
                RowGroup {
                    Button {
                        flow = .turnOff
                    } label: {
                        Text("Turn off App Lock")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(MagHopStyle.error)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }

    #if os(macOS)
    /// The Mac Settings pane (`appLock` board): the lock symbol with what App Lock does, then
    /// Turn on App Lock… while it is off; else the unlock options (Use Touch ID and Lock after,
    /// both behind the current PIN), Change PIN… and Turn off App Lock…, and Lock now. The
    /// notification previews note ends both states.
    private var paneBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("App Lock")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                MacSettingsHero(
                    systemImage: "lock",
                    title: "App Lock",
                    subtitle: lock.isEnabled
                        ? "Require your PIN when you return to MagHop."
                        : "Protect your conversations with a six-digit PIN."
                )
                if lock.isEnabled {
                    paneEnabledSections
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        RowGroup {
                            Button {
                                flow = .create
                            } label: {
                                CardRow(systemImage: nil, title: "Turn on App Lock…", showsChevron: true)
                            }
                            .buttonStyle(.plain)
                        }
                        Text(lock.offersBiometrics
                            ? "Keep your PIN safe. You can’t reset it. You can also use \(lock.biometry.name) once you have a PIN."
                            : "Keep your PIN safe. You can’t reset it.")
                            .magHopSettingsNote()
                            .padding(.top, 4)
                        previewsNote
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }

    /// The Mac pane's sections while App Lock is on.
    @ViewBuilder
    private var paneEnabledSections: some View {
        VStack(alignment: .leading, spacing: 10) {
            RowGroup {
                if lock.offersBiometrics {
                    biometricsRow
                    Divider().magHopGroupDividerInsets(leading: 16)
                }
                Button {
                    flow = .timing
                } label: {
                    CardRow(systemImage: nil, title: "Lock after", showsChevron: true, value: lock.gracePeriod.label)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Asks for your PIN first")
            }
            if lock.biometricAvailability == .denied {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(lock.biometry.name) access is off. Allow it in \(SystemSettingsLink.settingsName), then turn on Use \(lock.biometry.name) here.")
                        .magHopSettingsNote()
                    Spacer(minLength: 0)
                    Button(SystemSettingsLink.buttonTitle, action: openSystemSettings)
                        .buttonStyle(.macPanel(.link))
                }
                .padding(.top, 4)
            } else if biometricsUnavailable {
                Text("\(lock.biometry.name) is unavailable. Use your PIN.")
                    .magHopSettingsNote()
                    .padding(.top, 4)
            }
            Text("When you switch apps, MagHop hides your chats immediately, even during the delay.")
                .magHopSettingsNote()
                .padding(.top, 4)
        }
        VStack(alignment: .leading, spacing: 10) {
            RowGroup {
                Button {
                    flow = .change
                } label: {
                    CardRow(systemImage: nil, title: "Change PIN…", showsChevron: true)
                }
                .buttonStyle(.plain)
                Divider().magHopGroupDividerInsets(leading: 16)
                Button {
                    flow = .turnOff
                } label: {
                    CardRow(systemImage: nil, title: "Turn off App Lock…", showsChevron: true)
                }
                .buttonStyle(.plain)
            }
            HStack {
                Spacer(minLength: 0)
                Button("Lock now") { lock.lockNow() }
                    .buttonStyle(.macPanel(.main))
            }
            .padding(.top, 10)
            previewsNote
        }
    }

    /// Notification previews are a separate choice, the last note of the Mac pane.
    private var previewsNote: some View {
        Text("You can set notification previews separately in Notifications.")
            .magHopSettingsNote()
    }
    #endif

    /// Use Face ID: a switch that asks for the current PIN before any change.
    private var biometricsRow: some View {
        Toggle(isOn: Binding(
            get: { lock.mode != .pin && lock.mode != .off },
            set: { _ in
                // With access denied the switch stays off: the hint offers Open Settings.
                guard lock.biometricAvailability != .denied else { return }
                flow = .toggleBiometrics
            }
        )) {
            HStack(spacing: 14) {
                // A Mac preference pane's rows drop their symbols (`appLock` board).
                if !settingsPane || settingsRowSymbols {
                    Image(systemName: lock.biometry.systemImage)
                        .font(.system(size: 18))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                }
                Text("Use \(lock.biometry.name)")
                    .font(.body.weight(.semibold))
            }
        }
        .magHopSwitch()
        .magHopGroupRowInsets(vertical: 10, minHeight: 58)
    }

    /// A footnote under a group.
    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What happens when a flow finished: the flow is closed first.
    private func finish(_ finished: Flow) {
        flow = nil
        switch finished {
        case .create:
            // Notification previews stay as chosen: App Lock never changes them.
            AccessibilityNotification.Announcement("App Lock is on.").post()
        case .change:
            AccessibilityNotification.Announcement("PIN changed.").post()
        case .timing:
            break
        case .toggleBiometrics:
            if lock.mode != .pin {
                lock.disableBiometrics()
                biometricsUnavailable = false
            } else {
                Task {
                    let outcome = await lock.enableBiometrics()
                    biometricsUnavailable = outcome == .unavailable || outcome == .failed
                }
            }
        case .turnOff:
            confirmsTurnOff = true
        }
    }

    /// Opens the app's page in the Settings app, after a known Face ID denial.
    private func openSystemSettings() {
        SystemSettingsLink.biometrics.open()
    }
}

#if os(macOS)
/// Turn off App Lock? on the Mac (`turnOff` panel of the `appLock` board in
/// design/macos/prefs.js): who could open the chats, then Cancel and the destructive Turn Off.
/// Esc cancels and Return never confirms. It shows after the current PIN was verified.
struct MacTurnOffAppLockSheet: View {
    /// Turns App Lock off.
    let turnOff: () -> Void
    /// Closes the sheet.
    let close: () -> Void

    /// The title, the message and the actions.
    var body: some View {
        MacSettingsPanel(title: "Turn off App Lock?") {
            MacSettingsPanelNote(text: "Anyone using this account on this Mac will be able to open your chats.")
        } actions: {
            Button("Cancel", action: close)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button("Turn Off", role: .destructive) {
                close()
                turnOff()
            }
            .buttonStyle(.macPanel(.danger))
        }
    }
}
#endif

/// The PIN flows of App Lock, pushed from its settings (`lkCreate`, `lkConfirm`, `lkMismatch`,
/// `lkVerify`, `lkNew`, `lkDelay`): six digits including leading zeros, submitted on the sixth.
/// A mismatch clears only the confirmation; the old PIN stays until the new one is confirmed.
/// The current PIN shares the attempt budget of the lock screen. Back discards the entries.
struct AppLockFlowView: View {
    /// The steps of the flows.
    enum Step: Equatable {
        case current
        case choose
        case confirm
        case delay
        case forgot
    }

    let lock: AppLockController
    let flow: AppLockSettingsView.Flow
    /// Closes the flow and applies its outcome.
    let finish: () -> Void

    @ViewState private var step: Step
    @ViewState private var newPIN = ""
    @ViewState private var entry = ""
    @ViewState private var mismatch = false
    @ViewState private var saveFailed = false
    @ViewState private var isSaving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// Creates the flow at its first step, or at `initialStep` (screenshots).
    init(lock: AppLockController, flow: AppLockSettingsView.Flow, initialStep: Step? = nil, finish: @escaping () -> Void) {
        self.lock = lock
        self.flow = flow
        self.finish = finish
        _step = ViewState(initialValue: initialStep ?? (flow == .create ? .choose : .current))
    }

    /// The current step with the back button: the round one of the Mac Settings pane, else the
    /// toolbar's. Forgot PIN? has its own.
    var body: some View {
        content
            // The flow's own Back steps through the PIN entries.
            .environment(\.magHopSettingsPushed, false)
            .magHopNavigationTitle()
            .navigationBarBackButtonHiddenOnIOS()
            #if os(macOS)
            .macSettingsBackRow(action: back, shows: step != .forgot)
            #endif
            .toolbar {
                if step != .forgot && !settingsPane {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(action: back) {
                            Image(systemName: "chevron.left")
                                .foregroundStyle(.primary)
                        }
                        .backArrowTint()
                        .accessibilityLabel("Back")
                    }
                }
            }
    }

    /// The screen of the current step.
    @ViewBuilder
    private var content: some View {
        switch step {
        case .current:
            AppLockPINChallenge(
                lock: lock,
                leading: .lock,
                title: "Enter current PIN",
                message: "Verify your PIN to change App Lock settings.",
                forgot: { step = .forgot },
                check: { await lock.check(pin: $0) },
                onSuccess: verified
            )
        case .choose:
            AppLockPINScreen(
                leading: .lock,
                title: flow == .change ? "Enter new PIN" : "Create PIN",
                message: flow == .change ? "Choose a new 6-digit PIN." : "Choose 6 digits to unlock MagHop on this device.",
                entry: $entry,
                onComplete: choose
            )
        case .confirm:
            AppLockPINScreen(
                leading: .lock,
                title: "Confirm PIN",
                message: "Enter the same 6 digits again.",
                error: mismatch ? "PINs don’t match. Try again." : saveFailed ? "The PIN couldn’t be saved. Try again." : nil,
                entry: $entry,
                isDisabled: isSaving,
                onComplete: confirm
            )
        case .delay:
            AppLockDelayView(selection: lock.gracePeriod) { period in
                lock.setGracePeriod(period)
                finish()
            }
            .standsAboveFold()
        case .forgot:
            AppLockForgotView(
                lock: lock,
                back: { step = .current },
                tryAgain: { step = .current },
                recover: {
                    Task {
                        if await lock.unlockWithBiometrics(then: .backUpIdentity) == .success {
                            dismiss()
                        }
                    }
                }
            )
                .standsAboveFold()
        }
    }

    /// Back: from Confirm PIN to the new PIN, else out of the flow, discarding every entry.
    private func back() {
        entry = ""
        mismatch = false
        if step == .confirm {
            newPIN = ""
            step = .choose
        } else {
            newPIN = ""
            dismiss()
        }
    }

    /// The current PIN was right: goes on to the step of the flow.
    private func verified() {
        switch flow {
        case .change:
            step = .choose
        case .timing:
            step = .delay
        case .create, .toggleBiometrics, .turnOff:
            finish()
        }
    }

    /// Keeps the new PIN and asks for it again.
    private func choose(_ pin: String) {
        newPIN = pin
        entry = ""
        mismatch = false
        saveFailed = false
        step = .confirm
    }

    /// Saves the PIN when both entries match; a mismatch clears only the confirmation.
    private func confirm(_ pin: String) {
        guard !isSaving else { return }
        entry = ""
        guard pin == newPIN else {
            mismatch = true
            AccessibilityNotification.Announcement("PINs don’t match. Try again.").post()
            return
        }
        mismatch = false
        isSaving = true
        Task {
            let saved = flow == .change ? await lock.changePIN(to: newPIN) : await lock.enable(pin: newPIN)
            isSaving = false
            guard saved else {
                saveFailed = true
                return
            }
            newPIN = ""
            finish()
        }
    }
}

/// Lock after (`lkDelay`): Immediately by default, or 1, 5 or 15 minutes.
struct AppLockDelayView: View {
    let selection: AppLockGracePeriod
    let choose: (AppLockGracePeriod) -> Void

    @Environment(\.magHopSettingsPane) private var settingsPane

    #if os(macOS)
    /// What the delay leaves out, as the Mac board words it.
    private static let note = "When you switch apps, MagHop hides your chats immediately, even during the delay. Restarting always locks the app."
    #else
    /// What the delay leaves out.
    private static let note = "Your chats disappear from the app switcher immediately. This timer controls when you need to unlock again. Restarting always locks the app."
    #endif

    /// The title, the four choices and the note, on the grid of a Mac Settings pane there.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Lock after")
                        .magHopLargeTitle()
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose how long MagHop can stay unlocked in the background.")
                        .font(settingsPane ? .system(size: MagHopStyle.settingsNoteSize) : .body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 7) {
                    RowGroup {
                        ForEach(Array(AppLockGracePeriod.allCases.enumerated()), id: \.element) { index, period in
                            if index > 0 {
                                Divider().magHopGroupDividerInsets(leading: 16)
                            }
                            Button {
                                choose(period)
                            } label: {
                                HStack {
                                    Text(period.label)
                                        .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if period == selection {
                                        Image(systemName: "checkmark")
                                            .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
                                            .foregroundStyle(MagHopThemedStyle.accent)
                                    }
                                }
                                .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 16)
                                .frame(minHeight: settingsPane ? MagHopStyle.settingsRowHeight : 52)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(period == selection ? [.isSelected] : [])
                        }
                    }
                    Text(Self.note)
                        .font(settingsPane ? .system(size: MagHopStyle.settingsNoteSize) : .subheadline)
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
    }
}

/// When you switch apps (`lkOn`, `lkOff`): a read-only explanation of the cover, with a
/// miniature app switcher card that shows the stationary mark of the active theme, as the real
/// cover does. No switch and no chevron.
struct AppSwitcherExplanation: View {
    let text: String

    /// The miniature card and the text.
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            AppSwitcherMiniature()
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}

/// The miniature app switcher (`lk-switch-stack`): two tilted cards behind a front card that
/// holds only the stationary mark, on the opaque canvas of the cover.
struct AppSwitcherMiniature: View {
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The three cards.
    var body: some View {
        ZStack {
            backCard.rotationEffect(.degrees(-8)).offset(x: -9)
            backCard.rotationEffect(.degrees(8)).offset(x: 9)
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(MagHopSurface.background)
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                }
                .overlay {
                    MagHopMark()
                        .padding(8)
                }
                .frame(width: 55, height: 88)
                .shadow(color: .black.opacity(0.11), radius: 3, y: 2)
        }
        .frame(width: 78, height: 91)
    }

    /// A card of another app behind the cover.
    private var backCard: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(theme.palette(for: scheme).softAccent)
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
            }
            .frame(width: 58, height: 76)
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The lock screen (`mvp-lock-face`, `mvp-lock-access` and `mvp-lock-recovery` boards): with
/// Face ID on, MagHop is locked and the system prompt once per locked entry; on cancel or when
/// Face ID can't run, the keypad. Wrong PINs share the persisted wait of `AppLockAttempts`.
/// Forgot PIN? explains that the PIN can't be reset and offers Erase local data… behind a
/// separate confirmation.
struct AppLockScreen: View {
    /// What the lock screen shows.
    enum Mode: Equatable {
        /// MagHop is locked, with Unlock with Face ID and Use PIN (`lkFace`, `lkScan`).
        case biometric
        /// The keypad (`lkUnlock`); `unavailable` says Face ID can't run (`lkFallback`).
        case pin(unavailable: Bool)
        /// Forgot your PIN? (`lkForgot`, `lkNoAccess`).
        case forgot
        /// Local data erased (`lkErased`).
        case erased

        /// The mode a screenshot state starts in, if it starts on the lock screen.
        init?(screenshot: AppLockEnvironment.Screenshot) {
            switch screenshot {
            case .locked: self = .biometric
            case .pin, .delayed: self = .pin(unavailable: false)
            case .unavailable: self = .pin(unavailable: true)
            case .forgot, .erase: self = .forgot
            default: return nil
            }
        }
    }

    let lock: AppLockController
    /// Whether the Face ID prompt opens by itself on a locked entry.
    let promptsAtOnce: Bool

    @ViewState private var mode: Mode

    /// Creates the lock screen, on Face ID when it is on, else on the keypad.
    init(lock: AppLockController, initialMode: Mode? = nil, promptsAtOnce: Bool = true) {
        self.lock = lock
        self.promptsAtOnce = promptsAtOnce
        _mode = ViewState(initialValue: initialMode ?? Self.entryMode(lock))
    }

    /// The mode of a locked entry: Face ID when it is on and can run, else the keypad, which
    /// says Face ID is unavailable when it is on but can't run.
    private static func entryMode(_ lock: AppLockController) -> Mode {
        if lock.unlocksWithBiometrics {
            return .biometric
        }
        return .pin(unavailable: lock.record?.usesBiometrics == true)
    }

    /// The screen of the current mode.
    var body: some View {
        Group {
            if lock.hasErasedLocalData {
                erasedStep
                    .standsAboveFold()
            } else {
                switch mode {
                case .biometric:
                    biometricStep
                        .standsAboveFold()
                case .pin(let unavailable):
                    AppLockPINChallenge(
                        lock: lock,
                        leading: .mark,
                        title: "Enter PIN",
                        message: unavailable ? unavailableText : "Use your 6-digit app PIN.",
                        showsBiometricLink: !unavailable && lock.unlocksWithBiometrics,
                        useBiometrics: { promptBiometrics() },
                        forgot: { mode = .forgot },
                        check: { await lock.unlock(pin: $0) },
                        onSuccess: {}
                    )
                case .forgot:
                    AppLockForgotView(
                        lock: lock,
                        back: { mode = .pin(unavailable: false) },
                        tryAgain: { mode = .pin(unavailable: false) },
                        recover: {
                            Task {
                                let outcome = await lock.unlockWithBiometrics(then: .backUpIdentity)
                                if outcome == .unavailable || outcome == .denied {
                                    mode = .pin(unavailable: true)
                                }
                            }
                        }
                    )
                        .standsAboveFold()
                case .erased:
                    erasedStep
                        .standsAboveFold()
                }
            }
        }
        // The lock screen lives in its own window, outside the SwiftUI scene, where the
        // `scenePhase` environment value never changes: the controller carries the phase.
        .task(id: lock.lockEntry) {
            await promptOnEntry()
        }
        .onChange(of: lock.isSceneActive) { _, active in
            guard active else { return }
            Task { await promptOnEntry() }
        }
    }

    /// MagHop is locked (`lkFace`), or the scan in progress (`lkScan`).
    private var biometricStep: some View {
        let scanning = lock.isAuthenticatingWithBiometrics
        var primary: (title: String, action: () -> Void)?
        if !scanning {
            primary = (title: "Unlock with \(lock.biometry.name)", action: { promptBiometrics() })
        }
        let usePIN: (title: String, action: () -> Void) = (title: "Use PIN", action: { mode = .pin(unavailable: false) })
        return AppLockCenteredScreen(primary: primary, secondary: usePIN) {
            MagHopMark()
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)
            Text("MagHop is locked")
                .magHopLargeTitle()
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if scanning {
                VStack(spacing: 8) {
                    Image(systemName: lock.biometry.systemImage)
                        .font(.system(size: 44, weight: .light))
                    Text(lock.biometry.name)
                        .font(.headline)
                }
                .foregroundStyle(MagHopThemedStyle.accent)
                .padding(.top, 24)
                .accessibilityElement(children: .combine)
            } else {
                Text("Unlock to continue.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// Local data erased (`lkErased`), with Set up MagHop.
    private var erasedStep: some View {
        StepScreen(
            title: "Local data erased",
            message: "Set up a new identity or restore one from a backup.",
            actionTitle: "Set up MagHop",
            actionEnabled: true,
            leading: .result("checkmark", MagHopStyle.connected),
            action: { lock.finishErasure() }
        ) {
            EmptyView()
        }
    }

    /// "Touch ID is unavailable. Use your PIN." with the device's biometry, or "Use your PIN."
    /// without biometric hardware (audit 18).
    private var unavailableText: String {
        lock.biometry == .none ? "Use your PIN." : "\(lock.biometry.name) is unavailable. Use your PIN."
    }

    /// Opens the Face ID prompt by itself once per locked entry, as soon as the scene is
    /// active: on a cold start, after Lock now, and on a return after the lock delay. A short
    /// pause lets the activation settle, as a prompt started mid-transition is cancelled by the
    /// system; the claim is taken only after it, so nothing is spent while inactive.
    private func promptOnEntry() async {
        guard promptsAtOnce, lock.isSceneActive, lock.isLocked, lock.unlocksWithBiometrics else { return }
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled, lock.claimAutomaticBiometricPrompt() else { return }
        mode = .biometric
        if await unlockWithBiometrics() == .interrupted, lock.releaseInterruptedPrompt(), lock.isSceneActive {
            // Interrupted while the scene stayed active: try once more now; otherwise the next
            // activation does.
            await promptOnEntry()
        }
    }

    /// Starts a Face ID check from a button.
    private func promptBiometrics() {
        Task { await unlockWithBiometrics() }
    }

    /// Asks for Face ID; a cancel goes to the keypad without prompting again, and Face ID that
    /// can't run goes to the keypad with its explanation. Neither costs a PIN attempt. A prompt
    /// the system interrupted stays on Unlock with Face ID.
    @discardableResult
    private func unlockWithBiometrics() async -> BiometricOutcome {
        let outcome = await lock.unlockWithBiometrics()
        switch outcome {
        case .success, .interrupted:
            break
        case .cancelled, .failed:
            mode = .pin(unavailable: false)
        case .unavailable, .denied:
            mode = .pin(unavailable: true)
            AccessibilityNotification.Announcement(unavailableText).post()
        }
        return outcome
    }
}

/// A centered lock screen with the actions at the bottom (`lkFace`, `lkScan`).
struct AppLockCenteredScreen<Content: View>: View {
    var primary: (title: String, action: () -> Void)?
    var secondary: (title: String, action: () -> Void)?
    @ViewBuilder let content: () -> Content
    /// Whether the lock screen sits in its iPad column.
    @Environment(\.isAppLockPadColumn) private var isPadColumn

    /// The centered content and the actions: one centered column on the Mac, at the bottom on
    /// iPhone, right below the content on iPad, as on the `locked` boards.
    var body: some View {
        #if os(macOS)
        macBody
        #else
        touchBody
        #endif
    }

    #if os(macOS)
    /// The Mac lock (`locked` board): the content and compact actions together in one column,
    /// centered in the window, scrolling at large text sizes.
    private var macBody: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 12) {
                        content()
                    }
                    actions
                }
                .frame(maxWidth: 360)
                .padding(.horizontal, MagHopStyle.screenInset)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }
    #endif

    /// The touch lock: the actions right below the content in the iPad column, at the bottom on
    /// iPhone.
    @ViewBuilder
    private var touchBody: some View {
        if isPadColumn {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 12) {
                        content()
                        actions
                            .frame(maxWidth: 320)
                            .padding(.top, 16)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .frame(minHeight: geometry.size.height)
                }
            }
            .background(MagHopSurface.background.ignoresSafeArea())
        } else {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 12) {
                        content()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .frame(minHeight: geometry.size.height * 0.8)
                }
            }
            .background(MagHopSurface.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                actions
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .padding(.vertical, 8)
            }
        }
    }

    /// The primary and secondary actions.
    private var actions: some View {
        VStack(spacing: 4) {
            if let primary {
                MagHopPrimaryButton(title: LocalizedStringKey(primary.title), action: primary.action)
            }
            if let secondary {
                MagHopSecondaryButton(title: LocalizedStringKey(secondary.title), action: secondary.action)
            }
        }
    }
}

/// A PIN check that counts toward the shared attempt budget (`lkUnlock`, `lkWrong`, `lkWait`,
/// `lkVerify`): the keypad, "Incorrect PIN. Try again." after a wrong PIN, and the disabled
/// keypad with "Try again in 5 min" while a wait runs. The wait's start and end are announced
/// once each; the countdown between them stays silent.
struct AppLockPINChallenge: View {
    let lock: AppLockController
    let leading: AppLockPINScreen.Leading
    let title: String
    let message: String
    /// Whether Use Face ID is offered beside Forgot PIN?.
    var showsBiometricLink = false
    var useBiometrics: () -> Void = {}
    let forgot: () -> Void
    /// Checks the PIN; nil when it could not be checked.
    let check: (String) async -> AppLockVerification?
    /// Runs after a correct PIN.
    let onSuccess: () -> Void

    @ViewState private var entry = ""
    @ViewState private var error: String?
    @ViewState private var isChecking = false

    /// The keypad screen, refreshed every second while a wait runs.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = lock.remainingDelay(at: context.date)
            let waiting = remaining > 0
            var links: [AppLockPINScreen.Link] = []
            if showsBiometricLink {
                links.append(.init(title: "Use \(lock.biometry.name)", action: useBiometrics))
            }
            links.append(.init(title: "Forgot PIN?", action: forgot))
            return AppLockPINScreen(
                leading: leading,
                title: waiting ? "MagHop is locked" : title,
                message: waiting ? "Too many incorrect attempts." : message,
                waitLabel: waiting ? AppLockAttempts.waitLabel(remaining: remaining) : nil,
                error: waiting ? nil : error,
                links: links,
                entry: $entry,
                isDisabled: waiting || isChecking,
                onComplete: submit
            )
        }
        .task(id: lock.record?.attempts.lockedUntil) {
            await announceEndOfWait()
        }
    }

    /// Checks a complete PIN and reports the outcome once.
    private func submit(_ pin: String) {
        guard !isChecking else { return }
        isChecking = true
        Task {
            let result = await check(pin)
            isChecking = false
            entry = ""
            switch result {
            case .unlocked:
                error = nil
                onSuccess()
            case .wrongPIN(let left):
                if left == nil {
                    error = nil
                    let remaining = lock.remainingDelay(at: Date())
                    AccessibilityNotification.Announcement(AppLockAttempts.waitLabel(remaining: remaining)).post()
                } else {
                    error = "Incorrect PIN. Try again."
                    AccessibilityNotification.Announcement("Incorrect PIN. Try again.").post()
                }
            case .delayed:
                error = nil
            case nil:
                error = "Incorrect PIN. Try again."
            }
        }
    }

    /// Waits for the end of a running wait and announces it once.
    private func announceEndOfWait() async {
        let remaining = lock.remainingDelay(at: Date())
        guard remaining > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64((remaining + 0.2) * 1_000_000_000))
        guard !Task.isCancelled, lock.remainingDelay(at: Date()) <= 0 else { return }
        AccessibilityNotification.Announcement("You can try your PIN again.").post()
    }
}

/// The PIN screen of the boards: the app mark (lock screen) or a lock tile (settings), the
/// title and help, six masked slots or the wait, one inline error, the links, and the numeric
/// keypad. It submits on the sixth digit. VoiceOver hears the number of filled slots once per
/// edit, never the digits.
struct AppLockPINScreen: View {
    /// What sits above the title.
    enum Leading {
        /// The app mark, on the lock screen.
        case mark
        /// A lock tile, in Settings.
        case lock
    }

    /// A text link above the keypad.
    struct Link: Identifiable {
        let title: String
        let action: () -> Void
        /// The title, which is unique on a screen.
        var id: String { title }
    }

    let leading: Leading
    let title: String
    let message: String
    /// The countdown of a running wait, shown instead of the slots.
    var waitLabel: String?
    var error: String?
    var links: [Link] = []
    @Binding var entry: String
    var isDisabled = false
    let onComplete: (String) -> Void
    /// Whether the lock screen sits in its iPad column, where the group stays centered.
    @Environment(\.isAppLockPadColumn) private var isPadColumn
    /// The space on a half-open iPhone Duo.
    @Environment(\.duoFoldedPage) private var foldedPage

    #if os(macOS)
    /// Whether the slots take the typed digits.
    @FocusState private var entryFocused: Bool
    #endif

    /// The header, the slots and the keypad; the whole screen scrolls at large text sizes. On the
    /// Mac, the keyboard enters the PIN instead of an on-screen keypad (`locked` board).
    var body: some View {
        #if os(macOS)
        macBody
        #else
        touchBody
        #endif
    }

    #if os(macOS)
    /// The Mac PIN layout (`locked` board, `.pref-locked`, and the PIN panels): the mark or the
    /// lock tile, the title, the help, the six slots that take the typed digits, the inline error
    /// and the compact links, together in one 360 pt column centered in the window. Delete
    /// removes the last digit; the sixth digit submits. The slots hold the keyboard focus while
    /// the screen shows and get it back after a wait or a click.
    private var macBody: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 18) {
                    macHeader
                    if !links.isEmpty {
                        HStack(spacing: 22) {
                            ForEach(links) { link in
                                Button(link.title, action: link.action)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(MagHopThemedStyle.accent)
                                    .frame(minHeight: 32)
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(maxWidth: 360)
                .padding(.horizontal, MagHopStyle.screenInset)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .onAppear { entryFocused = true }
        .onChange(of: isDisabled) { _, disabled in
            if !disabled { entryFocused = true }
        }
    }

    /// The Mac header: the mark or tile, the title, the help, and the slots or the wait.
    private var macHeader: some View {
        VStack(spacing: 8) {
            switch leading {
            case .mark:
                MagHopMark()
                    .frame(width: 92, height: 92)
                    .accessibilityHidden(true)
                    .padding(.bottom, 11)
            case .lock:
                ResultTile(systemImage: "lock")
                    .padding(.bottom, 6)
            }
            Text(title)
                .magHopLargeTitle()
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if let waitLabel {
                    Text(waitLabel)
                        .font(.headline)
                        .foregroundStyle(MagHopTone.warningText)
                        .monospacedDigit()
                } else {
                    AppLockPINDots(count: entry.count)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                        .contentShape(Rectangle())
                        .focusable(!isDisabled)
                        .focused($entryFocused)
                        .focusEffectDisabled()
                        .onTapGesture { entryFocused = true }
                        .onKeyPress(characters: .decimalDigits, phases: .down) { keyPress in
                            for character in keyPress.characters {
                                if let digit = character.wholeNumberValue {
                                    press(.digit(digit))
                                }
                            }
                            return .handled
                        }
                        .onKeyPress(keys: [.delete, .deleteForward], phases: .down) { _ in
                            press(.delete)
                            return .handled
                        }
                        .accessibilityHint("Type your 6-digit PIN.")
                }
            }
            .padding(.top, 8)
            Text(error ?? " ")
                .font(.system(size: 12))
                .foregroundStyle(MagHopStyle.error)
                .multilineTextAlignment(.center)
                .accessibilityHidden(error == nil)
        }
        .frame(maxWidth: .infinity)
    }
    #endif

    /// The touch layout: on one page, or on a half-open iPhone Duo with the PIN above the fold and
    /// the keypad below it.
    @ViewBuilder
    private var touchBody: some View {
        if let foldedPage, foldedPage.holdsSections {
            VStack(spacing: 0) {
                foldedPart { header }
                Color.clear
                    .frame(height: foldedPage.fold)
                    .accessibilityHidden(true)
                foldedPart {
                    VStack(spacing: 0) {
                        linkRow
                        keypad
                    }
                }
                .frame(height: foldedPage.lower)
            }
            .background(MagHopSurface.background.ignoresSafeArea())
        } else {
            onePage
        }
    }

    /// A part of the screen centered in its half of the display, scrolling when it is taller.
    private func foldedPart<Part: View>(@ViewBuilder _ part: @escaping () -> Part) -> some View {
        GeometryReader { geometry in
            ScrollView {
                part()
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .accessibilityElement(children: .contain)
    }

    /// The links over the keypad.
    private var linkRow: some View {
        HStack(spacing: 28) {
            ForEach(links) { link in
                Button(link.title, action: link.action)
                    .font(.headline)
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 12)
    }

    /// The numeric keypad.
    private var keypad: some View {
        AppLockKeypad(isDisabled: isDisabled, press: press)
            .padding(.bottom, 12)
    }

    /// The header, the links and the keypad on one page.
    private var onePage: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    header
                        .padding(.top, isPadColumn ? 0 : 48)
                    if isPadColumn {
                        // One centered group on iPad, as on the `locked` board.
                        Color.clear.frame(height: 24)
                    } else {
                        Spacer(minLength: 24)
                    }
                    linkRow
                    keypad
                }
                .padding(.horizontal, MagHopStyle.screenInset)
                .frame(minHeight: geometry.size.height)
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }

    /// The tile or mark, the title, the help, and the slots or the wait.
    private var header: some View {
        VStack(spacing: 10) {
            switch leading {
            case .mark:
                MagHopMark()
                    .frame(width: 88, height: 88)
                    .accessibilityHidden(true)
            case .lock:
                ResultTile(systemImage: "lock")
            }
            Text(title)
                .magHopLargeTitle()
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if let waitLabel {
                    Text(waitLabel)
                        .font(.headline)
                        .foregroundStyle(MagHopTone.warningText)
                        .monospacedDigit()
                } else {
                    AppLockPINDots(count: entry.count)
                }
            }
            .padding(.top, 18)
            Text(error ?? " ")
                .font(.subheadline)
                .foregroundStyle(MagHopStyle.error)
                .multilineTextAlignment(.center)
                .accessibilityHidden(error == nil)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    /// Adds a digit or deletes the last one; the sixth digit submits.
    private func press(_ key: AppLockKeypad.Key) {
        guard !isDisabled else { return }
        switch key {
        case .digit(let digit):
            guard entry.count < AppLockPIN.length else { return }
            entry.append(String(digit))
        case .delete:
            guard !entry.isEmpty else { return }
            entry.removeLast()
        }
        if entry.count == AppLockPIN.length {
            let pin = entry
            onComplete(pin)
        } else {
            AccessibilityNotification.Announcement("\(entry.count) of 6 digits entered").post()
        }
    }
}

/// Six masked slots read as one element: "3 of 6 digits entered".
struct AppLockPINDots: View {
    let count: Int

    /// The six circles.
    var body: some View {
        HStack(spacing: 20) {
            ForEach(0..<AppLockPIN.length, id: \.self) { index in
                Circle()
                    .fill(index < count ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(Color.clear))
                    .overlay {
                        Circle().strokeBorder(
                            index < count ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(Color.secondary.opacity(0.7)),
                            lineWidth: 1.2
                        )
                    }
                    .frame(width: 14, height: 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) of 6 digits entered")
    }
}

/// The numeric keypad of the boards: three columns of rounded keys with their letters, 0 in the
/// middle of the last row and Delete beside it. It never reads or fills any other text.
struct AppLockKeypad: View {
    /// A key of the keypad.
    enum Key {
        case digit(Int)
        case delete
    }

    var isDisabled = false
    let press: (Key) -> Void

    private static let letters = ["", "", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]

    /// The four rows of keys.
    var body: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 10) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(1...3, id: \.self) { column in
                        digitKey(row * 3 + column)
                    }
                }
            }
            GridRow {
                Color.clear.frame(height: 1)
                digitKey(0)
                Button {
                    press(.delete)
                } label: {
                    Image(systemName: "delete.left")
                        .font(.title2)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete last digit")
            }
        }
        .frame(maxWidth: 330)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Numeric keypad")
    }

    /// The key of `digit`, with its letters.
    private func digitKey(_ digit: Int) -> some View {
        Button {
            press(.digit(digit))
        } label: {
            VStack(spacing: 0) {
                Text("\(digit)")
                    .font(.system(size: 28, weight: .regular))
                if !Self.letters[digit].isEmpty {
                    Text(Self.letters[digit])
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.5)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 62)
            .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(digit)")
    }
}

/// The texts of Erase local data.
enum AppLockErasureText {
    /// What is lost.
    static let warning = "This permanently removes the identity, chats, contacts and pending messages from this device. Without a backup or private key, the identity is lost. This can’t be undone."

    /// The alert message: what is lost and, for an address linked by Instant notifications, that
    /// the link goes too. It never names the address, which the lock keeps hidden.
    static func alertMessage(isLinked: Bool) -> String {
        warning + (isLinked ? " \(InstantNotificationText.identityRemoval)" : "")
    }
}

/// Forgot your PIN? (`lkForgot`, `lkNoAccess`, `lkErase`): no reset; with Face ID, unlock and
/// back up the identity first. Only a saved identity backup recovers the same address; chats
/// and contacts are not in it. Erase local data… asks for a separate confirmation.
struct AppLockForgotView: View {
    let lock: AppLockController
    let back: () -> Void
    let tryAgain: () -> Void
    /// Unlocks with Face ID and opens Back up identity.
    let recover: () -> Void

    @ViewState private var confirmsErasure = false
    @ViewState private var isErasing = false
    @ViewState private var erasureFailed = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// Whether the actions are Mac panel buttons on the trailing edge below the content (a Mac
    /// Settings pane) instead of the full-width buttons at the bottom.
    private var usesPaneActions: Bool {
        #if os(macOS)
        settingsPane
        #else
        false
        #endif
    }

    /// The explanation and the three actions.
    var body: some View {
        let faceID = lock.unlocksWithBiometrics
        let isLinked = InstantNotificationEnvironment.shared.isIdentityLinked
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                AppLockBackButton(action: back)
                ResultTile(systemImage: "key")
                VStack(alignment: .leading, spacing: 8) {
                    Text("Forgot your PIN?")
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(faceID
                        ? "Your PIN can’t be reset. If \(lock.biometry.name) still works, unlock the app and back up your identity first."
                        : "Your PIN can’t be reset. You can try your PIN again or erase local data and start over.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "What you can recover")
                    RowGroup {
                        CardRow(systemImage: "doc.badge.ellipsis", title: "Your identity", subtitle: "A backup restores your LXMF address.")
                        Divider().padding(.leading, 56)
                        CardRow(systemImage: "bubble.left", title: "Chats and contacts", subtitle: "These aren’t included in your backup.")
                    }
                    Text("Without a backup or your private key, you’ll lose access to this identity if you erase local data.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                    if erasureFailed {
                        Label("Local data couldn’t be erased. Nothing was removed.", systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(MagHopStyle.error)
                            .padding(.horizontal, 4)
                    }
                }
                #if os(macOS)
                if usesPaneActions {
                    paneActions(faceID: faceID)
                }
                #endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if !usesPaneActions {
                touchActions(faceID: faceID)
            }
        }
        .alert("Erase local data?", isPresented: $confirmsErasure) {
            Button("Cancel", role: .cancel) {}
            Button("Erase local data", role: .destructive, action: erase)
        } message: {
            Text(AppLockErasureText.alertMessage(isLinked: isLinked))
        }
        #if DEBUG
        .task {
            guard AppLockEnvironment.screenshot(options: .current) == .erase else { return }
            // An open alert keeps its text, so the demo state comes first.
            try? await Task.sleep(for: .seconds(3))
            confirmsErasure = true
        }
        #endif
    }

    #if os(macOS)
    /// The actions in a Mac Settings pane, as on the other pane steps: Mac panel buttons on the
    /// trailing edge below the content, Unlock with Touch ID and Try again, then the red Erase
    /// local data… last.
    private func paneActions(faceID: Bool) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if faceID {
                Button(LocalizedStringKey("Unlock with \(lock.biometry.name)"), action: recover)
                    .buttonStyle(.macPanel(.plain))
            }
            Button("Try again", action: tryAgain)
                .buttonStyle(.macPanel(.plain))
            Button("Erase local data…", role: .destructive) {
                confirmsErasure = true
            }
            .buttonStyle(.macPanel(.danger))
            .disabled(isErasing)
        }
    }
    #endif

    /// The full-width actions at the bottom: Try again, Unlock with Face ID, Erase local data….
    private func touchActions(faceID: Bool) -> some View {
        VStack(spacing: 4) {
            MagHopPrimaryButton(title: "Try again", action: tryAgain)
            if faceID {
                MagHopSecondaryButton(title: LocalizedStringKey("Unlock with \(lock.biometry.name)"), action: recover)
            }
            Button {
                confirmsErasure = true
            } label: {
                Text("Erase local data…")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(MagHopStyle.error)
            .disabled(isErasing)
        }
        .padding(.horizontal, MagHopStyle.screenInset)
        .padding(.vertical, 8)
        // Opaque with Reduce Transparency.
        .background(MagHopSurface.background.opacity(reduceTransparency ? 1 : 0.94))
    }

    /// Erases the local data after the confirmation; on failure nothing changes.
    private func erase() {
        isErasing = true
        erasureFailed = false
        Task {
            let erased = await lock.eraseLocalData()
            isErasing = false
            erasureFailed = !erased
            if erased {
                AccessibilityNotification.Announcement("Local data erased").post()
            }
        }
    }
}

/// The round back button of the boards, for screens outside a navigation stack. In a Mac
/// Settings pane it is the pane's 28 pt `MacSettingsBackButton`.
struct AppLockBackButton: View {
    let action: () -> Void
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The chevron in a circle.
    var body: some View {
        #if os(macOS)
        if settingsPane {
            MacSettingsBackButton(action: action)
        } else {
            touchButton
        }
        #else
        touchButton
        #endif
    }

    /// The 44 pt chevron in a circle.
    private var touchButton: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .background(MagHopSurface.group, in: Circle())
                .overlay { Circle().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
    }
}

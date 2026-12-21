// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
import UniformTypeIdentifiers

/// The Settings states of the import a `--screen` launch argument opens, for screenshots (debug
/// builds, with `--mock-engine`). They read a fixed public sample key and never replace the
/// mock identity.
enum ImportScreenshot: String, CaseIterable {
    /// Enter current PIN, with a throwaway app lock that is on.
    case pin = "settings-import-pin"
    /// Settings → Import identity, the source step.
    case source = "settings-import-source"
    /// Paste private key with a key entered (masked).
    case paste = "settings-import-paste"
    /// Replace your identity?, comparing both addresses.
    case replace = "settings-import-replace"
    /// Replace your identity? with the final confirmation open.
    case replaceAlert = "settings-import-replace-alert"
    /// Identity already in use.
    case duplicate = "settings-import-duplicate"

    /// The state named by a `--screen` value, if it is one of these.
    init?(screen: String?) {
        guard let screen, let value = ImportScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    /// The sample key file: a fixed public test key, never a user's.
    static let sampleKey = Data((1...64).map { UInt8($0) })
    /// The sample key file's name.
    static let sampleFileName = "identity"
    /// The sample PIN of the throwaway lock. It lives in an in-memory store only.
    static let samplePIN = "246810"

    /// Prepares `flow` for the screenshot; `ownKey` is the mock identity's key, for `duplicate`.
    @MainActor
    func apply(to flow: IdentityImport, ownKey: Data?) {
        switch self {
        case .pin, .source:
            break
        case .paste:
            flow.startPaste()
            flow.paste(Self.sampleKey.hex)
        case .replace, .replaceAlert:
            flow.openFile(Self.sampleKey, named: Self.sampleFileName)
        case .duplicate:
            if let ownKey {
                flow.openFile(ownKey, named: Self.sampleFileName)
            }
        }
    }

    /// A throwaway app lock that is on, for `pin`.
    @MainActor
    static func throwawayLock() -> AppLockController {
        let store = AppLockStore(secrets: InMemoryKeychain(), account: "import-screenshot", iterations: 1_000)
        try? store.enable(pin: samplePIN, usesBiometrics: false)
        let suite = "reticulum.import.screenshot"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: "\(AppLockController.installMarkerKey).import-screenshot")
        let lock = AppLockController(store: store, biometrics: nil, defaults: defaults)
        return lock
    }
}

// MARK: - Shared pieces

/// An LXMF address as the import boards show it: an identity symbol and the 32 digits in two
/// monospaced groups of 16, left to right. The incoming identity is tinted blue.
struct ImportAddressCard: View {
    /// Which identity the card shows.
    enum Kind {
        /// The identity in use on this device.
        case current
        /// The identity being imported.
        case incoming
    }

    /// The address in lowercase hexadecimal.
    let address: String
    let kind: Kind
    /// What VoiceOver calls the address ("Current identity").
    let spokenName: String

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The symbol and the two groups.
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
        let accent = theme.importAccent(for: scheme)
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: kind == .incoming ? "square.and.arrow.down" : "person.text.rectangle")
                .font(.system(size: 18))
                .foregroundStyle(accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(ImportedIdentitySummary.groups(of: address), id: \.self) { group in
                    Text(group)
                        .font(.body.monospaced().weight(.semibold))
                        .foregroundStyle(kind == .incoming ? AnyShapeStyle(accent) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
        .background(kind == .incoming ? AnyShapeStyle(MagHopThemedStyle.infoFill) : AnyShapeStyle(MagHopSurface.group), in: shape)
        .overlay {
            shape.strokeBorder(
                kind == .incoming ? AnyShapeStyle(accent.opacity(0.35)) : AnyShapeStyle(MagHopThemedStyle.groupStroke),
                lineWidth: 1
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(spokenName), \(Self.spoken(address))")
    }

    /// The address spoken in groups of four digits.
    static func spoken(_ address: String) -> String {
        var groups: [String] = []
        var rest = Substring(address)
        while !rest.isEmpty {
            groups.append(rest.prefix(4).map(String.init).joined(separator: " "))
            rest = rest.dropFirst(4)
        }
        return groups.joined(separator: ", ")
    }
}

/// A labeled address card.
private struct LabeledAddress: View {
    let label: String
    let address: String
    let kind: ImportAddressCard.Kind

    /// The label above the card.
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: label)
            ImportAddressCard(address: address, kind: kind, spokenName: label)
        }
    }
}

// MARK: - Steps

/// Import identity (`mvp-import-identity`, first screen): Choose key file for a raw LXMF client or
/// Python RNS file, Paste private key, and the warning that the key is not encrypted. At first
/// launch Restore from backup sits at the bottom.
struct ImportSourceStep: View {
    @Bindable var flow: IdentityImport
    /// Opens the Files picker.
    let chooseFile: () -> Void
    /// Restore from backup, at first launch only.
    var restore: (() -> Void)?

    /// The two sources and the warning.
    var body: some View {
        StepScreen(
            title: "Import identity",
            message: "Use an existing identity from another app on the Reticulum network.",
            actionTitle: nil,
            actionEnabled: false,
            leading: .symbol("key"),
            secondary: restore.map { (title: "Restore from backup", action: $0) },
            action: {}
        ) {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Private key")
                    RowGroup {
                        Button(action: chooseFile) {
                            CardRow(
                                systemImage: "folder",
                                title: flow.isWorking ? "Opening…" : "Choose key file",
                                subtitle: "Another Reticulum app or Python RNS",
                                showsChevron: true
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(flow.isWorking)
                        Divider().padding(.leading, 56)
                        Button { flow.startPaste() } label: {
                            CardRow(
                                systemImage: "list.clipboard",
                                title: "Paste private key",
                                subtitle: "Hex or Base64",
                                showsChevron: true
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(flow.isWorking)
                    }
                }
                CalloutBox(
                    systemImage: "exclamationmark.triangle",
                    text: IdentityImportText.keepSafe,
                    tone: .warning,
                    title: IdentityImportText.keepSafeTitle
                )
            }
        }
    }
}

/// Paste private key (`mvp-import-identity`, third and fourth screens): the masked field with an
/// explicit Paste action (the clipboard is read only then, and left as it is), Clear, the
/// warning, and Review address.
struct ImportPasteStep: View {
    @Bindable var flow: IdentityImport
    /// Leaves the import.
    let cancel: () -> Void

    @Environment(\.magHopTheme) private var theme

    /// The field, the warning, and the actions.
    var body: some View {
        StepScreen(
            title: "Paste private key",
            message: "Use a private key in hexadecimal or Base64 format.",
            actionTitle: "Review address",
            actionEnabled: flow.hasPastedKey,
            leading: .symbol("list.clipboard"),
            secondary: (title: "Cancel", action: cancel),
            action: { flow.reviewPastedKey() }
        ) {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Private key")
                    field
                }
                CalloutBox(
                    systemImage: "exclamationmark.triangle",
                    text: IdentityImportText.pasteWarning,
                    tone: .warning,
                    title: IdentityImportText.pasteWarningTitle
                )
            }
        }
    }

    /// The masked key with Paste or Clear. The key is never shown, not even its length.
    private var field: some View {
        HStack(spacing: 8) {
            Group {
                if flow.hasPastedKey {
                    Text(verbatim: "• • • • • • • •")
                        .font(.title3.weight(.bold))
                        .accessibilityLabel("Private key")
                        .accessibilityValue("Key entered")
                } else {
                    Text("No key entered")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Private key")
                        .accessibilityValue("No key entered")
                }
            }
            Spacer(minLength: 8)
            if flow.hasPastedKey {
                Button("Clear") {
                    flow.clearPaste()
                    AccessibilityNotification.Announcement("Key cleared").post()
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                .buttonStyle(.plain)
            } else {
                PasteButton(payloadType: String.self) { strings in
                    let text = strings.first ?? ""
                    Task { @MainActor in
                        flow.paste(text)
                        AccessibilityNotification.Announcement("Key entered").post()
                    }
                }
                .labelStyle(.titleAndIcon)
                .buttonBorderShape(.capsule)
                .tint(MagHopThemedStyle.accent)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .frame(minHeight: 62)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(theme == .pop ? AnyShapeStyle(MagHopThemedStyle.groupStroke) : AnyShapeStyle(Color.secondary.opacity(0.18)), lineWidth: 1)
        }
    }
}

/// Import this identity? (`mvp-import-identity`, fifth screen): the full LXMF address derived on
/// this device, to compare with the other app. Nothing is saved, connected or announced before
/// Import identity.
struct ImportReviewStep: View {
    @Bindable var flow: IdentityImport
    /// Installs the identity.
    let install: () -> Void
    /// Leaves the import.
    let cancel: () -> Void

    /// The address and the actions.
    var body: some View {
        StepScreen(
            title: "Import this identity?",
            message: "Check that this address matches the one shown in your other app.",
            actionTitle: flow.isWorking ? "Importing…" : "Import identity",
            actionEnabled: flow.canInstall,
            leading: .symbol("person.text.rectangle"),
            secondary: (title: "Cancel", action: cancel),
            action: install
        ) {
            if let summary = flow.summary {
                VStack(alignment: .leading, spacing: 10) {
                    LabeledAddress(label: "LXMF address", address: summary.address, kind: .incoming)
                    Text("Only your identity will be imported. You’ll choose a public name next.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 4)
                }
            }
        }
    }
}

/// Replace your identity? (`mvp-import-replace`, third screen): both addresses, the loss of
/// local data, Back up first, Replace identity… (which asks once more, with both suffixes), and
/// Cancel.
struct ImportReplaceStep: View {
    @Bindable var flow: IdentityImport
    /// The identity in use.
    let currentAddress: String
    /// Back up first: the pending key is dropped before the backup starts.
    var backUpFirst: (() -> Void)?
    /// Replaces the identity, after the final confirmation.
    let replace: () -> Void
    /// Leaves the import.
    let cancel: () -> Void
    /// Opens the final confirmation at once (screenshots).
    var confirmsAtOnce = false

    @ViewState private var confirms = false

    /// The comparison, the warning, and the actions.
    var body: some View {
        StepScreen(
            title: "Replace your identity?",
            message: "Check both LXMF addresses before continuing.",
            actionTitle: backUpFirst == nil ? nil : "Back up first",
            actionEnabled: !flow.isWorking,
            secondary: (title: flow.isWorking ? "Replacing identity…" : "Replace identity…", action: { confirms = true }),
            tertiary: (title: "Cancel", action: cancel),
            secondaryTint: MagHopTone.badText,
            action: { backUpFirst?() }
        ) {
            if let summary = flow.summary {
                VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                    LabeledAddress(label: "Current identity", address: currentAddress, kind: .current)
                    LabeledAddress(label: "New identity", address: summary.address, kind: .incoming)
                    CalloutBox(
                        systemImage: "exclamationmark.triangle",
                        text: "You’ll lose your chats, contacts and pending messages on this device.",
                        tone: .warning,
                        title: "Local data will be removed"
                    )
                    Text("Back up your current identity or you could lose it permanently.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 4)
                }
            }
        }
        .alert("Replace identity?", isPresented: $confirms) {
            Button("Cancel", role: .cancel) {}
            Button("Replace identity", role: .destructive, action: replace)
        } message: {
            Text(IdentityImportText.replaceAlert(
                currentSuffix: String(currentAddress.suffix(8)),
                newSuffix: flow.summary?.addressSuffix ?? ""
            ))
        }
        .task {
            if confirmsAtOnce {
                confirms = true
            }
        }
    }
}

/// The problems of an import (`mvp-import-errors` board): invalid file, unreadable key,
/// duplicate on this device, encrypted backup, and a failed save. The key is already gone.
struct ImportProblemStep: View {
    let problem: IdentityImportProblem
    let text: IdentityImportProblemText
    /// The identity in use, shown for a duplicate.
    var currentAddress: String?
    /// The primary action.
    let primary: () -> Void
    /// Leaves the import.
    let cancel: () -> Void

    /// The result, the explanation, and the actions.
    var body: some View {
        StepScreen(
            title: text.title,
            message: text.message,
            actionTitle: LocalizedStringKey(text.actionTitle),
            actionEnabled: true,
            leading: .result(problem == .encryptedBackup ? "lock.doc" : "exclamationmark.circle", MagHopTone.warningText),
            secondary: text.offersCancel ? (title: "Cancel", action: cancel) : nil,
            action: primary
        ) {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                if let detail = text.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 4)
                }
                if problem == .duplicate, let currentAddress {
                    LabeledAddress(label: "Current identity", address: currentAddress, kind: .current)
                }
            }
        }
        .onAppear {
            AccessibilityNotification.Announcement(text.title).post()
        }
    }
}

// MARK: - Flow

/// The import steps on one navigation screen, at first launch and in Settings: source, paste,
/// review (or the replacement comparison) and problems. The back chevron of a later step returns
/// to the source and drops the key. Leaving, the app locking, or a failure drop it too.
struct ImportIdentitySteps: View {
    @Bindable var flow: IdentityImport
    /// Leaves the import: Cancel, Back to Settings, or back from the source step.
    let leave: () -> Void
    /// Installs the identity at first launch, or replaces it from Settings.
    let install: () -> Void
    /// Restore from backup, at first launch only.
    var restore: (() -> Void)?
    /// Back up first, from Settings.
    var backUpFirst: (() -> Void)?
    /// Opens the replacement's final confirmation at once (screenshots).
    var confirmsReplacementAtOnce = false

    @Environment(AppLockController.self) private var lock: AppLockController?
    @ViewState private var picking = false

    /// The current step.
    var body: some View {
        content
            // The flow's own Back discards the step, so the Settings pane's round one stays out.
            .environment(\.magHopSettingsPushed, false)
            .magHopNavigationTitle()
            .navigationBarBackButtonHidden(flow.step != .chooseSource)
            .toolbar {
                if flow.step != .chooseSource && flow.step != .installed {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            flow.discard()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .accessibilityLabel("Back")
                    }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
                switch result {
                case .success(let url):
                    Task { await flow.openFile(at: url) }
                case .failure:
                    flow.filePickerFailed()
                }
            }
            .onChange(of: lock?.isLocked ?? false) { _, locked in
                // Locking drops pending key material; review starts again after unlocking.
                if locked {
                    flow.discard()
                }
            }
            .onDisappear {
                flow.discard()
            }
    }

    /// The screen of the current step.
    @ViewBuilder
    private var content: some View {
        switch flow.step {
        case .chooseSource, .installed:
            ImportSourceStep(flow: flow, chooseFile: { picking = true }, restore: restore)
        case .paste:
            ImportPasteStep(flow: flow, cancel: cancelImport)
        case .review:
            if let currentAddress = flow.currentAddress {
                ImportReplaceStep(
                    flow: flow,
                    currentAddress: currentAddress.hex,
                    backUpFirst: backUpFirst.map { backUp in
                        {
                            flow.discard()
                            backUp()
                        }
                    },
                    replace: install,
                    cancel: cancelImport,
                    confirmsAtOnce: confirmsReplacementAtOnce
                )
            } else {
                ImportReviewStep(flow: flow, install: install, cancel: cancelImport)
            }
        case .problem(let problem):
            if let text = flow.problemText {
                ImportProblemStep(
                    problem: problem,
                    text: text,
                    currentAddress: flow.currentAddress?.hex,
                    primary: { retry(problem) },
                    cancel: cancelImport
                )
            }
        }
    }

    /// Cancel: drops the key and leaves the import.
    private func cancelImport() {
        flow.discard()
        leave()
    }

    /// The primary action of a problem screen.
    private func retry(_ problem: IdentityImportProblem) {
        switch problem {
        case .invalidFile:
            picking = true
        case .unreadableKey:
            if flow.source == .file {
                picking = true
            } else {
                flow.startPaste()
            }
        case .duplicate:
            if flow.replacesIdentity {
                cancelImport()
            } else {
                flow.discard()
            }
        case .encryptedBackup:
            if let restore, !flow.replacesIdentity {
                flow.discard()
                restore()
            } else {
                picking = true
            }
        case .importFailed:
            flow.discard()
        }
    }
}

/// Settings → Identity → Import identity (`mvp-import-replace` board): Enter current PIN when App
/// Lock is on, then the import steps, ending with Replace your identity?. Back up first drops the
/// pending key and opens the backup; afterwards the key must be selected and reviewed again.
///
/// On success the model reports `.replaced` and the app's root loads the new identity, which
/// starts at Choose your name. Histories are never merged. A failure leaves the current identity
/// intact (the model rolls back the key and data together) and says so here.
struct SettingsIdentityImportFlow: View {
    @Bindable var model: MessengerModel
    /// Opens Back up identity in place of the import; nil hides Back up first.
    var backUp: (() -> Void)?
    /// Leaves the import, back to Settings.
    let close: () -> Void
    /// Whether the PIN was already verified in this import (after Back up first).
    var pinVerified = false
    /// A state to show at once, for screenshots.
    var screenshot: ImportScreenshot?
    /// The mock identity's key, for the duplicate screenshot only.
    var screenshotOwnKey: Data?

    @Environment(AppLockController.self) private var environmentLock: AppLockController?
    @ViewState private var flow: IdentityImport
    @ViewState private var verified: Bool
    /// Whether Forgot PIN? is on screen instead of the keypad.
    @ViewState private var showsForgotPIN = false
    /// The throwaway lock of the PIN screenshot.
    @ViewState private var screenshotLock: AppLockController?

    /// Creates the import that replaces the identity of `model`.
    init(
        model: MessengerModel,
        backUp: (() -> Void)?,
        close: @escaping () -> Void,
        pinVerified: Bool = false,
        screenshot: ImportScreenshot? = nil,
        screenshotOwnKey: Data? = nil
    ) {
        self.model = model
        self.backUp = backUp
        self.close = close
        self.pinVerified = pinVerified
        self.screenshot = screenshot
        self.screenshotOwnKey = screenshotOwnKey
        _flow = ViewState(initialValue: IdentityImport(replacing: model.ownDestination))
        _verified = ViewState(initialValue: pinVerified)
        _screenshotLock = ViewState(initialValue: screenshot == .pin ? ImportScreenshot.throwawayLock() : nil)
    }

    /// The app lock in effect: the app's, or the throwaway one of the PIN screenshot.
    private var lock: AppLockController? {
        screenshotLock ?? environmentLock
    }

    /// Enter current PIN, or the import steps.
    var body: some View {
        Group {
            if let lock, lock.isEnabled, !verified {
                pinGate(lock)
            } else {
                ImportIdentitySteps(
                    flow: flow,
                    leave: close,
                    install: { Task { await replace() } },
                    backUpFirst: backUp,
                    confirmsReplacementAtOnce: screenshot == .replaceAlert
                )
            }
        }
        .task {
            screenshot?.apply(to: flow, ownKey: screenshotOwnKey)
        }
    }

    /// Enter current PIN (`mvp-import-replace`, second screen): the App Lock keypad with the
    /// shared attempt budget, as before changing App Lock settings. Forgot PIN? opens the App
    /// Lock explanation; its Face ID recovery leaves the import for Back up identity.
    @ViewBuilder
    private func pinGate(_ lock: AppLockController) -> some View {
        Group {
            if showsForgotPIN {
                AppLockForgotView(
                    lock: lock,
                    back: { showsForgotPIN = false },
                    tryAgain: { showsForgotPIN = false },
                    recover: {
                        Task {
                            if await lock.unlockWithBiometrics(then: .backUpIdentity) == .success {
                                close()
                            }
                        }
                    }
                )
                .navigationBarBackButtonHiddenOnIOS()
            } else {
                AppLockPINChallenge(
                    lock: lock,
                    leading: .lock,
                    title: "Enter current PIN",
                    message: "Verify your PIN to replace your identity.",
                    forgot: { showsForgotPIN = true },
                    check: { await lock.check(pin: $0) },
                    onSuccess: { verified = true }
                )
            }
        }
        .magHopNavigationTitle()
        #if os(macOS)
        // The round Back of the Settings pane leaves the import; Forgot PIN? has its own.
        .macSettingsBackRow(action: close, shows: !showsForgotPIN)
        #endif
    }

    /// Replace identity: replaces through the deletion path; the root then loads the new one.
    private func replace() async {
        if await flow.replaceIdentity(of: model) {
            AccessibilityNotification.Announcement("Identity imported").post()
        }
    }
}

/// Identity backed up (`mvp-import-replace`, fourth screen): shown after Back up first from the
/// import. The current identity is still active; Select new key starts a fresh import, which
/// needs the key selected and reviewed again.
struct ImportBackedUpView: View {
    /// The identity that was backed up.
    let address: String
    /// Starts a fresh import.
    let selectNewKey: () -> Void
    /// Returns to Settings.
    let cancel: () -> Void

    /// The result, the address, and the actions.
    var body: some View {
        StepScreen(
            title: "Identity backed up",
            message: "Your identity is still active. Select the new private key again to review both addresses.",
            actionTitle: "Select new key",
            actionEnabled: true,
            leading: .result("lock.doc", MagHopStyle.connected),
            secondary: (title: "Cancel", action: cancel),
            action: selectNewKey
        ) {
            VStack(alignment: .leading, spacing: 10) {
                LabeledAddress(label: "Backed up identity", address: address, kind: .current)
                Text("The backup doesn’t contain your chats, contacts or pending messages.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 4)
            }
        }
    }
}

/// The two identity choices under Continue on Choose your name (`mvp-start` board): Restore
/// from backup and Import identity, available even with the name empty.
struct IdentityChoiceRows: View {
    /// Opens Restore from backup.
    let restore: () -> Void
    /// Opens Import identity.
    let importIdentity: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The two rows in one group, with titles in the theme's accent.
    var body: some View {
        let accent = theme.importAccent(for: scheme)
        RowGroup {
            Button(action: restore) {
                CardRow(
                    systemImage: "lock.doc",
                    title: "Restore from backup",
                    subtitle: "Encrypted MagHop backup",
                    showsChevron: true,
                    titleTint: accent
                )
            }
            .buttonStyle(.plain)
            Divider().padding(.leading, 56)
            Button(action: importIdentity) {
                CardRow(
                    systemImage: "square.and.arrow.down",
                    title: "Import identity",
                    subtitle: "Private key from another app",
                    showsChevron: true,
                    titleTint: accent
                )
            }
            .buttonStyle(.plain)
        }
    }
}

private extension MagHopTheme {
    /// The theme's accent as a `Color`, for the APIs that take one: Pop's palette accent, or the
    /// original accent that Glass keeps.
    func importAccent(for scheme: ColorScheme) -> Color {
        self == .pop ? palette(for: scheme).accent : MagHopStyle.accent
    }
}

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
    /// Identity already in use. Without the mock identity's key (the Mac, a mock engine without
    /// one) the import compares the sample key with itself.
    case duplicate = "settings-import-duplicate"
    /// Invalid key file: a file that holds no key.
    case invalidFile = "settings-import-invalid"
    /// Couldn't read key: pasted text that is no key.
    case unreadableKey = "settings-import-unreadable"
    /// Encrypted backup: a file that starts like a MagHop backup.
    case encryptedBackup = "settings-import-encrypted"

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

    /// The LXMF address of the sample key, which `duplicate` uses as the identity in use when
    /// the mock identity's key is unknown.
    static var sampleAddress: Data? {
        try? IdentityKeyImport.parse(sampleKey).identity.destinationHash(for: .lxmfDelivery)
    }

    /// The identity in use that the import compares with: `ownAddress`, or for `duplicate`
    /// without the mock identity's key the sample key's own address.
    func currentAddress(own ownAddress: Data, ownKey: Data?) -> Data {
        guard self == .duplicate, ownKey == nil else { return ownAddress }
        return Self.sampleAddress ?? ownAddress
    }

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
            flow.openFile(ownKey ?? Self.sampleKey, named: Self.sampleFileName)
        case .invalidFile:
            flow.openFile(Data("This file holds no key.".utf8), named: Self.sampleFileName)
        case .unreadableKey:
            flow.startPaste()
            flow.paste("not a private key")
            flow.reviewPastedKey()
        case .encryptedBackup:
            flow.openFile(IdentityBackupFormat.magic + Data(count: 64), named: IdentityBackup.suggestedFileName)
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

/// A step of a Settings flow (Import identity, Back up identity): the shared `StepScreen`, or in
/// a Mac Settings pane the pane's grid (built from the Mac Settings system where the Mac boards
/// have no such step): the flow's heading with the round Back, the step's symbol beside its
/// title and help, the content, and Mac panel buttons on the trailing edge (Cancel, the other
/// action, then the primary one; a destructive other action goes last in red, as in Delete
/// this identity?). A result step that cannot be left by going back drops the round Back.
struct SettingsStepScreen<Content: View>: View {
    /// A titled action.
    typealias Action = (title: LocalizedStringKey, action: () -> Void)

    /// The pane heading in a Mac Settings pane, such as Import identity.
    var heading: String = "Import identity"
    /// Whether the pane heading leads with the round Back; false for a result step.
    var showsBack = true
    let title: String
    let message: String
    var leading: StepLeading = .none
    /// The primary action and whether it is enabled.
    var primary: (title: LocalizedStringKey, isEnabled: Bool, action: () -> Void)?
    /// Another action, such as Restore from backup or Replace identity….
    var other: Action?
    /// Whether `other` is destructive (red).
    var otherIsDestructive = false
    /// Cancel, when the step offers it.
    var cancel: (() -> Void)?
    @ViewBuilder let content: () -> Content

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.magHopSettingsPushed) private var settingsPushed

    /// The step.
    var body: some View {
        #if os(macOS)
        if settingsPane {
            paneBody
        } else {
            stepScreen
        }
        #else
        stepScreen
        #endif
    }

    /// The shared step screen: the primary action, then the other one, then Cancel.
    private var stepScreen: some View {
        let quiet: [Action] = [other, cancel.map { (title: "Cancel", action: $0) }].compactMap { $0 }
        return StepScreen(
            title: title,
            message: message,
            actionTitle: primary?.title,
            actionEnabled: primary?.isEnabled ?? false,
            leading: leading,
            secondary: quiet.first,
            tertiary: quiet.count > 1 ? quiet[1] : nil,
            secondaryTint: otherIsDestructive ? MagHopTone.badText : nil,
            action: primary?.action ?? {},
            content: content
        )
    }

    #if os(macOS)
    /// The Mac Settings pane.
    private var paneBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(heading)
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                    // A result step has no round Back (`magHopLargeTitle` draws it when pushed).
                    .environment(\.magHopSettingsPushed, showsBack && settingsPushed)
                hero
                content()
                if primary != nil || other != nil || cancel != nil {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        actions
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .modifier(ResultStepBackHidden(hides: !showsBack))
    }

    /// The step's symbol beside its title and help, or the two lines alone.
    @ViewBuilder
    private var hero: some View {
        switch leading {
        case .symbol(let name):
            MacSettingsHero(systemImage: name, title: title, subtitle: message)
                .accessibilityAddTraits(.isHeader)
        case .result(let name, let tint):
            MacSettingsHero(systemImage: name, title: title, subtitle: message, tint: tint)
                .accessibilityAddTraits(.isHeader)
        case .none, .mark:
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.system(size: MagHopStyle.settingsNoteSize))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Cancel, the other action and the primary one, as Mac panel buttons.
    @ViewBuilder
    private var actions: some View {
        if let cancel {
            Button("Cancel", action: cancel)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
        }
        if otherIsDestructive {
            primaryButton(kind: .plain)
            otherButton
        } else {
            otherButton
            primaryButton(kind: .main)
        }
    }

    /// The other action: plain, or the red confirmation when destructive.
    @ViewBuilder
    private var otherButton: some View {
        if let other {
            Button(other.title, role: otherIsDestructive ? .destructive : nil, action: other.action)
                .buttonStyle(.macPanel(otherIsDestructive ? .danger : .plain))
        }
    }

    /// The primary action in `kind`.
    @ViewBuilder
    private func primaryButton(kind: MacPanelButtonStyle.Kind) -> some View {
        if let primary {
            Button(primary.title, action: primary.action)
                .buttonStyle(.macPanel(kind))
                .disabled(!primary.isEnabled)
        }
    }
    #endif
}

extension View {
    /// A note under a step's content: the secondary footnote with a 4 pt leading inset, or in a
    /// Mac Settings pane the grid's 12 pt note (`.pref-note`).
    func magHopStepNote() -> some View {
        modifier(StepNoteModifier())
    }
}

/// The note of `magHopStepNote()`.
private struct StepNoteModifier: ViewModifier {
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The note's font, color, wrapping and inset.
    func body(content: Content) -> some View {
        if settingsPane {
            content.magHopSettingsNote()
        } else {
            content
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 4)
        }
    }
}

#if os(macOS)
/// Hides the toolbar's back button of a result step in a Mac Settings pane, which neither the
/// toolbar's back button nor the round one leaves; other steps keep what their flow sets.
private struct ResultStepBackHidden: ViewModifier {
    let hides: Bool

    /// The step, without the toolbar's back button when `hides`.
    func body(content: Content) -> some View {
        if hides {
            content.navigationBarBackButtonHidden(true)
        } else {
            content
        }
    }
}
#endif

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
        SettingsStepScreen(
            title: "Import identity",
            message: "Use an existing identity from another app on the Reticulum network.",
            leading: .symbol("key"),
            other: restore.map { (title: "Restore from backup", action: $0) }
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
        SettingsStepScreen(
            title: "Paste private key",
            message: "Use a private key in hexadecimal or Base64 format.",
            leading: .symbol("list.clipboard"),
            primary: (title: "Review address", isEnabled: flow.hasPastedKey, action: { flow.reviewPastedKey() }),
            cancel: cancel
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
                .tint(MagHopThemedStyle.accentFill)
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
        SettingsStepScreen(
            title: "Import this identity?",
            message: "Check that this address matches the one shown in your other app.",
            leading: .symbol("person.text.rectangle"),
            primary: (title: flow.isWorking ? "Importing…" : "Import identity", isEnabled: flow.canInstall, action: install),
            cancel: cancel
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
    /// Whether Instant notifications linked the current address, which the final confirmation says.
    var isLinked = false
    /// Opens the final confirmation at once (screenshots).
    var confirmsAtOnce = false

    @ViewState private var confirms = false
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The final confirmation's message, with both address suffixes.
    private var confirmationMessage: String {
        IdentityImportText.replaceAlert(
            currentSuffix: String(currentAddress.suffix(8)),
            newSuffix: flow.summary?.addressSuffix ?? "",
            isLinked: isLinked
        )
    }

    /// Whether the system alert asks Replace identity?: everywhere but a Mac Settings pane.
    private var confirmationAlert: Binding<Bool> {
        #if os(macOS)
        if settingsPane { return .constant(false) }
        #endif
        return $confirms
    }

    #if os(macOS)
    /// Whether the Mac panel asks Replace identity?, in a Mac Settings pane.
    private var confirmationPanel: Binding<Bool> {
        settingsPane ? $confirms : .constant(false)
    }
    #endif

    /// The comparison, the warning, and the actions.
    var body: some View {
        SettingsStepScreen(
            title: "Replace your identity?",
            message: "Check both LXMF addresses before continuing.",
            primary: backUpFirst.map { backUp in (title: "Back up first", isEnabled: !flow.isWorking, action: backUp) },
            other: (title: flow.isWorking ? "Replacing identity…" : "Replace identity…", action: { confirms = true }),
            otherIsDestructive: true,
            cancel: cancel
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
        .alert("Replace identity?", isPresented: confirmationAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Replace identity", role: .destructive, action: replace)
        } message: {
            Text(confirmationMessage)
        }
        #if os(macOS)
        .sheet(isPresented: confirmationPanel) {
            MacReplaceIdentitySheet(message: confirmationMessage, replace: replace) { confirms = false }
        }
        #endif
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

    /// Whether the identity in use shows, for a duplicate.
    private var showsCurrentAddress: Bool {
        problem == .duplicate && currentAddress != nil
    }

    /// The result, the explanation, and the actions.
    var body: some View {
        SettingsStepScreen(
            title: text.title,
            message: text.message,
            leading: .result(problem == .encryptedBackup ? "lock.doc" : "exclamationmark.circle", MagHopTone.warningText),
            primary: (title: LocalizedStringKey(text.actionTitle), isEnabled: true, action: primary),
            cancel: text.offersCancel ? cancel : nil
        ) {
            // Nothing at all without a detail or an address, so a Mac pane keeps one gap
            // between the result and its actions.
            if text.detail != nil || showsCurrentAddress {
                VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                    if let detail = text.detail {
                        Text(detail)
                            .magHopStepNote()
                    }
                    if showsCurrentAddress, let currentAddress {
                        LabeledAddress(label: "Current identity", address: currentAddress, kind: .current)
                    }
                }
            }
        }
        .onAppear {
            AccessibilityNotification.Announcement(text.title).post()
        }
    }
}

#if os(macOS)
/// Replace identity? on the Mac, the import's final confirmation in a Settings pane, built from
/// the Mac Settings panel (no board): both address suffixes and what is lost, then Cancel and
/// the destructive Replace identity. Esc cancels and Return never confirms.
struct MacReplaceIdentitySheet: View {
    /// The message, with both address suffixes.
    let message: String
    /// Replaces the identity.
    let replace: () -> Void
    /// Closes the sheet.
    let close: () -> Void

    /// The title, the message and the actions.
    var body: some View {
        MacSettingsPanel(title: "Replace identity?") {
            MacSettingsPanelNote(text: message)
        } actions: {
            Button("Cancel", action: close)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button("Replace identity", role: .destructive) {
                close()
                replace()
            }
            .buttonStyle(.macPanel(.danger))
        }
    }
}
#endif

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
    /// Whether Instant notifications linked the address that would be replaced.
    var isLinked = false
    /// Opens the replacement's final confirmation at once (screenshots).
    var confirmsReplacementAtOnce = false

    @Environment(AppLockController.self) private var lock: AppLockController?
    @Environment(\.magHopSettingsPane) private var settingsPane
    @ViewState private var picking = false

    /// The current step. Back on a later step discards it: the toolbar chevron, or in a Mac
    /// Settings pane the pane's round Back, which leaves the import from the source step.
    var body: some View {
        content
            // Only a Settings pane keeps its round Back, which then steps through the import.
            .environment(\.magHopSettingsPushed, settingsPane)
            .environment(\.magHopSettingsBack, stepBack)
            .magHopNavigationTitle()
            .navigationBarBackButtonHidden(flow.step != .chooseSource)
            .toolbar {
                if !isFirstStep && !settingsPane {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            flow.discard()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .backArrowTint()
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

    /// Whether the source step shows, whose Back leaves the import.
    private var isFirstStep: Bool {
        flow.step == .chooseSource || flow.step == .installed
    }

    /// What the pane's round Back does: discards a later step; nil leaves from the source step.
    private var stepBack: (@MainActor () -> Void)? {
        guard !isFirstStep else { return nil }
        let flow = flow
        return { flow.discard() }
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
                    isLinked: isLinked,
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
        _flow = ViewState(initialValue: IdentityImport(
            replacing: screenshot?.currentAddress(own: model.ownDestination, ownKey: screenshotOwnKey) ?? model.ownDestination
        ))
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
                    isLinked: model.instantNotifications?.isIdentityLinked == true,
                    confirmsReplacementAtOnce: screenshot == .replaceAlert
                )
                .standsAboveFold()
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
                    .standsAboveFold()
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

    /// The result, the address, and the actions. In a Mac Settings pane it is a result step of
    /// Back up identity (no board): Cancel and Select new key on the trailing edge.
    var body: some View {
        SettingsStepScreen(
            heading: "Back up identity",
            showsBack: false,
            title: "Identity backed up",
            message: "Your identity is still active. Select the new private key again to review both addresses.",
            leading: .result("lock.doc", MagHopStyle.connected),
            primary: (title: "Select new key", isEnabled: true, action: selectNewKey),
            cancel: cancel
        ) {
            VStack(alignment: .leading, spacing: 10) {
                LabeledAddress(label: "Backed up identity", address: address, kind: .current)
                Text("The backup doesn’t contain your chats, contacts or pending messages.")
                    .magHopStepNote()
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

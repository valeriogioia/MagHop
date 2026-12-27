// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
import UniformTypeIdentifiers

/// The encrypted backup handed to the Files exporter. It wraps the bytes in memory: no
/// temporary file is written by the app.
struct IdentityBackupDocument: FileDocument {
    /// Backups are the only type the document reads.
    static let readableContentTypes: [UTType] = [.reticulumIdentityBackup]

    /// The encrypted backup.
    let data: Data

    /// Wraps encrypted backup bytes.
    init(data: Data) {
        self.data = data
    }

    /// Reads a backup file (unused by the app, required by `FileDocument`).
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    /// The bytes as one regular file.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The backup states a `--screen` launch argument opens, for screenshots of the
/// `mvp-identity-backup` and `mvp-backup-recovery` boards (debug builds only).
enum BackupScreenshot: String, CaseIterable {
    /// The overview.
    case overview = "backup"
    /// The empty password form.
    case password = "backup-password"
    /// Two different passwords.
    case mismatch = "backup-mismatch"
    /// Two matching passwords: Choose location enabled.
    case ready = "backup-ready"
    /// The Files exporter, with a sample password.
    case exporter = "backup-exporter"
    /// "Backup saved" for a file saved on this device.
    case saved = "backup-saved"
    /// "Couldn't save backup".
    case failed = "backup-failed"

    #if DEBUG
    /// A disposable sample password for the screenshots (debug builds only).
    static let samplePassword = "orbit lantern 42 harbor"
    #endif

    /// The state named by a `--screen` value, if it is one of these.
    init?(screen: String?) {
        guard let screen, let value = BackupScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    /// Prepares `export` for the screenshot, after the overview appeared.
    @MainActor
    func apply(to export: IdentityBackupExport) async {
        #if DEBUG
        guard self != .overview else { return }
        export.createBackup()
        switch self {
        case .mismatch:
            export.password = Self.samplePassword
            export.confirmation = Self.samplePassword + "s"
        case .ready, .exporter:
            export.password = Self.samplePassword
            export.confirmation = Self.samplePassword
            if self == .exporter {
                await export.chooseLocation()
            }
        case .saved:
            let url = URL(fileURLWithPath: "/private/var/mobile/Library/Developer/CoreSimulator/File Provider Storage")
                .appendingPathComponent(IdentityBackup.suggestedFileName)
            export.exportSucceeded(at: url)
        case .failed:
            export.exportFailed(CocoaError(.fileWriteUnknown))
        case .overview, .password:
            break
        }
        #endif
    }
}

/// Back up identity (`mvp-identity-backup` board): the overview of what the file holds, then the
/// password form, the Files exporter, and the result. Opened from Settings → Identity and from
/// Back up first in the deletion alert; `close` returns to Settings.
struct IdentityBackupFlow: View {
    /// Returns to Settings.
    let close: () -> Void
    /// A state to show at once, for screenshots.
    var screenshot: BackupScreenshot?
    /// Select new key, after Back up first from an import: the saved backup then shows
    /// Identity backed up instead of Backup saved. Nil outside an import.
    var selectNewKey: (() -> Void)?

    /// The export, created with the current profile.
    @ViewState private var export: IdentityBackupExport
    /// Whether the password step is pushed.
    @ViewState private var showsPassword = false

    /// Creates the flow for the identity of `model`, whose key is in `keyStore`.
    init(
        model: MessengerModel,
        keyStore: IdentityStore,
        screenshot: BackupScreenshot? = nil,
        close: @escaping () -> Void,
        selectNewKey: (() -> Void)? = nil
    ) {
        self.close = close
        self.screenshot = screenshot
        self.selectNewKey = selectNewKey
        _export = ViewState(initialValue: IdentityBackupExport(
            card: model.contactCard, keyStore: keyStore, blockedDestinations: model.blockedDestinationsForBackup
        ))
    }

    /// The overview, with the password step pushed over it.
    var body: some View {
        BackupOverviewStep(card: export.card, cancel: close) {
            export.createBackup()
            showsPassword = true
        }
        .magHopNavigationTitle()
        .navigationDestination(isPresented: $showsPassword) {
            BackupPasswordStage(export: export, close: close, selectNewKey: selectNewKey)
                .clearOfDuoFold(.above)
        }
        .onChange(of: showsPassword) { _, shown in
            // Going back from the password form leaves the export: its secrets go.
            if !shown {
                export.clearSecrets()
            }
        }
        .task {
            guard let screenshot, screenshot != .overview else { return }
            await screenshot.apply(to: export)
            showsPassword = true
        }
    }
}

/// The overview (`bkStart`): the owner's name and address suffix, what the file restores, and
/// what stays out of it. In the Mac Settings window it follows the `backup` board: the key
/// symbol with the name and address suffix, what the file includes, Recovery, and Cancel and
/// Create backup….
struct BackupOverviewStep: View {
    let card: ContactCardPresentation
    /// Leaves the flow, from the Mac pane's Cancel.
    var cancel: () -> Void = {}
    let createBackup: () -> Void

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The profile, the contents, and Create backup.
    var body: some View {
        #if os(macOS)
        if settingsPane {
            paneBody
        } else {
            standardBody
        }
        #else
        standardBody
        #endif
    }

    #if os(macOS)
    /// The Mac Settings pane (`backup` board).
    private var paneBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Back up identity")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                MacSettingsHero(systemImage: "key", title: "Encrypted identity backup", subtitle: "\(card.title) · …\(card.addressSuffix)")
                    .accessibilityLabel("Encrypted identity backup, \(card.title), address ending in \(card.addressSuffix)")
                VStack(alignment: .leading, spacing: 10) {
                    RowGroup {
                        CardRow(systemImage: nil, title: "Included", value: "Identity key and blocked addresses")
                        Divider().magHopGroupDividerInsets(leading: 16)
                        CardRow(systemImage: nil, title: "File type", value: "MagHop identity backup")
                    }
                    Text("Chats, saved contacts, settings and your public name are left out. This file won’t keep your devices in sync.")
                        .magHopSettingsNote()
                        .padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Recovery")
                    Text("Keep the file somewhere safe, away from this device. You need the backup password to restore your identity. It can’t be reset.")
                        .magHopSettingsNote()
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("Cancel", action: cancel)
                        .buttonStyle(.macPanel(.plain))
                        .keyboardShortcut(.cancelAction)
                    Button("Create backup…", action: createBackup)
                        .buttonStyle(.macPanel(.main))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }
    #endif

    /// The overview on iPhone and iPad, and outside the Mac Settings window.
    private var standardBody: some View {
        StepScreen(
            title: "Back up identity",
            message: "Save an encrypted file to recover this identity on another device.",
            actionTitle: "Create backup",
            actionEnabled: true,
            action: createBackup
        ) {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                RowGroup {
                    HStack(spacing: 14) {
                        OwnCardAvatar(initials: card.initials)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.title)
                                .font(.body.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("LXMF · …\(card.addressSuffix)")
                                .font(.subheadline.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(card.title), address ending in \(card.addressSuffix)")
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "What the file contains")
                    RowGroup {
                        CardRow(
                            systemImage: "key",
                            title: "Identity key and blocked contacts",
                            subtitle: "Restore your address and block list together."
                        )
                        Divider().padding(.leading, 56)
                        CardRow(
                            systemImage: "lock",
                            title: "Password protection",
                            subtitle: "Anyone with the file and its password can use your identity."
                        )
                    }
                    Text(IdentityBackupFooter.text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 4)
                }
            }
        }
    }
}

/// The pushed part of the flow: the password form with the exporter, then the result, which
/// cannot be left by going back.
struct BackupPasswordStage: View {
    @Bindable var export: IdentityBackupExport
    let close: () -> Void
    /// Select new key after Back up first from an import; nil shows Backup saved.
    var selectNewKey: (() -> Void)?

    /// The screen of the current step.
    var body: some View {
        Group {
            switch export.step {
            case .overview, .password:
                BackupPasswordStep(export: export, close: close)
                    .magHopNavigationTitle()
            case .saved(let receipt):
                if let selectNewKey {
                    ImportBackedUpView(address: export.card.destination.hex, selectNewKey: selectNewKey, cancel: close)
                        .magHopNavigationTitle()
                        .navigationBarBackButtonHiddenOnIOS()
                } else {
                    BackupSavedView(receipt: receipt, done: close)
                        .magHopNavigationTitle()
                        .navigationBarBackButtonHiddenOnIOS()
                }
            case .failed:
                BackupFailedView(tryAgain: { export.tryAgain() }, cancel: close)
                    .magHopNavigationTitle()
                    .navigationBarBackButtonHiddenOnIOS()
            }
        }
    }
}

/// Backup password (`bkPassword`, `bkMismatch`): two secure fields, the mismatch beside the
/// confirmation, the rule, and Choose location, which presents the Files exporter. In a Mac
/// Settings pane it is a step of Back up identity with the round Back (the `backup` board's
/// password panel as a pane step): the password rows, then Cancel and Choose location….
struct BackupPasswordStep: View {
    @Bindable var export: IdentityBackupExport
    let close: () -> Void

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The primary action's title: Mac buttons that open a panel end with an ellipsis.
    private var chooseTitle: LocalizedStringKey {
        if export.isPreparing { return "Encrypting…" }
        return settingsPane ? "Choose location…" : "Choose location"
    }

    /// The form, the exporter, and the action.
    var body: some View {
        SettingsStepScreen(
            heading: "Back up identity",
            title: "Backup password",
            message: "You’ll need this password and the file to restore your identity.",
            primary: (title: chooseTitle, isEnabled: export.canChooseLocation, action: { Task { await export.chooseLocation() } }),
            // The pane's step ends with Cancel, like the board's panel; elsewhere Back leaves.
            cancel: settingsPane ? close : nil
        ) {
            VStack(alignment: .leading, spacing: 10) {
                RowGroup {
                    PasswordField(label: "Password", text: $export.password, isNew: true)
                    Divider().magHopGroupDividerInsets(leading: 16)
                    PasswordField(label: "Confirm password", text: $export.confirmation, isNew: true)
                }
                if let mismatch = export.mismatchMessage {
                    Text(mismatch)
                        .font(settingsPane ? .system(size: MagHopStyle.settingsNoteSize) : .footnote)
                        .foregroundStyle(MagHopStyle.error)
                        .padding(.leading, settingsPane ? 3 : 4)
                        .accessibilityLabel("Confirm password: \(mismatch)")
                }
                Text(IdentityBackupText.passwordRule)
                    .magHopStepNote()
            }
        }
        .fileExporter(
            isPresented: $export.isExporterPresented,
            document: export.document.map(IdentityBackupDocument.init(data:)),
            contentTypes: [.reticulumIdentityBackup],
            defaultFilename: IdentityBackupText.proposedName,
            onCompletion: { result in
                switch result {
                case .success(let url):
                    export.exportSucceeded(at: url)
                    AccessibilityNotification.Announcement("Backup saved").post()
                case .failure(let error):
                    export.exportFailed(error)
                }
            },
            onCancellation: {
                export.exportCancelled()
                close()
            }
        )
    }
}

/// A secure field with its label above it, inside a row group. Paste and password managers work
/// as in any secure field; the text is never shown. In a Mac Settings pane it is the grid's row
/// (`.pref-row`, the `backup` board's password panel): the 13 pt label on the leading edge and
/// the borderless masked field filling the rest.
struct PasswordField: View {
    let label: String
    @Binding var text: String
    /// Whether the field takes a new password (password managers offer to generate one).
    var isNew = false

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The label and the masked field.
    var body: some View {
        if settingsPane {
            paneRow
        } else {
            standardBody
        }
    }

    /// The Mac Settings grid's row.
    private var paneRow: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .fixedSize()
                .accessibilityHidden(true)
            SecureField(text: $text, prompt: Text(verbatim: "")) {
                Text(label)
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .multilineTextAlignment(.trailing)
            .autocorrectionDisabled()
            .passwordContentType(isNew: isNew)
            .accessibilityLabel(label)
        }
        .padding(.horizontal, MagHopStyle.settingsRowInset)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: MagHopStyle.settingsRowHeight, alignment: .leading)
    }

    /// The label above the field, on iPhone and iPad and outside a Mac Settings pane.
    private var standardBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            SecureField(label, text: $text)
                .font(.title3)
                .autocorrectionDisabled()
                .passwordContentType(isNew: isNew)
                .accessibilityLabel(label)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
    }
}

/// Backup saved (`bkSaved`): shown only after the provider reported a successful write.
struct BackupSavedView: View {
    let receipt: IdentityBackupReceipt
    let done: () -> Void

    /// The result, the file, and Done. In a Mac Settings pane it is the result step of Back up
    /// identity (the `backup` board's Backup saved panel as a pane step), with Done alone.
    var body: some View {
        SettingsStepScreen(
            heading: "Back up identity",
            showsBack: false,
            title: "Backup saved",
            message: "Keep the file and its password so you can restore this identity.",
            leading: .result("checkmark", MagHopStyle.connected),
            primary: (title: "Done", isEnabled: true, action: done)
        ) {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                BackupFileCard(name: receipt.fileName, detail: receipt.location ?? "Encrypted identity backup")
                Text("Keep a copy somewhere you can access if you lose this device.")
                    .magHopStepNote()
            }
        }
    }
}

/// Couldn't save backup (`bkError`): the identity is untouched; Try again starts a fresh export
/// from the password form, Cancel returns to Settings.
struct BackupFailedView: View {
    let tryAgain: () -> Void
    let cancel: () -> Void

    /// The result, the incomplete file, and the two actions. In a Mac Settings pane it is a
    /// result step of Back up identity (no board): Cancel and Try again on the trailing edge.
    var body: some View {
        SettingsStepScreen(
            heading: "Back up identity",
            showsBack: false,
            title: "Couldn’t save backup",
            message: "The export didn’t finish. Your identity is still on this device.",
            leading: .result("exclamationmark.circle", MagHopTone.warningText),
            primary: (title: "Try again", isEnabled: true, action: tryAgain),
            cancel: cancel
        ) {
            BackupFileCard(name: IdentityBackup.suggestedFileName, detail: "Save incomplete")
        }
    }
}

/// The square tile with a result symbol above the title of a result screen (plain, with a
/// hairline, as on the boards).
struct ResultTile: View {
    let systemImage: String
    /// The symbol's color; nil uses the theme's accent.
    var tint: Color?

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The tile: Pop outlines it with its hairline, Glass keeps the original outline.
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(MagHopThemedStyle.accent))
            .frame(width: 60, height: 60)
            .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme == .pop ? theme.palette(for: scheme).hairline : Color.secondary.opacity(0.18), lineWidth: 1)
            }
            .padding(.top, 12)
            .accessibilityHidden(true)
    }
}

/// The backup file as a card: document symbol, file name, and a detail line.
struct BackupFileCard: View {
    let name: String
    let detail: String
    /// The document symbol: a locked document for a backup, a plain one for a key file.
    var systemImage = "lock.doc"

    /// The card.
    var body: some View {
        RowGroup {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 22))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(width: 48, height: 48)
                    .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .accessibilityElement(children: .combine)
        }
    }
}

extension View {
    /// Marks a secure field as a new or existing password for password managers (iOS only).
    @ViewBuilder
    func passwordContentType(isNew: Bool) -> some View {
        #if os(iOS)
        self
            .textContentType(isNew ? .newPassword : .password)
            .textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}

/// The footnote of the identity backup, which is separate from the chat backups switch.
enum IdentityBackupFooter {
    /// The footnote.
    static var text: String {
        #if os(macOS)
        "Your identity backup never includes chats, saved contacts, settings or your public name. Manage Mac backups in Privacy."
        #else
        "Your identity backup never includes chats, saved contacts, settings or your public name. Manage device backups in Privacy."
        #endif
    }
}

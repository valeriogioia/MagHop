// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
import UniformTypeIdentifiers

/// The first-launch states a `--screen` launch argument opens, for screenshots of the restore
/// path (debug builds, with `--mock-engine`). They run on a throwaway in-memory key store with a
/// sample backup, so the mock identity is never touched.
enum IdentitySetupScreenshot: String, CaseIterable {
    /// The first step: "Choose your name" with Restore from backup, or Welcome in the guided setup.
    case setup = "setup-identity"
    /// Welcome, "Choose your name" and Keep your identity of the guided setup; the first step elsewhere.
    case welcome = "setup-welcome"
    case name = "setup-name"
    case keepIdentity = "setup-keep-identity"
    /// The file step.
    case file = "restore-file"
    /// The file step after choosing a file that is not a backup.
    case wrongFile = "restore-wrong-file"
    /// The password step of a sample backup.
    case password = "restore-password"
    /// The password step after a wrong password.
    case wrongPassword = "restore-wrong-password"
    /// The confirmation of the sample backup's address.
    case confirm = "restore-confirm"
    /// Import identity, the source step.
    case importSource = "import-source"
    /// Paste private key, before a key is pasted.
    case importPasteEmpty = "import-paste-empty"
    /// Paste private key with a key entered (masked).
    case importPaste = "import-paste"
    /// Import this identity? for the sample key.
    case importReview = "import-review"
    /// Invalid key file.
    case importInvalidFile = "import-invalid-file"
    /// Couldn't read key, after pasting text that is not a key.
    case importUnreadable = "import-unreadable"
    /// Encrypted backup, after choosing a MagHop backup.
    case importEncryptedBackup = "import-encrypted-backup"

    #if DEBUG
    /// The password of the sample backup (debug builds only).
    static let samplePassword = "orbit lantern 42 harbor"
    #endif

    /// The state named by a `--screen` value, if it is one of these.
    init?(screen: String?) {
        guard let screen, let value = IdentitySetupScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    /// The identity of the sample backup: a fixed public test key, never a user's.
    static var sampleIdentity: Identity {
        (try? Identity(privateKey: Data((1...64).map { UInt8($0) }))) ?? Identity()
    }

    /// Prepares `restore` and `keyImport` for the screenshot and returns the screens to show.
    @MainActor
    func apply(to restore: IdentityRestore, keyImport: IdentityImport) async -> [IdentitySetupFlow.Route] {
        #if DEBUG
        switch self {
        case .setup, .welcome, .keepIdentity:
            return []
        case .name:
            return [.name]
        case .importSource:
            return [.importIdentity]
        case .importPasteEmpty:
            keyImport.startPaste()
            return [.importIdentity]
        case .importPaste:
            keyImport.startPaste()
            keyImport.paste(Self.sampleIdentity.privateKey.hex)
            return [.importIdentity]
        case .importReview:
            keyImport.openFile(Self.sampleIdentity.privateKey, named: ImportScreenshot.sampleFileName)
            return [.importIdentity]
        case .importInvalidFile:
            keyImport.openFile(Data("Groceries: rice, lentils".utf8), named: "Notes.txt")
            return [.importIdentity]
        case .importUnreadable:
            keyImport.startPaste()
            keyImport.paste("not a private key")
            keyImport.reviewPastedKey()
            return [.importIdentity]
        case .importEncryptedBackup:
            let identity = Self.sampleIdentity
            let backup = await Task.detached {
                try? IdentityBackup.makeBackup(of: identity, password: Self.samplePassword)
            }.value
            keyImport.openFile(backup ?? IdentityBackupFormat.magic, named: IdentityBackup.suggestedFileName)
            return [.importIdentity]
        case .file:
            return [.file]
        case .wrongFile:
            restore.openFile(Data("Groceries: rice, lentils".utf8), named: "Notes.txt")
            return [.file]
        case .password, .wrongPassword, .confirm:
            let identity = Self.sampleIdentity
            let password = Self.samplePassword
            let backup = await Task.detached {
                try? IdentityBackup.makeBackup(of: identity, password: password)
            }.value
            guard let backup, restore.openFile(backup, named: IdentityBackup.suggestedFileName) else { return [.file] }
            if self == .password {
                return [.file, .password]
            }
            restore.password = self == .confirm ? password : "not the password"
            let opened = await restore.unlock()
            return opened ? [.file, .password, .confirm] : [.file, .password]
        }
        #else
        return []
        #endif
    }
}

/// The start of the first-launch setup, before any identity exists: "Choose your name"
/// (`mvp-start` board) with Restore from backup and Import identity below Continue, both usable
/// with the name empty. Continue creates a new identity; Restore from backup chooses the
/// encrypted file, asks its password, shows the address to confirm, and installs the key; Import
/// identity takes an unencrypted private key from another app as a file or pasted text
/// (`mvp-import-identity` board), shows the derived address, and installs it after confirmation.
/// Nothing is created or installed before one of them.
///
/// The guided setup of iPhone (`isGuided`) has Welcome in its place, with the name as a step of its own
/// and the two other ways in the sheet Keep your identity. What they lead to is the same.
///
/// The restore screens have no board of their own: they follow the backup boards
/// (`mvp-identity-backup`, `mvp-backup-recovery`) and the step screens of the setup.
struct IdentitySetupFlow: View {
    /// The screens of the restore path, and the name of the guided setup.
    enum Route: Hashable {
        case name
        case file
        case password
        case confirm
        case importIdentity
    }

    /// Where the identity is created or installed.
    let keyStore: IdentityStore
    /// A state to show at once, for screenshots.
    var screenshot: IdentitySetupScreenshot?
    /// Whether the setup is the guided one. It may turn out a moment later that it is not
    /// (`DuoDevice`); what was typed stays then.
    let isGuided: Bool
    /// Called once the identity exists, with where the setup continues.
    let finish: (OnboardingStart) -> Void

    @ViewState private var path: [Route] = []
    @ViewState private var form = SettingsForm(settings: AppSettings())
    @ViewState private var restore: IdentityRestore
    @ViewState private var keyImport: IdentityImport
    /// Whether creating the new identity failed.
    @ViewState private var creationFailed = false
    /// What creates the identity, once.
    @ViewState private var creation: IdentityCreation
    /// Whether Keep your identity is open, over Welcome.
    @ViewState private var keepsIdentity = false
    /// The VoiceOver focus on the action that opens it.
    @AccessibilityFocusState private var keepFocus: Bool

    /// Creates the flow over `keyStore`; a restored backup's block list is written to
    /// `blockListFile` before the identity's model starts. A new identity gets the status of
    /// `startingStatus`, nil for none (demo data), and its name is kept in `setupName`.
    init(
        keyStore: IdentityStore, blockListFile: URL? = nil, startingStatus: StartingStatus? = nil, setupName: SetupName? = nil,
        isGuided: Bool = false, screenshot: IdentitySetupScreenshot? = nil, finish: @escaping (OnboardingStart) -> Void
    ) {
        self.keyStore = keyStore
        self.isGuided = isGuided
        self.screenshot = screenshot
        self.finish = finish
        _restore = ViewState(initialValue: IdentityRestore(keyStore: keyStore, blockListFile: blockListFile))
        _keyImport = ViewState(initialValue: IdentityImport(keyStore: keyStore))
        _creation = ViewState(initialValue: IdentityCreation(
            keyStore: keyStore, startingStatus: startingStatus, setupName: setupName
        ))
    }

    /// The first step, Welcome or the name, with the other screens pushed over it.
    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if isGuided {
                    GuidedWelcomeStep(
                        start: { open(.name) }, keepIdentity: { keepsIdentity = true }, keepFocus: $keepFocus
                    )
                } else {
                    DisplayNameStep(
                        form: $form,
                        actionTitle: "Continue",
                        disclosure: StartingStatus.setupNote,
                        showsMark: true,
                        footer: AnyView(IdentityChoiceRows(
                            restore: { path.append(.file) },
                            importIdentity: { path.append(.importIdentity) }
                        ))
                    ) {
                        createNew()
                    }
                }
            }
            .navigationBarHiddenOnIOS()
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .name:
                    GuidedNameStep(form: $form) { createNew() }
                        .magHopNavigationTitle()
                case .file:
                    RestoreFileStep(restore: restore) { path.append(.password) }
                        .magHopNavigationTitle()
                case .password:
                    RestorePasswordStep(restore: restore) { path.append(.confirm) }
                        .magHopNavigationTitle()
                case .confirm:
                    RestoreConfirmStep(restore: restore) { installRestored() }
                        .magHopNavigationTitle()
                case .importIdentity:
                    ImportIdentitySteps(
                        flow: keyImport,
                        leave: { path.removeAll() },
                        install: installImported,
                        restore: { path = [.file] }
                    )
                }
            }
        }
        .onChange(of: path) { old, new in
            // Going back forgets what the screens that were left produced.
            guard new.count < old.count else { return }
            switch new.last {
            case nil:
                restore.goBack(to: .chooseFile)
                keyImport.discard()
            case .file?: restore.goBack(to: .chooseFile)
            case .password?: restore.goBack(to: .password)
            case .name?, .confirm?, .importIdentity?: break
            }
        }
        .sheet(isPresented: $keepsIdentity) {
            if path.isEmpty { keepFocus = true }
        } content: {
            KeepIdentitySheet(
                restore: { keepIdentity(with: .file) },
                importIdentity: { keepIdentity(with: .importIdentity) }
            )
        }
        .onChange(of: isGuided) { _, isGuided in
            // An iPhone Duo was found: its first step is the name, with what was typed.
            guard !isGuided else { return }
            keepsIdentity = false
            path.removeAll { $0 == .name }
        }
        .alert("Couldn’t create identity", isPresented: $creationFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The new identity could not be saved on this device. Try again.")
        }
        .task {
            guard let screenshot else { return }
            path = await screenshot.apply(to: restore, keyImport: keyImport).filter { isGuided || $0 != .name }
            keepsIdentity = isGuided && screenshot == .keepIdentity
        }
    }

    /// Opens a step; a second tap while it comes in does not open it twice.
    private func open(_ route: Route) {
        if path.last != route { path.append(route) }
    }

    /// A choice of Keep your identity: closes the sheet and opens the way.
    private func keepIdentity(with route: Route) {
        open(route)
        keepsIdentity = false
    }

    /// Continue or Create my identity: the user chose a new identity. It is created once.
    private func createNew() {
        switch creation.create(name: form.displayName) {
        case .created: finish(OnboardingStart(name: form.displayName, startsAtServer: true))
        case .existing: finish(OnboardingStart(name: form.displayName, startsAtServer: false))
        case .failed: creationFailed = true
        case .ignored: break
        }
    }

    /// Restore identity: installs the decrypted key, then continues with the name.
    private func installRestored() {
        guard restore.install() != nil else { return }
        let blocked = restore.installedBlockCount
        AccessibilityNotification.Announcement(IdentityRestoreText.restoredAnnouncement(blockedCount: blocked)).post()
        finish(OnboardingStart(name: form.displayName, startsAtServer: false, restoredBlockedCount: blocked))
    }
}

extension IdentitySetupFlow {
    /// Import identity: installs the imported key, then continues with the name.
    fileprivate func installImported() {
        guard keyImport.install() != nil else { return }
        AccessibilityNotification.Announcement("Identity imported. Choose your name.").post()
        finish(OnboardingStart(name: form.displayName, startsAtServer: false, importedIdentity: true))
    }
}

/// Restore from backup, first step: what the backup restores, and Choose file, which opens the
/// Files picker. A file that is not a backup is refused here, before any password.
struct RestoreFileStep: View {
    @Bindable var restore: IdentityRestore
    /// Opens the password step.
    let next: () -> Void

    @ViewState private var picking = false

    /// The explanation, the error, and Choose file.
    var body: some View {
        StepScreen(
            title: "Restore from backup",
            message: "Choose the encrypted backup file you saved. You’ll need its password.",
            actionTitle: restore.isWorking ? "Opening…" : "Choose file",
            actionEnabled: !restore.isWorking,
            leading: .symbol("lock.doc"),
            action: { picking = true }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                RowGroup {
                    CardRow(systemImage: "key", title: "Identity key and blocked contacts", subtitle: "Restores your LXMF address and block list.")
                    Divider().padding(.leading, 56)
                    CardRow(
                        systemImage: "bubble.left.and.bubble.right",
                        title: "Chats, contacts and settings",
                        subtitle: "They aren’t in the backup. You’ll choose your public name next."
                    )
                }
                if let error = restore.errorMessage {
                    RestoreErrorText(text: error)
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.reticulumIdentityBackup, .data]) { result in
            switch result {
            case .success(let url):
                Task {
                    if await restore.openFile(at: url) {
                        next()
                    }
                }
            case .failure:
                restore.filePickerFailed()
            }
        }
    }
}

/// Restore from backup, second step: the chosen file and its password. Decryption takes about a
/// second; a wrong password keeps the user here.
struct RestorePasswordStep: View {
    @Bindable var restore: IdentityRestore
    /// Opens the confirmation.
    let next: () -> Void

    /// The file, the password field, the error, and Unlock backup.
    var body: some View {
        StepScreen(
            title: "Backup password",
            message: "Enter the password you chose when you saved this backup.",
            actionTitle: restore.isWorking ? "Unlocking…" : "Unlock backup",
            actionEnabled: restore.canUnlock,
            action: unlock
        ) {
            VStack(alignment: .leading, spacing: 10) {
                BackupFileCard(name: restore.fileName ?? IdentityBackup.suggestedFileName, detail: "Encrypted identity backup")
                RowGroup {
                    PasswordField(label: "Password", text: $restore.password)
                        .onSubmit(unlock)
                }
                if let error = restore.errorMessage {
                    RestoreErrorText(text: error)
                }
            }
        }
    }

    /// Decrypts the backup and opens the confirmation when it worked.
    private func unlock() {
        guard restore.canUnlock else { return }
        Task {
            if await restore.unlock() {
                next()
            }
        }
    }
}

/// Restore from backup, last step: the address of the decrypted identity, to check before the
/// key is installed. The public name is not in the backup.
struct RestoreConfirmStep: View {
    @Bindable var restore: IdentityRestore
    /// Installs the identity.
    let install: () -> Void

    /// The address, the backup date, and Restore identity.
    var body: some View {
        StepScreen(
            title: "Restore this identity?",
            message: "Check that this is the address you backed up.",
            actionTitle: "Restore identity",
            actionEnabled: restore.summary != nil,
            action: install
        ) {
            if let summary = restore.summary {
                VStack(alignment: .leading, spacing: 10) {
                    RowGroup {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("LXMF · …\(summary.addressSuffix)")
                                .font(.body.weight(.semibold).monospaced())
                            Text(AddressCard.wrappable(summary.address))
                                .font(.subheadline.monospaced())
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Address ending in \(summary.addressSuffix)")
                    }
                    if summary.blockedCount > 0 {
                        RowGroup {
                            CardRow(
                                systemImage: "nosign",
                                title: "Blocked contacts",
                                value: summary.blockedCount == 1 ? "1 address" : "\(summary.blockedCount) addresses"
                            )
                        }
                    }
                    Text("Backup made \(summary.createdAt.formatted(date: .long, time: .shortened)). Your public name isn’t in the backup: you’ll choose it next.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 4)
                    if let error = restore.errorMessage {
                        RestoreErrorText(text: error)
                    }
                }
            }
        }
    }
}

/// An error of the restore path, in red under the content, announced by VoiceOver.
struct RestoreErrorText: View {
    let text: String

    /// The message.
    var body: some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(MagHopStyle.error)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 4)
            .onAppear {
                AccessibilityNotification.Announcement(text).post()
            }
    }
}

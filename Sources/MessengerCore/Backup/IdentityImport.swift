// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// Where an imported private key came from.
public enum IdentityImportSource: Equatable, Sendable {
    /// A key file chosen in Files: preferably the raw 64-byte file of another LXMF client or Python RNS.
    case file
    /// Text pasted after an explicit Paste action: 128 hexadecimal digits or standard Base64.
    case paste
}

/// Why an import stopped (`mvp-import-errors` board). Each problem has its own screen.
public enum IdentityImportProblem: Equatable, Sendable {
    /// The file is not a Reticulum private key ("Invalid key file").
    case invalidFile
    /// The key has a key's shape but cannot be used, or pasted text is not a key ("Couldn't read
    /// key").
    case unreadableKey
    /// The key is the identity already on this device ("Identity already in use").
    case duplicate
    /// The file is an encrypted MagHop backup, which Restore from backup opens ("Encrypted
    /// backup").
    case encryptedBackup
    /// Saving the key, or replacing the current identity, failed; nothing changed ("Couldn't
    /// import identity").
    case importFailed

    /// The problem for a key error from `source`.
    public static func classify(_ error: IdentityKeyImportError, source: IdentityImportSource) -> IdentityImportProblem {
        if source == .paste {
            return .unreadableKey
        }
        switch error {
        case .empty, .tooLarge, .invalidLength, .unrecognizedFormat, .unreadable:
            return .invalidFile
        case .invalidEncoding, .weakKey, .derivationFailed:
            return .unreadableKey
        }
    }
}

/// The public facts of an imported key that the review step shows. No secret.
public struct ImportedIdentitySummary: Equatable, Sendable {
    /// The `lxmf.delivery` address: 32 lowercase hexadecimal digits.
    public let address: String
    /// The identity hash: 32 lowercase hexadecimal digits.
    public let identityHash: String
    /// The name of the chosen file; nil for a pasted key.
    public let fileName: String?
    /// How the key was written.
    public let encoding: IdentityKeyEncoding
    /// Where the key came from.
    public let source: IdentityImportSource

    /// Creates the summary of `key`, read from the file `fileName` (nil when pasted).
    public init(_ key: ImportedIdentityKey, fileName: String?, source: IdentityImportSource = .file) {
        address = key.identity.destinationHash(for: .lxmfDelivery).hex
        identityHash = key.identity.hash.hex
        self.fileName = fileName
        encoding = key.encoding
        self.source = source
    }

    /// The last eight digits of the address, as in the replacement alert.
    public var addressSuffix: String {
        String(address.suffix(8))
    }

    /// The address as the review shows it: two monospaced groups of 16 digits.
    public var addressGroups: [String] {
        Self.groups(of: address)
    }

    /// `hex` split into groups of 16 digits, as the import boards show addresses.
    public static func groups(of hex: String) -> [String] {
        var groups: [String] = []
        var rest = Substring(hex)
        while !rest.isEmpty {
            groups.append(String(rest.prefix(16)))
            rest = rest.dropFirst(16)
        }
        return groups
    }

    /// `hex` shortened to its first and last eight digits.
    public static func shortened(_ hex: String) -> String {
        guard hex.count > 16 else { return hex }
        return "\(hex.prefix(8))…\(hex.suffix(8))"
    }
}

/// The texts of an import problem's screen. Never contain key material.
public struct IdentityImportProblemText: Equatable, Sendable {
    /// The screen title.
    public let title: String
    /// The explanation under the title.
    public let message: String
    /// A smaller note under the explanation, if any.
    public let detail: String?
    /// The primary action.
    public let actionTitle: String
    /// Whether Cancel is offered under the primary action.
    public let offersCancel: Bool
}

/// The texts of the import flow (`mvp-import-*` boards). Never contain key material.
public enum IdentityImportText {
    /// The warning of the source step.
    public static let keepSafeTitle = "Keep your private key safe"
    /// The warning of the source step: the key is not encrypted.
    public static let keepSafe = "This key isn’t encrypted. Anyone with a copy can use your identity. Only import a key you control."
    /// The warning of the paste step.
    public static let pasteWarningTitle = "Private key protection"
    /// The warning of the paste step: the clipboard is left as it is.
    public static let pasteWarning = "Anyone with this key can use your identity. The key stays on your clipboard after you paste it."
    /// The replacement alert: both address suffixes and what is erased. For an address linked by
    /// Instant notifications (`isLinked`) it also says that the link goes.
    public static func replaceAlert(currentSuffix: String, newSuffix: String, isLinked: Bool = false) -> String {
        "Replace …\(currentSuffix) with …\(newSuffix) and erase the current chats, contacts and pending messages? This can’t be undone."
            + (isLinked ? " \(InstantNotificationText.identityRemoval)" : "")
    }

    /// The texts of `problem`'s screen.
    ///
    /// - Parameters:
    ///   - source: Where the key came from, which picks the retry action of an unreadable key.
    ///   - replacing: Whether the import would replace an identity (Settings): Restore from
    ///     backup is only offered at first launch, and a duplicate returns to Settings.
    public static func problem(
        _ problem: IdentityImportProblem,
        source: IdentityImportSource?,
        replacing: Bool
    ) -> IdentityImportProblemText {
        switch problem {
        case .invalidFile:
            return IdentityImportProblemText(
                title: "Invalid key file",
                message: "This file doesn’t contain a valid Reticulum private key.",
                detail: "Choose an identity key file from another Reticulum app or Python RNS.",
                actionTitle: "Choose another file",
                offersCancel: true
            )
        case .unreadableKey:
            return IdentityImportProblemText(
                title: "Couldn’t read key",
                message: "This private key couldn’t be read. Check the key and try again.",
                detail: nil,
                actionTitle: source == .file ? "Choose another file" : "Paste again",
                offersCancel: true
            )
        case .duplicate:
            return IdentityImportProblemText(
                title: "Identity already in use",
                message: "You’re already using this identity on this device.",
                detail: nil,
                actionTitle: replacing ? "Back to Settings" : "Choose another key",
                offersCancel: !replacing
            )
        case .encryptedBackup:
            return IdentityImportProblemText(
                title: "Encrypted backup",
                message: replacing
                    ? "This is an encrypted backup. Restore from backup is available when you set up MagHop."
                    : "This is an encrypted backup. Use Restore from backup instead.",
                detail: nil,
                actionTitle: replacing ? "Choose another file" : "Restore from backup",
                offersCancel: true
            )
        case .importFailed:
            return IdentityImportProblemText(
                title: "Couldn’t import identity",
                message: replacing ? "Your current identity hasn’t changed." : "The identity couldn’t be saved on this device.",
                detail: nil,
                actionTitle: "Try again",
                offersCancel: true
            )
        }
    }
}

/// Importing an existing Reticulum identity from an unencrypted private key made by another app
/// (another LXMF client, the Python tools): choose a key file or paste the key, review the
/// derived address, then install the key.
///
/// The key is validated off the main actor as soon as it is chosen (see `IdentityKeyImport`), and
/// the full LXMF address is derived locally. Nothing is saved, and nothing connects or announces,
/// until `install()` (first launch, never replacing an identity) or `replaceIdentity(of:)`
/// (Settings, through the deletion path of the model).
///
/// Transient key material (pasted text, the parsed identity) lives only in this object and is
/// dropped on `discard()`, on every failure and after completion. The flow never reads or writes
/// the clipboard itself, never logs the key and never deletes the chosen file.
@MainActor
@Observable
public final class IdentityImport {
    /// Where the import stands.
    public enum Step: Equatable, Sendable {
        /// Choose a key file or paste a key.
        case chooseSource
        /// Paste the key.
        case paste
        /// Review the derived address before saving.
        case review
        /// The import stopped; the problem has its own screen.
        case problem(IdentityImportProblem)
        /// The identity was installed.
        case installed
    }

    /// Where the import stands.
    public private(set) var step: Step = .chooseSource
    /// Where the current key came from; nil before one was chosen.
    public private(set) var source: IdentityImportSource?
    /// Whether a file is being read or the identity installed.
    public private(set) var isWorking = false
    /// The imported identity's public facts, during the review.
    public private(set) var summary: ImportedIdentitySummary?
    /// The `lxmf.delivery` address of the identity in use, when the import would replace it.
    public let currentAddress: Data?

    /// The pasted text, never shown, logged or copied.
    private var pastedText: String?
    /// The imported identity, kept for `install()` or `replaceIdentity(of:)`.
    private var imported: Identity?
    /// Where the identity is installed at first launch.
    private let keyStore: IdentityStore?
    /// Increases whenever the flow is reset, so that a late result is dropped.
    private var generation = 0

    /// Creates the import of a first identity into `keyStore`, at first launch.
    public init(keyStore: IdentityStore) {
        self.keyStore = keyStore
        currentAddress = nil
    }

    /// Creates the import that replaces the identity whose `lxmf.delivery` address is
    /// `currentAddress`, from Settings.
    public init(replacing currentAddress: Data) {
        keyStore = nil
        self.currentAddress = currentAddress
    }

    /// Whether installing the import replaces an identity in use.
    public var replacesIdentity: Bool {
        currentAddress != nil
    }

    /// Whether the review may install: an identity was imported and nothing is running.
    public var canInstall: Bool {
        step == .review && imported != nil && !isWorking
    }

    /// Whether a pasted key waits for review. The key itself is never exposed.
    public var hasPastedKey: Bool {
        pastedText?.isEmpty == false
    }

    /// Whether any key material is held: pasted text or a parsed identity.
    public var holdsKeyMaterial: Bool {
        pastedText != nil || imported != nil
    }

    /// The texts of the current problem's screen, if the import stopped.
    public var problemText: IdentityImportProblemText? {
        guard case .problem(let problem) = step else { return nil }
        return IdentityImportText.problem(problem, source: source, replacing: replacesIdentity)
    }

    // MARK: - Choosing the key

    /// Opens the paste step, with no key entered. The clipboard is not read.
    public func startPaste() {
        discardKeyMaterial()
        source = .paste
        step = .paste
    }

    /// Keeps text pasted by an explicit Paste action, masked; bounded to what a key may need.
    public func paste(_ text: String) {
        guard step == .paste else { return }
        pastedText = String(text.prefix(IdentityKeyImport.maximumPastedLength + 1))
    }

    /// Forgets the pasted text.
    public func clearPaste() {
        pastedText = nil
    }

    /// Review address: validates the pasted key and derives its address.
    ///
    /// - Returns: Whether the key is usable; the step is then `.review`. Otherwise the step is
    ///   `.problem` and the pasted text is gone.
    @discardableResult
    public func reviewPastedKey() -> Bool {
        guard step == .paste, let text = pastedText, !text.isEmpty else { return false }
        pastedText = nil
        let key: ImportedIdentityKey
        do {
            key = try IdentityKeyImport.parsePasted(text)
        } catch {
            fail(IdentityImportProblem.classify(error, source: .paste))
            return false
        }
        return accept(key, fileName: nil, source: .paste)
    }

    /// Reads the file the picker returned and validates its key off the main actor. The file is
    /// only read, never moved or deleted.
    ///
    /// - Returns: Whether the file holds a usable key; the step is then `.review`.
    @discardableResult
    public func openFile(at url: URL) async -> Bool {
        discardKeyMaterial()
        source = .file
        isWorking = true
        let started = generation
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Data, IdentityKeyImportError> in
            do throws(IdentityKeyImportError) {
                return .success(try IdentityKeyImport.readFile(at: url))
            } catch {
                return .failure(error)
            }
        }.value
        guard started == generation else { return false }
        isWorking = false
        switch result {
        case .success(let data):
            return openFile(data, named: url.lastPathComponent)
        case .failure(let error):
            if url.pathExtension.lowercased() == IdentityBackup.fileExtension {
                fail(.encryptedBackup)
            } else {
                fail(IdentityImportProblem.classify(error, source: .file))
            }
            return false
        }
    }

    /// Validates the key in a file's bytes.
    ///
    /// - Returns: Whether the bytes hold a usable key; the step is then `.review`. Otherwise the
    ///   step is `.problem`.
    @discardableResult
    public func openFile(_ data: Data, named name: String) -> Bool {
        discardKeyMaterial()
        source = .file
        if data.starts(with: IdentityBackupFormat.magic) {
            fail(.encryptedBackup)
            return false
        }
        let key: ImportedIdentityKey
        do {
            key = try IdentityKeyImport.parse(data)
        } catch {
            fail(IdentityImportProblem.classify(error, source: .file))
            return false
        }
        return accept(key, fileName: name, source: .file)
    }

    /// The file picker failed.
    public func filePickerFailed() {
        source = .file
        fail(.invalidFile)
    }

    // MARK: - Installing

    /// Installs the imported identity at first launch, never replacing one that is already saved.
    ///
    /// - Returns: The installed identity, or nil when it could not be saved (the step is then
    ///   `.problem(.importFailed)` and the key is gone).
    public func install() -> Identity? {
        guard canInstall, let imported, let keyStore else { return nil }
        do {
            try keyStore.install(imported, replacing: false)
        } catch {
            fail(.importFailed)
            return nil
        }
        discardKeyMaterial()
        step = .installed
        return imported
    }

    /// Replaces the identity of `model` with the imported one, after the user confirmed it,
    /// through the model's deletion path (`MessengerModel.replaceIdentity(with:)`), which rolls
    /// back the key and the data together on failure. Histories are never merged.
    ///
    /// - Returns: Whether the identity was replaced. On failure the current identity is intact,
    ///   the key is gone and the step is `.problem(.importFailed)`.
    public func replaceIdentity(of model: MessengerModel) async -> Bool {
        guard canInstall, replacesIdentity, let imported else { return false }
        isWorking = true
        let replaced = await model.replaceIdentity(with: imported)
        isWorking = false
        guard replaced else {
            fail(.importFailed)
            return false
        }
        discardKeyMaterial()
        step = .installed
        return true
    }

    // MARK: - Leaving

    /// Drops all key material and returns to the source step: on cancel, going back, leaving the
    /// screen, the app locking, or before Back up first. A later import starts afresh.
    public func discard() {
        guard step != .installed else { return }
        generation += 1
        isWorking = false
        discardKeyMaterial()
        source = nil
        step = .chooseSource
    }

    // MARK: - Private

    /// Accepts a validated key: refuses the identity already on this device, else opens review.
    private func accept(_ key: ImportedIdentityKey, fileName: String?, source: IdentityImportSource) -> Bool {
        let address = key.identity.destinationHash(for: .lxmfDelivery)
        if let currentAddress, address == currentAddress {
            fail(.duplicate)
            return false
        }
        if let keyStore, let existing = try? keyStore.loadExisting(),
           existing.destinationHash(for: .lxmfDelivery) == address {
            fail(.duplicate)
            return false
        }
        imported = key.identity
        summary = ImportedIdentitySummary(key, fileName: fileName, source: source)
        self.source = source
        step = .review
        return true
    }

    /// Stops at `problem`, dropping the key material.
    private func fail(_ problem: IdentityImportProblem) {
        discardKeyMaterial()
        isWorking = false
        step = .problem(problem)
    }

    /// Forgets the pasted text, the imported identity and its summary.
    private func discardKeyMaterial() {
        pastedText = nil
        imported = nil
        summary = nil
    }
}

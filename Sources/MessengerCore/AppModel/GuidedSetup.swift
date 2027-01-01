// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The rules of the guided first setup of iPhone (design/onboarding/README.md): Welcome, Choose your
/// name, Connect to MagHop, You’re connected. The screens are in `GuidedSetupViews`.
public enum GuidedSetup {
    /// Whether the first setup is the guided one. iPad, Mac and iPhone Duo in every pose keep the
    /// setup that starts with the name.
    ///
    /// - Parameters:
    ///   - isPhone: Whether the app runs on iPhone, which an iPhone Duo is too.
    ///   - isDuo: Whether the device folds, or plays the poses of one that does.
    public static func isUsed(isPhone: Bool, isDuo: Bool) -> Bool {
        isPhone && !isDuo
    }

    /// The last two steps and the connection screen between them.
    public enum Place: Equatable, Sendable {
        /// Connect to MagHop, and whether Connect was pressed there.
        case connect(isTrying: Bool)
        /// The screen of the connection, where problems are shown and solved.
        case connection
        /// You’re connected.
        case ready

        /// Where the setup goes when the connection changes.
        ///
        /// Success is only ever shown for a server that is connected. A connection that drops while
        /// You’re connected is open leaves the page there, without its title, as long as the app gets
        /// back by itself: that happens whenever the user looks up an address in another app. Only a
        /// server that can’t be reached any more leads to the screen with the ways to solve it.
        ///
        /// - Parameters:
        ///   - phase: The connection now.
        ///   - isFirstServer: Whether the server was chosen in this setup. One that was saved before,
        ///     and a radio, end on the connection screen.
        public func following(_ phase: ConnectionPhase, isFirstServer: Bool) -> Place {
            switch self {
            case .connect(isTrying: false):
                return self
            case .connect(isTrying: true):
                return phase == .connected ? .ready : phase.isProblem ? .connection : self
            case .connection:
                return phase == .connected && isFirstServer ? .ready : self
            case .ready:
                switch phase {
                case .unreachable, .localNetworkDenied: return .connection
                case .off, .connecting, .delayed, .connected, .lost: return self
                }
            }
        }
    }
}

/// The public name given in the guided setup, kept until the settings have it.
///
/// The settings get the name with the first connection (`FirstServerSetup`). An app that is closed
/// before then finds here that the name was chosen, and for which identity, so the setup goes on at the
/// server. The file is hidden, so a directory that holds nothing else still counts as new, and goes with
/// the identity's data.
public struct SetupName: Sendable {
    /// The name of the file.
    static let fileName = ".setup-name"

    /// What the file holds.
    private struct Record: Codable {
        /// The `lxmf.delivery` address of the identity.
        let destination: Data
        /// The name.
        let name: String
    }

    private let file: URL

    /// The name kept for the identity whose data is in `directory`.
    public init(directory: URL) {
        file = directory.appendingPathComponent(Self.fileName)
    }

    /// Keeps `name` for the identity with the address `destination`.
    public func keep(_ name: String, for destination: Data) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Record(destination: destination, name: name)).write(to: file, options: .atomic)
    }

    /// The name kept for the identity with the address `destination`; nil when there is none that the
    /// settings would take.
    public func name(for destination: Data) -> String? {
        guard let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(Record.self, from: data),
              record.destination == destination else { return nil }
        var form = SettingsForm(settings: AppSettings())
        form.displayName = record.name
        return form.displayNameError == nil ? record.name : nil
    }

    /// Forgets the name.
    public func forget() {
        try? FileManager.default.removeItem(at: file)
    }
}

/// Creates the first identity of this device when the user asks for it: once, whatever is pressed
/// how often, and never over one that exists.
@MainActor
public final class IdentityCreation {
    /// How a press ended.
    public enum Outcome: Equatable, Sendable {
        /// The identity was created; the setup goes on.
        case created
        /// An identity was there already and stays. The setup goes on with it.
        case existing
        /// The key could not be saved. The user may try again.
        case failed
        /// Nothing was done: the name can’t be used, or an earlier press created the identity.
        case ignored
    }

    private let keyStore: IdentityStore
    private let startingStatus: StartingStatus?
    private let setupName: SetupName?
    private var isDone = false

    /// Creates the action.
    ///
    /// - Parameters:
    ///   - keyStore: Where the key is saved.
    ///   - startingStatus: Where to note that the identity is new, for its status; nil for none.
    ///   - setupName: Where to keep the name until the settings have it; nil where the setup asks again.
    public init(keyStore: IdentityStore, startingStatus: StartingStatus?, setupName: SetupName? = nil) {
        self.keyStore = keyStore
        self.startingStatus = startingStatus
        self.setupName = setupName
    }

    /// Creates the identity of the person called `name`.
    public func create(name: String) -> Outcome {
        var form = SettingsForm(settings: AppSettings())
        form.displayName = name
        guard !isDone, form.displayNameError == nil else { return .ignored }
        do {
            let identity = try keyStore.createNew(startingStatus: startingStatus)
            isDone = true
            // Without the file the setup asks for the name again after a relaunch.
            try? setupName?.keep(form.trimmedDisplayName, for: identity.destinationHash(for: .lxmfDelivery))
            return .created
        } catch IdentityStoreError.identityExists {
            isDone = true
            return .existing
        } catch {
            return .failed
        }
    }
}

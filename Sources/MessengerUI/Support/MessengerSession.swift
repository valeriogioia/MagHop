// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore

/// Owns the app model for the whole process, so the screens and the background work
/// (Background App Refresh, send on close, notifications) share one model and one engine.
///
/// A background launch builds the model without any screen; the first screen that appears
/// afterwards adopts it. A screen that asks again later (for example after the identity was
/// deleted) gets a new model, which replaces the old one here too.
@MainActor
public final class MessengerSession {
    /// The session of the running app.
    public static let shared = MessengerSession()

    /// The current model; nil until a screen or background work needed one.
    public private(set) var model: MessengerModel?
    /// The launch options the current model was built with.
    private var modelOptions: MessengerLaunchOptions?
    /// Whether a screen already took the current model.
    private var isAdoptedByScene = false
    /// A conversation to open once a model exists (a notification tapped at launch).
    private var pendingConversation: Data?
    /// Called with every new model, before it is launched (the app attaches notifications).
    var modelCreated: ((MessengerModel) -> Void)?

    /// Creates a session.
    init() {}

    /// The model for a screen: the one background work built and no screen took yet, else a
    /// new one.
    ///
    /// - Returns: The model, and whether it already existed (its engine may have been started,
    ///   or suspended, by background work).
    func modelForScene(options: MessengerLaunchOptions) throws -> (model: MessengerModel, existed: Bool) {
        if let model, !isAdoptedByScene, modelOptions == options {
            isAdoptedByScene = true
            return (model, true)
        }
        let model = try makeModel(options: options)
        isAdoptedByScene = true
        return (model, false)
    }

    /// The model for background work: the current one, else a new one built with the options
    /// of the running process and launched. Throws `MessengerSessionError.noIdentity` rather
    /// than create an identity.
    ///
    /// - Returns: The model, and whether it was built now (its engine was just started by
    ///   `launch()`, so it need not be restarted).
    func modelForBackgroundWork() async throws -> (model: MessengerModel, isNew: Bool) {
        if let model {
            return (model, false)
        }
        let options = MessengerLaunchOptions.current
        guard MessengerBootstrap.hasIdentity(options: options) else { throw MessengerSessionError.noIdentity }
        let model = try makeModel(options: options)
        isAdoptedByScene = false
        await model.launch()
        return (model, true)
    }

    /// Opens the conversation with `destination` now, or as soon as a model exists.
    func openConversation(_ destination: Data) {
        if let model {
            model.requestConversation(destination)
        } else {
            pendingConversation = destination
        }
    }

    /// Builds a model, makes it the current one, and hands it to `modelCreated`.
    private func makeModel(options: MessengerLaunchOptions) throws -> MessengerModel {
        let model = try MessengerBootstrap.buildModel(options: options)
        self.model = model
        modelOptions = options
        modelCreated?(model)
        if let destination = pendingConversation {
            pendingConversation = nil
            model.requestConversation(destination)
        }
        return model
    }
}

/// Why the session did not provide a model.
enum MessengerSessionError: Error {
    /// There is no identity yet, or it was deleted; only the screens create one.
    case noIdentity
}

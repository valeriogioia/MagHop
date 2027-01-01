// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

/// The screen of a route on the Mac, inside one of the window's navigation stacks: the
/// inspector, a sheet, or a Settings pane. It shows the same shared screens as the iOS stack;
/// each stack owns its `path`, so a step pushed in the inspector never moves the conversation.
struct MacRouteView: View {
    let route: MainRoute
    @Bindable var model: MessengerModel
    @Binding var path: [MainRoute]
    /// The Keychain item of the identity, for Back up identity; nil hides the backup.
    var identityStore: IdentityStore?
    /// Opens a conversation in the main window (closing the sheet or pane that asked).
    var openConversation: (Data) -> Void = { MacAppState.shared.model?.requestConversation($0) }
    /// Closes the presentation that owns the stack (the sheet), or brings the main window
    /// forward from Settings: Open chats at the root of Connection (audit 15).
    var closePresentation: () -> Void = {}

    /// The Personal status editor of My profile.
    @ViewState private var statusEditing = PersonalStatusEditing()
    /// Whether the stack is a pane of the Settings window, whose boards differ for some routes.
    @Environment(\.magHopSettingsPane) private var settingsPane
    /// Set in a sheet, whose Done already goes back to the chats.
    @Environment(\.reportMacSheetContent) private var reportSheetContent

    /// The screen.
    var body: some View {
        let screen = content
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        if case .newChatSearch = route {
            // Its list scrolls in the sheet as it is, which Back finds unchanged.
            screen
        } else {
            screen.reportsMacSheetContent()
        }
    }

    /// The shared screen of the route.
    @ViewBuilder
    private var content: some View {
        switch route {
        case .chat(let destination), .chatMessage(let destination, _, _):
            // Conversations live in the main window only.
            Color.clear.onAppear { openConversation(destination) }
        case .messageInfo(let destination, let id):
            MessageInfoView(model: model, destination: destination, messageID: id)
        case .contacts:
            MacContactsSheet(model: model, openConversation: openConversation, close: closePresentation)
        case .addContact:
            AddContactView(model: model)
        case .newChat:
            NewChatView(model: model, onOpenConversation: openConversation)
        case .newChatSearch(let words):
            MacNewChatStep(model: model, search: words, path: $path, openConversation: openConversation)
        case .contact(let destination, _):
            ContactDetailView(model: model, destination: destination, onMessage: openConversation, openHistory: openConversation)
        case .shareContact, .reviewSharedContact:
            // In their own sheets, from Contacts, the inspector and the conversation.
            EmptyView()
        case .findByName:
            FindByNameView(contacts: .shared(for: model))
        case .enterAddress(let purpose):
            EnterAddressView(contacts: .shared(for: model), purpose: purpose, onOpenConversation: openConversation)
        case .scanContact:
            ScanQRCodeView(contacts: .shared(for: model))
        case .reviewContact(let destination):
            ReviewContactView(contacts: .shared(for: model), destination: destination, onOpenConversation: openConversation)
        case .settings:
            SettingsView(model: model, screenshot: nil, backUp: backUp)
        case .identitySettings:
            ScrollView {
                IdentitySettingsSection(model: model, backUp: backUp, screenshot: nil)
                    .padding(20)
            }
            .background(MagHopSurface.background.ignoresSafeArea())
            .magHopSettingsTitle("Identity")
        case .servers:
            ServerListView(model: model)
        case .backup:
            if let identityStore {
                IdentityBackupFlow(model: model, keyStore: identityStore, close: { pop(route) })
            }
        case .backupBeforeImport:
            // Back up first from the import: the saved backup shows Identity backed up, whose
            // Select new key starts a fresh import past the PIN.
            if let identityStore {
                IdentityBackupFlow(
                    model: model,
                    keyStore: identityStore,
                    close: { pop(route) },
                    selectNewKey: {
                        pop(route)
                        path.append(.importIdentity(pinVerified: true))
                    }
                )
            }
        case .importIdentity(let pinVerified):
            SettingsIdentityImportFlow(
                model: model,
                backUp: backUpInsteadOfImport(route),
                close: { pop(route) },
                pinVerified: pinVerified,
                screenshot: importScreenshot,
                screenshotOwnKey: nil
            )
        case .myCard:
            MyContactCardView(model: model, screenshot: nil)
        case .displayName:
            DisplayNameSettingsView(model: model, editing: DisplayNameEditing())
        case .appearance:
            AppearanceSettingsView()
        case .voiceNotes:
            VoiceNoteSettingsView(model: model)
        case .privacy:
            PrivacySettingsView(model: model)
        case .deviceBackups:
            if settingsPane {
                MacBackupsView(model: model, canBackUpIdentity: identityStore != nil) {
                    // The identity backup belongs to the Identity pane (`backup` board).
                    MacAppState.shared.settingsPane = .identity
                    MacAppState.shared.settingsPathRequest = [.backup]
                }
            } else {
                DeviceBackupsView()
            }
        case .notifications:
            NotificationSettingsView(previews: NotificationPreviewEnvironment.settings)
        case .instantNotificationDetails, .addMagHopServer:
            // Instant notifications are for iPhone, iPad and iPhone Duo only.
            EmptyView()
        case .notificationPreviews:
            NotificationPreviewsView(settings: NotificationPreviewEnvironment.settings)
        case .blockedContacts:
            BlockedContactsView(model: model) { path.append($0) }
        case .blockByAddress:
            BlockByAddressView(model: model, initialText: "", confirmsAtOnce: false)
        case .help:
            HelpView(
                openBlockedContacts: { path.append(.blockedContacts) },
                openReportProblem: { path.append(.reportProblem) }
            )
        case .licenses:
            LicensesView()
        case .license(let document):
            LicenseDocumentView(document: document)
        case .reportProblem:
            ReportProblemView()
        case .myProfile:
            #if DEBUG
            MyProfileView(model: model, open: { path.append($0) }, statusEditing: statusEditing, screenshot: MyProfileView.macScreenshot)
            #else
            MyProfileView(model: model, open: { path.append($0) }, statusEditing: statusEditing, screenshot: nil)
            #endif
        case .profilePhotoPrivacy:
            ProfilePhotoPrivacyView(model: model)
        case .appLock:
            AppLockSettingsView(initialFlow: nil, initialStep: nil)
        case .server:
            ServerSettingsView(model: model, saved: returnToConnection)
        case .chooseServer:
            ChooseServerView(model: model, editServer: { path.append(.server) }, saved: returnToConnection)
        case .activityLog:
            ActivityLogView(model: model) { path.append($0) }
        case .activityEvent(let id, let expanded):
            ActivityEventDetailView(model: model, eventID: id, expanded: expanded) { path.append($0) }
        case .serverDetail(let id):
            ServerDetailView(servers: ServersModel(model: model), serverID: id)
        case .radio:
            if let setup = model.radioSetup { RadioSettingsView(setup: setup, hasServers: !model.settings.servers.isEmpty) }
        case .radioSetup(let step):
            if let setup = model.radioSetup { RadioSetupView(setup: setup, step: step) }
        case .offlineDelivery:
            OfflineDeliveryView(model: model, navigation: relayNavigation)
        case .chooseRelay:
            ChooseRelayView(model: model)
        case .relayDetail(let destination):
            RelayDetailView(model: model, destination: destination, navigation: relayNavigation)
        case .sharedInChat(let destination, let category):
            SharedInChatView(model: model, destination: destination, category: category) { messageID in
                MacAppState.shared.showMessage(messageID, in: destination)
                closePresentation()
            }
        case .sharedItem(let destination, let item):
            // Show in chat opens the conversation in the main window at the exact message, and
            // closes the collection (audit 10).
            SharedItemDetailView(model: model, destination: destination, item: item) { messageID in
                MacAppState.shared.showMessage(messageID, in: destination)
                closePresentation()
            }
        case .deliveryPath(let destination):
            DeliveryPathView(model: model, destination: destination)
        case .recordedRelay(let destination):
            RelayDetailView(model: model, destination: destination, navigation: relayNavigation, isReadOnly: true)
        case .relayAddress:
            RelayAddressView(model: model, navigation: relayNavigation)
        case .scanRelay:
            RelayScanView(model: model, navigation: relayNavigation)
        case .confirmRelay(let destination):
            ConfirmRelayView(model: model, destination: destination, navigation: relayNavigation)
        case .useAutomaticRelay:
            ConfirmRelayView(model: model, destination: nil, navigation: relayNavigation)
        case .stopPreviousRelay:
            StopPreviousRelayView(model: model, navigation: relayNavigation)
        case .connection:
            ConnectionOverviewView(
                model: model,
                openChats: {
                    if path.isEmpty { closePresentation() } else { path.removeAll() }
                },
                editServer: { path.append(.server) },
                chooseServer: { path.append(.chooseServer) },
                offersOpenChats: reportSheetContent == nil
            )
        }
    }

    /// Opens Back up identity, when the identity's key store is known.
    private var backUp: (() -> Void)? {
        guard identityStore != nil else { return nil }
        return { path.append(.backup) }
    }

    /// The import state of `--screen settings-import-*` (debug builds with `--mock-engine`);
    /// nil in every other run. Without the mock identity's key, `duplicate` compares the sample
    /// key with itself.
    private var importScreenshot: ImportScreenshot? {
        #if DEBUG
        let options = MacAppState.shared.options
        guard options.useMockEngine else { return nil }
        return ImportScreenshot(screen: options.screen)
        #else
        return nil
        #endif
    }

    /// Back up first from the import at `route`: the backup in place of the import, whose
    /// pending key was already dropped.
    private func backUpInsteadOfImport(_ route: MainRoute) -> (() -> Void)? {
        guard identityStore != nil else { return nil }
        return {
            pop(route)
            path.append(.backupBeforeImport)
        }
    }

    /// Leaves the form of a server for the connection it was opened from, the first screen of a sheet
    /// and of its Settings pane.
    private func returnToConnection() {
        path.removeSubrange((path.lastIndex(of: .connection).map { $0 + 1 } ?? 0)...)
    }

    /// Leaves `route` and everything above it.
    private func pop(_ route: MainRoute) {
        if let index = path.lastIndex(of: route) {
            path.removeSubrange(index...)
        }
    }

    /// How the relay screens push their steps and return to Offline delivery after a change.
    private var relayNavigation: RelayNavigation {
        RelayNavigation(
            open: { path.append($0) },
            finish: {
                if let index = path.lastIndex(of: .offlineDelivery) {
                    path.removeSubrange((index + 1)...)
                } else {
                    path.removeAll()
                }
            }
        )
    }
}

extension View {
    /// Shows the Mac screen of every route pushed on this navigation stack.
    func macRouteDestinations(
        model: MessengerModel,
        path: Binding<[MainRoute]>,
        identityStore: IdentityStore? = nil,
        openConversation: @escaping (Data) -> Void = { MacAppState.shared.model?.requestConversation($0) },
        closePresentation: @escaping () -> Void = {}
    ) -> some View {
        navigationDestination(for: MainRoute.self) { route in
            MacRouteView(
                route: route, model: model, path: path, identityStore: identityStore, openConversation: openConversation,
                closePresentation: closePresentation
            )
            // In a Settings pane its title leads with the round Back button.
            .environment(\.magHopSettingsPushed, true)
            .pushesRoutes(on: path)
        }
        .pushesRoutes(on: path)
    }
}
#endif

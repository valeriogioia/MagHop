// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// "Welcome to MagHop" (design/onboarding, step 1): what an identity is and who can read a conversation.
/// It only leads on: nothing is created, asked for or connected here.
struct GuidedWelcomeStep: View {
    /// Opens the name.
    let start: () -> Void
    /// Opens Keep your identity.
    let keepIdentity: () -> Void
    /// Where VoiceOver returns when that sheet closes.
    let keepFocus: AccessibilityFocusState<Bool>.Binding

    /// The page.
    var body: some View {
        GuidedSetupPage(
            art: .mark,
            title: Text("Welcome to\n\(Text("MagHop").foregroundStyle(MagHopThemedStyle.accent))"),
            titleSize: 36,
            lead: "Chat with friends\nwithout a phone number.",
            artTop: 27,
            primary: .init(title: "Get started", run: start),
            secondary: .init(title: "I already have an identity", run: keepIdentity),
            secondaryFocus: keepFocus
        ) {
            VStack(alignment: .leading, spacing: 26) {
                GuidedSetupPoint(
                    systemImage: "person.text.rectangle", title: "Your new identity",
                    text: "We’ll create an address on this device so friends can message you."
                )
                GuidedSetupPoint(
                    systemImage: "lock", title: "Private conversations",
                    text: "Only you and the person you’re chatting with can read your messages."
                )
            }
        }
    }
}

/// "Choose your name" for a new identity (step 2): the name with its initials, what becomes public, and
/// Create my identity, the only thing that creates one. Return only closes the keyboard.
struct GuidedNameStep: View {
    @Binding var form: SettingsForm
    /// Creates the identity.
    let create: () -> Void

    @FocusState private var isFocused: Bool
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 19
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The page under the bar with Back.
    var body: some View {
        GuidedSetupPage(
            art: .identity,
            title: Text("Choose your name"),
            lead: "This is how people will see you\nin chats. A nickname works, too.",
            artTop: GuidedSetupMetrics.leastArtTop,
            primary: .init(title: "Create my identity", isEnabled: form.displayNameError == nil, run: create)
        ) {
            VStack(alignment: .leading, spacing: 0) {
                field
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(MagHopStyle.error)
                        .padding(.horizontal, 8)
                        .padding(.top, 9)
                        .accessibilityLabel("Your name: \(error)")
                }
                GuidedSetupPoint(
                    systemImage: "globe", title: StartingStatus.guidedNote.title, text: StartingStatus.guidedNote.text, kind: .note
                )
                .padding(.top, 21)
            }
        }
        .onChange(of: error) { _, error in
            if let error { AccessibilityNotification.Announcement(error).post() }
        }
    }

    /// The initials and the field; the whole card opens the keyboard.
    private var field: some View {
        HStack(spacing: 14) {
            if let initials = Self.initials(of: form.displayName) {
                OwnCardAvatar(initials: initials, size: 46, onCard: true)
            } else {
                Image(systemName: "person")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(width: 46, height: 46)
                    .background(theme.palette(for: scheme).softAccent, in: Circle())
                    .accessibilityHidden(true)
            }
            TextField("Your name", text: $form.displayName, prompt: Text("Name or nickname"))
                .labelsHidden()
                .font(.system(size: textSize, weight: .medium))
                .foregroundStyle(theme.palette(for: scheme).ink)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.words)
                #endif
                .submitLabel(.done)
                .focused($isFocused)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .accessibilityLabel("Your name")
        }
        .modifier(GuidedSetupCard(
            outline: error != nil ? MagHopStyle.error : isFocused ? theme.palette(for: scheme).accent : nil,
            lineWidth: error != nil || isFocused ? 2 : 1
        ))
        .onTapGesture { isFocused = true }
    }

    /// Why the name can't be used, once there is one.
    private var error: String? {
        form.trimmedDisplayName.isEmpty ? nil : form.displayNameError
    }

    /// The initials of a name while it is typed, as the avatars show them; nil without a name.
    static func initials(of name: String) -> String? {
        let initials = PeerPresentation.initials(name: name, destination: Data())
        return initials.isEmpty ? nil : initials
    }
}

/// "Connect to MagHop" (step 3): Prometheus One, already chosen, and Connect, which saves it and starts
/// the connection. It says "Connecting…" in place until the connection succeeds or fails.
struct GuidedConnectStep: View {
    /// Whether Connect was pressed and has no result yet.
    let isConnecting: Bool
    /// Whether the other ways can be opened: not in the middle of an attempt.
    let offersOthers: Bool
    /// Saves the server and connects.
    let connect: () -> Void
    /// Opens Connection options.
    let showOthers: () -> Void
    /// Where VoiceOver returns when that sheet closes.
    let othersFocus: AccessibilityFocusState<Bool>.Binding

    /// The page.
    var body: some View {
        GuidedSetupPage(
            art: .connect,
            title: Text("Connect to MagHop"),
            lead: "A server helps deliver your messages\nover the internet. It can’t read them.",
            // It keeps its color while it waits: a press then does nothing.
            primary: .init(title: isConnecting ? "Connecting…" : "Connect") { if !isConnecting { connect() } },
            secondary: .init(title: "Other ways to connect", isEnabled: offersOthers, run: showOthers),
            secondaryFocus: othersFocus
        ) {
            VStack(alignment: .leading, spacing: 21) {
                GuidedServerCard()
                GuidedSetupPoint(
                    systemImage: "info.circle", title: "Not sure which server to use?",
                    text: "Just tap Connect to use Prometheus One. You can change it later in Settings.", kind: .note
                )
            }
        }
        .onChange(of: isConnecting) { _, isConnecting in
            if isConnecting { AccessibilityNotification.Announcement("Connecting…").post() }
        }
    }
}

/// The suggested server with its check, read as one by VoiceOver. It is no button: there is nothing to
/// choose here.
private struct GuidedServerCard: View {
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The card: in one line, or at accessibility sizes the words under the symbols, in the whole width.
    var body: some View {
        let palette = theme.palette(for: scheme)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        symbol
                        Spacer(minLength: 0)
                        checkmark
                    }
                    words
                }
            } else {
                HStack(spacing: 13) {
                    symbol
                    words
                    Spacer(minLength: 0)
                    checkmark
                }
            }
        }
        .modifier(GuidedSetupCard(outline: palette.accent.opacity(0.4)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(DefaultServer.name), Recommended")
        .accessibilityAddTraits(.isSelected)
    }

    /// The server on its tile.
    private var symbol: some View {
        let palette = theme.palette(for: scheme)
        return Image(systemName: "server.rack")
            .font(.system(size: 21))
            .foregroundStyle(palette.accent)
            .frame(width: 46, height: 46)
            .background(palette.softAccent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// The name and the recommendation.
    private var words: some View {
        let palette = theme.palette(for: scheme)
        return VStack(alignment: .leading, spacing: 1) {
            Text(DefaultServer.name)
                .font(.system(size: 18 * scale, weight: .semibold))
                .foregroundStyle(palette.ink)
            Text("Recommended")
                .font(.system(size: 15 * scale))
                .foregroundStyle(palette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The mark of the selection.
    private var checkmark: some View {
        let palette = theme.palette(for: scheme)
        return Image(systemName: "checkmark")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(palette.surface)
            .frame(width: 24, height: 24)
            .background(palette.accent, in: Circle())
    }
}

/// "You’re connected" (step 4): a friend to add, the own code to show, and the chats.
///
/// The title stands only while a server is connected. When the connection drops it says
/// "Reconnecting…", and everything else stays: none of it needs the connection.
struct GuidedReadyStep: View {
    let isConnected: Bool
    let addFriend: () -> Void
    let showCode: () -> Void
    let openChats: () -> Void
    /// Where VoiceOver returns when a sheet closes, by the `id` of its row.
    let focus: AccessibilityFocusState<String?>.Binding

    /// The ids of the rows.
    static let addFriendID = "friend"
    static let showCodeID = "code"

    /// The page.
    var body: some View {
        GuidedSetupPage(
            art: .ready,
            title: Text(Self.title(isConnected: isConnected)),
            lead: "Add a friend or show them\nyour code to start chatting.",
            primary: .init(title: "Open chats", run: openChats)
        ) {
            GuidedSetupOptions(options: [
                .init(
                    id: Self.addFriendID, systemImage: "person.badge.plus", title: "Add a friend",
                    detail: "Scan their QR code or enter their address.", open: addFriend
                ),
                .init(
                    id: Self.showCodeID, systemImage: "qrcode", title: "Show my code",
                    detail: "Let a friend scan your screen to add you.", open: showCode
                ),
            ], focus: focus)
        }
    }

    /// The title for the connection.
    static func title(isConnected: Bool) -> String {
        isConnected ? "You’re connected" : "Reconnecting…"
    }
}

/// "Keep your identity", over Welcome: the two ways to bring one.
struct KeepIdentitySheet: View {
    let restore: () -> Void
    let importIdentity: () -> Void

    @ViewState private var height: CGFloat = 380

    /// The sheet.
    var body: some View {
        GuidedSetupSheet(
            title: "Keep your identity",
            intro: "Your friends can still reach you at the same address.",
            options: [
                .init(
                    id: "restore", systemImage: "clock.arrow.circlepath", title: "Restore from backup",
                    detail: "Use your MagHop backup file.", open: restore
                ),
                .init(
                    id: "import", systemImage: "key", title: "Import identity",
                    detail: "Use a private key from another app.", open: importIdentity
                ),
            ],
            note: "You’ll choose a name again. Your old chats stay on your previous device.",
            height: $height
        )
        .guidedSetupSheetSize(height)
    }
}

/// "Connection options", over Connect to MagHop. Opening it and its rows saves and connects nothing.
struct ConnectionOptionsSheet: View {
    /// The ways that this device and build have.
    let choices: [FirstServerChoice]
    let choose: (FirstServerChoice) -> Void

    @ViewState private var height: CGFloat = 440

    /// The sheet.
    var body: some View {
        GuidedSetupSheet(
            title: "Connection options",
            intro: "If you’re not sure, use Prometheus One.",
            options: choices.map { choice in
                let (symbol, title, detail) = Self.words(for: choice)
                return .init(id: choice.rawValue, systemImage: symbol, title: title, detail: detail) { choose(choice) }
            },
            note: "You can change your connection later in Settings.",
            height: $height
        )
        .guidedSetupSheetSize(height)
    }

    /// The symbol, the name and the sentence of a way.
    private static func words(for choice: FirstServerChoice) -> (symbol: String, title: String, detail: String) {
        switch choice {
        case .defaultServer: ("globe", DefaultServer.name, "Use Wi-Fi or mobile data.")
        case .custom: ("server.rack", "Custom server", "Use an address you were given.")
        case .radio:
            ("antenna.radiowaves.left.and.right", "LoRa radio", "Connect without internet using a compatible radio.")
        }
    }
}

/// "Add a friend", over You’re connected, with the app's own scanner, address entry and review inside it.
/// Saving the contact, or finding it saved already, opens the conversation.
struct AddFriendSheet: View {
    let contacts: ContactsModel
    /// Opens the conversation and ends the setup.
    let openConversation: (Data) -> Void

    @ViewState private var path: [MainRoute] = []
    @ViewState private var height: CGFloat = 380

    /// The choices, and what they open.
    var body: some View {
        NavigationStack(path: $path) {
            GuidedSetupSheet(
                title: "Add a friend",
                intro: "With a friend? Scan their code. If they’re somewhere else, ask them to send you their address.",
                options: [
                    .init(
                        id: "scan", systemImage: "qrcode.viewfinder", title: "Scan QR code",
                        detail: "Scan the code on your friend’s screen."
                    ) { path = [.scanContact] },
                    .init(
                        id: "address", systemImage: "person.text.rectangle", title: "Enter an address",
                        detail: "Use the address a friend sent you."
                    ) { path = [.enterAddress(.reviewContact)] },
                ],
                height: $height
            )
            .navigationBarHiddenOnIOS()
            .navigationDestination(for: MainRoute.self) { route in
                destination(route)
            }
        }
        .guidedSetupSheetSize(height, isExpanded: !path.isEmpty)
        .pushesRoutes(on: $path)
        .environment(\.savedContactChat, SavedContactChat { openConversation(contacts.startConversation(with: $0)) })
    }

    /// The screens of Add contact that the setup uses; they lead to no other.
    @ViewBuilder
    private func destination(_ route: MainRoute) -> some View {
        switch route {
        case .scanContact: ScanQRCodeView(contacts: contacts)
        case .findByName: FindByNameView(contacts: contacts)
        case .enterAddress(let purpose):
            EnterAddressView(contacts: contacts, purpose: purpose, onOpenConversation: openConversation)
        case .reviewContact(let destination):
            ReviewContactView(contacts: contacts, destination: destination, onOpenConversation: openConversation)
        default: EmptyView()
        }
    }
}

/// "Show my code", over You’re connected: the contact card of the app.
struct MyCodeSheet: View {
    let model: MessengerModel
    @Environment(\.dismiss) private var dismiss

    /// The card with Close.
    var body: some View {
        NavigationStack {
            MyContactCardView(model: model)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Close")
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
        .presentationDetents([.large])
    }
}

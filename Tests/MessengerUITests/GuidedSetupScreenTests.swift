// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerUI
import SwiftUI
import Testing
#if os(macOS)
import AppKit
@testable import MessengerCore
import RNSKit
#endif

/// The layout and the pictures of the guided setup.
@Suite("Guided setup pages")
struct GuidedSetupPageTests {
    /// The picture has its 150 pt where there is room, shrinks before the words lose any, and goes.
    @Test func pictureYieldsFirst() throws {
        let large = try #require(GuidedSetupMetrics.art(room: 700, text: 380))
        #expect(large.height == 150 && large.top == 44)
        let less = try #require(GuidedSetupMetrics.art(room: 570, text: 380))
        #expect(less.height == 150 && less.top == 19)
        let small = try #require(GuidedSetupMetrics.art(room: 500, text: 380))
        #expect(small.top == 8 && small.height == 91)
        #expect(small.top + small.height + GuidedSetupMetrics.artGap + 380 == 500)
        #expect(GuidedSetupMetrics.art(room: 470, text: 380) == nil)
        #expect(GuidedSetupMetrics.art(room: 400, text: 900) == nil)
        // Before the first measurement it has its full size.
        #expect(GuidedSetupMetrics.art(room: .infinity, text: 0)?.height == 150)
        #expect(GuidedSetupMetrics.inset(width: 390) == 25 && GuidedSetupMetrics.inset(width: 320) == 20)
    }

    @Test func initialsFollowWholeCharacters() {
        #expect(GuidedNameStep.initials(of: "") == nil && GuidedNameStep.initials(of: "  ") == nil)
        #expect(GuidedNameStep.initials(of: "alex") == "A" && GuidedNameStep.initials(of: "Alex Rivers") == "AR")
        #expect(GuidedNameStep.initials(of: "👩‍🚀 élan") == "👩‍🚀É")
    }

    /// The title never claims a connection that is not there.
    @MainActor
    @Test func titleNeedsTheConnection() {
        #expect(GuidedReadyStep.title(isConnected: true) == "You’re connected")
        #expect(GuidedReadyStep.title(isConnected: false) == "Reconnecting…")
    }

    #if os(macOS)
    /// The app's catalog has the three images under the names the code uses, in the designer's bytes, and
    /// each opens in the size of its place. The sample code of the prototype is not in the app.
    @Test func imagesAreInTheApp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = root.appendingPathComponent("App/MagHop/Assets.xcassets")
        let design = root.appendingPathComponent("design/onboarding/Onboarding.xcassets")
        let names = GuidedSetupArt.allCases.compactMap(\.imageName)
        #expect(names.count == 3)
        for name in names {
            let set = app.appendingPathComponent("\(name).imageset")
            for (suffix, scale) in [("", 1), ("@2x", 2), ("@3x", 3)] {
                let file = "\(name)\(suffix).png"
                let data = try Data(contentsOf: set.appendingPathComponent(file))
                #expect(data == (try Data(contentsOf: design.appendingPathComponent("\(name).imageset/\(file)"))))
                let image = try #require(NSBitmapImageRep(data: data))
                #expect(image.pixelsWide == 220 * scale && image.pixelsHigh == 150 * scale && image.hasAlpha, "\(file)")
            }
        }
        let onboarding = try FileManager.default.contentsOfDirectory(atPath: app.path).filter { $0.hasPrefix("Onboarding") }
        #expect(Set(onboarding) == Set(names.map { "\($0).imageset" }))
    }
    #endif
}

#if os(macOS) && DEBUG
/// The guided setup driven by its buttons, as VoiceOver would, in a window that is never seen. The Mac
/// keeps its own setup; its window only stands in for the screen of an iPhone.
@Suite("Guided setup, step by step", .serialized)
@MainActor
struct GuidedSetupFlowTests {
    /// A window that may stay outside every display (see `MacSetupRouteTests`).
    private final class FarWindow: NSWindow {
        /// Keeps the place the test chose.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    /// An open window with the screens under test.
    @MainActor
    private final class Stage {
        let window = FarWindow(
            contentRect: CGRect(x: 0, y: 0, width: 390, height: 844), styleMask: [.titled], backing: .buffered, defer: false
        )

        /// Shows `view`.
        init(_ view: some View) {
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view
                .environment(\.magHopTheme, .pop)
                .environment(\.colorScheme, .light)
                .frame(width: 390, height: 844))
            window.alphaValue = 0
            window.orderFrontRegardless()
            window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        }

        /// Takes the window away.
        func close() {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.contentView = nil
            window.orderOut(nil)
        }

        /// The first element whose spoken words start with `label`, or are `label`, in the sheet if one is open; nil while
        /// there is none.
        func element(_ label: String, isExact: Bool = false, tries: Int = 60) async throws -> AnyObject? {
            let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
            defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
            func find(in element: AnyObject) -> AnyObject? {
                let value = (element as? NSObject)?.value(forKey: "accessibilityValue") as? String
                let words = [element.accessibilityLabel?(), value].compactMap { $0 }
                if words.contains(where: { isExact ? $0 == label : $0.hasPrefix(label) }) { return element }
                for child in element.accessibilityChildren?() ?? [] {
                    if let found = find(in: child as AnyObject) { return found }
                }
                return nil
            }
            for _ in 0..<tries {
                NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
                window.attachedSheet?.alphaValue = 0
                let shown = window.attachedSheet ?? window
                shown.contentView?.layoutSubtreeIfNeeded()
                if let content = shown.contentView, let found = find(in: content) { return found }
                try await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }

        /// Whether `label` shows now or soon.
        func shows(_ label: String) async throws -> Bool { try await element(label) != nil }

        /// Whether `label` is not there.
        func lacks(_ label: String) async throws -> Bool { try await element(label, tries: 1) == nil }

        /// Presses the element with these words, or the row that starts with them, `times` in a row.
        func press(_ label: String, times: Int = 1) async throws {
            let exact = try await element(label, isExact: true, tries: 10)
            let found = if let exact { exact } else { try #require(try await element(label), "\(label) shows") }
            for _ in 0..<times { _ = found.accessibilityPerformPress?() }
        }

        /// Types `text` in the field of the sheet with this placeholder, in place of what it has, and presses
        /// Return. The pages of a stack in a sheet can't be read as VoiceOver does here: AppKit never ends.
        func submit(_ text: String, in placeholder: String) async throws {
            func field(in view: NSView?) -> NSTextField? {
                if let field = view as? NSTextField, field.isEditable, field.placeholderAttributedString?.string == placeholder
                    || field.placeholderString == placeholder { return field }
                return view?.subviews.lazy.compactMap { field(in: $0) }.first
            }
            for _ in 0..<60 {
                if let sheet = window.attachedSheet, let found = field(in: sheet.contentView), sheet.makeFirstResponder(found),
                   let editor = found.currentEditor() as? NSTextView {
                    editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
                    try await Task.sleep(for: .milliseconds(150))
                    editor.insertNewline(nil)
                    try await Task.sleep(for: .milliseconds(150))
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            Issue.record("no field \(placeholder)")
        }

        /// Waits until the sheet has gone.
        func sheetGoes() async throws -> Bool {
            for _ in 0..<60 {
                if window.attachedSheet == nil { return true }
                try await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
    }

    /// An app whose setup is under test, and how it ended.
    @MainActor
    private final class App {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-guided-\(UUID().uuidString)")
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16))
        let model: MessengerModel
        /// The peers the setup ended with; nil stands for the chats.
        var ends: [Data?] = []

        /// Creates the app with the given settings.
        init(_ settings: AppSettings = AppSettings(), hasRadio: Bool = false) throws {
            let store = try MessengerStore(directory: directory)
            store.updateSettings(settings)
            model = MessengerModel(engine: engine, store: store)
            if hasRadio { model.radio = RadioBoard.firstChoice.radio() }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        /// Whether the engine was ever started.
        var hasStarted: Bool {
            engine.calls.contains { if case .start = $0 { true } else { false } }
        }

        /// The setup.
        func setup(start: OnboardingStart?, screen: String? = nil, isGuided: Bool = true) -> OnboardingFlow {
            OnboardingFlow(model: model, screen: screen, start: start, isGuided: isGuided) { [weak self] in self?.ends.append($0) }
        }
    }

    private let created = OnboardingStart(name: "Alex", startsAtServer: true)
    /// What a radio can’t do.
    private static let limits = "Large files may not send. Offline delivery needs a server."
    /// A failure of the first attempt.
    private static let failed = ConnectionStatus.waitingToReconnect(retryAt: Date(), reason: "Connection timed out after 10 seconds")

    // MARK: - Before the identity

    /// Welcome and its sheet create nothing; Create my identity creates one identity on two presses.
    @Test func createsTheIdentityOnce() async throws {
        let keys = IdentityStore(secrets: InMemoryKeychain())
        var starts: [OnboardingStart] = []
        let stage = Stage(IdentitySetupFlow(keyStore: keys, isGuided: true) { starts.append($0) })
        defer { stage.close() }
        #expect(try await stage.shows("Welcome to"))
        #expect(try await stage.shows("Your new identity"))
        try await stage.press("I already have an identity")
        #expect(try await stage.shows("Keep your identity"))
        #expect(try await stage.shows("Restore from backup"))
        try await stage.press("Close")
        #expect(try await stage.sheetGoes())
        try await stage.press("Get started", times: 2)
        #expect(try await stage.shows("Choose your name"))
        #expect(try await stage.shows("Your name and status are public."))
        try await stage.press("Create my identity")
        #expect(try !keys.hasKey() && starts.isEmpty, "not without a name")
    }

    /// A choice of Keep your identity opens the app's own screens over Welcome.
    @Test func opensTheRestore() async throws {
        let keys = IdentityStore(secrets: InMemoryKeychain())
        let stage = Stage(IdentitySetupFlow(keyStore: keys, isGuided: true) { _ in })
        defer { stage.close() }
        try await stage.press("I already have an identity")
        try await stage.press("Restore from backup")
        #expect(try await stage.sheetGoes())
        #expect(try await stage.shows("Choose file"))
        #expect(try !keys.hasKey())
    }

    /// iPad, Mac and iPhone Duo start with the name and its two other ways.
    @Test func otherDevicesStartWithTheName() async throws {
        let stage = Stage(IdentitySetupFlow(keyStore: IdentityStore(secrets: InMemoryKeychain())) { _ in })
        defer { stage.close() }
        #expect(try await stage.shows("Choose your name"))
        #expect(try await stage.shows("Restore from backup"))
        #expect(try await stage.lacks("Welcome to"))
        #expect(try await stage.lacks("Get started"))
        let app = try App()
        let next = Stage(app.setup(start: created, isGuided: false))
        defer { next.close() }
        #expect(try await next.shows("Choose a server"))
        #expect(try await next.lacks("Connect to MagHop"))
    }

    // MARK: - The radio

    /// iPad, Mac and iPhone Duo say what a radio can’t do in the choice, with LoRa radio selected, and not
    /// again on Add radio.
    @Test func tellsTheLimitsInTheChoice() async throws {
        let app = try App(hasRadio: true)
        let stage = Stage(app.setup(start: created, isGuided: false))
        defer { stage.close() }
        #expect(try await stage.shows("Choose a connection"))
        #expect(try await stage.lacks(Self.limits), "Prometheus One is selected")
        try await stage.press("LoRa radio")
        #expect(try await stage.shows(Self.limits))
        try await stage.press("Continue")
        #expect(try await stage.shows("Both options use LoRa"))
        #expect(try await stage.lacks(Self.limits))
    }

    /// The guided setup says it on Add radio only, also when the choice is open over the connection.
    @Test func tellsTheLimitsOnce() async throws {
        let app = try App(AppSettings(servers: .none, displayName: "Alex"))
        app.model.radio = RadioBoard.firstFailed.radio()
        let stage = Stage(app.setup(start: nil, screen: RadioBoard.firstFailed.rawValue))
        defer { stage.close() }
        try await stage.press("Choose a server")
        #expect(try await stage.shows("LoRa radio"))
        #expect(try await stage.shows("Continue"), "LoRa radio is selected")
        #expect(try await stage.lacks(Self.limits))
    }

    /// An address that never answered is the one thing to change. The same values are accepted, and go
    /// through the settings and the review to Connect.
    @Test func editsTheAddress() async throws {
        let app = try App(AppSettings(servers: .none, displayName: "Alex"))
        app.model.radio = RadioBoard.firstWiFiFailed.radio()
        let saved = app.model.radio?.configuration
        let stage = Stage(app.setup(start: nil))
        defer { stage.close() }
        #expect(try await stage.shows("Can’t reach the radio. Check its address and port."))
        #expect(try await stage.shows("Choose a server"))
        #expect(try await stage.shows("Open chats"))
        #expect(try await stage.lacks("Try again"))
        try await stage.press("Edit address")
        #expect(try await stage.shows("Port"))
        #expect(app.model.radioSetup?.host == "192.168.1.50" && app.model.radioSetup?.port == "7633")
        try await stage.press("Continue")
        #expect(try await stage.shows("Radio settings"))
        #expect(try await stage.lacks("Review your radio"))
        #expect(app.model.radio?.problem != nil, "nothing is tried before Connect")
        try await stage.press("Continue")
        #expect(try await stage.shows("Review your radio"))
        try await stage.press("Connect")
        #expect(try await stage.shows("Open chats"))
        for _ in 0..<100 where app.model.radio?.isReady != true { try await Task.sleep(for: .milliseconds(50)) }
        #expect(app.model.radio?.isReady == true && app.model.radio?.configuration == saved && app.ends.isEmpty)
    }

    /// A server that failed and a radio end on the regular Connection: in the guided setup, and in that of
    /// the other devices, also once the server connects.
    @Test(arguments: [true, false]) func endsWithBothRoutes(isGuided: Bool) async throws {
        let app = try App(hasRadio: true)
        let stage = Stage(app.setup(start: created, isGuided: isGuided))
        defer { stage.close() }
        await app.model.launch()
        try await stage.press("Connect")
        for _ in 0..<60 where !app.hasStarted { try await Task.sleep(for: .milliseconds(50)) }
        app.model.handle(.connection(Self.failed))
        #expect(try await stage.shows("Edit server"))
        app.model.radio?.use(RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode Alba"), settings: RadioBoard.settings))
        #expect(try await stage.shows("TCP servers"))
        #expect(try await stage.shows("RNode Alba"))
        #expect(try await stage.shows("Offline delivery"))
        for _ in 0..<100 where app.model.overallPhase != .connected { try await Task.sleep(for: .milliseconds(50)) }
        #expect(app.model.overallPhase == .connected && app.model.connectionPhase != .connected)
        #expect(try await stage.lacks("Back"))
        app.model.handle(.connection(.connected))
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await stage.shows("TCP servers"))
        #expect(try await stage.lacks("You’re connected"))
        #expect(try await stage.lacks("Disconnect servers"))
        #expect(app.ends.isEmpty && app.model.settings.servers.count == 1)
        try await stage.press("Open chats")
        #expect(app.ends == [nil])
    }

    // MARK: - The server

    /// VoiceOver selects an option of the choice with a press, in the setup and in Choose another server.
    @Test func selectsWithAPress() async throws {
        let app = try App()
        let stage = Stage(app.setup(start: created, isGuided: false))
        defer { stage.close() }
        #expect(try await stage.shows("Choose a server"))
        #expect(try await stage.lacks("Continue"), "Prometheus One is selected")
        try await stage.press("Custom server")
        #expect(try await stage.shows("Continue"))
        try await stage.press("Prometheus One")
        #expect(try await stage.shows("Connect"))
        #expect(try await stage.lacks("Continue"))
        try await stage.press("Custom server")
        try await stage.press("Continue")
        #expect(try await stage.shows("Connect to a server"))
        #expect(!app.hasStarted && app.ends.isEmpty)

        var edits = 0
        let other = Stage(NavigationStack {
            ChooseServerView(model: app.model, editServer: { edits += 1 }, saved: {})
        })
        defer { other.close() }
        try await other.press("Custom server")
        try await other.press("Continue")
        #expect(edits == 1)
    }

    /// Looking at the other ways saves and connects nothing, and there is no radio where none can be used.
    @Test(arguments: [false, true]) func browsingConnectsNothing(hasRadio: Bool) async throws {
        let app = try App(hasRadio: hasRadio)
        let saved = app.model.settings
        let stage = Stage(app.setup(start: created))
        defer { stage.close() }
        #expect(try await stage.shows("Connect to MagHop"))
        #expect(try await stage.shows("Prometheus One, Recommended"))
        #expect(try await stage.lacks("Back"), "the identity exists: nothing to go back to")
        try await stage.press("Other ways to connect")
        #expect(try await stage.shows("Connection options"))
        #expect(try await stage.shows("Custom server"))
        #expect(try await stage.lacks("LoRa radio") == !hasRadio)
        try await stage.press(hasRadio ? "LoRa radio" : "Custom server")
        #expect(try await stage.sheetGoes())
        #expect(try await stage.shows(hasRadio ? "Add radio" : "Connect to a server"))
        if hasRadio {
            #expect(try await stage.shows(Self.limits))
            #expect(try await stage.lacks("Both options use LoRa"), "one line under the methods")
        }
        #expect(app.model.settings == saved && !app.hasStarted && app.ends.isEmpty)
    }

    /// Connect saves the server once, waits in place and ends on You’re connected, with no peer heard.
    @Test func connects() async throws {
        let app = try App()
        let stage = Stage(app.setup(start: created))
        defer { stage.close() }
        try await stage.press("Connect", times: 2)
        #expect(try await stage.shows("Connecting…"))
        for _ in 0..<60 where !app.hasStarted { try await Task.sleep(for: .milliseconds(50)) }
        // Time for a second start, which must not come.
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.model.settings.servers.servers.map(\.host) == ["1.maghop.app"] && app.model.settings.displayName == "Alex")
        #expect(app.engine.calls.filter { if case .start = $0 { true } else { false } }.count == 1)
        #expect(try await stage.lacks("You’re connected"))
        app.model.handle(.connection(.connected))
        #expect(try await stage.shows("You’re connected"))
        #expect(app.model.peers.isEmpty && !app.model.needsSetup)
        // The app moved away for a moment: the page stays and claims nothing.
        app.model.handle(.connection(.waitingToReconnect(retryAt: Date(), reason: "The server closed the connection")))
        #expect(try await stage.shows("Reconnecting…"))
        #expect(try await stage.lacks("You’re connected"))
        #expect(try await stage.shows("Add a friend"))
        app.model.handle(.connection(.connected))
        #expect(try await stage.shows("You’re connected"))
        try await stage.press("Show my code")
        #expect(try await stage.shows("My contact card"))
        try await stage.press("Close")
        #expect(try await stage.sheetGoes())
        #expect(app.ends.isEmpty)
        try await stage.press("Open chats")
        #expect(app.ends == [nil])
    }

    /// A server that fails shows its problem; the retry that connects leads to You’re connected.
    @Test func connectsAfterARetry() async throws {
        let app = try App()
        let stage = Stage(app.setup(start: created))
        defer { stage.close() }
        await app.model.launch()
        try await stage.press("Connect")
        #expect(try await stage.shows("Connecting…"))
        app.model.handle(.connection(.waitingToReconnect(retryAt: Date(), reason: "Connection timed out after 10 seconds")))
        #expect(try await stage.shows("Server unreachable"))
        #expect(try await stage.shows("Edit server"))
        #expect(try await stage.shows("Open chats"))
        #expect(try await stage.lacks("You’re connected"))
        app.model.handle(.connection(.connected))
        #expect(try await stage.shows("You’re connected"))
        #expect(app.ends.isEmpty)
    }

    // MARK: - After a relaunch

    /// The setup goes on at the step that is missing.
    @Test func resumes() async throws {
        let missing = try App()
        let named = Stage(missing.setup(start: nil))
        defer { named.close() }
        #expect(try await named.shows("Choose your name"))
        #expect(try await named.shows("Continue"))
        #expect(try await named.lacks("Create my identity"))
        #expect(try await named.lacks("Get started"))

        let app = try App()
        try SetupName(directory: app.directory).keep("Alex", for: app.model.ownDestination)
        let stage = Stage(app.setup(start: nil))
        defer { stage.close() }
        #expect(try await stage.shows("Connect to MagHop"))
        #expect(!app.hasStarted)
    }

    /// A restored or imported identity is asked for its name, with the notice about the name alone.
    @Test(arguments: [true, false]) func asksForTheNameAgain(isImported: Bool) async throws {
        let app = try App()
        let start = OnboardingStart(
            name: "", startsAtServer: false, importedIdentity: isImported, restoredBlockedCount: isImported ? nil : 0
        )
        let stage = Stage(app.setup(start: start))
        defer { stage.close() }
        #expect(try await stage.shows(isImported ? "Identity imported" : "Identity restored"))
        #expect(try await stage.shows("Your name is public on the network. Change it in Settings."))
        #expect(try await stage.lacks("Create my identity"))
        #expect(app.model.ownStatus == OwnPersonalStatus())
    }

    /// A server that was kept is connected as it is, and the setup ends on Connection.
    @Test func keepsASavedServer() async throws {
        var settings = AppSettings()
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        let app = try App(settings)
        let stage = Stage(app.setup(start: created))
        defer { stage.close() }
        #expect(try await stage.shows("Connection"))
        #expect(try await stage.lacks("Connect to MagHop"))
        for _ in 0..<60 where !app.hasStarted { try await Task.sleep(for: .milliseconds(50)) }
        #expect(app.model.settings.servers == settings.servers && app.hasStarted)
        app.model.handle(.connection(.connected))
        #expect(try await stage.shows("Open chats"))
        #expect(try await stage.lacks("You’re connected"))
    }

    // MARK: - A friend

    /// Save in Add a friend opens the conversation, also for a contact who was saved before, who stays as it
    /// was, like the message being written.
    @Test(arguments: [false, true]) func opensTheConversation(isSaved: Bool) throws {
        let app = try App(AppSettings(endpoint: NodeEndpoint(host: "192.0.2.10", port: 4242), displayName: "Alex"))
        let maya = Data(repeating: 0xEE, count: 16)
        let contacts = ContactsModel.shared(for: app.model)
        if isSaved {
            contacts.save(maya, alias: "Maya")
            app.model.setDraft("See you at", for: maya)
        }
        let result = contacts.save(maya, alias: "")
        #expect(ReviewContactView.next(after: result, opensChat: true, returns: false) == .chat)
        #expect(contacts.startConversation(with: maya) == maya)
        #expect(contacts.contacts.count == 1 && contacts.contact(maya)?.alias == (isSaved ? "Maya" : nil))
        #expect(app.model.draft(for: maya) == (isSaved ? "See you at" : ""))
        #expect(app.model.messages(with: maya).isEmpty, "nothing is sent")
        // Our own address and a wrong one don't get that far.
        #expect(throws: ContactAddressError.self) { try contacts.parseAddress(app.model.ownDestination.hex).get() }
        #expect(throws: ContactAddressError.self) { try contacts.parseAddress("maya@example.org").get() }
        #expect(contacts.scan(app.model.ownDestination.hex) == .ownAddress)
    }

    /// Add a friend from its row to the conversation: a wrong address and our own lead nowhere, a friend is
    /// saved after the review,
    /// and the setup ends with the conversation while the notice about notifications is still due, which
    /// then opens over that conversation.
    @Test func theNotificationNoticeKeepsTheConversation() async throws {
        let app = try App()
        let notices = InstantNotifications(
            service: DemoInstantNotificationService(isOnline: true), storage: InstantNotificationStorage(directory: app.directory),
            permission: NotificationPermissionAccess(current: { .undecided }, ask: {})
        )
        app.model.enableInstantNotifications(notices)
        let stage = Stage(app.setup(start: created))
        defer { stage.close() }
        try await stage.press("Connect")
        for _ in 0..<60 where !app.hasStarted { try await Task.sleep(for: .milliseconds(50)) }
        app.model.handle(.connection(.connected))
        #expect(try await stage.shows("You’re connected"))
        try await stage.press("Add a friend, Scan")
        try await stage.press("Enter an address")
        let (address, name) = ("32 hexadecimal digits", "Local contact name")
        // Refused: the address stays in its field for the next one.
        for refused in ["maya@example.org", "ee11", app.model.ownDestination.hex] {
            #expect(throws: ContactAddressError.self) { try ContactsModel.shared(for: app.model).parseAddress(refused).get() }
            try await stage.submit(refused, in: address)
        }
        #expect(app.ends.isEmpty && ContactsModel.shared(for: app.model).contacts.isEmpty)
        let maya = Data(repeating: 0xEE, count: 16)
        try await stage.submit(maya.hex, in: address)
        #expect(app.ends.isEmpty && ContactsModel.shared(for: app.model).contacts.isEmpty, "the review comes first")
        try await stage.submit("Maya", in: name)
        for _ in 0..<60 where app.ends.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(app.ends == [maya] && ContactsModel.shared(for: app.model).contacts.map(\.destination) == [maya])
        #expect(notices.isNoticeDue, "the setup neither shows nor ends it")
    }

    /// Everywhere else the review goes on as before.
    @Test func reviewsGoOnAsBefore() {
        let maya = SavedContact(destination: Data(repeating: 0xEE, count: 16), alias: nil, savedAt: Date())
        #expect(ReviewContactView.next(after: .rejected, opensChat: true, returns: true) == .stay)
        #expect(ReviewContactView.next(after: .saved(maya), opensChat: false, returns: false) == .contact)
        #expect(ReviewContactView.next(after: .saved(maya), opensChat: false, returns: true) == .contacts)
        for returns in [false, true] {
            #expect(ReviewContactView.next(after: .alreadySaved(maya), opensChat: false, returns: returns) == .contact)
        }
    }
}
#endif

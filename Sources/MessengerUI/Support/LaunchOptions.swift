// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit

/// Launch arguments for development and automated runs.
///
/// Debug builds only: release builds ignore every launch argument, `--mock-engine` included,
/// and compile out the mock engine and its demo data, so a release app always runs the real
/// engine on the user's own data.
///
/// - `--mock-engine`: use `MockMessengerEngine` with its scripted demo network instead of the
///   real engine. Mock runs keep their own data directory and identity, apart from real data.
/// - `--reset-data`: with `--mock-engine`, deletes the mock data before starting.
/// - `--display-name NAME`: fills in the display name when it is still empty.
/// - `--open-chat HEX`: opens the conversation with this destination at launch.
/// - `--send-once TEXT`: with `--open-chat`, sends `TEXT` to that peer once it was heard and the
///   engine is connected, unless the conversation already holds a sent message with that text.
/// - `--demo-conversation`: with `--mock-engine`, sends six scripted messages to the first demo
///   peer, one ending in each delivery state (delivered, sent, waiting for a path, queued,
///   stored for delivery, not delivered), and opens that conversation.
/// - `--mock-scenario NAME`: with `--mock-engine`, the story of the demo network (see
///   `DemoScenario`): the connection stories `normal`, `quiet` (no active peers, no messages),
///   `lost`, `unreachable`, or `denied`; the offline-delivery boards `off-queued`, `off-direct`,
///   `off-direct-long`, `off-quick`, `off-waiting-path`, `off-waiting-link`,
///   `off-prepare`, `off-upload`, `off-stored`, `off-proof`, `off-no-relay`, `off-unconfirmed`,
///   `off-declined` (each opens Alice's chat and sends one message), `off-check`, `off-batch`,
///   `off-done`, `off-updated`, `off-sync-none`, `off-sync-fail` (Chats), `off-late` (Alice's
///   chat with a late relay batch at the bottom), `off-info`, `off-received`, `off-overnight`
///   (Message info), `off-route`, `off-auto-route`, `off-no-route` (Connection); `composer` (Alice's chat of the composer
///   boards); `contact-link` (the usual network with a direct link open to Alice); and
///   `attachments` (Alice's chat of the attachment boards: received photo, file and Codec2 voice
///   note, a refused incoming message, a relay with a 256 KB limit, and our own photo, files
///   and a message refused as too large, sent at launch); `unread` (the usual network plus twelve new
///   messages from Alice that stay unread in Chats, and one more six seconds after launch);
///   `servers` (with `--display-name`, the usual network with the three servers of the server
///   boards, two connected and one waiting to retry; opens Connection); `active-peers` (those
///   servers with the four people of the active peer boards); `peer-search` and `peer-search-quiet`
///   (those servers with the 34 people of the search boards, heard lately or longer ago);
///   `saved-contacts` (the usual network where the people of the Contacts boards were heard); the
///   relay choice boards `off-relays` (five heard relays, Automatic with the MagHop inbox),
///   `off-relays-any` (Prefer MagHop inboxes off), `off-relays-fallback` (the MagHop inbox not
///   heard), `off-relays-off` (Relay selection Off), `off-relays-none` (no relay heard), `off-relay-specific` (Home Relay chosen, North Ridge collected for 24 hours),
///   `off-relay-pending` (an address not heard yet), `off-relay-quiet` (Home Relay not
///   responding), for the relay screens.
/// - `--no-notification-prompt`: never asks for notification permission (screenshots).
/// - `--instant-notifications STATE`: gives a debug build on iPhone, iPad and iPhone Duo Instant
///   notifications, with `--mock-engine` and a stand-in for the server: `demo` (nothing decided yet, with
///   the system's own permission), or a fixed state for `--screen notifications`: `on`, `quiet`,
///   `off`, `pending`, `removing`, `other`, `denied`, `ask`, and `notice` or `update` for Get
///   messages sooner (see `InstantNotificationEnvironment`). `local`, with the real engine, uses
///   the service that `tools/local` of maghop-notifier runs on this Mac. Without it a
///   debug build does not have the feature, and none ever reaches the service on MagHop's server.
/// - `--attach-sample NAME`: with `--mock-engine`, puts a draft of the attachment boards in
///   Alice's composer: `photo` (the photo at Small), `mixed` (the photo and two files),
///   `medium` (the photo at Medium, over the relay limit), `original` (at Original, over 1 MB), or
///   `none` (no draft and nothing sent at launch).
/// - `--draft TEXT`: with `--open-chat`, puts `TEXT` in the composer.
/// - `--duo-poses LIST`: with `--mock-engine`, goes through these poses of iPhone Duo on an
///   iPhone, each at its size in the design scaled to fit the screen: `closed`, `open`, `book`, `seated`,
///   `typing` (seated, with the room an open keyboard leaves).
/// - `--duo-interval SECONDS`: with `--duo-poses`, the time in each pose (5 s).
/// - `--draft-sample NAME`: puts a draft of the composer boards in the composer: `everyday`,
///   `near` (80% of the limit), `warning` (95%), `exact` (the limit), `over` (42 characters
///   over), or `over-one` (one joined emoji over). With `--mock-engine` it opens Alice's chat
///   unless `--open-chat` names another.
/// - `--draft-bytes N`: puts field notes of exactly `N` UTF-8 bytes in the composer, like
///   `--draft-sample`.
/// - `--auto-retry SECONDS`: with `--mock-engine`, presses Try again once, `SECONDS` after launch
///   or as soon as it is offered after that: on the first message of the open chat that offers
///   it, or else on the failed check for messages in Chats. For screenshots of the recovery
///   boards.
/// - `--screen NAME`: opens a screen at launch, for screenshots: `setup-choice` (the setup at
///   Choose a server), `setup-choice-custom` (the same with Custom server selected),
///   `setup-server` (the custom form, empty), `setup-server-filled` (with a documentation
///   address), `setup-lan` (with a `.local` server and its hint), `setup-connect` (presses Connect
///   on the documentation address). On iPhone, which has the guided setup (design/onboarding),
///   `setup-choice` is Connect to MagHop, and these open the rest of it: `setup-welcome`,
///   `setup-name` and `setup-keep-identity` (with `--mock-engine`), `setup-connecting`,
///   `setup-options` (Connection options; also `setup-choice-custom`), and with `--display-name`
///   `setup-ready` (You’re connected), `setup-add-friend` and `setup-my-code`. iPad, Mac and iPhone
///   Duo show the step of their own setup for them. `connection`, `servers`, `server-order` and
///   `server-order-connection` (with `--mock-engine`, Servers and Connection with the second server
///   lifted over the first, as during a drag), the active peer boards `peers-server`, `peers-list`
///   and `peers-connection` (the lists), `peers-actions`, `peers-new`, `peers-saved`, `peers-blocked`,
///   `peers-unnamed`, `peers-review`, `peers-name`, `peers-added`, `peers-unblock` and
///   `peers-offline` (see `ActivePeerScreenshot`), the radio boards `radio-…` (see `RadioBoard`), the
///   search boards `peer-search-…`,
///   `connection-retry` and `new-from-peers` (see
///   `PeerSearchBoard`), the Contacts boards `contacts` and `contacts-…` (see
///   `SavedContactBoard`), Share contact and the contact cards `contact-share…` and
///   `contact-card…` (see `SharedContactBoard`), `settings`, `licenses`, `license-gpl`,
///   `license-exception`, `license-notice`, `appearance`, the relay choice
///   `offline-delivery`, `choose-relay`, `relay-address`, `relay-detail` (a heard relay other than
///   the current one), `relay-confirm` (Use this relay? for it), `relay-automatic` (Use
///   Automatic?), `relay-stop-previous` (Stop checking the previous relay?), `edit-name`,
///   `privacy`, `profile`, `profile-crop`, `profile-edit`, `profile-remove`, `profile-privacy`,
///   `status-edit`, `status-clear`, `status-over` and `status-privacy` (the Personal status editor
///   on a sample note, cleared, over the limit, and with Status privacy open), `status-everyone`,
///   `status-contacts`, `status-chats`, `status-nobody` and `status-empty` (My profile with a status
///   for each audience, and without one),
///   `new-chat`, `add-contact`, `find-name`, `enter-address`, `review-contact`, the contact card
///   `my-card`, `my-card-copied`, `my-card-unnamed`, `my-card-pending`, `my-card-share`, the
///   deletion flow `delete-identity` (the alert), `identity-deleted` and `identity-delete-failed`
///   (with `--mock-engine`, they really run the deletion of the mock identity; the second makes
///   the key removal fail), `backup-first` (the alert, then Back up first), the backup export
///   `backup`, `backup-password`, `backup-mismatch`, `backup-ready`, `backup-exporter`,
///   `backup-saved`, `backup-failed` (see `BackupScreenshot`), the Settings import
///   `settings-import-pin`, `-source`, `-paste`, `-replace`, `-replace-alert` and the problems
///   `settings-import-duplicate`, `-invalid`, `-unreadable`, `-encrypted` (with `--mock-engine`,
///   also on the Mac, on a public sample key; see `ImportScreenshot`), the first-launch choice and restore
///   `setup-identity`, `restore-file`, `restore-wrong-file`, `restore-password`,
///   `restore-wrong-password`, `restore-confirm` (with `--mock-engine`, on a throwaway in-memory
///   key store with a sample backup; see `IdentitySetupScreenshot`), or, with `--open-chat`,
///   `contact`, `message-info` (the first late message of the chat, else our latest message),
///   `sent-info` (the same, for the receipt scenarios `off-receipt…`), `delete-message` (Delete this
///   message? open for the first failed message of the chat) or `message-deleted` (with
///   `--mock-engine`, deletes that message once it failed). See `IdentityScreenshot`. With
///   `--mock-engine`, the App Lock states `app-lock-privacy` (Settings → Privacy), `app-lock`
///   (App Lock off), `app-lock-setup` (Create PIN), `app-lock-on` (PIN & Face ID),
///   `app-lock-verify` (Enter current PIN), `app-lock-delay` (Lock after), the lock screens
///   `app-lock-locked` (Face ID), `app-lock-pin`, `app-lock-unavailable` (Face ID can't run),
///   `app-lock-delayed` (the wait after six wrong PINs), `app-lock-forgot` (Forgot your PIN?),
///   `app-lock-erase` (Erase local data?) and the app switcher cover `app-lock-cover` run on a throwaway in-memory lock with a simulated
///   Face ID (see `AppLockEnvironment`). With `--mock-engine`, the block, report, help and mute
///   states of `SafetyScreenshot` (`safety-chat`, `report-review`, `blocked-contacts`, `help`, …).
///   With `--mock-engine`, the reply and reaction states of `ReferenceScreenshot` in Maya Chen's
///   chat: `reply-strip`, `reply-quote`, `reaction-bar`, `reaction-chips`, `reactions-sheet` and
///   `reaction-failed`, `reference-photo` (with a photo from Maya).
///   With `--mock-engine`, `notifications` (Settings → Notifications) and the Notification
///   previews picker `notification-previews`, `notification-previews-name` and
///   `notification-previews-hidden`, on a throwaway preview choice (see
///   `NotificationPreviewEnvironment`). With `--instant-notifications`, also `instant-details`
///   (What our server sees) and `instant-server` (Add MagHop server).
///   `launch-MS` (for example `launch-300`) holds the
///   launch canvas at that frame of the launch animation, in milliseconds, and loads nothing.
///
/// Without an identity the app asks to create one or restore a backup. A mock run with any of
/// the options above that open a screen or act at launch creates its identity at once instead.
public struct MessengerLaunchOptions: Equatable, Sendable {
    /// Whether to use the mock engine.
    public var useMockEngine = false
    /// Whether to delete the mock data before starting.
    public var resetData = false
    /// Display name to fill in when it is still empty.
    public var displayName: String?
    /// Conversation to open at launch.
    public var openChat: Data?
    /// Text to send once to `openChat`.
    public var sendOnce: String?
    /// Whether to play the scripted demo conversation.
    public var demoConversation = false
    /// Screen to open at launch.
    public var screen: String?
    /// Whether that screen is a step of the first setup.
    var opensSetup: Bool {
        #if DEBUG
        if RadioBoard(screen: screen)?.isFirstSetup == true { return true }
        #endif
        return screen?.hasPrefix("setup") == true
    }
    #if DEBUG
    /// Connection story of the mock's demo network (debug builds only).
    public var mockScenario: DemoScenario = .normal
    #endif
    /// Text to put in the composer of `openChat`.
    public var draft: String?
    /// Seconds after which Try again is pressed once, for screenshots of the recovery boards.
    public var autoRetryAfter: TimeInterval?
    /// Events a second the mock records in a full activity log (`--activity-rate`).
    public var activityRate: Double?
    /// The state of Instant notifications to play with the mock engine, or `local` for the service on
    /// this Mac with the real engine (`--instant-notifications`); with nil only a trial app has the feature.
    var instantNotifications: String?
    /// The attachment draft sample to put in the composer (`--attach-sample`).
    public var attachSample: String?
    /// The window size the iPad layout is measured at, scaled to fit the screen
    /// (`--window-size 1194x834`), for screenshots of every width on a simulator that cannot
    /// rotate or resize its window. nil measures the real window.
    public var windowSize: CGSize?
    /// The poses of iPhone Duo to go through on an iPhone, one after the other and then again
    /// (`--duo-poses closed,open,seated`), to test changes of arrangement on a simulator without
    /// a fold. nil uses the real device.
    var duoPoses: [DuoPose]?
    /// The seconds between two poses (`--duo-interval`).
    var duoPoseInterval: TimeInterval = 5

    /// Whether a mock run without an identity creates one at once instead of showing the choice
    /// between a new identity and a backup: automated runs that open a screen or act at launch.
    /// Real runs and plain mock runs always ask.
    public var createsMockIdentity: Bool {
        useMockEngine && (resetData || displayName != nil || screen != nil || openChat != nil || sendOnce != nil || demoConversation)
    }

    /// The frame of the launch animation to hold, in milliseconds, for `--screen launch-MS`.
    public var launchFrame: Double? {
        guard let screen, screen.hasPrefix("launch-") else { return nil }
        return Double(screen.dropFirst("launch-".count))
    }

    /// Creates options with nothing enabled.
    public init() {}

    /// Reads the options from the process arguments.
    /// Release builds ignore them all and return the options with nothing enabled.
    public init(arguments: [String]) {
        #if DEBUG
        useMockEngine = arguments.contains("--mock-engine")
        resetData = useMockEngine && arguments.contains("--reset-data")
        displayName = Self.value(after: "--display-name", in: arguments)
        openChat = Self.value(after: "--open-chat", in: arguments).flatMap { Data(hex: $0) }.flatMap {
            $0.count == 16 ? $0 : nil
        }
        sendOnce = Self.value(after: "--send-once", in: arguments)
        demoConversation = useMockEngine && arguments.contains("--demo-conversation")
        screen = Self.value(after: "--screen", in: arguments)
        mockScenario = Self.value(after: "--mock-scenario", in: arguments).flatMap(DemoScenario.init(rawValue:)) ?? .normal
        draft = Self.value(after: "--draft", in: arguments)
        if let name = Self.value(after: "--draft-sample", in: arguments) {
            draft = DemoNetwork.draftSample(named: name) ?? draft
        }
        if let bytes = Self.value(after: "--draft-bytes", in: arguments).flatMap(Int.init), bytes > 0, bytes <= 1_000_000 {
            draft = DemoNetwork.fieldReport(bytes: bytes)
        }
        if useMockEngine {
            attachSample = Self.value(after: "--attach-sample", in: arguments)
        }
        // Also with the real engine, for `local`; the demo states ask for the mock engine themselves.
        instantNotifications = Self.value(after: "--instant-notifications", in: arguments)
        windowSize = Self.value(after: "--window-size", in: arguments).flatMap(Self.size)
        if useMockEngine {
            duoPoses = Self.value(after: "--duo-poses", in: arguments).map {
                $0.split(separator: ",").compactMap { DuoPose(rawValue: String($0)) }
            }
        }
        if let seconds = Self.value(after: "--duo-interval", in: arguments).flatMap(Double.init), seconds >= 0.1 {
            duoPoseInterval = seconds
        }
        if useMockEngine, let seconds = Self.value(after: "--auto-retry", in: arguments).flatMap(Double.init), seconds >= 0 {
            autoRetryAfter = seconds
        }
        if useMockEngine, let rate = Self.value(after: "--activity-rate", in: arguments).flatMap(Double.init), (0.01...1000).contains(rate) {
            activityRate = rate
        }
        let alice = DemoNetwork.peers[0].destination
        if demoConversation {
            openChat = alice
        }
        if useMockEngine {
            if openChat == nil, mockScenario.opensConversation || draft != nil || attachSample != nil {
                openChat = alice
            }
            if sendOnce == nil, mockScenario.sendsOfflineMessage {
                sendOnce = DemoNetwork.offlineOutgoing
            }
            if screen == nil, mockScenario.opensMessageInfo {
                screen = "message-info"
            }
            if screen == nil, mockScenario.opensConnection {
                screen = "connection"
            }
            if screen?.hasPrefix("server-order") == true, mockScenario == .normal {
                mockScenario = .servers
            }
            if let board = RadioBoard(screen: screen) {
                mockScenario = board.scenario
            }
            if ActivePeerScreenshot(screen: screen) != nil {
                mockScenario = .activePeers
            }
            if let board = PeerSearchBoard(screen: screen) {
                mockScenario = board.scenario
            }
            if SavedContactBoard(screen: screen) != nil || SharedContactBoard(screen: screen) != nil {
                mockScenario = .savedContacts
            }
            if RadioSendBoard(screen: screen) != nil {
                mockScenario = .radioSend
            }
        }
        #endif
    }

    /// The options of the running process.
    public static var current: MessengerLaunchOptions {
        MessengerLaunchOptions(arguments: ProcessInfo.processInfo.arguments)
    }

    /// A `WIDTHxHEIGHT` size in points, each from 320 to 4000; nil otherwise.
    private static func size(_ text: String) -> CGSize? {
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy({ (320...4000).contains($0) }) else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }

    /// The argument that follows `flag`, or nil when the flag is missing or last.
    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        let value = arguments[index + 1]
        return value.isEmpty ? nil : value
    }
}

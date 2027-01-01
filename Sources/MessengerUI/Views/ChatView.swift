// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A conversation (`mvp-messages-*`, `mvp-draft-*`, `mvp-access-*`, `mvp-offline-send-*`,
/// `mvp-offline-recovery-*`, `mvp-offline-details-*` and `mvp-contact-*` boards): a header with
/// the avatar and its open-link badge, the name and the link or last-heard status, which opens
/// the contact details; day chips; stable
/// bubbles with one receipt or time line under each, the note of offline delivery; Try again
/// and the trash button under a failed message (`mvp-failed-message-*`), with the Delete this
/// message? alert and the "Message deleted." notice; signature warnings for received messages;
/// late messages that open Message info; and the composer with its length ring. Replies
/// (`mvp-replies-*`, `mvp-reply-details-*`): swipe right or Reply selects a target, shown above
/// the composer; a reply's quote jumps to its original, outlined briefly, with Back to reply.
/// Reactions (`mvp-reactions-*`, `mvp-reaction-states-*`): a long press opens the message menu
/// with the quick bar; chips open Reactions; More reactions opens the emoji picker.
struct ChatView: View {
    @Bindable var model: MessengerModel
    /// The peer's destination hash.
    let destination: Data
    /// Opens the contact details, from the header.
    var openContact: (() -> Void)?
    /// Opens Message info for a late message.
    var openMessageInfo: ((UUID) -> Void)?
    /// Carries out what the contact card of a message shows as its button.
    var openSharedContact: ((UUID, SharedContactAction) -> Void)?
    /// What the chat confirms for a moment after a card was saved.
    var contactNotice: Binding<ContactNotice?> = .constant(nil)
    /// Opens Delete this message? for the first deletable message once it shows, for
    /// screenshots (`--screen delete-message`).
    var promptsDeletionAtLaunch = false
    /// A block or report state to open at launch, for screenshots.
    var safetyScreenshot: SafetyScreenshot?
    /// A reply or reaction state to open at launch, for screenshots.
    var referenceScreenshot: ReferenceScreenshot?
    /// The message to open at, centered and outlined briefly, like the original of a reply (a
    /// result of Chats search in message text).
    var focusMessageID: UUID?
    /// The words of that search, highlighted in the message.
    var focusQuery = ""
    /// The number of the focus request: a change with the chat already open scrolls to the
    /// message again (Show in chat, a second hit in the same chat).
    var focusSequence = 0

    /// The peer and title shown, which change only with this peer (not with every announce).
    @ViewState private var presentation: ChatPeerPresentation
    /// The composer's text. It lives in its own observable object so that typing re-renders
    /// only the composer, not the conversation above it.
    @ViewState private var composerDraft: ComposerDraft
    /// The open Block, Unblock or Delete chat confirmation (RM-064).
    @ViewState private var safetyRequest: SafetyRequest?
    /// The report being composed.
    @ViewState private var reportStart: ReportStart?
    /// Invalidly signed messages whose body the user chose to show.
    @ViewState private var revealed: Set<UUID> = []
    /// The delivery state of each outgoing message as last seen, to announce changes once.
    @ViewState private var knownDeliveries: [UUID: DeliveryState] = [:]
    /// What VoiceOver heard about the texts that wait because of our radio.
    @ViewState private var radioWaits = RadioWaitAnnouncements()
    /// Whether the conversation is the screen on top, so delivery changes are announced.
    @ViewState private var isOnScreen = false
    /// Whether the conversation was closed because a sheet covers it, on iPhone Duo.
    @ViewState private var isClosedBehindSheet = false
    @Environment(\.isConversationCovered) private var isCovered
    /// The message whose deletion waits for the user's confirmation in the alert.
    @ViewState private var pendingDeletion: DeletionRequest?
    /// Whether the alert was opened for the launch argument already.
    @ViewState private var promptedAtLaunch = false
    /// The sentence above the composer, such as "Message deleted."; nil hides it.
    @ViewState private var composerNotice: String?
    /// Whether the draft is on its way to the model, so that a second tap does not send it again.
    @ViewState private var isHandingOver = false
    /// Hides that sentence after a moment; replaced by each new one.
    @ViewState private var noticeTask: Task<Void, Never>?
    /// The photo, files and voice note of the draft. Its video is the model's (`wholeDraft`).
    @ViewState private var attachments: AttachmentDraft
    /// The attach menu, pickers, recorder and confirmations.
    @ViewState private var attach = AttachFlow()
    /// What a bubble asked to open, for the presenter.
    @ViewState private var attachmentRequest: (message: UUID, request: AttachmentRequest)?
    /// The messages that were unread when the conversation opened, captured before the
    /// conversation marks them read (RM-062). The divider above the first keeps their count for
    /// the visit; without any, the conversation opens at the latest message.
    @ViewState private var unread: ConversationUnread
    /// The ids seen so far, to tell a batch of new arrivals.
    @ViewState private var knownIDs: Set<UUID>
    /// Whether the end of the conversation is within 44 pt, so new arrivals are followed.
    @ViewState private var isNearBottom: Bool
    /// Whether the reader is dragging the conversation; arrivals are not followed meanwhile.
    @ViewState private var isDragging = false
    /// Whether the whole conversation is visible, so nothing scrolls it (see `scroll`). Always
    /// false on the Mac.
    @ViewState private var contentFits = false
    /// The rows on screen on iPhone and iPad, to tell which new messages were seen.
    @ViewState private var visibleRows = ConversationVisibleRows()
    /// Incoming messages that arrived below the viewport and were not seen yet, in order.
    @ViewState private var pendingNew: [UUID] = []
    /// The row the scroll view keeps in place when rows are inserted above it, such as a message
    /// of a batch that goes to its place by send time.
    @ViewState private var scrollAnchor: AnyHashable?
    /// Where the conversation is being read, kept while iPhone Duo or an iPad window changes
    /// width; it follows nothing on other iPhones and on the Mac.
    @ViewState private var reading = ConversationReading()
    /// Brings the reading position back after a new width; replaced by each further one.
    @ViewState private var holdTask: Task<Void, Never>?
    /// The row where the conversation opens, and at which point, unless it opens at its end or where
    /// it was being read before a layout change. Used while `reading` is on its way there.
    @ViewState private var openingRow: (id: AnyHashable, anchor: UnitPoint)?
    /// Whether the opening position was applied; the conversation stays hidden until then, so
    /// the first frame already shows it.
    @ViewState private var isPositioned = false
    /// A message to scroll to: the original of a reply, outlined, or the reply again.
    @ViewState private var scrollRequest: ScrollRequest?
    /// Whether Jump to latest message shows.
    @ViewState private var jump = JumpToLatest()
    @Environment(\.jumpToLatestChanged) private var jumpChanged
    /// Counts the taps on Jump to latest message.
    @ViewState private var latestRequests = 0
    /// Keeps a message, or the end, in its place after a jump to it; replaced by each further jump.
    @ViewState private var revealTask: Task<Void, Never>?
    /// The message of a jump, for about a second: the only row that is measured, so that scrolling
    /// costs nothing.
    @ViewState private var revealTarget: UUID?
    /// The original outlined briefly after a jump from its reply.
    @ViewState private var highlighted: UUID?
    /// The reply that Back to reply returns to, after a jump to its original.
    @ViewState private var backToReply: UUID?
    /// Whether Search in chat shows its field and results (RM-088).
    @ViewState private var isSearching = false
    /// The words of Search in chat, kept while a result is open.
    @ViewState private var searchQuery = ""
    /// Whether a search result is open, with Search results and Done above the conversation.
    @ViewState private var showsSearchResult = false
    /// The open message menu with the quick reaction bar.
    @ViewState private var menuRequest: MessageMenuRequest?
    /// The message whose menu opens next (Change reaction, screenshots).
    @ViewState private var menuTrigger: UUID?
    /// When the menu last opened: the release of its long press must not open the bubble.
    @ViewState private var menuOpenedAt = Date.distantPast
    /// The message of the open emoji picker (More reactions).
    @ViewState private var pickerTarget: MessageTarget?
    /// The message of the open Reactions sheet.
    @ViewState private var reactionsTarget: MessageTarget?
    #if os(iOS)
    /// Whether the composer's field is focused (it is a UIKit text view on iOS).
    @ViewState private var inputFocused = false
    #else
    @FocusState private var inputFocused: Bool
    #endif
    /// The VoiceOver focus: a message, its trash button, or the chat header.
    @AccessibilityFocusState private var accessibilityFocus: ChatFocus?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.conversationColors) private var colors
    /// Where conversations were being read, kept across iPad layout changes; nil on iPhone.
    @Environment(\.conversationAnchors) private var anchors
    /// The iPad window layout: the leading header and 20 pt margins beside Chats; nil on iPhone.
    @Environment(\.windowLayout) private var windowLayout
    /// Whether the app runs on iPhone Duo, which has a toolbar of its own.
    @Environment(\.isDuo) private var isDuo
    /// The halves of a seated iPhone Duo with their free space; nil in every other pose and on
    /// every other device.
    @Environment(\.duoSeating) private var duoSeating
    /// The height of the composer, or of the footer in its place, on a seated iPhone Duo.
    @ViewState private var composerHeight: CGFloat = 0
    /// Shows or hides Chats beside the conversation on iPad; nil in the stack and on iPhone.
    @Environment(\.toggleSidebar) private var toggleSidebar
    /// Where VoiceOver focus goes back after the contact details closed beside the conversation.
    @Environment(\.padFocusReturn) private var padFocusReturn
    /// Whether the contact details are open beside the conversation on iPad, for Info.
    @Environment(\.isContactPaneOpen) private var isContactPaneOpen
    /// Asks the open Search in chat field to take the keyboard again (Command-F while open).
    @ViewState private var searchFieldRequest = 0

    /// The composer's text, for actions. Reading it in `body` would make every keystroke
    /// re-render the conversation, so views that show it read `composerDraft` themselves.
    private var draft: String {
        get { composerDraft.text }
        nonmutating set { composerDraft.text = newValue }
    }

    /// Creates the conversation with the draft left in it earlier.
    init(
        model: MessengerModel,
        destination: Data,
        openContact: (() -> Void)? = nil,
        openMessageInfo: ((UUID) -> Void)? = nil,
        openSharedContact: ((UUID, SharedContactAction) -> Void)? = nil,
        contactNotice: Binding<ContactNotice?> = .constant(nil),
        promptsDeletionAtLaunch: Bool = false,
        safetyScreenshot: SafetyScreenshot? = nil,
        referenceScreenshot: ReferenceScreenshot? = nil,
        focusMessageID: UUID? = nil,
        focusQuery: String = "",
        focusSequence: Int = 0
    ) {
        self.model = model
        self.destination = destination
        self.openContact = openContact
        self.openMessageInfo = openMessageInfo
        self.openSharedContact = openSharedContact
        self.contactNotice = contactNotice
        self.promptsDeletionAtLaunch = promptsDeletionAtLaunch
        self.safetyScreenshot = safetyScreenshot
        self.referenceScreenshot = referenceScreenshot
        self.focusMessageID = focusMessageID
        self.focusQuery = focusQuery
        self.focusSequence = focusSequence
        _composerDraft = ViewState(initialValue: ComposerDraft(text: model.draft(for: destination)) { [model] text in
            model.setDraft(text, for: destination)
        })
        _attachments = ViewState(initialValue: model.attachmentDraft(for: destination).with(video: nil))
        _presentation = ViewState(initialValue: ChatPeerPresentation(model: model, destination: destination))
        // Captured here, before `openConversation` marks the conversation read on appear.
        let messages = model.messages(with: destination)
        // Not observed: the stack builds this view, and observing the peer list here would
        // rebuild and re-render the conversation on every announce heard.
        let unreadCount = model.peerWithoutObserving(destination)?.unreadCount ?? 0
        let unread = ConversationUnread(messages: messages, unreadCount: unreadCount)
        _unread = ViewState(initialValue: unread)
        _knownIDs = ViewState(initialValue: Set(messages.map(\.id)))
        _isNearBottom = ViewState(initialValue: unread.firstID == nil)
    }

    /// The scroll id of the end of the conversation, below the messages and transfer cards.
    private static let bottomID = "conversation-bottom"
    /// The scroll id of the unread divider.
    private static let unreadID = "unread-divider"
    /// The room of the unread divider above its message.
    private static let dividerRoom: CGFloat = 52

    /// The scroll id of the day chip above a message.
    private static func dayID(_ message: UUID) -> AnyHashable {
        AnyHashable("day-\(message.uuidString)")
    }

    /// The messages, scrolled to the latest, with the composer below.
    var body: some View {
        let messages = model.messages(with: destination)
        let peer = presentation.peer
        let title = presentation.title
        // To the minute, so rows compare equal between renders within the same minute.
        let now = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
        let firstOfDay = ConversationDays.firstOfDay(in: messages)
        let deliveredLater = ConversationLateness.deliveredLater(in: messages)
        let safety = model.conversationSafety(with: destination)
        let rows = RowContext(
            peer: peer, now: now, firstOfDay: firstOfDay, deliveredLater: deliveredLater, isReadOnly: safety.isReadOnly
        )
        let lowerHalf = self.lowerHalf
        let lowerMessage = self.lowerMessage(in: messages)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if safety == .firstContact {
                        FirstContactBanner(
                            name: title,
                            addContact: { addContact() },
                            block: { safetyRequest = .block(destination) },
                            report: { reportStart = ReportStart(destination: destination) }
                        )
                        .padding(.bottom, 6)
                    }
                    if model.offersContactBeforeFirstMessage(with: destination) {
                        FirstContactBanner(name: title, addContact: { addContact() })
                            .padding(.bottom, 6)
                    }
                    if messages.isEmpty {
                        EmptyStateView(
                            systemImage: "text.bubble",
                            title: "Start a conversation",
                            message: "Your first message will appear here."
                        )
                        .padding(.top, 40)
                    }
                    // Seated, iPhone Duo shows the latest message below the fold instead.
                    ForEach(lowerMessage == nil ? messages : messages.dropLast()) { message in
                        rowHeading(for: message, in: rows)
                        messageRow(message, in: rows)
                        .equatable()
                        .id(AnyHashable(message.id))
                        .readingRow(AnyHashable(message.id), in: followedReading) { holdPosition(proxy) }
                        .background {
                            // Behind the row, so that the row stays the same view.
                            if revealTarget == message.id {
                                RevealProbe(message: message.id, rows: visibleRows)
                            }
                        }
                        #if os(macOS)
                        .onAppear {
                            // Seen: it leaves the live count.
                            pendingNew.removeAll { $0 == message.id }
                        }
                        #endif
                    }
                    if lowerMessage == nil {
                        transferCards
                    }
                    // The end of the conversation.
                    Color.clear
                        .frame(height: 1)
                        .id(AnyHashable(Self.bottomID))
                        .accessibilityHidden(true)
                }
                .scrollTargetLayout()
                #if os(macOS)
                .padding(.vertical, 12)
                // The reading column, centered up to 820 pt (design/macos/README.md).
                .conversationMargins()
                #else
                // Up to 720 pt of content, centered in a wider window; wider than any iPhone.
                .frame(maxWidth: ConversationLayout.readingWidth)
                // 20 pt beside Chats on iPad, 16 pt in a single column as on iPhone.
                .padding(.horizontal, ConversationLayout.sideMargin(for: windowLayout))
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                #endif
                .coordinateSpace(.named(ConversationReading.space))
                .environment(\.searchMatchHighlight, focusMessageID.map { SearchMatchHighlight(messageID: $0, query: focusQuery) })
            }
            .scrollDismissesKeyboard(.interactively)
            // One for the conversation: one in each row would cost time while it scrolls.
            .sensoryFeedback(.impact(weight: .medium), trigger: menuOpenedAt)
            .modifier(ScrollBottomTracking(isNearBottom: $isNearBottom, isDragging: $isDragging, contentFits: $contentFits) { animated in
                // The keyboard opened or the composer grew while the reader was at the end, or
                // the conversation outgrew the screen: the latest message stays just above the
                // composer. While a new width is laid out the rows have no height yet, and the end can
                // seem to be on screen: `holdPosition` keeps the reader's place, also at the end.
                guard !reading.isHeld else { return }
                scrollToBottom(proxy, animated: animated && isPositioned)
            } dragged: {
                endReveal()
                visibleRows.leavesEnd()
                reading.arrive()
            } moved: { viewport in
                let isPushed = visibleRows.viewport.map { viewport.pushesEndAway(after: $0) } ?? false
                visibleRows.viewport = viewport
                if isPushed {
                    // Once the message is handled too, which starts the way to the end. Before, the
                    // button showed for a moment with every message.
                    Task { @MainActor in updateJump() }
                } else {
                    updateJump()
                }
            })
            .readingViewport(followedReading, hasLatest: lowerMessage == nil) {
                holdPosition(proxy)
            } moved: {
                recordAnchor()
            }
            // A message delivered later inserts above the reader without moving what they read.
            .scrollPosition(id: $scrollAnchor)
            #if os(iOS)
            // Seen: a new message leaves the live count once half of it shows above the
            // composer. The lazy stack also builds rows below the screen, so a built row was
            // not necessarily seen.
            .onScrollTargetVisibilityChange(idType: AnyHashable.self, threshold: 0.5) { ids in
                visibleRows.ids = Set(ids)
                // Rows that pass by while a new width is laid out were not seen.
                if !pendingNew.isEmpty, !reading.isHeld {
                    pendingNew.removeAll { visibleRows.ids.contains(AnyHashable($0)) }
                }
            }
            #endif
            .opacity(isPositioned || messages.isEmpty ? 1 : 0)
            // 8 pt above the composer, as Jump to latest message: the space of its inset.
            .overlay(alignment: .bottom) {
                if !pendingNew.isEmpty {
                    NewMessagesButton(count: pendingNew.count) {
                        jumpToFirstNew(proxy)
                    }
                    .padding(.horizontal, JumpToLatest.labelMargin)
                    .transition(.opacity)
                } else if let reply = backToReply {
                    BackToReplyButton {
                        backToReply = nil
                        scrollRequest = ScrollRequest(id: reply, highlights: false)
                    }
                    .padding(.horizontal, JumpToLatest.labelMargin)
                    .transition(.opacity)
                }
            }
            .overlay {
                if isSearching {
                    ChatSearchPanel(
                        model: model,
                        destination: destination,
                        query: $searchQuery,
                        focusRequest: searchFieldRequest,
                        select: { match in
                            openSearchResult(match)
                        },
                        cancel: {
                            endSearch()
                        },
                        escape: windowLayout == nil ? nil : {
                            // Escape on iPad: the keyboard goes back to the composer.
                            endSearch()
                            if !safety.isReadOnly {
                                inputFocused = true
                            }
                        }
                    )
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if showsSearchResult, !isSearching {
                    ChatSearchResultBar {
                        isSearching = true
                    } done: {
                        endSearch()
                    }
                }
            }
            .onChange(of: focusSequence) { _, _ in
                // A new request in the open chat: reveal and outline the message once.
                if let focusMessageID, messages.contains(where: { $0.id == focusMessageID }) {
                    scrollRequest = ScrollRequest(id: focusMessageID, highlights: true)
                }
            }
            .onChange(of: scrollRequest) { _, request in
                guard let request else { return }
                scrollRequest = nil
                reveal(request, proxy: proxy)
            }
            .onChange(of: latestRequests) {
                jumpToLatest(proxy)
            }
            .onAppear {
                promptDeletionForScreenshot(in: messages)
            }
            .task {
                #if os(iOS)
                // The task runs again each time the conversation shows again, as after contact
                // details; only the first time opens it.
                if isPositioned {
                    keepPosition(proxy)
                    return
                }
                #endif
                await positionAtOpen(proxy, messages: messages)
            }
            .onChange(of: messages.last) { previous, last in
                // The latest message changed state: a longer receipt stays visible to a reader
                // at the end.
                if last?.id == previous?.id, isNearBottom, !isDragging {
                    scrollToBottom(proxy, animated: true)
                }
            }
            .onChange(of: lowerMessage?.id) { _, latest in
                // Below the fold it is on screen, wherever the thread is.
                if let latest { pendingNew.removeAll { $0 == latest } }
            }
            .onChange(of: currentRadioWaits(in: messages)) { announceDeliveryChanges(in: messages) }
            .onChange(of: messages) { _, updated in
                receive(updated, proxy: proxy)
                announceDeliveryChanges(in: updated)
                promptDeletionForScreenshot(in: updated)
                // A late confirmation (a proof or a delivery receipt) dismisses a pending delete.
                if let request = pendingDeletion, updated.first(where: { $0.id == request.id })?.isLocallyDeletable != true {
                    pendingDeletion = nil
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let composerNotice {
                ComposerNotice(text: composerNotice)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .contactNotice(contactNotice)
        .background(MagHopSurface.background.ignoresSafeArea())
        .overlay(alignment: .top) {
            // Pop's header: cobalt in Light, graphite in Dark, under the status and navigation
            // bars; clear in Glass, which keeps the system bar.
            GeometryReader { proxy in
                // On iPhone Duo also over the bars beside the conversation, whose upper end would
                // show the system's bar.
                let beside = isDuo ? proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing : 0
                Rectangle()
                    .fill(colors.header)
                    .frame(width: proxy.size.width + beside, height: proxy.safeAreaInsets.top)
                    .offset(x: isDuo ? -proxy.safeAreaInsets.leading : 0, y: -proxy.safeAreaInsets.top)
            }
            .frame(height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .safeAreaInset(edge: .bottom, spacing: JumpToLatest.gap) {
            VStack(spacing: 0) {
                if let lowerHalf {
                    lowerThread(lowerMessage, in: rows, half: lowerHalf)
                }
                // In one place of the view tree in every pose, so a move across the fold keeps
                // the draft, the selection and the keyboard.
                Group {
                    if safety.isReadOnly {
                        BlockedFooter(name: title) {
                            safetyRequest = .unblock(destination)
                        }
                    } else {
                        composer
                    }
                }
                .onGeometryChange(for: CGFloat.self) { [isSeated = duoSeating != nil] proxy in
                    isSeated ? proxy.size.height : 0
                } action: { height in
                    composerHeight = height
                }
                .jumpToLatestButton(jump, isOffered: !isSearching && !messages.isEmpty) {
                    latestRequests += 1
                }
            }
            .frame(height: lowerHalf?.height, alignment: .top)
            .background {
                if lowerHalf != nil {
                    // The rest of the lower half is the page, which also stops taps on the thread.
                    MagHopSurface.background.ignoresSafeArea(edges: [.horizontal, .bottom])
                }
            }
            // An inset is read before what it is on: below the fold comes after the thread above it.
            .accessibilitySortPriority(lowerHalf == nil ? 0 : -1)
        }
        .safetyPresentations(model: model, request: $safetyRequest, report: $reportStart)
        // The latest message crosses the fold as another view, with the focus it had.
        .keepsSpokenPlace($accessibilityFocus, pose: [duoSeating != nil, lowerHalf != nil, windowLayout?.isSplit == true])
        .task {
            await openScreenshotState()
        }
        .task {
            await openReferenceScreenshot()
        }
        .modifier(MessageMenuPresenter(request: menuRequest, content: { request in
            MessageMenuOverlay(
                request: request,
                reactions: reactionsForMenu(request.id),
                react: { emoji in
                    closeMenu()
                    react(emoji, to: request.id)
                },
                removeReaction: {
                    closeMenu()
                    removeReaction(from: request.id)
                },
                moreReactions: {
                    closeMenu()
                    Task {
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        pickerTarget = MessageTarget(id: request.id)
                    }
                },
                dismiss: { closeMenu(focus: request.id) }
            )
        }))
        .environment(\.showsPhotosBesideCaptions, showsPhotosBesideCaptions)
        .sheet(item: $pickerTarget) { target in
            EmojiPickerSheet(selected: ownReaction(target.id)) { emoji in
                react(emoji, to: target.id)
            }
        }
        .sheet(item: $reactionsTarget) { target in
            ReactionsSheet(model: model, messageID: target.id, destination: destination, changeReaction: {
                Task {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    menuTrigger = target.id
                }
            })
        }
        .modifier(AttachmentPresenter(model: model, messages: messages, request: $attachmentRequest) { id in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                accessibilityFocus = .message(id)
            }
        })
        .modifier(AttachFlowModifier(
            flow: $attach, draft: $attachments, peer: destination, hasVoiceRecorder: VoiceNoteSlots.recorder != nil,
            isReadOnly: safety.isReadOnly, model: model
        ))
        .sheet(item: $attach.directConfirmation) { confirmation in
            SendDirectlySheet(decision: confirmation.decision) {
                send(sendDirectly: true)
            }
        }
        .radioFileSheet($attach.radioQuestion)
        .onChange(of: attachments) { _, updated in
            endReveal()
            model.setAttachmentDraft(updated, for: destination)
        }
        .onChange(of: model.attachmentDrafts[destination]) { _, _ in
            // A draft restored by Edit message, set at launch, or whose photo was encoded. As it is
            // now: the composer may have changed it in the same pass.
            let restored = model.attachmentDraft(for: destination).with(video: nil)
            if restored != attachments {
                attachments = restored
                draft = model.draft(for: destination)
            }
        }
        .navigationTitle(Formatting.peerName(peer))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        // On iPad the leading header names the contact; the title stays for navigation.
        .toolbar(removing: windowLayout == nil ? nil : .title)
        #endif
        #if os(macOS)
        // The Mac header spans the conversation under the title bar (see MacChatHeaderBar).
        .safeAreaInset(edge: .top, spacing: 0) {
            macHeader(peer: peer, title: title, isBlocked: safety == .blocked)
        }
        .onChange(of: MacAppState.shared.command?.sequence) { _, _ in
            handleMacCommand(MacAppState.shared.command?.kind)
        }
        #if DEBUG
        .task {
            openRecorderScreenshot()
            openLateDropScreenshot()
        }
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            // Dropped files and photos go to the attachment review above the composer.
            guard !safety.isReadOnly, !urls.isEmpty else { return false }
            attach.droppedFiles = urls
            return true
        }
        #endif
        #if os(iOS)
        .toolbar {
            if isDuo {
                duoToolbar(peer: peer, title: title, isBlocked: safety == .blocked)
            } else if windowLayout != nil {
                padToolbar(peer: peer, title: title, isBlocked: safety == .blocked)
            } else {
                phoneToolbar(peer: peer, title: title, messages: messages, isBlocked: safety == .blocked)
            }
        }
        #endif
        #if os(iOS)
        // White back button and symbols on Pop's header; the system's in Glass and on iPhone Duo.
        .toolbarColorScheme(colors.hasDarkHeader ? .dark : nil, for: .navigationBar)
        #endif
        .task {
            // Outside the body, so the conversation does not observe the whole peer list.
            presentation.startTracking()
        }
        .onChange(of: padFocusReturn) { _, request in
            guard request?.target == .header(destination) else { return }
            Task { @MainActor in
                // Once the contact sheet or the inspector has finished closing.
                try? await Task.sleep(nanoseconds: 500_000_000)
                accessibilityFocus = .header
            }
        }
        .onAppear {
            if knownDeliveries.isEmpty {
                knownDeliveries = Self.deliveries(in: messages)
                _ = radioWaits.follow(messages, wait: model.radioTextWait)
            }
            if isCovered {
                isClosedBehindSheet = true
            } else {
                comeOnScreen(messages)
            }
        }
        .onChange(of: isCovered) { _, isCovered in
            if isCovered, isOnScreen {
                isClosedBehindSheet = true
                isOnScreen = false
                model.closeConversation(with: destination)
            } else if !isCovered, isClosedBehindSheet {
                comeOnScreen(model.messages(with: destination))
            }
        }
        .onChange(of: isNearBottom) { _, isNear in
            // The end can pass by while a new width is laid out; `finishHold` looks again.
            guard !reading.isHeld else { return }
            #if os(iOS)
            if isNear {
                // Also a message too tall to ever show by half was seen at the end.
                pendingNew = []
            }
            #endif
            if isNear, isPositioned, focusMessageID != nil {
                model.readConversationToEnd(with: destination)
            }
        }
        .onDisappear {
            anchors?.close(destination, in: reading)
            isOnScreen = false
            if !isClosedBehindSheet {
                model.closeConversation(with: destination)
            }
            isClosedBehindSheet = false
        }
        .onChange(of: model.isDirectLinkOpen(destination)) { _, isOpen in
            announceLinkChange(isOpen: isOpen)
        }
        .onChange(of: model.lastDeletion) { _, deletion in
            guard let deletion, deletion.peer == destination else { return }
            showNotice(LocalMessageDeletion.announcement)
            // The model announces "Message deleted." once; focus moves after the alert or
            // Message info is gone.
            moveAccessibilityFocus(to: deletion.focusMessageID.map { .message($0) } ?? .header)
        }
        .alert(
            LocalMessageDeletion.title,
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { request in
            Button("Cancel", role: .cancel) {
                moveAccessibilityFocus(to: request.origin)
            }
            Button(LocalMessageDeletion.confirm, role: .destructive) {
                confirmDeletion(request)
            }
        } message: { _ in
            Text(LocalMessageDeletion.message)
        }
    }

    /// The iPhone header: the name centered, Search in chat with voice notes, and More.
    @ToolbarContentBuilder
    private func phoneToolbar(peer: StoredPeer, title: String, messages: [StoredMessage], isBlocked: Bool) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            ChatHeader(
                model: model,
                destination: destination,
                peer: peer,
                title: title,
                openContact: openContact,
                accessibilityFocus: $accessibilityFocus,
                avatarScheme: colorScheme
            )
        }
        if Self.hasVoiceNotes(messages) {
            ToolbarItem(placement: .primaryAction) {
                searchButton
            }
        }
        ToolbarItem(placement: .primaryAction) {
            conversationMenu(isBlocked: isBlocked, name: title)
        }
    }

    /// The iPad header (design/ipad/README.md, Navigation and selection): the sidebar toggle
    /// beside Chats (Back in the stack), the 44 pt avatar, name and activity on the leading
    /// side, then Search, Info and More trailing.
    ///
    /// As on the boards, the sidebar toggle is a plain glyph in both themes, and Pop draws
    /// Search, Info and More as plain white glyphs on its solid header; Glass keeps them in the
    /// system's Liquid Glass capsule (`.cover-tools` in design/ipad/shared/base.css).
    @ToolbarContentBuilder
    private func padToolbar(peer: StoredPeer, title: String, isBlocked: Bool) -> some ToolbarContent {
        if let toggleSidebar {
            ToolbarItem(placement: Self.leadingPlacement) {
                Button(action: toggleSidebar) {
                    Image(systemName: "sidebar.left")
                }
                // White on Pop's header, ink in Glass, as on the boards.
                .tint(colors.isPop ? colors.headerText : .primary)
                .accessibilityLabel("Show or hide Chats")
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.fixed, placement: Self.leadingPlacement)
        }
        ToolbarItem(placement: Self.leadingPlacement) {
            ChatHeader(
                model: model,
                destination: destination,
                peer: peer,
                title: title,
                openContact: openContact,
                accessibilityFocus: $accessibilityFocus,
                avatarScheme: colorScheme
            )
            .fixedSize()
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItemGroup(placement: .primaryAction) {
            searchButton
            if let openContact {
                Button(action: openContact) {
                    Image(systemName: "info.circle")
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                        .background {
                            if isContactPaneOpen {
                                Circle().fill(padSelectedFill)
                            }
                        }
                        .contentShape(Circle())
                }
                .tint(colors.headerGlyph)
                .accessibilityLabel("Contact details")
                .accessibilityAddTraits(isContactPaneOpen ? .isSelected : [])
            }
            conversationMenu(isBlocked: isBlocked, name: title)
        }
        .sharedBackgroundVisibility(colors.isPop ? .hidden : .automatic)
    }

    /// The iPhone Duo header (design/duo/README.md, Closed and Open): the avatar, name and
    /// activity on the leading side, then Search, Info and More. Back is the system's.
    ///
    /// The items are a plain title with a symbol, so that the system can put them in the bar at
    /// the side of the display, or with their titles in its overflow menu; it keeps the name, a
    /// view of our own, above the conversation. Pop draws them as plain glyphs.
    @ToolbarContentBuilder
    private func duoToolbar(peer: StoredPeer, title: String, isBlocked: Bool) -> some ToolbarContent {
        ToolbarItem(placement: Self.leadingPlacement) {
            ChatHeader(
                model: model,
                destination: destination,
                peer: peer,
                title: title,
                openContact: openContact,
                accessibilityFocus: $accessibilityFocus,
                avatarScheme: colorScheme
            )
            // As on iPad: the bar would keep only the avatar.
            .fixedSize()
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItemGroup(placement: .primaryAction) {
            searchButton
            if let openContact {
                Button("Contact details", systemImage: "info.circle", action: openContact)
                    .tint(colors.headerGlyph)
                    .accessibilityAddTraits(isContactPaneOpen ? .isSelected : [])
            }
            conversationMenu(isBlocked: isBlocked, name: title)
                .tint(colors.headerGlyph)
        }
        .sharedBackgroundVisibility(colors.isPop ? .hidden : .automatic)
    }

    /// The circle behind Info while the contact details are open beside the conversation
    /// (`.chat-top .mh-icon.on` in design/ipad/shared/base.css): white at 19% on Pop's solid
    /// header, the ink at 6% in Glass.
    private var padSelectedFill: Color {
        colors.isPop ? Color.white.opacity(0.19) : Color.primary.opacity(0.06)
    }

    /// The leading side of the bar: after Back in the stack, at the start beside Chats.
    private static var leadingPlacement: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    /// Search in chat (RM-088), with Command-F on iPad, which focuses the field again when
    /// search is already open.
    private var searchButton: some View {
        Button(action: openSearch) {
            if isDuo {
                Label("Search in chat", systemImage: "magnifyingglass")
            } else {
                Image(systemName: "magnifyingglass")
            }
        }
        .tint(colors.headerGlyph)
        .accessibilityLabel("Search in chat")
        .padKeyboardShortcut("f")
    }

    /// More in the header (`blMenu`): Contact details, Mute notifications, Block or Unblock,
    /// Report and Delete chat. Each opens its own confirmation or flow; nothing runs from the
    /// menu itself except muting.
    private func conversationMenu(isBlocked: Bool, name: String) -> some View {
        Menu {
            if let openContact {
                Button {
                    openContact()
                } label: {
                    Label("Contact details", systemImage: "person.text.rectangle")
                }
            }
            MuteMenu(model: model, destination: destination, name: name)
            if isBlocked {
                Button {
                    safetyRequest = .unblock(destination)
                } label: {
                    Label("Unblock \(name)", systemImage: "nosign")
                }
            } else {
                Button(role: .destructive) {
                    safetyRequest = .block(destination)
                } label: {
                    Label("Block \(name)", systemImage: "nosign")
                }
            }
            Button {
                reportStart = ReportStart(destination: destination)
            } label: {
                Label("Report \(name)", systemImage: "flag")
            }
            Button(role: .destructive) {
                safetyRequest = .deleteChat(destination)
            } label: {
                Label("Delete chat", systemImage: "trash")
            }
            .accessibilityLabel("Delete chat with \(name)")
        } label: {
            if isDuo {
                Label("Conversation actions", systemImage: "ellipsis")
            } else {
                conversationMenuSymbol
            }
        }
        .accessibilityLabel("Conversation actions")
    }

    /// The symbol of More, with its target, on every device but iPhone Duo.
    private var conversationMenuSymbol: some View {
        Image(systemName: "ellipsis")
            #if os(macOS)
            // As Search and Contact details beside it (MacHeaderButton).
            .font(.system(size: 17))
            #else
            .font(.body.weight(.semibold))
            #endif
            .foregroundStyle(colors.isPop ? AnyShapeStyle(colors.headerText) : AnyShapeStyle(MagHopThemedStyle.accent))
            #if os(macOS)
            .frame(width: 34, height: 34)
            #else
            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
            #endif
            .contentShape(Rectangle())
    }

    /// Add contact from the first-contact banner: saves the sender, which ends the banner.
    private func addContact() {
        let contacts = ContactsModel.shared(for: model)
        _ = contacts.save(destination)
        AccessibilityNotification.Announcement("\(model.titleName(destination)) added to contacts.").post()
    }

    /// Opens the confirmation or the report step of a screenshot (`--screen safety-…`).
    private func openScreenshotState() async {
        #if DEBUG
        if RadioSendScreenshot.requested?.pressesSend == true {
            // `--screen radio-send-question`: Send is pressed once the radio is the only way.
            RadioSendScreenshot.requested = nil
            for _ in 0 ..< 60 where model.radioFileQuestion(caption: draft, draft: wholeDraft) == nil {
                try? await Task.sleep(for: .milliseconds(100))
            }
            send(sendDirectly: false)
            return
        }
        if RadioSendScreenshot.requested?.pressesReview == true {
            // `--screen radio-send-sent`: Review is pressed once the message asks.
            RadioSendScreenshot.requested = nil
            for _ in 0 ..< 60 where attach.radioQuestion == nil {
                try? await Task.sleep(for: .milliseconds(100))
                if let message = model.messages(with: destination).last(where: { model.radioDecision(for: $0) != nil }) { reviewRadio(message.id) }
            }
            return
        }
        #endif
        guard let screenshot = safetyScreenshot else { return }
        if let request = screenshot.chatRequest {
            try? await Task.sleep(nanoseconds: 900_000_000)
            safetyRequest = request
        } else if let step = screenshot.reportStep {
            try? await Task.sleep(nanoseconds: 900_000_000)
            let held = step == .message ? model.reportableMessages(about: destination).dropFirst().first?.id : nil
            reportStart = ReportStart(destination: destination, message: held, screenshot: screenshot)
        }
    }

    /// Makes this the conversation on screen, whose messages are read.
    private func comeOnScreen(_ messages: [StoredMessage]) {
        isOnScreen = true
        isClosedBehindSheet = false
        if let focusMessageID, messages.contains(where: { $0.id == focusMessageID }) {
            // A search result: messages skipped over stay unread until the end is reached.
            model.openConversation(with: destination, at: focusMessageID)
        } else {
            model.openConversation(with: destination)
        }
    }

    /// Announces a direct link opening or closing once, while the conversation is on screen:
    /// "Maya Chen, direct link open." or "Maya Chen, direct link closed. Active."
    private func announceLinkChange(isOpen: Bool) {
        guard isOnScreen else { return }
        let name = Formatting.peerName(model.peerWithAlias(destination))
        if isOpen {
            AccessibilityNotification.Announcement("\(name), direct link open.").post()
        } else {
            let tier = model.activity(of: destination, now: Date()).text(now: Date())
            AccessibilityNotification.Announcement("\(name), direct link closed. \(tier).").post()
        }
    }

    /// Opens Delete this message? for a message, from its trash button or from its menu,
    /// VoiceOver actions, or Message info.
    private func requestDeletion(_ id: UUID, from origin: DeletionOrigin) {
        guard model.message(id, with: destination)?.isLocallyDeletable == true else { return }
        pendingDeletion = DeletionRequest(id: id, origin: origin == .control ? .trash(id) : .message(id))
    }

    /// Delete for me: removes the message when it is still deletable. A message whose state
    /// changed meanwhile stays with its current receipt, and the focus returns to it.
    private func confirmDeletion(_ request: DeletionRequest) {
        Task {
            switch await model.deleteMessage(messageID: request.id) {
            case .deleted:
                // `lastDeletion` shows the notice and moves the focus.
                break
            case .kept:
                moveAccessibilityFocus(to: .message(request.id))
            case .failed:
                AccessibilityNotification.Announcement(LocalMessageDeletion.failureAnnouncement).post()
                moveAccessibilityFocus(to: .message(request.id))
            }
        }
    }

    /// Opens the alert for the first deletable message, once, for `--screen delete-message`.
    private func promptDeletionForScreenshot(in messages: [StoredMessage]) {
        guard promptsDeletionAtLaunch, !promptedAtLaunch,
              let message = messages.first(where: \.isLocallyDeletable) else { return }
        promptedAtLaunch = true
        Task {
            // Let the conversation settle before the alert, as after a real tap.
            try? await Task.sleep(nanoseconds: 600_000_000)
            requestDeletion(message.id, from: .control)
        }
    }

    /// Shows a sentence above the composer for a moment, such as "Message deleted." VoiceOver hears
    /// an announcement instead.
    private func showNotice(_ text: String) {
        noticeTask?.cancel()
        withAnimation {
            composerNotice = text
        }
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation {
                composerNotice = nil
            }
        }
    }

    /// Moves the VoiceOver focus once the alert, or Message info, has gone away.
    private func moveAccessibilityFocus(to target: ChatFocus) {
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            accessibilityFocus = target
        }
    }

    /// Shows or hides the body of an invalidly signed message.
    private func toggleReveal(_ id: UUID) {
        if revealed.contains(id) {
            revealed.remove(id)
        } else {
            revealed.insert(id)
        }
    }

    /// The action that opens Message info for a message, when the screen offers it.
    private func infoAction(for id: UUID) -> (() -> Void)? {
        guard let openMessageInfo else { return nil }
        return { openMessageInfo(id) }
    }

    /// The delivery state of every outgoing message, by id.
    private static func deliveries(in messages: [StoredMessage]) -> [UUID: DeliveryState] {
        var states: [UUID: DeliveryState] = [:]
        for message in messages where message.direction == .outbound {
            if let delivery = message.delivery {
                states[message.id] = delivery
            }
        }
        return states
    }

    /// What the texts wait for because of our radio, which changes with the radio and not only with them.
    private func currentRadioWaits(in messages: [StoredMessage]) -> [RadioTextWait?] {
        model.radio == nil ? [] : messages.filter { $0.direction == .outbound }.map(model.radioTextWait)
    }

    /// Announces once to VoiceOver an outgoing message that was stored on a relay or
    /// delivered while the conversation is on screen ("Message stored for delivery.",
    /// "Message delivered."), or that waits because of our radio now. States seen earlier, or reached while
    /// another screen was on top, stay quiet.
    private func announceDeliveryChanges(in messages: [StoredMessage]) {
        let current = Self.deliveries(in: messages)
        let waits = radioWaits.follow(messages, wait: model.radioTextWait)
        defer { knownDeliveries = current }
        guard isOnScreen else { return }
        for text in waits { AccessibilityNotification.Announcement(text).post() }
        for (id, state) in current {
            guard let previous = knownDeliveries[id], previous != state,
                  let text = DeliveryReceipt.transitionAnnouncement(for: state) else { continue }
            AccessibilityNotification.Announcement(text).post()
        }
    }

    /// Sends a failed, expired, or stopped message again with a new 24-hour window (Try again
    /// under the bubble or in its menu). A file that would go by our radio asks again first; `byRadio`
    /// is the answer.
    private func retry(_ id: UUID, byRadio: Bool? = nil) {
        if byRadio == nil, let request = RadioFileRequest(
            about: { model.radioFileQuestion(retrying: id, isOpen: $0) }, answer: { retry(id, byRadio: $0) },
            closed: { _ in focus(.message(id)) }
        ) {
            attach.radioQuestion = request
            return
        }
        Task {
            if await model.retry(messageID: id, byRadio: byRadio) {
                AccessibilityNotification.Announcement("Trying again.").post()
            }
        }
    }

    /// Stops the attempts of a message still being sent (Stop sending in its menu). The change
    /// of its receipt is announced once ("Sending stopped.").
    private func stopSending(_ id: UUID) {
        Task {
            await model.stopSending(messageID: id)
        }
    }

    /// The draft with its video, which the model keeps.
    private var wholeDraft: AttachmentDraft {
        attachments.with(video: model.videoDraft(for: destination))
    }

    /// What the tray asks for the draft's video.
    private var videoActions: VideoDraftActions {
        VideoDraftActions(
            setQuality: { model.setVideoQuality($0, for: destination) },
            shorten: { attach.isTrimming = true },
            preview: { attach.showsVideoPreview = true },
            remove: { model.removeVideo(for: destination) },
            prepare: { model.restartVideoPreparation(for: destination) }
        )
    }

    /// What every row of the conversation shares.
    private struct RowContext {
        let peer: StoredPeer
        let now: Date
        let firstOfDay: Set<UUID>
        let deliveredLater: Set<UUID>
        let isReadOnly: Bool
    }

    /// The day chip and the unread divider above a message, where they belong.
    @ViewBuilder
    private func rowHeading(for message: StoredMessage, in rows: RowContext) -> some View {
        // A day left without messages by a deletion loses its chip.
        if rows.firstOfDay.contains(message.id) {
            DayChip(text: Formatting.dayChip(message.orderingTime, now: rows.now))
                .padding(.vertical, 4)
                .id(Self.dayID(message.id))
        }
        if message.id == unread.firstID {
            UnreadDivider(count: unread.count)
                .padding(.vertical, 4)
                .id(AnyHashable(Self.unreadID))
                .accessibilityFocused($accessibilityFocus, equals: .unreadDivider)
        }
    }

    /// The row of a message.
    private func messageRow(_ message: StoredMessage, in rows: RowContext) -> MessageRow {
        let quote = model.replyQuote(for: message)
        let contactState = message.sharedContact == nil ? nil : ContactsModel.shared(for: model).sharedContactState(of: message)
        return MessageRow(
            message: message,
            senderName: Formatting.peerName(rows.peer),
            recipientName: rows.peer.trimmedName,
            now: rows.now,
            isRevealed: revealed.contains(message.id),
            toggleReveal: { toggleReveal(message.id) },
            retry: { retry(message.id) },
            stopSending: { stopSending(message.id) },
            showInfo: unlessMenuJustOpened(infoAction(for: message.id)),
            delete: { origin in requestDeletion(message.id, from: origin) },
            accessibilityFocus: $accessibilityFocus,
            model: model,
            transfer: model.visibleOutboundTransfer(for: message),
            attempt: model.attemptState(for: message),
            openAttachment: { request in
                guard !menuJustOpened else { return }
                attachmentRequest = (message.id, request)
            },
            editMessage: { editMessage(message.id) },
            editDraft: { editDraft(message.id) },
            sendDirectly: { sendDirectly(message.id) },
            radioDecision: model.radioDecision(for: message),
            radioWait: model.radioTextWait(for: message),
            reviewRadio: { reviewRadio(message.id) },
            unreadAtOpen: unread.isInterleaved && unread.contains(message.id),
            reportMessage: message.direction == .inbound
                ? { reportStart = ReportStart(destination: destination, message: message.id) } : nil,
            deliveredLater: rows.deliveredLater.contains(message.id),
            replyQuote: quote,
            quoteAuthorName: quote.map(quoteAuthorName) ?? "",
            quoteThumbnail: quoteThumbnail(quote),
            reply: model.canReference(message) ? { selectReply(message.id) } : nil,
            showOriginal: originalAction(for: message, quote: quote),
            isHighlighted: highlighted == message.id,
            reactions: model.reactions(for: message),
            canReact: model.canReact(to: message),
            openMenu: { request in openMenu(request) },
            viewReactions: { reactionsTarget = MessageTarget(id: message.id) },
            retryReaction: rows.isReadOnly ? nil : { retryReaction(message.id) },
            dismissReactionFailure: { model.dismissReactionFailure(for: message) },
            requestsMenu: menuTrigger == message.id,
            sharedContactState: contactState,
            openSharedContact: SharedContactAction(contactState).flatMap { action in
                openSharedContact.flatMap { open in unlessMenuJustOpened { open(message.id, action) } }
            }
        )
    }

    /// The cards of the files on their way here, after the messages.
    private var transferCards: some View {
        ForEach(model.inboundTransfers[destination] ?? [], id: \.id) { transfer in
            InboundTransferCard(transfer: transfer) {
                model.askToResend(transfer.id, from: destination)
                draft = model.draft(for: destination)
                inputFocused = true
            }
            .id(AnyHashable(transfer.id))
        }
    }

    /// The lower half of a seated iPhone Duo while the composer stands there; nil while it ends
    /// the thread above the fold, in every other pose and on every other device.
    private var lowerHalf: DuoSeating.LowerHalf? {
        // Not measured yet, it is at least as tall as its buttons.
        duoSeating?.lowerHalf(composer: max(composerHeight, MagHopStyle.minimumTarget))
    }

    /// Whether photos stand small beside their captions: the upper half of a seated iPhone Duo
    /// holds the whole thread and the composer. Accessibility text sizes need the whole width.
    private var showsPhotosBesideCaptions: Bool {
        duoSeating != nil && lowerHalf == nil && !dynamicTypeSize.isAccessibilitySize
    }

    /// The latest message when a seated iPhone Duo shows it below the fold, out of the thread, so
    /// that it never shows twice; nil when the thread has them all.
    private func lowerMessage(in messages: [StoredMessage]) -> StoredMessage? {
        guard let lowerHalf, lowerHalf.latestHeight > 0 else { return nil }
        return messages.last
    }

    /// The empty strip of the fold, then the latest message above the composer, with the files on
    /// their way here. A message taller than the space scrolls in it.
    @ViewBuilder
    private func lowerThread(_ message: StoredMessage?, in rows: RowContext, half: DuoSeating.LowerHalf) -> some View {
        Color.clear
            .frame(height: half.fold)
            .accessibilityHidden(true)
        if let message {
            DuoLatestMessage(
                maximumHeight: half.latestHeight, opensAtEnd: message.direction == .outbound,
                endRequests: latestRequests, endAnimation: latestAnimation,
                distanceChanged: { distance in
                    jump.latestDistance = distance
                    updateJump()
                }
            ) {
                VStack(spacing: 10) {
                    rowHeading(for: message, in: rows)
                    messageRow(message, in: rows)
                        .equatable()
                    transferCards
                }
                .frame(maxWidth: ConversationLayout.readingWidth)
                .padding(.horizontal, ConversationLayout.sideMargin(for: windowLayout))
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .environment(\.searchMatchHighlight, focusMessageID.map { SearchMatchHighlight(messageID: $0, query: focusQuery) })
            }
            .id(message.id)
        }
    }

    /// Whether a scroll id is in the lower half of a seated iPhone Duo: the latest message, its
    /// day chip, the unread divider above it, or a file on its way here.
    private func isInLowerHalf(_ id: AnyHashable) -> Bool {
        guard let latest = lowerMessage(in: model.messages(with: destination)) else { return false }
        return id == AnyHashable(latest.id) || id == Self.dayID(latest.id)
            || (id == AnyHashable(Self.unreadID) && latest.id == unread.firstID)
            || (model.inboundTransfers[destination] ?? []).contains { id == AnyHashable($0.id) }
    }

    /// The tray, then the composer bar, or the voice note recorder in its place.
    @ViewBuilder
    private var composer: some View {
        VStack(spacing: 0) {
            // The one-time opening pause suggestion (RM-086), outside the transcript.
            VoicePauseSuggestionCard()
                .background(MagHopSurface.background)
            let whole = wholeDraft
            if !whole.isEmpty {
                ComposerDraftReader(draft: composerDraft) { caption in
                    AttachmentTray(
                        draft: $attachments,
                        video: whole.video.map { ($0, videoActions) },
                        maximumSize: model.maximumMessageSize,
                        decision: model.limitDecision(caption: caption, draft: whole),
                        radioHint: model.radioFileQuestion(caption: caption, draft: whole)?.hint,
                        setQuality: setPhotoQuality,
                        sendDirectly: { send(sendDirectly: false, confirmFirst: true) }
                    )
                }
                .background(MagHopSurface.background)
            }
            if attach.isRecording, let recorder = VoiceNoteSlots.recorder {
                recorder(destination) { note in
                    attach.isRecording = false
                    if let note {
                        // It takes the place of a video, which was asked for before the recording.
                        model.removeVideo(for: destination)
                        attach.add(voice: note, to: &attachments)
                    }
                    #if os(macOS)
                    // Back to the composer with the keyboard, the note in the review tray.
                    inputFocused = true
                    #endif
                }
                #if os(macOS)
                // The recorder row takes the composer's place in the reading column.
                .conversationMargins()
                .padding(.top, 6)
                .padding(.bottom, ComposerGeometry.bottomInset - 4)
                #else
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                #endif
            } else {
                let target = model.replyTarget(for: destination)
                let notice = model.replyNotice(for: destination)
                if target != nil || notice != nil {
                    ReplyStrip(
                        target: target,
                        authorName: target.map { authorName($0.author) } ?? "",
                        notice: notice,
                        thumbnail: target.flatMap { photoThumbnail(of: $0.messageID) },
                        cancel: { model.cancelReply(in: destination) }
                    )
                    .background(MagHopSurface.background)
                }
                ComposerBar(
                    // The object, not a binding: a binding made here would read the text in
                    // this body and make every keystroke re-render the conversation.
                    composerDraft: composerDraft,
                    limit: model.maximumContentLength,
                    focused: $inputFocused,
                    send: { send(sendDirectly: false) },
                    attach: { openAttach() },
                    record: recordAction,
                    hasAttachments: !whole.isEmpty,
                    isBlocked: { caption in
                        // What the tray says cannot be sent; anything that is still prepared can.
                        whole.isBlocked || (whole.isReady && !whole.isEmpty && model.limitDecision(caption: caption, draft: whole).exceedsSendLimit)
                    },
                    pasteImage: { data in attach.paste(data) },
                    pasteVideo: pasteVideo,
                    maximumLargeLines: target == nil ? 3 : 2,
                    accessibilityFocus: $accessibilityFocus
                )
            }
        }
    }

    /// Takes a video pasted into the field: a copy on iPhone and iPad, its file on the Mac.
    private var pasteVideo: ComposerVideoPaste {
        #if os(macOS)
        { urls in attach.droppedFiles = urls }
        #else
        { picked in
            if let picked { attach.pickedVideo = picked } else { attach.problem = "This video could not be read." }
        }
        #endif
    }

    /// The composer's mic on the Mac (`chat` board): records a voice note in the composer's
    /// place. Nil on iPhone and iPad, which record from the Attach menu, without a recorder,
    /// and in a read-only conversation.
    private var recordAction: (() -> Void)? {
        #if os(macOS)
        guard VoiceNoteSlots.recorder != nil, !model.conversationSafety(with: destination).isReadOnly else { return nil }
        return {
            inputFocused = false
            attach.isRecording = true
        }
        #else
        return nil
        #endif
    }

    /// Changes the photo quality. The model encodes it, and the tray shows its size then.
    private func setPhotoQuality(_ quality: PhotoQuality) {
        attachments.selectPhotoQuality(quality)
    }

    /// Edit draft: a message that could not leave, or that waits for an answer, returns to the
    /// composer. A newer draft there stays, and so does the message.
    private func editDraft(_ id: UUID) {
        Task {
            switch await model.editDraft(messageID: id) {
            case .restored:
                draft = model.draft(for: destination)
                attachments = model.attachmentDraft(for: destination).with(video: nil)
                inputFocused = true
            case .occupied:
                showNotice(MessengerModel.occupiedDraftText)
                AccessibilityNotification.Announcement(MessengerModel.occupiedDraftText).post()
            case .unavailable:
                break
            }
        }
    }

    /// Send directly, on a message that asks for it.
    private func sendDirectly(_ id: UUID) {
        Task {
            await model.sendDirectly(messageID: id)
        }
    }

    /// Review: shows how a message that waits for the decision about our radio can go. Decide later
    /// leaves it as it is.
    private func reviewRadio(_ id: UUID) {
        attach.radioQuestion = RadioFileRequest { isOpen in
            model.messages(with: destination).first { $0.id == id }.flatMap { model.radioDecision(for: $0, isOpen: isOpen) }
        } answer: { byRadio in
            Task { await model.decideAboutRadio(messageID: id, byRadio: byRadio) }
        } closed: { end in
            focus(end == .dismissed ? .review(id) : .message(id))
        }
    }

    /// Moves the VoiceOver focus once a sheet is gone, and then says `text`.
    private func focus(_ target: ChatFocus, saying text: String? = nil) {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            accessibilityFocus = target
            guard let text else { return }
            // The name of the element in focus must not cut it off.
            var announcement = AttributedString(text)
            announcement.accessibilitySpeechAnnouncementPriority = .high
            AccessibilityNotification.Announcement(announcement).post()
        }
    }

    /// Edit message: the failed message's caption and attachments return to the composer.
    private func editMessage(_ id: UUID) {
        guard model.editMessage(messageID: id) else { return }
        draft = model.draft(for: destination)
        attachments = model.attachmentDraft(for: destination).with(video: nil)
        inputFocused = true
    }

    /// Sends the draft with its attachments, also while its photo or video is still being
    /// prepared. A message no known relay limit allows for asks Send directly? first, once its size
    /// is known; `sendDirectly` is the confirmed choice. With our radio as the only way it then asks
    /// Send by radio?, whose answer is `byRadio`.
    private func send(sendDirectly: Bool, confirmFirst: Bool = false, byRadio: Bool? = nil) {
        let pending = wholeDraft
        guard !pending.isEmpty else {
            send()
            return
        }
        guard !pending.isBlocked, !isHandingOver else { return }
        let state = MessageDraft(text: draft, limit: model.maximumContentLength)
        guard !state.isTooLong else { return }
        // The size is decided now only when it is known; otherwise the message asks, if it must.
        if pending.isReady {
            let decision = model.limitDecision(caption: draft, draft: pending)
            if confirmFirst || (decision.needsDirectConfirmation && !sendDirectly) {
                guard decision.needsDirectConfirmation else { return }
                attach.directConfirmation = DirectConfirmation(decision: decision)
                return
            }
        }
        // The sheet asks the model: inside it the state of this view reads as empty.
        let text = draft
        if byRadio == nil, let request = RadioFileRequest(
            about: { model.radioFileQuestion(caption: text, draft: model.attachmentDraft(for: destination), isOpen: $0) },
            answer: { send(sendDirectly: sendDirectly, byRadio: $0) }, closed: radioQuestionClosed
        ) {
            attach.radioQuestion = request
            return
        }
        isHandingOver = true
        Task {
            defer { isHandingOver = false }
            switch await model.send(text, attachments: pending, sendDirectly: sendDirectly, byRadio: byRadio, to: destination) {
            case .sent:
                // A fresh recording with a long opening silence counts toward the suggestion.
                VoiceNotePreferences.shared.noteAcceptedSend(pending.voice)
                // Clear only what was sent: text typed or items added while the send was
                // awaited stay for the next message (audit 05).
                if draft == text { draft = "" }
                attachments.removeSent(pending)
            case .needsDirectConfirmation(let decision):
                attach.directConfirmation = DirectConfirmation(decision: decision)
            case .storageFailed:
                // Nothing was sent, for example because the metadata of a picture could not be
                // removed: say so here, the draft stays.
                attach.problem = model.storageError
            case .refused:
                break
            }
        }
    }

    /// Goes back to the draft after the question about our radio (`RadioFileRequest.End.focusInDraft`).
    private func radioQuestionClosed(_ end: RadioFileRequest.End) {
        guard let next = end.focusInDraft(isConnected: model.connectionPhase == .connected) else { return }
        focus(next.target, saying: next.text)
    }

    /// Hands the draft to the model and clears the field.
    private func send() {
        let state = MessageDraft(text: draft, limit: model.maximumContentLength)
        guard state.canSend else { return }
        let text = draft
        draft = ""
        backToReply = nil
        Task {
            let sent = await model.send(text, to: destination)
            // The reply's original disappeared: nothing was sent, the draft comes back for review
            // under "Original message unavailable".
            if !sent, model.replyNotice(for: destination) != nil, draft.isEmpty {
                draft = text
            }
        }
    }

    /// Whether the message menu opened a moment ago: the release of its long press is ignored.
    private var menuJustOpened: Bool {
        #if os(macOS)
        // A secondary click has no release on the bubble to ignore (audit 08).
        false
        #else
        Date().timeIntervalSince(menuOpenedAt) < 0.8
        #endif
    }

    /// The action, ignored right after the menu opened.
    private func unlessMenuJustOpened(_ action: (() -> Void)?) -> (() -> Void)? {
        guard let action else { return nil }
        return {
            guard !menuJustOpened else { return }
            action()
        }
    }

    /// Opens the message menu, without the system's presentation animation.
    private func openMenu(_ request: MessageMenuRequest) {
        menuTrigger = nil
        menuOpenedAt = Date()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            menuRequest = request
        }
    }

    /// Closes the message menu; the focus returns to the message when given.
    private func closeMenu(focus: UUID? = nil) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            menuRequest = nil
        }
        if let focus {
            moveAccessibilityFocus(to: .message(focus))
        }
    }

    /// The reactions for the quick bar, when the message can be reacted to.
    private func reactionsForMenu(_ id: UUID) -> MessageReactions? {
        guard let message = model.message(id, with: destination), model.canReact(to: message) else { return nil }
        return model.reactions(for: message)
    }

    /// The owner's current reaction to a message.
    private func ownReaction(_ id: UUID) -> String? {
        model.message(id, with: destination).flatMap { model.reactions(for: $0).ownEmoji }
    }

    /// Reacts to a message, replacing the owner's earlier choice, and announces it once.
    private func react(_ emoji: String, to id: UUID) {
        guard let message = model.message(id, with: destination) else { return }
        Task {
            if await model.react(emoji, to: message) {
                AccessibilityNotification.Announcement("Reacted \(emoji).").post()
            }
            moveAccessibilityFocus(to: .message(id))
        }
    }

    /// Removes the owner's reaction to a message and announces it once.
    private func removeReaction(from id: UUID) {
        guard let message = model.message(id, with: destination) else { return }
        Task {
            if await model.removeReaction(from: message) {
                AccessibilityNotification.Announcement("Reaction removed.").post()
            }
            moveAccessibilityFocus(to: .message(id))
        }
    }

    /// Try again for a failed reaction: only that change is sent again.
    private func retryReaction(_ id: UUID) {
        guard let message = model.message(id, with: destination) else { return }
        Task {
            if await model.retryReaction(for: message) {
                AccessibilityNotification.Announcement("Trying again.").post()
            }
        }
    }

    /// Opens the menu or the Reactions sheet of a screenshot (`--screen reaction-bar`,
    /// `reactions-sheet`).
    private func openReferenceScreenshot() async {
        guard let screenshot = referenceScreenshot, let text = screenshot.opensOn,
              let message = model.messages(with: destination).first(where: { $0.text == text }) else { return }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        switch screenshot {
        case .reactionsSheet:
            reactionsTarget = MessageTarget(id: message.id)
        default:
            menuTrigger = message.id
        }
    }

    /// The name of a quoted author: "You" for ours, else the contact's name.
    private func quoteAuthorName(_ quote: ReplyQuote) -> String {
        guard case .original(_, let author, _) = quote else { return "" }
        return authorName(author)
    }

    /// The photo of a quote's original, when it is available and has one.
    private func quoteThumbnail(_ quote: ReplyQuote?) -> Image? {
        guard case .original(let id, _, _)? = quote else { return nil }
        return photoThumbnail(of: id)
    }

    /// The local photo of a message of this conversation, from the quote preview cache: nil
    /// when the message, its photo or the stored file is gone, so the preview disappears with
    /// its source. Never copied into the reply.
    private func photoThumbnail(of id: UUID) -> Image? {
        guard let original = model.message(id, with: destination),
              let photo = original.attachments?.first(where: { ($0.kind == .image || $0.video == .playable) && !$0.isRemoved }) else { return nil }
        if photo.isVideo {
            return QuoteThumbnailCache.image(photo) {
                model.posterURL(photo, of: original).flatMap { try? Data(contentsOf: $0) }
            }
        }
        return QuoteThumbnailCache.image(photo, data: { model.attachmentData(photo, of: original) })
    }

    /// "You", or the peer's name.
    private func authorName(_ author: MessageAuthor) -> String {
        switch author {
        case .you: return "You"
        case .peer(let peer): return peer == destination ? presentation.title : model.titleName(peer)
        }
    }

    /// Selects a message as the reply target (swipe, menu or VoiceOver): the draft, its
    /// attachments and the keyboard stay; the editor is focused and the target announced once.
    private func selectReply(_ id: UUID) {
        guard model.setReplyTarget(id, in: destination) else { return }
        inputFocused = true
        if let target = model.replyTarget(for: destination) {
            let title = ReplyStrip.title(for: target, authorName: authorName(target.author))
            AccessibilityNotification.Announcement("\(title). \(target.excerpt)").post()
        }
    }

    /// Show original message for a reply whose original is available.
    private func originalAction(for message: StoredMessage, quote: ReplyQuote?) -> (() -> Void)? {
        guard case .original(let original, _, _)? = quote else { return nil }
        return {
            backToReply = message.id
            scrollRequest = ScrollRequest(id: original, highlights: true)
        }
    }

    /// Scrolls to a message, centered, and moves the VoiceOver focus there; an original is
    /// outlined for a moment. Animated only to a row that is built: on the way to another, the
    /// lazy stack replaces its estimated row heights and would leave the message out of view.
    ///
    /// Then scrolls there again, never animated, if the heights that the rows around it get moved
    /// it out of view. A message in view is left alone: SwiftUI would center it again when the
    /// composer grows. Ends when the reader drags or attaches a file, and when the end is shown.
    private func reveal(_ request: ScrollRequest, proxy: ScrollViewProxy) {
        let (target, anchor) = jumpTarget(for: request.id)
        let isLast = target == AnyHashable(Self.bottomID)
        endReveal()
        visibleRows.revealed = nil
        revealTarget = request.id
        revealTask = Task { @MainActor in
            // A row that is built reports its frame in the next rendering.
            try? await Task.sleep(nanoseconds: 30_000_000)
            guard !Task.isCancelled else { return }
            let isAnimated = !reduceMotion && visibleRows.revealed?.message == request.id
            if isAnimated {
                withAnimation {
                    scroll(proxy, to: target, anchor: anchor)
                }
            } else {
                scroll(proxy, to: target, anchor: anchor)
            }
            accessibilityFocus = .message(request.id)
            for delay: UInt64 in [isAnimated ? 500_000_000 : 50_000_000, 150_000_000, 300_000_000, 500_000_000] {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }
                guard !isDragging else { break }
                // A row that is not built has no frame, so it is not in view either. The latest
                // message goes with the end below it, also when a receipt is all that is covered.
                let isInPlace = isLast ? visibleRows.viewport?.isAtEnd == true : visibleRows.shows(request.id)
                guard !isInPlace else { continue }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    scroll(proxy, to: target, anchor: anchor)
                }
            }
            revealTarget = nil
        }
        visibleRows.leavesEnd()
        if request.id != focusMessageID {
            reading.arrive()
        }
        guard request.highlights else { return }
        highlighted = request.id
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard highlighted == request.id else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
                highlighted = nil
            }
        }
    }

    /// Where a jump to a message goes: to its middle, except for the first and the last message, which
    /// can't be centered; SwiftUI would leave a gap there.
    private func jumpTarget(for message: UUID) -> (id: AnyHashable, anchor: UnitPoint) {
        let messages = model.messages(with: destination)
        if message == messages.last?.id { return (AnyHashable(Self.bottomID), .bottom) }
        return (AnyHashable(message), message == messages.first?.id ? .top : .center)
    }

    /// Leaves the conversation where it is after a jump, and stops measuring its message.
    private func endReveal() {
        revealTask?.cancel()
        jump.isOnWayToEnd = false
        // Only when set: a change renders the conversation again.
        if revealTarget != nil {
            revealTarget = nil
        }
    }

    /// Whether the conversation holds a voice note, so Search in chat is offered (RM-088).
    private static func hasVoiceNotes(_ messages: [StoredMessage]) -> Bool {
        messages.contains { $0.attachments?.contains { $0.kind == .audio && !$0.isRemoved } == true }
    }

    /// Opens a Search in chat result: reveals and highlights a transcript match, then scrolls
    /// to the message.
    private func openSearchResult(_ match: ChatSearchMatch) {
        let controller = model.voiceTranscription
        controller.endSearchReveal()
        if match.source == .transcript,
           let note = model.messages(with: destination).first(where: { $0.id == match.messageID })?
               .attachments?.first(where: { $0.kind == .audio }) {
            controller.revealForSearch(attachmentID: note.id, query: searchQuery)
        }
        isSearching = false
        showsSearchResult = true
        scrollRequest = ScrollRequest(id: match.messageID, highlights: true)
    }

    /// Opens Search in chat, or gives its field the keyboard again when it is already open: the
    /// field loses it to a click elsewhere, and on the Mac to a sheet that was closed since.
    private func openSearch() {
        if isSearching {
            searchFieldRequest += 1
        } else {
            isSearching = true
        }
    }

    /// Ends Search in chat; a revealed note returns to its saved visibility.
    private func endSearch() {
        model.voiceTranscription.endSearchReveal()
        isSearching = false
        showsSearchResult = false
        searchQuery = ""
    }

    /// Scrolls to a row, unless the whole conversation is visible: there is nowhere to go, and
    /// SwiftUI would leave content that fits lower by the height of the header when the app
    /// starts in a conversation.
    private func scroll(_ proxy: ScrollViewProxy, to id: AnyHashable, anchor: UnitPoint) {
        guard !contentFits else { return }
        if isInLowerHalf(id) {
            // Already on screen below the fold; the thread shows what comes right before it.
            proxy.scrollTo(AnyHashable(Self.bottomID), anchor: .bottom)
        } else if let message = id.base as? UUID,
                  !(followedReading.map { $0.height(of: id) != nil } ?? (visibleRows.revealed?.message == message)) {
            // By its own id, not the `AnyHashable` of its row: a row that is not built yet is
            // known only by the id of its message, and any other is ignored. That id stands for
            // what is above the message too, such as the unread divider, so a row that is built,
            // as the measured one of a jump, goes by the id of its row.
            proxy.scrollTo(message, anchor: anchor)
        } else {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    /// Whether nothing on screen can move because the display sleeps, on the Mac: a scroll that is
    /// animated then never runs, not even once the display wakes up.
    private static var isDisplayAsleep: Bool {
        #if os(macOS)
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
        #else
        false
        #endif
    }

    /// Scrolls to the end of the conversation, below the latest message and transfer card, and makes
    /// sure that it gets there. Not before the opening position is applied, which may be another.
    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        endReveal()
        visibleRows.startsToEnd()
        if openingRow != nil {
            reading.arrive()
        }
        if animated && !reduceMotion && !Self.isDisplayAsleep {
            withAnimation {
                scroll(proxy, to: AnyHashable(Self.bottomID), anchor: .bottom)
            }
            settleAtEnd(proxy, after: 500_000_000)
        } else {
            scroll(proxy, to: AnyHashable(Self.bottomID), anchor: .bottom)
            if isPositioned {
                settleAtEnd(proxy, after: 50_000_000)
            }
        }
    }

    /// The motion of Jump to latest message; nil with Reduce Motion, which jumps at once.
    private var latestAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.28)
    }

    /// Shows or hides Jump to latest message for what is on screen; not before the opening position
    /// is applied, nor while a new width is laid out.
    private func updateJump() {
        guard isPositioned, !reading.isHeld else { return }
        let wasShown = jump.isShown
        jump.update(visibleRows.viewport)
        if jump.isShown != wasShown { jumpChanged?(jump.isShown) }
    }

    /// Jump to latest message: goes to the end, below the receipts and the transfer cards. The
    /// draft, the selection and the keyboard stay as they are, and VoiceOver goes to the latest
    /// message unless the composer is edited.
    private func jumpToLatest(_ proxy: ScrollViewProxy) {
        visibleRows.startsToEnd()
        reading.arrive()
        #if os(macOS)
        let glides = !reduceMotion
        #else
        let glides = false
        #endif
        if !glides {
            withAnimation(latestAnimation) {
                scroll(proxy, to: AnyHashable(Self.bottomID), anchor: .bottom)
            }
        }
        settleAtEnd(proxy, after: glides || reduceMotion ? 50_000_000 : 330_000_000, glides: glides) {
            // The reader chose to pass them by.
            pendingNew = []
            if !inputFocused, let last = model.messages(with: destination).last {
                accessibilityFocus = .message(last.id)
            }
        }
    }

    /// Scrolls to the end again, never animated, if a scroll that went there missed it, short of it
    /// or past it: the rows on the way get their heights only then. The same if the end was reached
    /// but not reported, which would leave Jump to latest message there, or keep an old reading
    /// position that a half-open iPhone Duo goes back to with the keyboard. Looks first after `delay`
    /// nanoseconds, when it also calls `arrived`. Ends when the reader scrolls. With `glides`, on
    /// the Mac, it first goes there itself, and a key ends it too; the way to a new message goes on
    /// while the reader types.
    private func settleAtEnd(_ proxy: ScrollViewProxy, after delay: UInt64, glides: Bool = false, arrived: @escaping () -> Void = {}) {
        endReveal()
        jump.isOnWayToEnd = true
        revealTask = Task { @MainActor in
            #if os(macOS)
            let monitor = MacScrollStop(atKeys: glides) {
                revealTask?.cancel()
                visibleRows.leavesEnd()
                jump.isOnWayToEnd = false
                updateJump()
            }
            defer { monitor.end() }
            if glides {
                await glideToEnd(proxy)
            }
            #endif
            for (index, delay) in [delay, 150_000_000, 300_000_000].enumerated() {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, !isDragging else { return }
                // The viewport and the reading position have an observer each: either can miss it.
                if let viewport = visibleRows.viewport, !viewport.isAtEnd || followedReading?.isAwayFromEnd == true {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    // On a busy device the last report can be an older place, with the conversation
                    // at its end already: going there again would move nothing and report nothing.
                    // So it stops 1 pt short of the end first.
                    let height = max(viewport.visibleHeight, 2)
                    withTransaction(transaction) {
                        scroll(proxy, to: AnyHashable(Self.bottomID), anchor: UnitPoint(x: 0.5, y: height / (height - 1)))
                    }
                    // Until that is reported: on a busy device both could be laid out as one.
                    for _ in 0..<12 where visibleRows.viewport == viewport {
                        try? await Task.sleep(for: .milliseconds(16))
                        guard !Task.isCancelled, !isDragging else { return }
                    }
                    withTransaction(transaction) {
                        scroll(proxy, to: AnyHashable(Self.bottomID), anchor: .bottom)
                    }
                }
                if index == 0 { arrived() }
            }
            // Not there after all, or a message arrived that nobody followed.
            jump.isOnWayToEnd = false
            updateJump()
        }
    }

    #if os(macOS)
    /// Goes to the end in 280 ms, easing out, in steps of its own: a scroll that SwiftUI
    /// animates goes on when a key asks to stop it. Ends where it is when the task is cancelled.
    private func glideToEnd(_ proxy: ScrollViewProxy) async {
        guard let start = visibleRows.viewport?.distanceToEnd else { return }
        let clock = ContinuousClock(), began = clock.now, duration = Duration.milliseconds(280)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        // The first step comes after a moment: rows not built yet only have an estimated height, so
        // it could lead away from the end.
        try? await Task.sleep(for: .milliseconds(8))
        while !Task.isCancelled, !isDragging, let height = visibleRows.viewport?.visibleHeight, height > 1 {
            let progress = min((clock.now - began) / duration, 1)
            let distance = max(start * (1 - UnitCurve.easeOut.value(at: progress)), 12)
            // The end is 1 pt high, above 12 pt of margin. Its part at `y` goes to the part of the
            // visible height at `y`, below the composer for more than 1.
            let anchor = UnitPoint(x: 0.5, y: (distance + height - 13) / (height - 1))
            withTransaction(transaction) {
                proxy.scrollTo(AnyHashable(Self.bottomID), anchor: anchor)
            }
            guard progress < 1 else { return }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
    #endif

    /// The reading position to follow; nil on iPhone and on the Mac, where the width stays.
    private var followedReading: ConversationReading? {
        anchors == nil ? nil : reading
    }

    /// Keeps the reading position for a layout change that rebuilds the conversation; nothing is
    /// kept on iPhone.
    private func recordAnchor() {
        guard isPositioned, let anchors, let position = reading.position else { return }
        anchors.record(position, for: destination)
    }

    /// Scrolls to a reading position: the end for a reader who was there, else the message at its
    /// distance from the header.
    private func scroll(_ proxy: ScrollViewProxy, to position: ReadingPosition) {
        if position.isNearBottom {
            scroll(proxy, to: AnyHashable(Self.bottomID), anchor: .bottom)
        } else {
            let anchor = position.scrollAnchor(newHeight: reading.height(of: position.id), visibleHeight: reading.visibleHeight)
            scroll(proxy, to: position.id, anchor: anchor)
        }
    }

    /// Keeps the reading position while a new width wraps the messages again, never animated:
    /// at once, then as the row heights settle. A reader who starts to drag takes over. A jump that
    /// still settles goes on to its message: the two would move the conversation in turn, and the
    /// message could end up out of view.
    private func holdPosition(_ proxy: ScrollViewProxy) {
        holdTask?.cancel()
        guard isPositioned, let position = reading.position else {
            // Still opening: the opening position is applied to the new width.
            reading.release()
            return
        }
        let openingRow = reading.isOpening ? openingRow : nil
        // Now: the jump can end before the task starts.
        let jumpedTo = revealTarget
        holdTask = Task { @MainActor in
            var message = jumpedTo
            for delay: UInt64 in [0, 50_000_000, 150_000_000, 300_000_000] {
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: delay)
                }
                guard !Task.isCancelled else { return }
                if isDragging { break }
                message = revealTarget ?? message
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    if let message {
                        let target = jumpTarget(for: message)
                        scroll(proxy, to: target.id, anchor: target.anchor)
                    } else if let openingRow {
                        scroll(proxy, to: openingRow.id, anchor: openingRow.anchor)
                    } else {
                        scroll(proxy, to: position)
                    }
                }
            }
            reading.release()
            finishHold()
        }
    }

    /// Looks at what the new width shows once it is laid out: only now messages count as seen.
    private func finishHold() {
        if isNearBottom {
            pendingNew = []
            if focusMessageID != nil {
                model.readConversationToEnd(with: destination)
            }
        } else {
            pendingNew.removeAll { visibleRows.ids.contains(AnyHashable($0)) }
        }
        updateJump()
        recordAnchor()
    }

    /// Where the conversation opens (RM-062): the day chip at a date boundary, else one short
    /// preceding message (not at accessibility sizes), then the divider and the first unread
    /// message; without unread messages, the latest. The scroll clamps at the bottom when the
    /// rest fits.
    private func openingTarget(in messages: [StoredMessage]) -> (id: AnyHashable, anchor: UnitPoint) {
        guard let first = unread.firstID, let index = messages.firstIndex(where: { $0.id == first }) else {
            return (AnyHashable(Self.bottomID), .bottom)
        }
        // About 12 pt below the header.
        let top = UnitPoint(x: 0.5, y: 0.015)
        if ConversationDays.firstOfDay(in: messages).contains(first) {
            return (Self.dayID(first), top)
        }
        if index > 0, !dynamicTypeSize.isAccessibilitySize, Self.isShort(messages[index - 1]) {
            return (AnyHashable(messages[index - 1].id), top)
        }
        return (AnyHashable(Self.unreadID), top)
    }

    /// Whether a message fits in about 82 pt above the divider: one line of plain text and its
    /// time or receipt.
    private static func isShort(_ message: StoredMessage) -> Bool {
        !message.hasAttachments && message.title.isEmpty && message.text.count <= 34
            && !message.text.contains("\n") && (message.direction == .outbound || message.signature != .invalid)
            && message.signature != .unknownSender
    }

    /// Positions the conversation at open, never animated. A lazy stack ignores a scroll before
    /// its rows exist, so it waits for the first layout, then scrolls again once the estimated
    /// row heights settle, and makes sure that it reached the end if it opens there. VoiceOver
    /// starts on the divider, else on the latest message; a search result opens centered on its
    /// message and outlines it. A conversation rebuilt by a layout change opens where it was being
    /// read instead (see `ConversationAnchors`).
    private func positionAtOpen(_ proxy: ScrollViewProxy, messages: [StoredMessage]) async {
        let focus = focusMessageID.flatMap { id in messages.contains { $0.id == id } ? id : nil }
        // A search result that was still opening opens again.
        let kept = anchors?.open(destination, in: reading, isSplit: windowLayout?.isSplit == true).flatMap { $0.isCentered && focus != nil ? nil : $0 }
        let target = focus.map { (id: AnyHashable($0), anchor: UnitPoint.center) } ?? openingTarget(in: messages)
        if let kept {
            isNearBottom = kept.isNearBottom
        }
        let opensAtEnd = kept?.isNearBottom ?? (target.id == AnyHashable(Self.bottomID))
        if let anchors {
            // Another layout that comes before the scroll arrives goes to the same place. The divider
            // goes away when the conversation is built again: its message takes its place.
            let row = focus ?? unread.firstID
            let opening = kept ?? ReadingPosition(
                id: opensAtEnd ? AnyHashable(Self.bottomID) : row.map { AnyHashable($0) } ?? target.id,
                isNearBottom: opensAtEnd, offset: Self.dividerRoom, isCentered: focus != nil
            )
            openingRow = kept == nil && !opensAtEnd ? target : nil
            reading.open(at: opening)
            anchors.record(opening, for: destination)
        }
        jump.isOnWayToEnd = opensAtEnd
        for delay: UInt64 in [0, 50_000_000, 150_000_000] {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled else {
                jump.isOnWayToEnd = false
                return
            }
            if opensAtEnd {
                visibleRows.startsToEnd()
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if let kept {
                    scroll(proxy, to: kept)
                } else {
                    scroll(proxy, to: target.id, anchor: target.anchor)
                }
            }
            isPositioned = true
        }
        if opensAtEnd {
            // Under load the text size and the height of the composer can come only now.
            settleAtEnd(proxy, after: 150_000_000)
        }
        updateJump()
        if let kept {
            if focus != nil, isNearBottom {
                model.readConversationToEnd(with: destination)
            }
            accessibilityFocus = (kept.id.base as? UUID ?? (kept.isNearBottom ? messages.last?.id : nil)).map { .message($0) }
        } else if let focus {
            // A search result: the same reveal as a reply's original, outlined briefly.
            scrollRequest = ScrollRequest(id: focus, highlights: true)
            if isNearBottom {
                // The rest of the conversation fits on screen: nothing was skipped.
                model.readConversationToEnd(with: destination)
            }
        } else if unread.firstID != nil {
            accessibilityFocus = .unreadDivider
        } else if let last = messages.last {
            accessibilityFocus = .message(last.id)
        }
        guard anchors != nil else { return }
        // Only what the layout answered counts as a try: a busy device can take long to draw at all.
        var tries = 0, answers = 0, reports = reading.reports
        repeat {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            if reading.isOpening {
                await openAgain(proxy)
            }
            tries += 1
            if reading.reports != reports {
                answers += 1
                reports = reading.reports
            }
        } while reading.isOpening && answers < 12 && tries < 60
        reading.arrive()
        recordAnchor()
    }

    /// Goes once more to where the conversation opens, if it is not there: on a busy device the scrolls
    /// can come before the rows, or arrive without a report.
    private func openAgain(_ proxy: ScrollViewProxy) async {
        guard let position = reading.position, !reading.isHeld, !isDragging else { return }
        guard !position.isNearBottom else {
            settleAtEnd(proxy, after: 0)
            // The next try would cancel this one, and a slow device would never get to its last scroll.
            await revealTask?.value
            return
        }
        guard !reading.showsOpening else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        // The message first, which builds its row; then what is above it, such as the divider.
        withTransaction(transaction) { scroll(proxy, to: position) }
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled, !isDragging, reading.isOpening, !reading.isHeld else { return }
        withTransaction(transaction) {
            if let openingRow {
                scroll(proxy, to: openingRow.id, anchor: openingRow.anchor)
            } else {
                scroll(proxy, to: position)
            }
        }
    }

    #if os(iOS)
    /// Shows the conversation again after a screen that covered it, where it was being read. A
    /// reader at the end stays at the end, below the messages that arrived meanwhile. A new width
    /// that came meanwhile is held by `holdPosition`.
    private func keepPosition(_ proxy: ScrollViewProxy) {
        if isNearBottom, !reading.isHeld {
            scrollToBottom(proxy, animated: false)
        }
    }
    #endif

    /// Handles a change of the messages: a batch of new incoming messages is followed by a
    /// reader within 44 pt of the end who is not dragging; otherwise it joins the live count
    /// and is announced once, without moving the focus. Our own new message always shows.
    private func receive(_ updated: [StoredMessage], proxy: ScrollViewProxy) {
        let fresh = ConversationUnread.newIncoming(in: updated, known: knownIDs)
        // While a new width is laid out, what counts is where the reader was before it.
        // A reader on the way to the end counts as there: the chat just opened, or the messages
        // before these are still being followed.
        let isNearBottom = reading.isHeld
            ? reading.position?.isNearBottom ?? isNearBottom : isNearBottom || visibleRows.headsToEnd
        let sentNew = updated.contains { $0.direction == .outbound && !knownIDs.contains($0.id) }
        knownIDs = Set(updated.map(\.id))
        let present = Set(knownIDs)
        pendingNew.removeAll { !present.contains($0) }
        if sentNew || (!fresh.isEmpty && isNearBottom && !isDragging) {
            scrollToBottom(proxy, animated: isPositioned)
            pendingNew = []
        } else if !fresh.isEmpty {
            // In conversation order, so the live count goes first to the topmost new message,
            // also when one delivered later sits above those already waiting.
            // A message whose place is already on screen was seen at once.
            let waiting = Set(pendingNew).union(fresh).filter {
                !visibleRows.ids.contains(AnyHashable($0)) && !isInLowerHalf(AnyHashable($0))
            }
            pendingNew = updated.map(\.id).filter { waiting.contains($0) }
            AccessibilityNotification.Announcement(ConversationUnread.newMessagesTitle(fresh.count)).post()
        }
    }

    /// The live count's action: goes to the first pending message, keeping the rest in the
    /// count until they come into view. The draft, selection and keyboard stay as they are.
    private func jumpToFirstNew(_ proxy: ScrollViewProxy) {
        guard let first = pendingNew.first else { return }
        endReveal()
        visibleRows.leavesEnd()
        reading.arrive()
        if reduceMotion {
            scroll(proxy, to: AnyHashable(first), anchor: .top)
        } else {
            withAnimation {
                scroll(proxy, to: AnyHashable(first), anchor: .top)
            }
        }
        pendingNew.removeAll { $0 == first }
        if !inputFocused {
            accessibilityFocus = .message(first)
        }
    }
}

/// The composer (`mvp-draft-*` and `mvp-access-*` boards): the "Message" field, the length
/// ring, and the round Send button.
///
/// Below 80% of the limit only the field and Send show, side by side. From 80% the field takes
/// the full width with the controls below it, and a 24 pt ring (28 pt at accessibility sizes)
/// sits immediately before Send: neutral, amber with `!` from 95% through the limit, red with a
/// cross over it, where Send is disabled and "Remove N characters" names the exact repair (on
/// its own full-width row at accessibility sizes). The draft is never trimmed or cut. Crossing
/// 95% from below and crossing the limit are each announced once.
struct ComposerBar: View {
    /// The composer's text, read only in this view's body.
    @Bindable var composerDraft: ComposerDraft
    let limit: Int
    #if os(iOS)
    /// Whether the field is focused.
    @Binding var focused: Bool
    #else
    var focused: FocusState<Bool>.Binding
    #endif
    let send: () -> Void
    /// Opens the attach menu from the paperclip; nil hides it.
    var attach: (() -> Void)?
    /// Starts a voice note from the mic that stands in for Send on an empty draft (Mac);
    /// nil keeps Send.
    var record: (() -> Void)?
    /// Whether the draft has attachments, so that Send works with no text.
    var hasAttachments = false
    /// Whether something attached is known not to work with the text as the caption: Send waits
    /// until it was changed, and the text can be edited meanwhile.
    var isBlocked: (String) -> Bool = { _ in false }
    /// Receives the bytes of an image pasted into the field (iOS); nil pastes text only.
    var pasteImage: ((Data) -> Void)?
    /// Receives a video pasted into the field; nil pastes text only.
    var pasteVideo: ComposerVideoPaste?
    /// The most lines the field grows to at accessibility sizes: fewer under a reply strip, so
    /// the editor and Cancel reply stay reachable.
    var maximumLargeLines = 3
    /// The VoiceOver focus of the conversation, bound to the field and Send.
    var accessibilityFocus: AccessibilityFocusState<ChatFocus?>.Binding?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.conversationColors) private var colors
    /// The iPad window layout, for the reading area and its margins; nil on iPhone.
    @Environment(\.windowLayout) private var windowLayout

    /// The paperclip, then the field with its controls.
    var body: some View {
        HStack(alignment: .bottom, spacing: ComposerGeometry.gap) {
            if let attach {
                AttachButton(action: attach)
                    .padding(.bottom, (ComposerGeometry.field - ComposerGeometry.attach) / 2)
            }
            field
        }
        // The same centered reading area as the messages; a no-op on iPhone.
        #if os(macOS)
        .conversationMargins()
        #else
        .frame(maxWidth: ConversationLayout.readingWidth)
        .padding(.horizontal, ConversationLayout.sideMargin(for: windowLayout))
        .frame(maxWidth: .infinity)
        #endif
        .padding(.top, 6)
        .padding(.bottom, ComposerGeometry.bottomInset)
        .background(MagHopSurface.background.opacity(0.94))
    }

    /// The field, the repair text, the ring, and the send button. Send stays beside the last line of
    /// the text; with the ring the text takes the whole width and the controls go below it.
    private var field: some View {
        let draft = composerDraft.text
        let state = MessageDraft(text: draft, limit: limit)
        let meter = ComposerMeter(draft: state)
        let isLarge = dynamicTypeSize.isAccessibilitySize
        // A line break grows the field as wrapped text does; only the ring takes a row of its own.
        let expanded = meter.isVisible
        let repair = meter.repairText
        // One layout whose kind changes keeps the same text field, its focus and its selection.
        let layout = expanded
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 6))
        return layout {
            input(maximumLines: isLarge ? maximumLargeLines : 5)
                .padding(.leading, expanded ? 8 : 18)
                .padding(.trailing, expanded ? 8 : 0)
                .padding(.vertical, expanded ? 6 : ComposerGeometry.fieldPadding)
                .accessibilityLabel("Message")
                .accessibilityHint(repair ?? "")
                .chatAccessibilityFocus(accessibilityFocus, .composer)
            if isLarge, let repair {
                repairText(repair)
                    .padding(.horizontal, 8)
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .center, spacing: 6) {
                if !isLarge, let repair {
                    repairText(repair)
                        .padding(.leading, 8)
                }
                if expanded {
                    Spacer(minLength: 0)
                }
                if meter.isVisible {
                    LengthRing(meter: meter, diameter: isLarge ? 28 : 24)
                }
                #if os(macOS)
                // Inline emoji, as in the Mac kit: the system Emoji & Symbols viewer.
                MacHeaderButton(title: "Insert emoji", systemImage: "face.smiling", tint: .secondary) {
                    focused.wrappedValue = true
                    DispatchQueue.main.async { NSApp.orderFrontCharacterPalette(nil) }
                }
                .help("Emoji & Symbols (⌃⌘Space)")
                #endif
                if let record, !hasAttachments, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // An empty draft: the mic in Send's place; text or an attachment brings
                    // Send back, disabled while the draft is invalid (Mac kit).
                    recordButton(record)
                } else {
                    sendButton(enabled: canSend(state))
                }
            }
        }
        .padding(expanded ? 8 : 0)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: expanded ? 22 : 25, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: expanded ? 22 : 25, style: .continuous)
                .strokeBorder(meter.isOver ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(ConversationStyle.hairline),
                              lineWidth: meter.isOver ? 1.5 : 1)
        }
        .onChange(of: meter.band) { previous, _ in
            if let text = meter.announcement(from: previous) {
                AccessibilityNotification.Announcement(text).post()
            }
        }
    }

    /// The "Message" field: a text view that also takes pasted images on iOS, a vertical text
    /// field on macOS. Both grow to `maximumLines` lines, then scroll.
    @ViewBuilder
    private func input(maximumLines: Int) -> some View {
        #if os(iOS)
        ComposerTextView(text: $composerDraft.text, isFocused: $focused, maximumLines: maximumLines, pasteImage: pasteImage, pasteVideo: pasteVideo)
        #else
        // Return sends when Send would, Shift-Return breaks the line (MacComposerField).
        MacComposerField(text: $composerDraft.text, focused: focused, maximumLines: maximumLines, send: {
            let state = MessageDraft(text: composerDraft.text, limit: limit)
            if canSend(state) { send() }
        }, pasteImage: pasteImage, pasteVideo: pasteVideo)
        #endif
    }

    /// Whether Send works: there is something to send, not too long and ready.
    private func canSend(_ state: MessageDraft) -> Bool {
        (state.canSend || (hasAttachments && !state.isTooLong)) && !isBlocked(state.text)
    }

    /// "Remove N characters", in the error color.
    private func repairText(_ text: String) -> some View {
        Text(text)
            .font(isLargeText ? .body.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundStyle(MagHopTone.badText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }

    /// Whether the text size is an accessibility size.
    private var isLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    /// The round Record voice note button of an empty draft: the accent symbol on the soft
    /// accent fill, the size of Send.
    private func recordButton(_ record: @escaping () -> Void) -> some View {
        Button(action: record) {
            Image(systemName: "mic")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: ComposerGeometry.action, height: ComposerGeometry.action)
                .background(MagHopThemedStyle.infoFill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .anchorPreference(key: SendCenterKey.self, value: .center) { $0 }
        .padding((ComposerGeometry.field - ComposerGeometry.action) / 2)
        .help("Record voice note")
        .accessibilityLabel("Record voice note")
        .accessibilityHint("Asks for the microphone the first time")
    }

    /// The round Send button, at least 44 × 44 pt.
    private func sendButton(enabled: Bool) -> some View {
        return Button(action: send) {
            Image(systemName: "arrow.up")
                .font(.system(size: ComposerGeometry.action > 40 ? 18 : 15, weight: .semibold))
                .foregroundStyle(enabled ? colors.actionText : colors.disabledText)
                .frame(width: ComposerGeometry.action, height: ComposerGeometry.action)
                .background(enabled ? colors.action : colors.disabledFill, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .anchorPreference(key: SendCenterKey.self, value: .center) { $0 }
        .padding((ComposerGeometry.field - ComposerGeometry.action) / 2)
        .accessibilityLabel("Send message")
        .chatAccessibilityFocus(accessibilityFocus, .send)
        // A hardware keyboard on iPad: Return adds a line, Command-Return sends.
        .padKeyboardShortcut(.return)
    }
}

/// The informational length ring beside Send: a track and an arc that fills clockwise from
/// twelve o'clock, with `!` in the warning band and a cross over the limit, so the states differ
/// without color. It is read-only: a tap leaves the keyboard, caret and selection alone.
struct LengthRing: View {
    let meter: ComposerMeter
    /// 24 pt, or 28 pt at accessibility sizes; the stroke scales with it (2.4 pt at 24 pt).
    let diameter: CGFloat

    /// The ring in its 44 pt tall slot.
    var body: some View {
        let scale = diameter / 24
        let color = Self.color(for: meter.band)
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.25), lineWidth: 2.4 * scale)
            Circle()
                .trim(from: 0, to: meter.fraction)
                .stroke(color, style: StrokeStyle(lineWidth: 2.4 * scale))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 20 * scale, height: 20 * scale)
        .overlay {
            RingMark(band: meter.band)
                .stroke(color, style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round))
                .frame(width: diameter, height: diameter)
        }
        .frame(width: diameter + 8, height: MagHopStyle.minimumTarget)
        .contentShape(Rectangle())
        .onTapGesture {
            // Informational: swallow the tap so focus and selection stay where they are.
        }
        .accessibilityElement()
        .accessibilityLabel(ComposerMeter.accessibilityLabel)
        .accessibilityValue(meter.accessibilityValue)
    }

    /// Secondary text, warning and error colors of the active appearance.
    static func color(for band: ComposerMeter.Band) -> Color {
        switch band {
        case .quiet, .neutral: Color.secondary
        case .warning: MagHopTone.warningText
        case .over: MagHopTone.badText
        }
    }
}

/// The center mark of the ring, drawn on a 24-point grid: `!` in the warning band, a cross
/// over the limit, nothing otherwise.
private struct RingMark: Shape {
    let band: ComposerMeter.Band

    /// The mark scaled to `rect`.
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit)
        }
        var path = Path()
        switch band {
        case .warning:
            path.move(to: point(12, 7.5))
            path.addLine(to: point(12, 12.8))
            path.move(to: point(12, 16))
            path.addLine(to: point(12, 16.1))
        case .over:
            path.move(to: point(9, 9))
            path.addLine(to: point(15, 15))
            path.move(to: point(15, 9))
            path.addLine(to: point(9, 15))
        case .quiet, .neutral:
            break
        }
        return path
    }
}

/// The frame of a bubble in the window, updated without redrawing the row.
final class FrameBox {
    /// The latest frame.
    var frame: CGRect = .zero
}

extension View {
    /// Keeps this view's frame in the window in `box`.
    /// On the Mac, Reply and More hang from it too.
    func reportsFrame(to box: FrameBox) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.frame = $0 }
            #if os(macOS)
            .anchorPreference(key: MacBubbleBounds.self, value: .bounds) { $0 }
            #endif
    }
}

#if os(macOS)
extension EnvironmentValues {
    /// Whether every message shows its Reply and More without the pointer or the keyboard focus.
    @Entry var alwaysShowsMessageActions = false
}

/// The bounds of the painted bubble of a message, without its time line, receipt and reaction.
private struct MacBubbleBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    /// Keeps the first: a row has one bubble.
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}
#endif

/// A message that a sheet is about.
struct MessageTarget: Identifiable, Equatable {
    /// The message.
    let id: UUID
}

/// Presents the message menu over everything, the navigation bar included: full screen on iOS
/// with a clear background (the menu draws its own dimming), as an overlay elsewhere.
private struct MessageMenuPresenter<Menu: View>: ViewModifier {
    let request: MessageMenuRequest?
    @ViewBuilder let content: (MessageMenuRequest) -> Menu

    /// The content with the menu.
    func body(content view: Content) -> some View {
        #if os(iOS)
        view.fullScreenCover(isPresented: .constant(request != nil)) {
            if let request {
                content(request)
                    .presentationBackground(.clear)
            }
        }
        #else
        view.overlay {
            if let request {
                content(request)
            }
        }
        #endif
    }
}

/// A message the conversation scrolls to.
struct ScrollRequest: Equatable {
    /// The message.
    let id: UUID
    /// Whether it is outlined for a moment (the original of a reply).
    let highlights: Bool
}

/// Where the VoiceOver focus of a conversation goes after a command.
enum ChatFocus: Hashable {
    /// A message.
    case message(UUID)
    /// The trash button under a failed message.
    case trash(UUID)
    /// Review under a message that waits for the decision about our radio.
    case review(UUID)
    /// The message field.
    case composer
    /// Send beside it.
    case send
    /// The chat header, when no message is left.
    case header
    /// The unread divider, where VoiceOver starts when the conversation opens.
    case unreadDivider
}

/// Measures whether the end of the conversation is within 44 pt and whether the reader is
/// dragging.
private struct ScrollBottomTracking: ViewModifier {
    @Binding var isNearBottom: Bool
    @Binding var isDragging: Bool
    /// Whether the whole conversation is visible; set on iPhone and iPad only.
    @Binding var contentFits: Bool
    /// Called when the visible height shrinks (the keyboard, a taller composer) while the end
    /// of the conversation was within 44 pt, to keep the end in view; on iPhone and iPad also,
    /// with true for an animated scroll, when a conversation that fit outgrows the screen.
    var keepEnd: (_ animated: Bool) -> Void = { _ in }
    /// Called when the reader starts to drag.
    var dragged: () -> Void = {}
    /// Called with each new viewport.
    var moved: (ConversationViewport) -> Void = { _ in }
    /// Which reports count: all, except in tests.
    @Environment(\.takesViewportReport) private var takesReport

    #if os(macOS)
    /// The content with the scroll observers.
    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                isDragging = phase == .interacting
                if isDragging { dragged() }
            }
            .onScrollGeometryChange(for: ConversationViewport.self) { geometry in
                ConversationViewport(geometry)
            } action: { old, new in
                guard takesReport?(new) != false else { return }
                moved(new)
                isNearBottom = new.isNearEnd(after: old, wasNearEnd: isNearBottom)
                if !isDragging, new.coversEnd(after: old) {
                    keepEnd(false)
                }
            }
    }
    #else
    /// The content with the scroll observers.
    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                isDragging = phase == .interacting
                if isDragging { dragged() }
            }
            .onScrollGeometryChange(for: ConversationViewport.self) { geometry in
                ConversationViewport(geometry)
            } action: { old, new in
                guard takesReport?(new) != false else { return }
                moved(new)
                contentFits = new.contentFits
                isNearBottom = new.isNearEnd(after: old, wasNearEnd: isNearBottom)
                guard !isDragging else { return }
                if new.coversEnd(after: old) {
                    keepEnd(false)
                } else if new.outgrows(old) {
                    keepEnd(true)
                }
            }
    }
    #endif
}

/// Where Delete message was chosen, so that Cancel returns the focus there.
enum DeletionOrigin: Equatable {
    /// The trash button under the message.
    case control
    /// The message's menu, its VoiceOver actions, or Message info.
    case message
}

/// A message waiting for the confirmation of Delete this message?.
struct DeletionRequest: Identifiable, Equatable {
    /// The stable id of the message.
    let id: UUID
    /// Where the focus returns on Cancel.
    let origin: ChatFocus
}

/// A sentence shown briefly above the composer, such as "Message deleted." Hidden from VoiceOver,
/// which hears the announcement instead.
private struct ComposerNotice: View {
    /// The sentence.
    let text: String

    /// The capsule with the text.
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(MagHopSurface.group, in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.12), radius: 9, y: 3)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Binds the VoiceOver focus of this element to `target` when a binding is given.
    @ViewBuilder
    func chatAccessibilityFocus(_ binding: AccessibilityFocusState<ChatFocus?>.Binding?, _ target: ChatFocus) -> some View {
        if let binding {
            accessibilityFocused(binding, equals: target)
        } else {
            self
        }
    }
}

/// The outlined capsule that starts each day of a conversation.
private struct DayChip: View {
    let text: String
    @Environment(\.conversationColors) private var colors

    /// The capsule with the day: outlined in Glass, filled with the surface in Pop.
    var body: some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .magHopSupportingText()
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(colors.chipFill, in: Capsule())
            .overlay {
                Capsule().strokeBorder(colors.isPop ? colors.hairline : Color.secondary.opacity(0.3), lineWidth: 1)
            }
            .accessibilityAddTraits(.isHeader)
    }
}

/// "1 unread message" or "3 unread messages" between two rules, above the first message that
/// was unread when the conversation opened (`mvp-unread-*`): 2 pt rules and a bold accent label
/// in Pop, 1 pt rules and a semibold label in Glass, 12 pt between label and rules. The label
/// wraps at large sizes before the rules shorten. VoiceOver reads it as a heading.
private struct UnreadDivider: View {
    /// How many messages were unread at open; kept for the visit.
    let count: Int
    @Environment(\.conversationColors) private var colors

    /// The label between the rules.
    var body: some View {
        let title = ConversationUnread.dividerTitle(count)
        HStack(spacing: 12) {
            rule(colors)
            Text(title)
                .font(.subheadline.weight(colors.isPop ? .bold : .semibold))
                .foregroundStyle(colors.accent)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            rule(colors)
        }
        .frame(minHeight: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isHeader)
    }

    /// A rule on one side of the label.
    private func rule(_ colors: ConversationColors) -> some View {
        Rectangle()
            .fill(colors.accent.opacity(colors.isPop ? 0.75 : 0.5))
            .frame(height: colors.isPop ? 2 : 1)
            .frame(minWidth: 24, maxWidth: .infinity)
    }
}

/// The live count while reading (`mvp-unread-jump-*`): "2 new messages", centered above
/// the composer and the attachment tray; the arrow is Jump to latest message's. Solid primary colors in Pop, a bordered
/// translucent surface in Glass. It wraps at large sizes.
private struct NewMessagesButton: View {
    /// How many new messages wait below.
    let count: Int
    let action: () -> Void
    @Environment(\.conversationColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The button.
    var body: some View {
        Button(action: action) {
            Text(ConversationUnread.newMessagesTitle(count))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(colors.isPop ? colors.actionText : colors.accent)
                .padding(.horizontal, 18)
                .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 10 : 8)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .background {
                    if colors.isPop {
                        JumpToLatest.labelShape.fill(colors.action)
                    } else {
                        JumpToLatest.labelShape.fill(.regularMaterial)
                            .overlay { JumpToLatest.labelShape.strokeBorder(colors.hairline, lineWidth: 1) }
                    }
                }
                .contentShape(JumpToLatest.labelShape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ConversationUnread.newMessagesTitle(count))
        .accessibilityHint("Jump to the first new message below.")
    }
}

/// One message, read by VoiceOver as one element: sender, warning first when there is one,
/// text, time, and delivery state.
///
/// A long press opens the native context menu (`mvp-message-actions-*` and
/// `mvp-received-actions-*` boards) with the actions of `MessageAction.actions(for:isRevealed:)`
/// over a preview of the bubble limited to four lines (two at accessibility sizes); the same
/// actions are VoiceOver custom actions of the message.
///
/// Ours trail in a solid blue bubble with one receipt below (icon and text: Queued, Trying to
/// reach Maya…, Waiting for path, Waiting for link, Sent, Delivered, Preparing for offline delivery…, Sending to relay…, Stored for
/// delivery, Storage unconfirmed, or Not delivered), the note of offline delivery, and, when the
/// failure can be retried, Try again and a trash button on the next line
/// (`mvp-failed-message-*`). Received messages lead in a card; a pending signature keeps
/// the body with "Not verified yet" and one that can no longer be checked with "Couldn’t verify
/// message"; an invalid signature leads with "Invalid signature" and
/// hides the body until "Show message". A late message opens Message info from its bubble or
/// its time, which carries an info symbol.
struct MessageRow: View {
    let message: StoredMessage
    /// The peer's name, for VoiceOver.
    let senderName: String
    /// The peer's own name, for the note of a stored message; nil when it has none.
    var recipientName: String?
    let now: Date
    let isRevealed: Bool
    let toggleReveal: () -> Void
    /// Sends the message again after it failed, expired, or was stopped.
    var retry: (() -> Void)?
    /// Stops the attempts of the message.
    var stopSending: (() -> Void)?
    /// Opens Message info.
    var showInfo: (() -> Void)?
    /// Asks to delete the message from this device, from the trash button or the menu.
    var delete: ((DeletionOrigin) -> Void)?
    /// The VoiceOver focus of the conversation, bound to the message and its trash button.
    var accessibilityFocus: AccessibilityFocusState<ChatFocus?>.Binding?
    /// The model, to read attachments; nil for a message without them.
    var model: MessengerModel?
    /// The transfer of our message with attachments, while it is sending.
    var transfer: OutboundTransferState?
    /// What the engine does next for our message, while it is in progress.
    var attempt: OutboundAttemptState?
    /// Opens a photo, previews a file or saves a copy.
    var openAttachment: ((AttachmentRequest) -> Void)?
    /// Edit message, after a size refusal.
    var editMessage: (() -> Void)?
    /// Edit draft, on a message whose photo or video cannot be sent as it is or needs an answer.
    var editDraft: (() -> Void)?
    /// Send directly, on a message that asks for it.
    var sendDirectly: (() -> Void)?
    /// What has to be decided before our message goes by our radio.
    var radioDecision: RadioFileQuestion?
    /// What our text waits for when our radio cannot bring it further now.
    var radioWait: RadioTextWait?
    /// Review, on a message that waits for that decision.
    var reviewRadio: (() -> Void)?
    /// Whether "Unread at open" follows the time: a captured row of interleaved relay history.
    var unreadAtOpen = false
    /// Report message, for a received message (RM-064); nil hides it.
    var reportMessage: (() -> Void)?
    /// Whether the time line shows the send time and the arrival, "Sent 08:46 · Arrived 09:41":
    /// a received message that arrived late (`ConversationLateness`).
    var deliveredLater = false
    /// The quote of a reply: its original, or "Original message unavailable"; nil when the
    /// message is not a reply (RM-081).
    var replyQuote: ReplyQuote?
    /// The name of the quoted author ("You" for ours).
    var quoteAuthorName = ""
    /// The original's photo, fitted into the quote's 40 pt square.
    var quoteThumbnail: Image?
    /// Reply, by swipe, menu or VoiceOver; nil when the message cannot be answered.
    var reply: (() -> Void)?
    /// Show original message, from the quote; nil when the original is unavailable.
    var showOriginal: (() -> Void)?
    /// Whether the message is outlined after a jump from one of its replies.
    var isHighlighted = false
    /// The reactions of the message (RM-076).
    var reactions = MessageReactions()
    /// Whether the quick bar and React are offered.
    var canReact = false
    /// Opens the message menu; nil keeps the long press inert.
    var openMenu: ((MessageMenuRequest) -> Void)?
    /// Opens the Reactions sheet from the chip or View reactions.
    var viewReactions: (() -> Void)?
    /// Try again for a failed reaction; nil in a blocked chat.
    var retryReaction: (() -> Void)?
    /// Dismisses a failed reaction.
    var dismissReactionFailure: (() -> Void)?
    /// Whether the conversation asks this message to open its menu (Change reaction).
    var requestsMenu = false
    /// What the contact card of the message offers now; nil for a message without a card.
    var sharedContactState: SharedContactState?
    /// Carries out what the card offers; nil when it offers nothing.
    var openSharedContact: (() -> Void)?
    /// The button of the card, if it has one.
    private var sharedContactAction: SharedContactAction? {
        openSharedContact == nil ? nil : SharedContactAction(sharedContactState)
    }

    /// The bubble's frame in the window, kept without redrawing, so the menu lifts it in place.
    @ViewState private var frameBox = FrameBox()

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.conversationColors) private var colors
    /// The iPad window layout, which caps the bubbles at 490 pt beside Chats.
    @Environment(\.showsPhotosBesideCaptions) private var showsPhotosBesideCaptions
    @Environment(\.windowLayout) private var windowLayout

    /// The room kept free beside the widest bubble: on the Mac, Reply and More fit in it.
    private static var oppositeRoom: CGFloat {
        #if os(macOS)
        MacLayout.hoverActionsRoom
        #else
        48
        #endif
    }

    /// The bubble or the card of the message.
    var body: some View {
        HStack(spacing: 0) {
            if message.direction == .outbound {
                Spacer(minLength: Self.oppositeRoom)
                outgoing
                    #if os(macOS)
                    // Secondary click or Control-click; no primary hold, so a press selects
                    // text and opens items at once (audit 08).
                    .onMacSecondaryClick { presentMenu() }
                    .overlayPreferenceValue(MacBubbleBounds.self) { macHoverActions(leading: true, bubble: $0) }
                    .transformPreference(MacBubbleBounds.self) { $0 = nil }
                    .frame(maxWidth: MacLayout.messageMaximum, alignment: .trailing)
                    #else
                    .highPriorityGesture(longPress)
                    #endif
                    .modifier(SwipeToReply(isEnabled: reply != nil) { reply?() })
            } else {
                Group {
                    let notice = SignatureNotice(message)
                    if message.isCheckingAttachment, notice != .invalid {
                        CheckingAttachmentCard(size: (message.attachments ?? []).reduce(0) { $0 + $1.size }).reportsFrame(to: frameBox)
                    } else {
                        switch notice {
                        case .none: received
                        case .pending where isWithheldCard, .unavailable where isWithheldCard: received
                        case .pending, .unavailable: pending.reportsFrame(to: frameBox)
                        case .invalid: invalid.reportsFrame(to: frameBox)
                        }
                    }
                }
                #if os(macOS)
                .onMacSecondaryClick { presentMenu() }
                .overlayPreferenceValue(MacBubbleBounds.self) { macHoverActions(leading: false, bubble: $0) }
                .transformPreference(MacBubbleBounds.self) { $0 = nil }
                .frame(maxWidth: MacLayout.messageMaximum, alignment: .leading)
                #else
                .highPriorityGesture(longPress)
                #endif
                .modifier(SwipeToReply(isEnabled: reply != nil) { reply?() })
                Spacer(minLength: Self.oppositeRoom)
            }
        }
        #if os(macOS)
        // Reply and More show while the pointer is over the row, which spans the gap beside the
        // bubble too; with keyboard navigation the message takes focus, which shows them for the
        // next Tab, and Shift-F10 opens its actions (audit 08).
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .focusable(interactions: .activate)
        .focused($macFocus, equals: .message)
        .onKeyPress(phases: .down) { press in
            guard press.key.character == Character(UnicodeScalar(NSF10FunctionKey)!),
                  press.modifiers.contains(.shift), openMenu != nil else { return .ignored }
            presentMenu()
            return .handled
        }
        #endif
        .onChange(of: requestsMenu) { _, requested in
            if requested { presentMenu() }
        }
        #if DEBUG
        .task {
            // `--screen file-menu` and `files-menu`.
            guard FileScreenshot.requested != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled, FileScreenshot.takeMenu(message) { presentMenu() }
        }
        #endif
        .onAppear {
            if requestsMenu { presentMenu() }
            if VoiceMenuScreenshot.isRequested, exportableVoiceNote != nil {
                VoiceMenuScreenshot.isRequested = false
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    presentMenu()
                }
            }
        }
    }

    #if os(macOS)
    /// Whether the pointer is over the message's row, which shows Reply and More.
    @ViewState private var isHovered = false

    /// What has the keyboard focus in the row.
    private enum MacFocus: Hashable {
        /// The message itself, and its Reply and More.
        case message, reply, more
    }

    /// The part of the row with the keyboard focus, which also shows Reply and More.
    @FocusState private var macFocus: MacFocus?

    /// Whether Reply and More always show, for tests, which have no pointer.
    @Environment(\.alwaysShowsMessageActions) private var alwaysShowsActions

    /// Reply and More beside the message while the pointer is over its row or the keyboard focus
    /// is in it, outside the bubble on the side of the conversation's middle (`.context-btns` of
    /// the Mac boards). VoiceOver reaches the same actions on the message itself.
    ///
    /// They hang from the painted bubble (`MacLayout.hoverActionsOrigin`), so a wider receipt, a
    /// note or a reaction does not move them, and they do not change the size of the row.
    ///
    /// - Parameters:
    ///   - leading: Whether they are on the leading side: our messages.
    ///   - bubble: The bounds of the painted bubble.
    @ViewBuilder
    private func macHoverActions(leading: Bool, bubble: Anchor<CGRect>?) -> some View {
        if isHovered || macFocus != nil || alwaysShowsActions, openMenu != nil || reply != nil, let bubble {
            GeometryReader { proxy in
                let count = (reply == nil ? 0 : 1) + (openMenu == nil ? 0 : 1)
                let origin = MacLayout.hoverActionsOrigin(bubble: proxy[bubble], count: count, leading: leading)
                HStack(spacing: 0) {
                    if let reply {
                        hoverButton("arrowshape.turn.up.left", help: "Reply", action: reply)
                            .focused($macFocus, equals: .reply)
                    }
                    if openMenu != nil {
                        hoverButton("ellipsis", help: "More", action: presentMenu)
                            .focused($macFocus, equals: .more)
                    }
                }
                .fixedSize()
                .offset(x: origin.x, y: origin.y)
            }
            .accessibilityHidden(true)
        }
    }

    /// One 28 pt round button of the hover actions.
    private func hoverButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: MacLayout.hoverActionSize, height: MacLayout.hoverActionSize)
                .background(MagHopSurface.group, in: Circle())
                .overlay { Circle().strokeBorder(colors.hairline, lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
    #endif

    /// Touch and hold: opens the message menu. It goes before the taps and buttons of the bubble,
    /// so lifting the finger after it opens no link and presses nothing; a shorter touch fails it
    /// and reaches them.
    private var longPress: some Gesture {
        LongPressGesture(minimumDuration: 0.4)
            .onEnded { _ in
                presentMenu()
            }
    }

    /// Opens the message menu over the bubble: the quick bar (when eligible), the preview and
    /// the text actions.
    private func presentMenu() {
        guard let openMenu else { return }
        // Holding an audio file pauses it and keeps the position (`mvp-audio-files-*`).
        for file in audioFiles {
            AudioFileBubbleContent.pause(file)
        }
        openMenu(MessageMenuRequest(
            id: message.id, frame: frameBox.frame, isOutgoing: message.direction == .outbound,
            preview: AnyView(menuPreview), items: menuItemList
        ))
    }

    /// The text actions of the menu, in order: Reply, the message's actions, Report message.
    private var menuItemList: [MessageMenuItem] {
        var items: [MessageMenuItem] = []
        if let reply {
            items.append(MessageMenuItem(title: "Reply", systemImage: "arrowshape.turn.up.left", action: reply))
        }
        // Save to Files and Share… of a voice note or of files, grouped above Message info (RM-085).
        let exports = voiceNoteExportItems + videoExportItems + fileExportItems
        var exportIndex: Int?
        // Copy transcript and Hide transcript follow the caption's Copy, else Reply (RM-088).
        var transcriptItems = transcriptMenuItems
        let caption = transcriptItems.isEmpty ? nil : "Copy caption"
        var editPending = offersEditInMenu
        // The way on after a failure, as below the bubble.
        if offersEditDraft, let editDraft {
            items.append(MessageMenuItem(title: Self.editDraftTitle, systemImage: "pencil", action: editDraft))
        }
        for action in actions {
            if editPending, action == .info || action == .deleteMessage, let editMessage {
                items.append(MessageMenuItem(title: "Edit message", systemImage: "pencil", action: editMessage))
                editPending = false
            }
            if action != .copy, !transcriptItems.isEmpty {
                items += transcriptItems
                transcriptItems = []
            }
            if action == .info, exportIndex == nil, !exports.isEmpty {
                exportIndex = items.count
                items += exports
            }
            let title = action == .copy ? caption ?? action.title : action.title
            items.append(MessageMenuItem(title: title, systemImage: action.systemImage, isDestructive: action.isDestructive) {
                perform(action)
            })
        }
        items += transcriptItems
        if exportIndex == nil, !exports.isEmpty {
            exportIndex = items.count
            items += exports
        }
        if let reportMessage {
            items.append(MessageMenuItem(title: "Report message", systemImage: "flag", action: reportMessage))
        }
        if let exportIndex {
            items[exportIndex].startsGroup = exportIndex > 0
            let next = exportIndex + exports.count
            if next < items.count { items[next].startsGroup = true }
        }
        return items
    }

    /// The voice note whose original can be saved or shared: complete on this device and
    /// shown in the bubble (not behind a signature notice). Checked again on every menu.
    private var exportableVoiceNote: StoredAttachment? {
        guard let model, openAttachment != nil, SignatureNotice(message) == .none,
              message.attachments?.contains(where: { $0.kind == .audio && !$0.isRemoved }) == true else { return nil }
        return model.exportableVoiceNote(of: message)
    }

    /// Save to Files and Share… for the menu, empty when the voice note is not available.
    private var voiceNoteExportItems: [MessageMenuItem] {
        guard let note = exportableVoiceNote, let openAttachment else { return [] }
        return VoiceNoteExport.Action.allCases.map { action in
            MessageMenuItem(title: action.title, systemImage: action.systemImage) {
                openAttachment(.exportVoiceNote(note, action))
            }
        }
    }

    /// The audio file attachments of the bubble that play inline, whose file actions move to
    /// the menu (the bubble's tap plays them).
    private var audioFiles: [StoredAttachment] {
        guard openAttachment != nil, SignatureNotice(message) == .none else { return [] }
        return (message.attachments ?? []).filter(AudioFileValidator.isCandidate)
    }

    /// What the menu and VoiceOver offer for the files of the bubble, checked when they are
    /// asked for: Save and Share… for one file whose copy is here, Files… for two or more.
    private var fileChoice: FileExport.MenuChoice {
        guard let model, openAttachment != nil else { return .nothing }
        return FileExport.menuChoice(FileExport.files(of: message)) { model.hasLocalCopy($0, of: message) }
    }

    /// Save video (Save… on the Mac) and Share… of a video whose copy is here.
    private var videoExportItems: [MessageMenuItem] {
        guard let openAttachment, let video, !message.isAwaitingPreparation else { return [] }
        if case .gone = video.content { return [] }
        let attachment = video.attachment
        return [
            MessageMenuItem(key: "save-\(attachment.id)", title: VideoText.saveAction, systemImage: "square.and.arrow.down") {
                openAttachment(.chooseVideoExport(attachment))
            },
            MessageMenuItem(key: "share-\(attachment.id)", title: FileDetailsText.share, systemImage: "square.and.arrow.up") {
                openAttachment(.shareVideo(attachment))
            },
        ]
    }

    /// Save to Files (Save… on the Mac) and Share… of the one file, or Files… for the list.
    private var fileExportItems: [MessageMenuItem] {
        guard let openAttachment else { return [] }
        switch fileChoice {
        case .nothing:
            return []
        case .one(let file):
            return [
                MessageMenuItem(key: "save-\(file.id)", title: AttachmentSaveText.save, systemImage: "folder") { openAttachment(.saveToFiles(file)) },
                MessageMenuItem(key: "share-\(file.id)", title: FileDetailsText.share, systemImage: "square.and.arrow.up") {
                    openAttachment(.share(file))
                },
            ]
        case .several:
            return [MessageMenuItem(title: FileDetailsText.filesAction, systemImage: "folder") { openAttachment(.chooseFile) }]
        }
    }

    /// The voice note of the bubble and its transcription, when it offers Transcribe (RM-088).
    private var transcribableNote: StoredAttachment? {
        guard let model, let note = previewVoiceNote, model.voiceTranscription.canTranscribe(note, in: message) else { return nil }
        return note
    }

    /// The transcript the bubble shows, if any.
    private var visibleTranscript: VoiceTranscript? {
        guard let model, let note = previewVoiceNote else { return nil }
        return model.voiceTranscription.visibleTranscript(messageID: message.id, attachmentID: note.id)
    }

    /// Copy transcript (all the words, no quotes) and Hide transcript, while one shows.
    private var transcriptMenuItems: [MessageMenuItem] {
        guard let model, let note = previewVoiceNote, let transcript = visibleTranscript else { return [] }
        return [
            MessageMenuItem(title: "Copy transcript", systemImage: "doc.on.doc") {
                if Clipboard.copy(transcript.text) {
                    AccessibilityNotification.Announcement("Copied.").post()
                }
            },
            MessageMenuItem(title: "Hide transcript", systemImage: "eye.slash") {
                model.voiceTranscription.setHidden(true, attachment: note, of: message)
            },
        ]
    }

    /// The VoiceOver actions of the transcript: Transcribe, Expand or Collapse transcript,
    /// Copy transcript and Hide transcript, as they apply.
    @ViewBuilder
    private var transcriptAccessibilityActions: some View {
        if let model, let note = previewVoiceNote {
            let controller = model.voiceTranscription
            if let transcript = visibleTranscript {
                if !dynamicTypeSize.isAccessibilitySize {
                    if controller.expanded.contains(note.id) {
                        Button("Collapse transcript") { controller.setExpanded(false, attachmentID: note.id) }
                    } else {
                        Button("Expand transcript") { controller.setExpanded(true, attachmentID: note.id) }
                    }
                }
                Button("Copy transcript") {
                    if Clipboard.copy(transcript.text) {
                        AccessibilityNotification.Announcement("Copied.").post()
                    }
                }
                Button("Hide transcript") { controller.setHidden(true, attachment: note, of: message) }
            } else if transcribableNote != nil, controller.activities[note.id] == nil {
                Button(VoiceTranscriptText.transcribe) { controller.transcribe(note, of: message) }
            }
        }
    }

    /// The reactions for VoiceOver, read after the time.
    private var spokenReactions: String? {
        ReactionSpeech.summary(reactions, peerName: senderName)
    }

    /// The chip, when the message has reactions.
    @ViewBuilder
    private var chip: some View {
        if !reactions.entries.isEmpty {
            ReactionChipView(reactions: reactions, open: viewReactions)
        }
    }

    /// Couldn’t send 👍 and Try again, beside the message.
    @ViewBuilder
    private var reactionFailureLine: some View {
        if let failure = reactions.failure {
            ReactionFailureLine(failure: failure, retry: retryReaction) {
                dismissReactionFailure?()
            }
            .padding(.top, 2)
        }
    }

    /// The quote for VoiceOver, read after the sender and before the answer.
    private var spokenQuote: String? {
        isWithheldCard ? nil : replyQuote.map { ReplyQuoteView.spokenText($0, authorName: quoteAuthorName) }
    }

    /// The outline of the original after a jump from its reply; Reduce Motion keeps it fixed.
    @ViewBuilder
    private func highlight(outgoing: Bool) -> some View {
        if isHighlighted {
            BubbleShape(outgoing: outgoing, isPop: colors.isPop, picture: framesPhoto)
                .stroke(colors.accent, lineWidth: 2)
                .padding(-4)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }

    /// The actions of the message, in menu order, without those the screen cannot perform.
    private var actions: [MessageAction] {
        MessageAction.actions(for: message, isRevealed: isRevealed).filter { action in
            switch action {
            case .tryAgain: return retry != nil && canTryAgain
            case .stopSending: return stopSending != nil
            case .info: return showInfo != nil
            case .deleteMessage: return delete != nil
            // Copy copies the caption; a voice-only message has no Copy row (RM-085).
            case .copy: return !message.visibleText.isEmpty || !message.hasAttachments
            case .showMessage, .hideMessage: return true
            }
        }
    }

    /// The lifted bubble of the menu: the text limited to four lines (two at accessibility
    /// sizes) with its receipt; a hidden invalid message shows only its warning.
    private var menuPreview: some View {
        let lines = dynamicTypeSize.isAccessibilitySize ? 2 : 4
        let hidden = SignatureNotice(message) == .invalid && !isRevealed
        let outgoing = message.direction == .outbound
        let files = hidden ? [] : LiftedFilesPreview.files(of: message.attachments ?? [])
        let width = dynamicTypeSize.isAccessibilitySize ? 420 : ConversationLayout.bubbleWidth(for: windowLayout)
        return BubbleColumn(maximumWidth: files.isEmpty ? nil : width, fillsWidth: !files.isEmpty) {
            VStack(alignment: .leading, spacing: 4) {
                if hidden {
                    Label(SignatureNotice.invalid.title ?? "", systemImage: "exclamationmark.triangle")
                        .font(.body.weight(.bold))
                        .foregroundStyle(MagHopTone.badText)
                    Text(SignatureNotice.invalidPreview)
                } else {
                    if SignatureNotice(message) == .invalid {
                        Label(SignatureNotice.invalid.title ?? "", systemImage: "exclamationmark.triangle")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(MagHopTone.badText)
                    }
                    if let note = previewVoiceNote, let model, let player = VoiceNoteSlots.player {
                        // The lifted player is a static, paused preview (RM-085), with the
                        // start of a visible transcript (RM-088).
                        player(note, outgoing, { model.attachmentData(note, of: message) }) {}
                            .environment(\.voiceNoteStaticPreview, true)
                            .environment(\.voiceTranscriptContext, VoiceTranscriptContext(controller: model.voiceTranscription, message: message))
                            .padding(.horizontal, -14)
                            .padding(.top, -10)
                    } else if let file = audioFiles.first, let model {
                        // The lifted audio file is a static preview (`mvp-audio-files-*`).
                        AudioFileBubbleContent(
                            attachment: file, isOutgoing: outgoing, url: model.attachmentURL(file, of: message),
                            data: { model.attachmentData(file, of: message) }, saveToFiles: {}, openFile: {}
                        )
                        .environment(\.voiceNoteStaticPreview, true)
                        .allowsHitTesting(false)
                        .padding(.horizontal, -14)
                        .padding(.top, -10)
                    }
                    if !files.isEmpty {
                        LiftedFilesPreview(files: files, isOutgoing: outgoing, lines: lines)
                    }
                    if let withheld = message.withheldContactReason {
                        SharedContactPlaceholder(reason: withheld)
                            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
                    } else if let card = message.sharedContact {
                        SharedContactIdentity(card: card, isOutgoing: outgoing, isOwn: sharedContactState == .ownAddress)
                            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
                    } else if !message.visibleText.isEmpty {
                        // At accessibility sizes the files leave no room for their caption.
                        if files.isEmpty || !dynamicTypeSize.isAccessibilitySize {
                            ProseWithAddresses(message.visibleText)
                                .lineLimit(lines)
                                .truncationMode(.tail)
                        }
                    } else if previewVoiceNote == nil, audioFiles.isEmpty, files.isEmpty {
                        // No caption: a short label ("Photo") instead of an empty row.
                        Text(message.hasAttachments ? PhotoCaption.summary(of: message) : "")
                            .lineLimit(lines)
                            .truncationMode(.tail)
                    }
                }
                Group {
                    if outgoing {
                        // The size only when it is known.
                        (files.isEmpty || files.contains { $0.size == 0 }
                            ? receiptText(receipt) : Text("\(LiftedFilesPreview.size(of: files)) · \(receiptText(receipt))"))
                            .foregroundStyle(colors.outgoingSecondary)
                    } else {
                        let arrival = MessageInfo.timeLabel(for: message, time: time)
                        Text(files.isEmpty ? arrival : "\(LiftedFilesPreview.size(of: files)) · \(arrival)")
                            .magHopSupportingText()
                    }
                }
                .font(ConversationType.secondary)
                .frame(maxWidth: files.isEmpty ? nil : .infinity, alignment: .trailing)
            }
            .foregroundStyle(outgoing ? colors.outgoingText : colors.incomingText)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        // The largest text gives way to the actions of the menu first.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .fixedSize(horizontal: false, vertical: true)
        .background(outgoing ? colors.outgoingFill : colors.incomingFill, in: BubbleShape(outgoing: outgoing, isPop: colors.isPop))
        .overlay {
            if !outgoing {
                BubbleShape(outgoing: false, isPop: colors.isPop)
                    .strokeBorder(colors.incomingEdge, lineWidth: colors.incomingEdgeWidth)
            }
        }
        .frame(maxWidth: width, alignment: outgoing ? .trailing : .leading)
        .environment(\.magHopTheme, theme)
        .environment(\.colorScheme, colorScheme)
    }

    /// The voice note drawn in the menu's preview, while its local copy is there.
    private var previewVoiceNote: StoredAttachment? {
        guard SignatureNotice(message) == .none else { return nil }
        return message.attachments?.first { $0.kind == .audio && !$0.isRemoved }
    }

    /// Runs an action from the menu or from VoiceOver.
    private func perform(_ action: MessageAction) {
        switch action {
        case .copy:
            if Clipboard.copy(message.visibleText) {
                AccessibilityNotification.Announcement("Copied.").post()
            }
        case .stopSending:
            stopSending?()
        case .tryAgain:
            retry?()
        case .showMessage, .hideMessage:
            toggleReveal()
        case .info:
            showInfo?()
        case .deleteMessage:
            delete?(.message)
        }
    }

    /// The receipt of our message at `now`.
    private var receipt: DeliveryReceipt? {
        guard message.direction == .outbound else { return nil }
        return DeliveryReceipt(
            message: message, recipientName: recipientName, now: now, chosenRelayName: model?.chosenRelayName, transfer: transfer,
            attempt: attempt, radioDecision: radioDecision, needsNewServer: model?.needsNewServer(message) ?? false,
            radioWait: radioWait
        )
    }

    /// The time of the message.
    private var time: String {
        Formatting.messageTime(message.date, now: now)
    }

    /// The time under a received message: "Received 09:41" when the sender's time was
    /// unusable, with an info symbol when the message opens Message info.
    private var incomingTimeText: Text {
        // Caption and secondary colour, as the rest of the time line.
        let label = lateTimeLabel ?? MessageInfo.timeLabel(for: message, time: time)
        let base = opensInfo ? Text("\(label) \(Image(systemName: "info.circle"))") : Text(label)
        guard unreadAtOpen else { return base }
        let marker = Text(ConversationUnread.unreadAtOpen).foregroundStyle(colors.accent).fontWeight(.semibold)
        return Text("\(base) · \(marker)")
    }

    /// The time for VoiceOver: "Sent at 08:46", "Received at 09:41", or for a message that
    /// arrived late "Sent at 08:46, arrived at 09:41".
    private var spokenTime: String {
        if deliveredLater, let spoken = ConversationLateness.spokenLabel(for: message, now: now) {
            return spoken
        }
        return message.usesReceiveTime == true ? "Received at \(time)" : "Sent at \(time)"
    }

    /// The time line of a message that arrived late: "Sent 08:46 · Arrived 09:41".
    private var lateTimeLabel: String? {
        guard deliveredLater else { return nil }
        // At accessibility sizes the two phrases stack, without the dot.
        return ConversationLateness.timeLabel(for: message, now: now, stacked: dynamicTypeSize.isAccessibilitySize)
    }

    /// Whether only the timing line of a late message opens Message info (the Mac), rather
    /// than the whole bubble (touch).
    static var lateTimeOpensInfo: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether this message opens Message info: a received message that arrived late, also one
    /// that took only 2 to 5 minutes and shows the timing line.
    private var opensInfo: Bool {
        (message.isLate || deliveredLater) && showInfo != nil
    }

    /// Our message: the blue bubble, its receipt, the note, "Trying until …" after an hour, and
    /// the recovery actions, all in one trailing-aligned group.
    private var outgoing: some View {
        let receipt = receipt
        return VStack(alignment: .trailing, spacing: 2) {
            VStack(alignment: .trailing, spacing: 4) {
                ReactionFooterLayout(outgoing: true, overlap: message.hasAttachments ? 0 : 6) {
                    bubbleBody(outgoing: true)
                        .foregroundStyle(colors.outgoingText)
                        .background(colors.outgoingFill, in: BubbleShape(outgoing: true, isPop: colors.isPop, picture: framesPhoto))
                        .overlay { highlight(outgoing: true) }
                        .reportsFrame(to: frameBox)
                    if voiceFooter || reviewsRadio {
                        // The receipt sits in the voice note's footer, or beside Review; no duplicate here.
                        Color.clear.frame(width: 0, height: 0)
                    } else {
                        // Stored for delivery → Delivered crossfades the icon and label for
                        // 160 ms; with Reduce Motion the label changes at once. Each label keeps its
                        // own place at the trailing edge: a content transition would draw the old one
                        // from the leading edge of the new one, past the bubble or jumping away.
                        ZStack(alignment: .topTrailing) {
                            receiptLabel(receipt)
                                .font(ConversationType.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .magHopSupportingText(otherwise: Color.secondary)
                                .multilineTextAlignment(.trailing)
                                .id(receipt?.kind)
                                .transition(.opacity)
                        }
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: receipt?.kind)
                    }
                    chip
                }
                reactionFailureLine
                if let note = receipt?.note, !showsDirectCard {
                    RetryNoteText(text: note, nextStep: receipt?.nextStep)
                        .font(.footnote)
                        .magHopSupportingText()
                        .padding(.top, 2)
                }
                if let transfer, receipt?.kind != .failed {
                    OutgoingTransferLine(state: transfer, interruptionText: receipt?.interruptionText, nextStep: receipt?.nextStep)
                }
                if isTooLarge {
                    Text("Lower the quality or send fewer files.")
                        .font(.footnote)
                        .magHopSupportingText()
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                if let deadline = receipt?.deadlineText, !reviewsRadio {
                    Text(deadline)
                        .font(ConversationType.secondary)
                        .magHopSupportingText()
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(["You", spokenQuote, attachmentSummary, spokenBody, time, receipt?.spokenText,
                                 spokenReactions]
                .compactMap { $0 }.joined(separator: ". "))
            .modifier(SharedContactButtonRole(open: sharedContactAction == nil ? nil : openSharedContact))
            .accessibilityActions { accessibilityActionButtons }
            .chatAccessibilityFocus(accessibilityFocus, .message(message.id))
            if receipt?.kind == .directChoice {
                directChoice
            } else if reviewsRadio {
                radioReview(receipt)
            } else if receipt?.canRetry == true || offersEditDraft, retry != nil || delete != nil {
                recoveryActions
            } else {
                stopSendingButton
            }
            unsupportedVideoActions
        }
    }

    /// Try again and the trash button, on the line below the receipt: the labels sit at the
    /// top of their own 44 × 44 pt targets, which grow downwards, 2 pt below the receipt.
    private var recoveryActions: some View {
        HStack(alignment: .top, spacing: 4) {
            if offersEditDraft, let editDraft {
                recoveryButton(Self.editDraftTitle, action: editDraft)
                    .accessibilityHint("Returns the text and attachments to the composer")
            } else if isTooLarge, let editMessage {
                recoveryButton("Edit message", action: editMessage)
                    .accessibilityHint("Returns the text and attachments to the composer")
            } else if let retry, canTryAgain {
                recoveryButton("Try again", action: retry)
                    .accessibilityLabel("Try sending this message again")
            }
            if let delete {
                Button {
                    delete(.control)
                } label: {
                    Image(systemName: "trash")
                        .font(.subheadline)
                        .magHopSupportingText()
                        .padding(.top, 1)
                        .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(MessageAction.deleteMessage.title)
                .chatAccessibilityFocus(accessibilityFocus, .trash(message.id))
            }
        }
    }

    /// Whether the message waits for the decision about our radio, with Review beside its receipt.
    private var reviewsRadio: Bool { radioDecision != nil && reviewRadio != nil }

    /// The receipt of a message that waits for the decision about our radio, with Review on the same line,
    /// or below it where the room is short, and "Trying until …" after an hour.
    @ViewBuilder
    private func radioReview(_ receipt: DeliveryReceipt?) -> some View {
        let label = receiptText(receipt)
            .font(ConversationType.secondary)
            .magHopSupportingText(otherwise: Color.secondary)
            .multilineTextAlignment(.trailing)
            // The message says it.
            .accessibilityHidden(true)
        let review = recoveryButton("Review", alignment: .center) { reviewRadio?() }
            .accessibilityLabel(radioDecision?.reviewLabel ?? "")
            .chatAccessibilityFocus(accessibilityFocus, .review(message.id))
            // Its words end where the bubble does.
            .padding(.trailing, -4)
        VStack(alignment: .trailing, spacing: 0) {
            if voiceFooter {
                review
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        label
                        review
                    }
                    // The place to touch is higher than the line, which stays where every receipt is.
                    .padding(.vertical, -11)
                    VStack(alignment: .trailing, spacing: 0) {
                        label
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                        review
                    }
                }
            }
            if let deadline = receipt?.deadlineText {
                Text(deadline)
                    .font(ConversationType.secondary)
                    .magHopSupportingText()
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
    }

    /// "Edit draft", below the bubble, in the menu and for VoiceOver.
    private static let editDraftTitle = "Edit draft"

    /// One action of the line below our message, in words, at the top of its place to touch or, in
    /// the card, in the middle beside Send directly.
    private func recoveryButton(_ title: String, alignment: Alignment = .top, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(colors.accent)
                .padding(.horizontal, 4)
                .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Whether Edit draft takes the place of Try again: the same photo or video would fail again.
    private var offersEditDraft: Bool {
        editDraft != nil && message.preparation?.canRetry == false && message.delivery?.isInProgress != true
    }

    /// Whether "Send directly?" is a card below the receipt, as on iPad and Mac.
    private var showsDirectCard: Bool {
        receipt?.kind == .directChoice && VideoNoticeRow.isWide(windowLayout) && !dynamicTypeSize.isAccessibilitySize
    }

    /// The answers to "Send directly?" below our message: two words on iPhone, a card with the
    /// question's text on iPad and Mac.
    @ViewBuilder
    private var directChoice: some View {
        if showsDirectCard, let editDraft, let sendDirectly {
            VStack(alignment: .leading, spacing: 10) {
                Text(receipt?.note ?? "")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    // The message says it.
                    .accessibilityHidden(true)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    recoveryButton(Self.editDraftTitle, alignment: .center, action: editDraft)
                    Button(action: sendDirectly) {
                        Text("Send directly")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(colors.actionText)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 34)
                            .background(colors.action, in: Capsule())
                            .frame(minHeight: MagHopStyle.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 6, trailing: 10))
            .frame(maxWidth: 340, alignment: .leading)
            .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                    .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
            }
            .padding(.top, 4)
        } else {
            // One above the other where large text leaves no room side by side.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { directButtons }
                VStack(alignment: .trailing, spacing: 0) { directButtons }
            }
        }
    }

    /// Edit draft and Send directly, in words.
    @ViewBuilder
    private var directButtons: some View {
        if let editDraft { recoveryButton(Self.editDraftTitle, action: editDraft) }
        if let sendDirectly { recoveryButton("Send directly", action: sendDirectly) }
    }

    /// Whether Try again can work: on the Mac not for a message refused for its size (Edit
    /// message instead), whose attachments are gone, or to a blocked contact (audit 11).
    private var canTryAgain: Bool {
        #if os(macOS)
        // Without reading the stored files on every render: a removed attachment is recorded.
        if isTooLarge || message.attachments?.contains(where: \.isRemoved) == true { return false }
        return model?.isBlocked(message.peer) != true
        #else
        return true
        #endif
    }

    /// Edit message in the menu and for VoiceOver, where Try again would be: on the Mac for a
    /// message refused for its size, whose attachments are still stored.
    private var offersEditInMenu: Bool {
        #if os(macOS)
        return isTooLarge && editMessage != nil
        #else
        return false
        #endif
    }

    /// Whether our message was refused for its size: Edit message replaces Try again.
    private var isTooLarge: Bool {
        // One that was still being prepared says it itself, with Edit draft.
        guard !message.isAwaitingPreparation else { return false }
        if case .failed(let reason)? = message.delivery, reason == OutboundStatus.tooLargeReason { return true }
        return false
    }

    /// "Photo, 92 KB. File Trail notes.txt, 2.4 KB", for VoiceOver.
    private var attachmentSummary: String? {
        guard let attachments = message.attachments, !attachments.isEmpty else { return nil }
        if message.video == nil, attachments.allSatisfy(\.isRemoved) { return "Attachments removed" }
        return attachments.map { attachment in
            // One that is still being prepared has no size yet.
            guard attachment.size > 0 || !message.isAwaitingPreparation else {
                switch attachment.kind {
                case .image: return "Photo"
                case .file where attachment.isVideo: return VideoText.spokenSummary(duration: attachment.duration)
                default: return "File \(attachment.name)"
                }
            }
            let size = AttachmentSizeText.item(attachment.size)
            switch attachment.kind {
            case .image: return "Photo, \(size)"
            case .file where attachment.isUncheckedVideo: return "Checking attachment, \(size)"
            case .file where attachment.isVideo: return videoSummary(attachment, size: size)
            case .file: return "File \(attachment.name), \(size)"
            case .audio:
                // "Voice note, 23 seconds. Transcript: …" with the visible transcript (RM-088).
                if let transcript = visibleTranscript, !attachment.isRemoved {
                    return VoiceTranscriptText.spokenLabel(duration: attachment.duration, transcript: transcript.text)
                }
                let length = attachment.duration.map { "\(Int($0.rounded())) seconds, " } ?? ""
                return "Voice note, \(length)\(size)"
            }
        }.joined(separator: ". ")
    }

    /// "Video, 18 seconds, 3.8 MB", or why the video cannot be watched, for VoiceOver.
    private func videoSummary(_ attachment: StoredAttachment, size: String) -> String {
        guard let model else { return "" }
        switch VideoBubble.content(attachment, of: message, model: model) {
        case .playable, .pending: return VideoText.spokenSummary(duration: attachment.duration) + ", " + size
        case .unsupported: return "\(attachment.name), \(size). \(VideoText.unsupported)"
        case .gone(let reason): return reason
        }
    }

    /// The video of the message with what shows of it.
    private var video: (attachment: StoredAttachment, content: VideoBubble.Content)? {
        guard let model, let video = message.video, SignatureNotice(message) == .none else { return nil }
        return (video, VideoBubble.content(video, of: message, model: model))
    }

    /// Save to Files and Share… below the bubble of a video this device cannot play, on iPhone.
    @ViewBuilder
    private var unsupportedVideoActions: some View {
        if let openAttachment, let video, case .unsupported = video.content, !VideoNoticeRow.isWide(windowLayout) {
            VideoExportActions(attachment: video.attachment, tint: colors.accent, request: openAttachment)
                .padding(.leading, message.direction == .outbound ? 0 : 4)
        }
    }

    /// Play or Pause, the player, and Save and Share… of a video, for VoiceOver.
    @ViewBuilder
    private var videoAccessibilityActions: some View {
        if let openAttachment, let video {
            switch video.content {
            case .playable(let playback, _):
                let controller = VideoPlaybackController.shared
                let isPlaying = controller.isPlaying && controller.shows(playback.id, on: .inline)
                Button(isPlaying ? "Pause" : VideoText.play(duration: playback.duration, muted: controller.isMuted)) {
                    controller.load(playback, on: .inline)
                    controller.toggle()
                }
                Button(VideoTransportBar.expandLabel) { openAttachment(.viewVideo(video.attachment)) }
            case .unsupported:
                Button(AttachmentSaveText.save) { openAttachment(.saveVideo(video.attachment)) }
                Button(FileDetailsText.share) { openAttachment(.shareVideo(video.attachment)) }
            case .gone, .pending:
                EmptyView()
            }
        }
    }

    /// Stop sending, in sight below our video while it is on its way.
    @ViewBuilder
    private var stopSendingButton: some View {
        // While it is prepared, Stop sending is in the menu only.
        if message.video != nil, !message.isAwaitingPreparation, let stopSending, actions.contains(.stopSending) {
            Button(action: stopSending) {
                Text(MessageAction.stopSending.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.accent)
                    .padding(.horizontal, 4)
                    .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget, alignment: .top)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// The attachments, then the title and text when there are any.
    private func bubbleBody(outgoing: Bool, selectable: Bool = true) -> some View {
        let kind = bubbleKind
        let card = message.sharedContact
        // With the largest text a contact card takes the width of a long message.
        let cardWidth = card == nil || dynamicTypeSize.isAccessibilitySize ? nil : SharedContactBubble.width(for: windowLayout)
        // As wide as its widest part, with a photo centered (RM-084); files and players take
        // their designed width on the Mac.
        return BubbleColumn(maximumWidth: cardWidth ?? kind?.maximumWidth, fillsWidth: card != nil || kind?.fillsWidth ?? false) {
            if let replyQuote, !isWithheldCard {
                ReplyQuoteView(quote: replyQuote, authorName: quoteAuthorName, outgoing: outgoing, showOriginal: showOriginal, thumbnail: quoteThumbnail)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                    .padding(.bottom, message.hasAttachments && kind == nil ? 6 : 0)
                    .stretchesInBubble()
            }
            if showsPhotoBesideCaption, let model {
                HStack(spacing: DuoCaptionedPhoto.spacing) {
                    AttachmentBubbleContent(model: model, message: message, outgoing: outgoing) { request in
                        openAttachment?(request)
                    }
                    .fixedSize()
                    .environment(\.isPhotoBesideCaption, true)
                    BubbleText(message: message, selectable: selectable)
                }
                .padding(DuoCaptionedPhoto.insets)
            } else if message.hasAttachments, let model {
                AttachmentBubbleContent(model: model, message: message, outgoing: outgoing) { request in
                    openAttachment?(request)
                }
                .environment(\.voiceBubbleAccessories, voiceFooter ? voiceAccessories(outgoing: outgoing, selectable: selectable) : nil)
                .environment(\.attachmentBubbleKind, kind)
            }
            if let card {
                SharedContactBubble(
                    card: card, isOutgoing: outgoing, state: sharedContactState, withheld: message.withheldContactReason,
                    note: message.sharedContactNote, open: openSharedContact
                )
            } else if voiceFooter || showsPhotoBesideCaption {
                // The caption and the timing live inside the player (`mvp-maVCompact`), or the
                // caption beside the photo.
                EmptyView()
            } else if hasCaption {
                BubbleText(message: message, selectable: selectable)
                    .padding(kind?.captionInsets ?? EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 14))
            } else if !showsVoicePlayer, !isPictureOnly {
                Color.clear.frame(width: 0, height: kind?.bottomInset ?? 10)
            }
        }
    }

    /// The designed bubble of the attachments on the Mac; nil elsewhere, for a photo of its own
    /// and for a message without attachments.
    private var bubbleKind: AttachmentBubbleKind? {
        guard model != nil else { return nil }
        return AttachmentBubbleKind.of(
            message, showsPhoto: { showsPicture($0) },
            verdict: { AudioFileVerdicts.shared.verdicts[$0] }
        )
    }

    /// Whether the bubble takes the corners of a photo frame: it shows a photo, with or without a
    /// caption or a quote, and the layout frames photos. With files too, a Mac bubble keeps the
    /// corners of a text message (`.bundle`).
    private var framesPhoto: Bool {
        ConversationLayout.framesPhotos(in: windowLayout) && bubbleKind != .bundle
            && message.attachments?.contains { ($0.kind == .image || ($0.isVideo && showsPicture($0))) && !$0.isRemoved } == true
    }

    /// Whether the bubble draws an attachment as a picture: a photo that can be shown or a video
    /// that can be played.
    private func showsPicture(_ attachment: StoredAttachment) -> Bool {
        guard let model else { return false }
        if attachment.isVideo {
            switch VideoBubble.content(attachment, of: message, model: model) {
            case .playable, .pending: return true
            case .unsupported, .gone: return false
            }
        }
        return attachment.kind == .image && AttachmentBubbleContent.photoGeometry(attachment, of: message, model: model) != nil
    }

    /// A photo without a caption or files, also under a quote: its 4 pt inset runs all round, with
    /// no strip below (RM-084). A photo that cannot be shown is a file row, which keeps the strip.
    private var isPictureOnly: Bool {
        guard let attachments = message.attachments, !attachments.isEmpty, !hasCaption else { return false }
        return attachments.allSatisfy(showsPicture)
    }

    /// Whether the caption stands beside a small photo: the conversation asks for it, and the
    /// message has one photo that can be shown, with a caption and nothing else.
    private var showsPhotoBesideCaption: Bool {
        guard showsPhotosBesideCaptions, hasCaption, bubbleKind == nil, let model, let attachments = message.attachments,
              attachments.count == 1, let photo = attachments.first, photo.kind == .image else { return false }
        return AttachmentBubbleContent.photoGeometry(photo, of: message, model: model) != nil
    }

    /// Whether the bubble shows text: always without attachments, else when a caption remains
    /// after the automatic labels (`PhotoCaption`).
    private var hasCaption: Bool {
        !message.hasAttachments || !PhotoCaption.visibleBody(of: message).isEmpty
            || !PhotoCaption.visibleTitle(of: message).isEmpty
    }

    /// Whether the attachments are a single kind of content: voice notes only, the first one
    /// drawn as a playable player, which keeps its own bottom padding.
    private var showsVoicePlayer: Bool {
        guard let attachments = message.attachments, let first = attachments.first,
              attachments.allSatisfy({ $0.kind == .audio }) else { return false }
        return !first.isRemoved && first.usability == .ready && first.audioMode == LXMFAudioMode.opusOgg
            && VoiceNoteSlots.player != nil && model != nil
    }

    /// Whether the time moves into the voice note's footer (`mvp-maVCompact`): a
    /// playable voice note with a valid signature, or ours once it is no longer transferring
    /// and needs no recovery. Drafts, unsupported, removed and incomplete audio keep the
    /// time outside.
    private var voiceFooter: Bool {
        guard showsVoicePlayer, SignatureNotice(message) == .none else { return false }
        guard message.direction == .outbound else { return true }
        guard let receipt, transfer == nil, !isTooLarge else { return false }
        return receipt.kind != .failed && !receipt.canRetry
    }

    /// The caption and the timing button the bubble lends its voice note.
    private func voiceAccessories(outgoing: Bool, selectable: Bool) -> VoiceBubbleAccessories {
        VoiceBubbleAccessories(
            caption: hasCaption ? AnyView(BubbleText(message: message, selectable: selectable)) : nil,
            timing: AnyView(voiceTimingButton(stacked: false, outgoing: outgoing)),
            stackedTiming: AnyView(voiceTimingButton(stacked: true, outgoing: outgoing))
        )
    }

    /// The timing at the trailing edge of a voice note's footer: the time and receipt of ours,
    /// the time of a received note, or "Sent 12:53 · Arrived 12:55" with the info symbol kept
    /// beside the arrival. `stacked` puts the two phrases on their own lines. Tapping it
    /// opens Message info.
    @ViewBuilder
    private func voiceTimingButton(stacked: Bool, outgoing: Bool) -> some View {
        let label = voiceTimingText(stacked: stacked, outgoing: outgoing)
            .font(.footnote)
            .magHopSupportingText(otherwise: outgoing ? colors.outgoingSecondary : Color.secondary, isTinted: outgoing)
            .multilineTextAlignment(.trailing)
            .frame(minHeight: VoiceNoteFooter.minimumHeight, alignment: .trailing)
            .contentShape(Rectangle())
        if let showInfo {
            Button(action: showInfo) { label }
                .buttonStyle(.plain)
                .accessibilityLabel(outgoing ? spokenTiming : "Message info, \(spokenTime)")
        } else {
            label
        }
    }

    /// The timing button of ours for VoiceOver: "09:42, Trying to reach Maya, Message info".
    private var spokenTiming: String {
        [time, receipt?.spokenText, "Message info"].compactMap { $0 }.joined(separator: ", ")
    }

    /// The text of `voiceTimingButton(stacked:outgoing:)`.
    private func voiceTimingText(stacked: Bool, outgoing: Bool) -> Text {
        if outgoing {
            guard let receipt else { return Text(time) }
            let state = Text("\(Image(systemName: Self.symbol(for: receipt.kind))) \(receipt.text)")
            return stacked ? Text("\(time)\n\(state)") : Text("\(time) · \(state)")
        }
        let late = deliveredLater
            ? ConversationLateness.timeLabel(for: message, now: now, stacked: stacked) : nil
        let label = late ?? MessageInfo.timeLabel(for: message, time: time)
        let base = opensInfo ? Text("\(label)\u{00A0}\(Image(systemName: "info.circle"))") : Text(label)
        guard unreadAtOpen else { return base }
        let marker = Text(ConversationUnread.unreadAtOpen).foregroundStyle(colors.accent).fontWeight(.semibold)
        return stacked ? Text("\(base)\n\(marker)") : Text("\(base) · \(marker)")
    }

    /// The receipt below our message. The two sentences of a text that waits because of our radio share a
    /// line, or have one each where the room is short.
    @ViewBuilder
    private func receiptLabel(_ receipt: DeliveryReceipt?) -> some View {
        if radioWait != nil, receipt?.text.contains(". ") == true {
            ViewThatFits(in: .horizontal) {
                receiptText(receipt)
                receiptText(receipt, splitsSentences: true)
            }
        } else {
            receiptText(receipt)
        }
    }

    /// The time, the receipt symbol, and the receipt text as one paragraph, so a long reason
    /// wraps under the time at large text sizes. The state is blue when stored on a relay and
    /// red when it failed; the time stays secondary.
    private func receiptText(_ receipt: DeliveryReceipt?, splitsSentences: Bool = false) -> Text {
        guard let receipt else { return Text(time) }
        let words = splitsSentences ? receipt.text.replacingOccurrences(of: ". ", with: ".\n") : receipt.text
        let state = Text("\(Image(systemName: Self.symbol(for: receipt.kind))) \(words)")
        let styled: Text
        switch receipt.kind {
        case .stored:
            styled = state.foregroundStyle(colors.accent).fontWeight(.semibold)
        case .failed:
            styled = state.foregroundStyle(MagHopTone.badText)
        default:
            // Waiting, retrying, unconfirmed storage and a stop by the sender stay neutral.
            styled = state
        }
        return Text("\(time) · \(styled)")
    }

    /// A received message with a valid signature; a late one is a button that opens Message
    /// info.
    @ViewBuilder
    private var incoming: some View {
        let card = VStack(alignment: .leading, spacing: 4) {
            ReactionFooterLayout(outgoing: false, overlap: message.hasAttachments ? 0 : 6) {
                bubbleBody(outgoing: false, selectable: !opensInfo || Self.lateTimeOpensInfo)
                    .foregroundStyle(colors.incomingText)
                    .background(colors.incomingFill, in: BubbleShape(outgoing: false, isPop: colors.isPop, picture: framesPhoto))
                    .overlay {
                        BubbleShape(outgoing: false, isPop: colors.isPop, picture: framesPhoto)
                            .strokeBorder(colors.incomingEdge, lineWidth: colors.incomingEdgeWidth)
                    }
                    .overlay { highlight(outgoing: false) }
                    .reportsFrame(to: frameBox)
                if voiceFooter {
                    // The time sits in the voice note's footer; no duplicate outside.
                    Color.clear.frame(width: 0, height: 0)
                } else if Self.lateTimeOpensInfo || message.sharedContact != nil, opensInfo, let showInfo {
                    // On the Mac only the timing line opens Message info: the text stays
                    // selectable, and links, attachments and playback work (audit 11).
                    Button(action: showInfo) {
                        incomingTimeText
                            .font(ConversationType.secondary)
                            .magHopSupportingText()
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Message info")
                    .padding(.leading, 4)
                } else {
                    incomingTimeText
                        .font(ConversationType.secondary)
                        .magHopSupportingText()
                        .padding(.leading, 4)
                }
                chip
            }
            reactionFailureLine
        }
        // A voice note's own timing button opens Message info, leaving playback independent; so does
        // the time of a contact card, whose bubble has its own action or none.
        if opensInfo, !voiceFooter, !Self.lateTimeOpensInfo, message.sharedContact == nil, let showInfo {
            Button(action: showInfo) {
                card.contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
            }
            .buttonStyle(.plain)
            .accessibilityLabel([senderName, spokenQuote, spokenBody, spokenTime, spokenReactions, "Message info"].compactMap { $0 }.joined(separator: ". "))
            .accessibilityAddTraits(.isButton)
            .accessibilityActions { accessibilityActionButtons }
            .chatAccessibilityFocus(accessibilityFocus, .message(message.id))
        } else {
            card
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(["From \(senderName)", spokenQuote, attachmentSummary, spokenBody,
                                     ConversationLateness.spokenLabel(for: message, now: now) ?? MessageInfo.timeLabel(for: message, time: time),
                                     unreadAtOpen ? ConversationUnread.unreadAtOpen : nil, spokenReactions].compactMap { $0 }.joined(separator: ", "))
                .modifier(SharedContactButtonRole(open: sharedContactAction == nil ? nil : openSharedContact))
                .accessibilityActions { accessibilityActionButtons }
                .chatAccessibilityFocus(accessibilityFocus, .message(message.id))
        }
    }

    /// The received message, with what follows the bubble of a video that does not play.
    private var received: some View {
        VStack(alignment: .leading, spacing: 0) {
            incoming
            unsupportedVideoActions
        }
    }

    /// The time line of a signature card: a button that opens Message info for a late message.
    @ViewBuilder
    private func cardTime(_ text: Text) -> some View {
        if opensInfo, let showInfo {
            Button(action: showInfo) {
                text
                    .frame(minHeight: MagHopStyle.minimumTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Message info, \(spokenTime)")
        } else {
            text
        }
    }

    /// A received message whose sender is not verified yet, or can no longer be verified:
    /// readable, with a neutral label. A pending check carries a clock and "Waiting for sender
    /// identity"; an unavailable one an info symbol and "MagHop lacks the data to check who
    /// sent this.".
    private var pending: some View {
        let notice = SignatureNotice(message)
        let detail = notice.detail
        return VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Label(notice.title ?? "", systemImage: notice == .unavailable ? "info.circle" : "clock")
                    .font(.body.weight(.semibold))
                if let replyQuote {
                    ReplyQuoteView(quote: replyQuote, authorName: quoteAuthorName, outgoing: false, showOriginal: showOriginal, thumbnail: quoteThumbnail)
                }
                cardOrText
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(["From \(senderName)", notice.title, detail, spokenQuote, spokenBody, MessageInfo.timeLabel(for: message, time: time)]
                .compactMap { $0 }.joined(separator: ". "))
            .accessibilityActions { accessibilityActionButtons }
            .chatAccessibilityFocus(accessibilityFocus, .message(message.id))
            cardTime(
                (detail.map { Text("\(incomingTimeText) · \($0)") } ?? incomingTimeText)
                    .font(ConversationType.secondary)
            )
            .magHopSupportingText()
            .padding(.top, 2)
            .accessibilityHidden(!opensInfo)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(colors.isPop ? colors.hairline : Color.secondary.opacity(0.25), lineWidth: 1)
        }
    }

    /// The body behind a signature notice: the text, or a contact card, which offers nothing there.
    @ViewBuilder
    private var cardOrText: some View {
        if let withheld = message.withheldContactReason {
            SharedContactPlaceholder(reason: withheld)
                .padding(.vertical, 6)
        } else if let card = message.sharedContact {
            VStack(alignment: .leading, spacing: 8) {
                SharedContactIdentity(card: card, isOutgoing: false)
                    .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
                if let note = message.sharedContactNote {
                    ProseWithAddresses(note).font(ConversationType.body).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 6)
        } else {
            BubbleText(message: message)
        }
    }

    /// Whether the message is only a contact card that is not verified: it then shows as a card that
    /// says so, and not behind a notice.
    private var isWithheldCard: Bool { message.withheldContactReason != nil && !message.hasAttachments }

    /// The body for VoiceOver: the text, or the name and the address of a contact card with the text
    /// the sender added and what the card offers; nil without any. A card that is not verified says
    /// only that.
    private var spokenBody: String? {
        guard let card = message.sharedContact else { return message.visibleText.isEmpty ? nil : message.visibleText }
        if let withheld = message.withheldContactReason { return "\(SharedContact.withheldTitle). \(withheld)" }
        return [
            ContactShareText.spokenCard(card, isOwn: sharedContactState == .ownAddress), message.sharedContactNote,
            sharedContactAction?.title,
        ].compactMap { $0 }.joined(separator: ". ")
    }

    /// A received message whose signature is invalid: the warning leads, the body stays hidden
    /// until the user shows it.
    private var invalid: some View {
        let notice = SignatureNotice.invalid
        return VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                Label(notice.title ?? "", systemImage: "exclamationmark.triangle")
                    .font(.body.weight(.bold))
                    .foregroundStyle(MagHopTone.badText)
                Text(notice.detail ?? "")
                    .fixedSize(horizontal: false, vertical: true)
                if isRevealed {
                    cardOrText
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Button(isRevealed ? "Hide message" : "Show message", action: toggleReveal)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(colors.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                if !opensInfo {
                    incomingTimeText
                        .font(ConversationType.secondary)
                        .magHopSupportingText()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(invalidAccessibilityLabel(notice))
            .accessibilityAction {
                toggleReveal()
            }
            .accessibilityActions { accessibilityActionButtons }
            .chatAccessibilityFocus(accessibilityFocus, .message(message.id))
            if opensInfo {
                cardTime(incomingTimeText.font(ConversationType.secondary))
                    .magHopSupportingText()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(MagHopTone.badFill, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(MagHopTone.badText.opacity(0.8), lineWidth: 1)
        }
    }

    /// The warning first, then the body only when shown, then the time.
    private func invalidAccessibilityLabel(_ notice: SignatureNotice) -> String {
        var parts = ["From \(senderName). \(notice.title ?? ""). \(notice.detail ?? "")"]
        parts.append(isRevealed ? "Message: \(spokenBody ?? "")." : "Message hidden.")
        parts.append(MessageInfo.timeLabel(for: message, time: time))
        return parts.joined(separator: " ")
    }

    /// The message's actions as VoiceOver custom actions, in menu order: Reply and Show
    /// original message first when available.
    @ViewBuilder
    private var accessibilityActionButtons: some View {
        if let sharedContactAction, let openSharedContact {
            Button(sharedContactAction.title, action: openSharedContact)
        }
        if let reply {
            Button("Reply", action: reply)
        }
        if let showOriginal {
            Button("Show original message", action: showOriginal)
        }
        if canReact, openMenu != nil {
            Button("React") { presentMenu() }
        }
        if !reactions.entries.isEmpty, let viewReactions {
            Button("View reactions", action: viewReactions)
        }
        if let note = previewVoiceNote, note.usability == .ready, note.audioMode == LXMFAudioMode.opusOgg,
           let model, let toggle = VoiceNoteSlots.togglePlayback {
            // Play or pause without the hold or the player's own controls (RM-085).
            Button("Play or pause voice note") { toggle(note, message.direction == .outbound) { model.attachmentData(note, of: message) } }
        }
        if offersEditInMenu, let editMessage {
            Button("Edit message", action: editMessage)
        }
        if offersEditDraft || receipt?.kind == .directChoice, let editDraft {
            Button(Self.editDraftTitle, action: editDraft)
        }
        if receipt?.kind == .directChoice, let sendDirectly {
            Button("Send directly", action: sendDirectly)
        }
        if let radioDecision, let reviewRadio {
            Button(radioDecision.reviewLabel, action: reviewRadio)
        }
        ForEach(actions, id: \.self) { action in
            Button(action.title) { perform(action) }
        }
        videoAccessibilityActions
        transcriptAccessibilityActions
        if let note = exportableVoiceNote, let openAttachment {
            ForEach(VoiceNoteExport.Action.allCases, id: \.self) { action in
                Button(action.accessibilityTitle) { openAttachment(.exportVoiceNote(note, action)) }
            }
        }
        if let openAttachment {
            // The bubble reads as one element, so the details of its file are an action as well.
            if let file = FileExport.files(of: message).first, FileExport.files(of: message).count == 1 {
                Button(FileDetailsText.title) { openAttachment(.preview(file)) }
            }
            ForEach(fileExportItems) { item in
                Button(item.title, action: item.action)
            }
        }
        if let reportMessage {
            Button("Report message", action: reportMessage)
        }
    }

    /// The symbol of a receipt.
    static func symbol(for kind: DeliveryReceipt.Kind) -> String {
        switch kind {
        case .queued, .waitingForAirtime, .waitingForContact: "clock"
        case .reaching: "antenna.radiowaves.left.and.right"
        case .waitingForPath, .waitingForLink: "hourglass"
        case .sending: "arrow.up.circle"
        case .sent: "checkmark"
        case .delivered: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        case .preparing: "clock"
        case .sendingToRelay: "paperplane"
        case .stored: "tray"
        case .unconfirmed: "clock"
        case .retrying: "clock"
        case .stopped: "stop.circle"
        case .preparingMedia, .directChoice: "clock"
        case .radioChoice: "antenna.radiowaves.left.and.right"
        }
    }
}

/// The title (when there is one) and the text of a message, selectable and wrapping.
private struct BubbleText: View {
    let message: StoredMessage
    /// Whether the text can be selected; off inside a button.
    var selectable = true
    /// The message opened from Chats search, whose matching words are highlighted.
    @Environment(\.searchMatchHighlight) private var searchMatch

    /// Whether text selection is offered: not on iOS, where touch and hold opens the message
    /// menu (with Copy) instead of the system's text menu.
    static var selectsText: Bool {
        #if os(iOS)
        false
        #else
        true
        #endif
    }

    /// The title and the text, without the automatic file name label of a received photo
    /// (`PhotoCaption`).
    var body: some View {
        let title = PhotoCaption.visibleTitle(of: message)
        VStack(alignment: .leading, spacing: 3) {
            if !title.isEmpty {
                Text(highlightedTitle(title))
                    .font(ConversationType.title)
            }
            if !message.hasAttachments || !PhotoCaption.visibleBody(of: message).isEmpty {
                if selectable && Self.selectsText {
                    MessageLinkText(message: message)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    MessageLinkText(message: message)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(ConversationType.body)
    }
}

extension BubbleText {
    /// `title` with the words of the search result highlighted when this message is it, in
    /// the same style as the body (`SearchHighlight.marking(_:in:)`).
    fileprivate func highlightedTitle(_ title: String) -> AttributedString {
        let content = AttributedString(title)
        guard let searchMatch, searchMatch.messageID == message.id else { return content }
        return SearchHighlight.marking(searchMatch.query, in: content)
    }
}

/// Rows compare by what they show, not by their actions: the closures are rebuilt on every
/// render of the conversation but act on the same message and the same conversation state.
/// A render caused by something else (the composer, the scroll position, another message)
/// then leaves unchanged rows alone.
extension MessageRow: Equatable {
    /// Whether the two rows show the same thing.
    nonisolated static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        MainActor.assumeIsolated {
            lhs.message == rhs.message
                && lhs.senderName == rhs.senderName
                && lhs.recipientName == rhs.recipientName
                && lhs.now == rhs.now
                && lhs.isRevealed == rhs.isRevealed
                && lhs.model === rhs.model
                && lhs.transfer == rhs.transfer
                && lhs.attempt == rhs.attempt
                && lhs.radioDecision == rhs.radioDecision
                && lhs.radioWait == rhs.radioWait
                && lhs.unreadAtOpen == rhs.unreadAtOpen
                && (lhs.reportMessage == nil) == (rhs.reportMessage == nil)
                && lhs.deliveredLater == rhs.deliveredLater
                && lhs.replyQuote == rhs.replyQuote
                && lhs.quoteAuthorName == rhs.quoteAuthorName
                && lhs.quoteThumbnail == rhs.quoteThumbnail
                && (lhs.reply == nil) == (rhs.reply == nil)
                && (lhs.showOriginal == nil) == (rhs.showOriginal == nil)
                && lhs.isHighlighted == rhs.isHighlighted
                && lhs.reactions == rhs.reactions
                && lhs.canReact == rhs.canReact
                && (lhs.openMenu == nil) == (rhs.openMenu == nil)
                && (lhs.retryReaction == nil) == (rhs.retryReaction == nil)
                && lhs.requestsMenu == rhs.requestsMenu
                && (lhs.retry == nil) == (rhs.retry == nil)
                && (lhs.stopSending == nil) == (rhs.stopSending == nil)
                && (lhs.showInfo == nil) == (rhs.showInfo == nil)
                && (lhs.delete == nil) == (rhs.delete == nil)
                && (lhs.editMessage == nil) == (rhs.editMessage == nil)
                && (lhs.openAttachment == nil) == (rhs.openAttachment == nil)
                && lhs.sharedContactState == rhs.sharedContactState
                && (lhs.openSharedContact == nil) == (rhs.openSharedContact == nil)
        }
    }
}

/// The conversation header (`mvp-contact-links-*`): the avatar with the open-link badge, the
/// name, and the status, Connected while a direct link is open, else the last-heard tier. Opens
/// the contact details, where the full address is. Name and status wrap at accessibility sizes.
/// Its own view, so the link state and last-heard tier it reads re-render only the header.
private struct ChatHeader: View {
    let model: MessengerModel
    let destination: Data
    let peer: StoredPeer
    let title: String
    let openContact: (() -> Void)?
    var accessibilityFocus: AccessibilityFocusState<ChatFocus?>.Binding
    /// The scheme of the app for the avatar, which has the tone of its Chats row: Pop's bar is
    /// dark in both schemes. Nil on the Mac, where the header has the scheme of the window.
    var avatarScheme: ColorScheme? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.conversationColors) private var colors
    /// The iPad window layout, for the 44 pt avatar; nil on iPhone.
    @Environment(\.windowLayout) private var windowLayout
    /// Whether the app runs on iPhone Duo, with a larger name.
    @Environment(\.isDuo) private var isDuo

    /// The header button.
    var body: some View {
        let isLinkOpen = model.isDirectLinkOpen(destination)
        let lines = dynamicTypeSize.isAccessibilitySize ? 2 : 1
        Button {
            openContact?()
        } label: {
            HStack(spacing: 10) {
                LinkedPeerAvatar(
                    peer: peer,
                    size: windowLayout == nil ? 38 : 44,
                    isLinkOpen: isLinkOpen,
                    hasHeavyInitials: true,
                    toneScheme: avatarScheme
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(nameFont)
                        .foregroundStyle(colors.headerText)
                        .lineLimit(lines)
                    if model.isBlocked(destination) {
                        Text("Blocked")
                            .font(ConversationType.headerStatus)
                            .foregroundStyle(colors.headerText.opacity(0.85))
                    } else {
                        ContactStatusText(model: model, destination: destination, font: ConversationType.headerStatus, lineLimit: lines)
                            // Light text on Pop's header in both schemes.
                            .environment(\.colorScheme, colors.hasDarkHeader ? .dark : colorScheme)
                    }
                }
                .duoTextColors()
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .disabled(openContact == nil)
        .padKeyboardShortcut("i")
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Opens contact details")
        .accessibilityAddTraits(.isButton)
        .accessibilityFocused(accessibilityFocus, equals: .header)
    }

    /// The font of the name.
    private var nameFont: Font {
        #if os(iOS)
        if isDuo { return ConversationType.duoHeaderName(pop: colors.isPop) }
        #endif
        return ConversationType.headerName(pop: colors.isPop)
    }

    /// "Maya Chen, direct link open", or the name and the last-heard tier.
    private var accessibilityText: String {
        let now = Date()
        return "\(title), \(model.activity(of: destination, now: now).accessibilityText(now: now))"
    }
}

#if os(macOS)
extension ChatView {
    /// The Mac conversation header (`chat` board): the avatar, name and status, which open the
    /// contact details, then Search in chat, Contact details and the conversation menu. Pop
    /// paints it cobalt in Light and graphite in Dark; Glass uses the bar material.
    func macHeader(peer: StoredPeer, title: String, isBlocked: Bool) -> some View {
        MacChatHeaderBar(isPop: colors.isPop, header: colors.header, headerText: colors.headerText) {
            ChatHeader(
                model: model,
                destination: destination,
                peer: peer,
                title: title,
                openContact: openContact,
                accessibilityFocus: $accessibilityFocus
            )
        } actions: {
            MacHeaderButton(
                title: "Search in chat (⌘F)", systemImage: "magnifyingglass", tint: macHeaderTint, action: openSearch
            )
            MacHeaderButton(title: "Contact details (⌘I)", systemImage: "info.circle", tint: macHeaderTint) {
                openContact?()
            }
            conversationMenu(isBlocked: isBlocked, name: title)
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .help("Conversation actions")
        }
    }

    /// The symbols' color on the header: white on Pop's header, the accent in Glass.
    private var macHeaderTint: Color {
        colors.isPop ? colors.headerText : colors.accent
    }

    /// The Mac's attach: the open panel at once, with no source menu (UI review 04,
    /// b482cd0). What is chosen joins the draft like a drop, the first image as the photo,
    /// and waits for Send; Cancel leaves the draft as it was. Recording stays on the mic.
    func openAttach() {
        Task { @MainActor in
            let urls = await MacFileSaver.chooseAttachments()
            if !urls.isEmpty { attach.droppedFiles = urls }
        }
    }

    #if DEBUG
    /// `--screen mac-record[-review|-denied|-restricted|-undetermined]` (mock engine): opens
    /// the recorder as the mic would, with a simulated microphone state, so no system prompt
    /// shows and no real microphone is used. `mac-record` records a synthetic signal,
    /// `mac-record-review` stops it after 4 s to show review; `undetermined` answers the
    /// simulated prompt as Don't Allow.
    func openRecorderScreenshot() {
        let options = MessengerLaunchOptions.current
        guard options.useMockEngine, let screen = options.screen, screen.hasPrefix("mac-record"),
              !attach.isRecording else { return }
        switch screen {
        case "mac-record-denied": VoiceCapture.simulatedAccess = .denied
        case "mac-record-restricted": VoiceCapture.simulatedAccess = .restricted
        case "mac-record-undetermined": VoiceCapture.simulatedAccess = .undetermined
        case "mac-record-review":
            VoiceCapture.simulatedAccess = .granted
            VoiceCapture.simulatedTakeLength = 4
        default: VoiceCapture.simulatedAccess = .granted
        }
        recordAction?()
    }
    #endif

    #if DEBUG
    /// `--screen mac-late-drop` (mock engine, audit 05): drops a sample file on the first chat
    /// opened, with its read held for 2 s, opens another chat after 0.5 s and the first one
    /// again after 4 s, so the file shows in the draft of the chat it was dropped on.
    func openLateDropScreenshot() {
        let options = MessengerLaunchOptions.current
        guard options.useMockEngine, options.screen == "mac-late-drop", DraftEncoding.simulatedReadDelay == nil else { return }
        DraftEncoding.simulatedReadDelay = 2
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Trail notes.txt")
        try? Data("Lower trail: clear after the second bridge.".utf8).write(to: url)
        attach.droppedFiles = [url]
        let first = destination
        let model = model
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            if let other = model.peers.first(where: { $0.destination != first })?.destination {
                model.requestConversation(other)
            }
            try? await Task.sleep(for: .seconds(4))
            model.requestConversation(first)
        }
    }
    #endif

    /// Runs a menu command meant for the open conversation: Find (⌘F) and Attach (⇧⌘A).
    func handleMacCommand(_ command: MacCommand?) {
        switch command {
        case .findInThread:
            // Find owns the keyboard: the composer lets go first (audit 09).
            inputFocused = false
            openSearch()
        case .attach:
            guard !model.conversationSafety(with: destination).isReadOnly else { return }
            openAttach()
        default:
            break
        }
    }
}
#endif

#if !os(macOS)
extension ChatView {
    /// The paperclip: the Attach sheet with its sources (the Mac opens its file panel instead).
    func openAttach() {
        attach.showsMenu = true
    }
}
#endif

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Settings → Connection → Activity log (`mvp-activity-log`, `mvp-activity-filters` and
/// `mvp-activity-export` boards): the newest events first, grouped by local day, with search,
/// one category, Contacts only and Problems only, and More actions (Share log…, Copy all,
/// Clear log…).
///
/// The list stays still while it is read, at the top too: new matching events wait behind
/// **New events · N**, which shows them and goes to the top. Only when nothing is shown do new
/// events appear by themselves. An empty log shows **No events yet** without search, filters or
/// More actions (`alEmpty`).
///
/// `ActivityLogFeed` decides what is shown and what waits, so events that arrive redraw only the
/// button. The list draws at most its newest `rowStep` events, with Show earlier for the rest.
///
/// In a Mac Settings pane, and in the Activity log sheet of the Mac, More actions become the
/// buttons at the end of the pane (`activity` in design/macos/network.js).
struct ActivityLogView: View {
    @Bindable var model: MessengerModel
    /// Pushes a screen on the main stack: event details, a server, a contact, or Connection.
    let open: (MainRoute) -> Void

    @Bindable private var log: ActivityLog
    private let contacts: ContactsModel

    /// The events shown, and the count of the waiting ones.
    @ViewState private var feed = ActivityLogFeed()
    /// The review of Share log… or Copy all.
    @ViewState private var review: ActivityReviewRequest?
    /// Whether Clear log… asks for confirmation.
    @ViewState private var confirmsClear = false
    /// The free space below the list, so its end scrolls clear of the New events button.
    @ScaledMetric(relativeTo: .subheadline) private var endSpace: CGFloat = 80
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The event with the VoiceOver focus: the newest one after New events, whose button is gone.
    @AccessibilityFocusState private var spokenEvent: UInt64?

    /// The scroll position of the top of the list.
    private static let topID = "activity-top"
    /// The gap between the parts of the list, also below the empty mark at its top.
    private static let rowSpacing: CGFloat = 14

    /// Creates the screen for the app model.
    init(model: MessengerModel, open: @escaping (MainRoute) -> Void) {
        self.model = model
        self.open = open
        log = ActivityLog.shared(for: model)
        contacts = ContactsModel.shared(for: model)
    }

    /// The list with its filters, the New events button and More actions.
    var body: some View {
        let isEmpty = feed.isLogEmpty

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    Color.clear
                        .frame(height: 0)
                        .id(Self.topID)
                    if settingsPane {
                        Text("Activity log")
                            .magHopLargeTitle()
                            .accessibilityAddTraits(.isHeader)
                    }
                    if !isEmpty {
                        searchField
                        filters
                    }
                    results
                    #if os(macOS)
                    if settingsPane && !isEmpty {
                        paneActions
                    }
                    #endif
                }
                .padding(.leading, settingsPane ? MagHopStyle.settingsLeadingInset : 16)
                .padding(.trailing, settingsPane ? MagHopStyle.settingsTrailingInset : 16)
                .padding(.top, settingsPane ? MagHopStyle.settingsPaneTop - Self.rowSpacing : 4)
                .padding(.bottom, max(80, endSpace))
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                // Within a screen of the end of a list that is scrolled down.
                geometry.contentOffset.y + geometry.contentInsets.top > 0
                    && geometry.contentSize.height - geometry.visibleRect.maxY < geometry.containerSize.height
            } action: { _, isAtEnd in
                feed.isAtEnd = isAtEnd
            }
            .overlay(alignment: .bottom) {
                ActivityNewEventsButton(feed: feed) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        feed.showNewest()
                    }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                        proxy.scrollTo(Self.topID, anchor: .top)
                    }
                    focusNewest()
                }
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .modifier(ActivityScreenTitle(title: "Activity log"))
        .toolbar {
            if !isEmpty && !settingsPane {
                ToolbarItem(placement: .primaryAction) {
                    moreActions
                }
            }
        }
        .onAppear {
            log.applyRetention()
            feed.open(log) { [log, contacts] in log.context(contacts: contacts) }
            // Set last: errors from before, or from while the screen was covered, are not news.
            feed.announce = { [log, contacts] in Self.announce($0, context: log.context(contacts: contacts)) }
        }
        .onDisappear {
            feed.announce = nil
        }
        .onChange(of: log.filter) {
            feed.filterChanged()
        }
        .onChange(of: contacts.contacts) {
            feed.contactsChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            feed.catchUp()
        }
        .sheet(item: $review) { request in
            ActivityExportReview(request: request)
        }
        .alert("Clear activity log?", isPresented: $confirmsClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear log", role: .destructive) {
                log.clear()
                feed.filterChanged()
                AccessibilityNotification.Announcement("Activity log cleared").post()
            }
        } message: {
            Text("This permanently removes all events from this device, including those hidden by filters. Your chats and contacts are kept.")
        }
    }

    // MARK: - Controls

    /// The search field: lines, server hosts, contact and relay names, full and short hashes.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search events", text: $log.filter.query)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .submitLabel(.search)
            if !log.filter.query.isEmpty {
                Button {
                    log.filter.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: settingsPane ? 31 : MagHopStyle.minimumTarget, minHeight: settingsPane ? 31 : MagHopStyle.minimumTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .textFieldStyle(.plain)
        .font(settingsPane ? .system(size: 13) : nil)
        .padding(.leading, settingsPane ? 9 : 14)
        .frame(minHeight: settingsPane ? 31 : MagHopStyle.fieldHeight)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: settingsPane ? 9 : 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: settingsPane ? 9 : 16, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
    }

    /// Category, Contacts only and Problems only: one line, stacked at accessibility sizes.
    @ViewBuilder
    private var filters: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                filterControls
            }
        } else {
            HStack(spacing: 8) {
                filterControls
            }
        }
    }

    /// The three filter controls.
    @ViewBuilder
    private var filterControls: some View {
        Menu {
            Picker("Category", selection: $log.filter.category) {
                Label("All categories", systemImage: ActivityStyle.symbol(for: nil))
                    .tag(ActivityCategory?.none)
                ForEach(ActivityCategory.allCases, id: \.self) { category in
                    Label(category.title, systemImage: ActivityStyle.symbol(for: category))
                        .tag(ActivityCategory?.some(category))
                }
            }
        } label: {
            ActivityFilterChip(
                title: log.filter.category?.title ?? "Category",
                isOn: log.filter.category != nil,
                showsCheckmark: false,
                trailingSymbol: "chevron.down"
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Category, \(log.filter.category?.title ?? "All categories")")

        toggleChip("Contacts only", isOn: $log.filter.contactsOnly)
        toggleChip("Problems only", isOn: $log.filter.problemsOnly)
    }

    /// A filter that turns on and off, read as a switch.
    private func toggleChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            ActivityFilterChip(title: title, isOn: isOn.wrappedValue)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    /// More actions: Share log…, Copy all, Clear log….
    private var moreActions: some View {
        Menu {
            Button("Share log…", systemImage: "square.and.arrow.up") {
                startReview(.share)
            }
            Button("Copy all", systemImage: "doc.on.doc") {
                startReview(.copy)
            }
            Button("Clear log…", systemImage: "trash", role: .destructive) {
                confirmsClear = true
            }
        } label: {
            Label("More actions", systemImage: "ellipsis")
        }
    }

    #if os(macOS)
    /// Clear log… on the leading edge, Copy all and Share log… on the trailing one.
    private var paneActions: some View {
        HStack(spacing: 8) {
            Button("Clear log…", role: .destructive) { confirmsClear = true }
                .buttonStyle(.macPanel(.dangerLink))
            Spacer(minLength: 0)
            ScreenActions(
                primary: ScreenAction(title: "Share log…") { startReview(.share) },
                secondary: ScreenAction(title: "Copy all") { startReview(.copy) }
            )
        }
        .padding(.top, 8)
    }
    #endif

    // MARK: - Results

    /// The days of events, or the empty states, then the retention note.
    @ViewBuilder
    private var results: some View {
        if feed.isLogEmpty {
            EmptyStateView(
                systemImage: "waveform.path.ecg",
                title: "No events yet",
                message: "Network activity will appear here as it happens."
            )
            .padding(.top, 40)
        } else if feed.rows.isEmpty {
            VStack(spacing: 4) {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "No matching events",
                    message: "Try another search or clear the filters."
                )
                ScreenActions(secondary: ScreenAction(title: "Clear filters") {
                    log.filter.reset()
                })
            }
            .padding(.top, 24)
        } else {
            let context = rowContext
            ForEach(ActivityPresentation.days(of: feed.rows), id: \.day) { day in
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: ActivityPresentation.dayTitle(of: day.day, now: feed.today))
                    RowGroup {
                        ForEach(Array(day.events.enumerated()), id: \.element.id) { index, event in
                            if index > 0 {
                                Divider().magHopGroupDividerInsets(leading: 60)
                            }
                            row(event, context: context)
                                .transition(reduceMotion ? .identity : .opacity)
                        }
                    }
                }
            }
            if feed.hasEarlier {
                ScreenActions(secondary: ScreenAction(title: "Show earlier") {
                    feed.showEarlier()
                })
            }
        }
        Text(ActivityPresentation.retentionNote)
            .font(settingsPane ? .system(size: MagHopStyle.settingsNoteSize) : .footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    /// How the rows resolve ids to names: with the peer names of the feed, since reading the
    /// peers here would redraw every row on each announce.
    private var rowContext: ActivityContext {
        var context = log.context(contacts: contacts)
        context.peerName = { [names = feed.names] in names[$0] }
        return context
    }

    /// Moves the VoiceOver focus to the newest event, once it is drawn.
    private func focusNewest() {
        Task { @MainActor in
            await Task.yield()
            spokenEvent = feed.rows.first?.id
        }
    }

    /// One row with its actions.
    private func row(_ event: ActivityEvent, context: ActivityContext) -> some View {
        let related = ActivityRelatedItem.route(for: event, model: model, contacts: contacts, context: context)
        return ActivityEventRow(
            event: event,
            context: context,
            open: { open(.activityEvent(event.id, expanded: false)) },
            learnMore: { open(.activityEvent(event.id, expanded: true)) },
            copy: { copy(event) },
            openRelated: related.map { route in { open(route) } },
            spoken: $spokenEvent
        )
    }

    // MARK: - Actions

    /// Announces newly captured matching errors, politely.
    private static func announce(_ errors: [ActivityEvent], context: ActivityContext) {
        for event in errors {
            var text = AttributedString("New error: \(ActivityPresentation.spokenSummary(of: event, context: context))")
            text.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(text).post()
        }
    }

    /// Copies an event's timestamped line and confirms after the write.
    private func copy(_ event: ActivityEvent) {
        let line = ActivityPresentation.stampedLine(event.line, at: event.date)
        AccessibilityNotification.Announcement(Clipboard.copy(line) ? "Event copied" : "The event could not be copied.").post()
    }

    /// Freezes the whole retained log for Share log… or Copy all, independent of filters.
    private func startReview(_ mode: ActivityReviewRequest.Mode) {
        let snapshot = log.events
        let context = log.context(contacts: contacts)
        let hidden = snapshot.contains { !log.filter.matches($0, context: context) }
        review = ActivityReviewRequest(mode: mode, events: snapshot, includesHiddenEvents: hidden)
    }
}

/// The bar title of an activity screen; in a Mac Settings pane, whose screens draw their own
/// title, an empty one.
struct ActivityScreenTitle: ViewModifier {
    let title: String

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The content with its bar title.
    func body(content: Content) -> some View {
        if settingsPane {
            content.magHopNavigationTitle()
        } else {
            content.magHopInlineTitle(title)
        }
    }
}

/// **New events · N** over the list: a view of its own, so a new count redraws nothing else. It
/// lies over the list, which keeps its place when the button comes and goes.
private struct ActivityNewEventsButton: View {
    let feed: ActivityLogFeed
    /// Shows the waiting events and goes to the top.
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The button while events wait.
    var body: some View {
        let count = feed.waitingCount
        ZStack {
            if count > 0 {
                Button(action: action) {
                    Label("New events · \(count)", systemImage: "arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(MagHopThemedStyle.actionText)
                        .padding(.horizontal, 18)
                        .frame(minHeight: MagHopStyle.minimumTarget)
                        .background(MagHopThemedStyle.action, in: Capsule())
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .padding(.bottom, 12)
                .accessibilityLabel(count == 1 ? "1 new event" : "\(count) new events")
                .accessibilityHint("Shows the newest events")
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: count > 0)
    }
}

/// A screen an event leads to: its saved server, its contact, or the current relay in
/// Connection → Offline delivery. Only items that still resolve are offered.
struct ActivityRelatedItem: Identifiable {
    /// What the item is.
    enum Kind {
        case server, contact, relay
    }

    let kind: Kind
    let title: String
    let subtitle: String
    let route: MainRoute
    /// The peer of a contact, for its avatar.
    var peer: StoredPeer?

    /// A stable id per kind.
    var id: String {
        "\(kind)"
    }

    /// The screen of the first item of an event, for Open related item in the list. It reads the
    /// peers without observing them, so an announce does not redraw every row.
    @MainActor
    static func route(for event: ActivityEvent, model: MessengerModel, contacts: ContactsModel, context: ActivityContext) -> MainRoute? {
        if let destination = event.destination, destination.count == 16,
           contacts.isSaved(destination) || model.peerWithoutObserving(destination) != nil {
            return .contact(destination)
        }
        if let id = event.serverID, context.server(event) != nil {
            return .serverDetail(id)
        }
        if let relay = event.relay, relay == model.currentRelayDestination {
            return .offlineDelivery
        }
        return nil
    }

    /// The items of an event: server, contact, relay, resolved by stable ids and full
    /// addresses.
    @MainActor
    static func items(for event: ActivityEvent, model: MessengerModel, contacts: ContactsModel, context: ActivityContext) -> [ActivityRelatedItem] {
        var items: [ActivityRelatedItem] = []
        if let destination = event.destination, destination.count == 16,
           contacts.isSaved(destination) || model.knownPeer(destination) != nil {
            items.append(ActivityRelatedItem(
                kind: .contact,
                title: contacts.label(for: destination),
                subtitle: "Contact details",
                route: .contact(destination),
                peer: model.peer(destination)
            ))
        }
        if let server = context.server(event), let id = event.serverID {
            items.append(ActivityRelatedItem(kind: .server, title: server.name, subtitle: server.address, route: .serverDetail(id)))
        }
        // Only the current relay, matched by its full address, links to Offline delivery; a past
        // or unknown relay stays plain text in the event.
        if let relay = event.relay, relay == model.currentRelayDestination {
            items.append(ActivityRelatedItem(
                kind: .relay,
                title: model.relaySummary(relay).trimmedName ?? ActivityPresentation.shortHash(relay.hex),
                subtitle: "Offline delivery",
                route: .offlineDelivery
            ))
        }
        return items
    }
}

/// A frozen copy of the whole log for Share log… or Copy all.
struct ActivityReviewRequest: Identifiable {
    /// What the review ends with.
    enum Mode {
        /// Continue to share: a file in the share sheet.
        case share
        /// Copy all: the same text on the clipboard.
        case copy
    }

    let id = UUID()
    let mode: Mode
    /// Every retained event when the review opened.
    let events: [ActivityEvent]
    /// Whether the filters hid some of them.
    let includesHiddenEvents: Bool
}

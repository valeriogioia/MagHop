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
/// New matching events join at the top while the top is visible and no row has VoiceOver focus.
/// While reading older events or with a row focused they wait behind **New events · N**, so the
/// rows on screen do not move. An empty log shows **No events yet** without search, filters or
/// More actions (`alEmpty`).
///
/// Filtering runs in `ActivityLogResultsCache` when the events, filters or contacts change, and
/// the list draws at most the newest `rowStep` shown events, with Show earlier for the rest.
///
/// In a Mac Settings pane, and in the Activity log sheet of the Mac, More actions become the
/// buttons at the end of the pane (`activity` in design/macos/network.js).
struct ActivityLogView: View {
    @Bindable var model: MessengerModel
    /// Pushes a screen on the main stack: event details, a server, a contact, or Connection.
    let open: (MainRoute) -> Void

    @Bindable private var log: ActivityLog
    private let contacts: ContactsModel

    /// Matching events up to this id are shown; newer ones wait behind New events.
    @ViewState private var shownThrough: UInt64 = 0
    /// Whether the screen appeared once, so returning from details keeps the position.
    @ViewState private var didAppear = false
    /// Whether the top of the list is visible.
    @ViewState private var isAtTop = true
    /// Whether the screen is on screen, for announcements.
    @ViewState private var isVisible = false
    /// The newest event checked for an error announcement.
    @ViewState private var checkedThrough: UInt64 = 0
    /// The review of Share log… or Copy all.
    @ViewState private var review: ActivityReviewRequest?
    /// Whether Clear log… asks for confirmation.
    @ViewState private var confirmsClear = false
    /// The most matching events drawn; Show earlier raises it by `rowStep`.
    @ViewState private var rowLimit = ActivityLogView.rowStep
    /// The filtered events, kept until an input changes.
    @ViewState private var cache = ActivityLogResultsCache()
    /// The row with VoiceOver focus, which holds the reading position.
    @AccessibilityFocusState private var focusedEvent: UInt64?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The scroll position of the top of the list.
    private static let topID = "activity-top"
    /// The gap between the parts of the list, also below the empty mark at its top.
    private static let rowSpacing: CGFloat = 14
    /// How many more events Show earlier draws.
    private static let rowStep = 300

    /// Creates the screen for the app model.
    init(model: MessengerModel, open: @escaping (MainRoute) -> Void) {
        self.model = model
        self.open = open
        log = ActivityLog.shared(for: model)
        contacts = ContactsModel.shared(for: model)
    }

    /// The list with its filters, the New events button and More actions.
    var body: some View {
        let context = log.context(contacts: contacts)
        let isEmpty = log.events.isEmpty
        let page = cache.results(log: log, model: model, contacts: contacts, context: context)
            .page(shownThrough: shownThrough, limit: rowLimit)

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    Color.clear
                        .frame(height: 0)
                        .id(Self.topID)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: ActivityTopOffsetKey.self,
                                    value: geometry.frame(in: .named(Self.topID)).minY
                                )
                            }
                        }
                    if settingsPane {
                        Text("Activity log")
                            .magHopLargeTitle()
                            .accessibilityAddTraits(.isHeader)
                    }
                    if !isEmpty {
                        searchField
                        filters
                    }
                    results(page, context: context)
                    #if os(macOS)
                    if settingsPane && !isEmpty {
                        paneActions(context: context)
                    }
                    #endif
                }
                .padding(.leading, settingsPane ? MagHopStyle.settingsLeadingInset : 16)
                .padding(.trailing, settingsPane ? MagHopStyle.settingsTrailingInset : 16)
                .padding(.top, settingsPane ? MagHopStyle.settingsPaneTop - Self.rowSpacing : 4)
                .padding(.bottom, settingsPane ? 24 : 80)
            }
            .coordinateSpace(.named(Self.topID))
            .onPreferenceChange(ActivityTopOffsetKey.self) { offset in
                MainActor.assumeIsolated {
                    let atTop = offset > -24
                    if atTop != isAtTop {
                        isAtTop = atTop
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if page.pending > 0 {
                    newEventsButton(count: page.pending) {
                        reveal()
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                            proxy.scrollTo(Self.topID, anchor: .top)
                        }
                    }
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .modifier(ActivityScreenTitle(title: "Activity log"))
        .toolbar {
            if !isEmpty && !settingsPane {
                ToolbarItem(placement: .primaryAction) {
                    moreActions(context: context)
                }
            }
        }
        .onAppear {
            isVisible = true
            log.applyRetention()
            guard !didAppear else { return }
            didAppear = true
            shownThrough = log.latestID
            checkedThrough = log.latestID
        }
        .onDisappear {
            isVisible = false
        }
        .onChange(of: log.latestID) { _, latest in
            announceNewErrors(context: context)
            if (isAtTop && focusedEvent == nil) || latest < shownThrough {
                reveal()
            }
        }
        .onChange(of: isAtTop) { _, atTop in
            if atTop && focusedEvent == nil {
                reveal()
            }
        }
        .onChange(of: focusedEvent) { _, focused in
            if focused == nil && isAtTop {
                reveal()
            }
        }
        .onChange(of: log.filter) { _, _ in
            shownThrough = log.latestID
            rowLimit = Self.rowStep
        }
        .sheet(item: $review) { request in
            ActivityExportReview(request: request)
        }
        .alert("Clear activity log?", isPresented: $confirmsClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear log", role: .destructive) {
                log.clear()
                shownThrough = 0
                checkedThrough = 0
                rowLimit = Self.rowStep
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
    private func moreActions(context: ActivityContext) -> some View {
        Menu {
            Button("Share log…", systemImage: "square.and.arrow.up") {
                startReview(.share, context: context)
            }
            Button("Copy all", systemImage: "doc.on.doc") {
                startReview(.copy, context: context)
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
    private func paneActions(context: ActivityContext) -> some View {
        HStack(spacing: 8) {
            Button("Clear log…", role: .destructive) { confirmsClear = true }
                .buttonStyle(.macPanel(.dangerLink))
            Spacer(minLength: 0)
            ScreenActions(
                primary: ScreenAction(title: "Share log…") { startReview(.share, context: context) },
                secondary: ScreenAction(title: "Copy all") { startReview(.copy, context: context) }
            )
        }
        .padding(.top, 8)
    }
    #endif

    /// The New events button over the list.
    private func newEventsButton(count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("New events · \(count)", systemImage: "arrow.up")
                .font(.subheadline.weight(.semibold))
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
    }

    // MARK: - Results

    /// The days of events, or the empty states, then the retention note.
    @ViewBuilder
    private func results(_ page: ActivityLogResults.Page, context: ActivityContext) -> some View {
        let shown = page.events
        if log.events.isEmpty {
            EmptyStateView(
                systemImage: "waveform.path.ecg",
                title: "No events yet",
                message: "Network activity will appear here as it happens."
            )
            .padding(.top, 40)
        } else if shown.isEmpty {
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
            let now = Date()
            ForEach(ActivityPresentation.days(of: shown), id: \.day) { day in
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: ActivityPresentation.dayTitle(of: day.day, now: now))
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
            if page.hasEarlier {
                ScreenActions(secondary: ScreenAction(title: "Show earlier") {
                    rowLimit += Self.rowStep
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

    /// One row with its actions.
    private func row(_ event: ActivityEvent, context: ActivityContext) -> some View {
        let related = ActivityRelatedItem.items(for: event, model: model, contacts: contacts, context: context)
        return ActivityEventRow(
            event: event,
            context: context,
            open: { open(.activityEvent(event.id, expanded: false)) },
            learnMore: { open(.activityEvent(event.id, expanded: true)) },
            copy: { copy(event) },
            openRelated: related.first.map { item in { open(item.route) } },
            focus: $focusedEvent
        )
    }

    // MARK: - Actions

    /// Shows the matching events that arrived since the list was last updated.
    private func reveal() {
        let latest = log.latestID
        guard latest != shownThrough else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            shownThrough = latest
        }
    }

    /// Announces each newly captured matching error once, politely, while the log is visible.
    private func announceNewErrors(context: ActivityContext) {
        let latest = log.latestID
        defer { checkedThrough = latest }
        guard isVisible, latest > checkedThrough else { return }
        let errors = log.events.filter {
            $0.id > checkedThrough && $0.severity == .error && log.filter.matches($0, context: context)
        }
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
    private func startReview(_ mode: ActivityReviewRequest.Mode, context: ActivityContext) {
        let snapshot = log.events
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

/// The offset of the top of the activity list, to tell whether the top is visible.
private struct ActivityTopOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    /// Keeps the latest offset.
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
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

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

// Shared in chat (`mvp-shared-chat-*` boards, design/README.md "Shared in chat"): the media,
// files, voice notes and links of one conversation, browsed from local data only.

/// The texts Shared in chat shows for dates and senders.
enum SharedText {
    /// "Dec 18".
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "09:15".
    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute())
    }

    /// "December 2026".
    static func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year())
    }

    /// "You" for our items, the contact's name otherwise.
    static func sender(_ item: SharedItem, name: String) -> String {
        item.isOutgoing ? "You" : name
    }

    /// "Maya Chen · Dec 18 · 09:15".
    static func meta(_ item: SharedItem, name: String) -> String {
        sender(item, name: name) + " · " + day(item.date) + " · " + time(item.date)
    }

    /// "Maya Chen, Dec 18, 09:15", for VoiceOver.
    static func spokenMeta(_ item: SharedItem, name: String) -> String {
        sender(item, name: name) + ", " + day(item.date) + ", " + time(item.date)
    }

    /// "6 items", "1 item" or "No items".
    static func count(_ count: Int) -> String {
        switch count {
        case 0: return "No items"
        case 1: return "1 item"
        default: return "\(count) items"
        }
    }
}

/// The screens of Shared in chat that are on screen, so playback outlives a push from the
/// collection to an item's details and ends when the collection closes. A playing file in Files
/// keeps playing in its details and the details' player shows the same position; leaving the
/// details stops it (`SharedItemDetailView`), and so does closing the collection.
@MainActor
enum SharedPlaybackScope {
    /// The Shared in chat screens currently shown.
    private static var visible = 0
    /// What played when the collection opened, which closing it leaves alone.
    private static var keyBefore: String?

    /// Records that a Shared in chat screen appeared.
    static func enter() {
        if visible == 0 {
            keyBefore = VoiceNotePlayer.shared.currentKey
        }
        visible += 1
    }

    /// Records that a Shared in chat screen disappeared. Once none is shown after the
    /// navigation settled, stops what started playing in the collection.
    static func leave() {
        visible = max(0, visible - 1)
        Task { @MainActor in
            // A push shows the next screen around the time the previous one leaves.
            try? await Task.sleep(for: .milliseconds(400))
            guard visible == 0 else { return }
            let player = VoiceNotePlayer.shared
            if let key = player.currentKey, key != keyBefore {
                player.stop()
            }
            keyBefore = nil
        }
    }
}

/// Loads and refreshes the Shared in chat collection of one conversation: once when shown, and
/// again whenever the visible history changes (`MessengerModel.sharedFingerprint`).
struct SharedCollectionLoader: ViewModifier {
    let model: MessengerModel
    let destination: Data
    @Binding var collection: SharedCollection?

    /// Rebuilds the collection off the main actor when the fingerprint changes.
    func body(content: Content) -> some View {
        content
            .task(id: model.sharedFingerprint(with: destination)) {
                let fresh = await model.sharedCollection(with: destination)
                guard !Task.isCancelled else { return }
                collection = fresh
            }
    }
}

extension View {
    /// Keeps `collection` current for the conversation with `destination`.
    func sharedCollection(_ collection: Binding<SharedCollection?>, model: MessengerModel, destination: Data) -> some View {
        modifier(SharedCollectionLoader(model: model, destination: destination, collection: collection))
    }
}

/// The Shared in chat row of the contact details, under the contact's name: the folder tile,
/// "Shared in chat", the total count ("No items" for an empty conversation) and a stack of up to
/// three locally available photos. The caller omits it for a blocked contact.
struct SharedInChatEntry: View {
    let model: MessengerModel
    let destination: Data
    @State private var collection: SharedCollection?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Whether the row is in the iPad's 300 pt contact pane, where it uses the board's compact
    /// one-line layout.
    @Environment(\.isContactPane) private var isPane

    /// The row, opening Shared in chat.
    var body: some View {
        let count = collection?.totalCount ?? 0
        RowGroup {
            NavigationLink(value: MainRoute.sharedInChat(destination)) {
                HStack(spacing: 0) {
                    if isPane {
                        paneLabel(count: count)
                    } else {
                        ContactRow(title: "Shared in chat", subtitle: SharedText.count(count), showsChevron: false) {
                            SharedTile(systemImage: "folder")
                        }
                    }
                    if !dynamicTypeSize.isAccessibilitySize, let photos = collection?.previewPhotos(), !photos.isEmpty {
                        SharedPhotoStack(model: model, destination: destination, items: photos, size: isPane ? 28 : 32)
                            .padding(.trailing, 8)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.trailing, isPane ? 12 : 16)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shared in chat with \(model.titleName(destination)), \(SharedText.count(count))")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the media, files, voice notes and links of this chat")
        }
        .sharedCollection($collection, model: model, destination: destination)
    }

    /// The tile, title and count of the contact pane (`.sc-entry` in the 300 pt inspector on
    /// the iPad boards): a 30 pt tile and a one-line title over the count, so the title fits
    /// beside the photos. The title and count take the width before the gap does, and the
    /// photos are the board's 28 pt, so the title stays whole next to three photos.
    private func paneLabel(count: Int) -> some View {
        HStack(spacing: 10) {
            SharedTile(systemImage: "folder", size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Shared in chat")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(SharedText.count(count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        .padding(.vertical, 9)
        .frame(minHeight: MagHopStyle.minimumTarget + 10)
    }
}

/// The accent tile at the start of a Shared in chat row (`sc-entry-mark`, `sc-url`).
struct SharedTile: View {
    let systemImage: String
    var size: CGFloat = 37

    /// The symbol on the soft accent tile.
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.5))
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(width: size, height: size)
            .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: size / 3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Up to three photos fanned behind each other (`sc-stack`), oldest at the back.
struct SharedPhotoStack: View {
    let model: MessengerModel
    let destination: Data
    let items: [SharedItem]
    /// The side of each photo: 32 pt, or 28 pt in the iPad contact pane; each overlaps the
    /// next by half of it.
    var size: CGFloat = 32

    /// The overlapping, slightly rotated tiles.
    var body: some View {
        let radius = (size * 9 / 32).rounded()
        HStack(spacing: -size / 2) {
            ForEach(Array(items.reversed().enumerated()), id: \.element.id) { position, item in
                SharedPhotoThumbnail(model: model, destination: destination, item: item)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(MagHopSurface.group, lineWidth: 2)
                    }
                    .rotationEffect(.degrees(position == 0 ? -10 : position == items.count - 1 ? 8 : 0))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Shared in chat (`mvp-shared-chat-*`): the category selector, an optional search of the
/// selected category, and its items grouped by month, newest first.
///
/// Below 660 pt of width the categories sit in a top selector; from 660 pt in a sidebar with
/// their counts, so the same view serves iPhone, iPad and Mac. The selection, the query and the
/// search field survive width changes, and an item's details push on top, so Back restores
/// them along with the scroll position.
struct SharedInChatView: View {
    let model: MessengerModel
    let destination: Data
    /// Opens the conversation at a message, from the player of a video.
    let showInChat: ((UUID) -> Void)?

    @State private var collection: SharedCollection?
    @State private var category: SharedCategory
    @State private var filter = SharedMediaFilter.all
    /// The video open in the player.
    @State private var playing: VideoPlayback?
    @State private var query = ""
    @State private var isSearching = false
    @State private var width: CGFloat = 0
    @FocusState private var searchFocused: Bool
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    /// Creates the screen, opening at `category`.
    init(model: MessengerModel, destination: Data, category: SharedCategory = .media, showInChat: ((UUID) -> Void)? = nil) {
        self.model = model
        self.destination = destination
        self.showInChat = showInChat
        _category = State(initialValue: category)
    }

    /// The width from which the categories move to a sidebar.
    static let sidebarWidth: CGFloat = 660

    /// The contact's name as the chat shows it.
    private var name: String {
        model.titleName(destination)
    }

    /// The narrow or the wide layout.
    var body: some View {
        Group {
            if width >= Self.sidebarWidth {
                HStack(spacing: 0) {
                    sidebar
                        .frame(width: width >= 740 ? 222 : 208)
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(category.title)
                                .font(.largeTitle.weight(theme.titleWeight))
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                        }
                        .padding(.horizontal, 23)
                        .padding(.top, 16)
                        feed
                    }
                }
            } else {
                VStack(spacing: 0) {
                    MagHopSegmentedControl(
                        label: "Shared content type", options: SharedCategory.allCases, title: \.title, selection: $category,
                        sizesToLabels: true
                    )
                    .padding(.horizontal, 17)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    feed
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(MagHopSurface.background.ignoresSafeArea())
        .navigationTitle("Shared in chat")
        .navigationSubtitle(name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    toggleSearch()
                } label: {
                    Image(systemName: isSearching ? "xmark" : "magnifyingglass")
                }
                .accessibilityLabel(isSearching ? "Close search" : "Search shared content")
                .keyboardShortcut("f", modifiers: .command)
            }
        }
        .onChange(of: category) { _, _ in
            // One player at a time: leaving a category stops what played there.
            VoiceNotePlayer.shared.stop()
            query = ""
        }
        .onAppear { SharedPlaybackScope.enter() }
        .onDisappear { SharedPlaybackScope.leave() }
        .videoPlayer($playing, model: model) { showInChat?($0) }
        .sharedCollection($collection, model: model, destination: destination)
    }

    /// Opens or closes the search of the selected category.
    private func toggleSearch() {
        isSearching.toggle()
        query = ""
        searchFocused = isSearching
    }

    /// The fill of the selected category: the theme's action on iOS; on the Mac the paired
    /// selection, so its white label stays readable in Pop Dark (UI review, 16).
    private var selectedCategoryFill: AnyShapeStyle {
        #if os(macOS)
        AnyShapeStyle(MacFill.sharedSelection(theme))
        #else
        AnyShapeStyle(MagHopThemedStyle.action)
        #endif
    }

    /// The fill of the selected category's count.
    private var selectedCountFill: AnyShapeStyle {
        #if os(macOS)
        AnyShapeStyle(MacFill.sharedCount(theme, colorScheme).fill)
        #else
        AnyShapeStyle(MagHopSurface.group)
        #endif
    }

    /// The ink of the selected category's count.
    private var selectedCountInk: AnyShapeStyle {
        #if os(macOS)
        AnyShapeStyle(MacFill.sharedCount(theme, colorScheme).ink)
        #else
        AnyShapeStyle(MagHopThemedStyle.accent)
        #endif
    }

    /// The categories in the wide layout: icon, label and count.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(SharedCategory.allCases, id: \.self) { option in
                let selected = option == category
                let count = collection?.count(of: option) ?? 0
                Button {
                    category = option
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: Self.symbol(option))
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        Text(option.title)
                            .fontWeight(selected ? .semibold : .regular)
                        Spacer(minLength: 4)
                        Text("\(count)")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(selected ? AnyShapeStyle(selectedCountInk) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, selected ? 6 : 0)
                            .background {
                                if selected { Capsule().fill(selectedCountFill) }
                            }
                    }
                    .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                    .padding(.horizontal, 11)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selectedCategoryFill)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option.title), \(SharedText.count(count))")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
            Spacer()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(MagHopSurface.group)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shared content type")
    }

    /// The symbol of a category in the sidebar.
    static func symbol(_ category: SharedCategory) -> String {
        switch category {
        case .media: return "photo"
        case .files: return "doc.text"
        case .voiceNotes: return "waveform"
        case .links: return "link"
        }
    }

    /// The search field, the months and their items, or an empty state.
    private var feed: some View {
        let matches = collection?.search(
            category, filter: filter, query: query, sender: { SharedText.sender($0, name: name) }, dateText: SharedText.day
        ) ?? []
        let listed = collection?.items(in: category) ?? []
        let isFiltered = category == .media && filter != .all
        let hasItems = isFiltered ? listed.contains(where: filter.includes) : !listed.isEmpty
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if category == .media, !listed.isEmpty {
                    mediaFilter
                }
                if isSearching {
                    searchField
                }
                if collection == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else if !hasItems {
                    EmptyStateView(
                        systemImage: isFiltered && filter == .videos ? "video" : Self.symbol(category),
                        title: isFiltered ? filter.emptyTitle : category.emptyTitle,
                        message: isFiltered ? filter.emptyMessage(name: name) : category.emptyMessage(name: name)
                    )
                } else if matches.isEmpty {
                    VStack(spacing: 4) {
                        EmptyStateView(systemImage: "magnifyingglass", title: "No results", message: isFiltered ? filter.noMatchesMessage : category.noMatchesMessage)
                        MagHopSecondaryButton(title: "Clear search") {
                            query = ""
                            searchFocused = true
                        }
                    }
                } else {
                    ForEach(SharedCollection.months(matches)) { month in
                        monthSection(month)
                    }
                }
            }
            .padding(.horizontal, width >= Self.sidebarWidth ? 23 : 17)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityLabel(category.title)
    }

    /// All, Photos and Videos (`sc-kind`): small capsules with a 44 pt target.
    private var mediaFilter: some View {
        HStack(spacing: 6) {
            ForEach(SharedMediaFilter.allCases, id: \.self) { option in
                let selected = option == filter
                Button {
                    filter = option
                } label: {
                    Text(option.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background(selected ? selectedCategoryFill : AnyShapeStyle(MagHopSurface.field), in: Capsule())
                        .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Media filter")
    }

    /// The field that searches the selected category.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(category.searchPrompt, text: $query)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityLabel(category.searchPrompt)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: MagHopStyle.fieldHeight)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onKeyPress(.escape) {
            toggleSearch()
            return .handled
        }
    }

    /// One month: "December 2026 · 6" and its items.
    private func monthSection(_ month: SharedMonth) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(SharedText.month(month.start))
                    .font(.title3.weight(.bold))
                Text("·")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("\(month.items.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(SharedText.month(month.start)), \(SharedText.count(month.items.count))")
            .accessibilityAddTraits(.isHeader)
            switch category {
            case .media:
                mediaGrid(month.items)
            case .voiceNotes:
                RowGroup(isLazy: true) {
                    ForEach(Array(month.items.enumerated()), id: \.element.id) { offset, item in
                        if offset > 0 { Divider() }
                        SharedVoiceRow(model: model, destination: destination, item: item, name: name)
                    }
                }
            case .files:
                RowGroup(isLazy: true) {
                    ForEach(Array(month.items.enumerated()), id: \.element.id) { offset, item in
                        if offset > 0 { ContactRowDivider().padding(.leading, 60) }
                        SharedFileRow(model: model, destination: destination, item: item, name: name)
                    }
                }
            case .links:
                RowGroup(isLazy: true) {
                    ForEach(Array(month.items.enumerated()), id: \.element.id) { offset, item in
                        if offset > 0 { ContactRowDivider().padding(.leading, 60) }
                        NavigationLink(value: MainRoute.sharedItem(destination, item.id)) {
                            SharedRecordRow(item: item, name: name)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Three columns of square crops (four from 660 pt), without file name labels.
    private func mediaGrid(_ items: [SharedItem]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: width >= Self.sidebarWidth ? 4 : 3)
        return LazyVGrid(columns: columns, spacing: 5) {
            ForEach(items) { item in
                if item.isVideo {
                    videoTile(item)
                } else {
                    NavigationLink(value: MainRoute.sharedItem(destination, item.id)) {
                        tile(item)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo, \(SharedText.spokenMeta(item, name: name))\(item.isAvailable ? "" : ", unavailable")")
                    .accessibilityHint("Opens the photo")
                }
            }
        }
    }

    /// A video of the grid with its length: it opens the player, paused. One this device cannot
    /// play or no longer has opens its details.
    @ViewBuilder
    private func videoTile(_ item: SharedItem) -> some View {
        let duration = item.isAvailable ? item.attachment?.duration : nil
        let label = [VideoText.spokenSummary(duration: duration), item.caption, SharedText.spokenMeta(item, name: name)]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        let content = tile(item).overlay(alignment: .bottomTrailing) {
            if let duration {
                Label(VideoText.clock(duration), systemImage: "play.fill")
                    .labelStyle(VideoBadgeStyle())
                    .padding(5)
            }
        }
        if item.isAvailable, let attachment = item.attachment, attachment.video == .playable,
           let message = model.messages(with: destination).first(where: { $0.id == item.id.messageID }) {
            Button {
                playing = VideoPlayback(attachment, of: message, model: model)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityHint("Opens the video")
        } else {
            NavigationLink(value: MainRoute.sharedItem(destination, item.id)) {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isAvailable ? label : label + ", unavailable")
            .accessibilityHint("Opens the file details")
        }
    }

    /// The square crop of a photo or a video.
    private func tile(_ item: SharedItem) -> some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                SharedPhotoThumbnail(model: model, destination: destination, item: item)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// A file or link row (`sc-row`): the file type or link tile, the name or host, the excerpt of a
/// link, and size or "Unavailable", sender and time.
struct SharedRecordRow: View {
    let item: SharedItem
    let name: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The row with its chevron.
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        HStack(spacing: 10) {
            layout {
                if let attachment = item.attachment {
                    FileTypeBadge(name: attachment.name)
                } else {
                    SharedTile(systemImage: "link", size: 40)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.category == .links, !item.caption.isEmpty {
                        Text(item.caption)
                            .font(.subheadline)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget + 12, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(item.category == .links ? "Opens the link details" : "Opens the file details")
    }

    /// "482 KB · Maya Chen · Dec 18 · 09:15", or "Unavailable · …" for a missing file.
    private var detail: String {
        guard let attachment = item.attachment else { return SharedText.meta(item, name: name) }
        let size = item.isAvailable ? AttachmentSizeText.item(attachment.size) : "Unavailable"
        return size + " · " + SharedText.meta(item, name: name)
    }

    /// What VoiceOver reads.
    private var spoken: String {
        if item.category == .links {
            return "Link, \(item.title), \(item.caption), \(SharedText.spokenMeta(item, name: name))"
        }
        let size = item.attachment.map { item.isAvailable ? AttachmentSizeText.item($0.size) : "unavailable" } ?? ""
        return "File, \(item.title), \(size), \(SharedText.spokenMeta(item, name: name))"
    }
}

/// A row of the Files category: the file row that opens its details, and for an audio file
/// that passed the structural check the inline player of voice notes under it
/// (`SharedFileRowStyle`). Playback shares the one `VoiceNotePlayer`, so starting it stops any
/// voice note or other file, and nothing plays until the user taps Play. Audio that fails the
/// check keeps the plain row.
struct SharedFileRow: View {
    let model: MessengerModel
    let destination: Data
    let item: SharedItem
    let name: String
    private var verdicts: AudioFileVerdicts { .shared }

    /// The row, with the player for verified audio.
    var body: some View {
        let attachment = item.attachment
        let style = SharedFileRowStyle.decide(item, verdict: attachment.flatMap { verdicts.verdicts[$0.id] })
        let message = model.messages(with: destination).first { $0.id == item.id.messageID }
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: MainRoute.sharedItem(destination, item.id)) {
                SharedRecordRow(item: item, name: name)
            }
            .buttonStyle(.plain)
            if style != .details, let attachment, let message {
                AudioFileBubbleContent(
                    attachment: attachment, isOutgoing: false, url: model.attachmentURL(attachment, of: message),
                    data: { model.attachmentData(attachment, of: message) }, saveToFiles: { AttachmentSaving.save(attachment, of: message, model: model) }, showsNameLine: false,
                    openFile: {}
                )
                .padding(.horizontal, 8)
                .padding(.top, -8)
                .padding(.bottom, 4)
            }
        }
        .task(id: item.id) {
            // The structural check runs once per attachment, off the main actor; it never plays.
            if style == .checking, let attachment, let message {
                verdicts.check(attachment, url: model.attachmentURL(attachment, of: message))
            }
        }
    }
}

/// A voice note of the list (`sc-voice`): the sender, the date that opens its details, and the
/// one inline player with seek and speed. Nothing plays until the user taps Play.
struct SharedVoiceRow: View {
    let model: MessengerModel
    let destination: Data
    let item: SharedItem
    let name: String

    /// The sender line and the player.
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(SharedText.sender(item, name: name))
                    .font(.headline)
                Spacer(minLength: 8)
                NavigationLink(value: MainRoute.sharedItem(destination, item.id)) {
                    HStack(spacing: 4) {
                        Text(SharedText.day(item.date) + " · " + SharedText.time(item.date))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Voice note details, \(SharedText.spokenMeta(item, name: name))")
            }
            SharedVoicePlayer(model: model, destination: destination, item: item)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// The voice note player of the conversation (`VoiceNoteSlots.player`), on a card.
struct SharedVoicePlayer: View {
    let model: MessengerModel
    let destination: Data
    let item: SharedItem

    /// The bubble player, or the unavailable line.
    var body: some View {
        if let attachment = item.attachment, item.isAvailable, let player = VoiceNoteSlots.player,
           let message = model.messages(with: destination).first(where: { $0.id == item.id.messageID }) {
            player(attachment, false, { model.attachmentData(attachment, of: message) }) {}
        } else {
            Label("Voice note unavailable", systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: MagHopStyle.minimumTarget)
        }
    }
}

/// A square crop of a shared photo, or of the still picture of a video, decoded off the main thread from the local copy; a quiet
/// tile with a symbol while it loads or when the photo is not on this device.
struct SharedPhotoThumbnail: View {
    let model: MessengerModel
    let destination: Data
    let item: SharedItem
    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    /// The crop, filling its frame.
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Rectangle().fill(MagHopThemedStyle.infoFill)
                if let image {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else if !item.isAvailable || item.attachment?.usability != .ready {
                    Image(systemName: item.isVideo ? "video.slash" : "photo.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                } else if item.isVideo {
                    Image(systemName: "video")
                        .foregroundStyle(.secondary)
                }
            }
            .task(id: TileKey(item: item.id, side: Int(max(proxy.size.width, proxy.size.height) * displayScale))) {
                await load(side: Int(max(proxy.size.width, proxy.size.height) * displayScale))
            }
        }
    }

    /// What restarts the decoding.
    private struct TileKey: Equatable {
        let item: SharedItemID
        let side: Int
    }

    /// Decodes a copy large enough for a square crop of `side` pixels.
    private func load(side: Int) async {
        guard side > 0, item.isAvailable, let attachment = item.attachment, attachment.usability == .ready,
              let message = model.messages(with: destination).first(where: { $0.id == item.id.messageID }),
              let url = item.isVideo ? model.posterURL(attachment, of: message) : model.attachmentURL(attachment, of: message)
        else { return }
        // A square crop needs the short side at `side`: decode the long side proportionally.
        let geometry = PhotoThumbnailCache.geometry(attachment) { url }
        let ratio = geometry.map { Double(max($0.pixelWidth, $0.pixelHeight)) / Double(max(1, min($0.pixelWidth, $0.pixelHeight))) } ?? 1
        let longSide = min(2048, Int(Double(side) * min(ratio, 4)))
        let key = PhotoThumbnailCache.Key(attachment: attachment.id, orientation: 0, width: longSide, height: -1)
        if let cached = PhotoThumbnailCache.image(key) {
            image = cached
            return
        }
        guard let decoded = await PhotoDecoder.decode(url, maxPixelSize: longSide), !Task.isCancelled else { return }
        PhotoThumbnailCache.store(decoded.image, for: key)
        image = decoded.image
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

#if os(iOS)
/// Place under .magHopAppearance() in the same module as MagHopDesignSystem.swift.
/// Scope selection, drafts and reading anchors to the current identity and window.
/// Supply a bounded page in arrival order, safe display text and stable message IDs.
@available(iOS 26, *)
struct MagHopPadWindow: View {
    struct Chat: Identifiable {
        let id: String // Full LXMF destination.
        let name, initials, preview, lastHeard: String
        let directLinkOpen: Bool
        let firstUnread: Message.ID?
        let messages: [Message]
        var personalStatus: MagHopContactNote? = nil
        var status: String { directLinkOpen ? "Connected" : lastHeard }
    }

    struct Message: Identifiable {
        let id: String
        let text, receipt: String
        let outgoing: Bool
    }

    enum Transport: String {
        case connected = "Connected", disconnected = "Disconnected"
        case connecting = "Connecting", reconnecting = "Reconnecting"

        var tint: Color {
            switch self {
            case .connected: MagHopStyle.connected
            case .disconnected: .secondary
            case .connecting, .reconnecting: .orange
            }
        }
    }

    /// The owner suppresses automatic checks shorter than 400 ms and supplies real counts.
    enum InboxActivity: Equatable {
        case idle, checking, receiving(completed: Int, total: Int, byteFraction: Double? = nil)

        /// Measured bytes for the active message. A count of 0 of 1 can still show progress.
        var progress: Double? {
            guard case let .receiving(completed, total, fraction) = self,
                  total > 0, (0..<total).contains(completed),
                  let fraction, (0.0...1.0).contains(fraction) else { return nil }
            return fraction
        }

        var counts: (completed: Int, total: Int)? {
            guard case let .receiving(completed, total, _) = self,
                  total > 0, (0...total).contains(completed) else { return nil }
            return (completed, total)
        }
    }

    let chats: [Chat]
    let transport: Transport
    @Binding var selection: Chat.ID?
    @Binding var drafts: [Chat.ID: String]
    @Binding var anchors: [Chat.ID: Message.ID]
    let draftError: String?
    let openSettings, openConnection, newChat, addContact, showCode: () -> Void
    let refresh: @MainActor @Sendable () async -> Void
    let attach, record: (Chat.ID) -> Void
    let reply, messageInfo: (Chat.ID, Message.ID) -> Void
    let enqueue: (Chat.ID, String) -> Bool
    var inboxActivity: InboxActivity = .idle
    var relayEnabled = true
    /// The owner announces a manual result once and clears this overlay after 2.6 seconds.
    var manualResult: String? = nil

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inspecting = false
    @State private var query = ""
    @State private var unreadOnly = false
    @State private var requestingCheck = false
    @ScaledMetric(relativeTo: .subheadline) private var statusSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 55
    private var selected: Chat? { chats.first { $0.id == selection } }
    private var colors: MagHopPalette { theme.palette(for: scheme) }
    private var pop: Bool { theme == .pop }
    private var target: CGFloat { MagHopStyle.minimumTarget }

    /// The selected conversation uses an opaque fill, independent of filters or material.
    private var selectedRow: Color {
        if pop { return scheme == .light ? colors.action : colors.outgoing }
        return scheme == .light ? colors.outgoing : Color(.sRGB, red: 34 / 255, green: 85 / 255, blue: 156 / 255)
    }

    var body: some View {
        GeometryReader { window in
            let split = window.size.width >= 780 && !typeSize.isAccessibilitySize
            let inline = split && window.size.width >= 1_100
            Group {
                if split {
                    HStack(spacing: 0) {
                        inbox.frame(width: min(322, window.size.width - 461))
                        Divider()
                        if let selected {
                            conversation(selected, compact: false)
                            if inline && inspecting {
                                Divider()
                                details(selected).frame(width: 300)
                            }
                        } else {
                            ContentUnavailableView("Select a chat", systemImage: "bubble.left.and.bubble.right")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                } else {
                    NavigationStack {
                        inbox.navigationDestination(item: $selection) { id in
                            if let chat = chats.first(where: { $0.id == id }) {
                                conversation(chat, compact: true).navigationBarTitleDisplayMode(.inline)
                            }
                        }
                    }
                }
            }
            .background(colors.canvas)
            .sheet(isPresented: Binding(
                get: { !inline && inspecting && selected != nil },
                set: { if !inline { inspecting = $0 } }
            )) {
                if let selected { details(selected).presentationDragIndicator(.visible) }
            }
        }
        .onChange(of: selection) { _, _ in inspecting = false }
        .onChange(of: selected?.id) { _, id in if id == nil { selection = nil } }
    }

    private var inbox: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Chats").font(.largeTitle.weight(pop ? .black : .bold))
                    .foregroundStyle(pop && scheme == .light ? colors.action : colors.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityActions {
                        if canCheck { Button("Refresh messages", action: startCheck) }
                    }
                Spacer()
                Button(action: openSettings) { symbol("gearshape", label: "Settings") }
                    .keyboardShortcut(",")
                Menu {
                    Button("New chat", systemImage: "square.and.pencil", action: newChat)
                        .keyboardShortcut("n")
                    Button("Add contact", systemImage: "person.badge.plus", action: addContact)
                    Divider()
                    Button("Show my code", systemImage: "qrcode", action: showCode)
                } label: {
                    symbol("plus", label: "New chat or add contact")
                        .foregroundStyle(pop ? Color.black : colors.actionText)
                        .background(pop ? (scheme == .dark ? colors.action : colors.outgoing) : colors.action, in: Circle())
                }
            }
            connectionButton
            TextField("Search chats", text: $query).textFieldStyle(.roundedBorder)
                .frame(minHeight: target).accessibilityLabel("Search chats")
            HStack(spacing: 4) {
                filterButton("All", unread: false)
                filterButton("Unread", unread: true)
                Spacer(minLength: 0)
                if relayEnabled { refreshButton }
            }
            List {
                ForEach(chats) { chat in
                    if (!unreadOnly || chat.firstUnread != nil) &&
                        (query.isEmpty || chat.name.localizedCaseInsensitiveContains(query)
                        || chat.id.localizedCaseInsensitiveContains(query)) {
                        let active = selection == chat.id
                        Button { selection = chat.id } label: {
                            HStack {
                                avatar(chat, size: pop ? 52 : 44)
                                VStack(alignment: .leading) {
                                    Text(chat.name).font(.headline).foregroundStyle(active ? Color.white : colors.ink)
                                    Text((chat.directLinkOpen ? "Connected · " : "") + chat.preview)
                                        .font(.subheadline).foregroundStyle(active ? Color.white : Color.secondary)
                                }
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(active ? selectedRow : Color.clear)
                        .accessibilityAddTraits(selection == chat.id ? .isSelected : [])
                    }
                }
            }
            .listStyle(.plain)
            .modifier(InboxPull(enabled: relayEnabled, request: startCheck))
            .overlay(alignment: .bottom) {
                if canCheck, activity == .idle, let manualResult {
                    Text(manualResult).font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .foregroundStyle(colors.canvas).background(colors.ink, in: Capsule())
                        .padding(.bottom, 10).allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private var canCheck: Bool { transport == .connected && relayEnabled }
    private var activity: InboxActivity { canCheck ? inboxActivity : .idle }

    /// Choose the shorter activity only if the full label cannot fit the rendered line.
    private var connectionButton: some View {
        let full: String
        let short: String
        if let counts = activity.counts {
            full = "Connected, receiving \(counts.completed) of \(counts.total)"
            short = "Receiving \(counts.completed) of \(counts.total)"
        } else if activity != .idle {
            full = "Connected, checking for messages…"
            short = "Checking for messages…"
        } else {
            full = transport.rawValue
            short = full
        }
        return Button(action: openConnection) {
            HStack(spacing: 6) {
                Circle().fill(transport.tint).frame(width: 7, height: 7)
                ViewThatFits(in: .horizontal) {
                    Text(full).fixedSize(horizontal: true, vertical: false)
                    Text(short)
                }
                .font(.system(size: statusSize, weight: .semibold)).lineLimit(1)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: full)
            }
            .frame(maxWidth: .infinity, minHeight: target, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(full)).accessibilityHint("Opens Connection")
        .accessibilityValue(Text(activity.progress.map { "Current transfer, \($0.formatted(.percent.precision(.fractionLength(0))))" } ?? ""))
    }

    /// A compact filter capsule keeps its full touch target beside Refresh.
    private func filterButton(_ title: LocalizedStringKey, unread: Bool) -> some View {
        let active = unreadOnly == unread
        return Button { unreadOnly = unread } label: {
            Text(title).font(.subheadline.weight(.semibold)).padding(.horizontal, 16)
                .frame(minHeight: 32)
                .foregroundStyle(active ? Color.white : colors.ink)
                .background(active ? selectedRow : colors.ink.opacity(0.06), in: Capsule())
                .frame(minHeight: target).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// Release the pull indicator immediately. Only the connection line reports the check.
    @MainActor private func startCheck() {
        guard canCheck, activity == .idle, !requestingCheck else { return }
        requestingCheck = true
        Task {
            defer { requestingCheck = false }
            await refresh()
        }
    }

    /// Keep the system pull gesture out of the list when offline delivery is off.
    private struct InboxPull: ViewModifier {
        let enabled: Bool
        let request: @MainActor @Sendable () -> Void

        /// Hand off immediately to the existing status button after a pull.
        func body(content: Content) -> some View {
            if enabled {
                content.refreshable { request() }
            } else {
                content
            }
        }
    }

    /// Keep a single accessible action as the refresh symbol becomes determinate.
    private var refreshButton: some View {
        Button(action: startCheck) {
            ZStack {
                if let fraction = activity.progress {
                    Circle().stroke(colors.accent.opacity(0.18), lineWidth: 2)
                    Circle().trim(from: 0, to: CGFloat(fraction))
                        .stroke(colors.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .frame(width: 17, height: 17)
            .frame(width: target, height: target).contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .accessibilityLabel("Check for messages")
        .keyboardShortcut("r", modifiers: .command).disabled(!canCheck)
    }

    /// Keep a generous touch target even when the visible symbol is small.
    private func symbol(_ name: String, label: LocalizedStringKey) -> some View {
        Image(systemName: name).frame(width: target, height: target)
            .contentShape(Rectangle()).accessibilityLabel(Text(label))
    }

    /// The caller supplies initials for a missing photo and link state independently of the server.
    private func avatar(_ chat: Chat, size: CGFloat) -> some View {
        Text(chat.initials).font(.system(size: size * 0.37, weight: .semibold))
            .frame(width: size, height: size)
            .foregroundStyle(colors.accent).background(colors.surface, in: Circle())
            .overlay(alignment: .bottomTrailing) {
                if chat.directLinkOpen {
                    Circle().fill(MagHopStyle.connected).frame(width: 9, height: 9)
                        .padding(2).background(colors.canvas, in: Circle())
                }
            }
            .accessibilityHidden(true)
    }

    /// The bound message ID survives a change of window width or a change of presentation.
    private func conversation(_ chat: Chat, compact: Bool) -> some View {
        let anchor = Binding<Message.ID?>(
            get: { anchors[chat.id] ?? chat.firstUnread },
            set: { if let id = $0 { anchors[chat.id] = id } }
        )
        return VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { inspecting.toggle() }
            } label: {
                HStack(spacing: 10) {
                    avatar(chat, size: 44)
                    VStack(alignment: .leading) {
                        Text(chat.name).font(.headline)
                        Text(chat.status).font(.subheadline)
                    }
                    Spacer()
                    Image(systemName: "info.circle")
                }
                .padding(.horizontal, 18).frame(minHeight: 60).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(pop ? Color.white : colors.ink)
            .background(pop ? AnyShapeStyle(scheme == .dark ? colors.canvas : colors.action) : AnyShapeStyle(.regularMaterial))
            .accessibilityLabel("\(chat.name), \(chat.directLinkOpen ? "direct link open" : chat.lastHeard)")
            .accessibilityHint("Shows contact details").keyboardShortcut("i")
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(chat.messages) { item in
                        VStack(spacing: 8) {
                            if item.id == chat.firstUnread {
                                Text("Unread messages").font(.footnote.weight(.semibold))
                                    .foregroundStyle(colors.accent).accessibilityAddTraits(.isHeader)
                            }
                            bubble(item, in: chat)
                        }
                        .id(item.id)
                    }
                }
                .scrollTargetLayout()
                .frame(maxWidth: 720)
                .padding(.horizontal, compact ? 16 : 20)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .scrollPosition(id: anchor, anchor: .top)
            .scrollDismissesKeyboard(.interactively)
            .id(chat.id)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) { composer(chat.id).frame(maxWidth: 760) }
    }

    /// Expose identical actions through touch, pointer and VoiceOver.
    private func bubble(_ item: Message, in chat: Chat) -> some View {
        let mine = item.outgoing
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 20, bottomLeadingRadius: mine ? 20 : 5,
            bottomTrailingRadius: mine ? 5 : 20, topTrailingRadius: 20
        )
        return VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            Text(item.text).foregroundStyle(mine ? colors.outgoingText : colors.ink)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(mine ? colors.outgoing : colors.incoming, in: shape)
                .overlay(shape.strokeBorder(mine ? Color.clear : colors.edge))
            Text(item.receipt).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 490, alignment: mine ? .trailing : .leading)
        .padding(mine ? .leading : .trailing, typeSize.isAccessibilitySize ? 12 : 44)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .contextMenu {
            Button("Reply", systemImage: "arrowshape.turn.up.left") { reply(chat.id, item.id) }
            Button("Message info", systemImage: "info.circle") { messageInfo(chat.id, item.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Reply") { reply(chat.id, item.id) }
        .accessibilityAction(named: "Message info") { messageInfo(chat.id, item.id) }
    }

    /// Return inserts a line break. Command-Return submits through the same gate as Send.
    private func composer(_ id: Chat.ID) -> some View {
        let draft = Binding(get: { drafts[id] ?? "" }, set: { drafts[id] = $0 })
        let empty = draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading) {
            HStack {
                Button { attach(id) } label: { symbol("paperclip", label: "Attach") }
                TextEditor(text: draft).frame(height: editorHeight)
                    .scrollContentBackground(.hidden).accessibilityLabel("Message")
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: 16))
                if empty {
                    Button { record(id) } label: { symbol("mic", label: "Record voice note") }
                } else {
                    Button {
                        if draftError == nil && enqueue(id, draft.wrappedValue) { drafts[id] = nil }
                    } label: {
                        symbol("arrow.up", label: "Send")
                            .foregroundStyle(colors.actionText).background(colors.action, in: Circle())
                    }
                    .disabled(draftError != nil).keyboardShortcut(.return, modifiers: .command)
                }
            }
            if let draftError { Text(draftError).font(.footnote).foregroundStyle(.red) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// Display the same details in the trailing pane or a sheet, keeping the address left to right.
    private func details(_ chat: Chat) -> some View {
        VStack {
            HStack {
                Text("Contact details").font(.headline)
                Spacer()
                Button { inspecting = false } label: { symbol("xmark", label: "Close details") }
            }
            .padding(.horizontal, 16)
            Form {
                VStack(spacing: 10) {
                    avatar(chat, size: 82).accessibilityHidden(true)
                    ContactStatusHeader(name: chat.name, note: chat.personalStatus, activity: chat.status)
                }
                .frame(maxWidth: .infinity)
                Section("LXMF address") {
                    Text(chat.id).font(.system(.body, design: .monospaced))
                        .environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
                }
            }
        }
    }
}
#endif

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

#if os(macOS)
import AppKit

private extension Color {
    /// Decode desktop-specific colors in the same sRGB space as the boards.
    init(macRGB rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

/// Add `extension MagHopPalette: MagHopMacRoles {}` inside MessengerUI.
/// Pass `theme.palette(for: scheme)` and `pop: theme == .pop` from the host.
/// Read the effective scheme in the window, including changes while following System.
protocol MagHopMacRoles {
    var canvas: Color { get }
    var surface: Color { get }
    var action: Color { get }
    var actionText: Color { get }
    var hairline: Color { get }
    var fill: Color { get }
    var unreadBadge: Color { get }
    var unreadBadgeText: Color { get }
    var ink: Color { get }
    var muted: Color { get }
    var header: Color { get }
    var headerText: Color { get }
    var chatsTitle: Color { get }
    var softAccent: Color { get }
    var accent: Color { get }
    var incoming: Color { get }
    var edge: Color { get }
    var outgoing: Color { get }
    var outgoingText: Color { get }
}

/// A native layout reference for a selected conversation with safe, display-ready text.
/// The host owns filtering, unread anchors, delivery, draft validation and attachments.
@available(macOS 26, *)
struct MagHopMacWindow: View {
    enum Transport: String {
        case connecting = "Connecting", connected = "Connected"
        case reconnecting = "Reconnecting", disconnected = "Disconnected"
    }

    /// The host suppresses short automatic checks for 400 ms and announces the result once.
    enum InboxSync: Equatable {
        case off, idle, checking
        // Count saved messages separately from the active file’s byte fraction.
        case receiving(Int, of: Int, byteFraction: Double? = nil)

        var progress: Double? {
            guard case let .receiving(count, of: total, byteFraction: fraction) = self,
                  total > 0, (0..<total).contains(count),
                  let fraction, (0.0...1.0).contains(fraction) else { return nil }
            return fraction
        }

        func status(for transport: Transport) -> String {
            guard transport == .connected else { return transport.rawValue }
            switch self {
            case .idle, .off: return transport.rawValue
            case let .receiving(count, of: total, byteFraction: _) where total > 0 && (0...total).contains(count):
                return "Connected, receiving \(count) of \(total)"
            case .checking, .receiving:
                return "Connected, checking for messages..."
            }
        }
    }

    struct Message: Identifiable {
        let id: String
        let text: String
        let outgoing: Bool
        let receipt: String
    }

    struct Chat: Identifiable {
        let id: String // Full LXMF address.
        let name, initials, preview, lastHeard: String
        let linkOpen: Bool
        let messages: [Message]
        var timestamp = ""
        var unread = 0
        var personalStatus: MagHopContactNote? = nil
        var status: String { linkOpen ? "Connected" : lastHeard }
    }

    let roles: any MagHopMacRoles
    let pop: Bool
    let transport: Transport
    let chats: [Chat]
    @Binding var selection: Chat.ID?
    @Binding var query: String
    @Binding var drafts: [Chat.ID: String]
    let draftError: String?
    let newChat: () -> Void
    let openConnection: () -> Void
    /// Stage the chosen files for this chat. The host validates, reads and sizes them before Send.
    let attach: (Chat.ID, [URL]) -> Void
    let record: (Chat.ID) -> Void
    let enqueue: (Chat.ID, String) -> Bool

    var inbox: InboxSync = .idle
    var checkForMessages: () -> Void = {}
    var announceNow: () -> Void = {}
    var findInChat: (Chat.ID) -> Void = { _ in }
    var showActions: (Chat.ID) -> Void = { _ in }
    var hasAttachment: (Chat.ID) -> Bool = { _ in false }
    @Environment(\.colorScheme) private var scheme
    @State private var visibility = NavigationSplitViewVisibility.all
    @State private var unreadOnly = false
    @State private var inspecting = false
    @ScaledMetric(relativeTo: .body) private var messageSize: CGFloat = 15
    private var selected: Chat? { chats.first { $0.id == selection } }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            sidebar.navigationSplitViewColumnWidth(min: 260, ideal: 310, max: 400)
        } detail: {
            Group {
                if let chat = selected {
                    conversation(chat)
                } else {
                    ContentUnavailableView("Select a chat", systemImage: "bubble.left.and.bubble.right")
                }
            }
            .frame(minWidth: 482, maxWidth: .infinity, maxHeight: .infinity)
            .background(roles.canvas)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                MacSidebarToggle(visibility: $visibility)
            }
        }
        .inspector(isPresented: $inspecting) {
            if let chat = selected {
                details(chat).inspectorColumnWidth(282)
            }
        }
        .onChange(of: selected?.id) { _, id in if id == nil { inspecting = false } }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Chats").font(.largeTitle.weight(pop ? .black : .bold))
                    .foregroundStyle(roles.chatsTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: newChat) {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: pop ? .bold : .semibold))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(pop ? Color(macRGB: 0x101114) : Color.white)
                        .background(pop ? Color(macRGB: 0xDDFF29) : roles.action, in: Circle())
                }
                .buttonStyle(.plain).keyboardShortcut("n")
                .accessibilityLabel("New chat").help("New chat")
            }
            .padding(.horizontal)
            MacChatsStatus(label: inbox.status(for: transport), dot: transportColor,
                           openConnection: openConnection, announceNow: announceNow,
                           connected: transport == .connected)
                .accessibilityValue(Text(transport == .connected ? inbox.progress.map { "Current transfer, \($0.formatted(.percent.precision(.fractionLength(0))))" } ?? "" : ""))
                .padding(.horizontal)
            HStack(spacing: 6) {
                ForEach([false, true], id: \.self) { unread in
                    MacFilterChip(label: unread ? "Unread" : "All", active: unreadOnly == unread,
                                  roles: roles, selectedFill: selectedFill) { unreadOnly = unread }
                }
                Spacer(minLength: 0)
                if inbox != .off {
                    // The host's Check for Messages command (⌘R) shares this action.
                    Button(action: checkForMessages) {
                        Group {
                            if transport == .connected, let progress = inbox.progress {
                                ZStack {
                                    Circle().stroke(roles.hairline, lineWidth: 2)
                                    Circle().trim(from: 0, to: CGFloat(progress))
                                        .stroke(roles.accent, lineWidth: 2)
                                        .rotationEffect(.degrees(-90))
                                }
                                .frame(width: 14, height: 14)
                            } else {
                                Image(systemName: "arrow.clockwise").foregroundStyle(roles.muted)
                            }
                        }
                        .frame(width: 28, height: 24).contentShape(Rectangle())
                        .accessibilityHidden(true)
                    }
                    .buttonStyle(.plain)
                    .disabled(transport != .connected)
                    .accessibilityLabel("Check for messages").help("Check for messages · ⌘R")
                }
            }
            .padding(.horizontal, 15)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chats.filter { !unreadOnly || $0.unread > 0 }) { chat in
                        MacChatRow(chat: chat, selected: selection == chat.id, pop: pop,
                                   roles: roles, selectedFill: selectedFill,
                                   portrait: avatar(chat, size: pop ? 40 : 36,
                                                    ring: selection == chat.id ? selectedFill : roles.surface)) {
                            selection = chat.id
                        }
                    }
                }
                .padding(.horizontal, 9)
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search chats")
        }
        .background(pop ? AnyShapeStyle(roles.surface) : AnyShapeStyle(.regularMaterial))
    }

    /// Match the status mark to the network state, retaining a separate text label.
    private var transportColor: Color {
        switch transport {
        case .connected: Color(macRGB: scheme == .dark ? 0x48DB96 : 0x087847)
        case .connecting, .reconnecting: Color(macRGB: scheme == .dark ? 0xFFC66B : 0x885100)
        case .disconnected: roles.muted
        }
    }

    /// The active Mac row, filter and Settings pane share one opaque desktop selection.
    var selectedFill: Color {
        let rgb: UInt32 = pop ? 0x0A32E5 : (scheme == .dark ? 0x22559C : 0x145BBC)
        return Color(macRGB: rgb)
    }

    /// Show the badge only for an open peer link, independently of server connectivity.
    private func avatar(_ chat: Chat, size: CGFloat, ring: Color? = nil) -> some View {
        Text(chat.initials).font(.system(size: size * 0.35, weight: .semibold))
            .frame(width: size, height: size)
            .foregroundStyle(roles.accent).background(roles.softAccent, in: Circle())
            .overlay(alignment: .bottomTrailing) {
                if chat.linkOpen {
                    Circle().fill(.green).frame(width: 8, height: 8).padding(2)
                        .background(ring ?? roles.surface, in: Circle())
                }
            }
            .accessibilityHidden(true)
    }

    /// Keep a full-width header. Wide windows center the readable column below it.
    private func conversation(_ chat: Chat) -> some View {
        VStack(spacing: 0) {
            MacChatHeaderBar(pop: pop, roles: roles, title: Button {
                inspecting.toggle()
            } label: {
                HStack(spacing: 11) {
                    avatar(chat, size: 38, ring: pop ? roles.header : roles.surface)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(chat.name).font(.system(size: 17, weight: pop ? .bold : .semibold))
                        Text(chat.status).font(.system(size: 12))
                    }
                    .lineLimit(1)
                }
            }.buttonStyle(.plain).help("Contact details"), tools: HStack(spacing: 4) {
                MacHeaderButton(label: "Find in conversation", symbol: "magnifyingglass") { findInChat(chat.id) }
                    .keyboardShortcut("f")
                MacHeaderButton(label: "Contact details", symbol: "info.circle") { inspecting.toggle() }
                    .accessibilityValue(inspecting ? "Shown" : "Hidden").keyboardShortcut("i")
                MacHeaderButton(label: "Conversation actions", symbol: "ellipsis") { showActions(chat.id) }
            })
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(chat.messages) { message in bubble(message) }
                }
                .padding(20).frame(maxWidth: 820).frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .id(chat.id)
            composer(chat.id).padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 21)
                .frame(maxWidth: 820)
        }
    }

    /// Preserve selectable message text and keep the receipt next to its message.
    private func bubble(_ message: Message) -> some View {
        let sent = message.outgoing
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: sent ? .trailing : .leading, spacing: 3) {
            Text(message.text).textSelection(.enabled).font(.system(size: messageSize))
                .foregroundStyle(sent ? roles.outgoingText : roles.ink)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(sent ? roles.outgoing : roles.incoming, in: shape)
                .overlay(shape.strokeBorder(sent ? Color.clear : roles.edge))
            Text(message.receipt).font(.caption).foregroundStyle(roles.muted)
        }
        .frame(maxWidth: 540, alignment: sent ? .trailing : .leading)
        .padding(sent ? .leading : .trailing, 48)
        .frame(maxWidth: .infinity, alignment: sent ? .trailing : .leading)
        .accessibilityElement(children: .combine)
    }

    /// Route every action to the represented address. Keep the draft if enqueue fails.
    private func composer(_ id: Chat.ID) -> some View {
        let draft = Binding(get: { drafts[id] ?? "" }, set: { drafts[id] = $0 })
        let empty = !hasAttachment(id) && draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let send = {
            if !empty && draftError == nil && enqueue(id, draft.wrappedValue) { drafts[id] = nil }
        }
        return VStack(alignment: .leading) {
            HStack(alignment: .bottom, spacing: 10) {
                Button(action: { chooseFiles(for: id) }) {
                    Image(systemName: "paperclip").frame(width: 39, height: 39)
                        .background(roles.surface, in: Circle()).overlay(Circle().strokeBorder(roles.hairline))
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .accessibilityLabel("Attach file")
                .accessibilityHint("Choose a file to review before sending.")
                .help("Attach File…").padding(.bottom, 2)
                HStack(alignment: .bottom, spacing: 6) {
                    MacComposerField(text: draft, send: send)
                        .id(id).frame(maxWidth: .infinity, minHeight: 34)
                        .overlay(alignment: .leading) {
                            if draft.wrappedValue.isEmpty {
                                Text("Message").font(.system(size: 15)).foregroundStyle(roles.muted)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    MacHeaderButton(label: "Insert emoji", symbol: "face.smiling") {
                        NSApp.orderFrontCharacterPalette(nil)
                    }
                    .foregroundStyle(roles.muted)
                    Button(action: { if empty { record(id) } else { send() } }) {
                        Image(systemName: empty ? "mic" : "arrow.up")
                            .frame(width: 34, height: 34)
                            .foregroundStyle(empty ? roles.accent : roles.actionText)
                            .background(empty ? roles.softAccent : roles.action, in: Circle())
                    }
                    .disabled(!empty && draftError != nil)
                    .help(empty ? "Record voice note" : "Send")
                    .accessibilityLabel(empty ? "Record voice note" : "Send")
                }
                .padding(.leading, 15).padding(.trailing, 5).padding(.vertical, 4)
                .frame(minHeight: 44)
                .background(roles.surface, in: RoundedRectangle(cornerRadius: 23))
                .overlay(RoundedRectangle(cornerRadius: 23).strokeBorder(roles.hairline))
            }
            .buttonStyle(.plain)
            if let draftError { Text(draftError).foregroundStyle(.red) }
        }
    }

    /// Use one window-modal system picker for all local files, including photos and audio.
    private func chooseFiles(for id: Chat.ID) {
        guard let window = NSApp.keyWindow, window.attachedSheet == nil else { return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = true
        picker.prompt = "Attach"
        picker.beginSheetModal(for: window) { response in
            guard response == .OK, !picker.urls.isEmpty else { return }
            attach(id, picker.urls)
        }
    }

    /// Keep a complete selectable address in the inspector, including at narrow widths.
    private func details(_ chat: Chat) -> some View {
        VStack(spacing: 0) {
            MacInspector(pop: pop) { inspecting = false }
            detailForm(chat)
        }
        .background(roles.surface)
    }

    private func detailForm(_ chat: Chat) -> some View {
        Form {
            VStack(spacing: 10) {
                avatar(chat, size: 82).accessibilityHidden(true)
                ContactStatusHeader(name: chat.name, note: chat.personalStatus, activity: chat.status)
            }
            .frame(maxWidth: .infinity)
            Section("LXMF address") {
                Text(chat.id).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }
}

/// Scope the specimens to the reference window. The app keeps its existing native types.
@available(macOS 26, *)
extension MagHopMacWindow {
    struct MacSidebarToggle: View {
        @Binding var visibility: NavigationSplitViewVisibility

        var body: some View {
            let hidden = visibility == .detailOnly
            Button {
                visibility = hidden ? .all : .detailOnly
            } label: {
                Image(systemName: "sidebar.leading").font(.system(size: 17)).frame(width: 32, height: 32)
            }
            .help(hidden ? "Show sidebar" : "Hide sidebar")
            .accessibilityLabel(hidden ? "Show sidebar" : "Hide sidebar")
            .keyboardShortcut("s", modifiers: [.control, .command])
        }
    }

    /// One stable button. The label is available on focus without speaking each increment.
    struct MacChatsStatus: View {
        let label: String
        let dot: Color
        let openConnection: () -> Void
        let announceNow: () -> Void
        let connected: Bool

        var body: some View {
            Button(action: openConnection) {
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    Text(label).font(.system(size: 12, weight: .semibold))
                        .monospacedDigit().lineLimit(1).truncationMode(.tail)
                }
                .frame(minHeight: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(label)).accessibilityHint("Opens Connection")
            .help(Text(label))
            .contextMenu {
                Button("Announce now", action: announceNow).disabled(!connected)
            }
        }
    }

    struct MacFilterChip: View {
        let label: String
        let active: Bool
        let roles: any MagHopMacRoles
        let selectedFill: Color
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Text(label).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 15).frame(minHeight: 24)
                    .foregroundStyle(active ? Color.white : roles.ink)
                    .background(active ? selectedFill : roles.fill, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    struct MacChatRow<Portrait: View>: View {
        let chat: Chat
        let selected, pop: Bool
        let roles: any MagHopMacRoles
        let selectedFill: Color
        let portrait: Portrait
        let select: () -> Void

        var body: some View {
            let secondary = selected ? Color(macRGB: 0xE3EAFF) : roles.muted
            Button(action: select) {
                HStack(spacing: 11) {
                    portrait
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(chat.name).font(.system(size: 14.5, weight: pop ? .bold : .semibold))
                            Spacer(minLength: 0)
                            Text(chat.timestamp).font(.system(size: 11.5)).monospacedDigit()
                                .foregroundStyle(secondary).layoutPriority(1)
                        }
                        HStack(spacing: 5) {
                            Text((chat.linkOpen ? "Connected · " : "") + chat.preview)
                                .font(.system(size: 13)).foregroundStyle(secondary)
                            if chat.unread > 0 {
                                Spacer(minLength: 0)
                                Text(String(chat.unread)).font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17)
                                    .foregroundStyle(roles.unreadBadgeText)
                                    .background(roles.unreadBadge, in: Capsule())
                                    .layoutPriority(1).accessibilityLabel("\(chat.unread) unread")
                            }
                        }
                    }
                    .lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 11)
                .frame(maxWidth: .infinity, minHeight: 63)
                .foregroundStyle(selected ? Color.white : roles.ink)
                .background(selected ? selectedFill : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    struct MacChatHeaderBar<Title: View, Tools: View>: View {
        let pop: Bool
        let roles: any MagHopMacRoles
        let title: Title
        let tools: Tools

        var body: some View {
            HStack(spacing: 12) {
                title
                Spacer(minLength: 0)
                tools.padding(.horizontal, pop ? 0 : 3).padding(.vertical, pop ? 0 : 2)
                    .foregroundStyle(pop ? roles.headerText : roles.accent)
                    .background(pop ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.thinMaterial), in: Capsule())
                    .fixedSize()
            }
            .padding(.horizontal, 20).frame(minHeight: 68)
            .foregroundStyle(roles.headerText)
            .background(pop ? AnyShapeStyle(roles.header) : AnyShapeStyle(.regularMaterial))
        }
    }

    struct MacHeaderButton: View {
        let label, symbol: String
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Image(systemName: symbol).font(.system(size: 17))
                    .frame(width: 34, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
        }
    }

    /// The inspector owns its title row and a separate scrolling content area.
    struct MacInspector: View {
        let pop: Bool
        let close: () -> Void

        var body: some View {
            HStack {
                Text("Contact details").font(.system(size: 16, weight: pop ? .bold : .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                MacHeaderButton(label: "Close contact details", symbol: "xmark", action: close)
            }
            .padding(.horizontal, 15).frame(minHeight: 60)
        }
    }

    struct MacSettingsPaneRow: View {
        let label, symbol: String
        let tint, selectedFill: Color
        let selected: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 15))
                        .frame(width: 23, height: 23).foregroundStyle(.white)
                        .background(tint, in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                    Text(label).font(.system(size: 13, weight: selected ? .semibold : .medium))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8).frame(minHeight: 36)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? selectedFill : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    /// AppKit supplies selection, undo and marked text. The app owns paste and attachment review.
    struct MacComposerField: NSViewRepresentable {
        @Binding var text: String
        let send: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        func makeNSView(context: Context) -> NSScrollView {
            let scroll = NSTextView.scrollableTextView()
            scroll.drawsBackground = false
            scroll.autohidesScrollers = true
            scroll.borderType = .noBorder
            if let editor = scroll.documentView as? NSTextView {
                editor.isRichText = false
                editor.allowsUndo = true
                editor.drawsBackground = false
                editor.font = .systemFont(ofSize: 15)
                editor.textContainerInset = NSSize(width: 0, height: 7)
                editor.textContainer?.lineFragmentPadding = 0
                editor.setAccessibilityLabel("Message")
                editor.delegate = context.coordinator
            }
            return scroll
        }

        func updateNSView(_ scroll: NSScrollView, context: Context) {
            context.coordinator.field = self
            if let editor = scroll.documentView as? NSTextView, !editor.hasMarkedText(), editor.string != text {
                editor.string = text
            }
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
            guard let editor = nsView.documentView as? NSTextView, let layout = editor.layoutManager,
                  let container = editor.textContainer else { return nil }
            let width = proposal.width ?? 280
            container.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
            layout.ensureLayout(for: container)
            let height = ceil(layout.usedRect(for: container).height) + 2 * editor.textContainerInset.height
            return CGSize(width: width, height: min(112, max(34, height)))
        }

        @MainActor
        final class Coordinator: NSObject, NSTextViewDelegate {
            var field: MacComposerField

            init(_ field: MacComposerField) { self.field = field }

            func textDidChange(_ notification: Notification) {
                guard let editor = notification.object as? NSTextView else { return }
                field.text = editor.string
            }

            func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
                guard commandSelector == #selector(NSResponder.insertNewline(_:)),
                      !textView.hasMarkedText(),
                      !NSEvent.modifierFlags.contains(.shift) else { return false }
                field.send()
                return true
            }
        }
    }
}
#endif

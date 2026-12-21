// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

#if os(macOS)
/// Add `extension MagHopPalette: MagHopMacRoles {}` inside MessengerUI.
/// Pass `theme.palette(for: scheme)` and `pop: theme == .pop` from the host.
/// Read the effective scheme in the window, including changes while following System.
protocol MagHopMacRoles {
    var canvas: Color { get }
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

        var color: Color {
            switch self {
            case .connected: .green
            case .connecting, .reconnecting: .orange
            case .disconnected: .secondary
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
    let attach: (Chat.ID) -> Void
    let record: (Chat.ID) -> Void
    let enqueue: (Chat.ID, String) -> Bool

    @State private var inspecting = false
    @ScaledMetric(relativeTo: .body) private var messageSize: CGFloat = 15
    private var selected: Chat? { chats.first { $0.id == selection } }

    var body: some View {
        NavigationSplitView {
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
                Button("New chat", systemImage: "plus", action: newChat)
                    .labelStyle(.iconOnly).keyboardShortcut("n").help("New chat")
            }
            .padding(.horizontal)
            Button(action: openConnection) {
                HStack(spacing: 6) {
                    Circle().fill(transport.color).frame(width: 8, height: 8)
                    Text(transport.rawValue)
                }
            }
            .buttonStyle(.plain).padding(.horizontal)
            .accessibilityLabel("Network, \(transport.rawValue)").help("Connection")
            List(chats, selection: $selection) { chat in
                HStack(spacing: 10) {
                    avatar(chat, size: pop ? 40 : 36)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(chat.name).fontWeight(pop ? .bold : .semibold)
                        Text((chat.linkOpen ? "Connected · " : "") + chat.preview)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            .listStyle(.sidebar).searchable(text: $query, placement: .sidebar, prompt: "Search chats")
        }
    }

    /// Show the badge only for an open peer link, independently of server connectivity.
    private func avatar(_ chat: Chat, size: CGFloat) -> some View {
        Text(chat.initials).font(.system(size: size * 0.35, weight: .semibold))
            .frame(width: size, height: size)
            .foregroundStyle(roles.accent).background(roles.softAccent, in: Circle())
            .overlay(alignment: .bottomTrailing) {
                if chat.linkOpen {
                    Circle().fill(.green).frame(width: 8, height: 8).padding(2)
                        .background(roles.canvas, in: Circle())
                }
            }
            .accessibilityHidden(true)
    }

    /// Keep a full-width header. Wide windows center the readable column below it.
    private func conversation(_ chat: Chat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                avatar(chat, size: 36)
                VStack(alignment: .leading) {
                    Text(chat.name).font(.headline).lineLimit(1)
                    Text(chat.status).font(.caption)
                }
                .accessibilityElement(children: .combine)
                Spacer()
                Button("Contact details", systemImage: "info.circle") { inspecting.toggle() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).help("Contact details")
                    .accessibilityValue(inspecting ? "Shown" : "Hidden")
            }
            .foregroundStyle(roles.headerText)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(pop ? AnyShapeStyle(roles.header) : AnyShapeStyle(.regularMaterial))
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(chat.messages) { message in bubble(message) }
                }
                .padding(20).frame(maxWidth: 820).frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .id(chat.id)
            composer(chat.id).padding(16).frame(maxWidth: 820)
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
        let empty = draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let send = {
            if !empty && draftError == nil && enqueue(id, draft.wrappedValue) { drafts[id] = nil }
        }
        return VStack(alignment: .leading) {
            HStack {
                Button("Attach", systemImage: "paperclip") { attach(id) }.help("Attach")
                TextField("Message", text: draft, axis: .vertical)
                    .lineLimit(1...6).textFieldStyle(.roundedBorder).onSubmit(send)
                if empty {
                    Button("Record voice note", systemImage: "mic") { record(id) }.help("Record voice note")
                } else {
                    Button("Send", systemImage: "arrow.up", action: send)
                        .disabled(draftError != nil).help("Send")
                }
            }
            .controlSize(.large).labelStyle(.iconOnly)
            if let draftError { Text(draftError).foregroundStyle(.red) }
        }
    }

    /// Keep a complete selectable address in the inspector, including at narrow widths.
    private func details(_ chat: Chat) -> some View {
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
#endif

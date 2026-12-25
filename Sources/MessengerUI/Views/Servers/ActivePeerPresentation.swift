// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Where Message and Contact details of an active peer lead. The owner of the navigation stack
/// sets it, since the lists appear in several stacks.
struct ActivePeerNavigation {
    /// Opens the conversation with an address. Nothing is sent.
    let openChat: (Data) -> Void
    /// Opens the details beside the conversation (the iPad and Mac inspector); nil pushes them
    /// on the current stack.
    var openDetails: ((Data) -> Void)?
    /// Opens New chat with the words of a search; nil pushes it on the current stack.
    var openNewChat: ((NewChatSearch) -> Void)?
}

/// Opens what an action of an active peer returned, called like a function.
struct FollowActivePeer {
    /// Opens the conversation or the details of an address.
    let open: (ActivePeerAction, Data) -> Void

    /// Follows `action` to the address it returned.
    func callAsFunction(_ action: ActivePeerAction, _ destination: Data) {
        open(action, destination)
    }
}

extension EnvironmentValues {
    /// Where the actions of the active peers lead; nil where no conversation can open.
    @Entry var activePeerNavigation: ActivePeerNavigation?
    /// Opens what an action returned, for the VoiceOver actions of the rows. Set by
    /// `activePeerChoice(_:focus:search:isSectionShown:)`.
    @Entry var followActivePeer: FollowActivePeer?
}

extension View {
    /// Shows the choice of an active peer over a screen with their list: a sheet on iPhone, a
    /// popover beside the row on iPad and Mac. It belongs to the screen and not to the row, so
    /// it stays when the row moves, expires, or leaves with the connection.
    ///
    /// - Parameters:
    ///   - peers: The choice of the screen's list.
    ///   - focus: The focus of the list, restored when the choice closes.
    ///   - search: The search of the list.
    ///   - isSectionShown: Whether the section of the list is on screen now.
    func activePeerChoice(
        _ peers: ActivePeerActionsModel, focus: ActivePeerListFocus, search: ActivePeerSearchModel,
        isSectionShown: @escaping () -> Bool = { true }
    ) -> some View {
        modifier(ActivePeerChoicePresentation(peers: peers, focus: focus, search: search, isSectionShown: isSectionShown))
    }
}

/// See `activePeerChoice(_:focus:search:isSectionShown:)`.
private struct ActivePeerChoicePresentation: ViewModifier {
    let peers: ActivePeerActionsModel
    let focus: ActivePeerListFocus
    let search: ActivePeerSearchModel
    let isSectionShown: () -> Bool

    @Environment(\.activePeerNavigation) private var navigation
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isDuo) private var isDuo
    @Environment(\.offersActivePeerPanes) private var offersPanes
    @Environment(\.activePeerSplit) private var split
    /// The contact whose details are pushed on this stack.
    @ViewState private var details: Data?
    /// The measured height of the choice.
    @ViewState private var contentHeight: CGFloat = 450
    /// Where the row was last seen, for a popover whose row left.
    @ViewState private var lastRow: CGRect?
    /// Whether the iPhone asks before unblocking.
    @ViewState private var asksUnblock = false

    /// The screen with the choice, the details it opens, and "Contact saved".
    func body(content: Content) -> some View {
        presentation(content.environment(\.followActivePeer, FollowActivePeer(open: follow)))
            .navigationDestination(item: $details) { destination in
                ContactDetailView(model: peers.contacts.messenger, destination: destination, onMessage: navigation?.openChat)
            }
            .modifier(ContactSavedNotice(peers: peers) { navigation?.openChat($0) })
            #if DEBUG
            .task { await ActivePeerScreenshot.requested?.play(peers, isServer: peers.server != nil) }
            #endif
            .onChange(of: peers.selection?.destination) { previous, current in
                if let previous, current == nil { restoreFocus(to: previous) }
            }
    }

    /// Whether the choice is open. Closing it from outside changes nothing.
    private var isPresented: Binding<Bool> {
        Binding(get: { peers.selection != nil }, set: { if !$0 { peers.close() } })
    }

    /// Whether the sheet of iPhone Duo is open. Opening the device moves the choice into its
    /// pane, which is no reason to close it.
    private var isSheetPresented: Binding<Bool> {
        Binding(get: { split == nil && peers.selection != nil }, set: { if !$0, split == nil { peers.close() } })
    }

    /// Whether the search of the list has the keyboard.
    private var isTyping: Bool { peers.selection == nil && focus.keyboard.wrappedValue == .field }

    /// The sheet on iPhone, the popover elsewhere. On iPhone Duo the choice has a pane beside
    /// the list or above the fold, and the sheet on one column.
    @ViewBuilder
    private func presentation(_ screen: some View) -> some View {
        if isDuo, offersPanes {
            sheet(isSheetPresented, over: ActivePeerSplitLayout(split: split, isTyping: isTyping) {
                screen
                if let split {
                    ActivePeerPane(peers: peers, split: split, search: search, follow: follow)
                        .opacity(split.raisesList(whileTyping: isTyping) ? 0 : 1)
                        .accessibilityHidden(split.raisesList(whileTyping: isTyping))
                }
            })
        } else {
            sheetOrPopover(screen)
        }
    }

    /// The choice in the sheet of iPhone.
    private func sheet(_ isPresented: Binding<Bool>, over screen: some View) -> some View {
        screen.sheet(isPresented: isPresented) {
            ActivePeerChoiceView(peers: peers, follow: follow) { contentHeight = $0 }
                .presentationDetents(
                    dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(min(contentHeight + 4, 700)), .large]
                )
                .presentationDragIndicator(.visible)
                .alert(ActivePeerText.unblockTitle(peers.title), isPresented: $asksUnblock) {
                    Button("Cancel", role: .cancel) { peers.stepBack() }
                    Button("Unblock") { Task { await unblockActivePeer(peers) } }
                } message: {
                    Text(verbatim: unblockMessage)
                }
                .onChange(of: peers.step, initial: true) { _, step in asksUnblock = step == .confirmUnblock }
        }
    }

    /// The sheet on iPhone, the popover elsewhere.
    @ViewBuilder
    private func sheetOrPopover(_ screen: some View) -> some View {
        if MagHopDevice.isPhone {
            sheet(isPresented, over: screen)
        } else {
            screen.overlayPreferenceValue(ActivePeerAnchors.self) { anchors in
                GeometryReader { proxy in
                    let center = CGRect(x: proxy.size.width / 2, y: proxy.size.height / 2, width: 1, height: 1)
                    let row = peers.selection.flatMap { anchors[$0.destination] }.map { proxy[$0] }
                    popover(over: row ?? lastRow ?? center)
                        .onChange(of: row) { _, row in
                            if let row { lastRow = row }
                        }
                }
            }
        }
    }

    /// The popover pointing at a rectangle of the screen. A compact iPad window turns it into a
    /// sheet by itself.
    private func popover(over row: CGRect) -> some View {
        let anchor = Color.clear.allowsHitTesting(false).accessibilityHidden(true)
        #if os(macOS)
        return anchor.popover(isPresented: isPresented, attachmentAnchor: .rect(.rect(row)), arrowEdge: .trailing) {
            popoverContent(width: 292)
        }
        #else
        return anchor.popover(isPresented: isPresented, attachmentAnchor: .rect(.rect(row))) {
            // The largest text needs the room to keep its words whole.
            popoverContent(width: dynamicTypeSize.isAccessibilitySize ? 460 : 310)
        }
        #endif
    }

    /// The choice at the popover's width.
    private func popoverContent(width: CGFloat) -> some View {
        let choice = ActivePeerChoiceView(peers: peers, follow: follow) { contentHeight = $0 }
        #if os(macOS)
        // The Mac's popover follows a fixed size only: with an ideal one it keeps its first height.
        return choice.frame(width: width, height: min(contentHeight, 620))
        #else
        return choice
            .frame(minWidth: width, idealWidth: width, idealHeight: contentHeight)
            .presentationDragIndicator(.visible)
        #endif
    }

    /// The body of the iPhone's Unblock alert, with the full address in lines of sixteen digits,
    /// or eight with the largest text: the system would break it with a hyphen that is not part
    /// of it.
    private var unblockMessage: String {
        let digits = Array(peers.shown.map { PeerPresentation.fullAddress($0.destination) } ?? "")
        let length = dynamicTypeSize.isAccessibilitySize ? 8 : 16
        let lines = stride(from: 0, to: digits.count, by: length).map { String(digits[$0..<min($0 + length, digits.count)]) }
        return "LXMF address\n\(lines.joined(separator: "\n"))\n\n\(ActivePeerText.unblockMessage)"
    }

    /// Opens the conversation, or the details beside it or on this stack.
    private func follow(_ action: ActivePeerAction, _ destination: Data) {
        if action != .contactDetails {
            navigation?.openChat(destination)
        } else if let openDetails = navigation?.openDetails {
            openDetails(destination)
        } else {
            details = destination
        }
    }

    /// Gives the focus back to the same address, or to the field or the heading when it is gone.
    private func restoreFocus(to destination: Data) {
        let target = search.results(now: Date()).focus(afterChoiceOf: destination, isSectionShown: isSectionShown())
        switch target {
        case .row where !MagHopDevice.isPhone || split != nil: focus.keyboard.wrappedValue = target
        // Only a search that is going on brings its keyboard back.
        case .field where search.isEditing: focus.keyboard.wrappedValue = target
        default: break
        }
        Task { @MainActor in
            // After the panel's own dismissal, which moves the focus too.
            try? await Task.sleep(for: .milliseconds(600))
            focus.voiceOver.wrappedValue = target
        }
    }
}

/// "Contact saved" with Message, for a few seconds in the title area, clear of the rows and the
/// buttons (`mvp-apAdded`, `peer-added`).
private struct ContactSavedNotice: ViewModifier {
    let peers: ActivePeerActionsModel
    let openChat: (Data) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.activePeerSplit) private var split

    /// The screen with the notice.
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .overlay(alignment: .top) { notice.padding(.top, 8) }
            .task(id: peers.savedContact) { await expire() }
        #else
        content
            .toolbar {
                if peers.savedContact != nil, !dynamicTypeSize.isAccessibilitySize, split == nil {
                    ToolbarItem(placement: .principal) { notice }
                        .sharedBackgroundVisibility(.hidden)
                }
            }
            .overlay(alignment: .top) {
                // The bar has no room for the largest text.
                if dynamicTypeSize.isAccessibilitySize, split == nil { notice.padding(.horizontal, 12) }
            }
            .overlay(alignment: .bottomLeading) {
                // On iPhone Duo at the end of the list, clear of the card.
                if let split {
                    notice
                        .padding(12)
                        .frame(maxWidth: listWidth(split))
                }
            }
            .task(id: peers.savedContact) { await expire() }
        #endif
    }

    /// The width of the list that the notice belongs to.
    private func listWidth(_ split: ActivePeerSplit) -> CGFloat {
        if case .columns(let listWidth, _) = split { return listWidth }
        return .infinity
    }

    /// The capsule: a surface with a hairline on iPhone, the ink with a filled Message on iPad
    /// and Mac.
    @ViewBuilder
    private var notice: some View {
        if peers.savedContact != nil {
            // The largest text needs a line for each.
            let isLarge = dynamicTypeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 14))
            layout {
                Text("Contact saved")
                    .fontWeight(.semibold)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: !isLarge, vertical: true)
                Button("Message") {
                    if let destination = peers.messageSavedContact() { openChat(destination) }
                }
                .buttonStyle(ContactSavedMessageStyle())
            }
            .font(isLarge ? .subheadline : .system(size: MagHopDevice.isPhone ? 15 : 14))
            .padding(.vertical, isLarge ? 10 : 0)
            .modifier(ContactSavedSurface())
        }
    }

    /// Takes the notice away after a while; with VoiceOver it stays until another choice opens.
    private func expire() async {
        guard peers.savedContact != nil, !voiceOver else { return }
        try? await Task.sleep(for: .milliseconds(4_200))
        guard !Task.isCancelled else { return }
        peers.dismissSavedContact()
    }
}

/// Message on "Contact saved": a text action on iPhone, a filled capsule elsewhere.
private struct ContactSavedMessageStyle: ButtonStyle {
    /// The label, on its capsule where it has one.
    func makeBody(configuration: Configuration) -> some View {
        let isPhone = MagHopDevice.isPhone
        return configuration.label
            .fontWeight(.semibold)
            .fixedSize()
            .foregroundStyle(isPhone ? MagHopThemedStyle.accent : MagHopThemedStyle.actionText)
            .padding(.horizontal, isPhone ? 4 : 12)
            .frame(minHeight: isPhone ? 44 : 34)
            .background {
                if !isPhone { Capsule().fill(MagHopThemedStyle.action) }
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

/// The capsule under "Contact saved".
private struct ContactSavedSurface: ViewModifier {
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The content on the capsule, or on a rounded box when it takes several lines.
    func body(content: Content) -> some View {
        let shape = dynamicTypeSize.isAccessibilitySize
            ? AnyShape(RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)) : AnyShape(Capsule())
        if MagHopDevice.isPhone {
            content
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .background(MagHopSurface.group, in: shape)
                .overlay { shape.stroke(MagHopThemedStyle.groupStroke, lineWidth: 1) }
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        } else {
            let palette = theme.palette(for: scheme)
            content
                .foregroundStyle(palette.canvas)
                .padding(.leading, 16)
                .padding([.vertical, .trailing], 5)
                .background(palette.ink, in: shape)
                .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
        }
    }
}

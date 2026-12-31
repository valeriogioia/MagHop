// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Contact details (`mvp-person` known contact and unheard address, `mvp-save` saved contact,
/// `mvp-access` large type, `mvp-contact-links-*` and `mvp-contact-routes-*`): the full name with
/// the open-link badge, the complete personal status directly below the name when there is one
/// (`mvp-status-contacts-*`), the link or last-heard status (led by the status source), the
/// copyable full address, the network
/// activity (exact last heard time, last announce with its hops), the cached delivery path, and
/// the signature status of the latest received message. Under the name, Shared in chat opens the
/// photos, files, voice notes and links of the conversation (`mvp-shared-chat-*`); a blocked
/// contact's details leave it out.
///
/// Unknown values are explicit ("Not heard yet", "None recorded", "Unknown", "No received
/// messages"); zero hops is a known value. The signature status describes the latest received
/// message only. The delivery path is read from the engine's path table: opening the details
/// never requests a path or opens a link.
struct ContactDetailView: View {
    /// The app model.
    let model: MessengerModel
    /// The destination shown.
    let destination: Data
    /// Opens the conversation with the destination; nil hides the Message button (for example
    /// when the details were opened from that conversation).
    var onMessage: ((Data) -> Void)?
    /// View chat history of a blocked contact: opens the read-only conversation; nil hides it.
    var openHistory: ((Data) -> Void)?
    /// Manage blocked contacts, from a blocked contact's details in the iPad contact pane:
    /// opens the Blocked contacts list; nil hides the link.
    var openBlockedContacts: (() -> Void)?
    /// Whether the details were opened from Contacts, where everybody is saved: no "Saved contact",
    /// and a blocked contact offers only Unblock (`mvp-contacts*`, `contacts-*`).
    var isFromContacts = false
    /// Removes the contact and goes back to the list of Contacts; false when the change could not
    /// be saved. Nil elsewhere, where the details stay open.
    var removeFromList: ((Data) -> Bool)?
    /// Opens Share contact for the contact; nil hides it.
    var share: ((Data) -> Void)?

    private let contacts: ContactsModel
    /// The Block or Unblock confirmation (RM-064).
    @ViewState private var safetyRequest: SafetyRequest?
    /// The report being composed.
    @ViewState private var reportStart: ReportStart?
    /// The question before the contact is removed.
    @ViewState private var removal: ContactRemovalQuestion?
    /// The confirmation of a removal after which the details stay open.
    @ViewState private var notice: ContactNotice?
    /// VoiceOver on the name, where it goes when the row that removed the contact has gone.
    @AccessibilityFocusState private var isNameSpoken: Bool
    /// The cached path, read when the details appear, whenever the contact is heard again, and
    /// every 30 seconds; nil until read.
    @ViewState private var path: DeliveryPathLookup?
    /// The active theme, for the weight of the name.
    @Environment(\.magHopTheme) private var theme
    /// In the Mac inspector: an 82 pt portrait, a 21 pt name and one network panel.
    @Environment(\.isMacInspector) private var isMacInspector
    /// Whether the details are in the iPad inspector or contact sheet, with compact rows.
    @Environment(\.isContactPane) private var isPane
    /// How the details share the opened iPhone Duo with the list of Contacts.
    @Environment(\.activePeerSplit) private var split
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates the details of a destination, known or not.
    init(
        model: MessengerModel,
        destination: Data,
        onMessage: ((Data) -> Void)? = nil,
        openHistory: ((Data) -> Void)? = nil,
        openBlockedContacts: (() -> Void)? = nil,
        isFromContacts: Bool = false,
        removeFromList: ((Data) -> Bool)? = nil,
        share: ((Data) -> Void)? = nil
    ) {
        self.model = model
        self.destination = destination
        self.onMessage = onMessage
        self.openHistory = openHistory
        self.openBlockedContacts = openBlockedContacts
        self.isFromContacts = isFromContacts
        self.removeFromList = removeFromList
        self.share = share
        contacts = ContactsModel.shared(for: model)
    }

    /// The details, refreshed every 30 seconds for the delivery path.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let detail = contacts.detail(for: destination)
            if isFromContacts, let split {
                splitContent(detail: detail, now: context.date, split: split)
            } else if detail.isBlocked, isFromContacts {
                blockedContactContent(detail: detail)
            } else if detail.isBlocked {
                blockedContent(detail: detail)
            } else {
                content(detail: detail, now: context.date)
            }
        }
        .safetyPresentations(model: model, request: $safetyRequest, report: $reportStart)
        .contactRemoval($removal, remove: remove)
        .contactNotice($notice)
        .task(id: PathRefreshKey(
            destination: destination,
            evidence: model.lastPathEvidence(destination),
            lookup: DeliveryPathFinder.shared(for: model).lookup(for: destination),
            isLinkOpen: model.isDirectLinkOpen(destination)
        )) {
            // A local read of the path table, never a path request.
            while !Task.isCancelled {
                path = await model.deliveryPath(to: destination)
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// What restarts the path reads: the destination, and the newest announce or other
    /// observation of it, so a fresh announce never sits next to a stale path.
    private struct PathRefreshKey: Equatable {
        let destination: Data
        let evidence: Date?
        /// A Find a new path of the Delivery path screen, so a found path refreshes the row.
        let lookup: DeliveryPathFinder.Lookup?
        /// The direct link opening or closing, for the hops of the Delivery path row.
        let isLinkOpen: Bool
    }

    /// Removes the contact. From Contacts the list comes back; elsewhere the details stay open and
    /// show the public name or the address.
    private func remove(_ destination: Data) -> Bool {
        if let removeFromList { return removeFromList(destination) }
        let done = contacts.removalQuestion(for: destination)?.done
        guard contacts.remove(destination) else { return false }
        notice = done.map { ContactNotice(text: $0) }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            isNameSpoken = true
        }
        return true
    }

    /// Share contact and Remove from Contacts, for a saved contact. A blocked one is not shared.
    @ViewBuilder
    private func savedActions(_ detail: ContactDetail) -> some View {
        if detail.isSaved {
            let canShare = contacts.shareOffer(for: destination) != nil
            SavedContactActions(
                name: detail.title, style: isPane && !isFromContacts ? .muted : .standard,
                share: canShare ? share.map { share in
                    {
                        guard contacts.shareOffer(for: destination) != nil else { return notice = .notShareable }
                        share(destination)
                    }
                } : nil
            ) { removal = contacts.removalQuestion(for: destination) }
        }
    }

    /// The screen for a detail at a given time.
    private func content(detail: ContactDetail, now: Date) -> some View {
        ContactScreen(title: nil, barTitle: isContactsSheet ? SavedContactText.details : detail.title, isInContacts: isContactsSheet) {
            // VoiceOver reads the name, the personal status, its source, then the reachability.
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                // The status is resolved by the full destination, never by the name.
                header(detail, status: model.personalStatus(for: destination, at: now))
                // Photos, files, voice notes and links of this chat; omitted when blocked.
                if !isFromContacts {
                    SharedInChatEntry(model: model, destination: destination)
                }
            }
            .accessibilityElement(children: .contain)
            if let announced = detail.announcedNameIfDifferent {
                if isContactsSheet {
                    RowGroup(style: .muted) {
                        paneRow(title: "Announced name", value: announced)
                            .accessibilityValue(announced)
                    }
                } else {
                    ContactSection(title: "Announced name") {
                        RowGroup(style: isPane ? .muted : .standard) {
                            ContactRow(title: announced, showsChevron: false) {
                                EmptyView()
                            }
                        }
                    }
                }
            }
            if isFromContacts, !isPane {
                SharedInChatEntry(model: model, destination: destination)
            }
            ContactSection(title: "LXMF address") {
                AddressCopyCard(address: destination)
            }
            if isContactsSheet {
                messageButton
                    .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
                    .frame(maxWidth: .infinity)
                SharedInChatEntry(model: model, destination: destination)
            }
            if isMacInspector {
                // The Mac inspector groups the network rows in one panel (UI review, 05).
                ContactSection(title: "Network") {
                    RowGroup {
                        lastHeardRow
                        ContactRowDivider()
                        lastAnnounceRow(detail)
                        ContactRowDivider()
                        deliveryPathRow
                        ContactRowDivider()
                        signatureRow(detail)
                    }
                }
                ContactSection(title: "Offline delivery") {
                    let support = model.receiptSupport(of: destination)
                    RowGroup {
                        VStack(alignment: .leading, spacing: 0) {
                            ContactRow(systemImage: "tray", title: "Delivery receipts", subtitle: support.text, showsChevron: false)
                            Text(support.detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, 56)
                                .padding(.trailing, 16)
                                .padding(.bottom, 14)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } else if isPane {
                paneNetwork(detail: detail, now: now)
            } else {
                phoneNetwork(detail: detail)
                    .startsBelowFold()
            }
            savedActions(detail)
            if isPane {
                // The board's inspector has no Notifications section: Mute notifications stays
                // in the conversation's More menu and in the Chats row's swipe and context menu.
                paneActions(name: detail.title)
            } else {
                ContactSection(title: "Notifications") {
                    RowGroup {
                        muteToggle
                    }
                }
                safetySection(isBlocked: false, name: detail.title)
            }
        } footer: {
            if let onMessage, !isContactsSheet {
                MagHopPrimaryButton(title: "Message") {
                    onMessage(contacts.startConversation(with: destination))
                }
            }
        }
    }

    // MARK: - From Contacts

    /// Whether the details are in the iPad's sheet of Contacts.
    private var isContactsSheet: Bool { isFromContacts && isPane }

    /// Message with its symbol, for iPad and the pane of iPhone Duo.
    @ViewBuilder
    private var messageButton: some View {
        if let onMessage {
            Button {
                onMessage(contacts.startConversation(with: destination))
            } label: {
                Label("Message", systemImage: "text.bubble")
            }
            .buttonStyle(ActivePeerCommandStyle(isMain: true))
        }
    }

    /// Unblock…, which asks first.
    private func unblockButton(name: String) -> some View {
        Button("Unblock…") { safetyRequest = .unblock(destination) }
            .accessibilityLabel("Unblock \(name)")
    }

    /// A blocked contact from Contacts on iPhone and iPad (`mvp-contacts`, `contacts-blocked`):
    /// initials, name, address and Unblock…, and nothing that person shares.
    private func blockedContactContent(detail: ContactDetail) -> some View {
        ContactScreen(title: nil, barTitle: isPane ? SavedContactText.details : detail.title, isInContacts: isPane) {
            VStack(spacing: 10) {
                PeerAvatar(peer: StoredPeer(destination: destination, displayName: detail.name), size: avatarSize)
                Text(detail.title)
                    .font(nameFont)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if isPane {
                    Text("You’ve blocked this contact.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Label("Blocked", systemImage: "nosign")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            // The short page stands in the middle of the iPad's sheet.
            .padding(.top, isPane && !dynamicTypeSize.isAccessibilitySize ? 140 : 8)
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 10) {
                ContactSection(title: "LXMF address") {
                    AddressCopyCard(address: destination)
                }
                if !isPane {
                    Text("You won’t receive messages or calls from this address while it’s blocked.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if isPane {
                unblockButton(name: detail.title)
                    .buttonStyle(ActivePeerCommandStyle(isMain: false))
                    .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
                    .frame(maxWidth: .infinity)
            } else {
                Button { safetyRequest = .unblock(destination) } label: { QuietButtonLabel(title: "Unblock…") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Unblock \(detail.title)")
            }
            savedActions(detail)
        }
    }

    /// The details beside the list of Contacts on the opened iPhone Duo, or above the fold with
    /// the person beside the address (`contacts-open`, `contacts-seated`). The network and safety
    /// rows of the other screens follow below.
    private func splitContent(detail: ContactDetail, now: Date, split: ActivePeerSplit) -> some View {
        let isWide = split.isSeated && !dynamicTypeSize.isAccessibilitySize
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .center, spacing: 24)) : AnyLayout(VStackLayout(spacing: 22))
        return ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                layout {
                    splitPerson(detail, now: now)
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 16) {
                        SplitAddressRow(destination: destination)
                            .id(destination)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 16)
                            .rowGroupBackground(.standard)
                        if detail.isBlocked {
                            unblockButton(name: detail.title)
                                .buttonStyle(ActivePeerCommandStyle(isMain: false))
                        } else {
                            messageButton
                            if model.overallPhase != .connected {
                                Label(ActivePeerText.waiting, systemImage: "clock")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        savedActions(detail)
                            .padding(.top, 8)
                    }
                    .frame(maxWidth: isWide ? .infinity : 348)
                }
                .padding(.vertical, split.isSeated ? 24 : 0)
                .padding(.bottom, detail.isBlocked ? 0 : 14)
                if !detail.isBlocked {
                    if let announced = detail.announcedNameIfDifferent {
                        ContactSection(title: "Announced name") {
                            RowGroup { ContactRow(title: announced, showsChevron: false) { EmptyView() } }
                        }
                    }
                    SharedInChatEntry(model: model, destination: destination)
                    phoneNetwork(detail: detail)
                    ContactSection(title: "Notifications") { RowGroup { muteToggle } }
                    safetySection(isBlocked: false, name: detail.title)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// The person in the pane of iPhone Duo: the photo, the name, the status and the
    /// reachability, or the initials and "Blocked".
    private func splitPerson(_ detail: ContactDetail, now: Date) -> some View {
        let peer = StoredPeer(destination: destination, displayName: detail.name)
        let status = detail.isBlocked ? nil : model.personalStatus(for: destination, at: now)
        return VStack(spacing: 8) {
            if detail.isBlocked {
                PeerAvatar(peer: peer, size: 84)
            } else {
                LinkedPeerAvatar(peer: peer, size: 84, isLinkOpen: model.isDirectLinkOpen(destination))
            }
            Text(detail.title)
                .font(.title.weight(theme.titleWeight))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)
            if let status {
                Text(verbatim: status.isolatedText)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(verbatim: status.noteAccessibilityLabel))
            }
            if detail.isBlocked {
                Text("Blocked").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ContactStatusText(model: model, destination: destination, font: .subheadline, source: status)
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
    }

    /// Network activity, Delivery path, Latest received message and Offline delivery as
    /// two-line rows, on iPhone and wherever the details fill a screen.
    @ViewBuilder
    private func phoneNetwork(detail: ContactDetail) -> some View {
        ContactSection(title: "Network activity") {
            RowGroup {
                valueRow(systemImage: "clock", title: "Last heard", value: ContactNetworkText.lastHeard(model.lastHeard(destination)))
                ContactRowDivider()
                valueRow(
                    systemImage: "antenna.radiowaves.left.and.right",
                    title: "Last announce",
                    value: ContactNetworkText.lastAnnounce(detail.lastHeard, hops: detail.hops)
                )
            }
        }
        ContactSection(title: "Delivery path") {
            RowGroup {
                let presentation = DeliveryPathPresentation(
                    lookup: path, relayAvailable: model.usableRelay != nil, usesRelays: model.usesRelays, isLinkOpen: model.isDirectLinkOpen(destination)
                )
                // Opens the passive Delivery path screen (RM-082); nothing is sent.
                NavigationLink(value: MainRoute.deliveryPath(destination)) {
                    ContactRow(
                        systemImage: "point.3.connected.trianglepath.dotted",
                        title: presentation.title,
                        subtitle: presentation.detail
                    )
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens the delivery path")
            }
        }
        ContactSection(title: "Latest received message") {
            RowGroup {
                valueRow(
                    systemImage: signatureSymbol(detail.latestSignature),
                    title: "Signature",
                    value: detail.latestSignature.text
                )
            }
        }
        ContactSection(title: "Offline delivery") {
            let support = model.receiptSupport(of: destination)
            RowGroup {
                VStack(alignment: .leading, spacing: 0) {
                    ContactRow(systemImage: "tray", title: "Delivery receipts", subtitle: support.text, showsChevron: false)
                    Text(support.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 56)
                        .padding(.trailing, 16)
                        .padding(.bottom, 14)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The iPad inspector's and contact sheet's compact rows (`.ins-data` on the iPad boards):
    /// Network with Last announce, Delivery path and Signature, then Offline delivery with
    /// Receipts, each a label with its short value, in muted groups. VoiceOver reads the full
    /// values.
    @ViewBuilder
    private func paneNetwork(detail: ContactDetail, now: Date) -> some View {
        ContactSection(title: "Network") {
            RowGroup(style: .muted) {
                paneRow(
                    title: "Last announce",
                    value: ContactNetworkText.compactAnnounce(detail.lastHeard, now: now)
                )
                .accessibilityValue(ContactNetworkText.lastAnnounce(detail.lastHeard, hops: detail.hops))
                ContactRowDivider()
                let presentation = DeliveryPathPresentation(
                    lookup: path, relayAvailable: model.usableRelay != nil, usesRelays: model.usesRelays, isLinkOpen: model.isDirectLinkOpen(destination)
                )
                // Opens the passive Delivery path screen (RM-082); nothing is sent.
                NavigationLink(value: MainRoute.deliveryPath(destination)) {
                    paneRow(title: "Delivery path", value: presentation.compactValue, showsChevron: true)
                }
                .buttonStyle(.plain)
                .accessibilityValue([presentation.title, presentation.detail].compactMap { $0 }.joined(separator: ", "))
                .accessibilityHint("Opens the delivery path")
                ContactRowDivider()
                paneRow(title: "Signature", value: detail.latestSignature.compactText)
                    .accessibilityValue(detail.latestSignature.text)
            }
        }
        ContactSection(title: "Offline delivery") {
            let support = model.receiptSupport(of: destination)
            RowGroup(style: .muted) {
                paneRow(title: "Receipts", value: support.text)
                    .accessibilityHint(support.detail)
            }
        }
    }

    /// One compact row of the contact pane: the label leading and its value trailing in
    /// semibold, with a chevron when it navigates; the value wraps rather than truncates.
    private func paneRow(title: String, value: String, showsChevron: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(value)
                .fontWeight(.semibold)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget + 2, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    /// Blocked contact details (`blDetail`): the name with the Blocked label (plain text in the
    /// iPad contact pane), the address, View chat history (read only) and Unblock and Report. The
    /// profile photo, the personal status and the reachability cues are left out.
    ///
    /// In the iPad contact pane, where the read-only conversation is already beside or behind
    /// it, the address is followed only by Manage blocked contacts, as on the iPad boards.
    private func blockedContent(detail: ContactDetail) -> some View {
        ContactScreen(title: nil, barTitle: detail.title) {
            VStack(spacing: 10) {
                PeerAvatar(peer: StoredPeer(destination: destination, displayName: detail.name), size: avatarSize)
                Text(detail.title)
                    .font(nameFont)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if isPane {
                    // The pane's plain status line under the name (`.ins-top p` on the iPad
                    // boards), in the place of the reachability.
                    Text("Blocked")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.top, -6)
                } else {
                    BlockedLabel(outlined: true)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            ContactSection(title: "LXMF address") {
                AddressCopyCard(address: destination)
            }
            if isPane {
                if let openBlockedContacts {
                    manageBlockedLink(action: openBlockedContacts)
                }
                savedActions(detail)
            } else {
                blockedActions(detail)
                    .startsBelowFold()
            }
        }
    }

    /// View chat history, Remove from Contacts and Safety under a blocked contact's address, on full
    /// screens.
    @ViewBuilder
    private func blockedActions(_ detail: ContactDetail) -> some View {
        if let openHistory, !model.messages(with: destination).isEmpty {
            ContactSection(title: "Conversation") {
                RowGroup {
                    Button {
                        openHistory(destination)
                    } label: {
                        ContactRow(systemImage: "bubble.left", title: "View chat history", subtitle: "Read only")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        savedActions(detail)
        safetySection(isBlocked: true, name: detail.title)
    }

    /// Manage blocked contacts in the iPad pane (`.mh-btn.link` on the iPad boards): a leading
    /// text link in the accent color, at least 44 pt tall.
    private func manageBlockedLink(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Manage blocked contacts")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(MagHopThemedStyle.accent)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .frame(minHeight: MagHopStyle.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, -8)
        .accessibilityHint("Opens Blocked contacts")
    }

    /// Mute notifications for this conversation: on means until unmuted.
    private var muteToggle: some View {
        Toggle(isOn: Binding(
            get: { model.isMuted(destination) },
            set: { MuteActions.setMuted($0, for: destination, name: model.titleName(destination), model: model) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Mute notifications")
                    .font(.body.weight(.semibold))
                if let muted = MuteActions.mutedText(model, destination: destination) {
                    Text(muted)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .magHopSwitch()
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
    }

    /// Safety: Block (destructive) or Unblock, and Report (`blContact`, `blDetail`).
    private func safetySection(isBlocked: Bool, name: String) -> some View {
        ContactSection(title: "Safety") {
            RowGroup {
                Button {
                    safetyRequest = isBlocked ? .unblock(destination) : .block(destination)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "nosign")
                            .font(.title3)
                            .foregroundStyle(isBlocked ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(MagHopTone.badText))
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        Text(isBlocked ? "Unblock" : "Block")
                            .font(.headline)
                            .foregroundStyle(isBlocked ? AnyShapeStyle(.primary) : AnyShapeStyle(MagHopTone.badText))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget + 12, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isBlocked ? "Unblock \(name)" : "Block \(name)")
                ContactRowDivider()
                Button {
                    reportStart = ReportStart(destination: destination)
                } label: {
                    ContactRow(systemImage: "flag", title: "Report", showsChevron: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Report \(name)")
            }
        }
    }

    /// The iPad pane's actions (`.ins-actions` on the iPad boards): Block contact in red and
    /// Report contact in one untitled muted group, set apart from the rows above, each a plain
    /// row with its symbol. They open the same confirmation and report flow as on iPhone.
    private func paneActions(name: String) -> some View {
        RowGroup(style: .muted) {
            paneActionRow(systemImage: "nosign", title: "Block contact", isDestructive: true) {
                safetyRequest = .block(destination)
            }
            .accessibilityLabel("Block \(name)")
            paneActionRow(systemImage: "checkmark.shield", title: "Report contact", isDestructive: false) {
                reportStart = ReportStart(destination: destination)
            }
            .accessibilityLabel("Report \(name)")
        }
        .padding(.top, 6)
    }

    /// One action row of the iPad pane: the symbol and the title, red when destructive.
    private func paneActionRow(systemImage: String, title: String, isDestructive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.body)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isDestructive ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(.primary))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The avatar, the full name (wrapping), the complete personal status when there is one, the
    /// status source with the reachability, and the saved state. A removed or expired status
    /// leaves no note, source or spacing.
    private func header(_ detail: ContactDetail, status: PeerPersonalStatus?) -> some View {
        VStack(spacing: 10) {
            LinkedPeerAvatar(
                peer: StoredPeer(destination: destination, displayName: detail.name),
                size: avatarSize,
                isLinkOpen: model.isDirectLinkOpen(destination)
            )
            VStack(spacing: 4) {
                Text(detail.title)
                    .font(nameFont)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isNameSpoken)
                    .accessibilitySortPriority(3)
                if let status {
                    // The contact's own words, inert and direction-isolated, with no time.
                    Text(verbatim: status.isolatedText)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 2)
                        .accessibilityLabel(Text(verbatim: status.noteAccessibilityLabel))
                        .accessibilitySortPriority(2)
                }
                ContactStatusText(model: model, destination: destination, font: status == nil ? .body : .subheadline, source: status)
                    .multilineTextAlignment(.center)
                    .accessibilitySortPriority(1)
            }
            if detail.isSaved, !isFromContacts {
                HStack(spacing: 6) {
                    Circle()
                        .fill(MagHopStyle.connected)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text("Saved contact")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagHopStyle.connected)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    /// The Last heard row.
    private var lastHeardRow: some View {
        valueRow(systemImage: "clock", title: "Last heard", value: ContactNetworkText.lastHeard(model.lastHeard(destination)))
    }

    /// The Last announce row, with its hops.
    private func lastAnnounceRow(_ detail: ContactDetail) -> some View {
        valueRow(
            systemImage: "antenna.radiowaves.left.and.right",
            title: "Last announce",
            value: ContactNetworkText.lastAnnounce(detail.lastHeard, hops: detail.hops)
        )
    }

    /// The cached delivery path; opens the passive Delivery path screen (RM-082), nothing is sent.
    private var deliveryPathRow: some View {
        let presentation = DeliveryPathPresentation(
            lookup: path, relayAvailable: model.usableRelay != nil, isLinkOpen: model.isDirectLinkOpen(destination)
        )
        return NavigationLink(value: MainRoute.deliveryPath(destination)) {
            ContactRow(
                systemImage: "point.3.connected.trianglepath.dotted",
                title: presentation.title,
                subtitle: presentation.detail
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the delivery path")
    }

    /// The signature status of the latest received message.
    private func signatureRow(_ detail: ContactDetail) -> some View {
        valueRow(
            systemImage: signatureSymbol(detail.latestSignature),
            title: isMacInspector ? "Latest message signature" : "Signature",
            value: detail.latestSignature.text
        )
    }

    /// The avatar's diameter: 82 pt in the iPad contact pane (`.ins-top` on the iPad boards) and
    /// the Mac inspector, 74 pt on full screens.
    private var avatarSize: CGFloat {
        isPane || isMacInspector ? 82 : 74
    }

    /// The font of the name under the avatar: the pane's bold Title 2 (`.ins-top h2`, 21 pt on
    /// the iPad boards), the Mac inspector's 21 pt, or the full screen's Title in the theme's title weight.
    private var nameFont: Font {
        if isMacInspector { return .system(size: 21, weight: theme.titleWeight) }
        return isPane ? .title2.weight(.bold) : .title.weight(theme.titleWeight)
    }

    /// A row with a symbol, a title, and its value below, read as one element.
    private func valueRow(systemImage: String, title: String, value: String) -> some View {
        ContactRow(systemImage: systemImage, title: title, subtitle: value, showsChevron: false)
            .accessibilityElement(children: .combine)
    }

    /// The symbol of a signature status; the text always carries the meaning.
    private func signatureSymbol(_ status: LatestSignatureStatus) -> String {
        switch status {
        case .valid: return "checkmark.seal"
        case .invalid: return "exclamationmark.triangle"
        case .notVerifiedYet: return "clock"
        case .couldNotVerify, .noReceivedMessages: return "info.circle"
        }
    }
}

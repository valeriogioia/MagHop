// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import RNSKit
import SwiftUI

/// Add contact on the Mac (`add` board, UI review 09): one panel, 440 × 346 pt before results,
/// with **Find a peer by name** (matches show under the field), **LXMF address** and **Open QR
/// image…**, and **Cancel** and **Review** in the footer. Every route ends in Review contact,
/// which shows the full decoded address before it is saved. Invalid input stays editable.
struct MacAddContactPanel: View {
    /// The panel's height before results, as on the board.
    static let baseHeight: CGFloat = 346
    /// The height while Review contact is open: its content at the default text size.
    static let reviewHeight: CGFloat = 410
    /// The most name matches shown under the field; the field narrows the rest.
    static let maximumMatches = 4

    let model: MessengerModel
    /// Opens the conversation with a destination and closes the sheet.
    let openConversation: (Data) -> Void
    let close: () -> Void

    private let contacts: ContactsModel

    @ViewState private var query = ""
    @ViewState private var address = ""
    @ViewState private var problem: String?
    @ViewState private var reviewing: Data?
    @FocusState private var searchFocused: Bool
    @FocusState private var addressFocused: Bool
    /// Set when Contacts opened the panel in its place.
    @Environment(\.savedContactReturn) private var savedContactReturn

    /// Creates the panel.
    init(model: MessengerModel, openConversation: @escaping (Data) -> Void, close: @escaping () -> Void) {
        self.model = model
        self.openConversation = openConversation
        self.close = close
        contacts = ContactsModel.shared(for: model)
    }

    /// The panel, or Review contact over it; the sheet grows with the matches and the review.
    var body: some View {
        let matches = self.matches
        MacPanel(title: "Add contact") {
            form(matches: matches)
        } footer: {
            Spacer(minLength: 0)
            Button("Cancel", action: close)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button("Review", action: review)
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
                // Only a valid destination enables Review (UI review 09).
                .disabled(validAddress == nil)
        }
        .navigationDestination(item: $reviewing) { destination in
            ReviewContactView(contacts: contacts, destination: destination, onOpenConversation: openConversation)
        }
        .onAppear {
            searchFocused = true
            #if DEBUG
            let options = MessengerLaunchOptions.current
            if options.useMockEngine, options.screen == "mac-review-contact" {
                reviewing = Data(hex: "e3d185ed67fd403da17679540299474e")
            }
            #endif
        }
        .task {
            // In the place of Contacts, the panel loses the focus to the window at first.
            guard savedContactReturn != nil else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled, reviewing == nil, query.isEmpty, address.isEmpty { searchFocused = true }
        }
        .onChange(of: address) { _, _ in problem = nil }
        .frame(height: reviewing == nil ? Self.baseHeight + resultsHeight(matches) : Self.reviewHeight)
    }

    /// The extra height of the matches under the name field.
    private func resultsHeight(_ matches: [ContactCandidate]) -> CGFloat {
        if matches.isEmpty {
            return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 30
        }
        return CGFloat(matches.count) * 64 + 8
    }

    /// The peers whose name matches, newest first.
    private var matches: [ContactCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return Array(contacts.candidates(matching: trimmed).prefix(Self.maximumMatches))
    }

    /// The explanation, the name search with its matches, the address and Open QR image….
    private func form(matches: [ContactCandidate]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose someone you’ve heard on the network or enter their complete address.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 13)
            MacPanelField(
                label: "Find a peer by name", prompt: "Find a peer by name", text: $query,
                systemImage: "magnifyingglass", focused: $searchFocused
            ) {
                if let first = matches.first(where: { !$0.isBlocked }) { reviewing = first.destination }
            }
            found(matches)
            VStack(alignment: .leading, spacing: 5) {
                Text("LXMF address")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                MacPanelField(
                    label: "LXMF address", prompt: "32 hexadecimal digits", text: $address,
                    monospaced: true, isError: addressFeedback?.isError == true, focused: $addressFocused, submit: review
                )
                .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.top, 17)
            .padding(.bottom, 11)
            Button {
                Task { await openImage() }
            } label: {
                Label("Open QR image…", systemImage: "qrcode")
            }
            .buttonStyle(.macPanel(.link))
            .help("Choose a picture or screenshot of an LXMF code")
            if let feedback = problem.map({ (text: $0, isError: true) }) ?? addressFeedback {
                Text(feedback.text)
                    .font(.system(size: 12))
                    .foregroundStyle(feedback.isError ? MagHopStyle.error : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            if let error = contacts.storageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MagHopStyle.error)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 21)
        .padding(.vertical, 19)
    }

    /// The matches of the name search (`#found`), each leading to Review contact.
    @ViewBuilder
    private func found(_ matches: [ContactCandidate]) -> some View {
        if !matches.isEmpty {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 0) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, candidate in
                        if index > 0 {
                            ContactRowDivider()
                        }
                        Button {
                            reviewing = candidate.destination
                        } label: {
                            CandidateRow(
                                candidate: candidate, now: context.date,
                                status: model.personalStatus(for: candidate.destination, at: context.date)
                            )
                        }
                        .buttonStyle(.plain)
                        // A blocked match stays visible and cannot be chosen (`bcFind`).
                        .disabled(candidate.isBlocked)
                        .accessibilityHint("Reviews the contact before saving")
                    }
                }
                .padding(.top, 4)
            }
        } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("No peer with that name. Enter their address or open a picture of their code.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.top, 8)
        }
    }

    /// The destination of the address field, when it is valid.
    private var validAddress: Data? {
        try? contacts.parseAddress(address).get()
    }

    /// The line under the address: a neutral digit count while a short address is typed,
    /// otherwise why the entry is rejected; nil when the field is empty or valid.
    private var addressFeedback: (text: String, isError: Bool)? {
        switch contacts.parseAddress(address) {
        case .success, .failure(.empty):
            return nil
        case .failure(.wrongLength(let digits)) where digits < ContactAddress.digitCount:
            return ("\(digits) of \(ContactAddress.digitCount) digits", false)
        case .failure(let error):
            return (error.message, true)
        }
    }

    /// Review: a valid address opens Review contact; an invalid one stays as typed.
    private func review() {
        guard let destination = validAddress else { return }
        problem = nil
        reviewing = destination
    }

    /// Reads the chosen picture's code into the same review as a typed address.
    private func openImage() async {
        switch await MacFileSaver.chooseQRImage() {
        case .payload(let payload):
            switch contacts.scan(payload) {
            case .destination(let destination):
                problem = nil
                AccessibilityNotification.Announcement("LXMF address found.").post()
                reviewing = destination
            case .ownAddress:
                show("This code contains your own address. Choose someone else’s code.")
            case .unsupported:
                show("This code does not contain a valid LXMF address. Try another picture.")
            }
        case .noCode:
            show("This picture has no readable QR code. Try another picture.")
        case .cancelled:
            break
        }
    }

    /// Shows and announces a problem under the address.
    private func show(_ text: String) {
        problem = text
        AccessibilityNotification.Announcement(text).post()
    }
}
#endif

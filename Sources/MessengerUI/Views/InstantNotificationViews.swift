// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

// MARK: - Shared parts

/// The tone of the texts that say what the server learns: the muted ink of the boards, which
/// reads better than the system's secondary label.
struct InstantNotificationTextStyle: ShapeStyle {
    /// The muted ink of the theme.
    func resolve(in environment: EnvironmentValues) -> Color {
        environment.magHopTheme.palette(for: environment.colorScheme).muted
    }
}

/// The switch of Instant notifications, in the notice and in Settings: the whole row moves it.
/// VoiceOver reads its name, its value, whether it is available, and the note shown near it. At
/// accessibility text sizes the switch stands under its name.
struct InstantNotificationSwitch: View {
    @Binding var isOn: Bool
    /// The note shown near the switch, read with it.
    let note: String
    /// Whether the system does not allow notifications: the switch keeps its value.
    var isDimmed = false

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The name and the switch, beside or under it.
    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(InstantNotificationText.title)
                .font(.body.weight(.semibold))
                .foregroundStyle(isDimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Toggle(InstantNotificationText.title, isOn: $isOn)
                .labelsHidden()
                .magHopSwitch()
                .accessibilityHint(note)
        }
        .magHopGroupRowInsets(vertical: 10, minHeight: 58)
        .contentShape(Rectangle())
        .onTapGesture { isOn.toggle() }
        .disabled(isDimmed)
    }
}

/// A text link with a chevron that leads to another page, at least 44 pt high.
struct InstantNotificationLinkLabel: View {
    let title: String

    /// The title and the chevron in the accent.
    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(MagHopThemedStyle.accent)
        .frame(minHeight: MagHopStyle.minimumTarget)
        .contentShape(Rectangle())
    }
}

/// The symbol above the title of a page about notifications.
struct InstantNotificationSymbol: View {
    var systemImage = "bell"

    /// The symbol on its tile.
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 26, weight: .medium))
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(width: 72, height: 72)
            .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - What our server sees

/// What our server sees: one explanation for the notice and for Settings. Opening it, or the
/// privacy policy, decides nothing. On an iPhone Duo page that has the whole display, who sees
/// what stands beside, or above the fold from, when it applies and how it ends.
struct InstantNotificationExplanation: View {
    /// Whether the page has the whole display of an iPhone Duo, not a sheet on it.
    var fillsDuo = false

    @Environment(\.openURL) private var openURL
    @Environment(\.duoArrangement) private var arrangement

    /// The number of parts about who sees what, which stay together.
    private static let recipients = 2

    /// The parts, in one column, two columns or two halves.
    var body: some View {
        Group {
            if fillsDuo, case .columns(let width, let gap)? = arrangement {
                HStack(spacing: 0) {
                    let column = ScrollView { parts(first: true).padding(Self.insets) }
                    if gap > 0 {
                        column.frame(width: width)
                        Color.clear.frame(width: gap).accessibilityHidden(true)
                    } else {
                        column.frame(maxWidth: .infinity)
                        Divider().ignoresSafeArea()
                    }
                    ScrollView { parts(first: false).padding(Self.insets) }
                        .frame(maxWidth: .infinity)
                }
            } else {
                DuoFoldingPage(spacing: 18, insets: Self.insets) {
                    parts(first: true)
                    parts(first: false)
                        .startsBelowFold()
                }
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }

    /// The space around the parts.
    private static let insets = EdgeInsets(top: 8, leading: MagHopStyle.screenInset, bottom: 24, trailing: MagHopStyle.screenInset)

    /// The title with the parts about who sees what, or the other parts with the policy.
    private func parts(first: Bool) -> some View {
        let sections = InstantNotificationText.sections
        return VStack(alignment: .leading, spacing: 18) {
            if first {
                Text(InstantNotificationText.explanation)
                    .magHopLargeTitle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(first ? sections.prefix(Self.recipients) : sections.dropFirst(Self.recipients), id: \.title) { section in
                VStack(alignment: .leading, spacing: 4) {
                    Text(section.title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text(section.body)
                        .font(.subheadline)
                        .foregroundStyle(InstantNotificationTextStyle())
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if !first {
                Button {
                    openURL(SupportContact.privacyPolicyURL)
                } label: {
                    InstantNotificationLinkLabel(title: InstantNotificationText.policy)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
                .accessibilityHint(HelpText.webHint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Get messages sooner

/// What was changed in Get messages sooner before Continue. It lives outside the notice, so it
/// stays through resizing, folding and a change of its presentation, and nothing else knows it.
struct InstantNoticeDraft: Equatable {
    /// The switch as moved in the notice; nil keeps the saved value.
    var isEnabled: Bool?
    /// Whether What our server sees is open.
    var showsExplanation = false
}

/// Get messages sooner: the notice before the first system question and before the first link.
/// Continue is its only way out. What our server sees opens inside it and comes back to the same
/// switch.
struct InstantNotificationNotice: View {
    /// How the notice is laid out.
    enum Style {
        /// A sheet from the lower edge, with the link under the switch.
        case phone
        /// A centered sheet, with the link in the group of the switch.
        case pad
        /// A page of iPhone Duo with a card, divided at the fold.
        case duo
    }

    let instant: InstantNotifications
    let style: Style
    @Binding var draft: InstantNoticeDraft

    /// VoiceOver focus: the title first, and the link after the explanation closed.
    private enum Focus: Hashable {
        case title
        case explanation
    }

    @AccessibilityFocusState private var focus: Focus?
    @Environment(\.magHopTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.duoFoldedPage) private var foldedPage
    @Environment(\.duoArrangement) private var arrangement
    /// The measured height of the notice with its footer, for the sheet.
    @ViewState private var contentHeight: CGFloat = 330
    @ViewState private var footerHeight: CGFloat = 80

    /// The notice, with the explanation pushed over it.
    var body: some View {
        NavigationStack(path: Binding(
            get: { draft.showsExplanation ? [true] : [] },
            set: { draft.showsExplanation = !$0.isEmpty }
        )) {
            page
                .navigationBarHiddenOnIOS()
                .navigationDestination(for: Bool.self) { _ in
                    InstantNotificationExplanation(fillsDuo: style == .duo)
                }
        }
        .interactiveDismissDisabled()
        .modifier(InstantNoticeSize(
            style: style, height: contentHeight + footerHeight, showsExplanation: draft.showsExplanation
        ))
        .onChange(of: draft.showsExplanation) { _, isShown in
            guard !isShown else { return }
            // Back on the link that opened the explanation, once the page is there again.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                focus = .explanation
            }
        }
    }

    /// The notice for its presentation.
    @ViewBuilder
    private var page: some View {
        if style == .duo {
            duoPage
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    introduction
                    choice
                        .padding(.top, 20)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 6)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                next
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(MagHopSurface.background.ignoresSafeArea())
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
            }
            .background(MagHopSurface.background.ignoresSafeArea())
        }
    }

    /// The symbol, the title and the privacy summary, always in full.
    private var introduction: some View {
        let isCentered = style == .duo
        return VStack(alignment: isCentered ? .center : .leading, spacing: 12) {
            InstantNotificationSymbol()
                .padding(.bottom, 4)
            Text(InstantNotificationText.noticeTitle)
                .font(.title2.weight(theme.titleWeight))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focus, equals: .title)
            Text(InstantNotificationText.summary)
                .font(.body)
                .foregroundStyle(InstantNotificationTextStyle())
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(isCentered ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
    }

    /// The switch and the link to the explanation.
    @ViewBuilder
    private var choice: some View {
        let isOn = Binding(get: { draft.isEnabled ?? instant.isEnabled }, set: { draft.isEnabled = $0 })
        let row = InstantNotificationSwitch(isOn: isOn, note: InstantNotificationText.summary)
        VStack(alignment: style == .duo ? .center : .leading, spacing: 6) {
            if style == .pad {
                RowGroup {
                    row
                    Divider().magHopGroupDividerInsets(leading: 16)
                    explanationLink
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                }
            } else {
                RowGroup { row }
                explanationLink
            }
        }
    }

    /// What our server sees, which changes nothing.
    private var explanationLink: some View {
        Button {
            draft.showsExplanation = true
        } label: {
            InstantNotificationLinkLabel(title: InstantNotificationText.explanation)
        }
        .buttonStyle(.plain)
        .accessibilityFocused($focus, equals: .explanation)
    }

    /// Continue, the only way out: it saves the choice, then the system asks if it must.
    private var next: some View {
        MagHopPrimaryButton(title: LocalizedStringKey(InstantNotificationText.next)) {
            let isEnabled = draft.isEnabled ?? instant.isEnabled
            Task { await instant.completeNotice(isEnabled: isEnabled) }
        }
    }

    // MARK: iPhone Duo

    /// The notice on iPhone Duo: a card near the lower edge, in the first column of a folded
    /// book, or the introduction above the fold and the choice below it.
    @ViewBuilder
    private var duoPage: some View {
        Group {
            if let foldedPage, foldedPage.holdsSections {
                VStack(spacing: 0) {
                    fitting(alignment: .bottom) {
                        introduction
                            .padding(24)
                    }
                    Color.clear
                        .frame(height: foldedPage.fold)
                        .accessibilityHidden(true)
                    fitting(alignment: .top) {
                        card { choice }
                    }
                    .frame(height: foldedPage.lower)
                }
                .frame(maxWidth: 528)
                .frame(maxWidth: .infinity)
            } else if case .columns(let width, let gap)? = arrangement, gap > 0 {
                cardPage
                    .frame(width: width)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                cardPage
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }

    /// The whole notice in one card.
    private var cardPage: some View {
        fitting(alignment: .bottom) {
            card {
                introduction
                choice
            }
            .frame(maxWidth: typeSize.isAccessibilitySize ? nil : 400)
            .padding(.horizontal, 14)
            .padding(.vertical, 20)
        }
    }

    /// A card that ends with Continue.
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 20) {
            content()
            next
        }
        .padding(20)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.1), radius: 18, y: 8)
    }

    /// Content at one end of the space, which scrolls when it does not fit.
    private func fitting(alignment: Alignment, @ViewBuilder _ content: @escaping () -> some View) -> some View {
        GeometryReader { proxy in
            ScrollView {
                content()
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: alignment)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// The size of the notice's sheet: as high as its content, and room for the explanation while
/// that is open.
private struct InstantNoticeSize: ViewModifier {
    let style: InstantNotificationNotice.Style
    /// The height of the notice with Continue.
    let height: CGFloat
    let showsExplanation: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The notice in a sheet of the right size; on iPhone Duo it is a page.
    func body(content: Content) -> some View {
        switch style {
        case .duo:
            content
        case .phone:
            content
                .presentationDetents(typeSize.isAccessibilitySize || showsExplanation ? [.large] : [.height(height)])
                .presentationDragIndicator(.hidden)
        case .pad:
            content
                .frame(
                    idealWidth: typeSize.isAccessibilitySize ? 640 : 490,
                    idealHeight: showsExplanation ? max(height, typeSize.isAccessibilitySize ? 900 : 590) : height
                )
                .presentationSizing(.fitted)
                .presentationDetents(typeSize.isAccessibilitySize || showsExplanation ? [.large] : [.height(height)])
                .presentationDragIndicator(.hidden)
        }
    }
}

/// Shows Get messages sooner over the chats while it is due: a sheet on iPhone and iPad, a page
/// on iPhone Duo.
struct InstantNoticePresenter: ViewModifier {
    /// Instant notifications; nil where the feature does not exist.
    let instant: InstantNotifications?
    let isDuo: Bool
    let isPad: Bool

    @ViewState private var draft = InstantNoticeDraft()

    /// The chats under the notice.
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .sheet(isPresented: isPresented(!isDuo)) {
                notice(isPad ? .pad : .phone)
            }
            .fullScreenCover(isPresented: isPresented(isDuo)) {
                duoNotice
            }
        #else
        content
        #endif
    }

    /// Whether the notice is due in one of the presentations. Only Continue ends it.
    private func isPresented(_ isPlace: Bool) -> Binding<Bool> {
        Binding(get: { isPlace && instant?.isNoticeDue == true }, set: { _ in })
    }

    /// The notice with the draft of this window.
    @ViewBuilder
    private func notice(_ style: InstantNotificationNotice.Style) -> some View {
        if let instant {
            InstantNotificationNotice(instant: instant, style: style, draft: $draft)
        }
    }

    /// The notice over the whole display of an iPhone Duo, which follows its fold.
    @ViewBuilder
    private var duoNotice: some View {
        if #available(iOS 27.1, macOS 27.1, *) {
            DuoReader { _ in notice(.duo) }
                .measuresDuoFold()
                .modifier(TestedDuoPoseFrame())
        } else {
            notice(.duo)
        }
    }
}

// MARK: - Add MagHop server

/// The review of MagHop's server before it joins the list. The other servers stay as they are;
/// Back or Cancel adds nothing.
struct AddMagHopServerView: View {
    /// How the review is laid out.
    enum Style {
        /// A pushed page of iPhone.
        case phone
        /// A pushed page of iPhone Duo, with Cancel.
        case duo
        /// A sheet over Settings on iPad, with Cancel.
        case sheet
    }

    let model: MessengerModel
    let style: Style
    /// Closes the review; true when the server was added.
    let close: (Bool) -> Void

    @Environment(\.magHopTheme) private var theme
    @ViewState private var isSaving = false
    /// Why the server could not be added.
    @ViewState private var problem: String?
    /// The measured height, for the sheet.
    @ViewState private var contentHeight: CGFloat = 330

    /// The title of the review.
    private var title: String {
        switch style {
        case .phone: return InstantNotificationText.addServer
        case .duo: return InstantNotificationText.confirmServer
        case .sheet: return InstantNotificationText.addServer + "?"
        }
    }

    /// The server and the actions.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if style != .duo {
                    InstantNotificationSymbol(systemImage: "globe")
                }
                VStack(alignment: .leading, spacing: 6) {
                    heading
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if style == .phone {
                        Text(InstantNotificationText.otherServers)
                            .font(.body)
                            .foregroundStyle(InstantNotificationTextStyle())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    RowGroup { server }
                    Text(style == .duo ? "Your existing servers will stay connected." : "Your other servers will stay connected.")
                        .magHopSettingsNote()
                }
                if let problem {
                    Text(problem)
                        .font(.subheadline)
                        .foregroundStyle(MagHopTone.badText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if style != .phone { actions }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, style == .sheet ? 24 : MagHopStyle.screenInset)
            .padding(.top, style == .sheet ? 24 : 12)
            .padding(.bottom, 24)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            if style == .phone {
                add
                    .magHopScreenInsets()
                    .padding(.vertical, 8)
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .frame(idealWidth: style == .sheet ? 470 : nil, idealHeight: style == .sheet ? contentHeight : nil)
    }

    /// The title, in the size of a page or of a sheet.
    @ViewBuilder
    private var heading: some View {
        if style == .sheet {
            Text(title).font(.title2.weight(theme.titleWeight))
        } else {
            Text(title).magHopLargeTitle()
        }
    }

    /// The name and the address of the server.
    @ViewBuilder
    private var server: some View {
        if style == .duo {
            CardRow(systemImage: "globe", title: DefaultServer.name)
            Divider().magHopGroupDividerInsets(leading: 16)
            CardRow(systemImage: nil, title: "Server", value: DefaultServer.endpoint.host)
            Divider().magHopGroupDividerInsets(leading: 16)
            CardRow(systemImage: nil, title: "Port", value: String(DefaultServer.endpoint.port))
        } else {
            CardRow(systemImage: "globe", title: DefaultServer.name, subtitle: DefaultServer.address)
        }
    }

    /// Cancel and Add server, side by side in the sheet and one under the other on a page.
    @ViewBuilder
    private var actions: some View {
        let cancel = MagHopSecondaryButton(title: "Cancel") { close(false) }
        if style == .sheet {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    cancel.keyboardShortcut(.cancelAction)
                    add
                }
                VStack(spacing: 10) {
                    add
                    cancel
                }
            }
        } else {
            VStack(spacing: 10) {
                add
                cancel
            }
        }
    }

    /// Add server.
    private var add: some View {
        MagHopPrimaryButton(title: LocalizedStringKey(InstantNotificationText.confirmServer)) {
            guard !isSaving else { return }
            isSaving = true
            Task {
                let result = await ServersModel(model: model).addMagHopServer()
                isSaving = false
                if case .failed(let message) = result {
                    problem = message
                    AccessibilityNotification.Announcement(message).post()
                } else {
                    close(true)
                    AccessibilityNotification.Announcement("Server added.").post()
                }
            }
        }
        .disabled(isSaving)
    }
}

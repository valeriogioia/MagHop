// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The space of a full page on iPhone Duo standing half open (design/duo/README.md, Full pages
/// across the fold), measured from the lower end of the page, where the free space of the
/// display ends too. A page never runs across the fold: it splits between two of its sections
/// (`DuoFoldingPage`), or stands above the fold as a whole (`standsAboveFold()`).
struct DuoFoldedPage: Equatable, Sendable {
    /// The height kept free from the upper edge of the fold to the end of the page; 0 while the
    /// system keyboard, which fills the lower half, already ends the page there.
    let reserved: CGFloat
    /// The free height below the fold.
    let lower: CGFloat

    /// The space for the seated halves; nil in every other pose.
    init?(_ seating: DuoSeating?) {
        guard let seating else { return nil }
        reserved = max(0, seating.availableEnd - seating.seats.above.maxY)
        lower = max(0, seating.availableEnd - seating.seats.below.minY)
    }

    /// The space for what a view that fills a display or a sheet measures of itself.
    init?(_ measured: DuoMeasurements) {
        self.init(DuoArrangement.resolve(measured, isAccessibilitySize: false).seating(in: measured))
    }

    /// The strip of the fold.
    var fold: CGFloat { reserved - lower }

    /// Whether sections fit below the fold: not while a keyboard takes that half.
    var holdsSections: Bool { lower >= DuoArrangement.minimumSeatHeight }

    /// Where a page of `count` sections splits when its section `mark` is the first that belongs
    /// below the fold: the number of sections above it. Nil keeps the whole page above.
    func split(count: Int, mark: Int?) -> Int? {
        guard holdsSections, let mark, mark > 0, mark < count else { return nil }
        return mark
    }
}

extension EnvironmentValues {
    /// The space of the page on a half-open iPhone Duo, for the pages that split at the fold;
    /// nil in every other pose, on every other device and in a page that is kept above.
    @Entry var duoFoldedPage: DuoFoldedPage?
    /// Whether the screen stands above the fold as a whole, where its symbol gives its room to
    /// the title and the form.
    @Entry var isAboveDuoFold = false
}

extension ContainerValues {
    /// Whether this section and those after it belong below the fold.
    @Entry var startsBelowFold = false
}

extension View {
    /// Marks the first section of a `DuoFoldingPage` below the fold of a half-open iPhone Duo.
    /// It changes nothing in the other poses. Text fields belong above: the system keyboard
    /// fills the lower half.
    func startsBelowFold() -> some View {
        containerValue(\.startsBelowFold, true)
    }

    /// Keeps a pushed screen of the main display clear of the fold, as its route asks.
    func clearOfDuoFold(_ place: DuoPagePlace) -> some View {
        modifier(DuoPageModifier(place: place))
    }

    /// Keeps a view that fills a display by itself, such as the setup or a full screen cover,
    /// above the fold of a half-open iPhone Duo.
    func standsAboveMeasuredFold() -> some View {
        modifier(DuoAboveFoldModifier()).measuresDuoFold().modifier(TestedDuoPoseFrame())
    }

    /// Finds the fold in a view that fills a display by itself, for the pages inside it.
    func measuresDuoFold() -> some View {
        modifier(DuoFoldMeter())
    }

    /// Keeps a page on the first side of a display folded like a book, at accessibility text sizes.
    func staysOnFirstSide() -> some View {
        modifier(DuoFirstSideModifier())
    }

    /// Keeps the view above the fold found by the page around it.
    func standsAboveFold() -> some View {
        modifier(DuoAboveFoldModifier())
    }
}

/// How a pushed screen uses a half-open iPhone Duo.
enum DuoPagePlace: Equatable, Sendable {
    /// The screen has its own arrangement for the pose: a conversation, Contacts, the active
    /// peers.
    case own
    /// The screen has sections for both halves (`DuoFoldingPage`).
    case split
    /// A short task, a form or one list, above the fold.
    case above
}

extension MainRoute {
    /// How the screen of the route uses a half-open iPhone Duo.
    var duoPagePlace: DuoPagePlace {
        switch self {
        case .chat, .chatMessage, .contacts, .connection, .serverDetail, .shareContact, .reviewSharedContact:
            .own
        case .settings, .contact, .licenses, .help, .myProfile, .offlineDelivery, .deliveryPath, .appLock, .importIdentity,
             .instantNotificationDetails:
            .split
        default:
            .above
        }
    }
}

/// Applies `clearOfDuoFold(_:)`.
private struct DuoPageModifier: ViewModifier {
    let place: DuoPagePlace
    @Environment(\.duoSeating) private var seating
    @Environment(\.offersActivePeerPanes) private var fillsDisplay

    /// Whether the page ends at the fold at accessibility text sizes. It came with Instant notifications,
    /// and every page keeps its earlier width until they ship.
    private var endsAtFold: Bool {
        fillsDisplay && InstantNotificationEnvironment.shared.isAvailable
    }

    /// The screen with the space of the fold in its environment, or above it.
    func body(content: Content) -> some View {
        let page = fillsDisplay ? DuoFoldedPage(seating) : nil
        switch place {
        case .own:
            content
        case .split:
            content
                .environment(\.duoFoldedPage, page)
                .modifier(DuoFirstSideModifier(isActive: endsAtFold))
        case .above:
            content
                .standsAboveFold()
                .environment(\.duoFoldedPage, page)
                .modifier(DuoFirstSideModifier(isActive: endsAtFold))
        }
    }
}

/// Applies `staysOnFirstSide()`.
private struct DuoFirstSideModifier: ViewModifier {
    /// Whether the page has the main display, not a sheet on it.
    var isActive = true
    @Environment(\.duoFirstSide) private var firstSide

    /// The page, ending at the fold, with the canvas beside it.
    func body(content: Content) -> some View {
        let width = isActive ? firstSide : nil
        content
            .frame(maxWidth: width)
            .frame(maxWidth: width == nil ? nil : .infinity, alignment: .leading)
            .background {
                if width != nil { MagHopSurface.background.ignoresSafeArea() }
            }
    }
}

/// Applies `standsAboveFold()`.
private struct DuoAboveFoldModifier: ViewModifier {
    @Environment(\.duoFoldedPage) private var page

    /// The view, ending at the fold, with the canvas below it.
    func body(content: Content) -> some View {
        content
            .environment(\.duoFoldedPage, nil)
            .environment(\.isAboveDuoFold, page != nil)
            .padding(.bottom, page?.reserved ?? 0)
            .background {
                if page != nil { MagHopSurface.background.ignoresSafeArea() }
            }
    }
}

/// Applies `measuresDuoFold()`. It takes no part in the layout, so the screen is never built
/// again when the fold is found.
private struct DuoFoldMeter: ViewModifier {
    @ViewState private var measured: DuoFoldedPage?
    @Environment(\.testedDuoPose) private var testedPose

    /// The view with the space of the fold in its environment.
    func body(content: Content) -> some View {
        let page = testedPose.map { DuoFoldedPage($0.measurements) } ?? measured
        if #available(iOS 27.1, macOS 27.1, *) {
            content
                .environment(\.duoFoldedPage, page)
                .onGeometryChange(for: DuoFoldedPage?.self) { proxy in
                    DuoFoldedPage(DuoMeasurements(proxy))
                } action: { measured = $0 }
        } else {
            content.environment(\.duoFoldedPage, page)
        }
    }
}

/// A scrolling page of sections that never runs across the fold of a half-open iPhone Duo: the
/// sections from the one marked with `startsBelowFold()` on scroll on their own in the lower
/// half, with the footer; without a mark, or while the keyboard fills that half, the whole page
/// stands above. On every other device and in every other pose it is one scroll view.
struct DuoFoldingPage<Content: View, Footer: View>: View {
    /// The space between the sections.
    let spacing: CGFloat
    /// The space around the sections.
    let insets: EdgeInsets
    @ViewBuilder let content: () -> Content
    /// The actions that stay in place at the end.
    @ViewBuilder let footer: () -> Footer

    @Environment(\.isDuo) private var isDuo
    @Environment(\.duoFoldedPage) private var page

    /// The page, in one or two scroll views.
    var body: some View {
        if isDuo {
            Group(subviews: content()) { sections in
                let split = page?.split(count: sections.count, mark: sections.firstIndex { $0.containerValues.startsBelowFold })
                VStack(spacing: 0) {
                    // The same view in every pose, with its place and its text fields.
                    scroll { ForEach(sections[..<(split ?? sections.count)]) { $0 } }
                        .modifier(PageFooter(isShown: split == nil, footer: footer))
                        .accessibilityElement(children: .contain)
                    if let page {
                        Color.clear
                            .frame(height: split == nil ? page.reserved : page.fold)
                            .accessibilityHidden(true)
                        if let split {
                            scroll { ForEach(sections[split...]) { $0 } }
                                .modifier(PageFooter(isShown: true, footer: footer))
                                .frame(height: page.lower)
                                .accessibilityElement(children: .contain)
                        }
                    }
                }
            }
        } else {
            scroll(content)
                .modifier(PageFooter(isShown: true, footer: footer))
        }
    }

    /// Some sections in a scroll view.
    private func scroll<Sections: View>(@ViewBuilder _ sections: () -> Sections) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                sections()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(insets)
        }
    }
}

/// Keeps the actions of a page in place under its scroll view; nothing for a page without any.
private struct PageFooter<Footer: View>: ViewModifier {
    /// Whether this scroll view is the one with the actions.
    let isShown: Bool
    @ViewBuilder let footer: () -> Footer

    /// The scroll view above its actions.
    func body(content: Content) -> some View {
        if Footer.self == EmptyView.self {
            content
        } else {
            content.safeAreaInset(edge: .bottom) {
                if isShown { footer() }
            }
        }
    }
}

extension DuoFoldingPage where Footer == EmptyView {
    /// Creates a page without actions at its end.
    init(spacing: CGFloat, insets: EdgeInsets, @ViewBuilder content: @escaping () -> Content) {
        self.init(spacing: spacing, insets: insets, content: content) { EmptyView() }
    }
}

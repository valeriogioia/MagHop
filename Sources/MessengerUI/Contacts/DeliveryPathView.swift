// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Delivery path (RM-082, `mvp-delivery-path-*`, `mvp-path-hops-*`, `mvp-path-search-*` and
/// `mvp-path-states-*`): the current path to a contact on the current session of its server,
/// read from the engine's path table, the facts of that path, and the recorded methods of the
/// latest deliveries.
///
/// The screen is passive: opening it sends nothing and leaves the contact link alone. Find a
/// new path asks once, through the shared `DeliveryPathFinder`, and stays disabled while the
/// lookup runs and until the engine allows another. A contact blocked while the screen is open
/// loses its evidence, history and actions. The diagram is still, also with Reduce Motion, and
/// VoiceOver reads it as one sentence.
struct DeliveryPathView: View {
    /// The app model.
    let model: MessengerModel
    /// The contact.
    let destination: Data

    /// The latest report, read when the screen appears, whenever the contact is heard again, the
    /// connection changes or a lookup moves on, and every 30 seconds; nil until read.
    @ViewState private var report: DeliveryPathReport?
    private let finder: DeliveryPathFinder

    /// Creates the screen of a contact.
    init(model: MessengerModel, destination: Data) {
        self.model = model
        self.destination = destination
        finder = DeliveryPathFinder.shared(for: model)
    }

    /// The screen, refreshed every 30 seconds for the relative times.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .navigationTitle("Delivery path")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: RefreshKey(
            destination: destination,
            evidence: model.lastPathEvidence(destination),
            phase: model.connectionPhase,
            lookup: finder.lookup(for: destination),
            isLinkOpen: model.isDirectLinkOpen(destination)
        )) {
            // Local reads of the engine's tables, never a path request.
            while !Task.isCancelled {
                report = await model.deliveryPathReport(to: destination)
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// What restarts the reads.
    private struct RefreshKey: Equatable {
        let destination: Data
        let evidence: Date?
        let phase: ConnectionPhase
        let lookup: DeliveryPathFinder.Lookup?
        /// The direct link opening or closing, for the link's hops.
        let isLinkOpen: Bool
    }

    /// The contact's name as the screens show it.
    private var contactName: String {
        ContactsModel.shared(for: model).detail(for: destination).title
    }

    /// The screen at `now`.
    @ViewBuilder
    private func content(now: Date) -> some View {
        if model.isBlocked(destination) {
            scroll {
                DeliveryPathEmptyCard(
                    systemImage: "lock",
                    name: contactName,
                    title: "Contact blocked",
                    message: "Path details are hidden for blocked contacts."
                )
            }
        } else if let report {
            let lookup = finder.lookup(for: destination)
            scroll {
                if let banner = banner(report: report, lookup: lookup, now: now) {
                    DeliveryPathBanner(systemImage: banner.symbol, text: banner.text)
                }
                evidence(report: report, lookup: lookup, now: now)
                recentDeliveries(now: now)
            }
            .safeAreaInset(edge: .bottom) {
                footer(report: report, lookup: lookup)
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .padding(.vertical, 8)
            }
        } else {
            Color.clear
        }
    }

    /// The scrolling content.
    private func scroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
    }

    /// The line above a known route while a lookup runs or just ended.
    private func banner(
        report: DeliveryPathReport, lookup: DeliveryPathFinder.Lookup?, now: Date
    ) -> (symbol: String, text: String)? {
        guard case .known = report.path, let lookup else { return nil }
        if lookup.isLooking {
            return ("magnifyingglass", "Looking for a path…")
        }
        guard now < lookup.eligibleAt else { return nil }
        switch lookup.outcome {
        case .found?: return ("checkmark.circle", "Path found")
        case .noAnswer?: return ("clock", "No answer. Your current path is still valid.")
        case nil: return nil
        }
    }

    /// The route and its facts, or the state that stands in for them.
    @ViewBuilder
    private func evidence(report: DeliveryPathReport, lookup: DeliveryPathFinder.Lookup?, now: Date) -> some View {
        let name = contactName
        let isLinkOpen = model.isDirectLinkOpen(destination)
        switch report.path {
        case .known(let path):
            let serverName = path.server.map { model.serverLabel($0).name }
            DeliveryPathMap(
                route: DeliveryPathRoute(path: path, contactName: name, serverName: serverName),
                peer: model.peer(destination)
            )
            RowGroup {
                if let server = path.server {
                    serverRow(server)
                    ContactRowDivider()
                }
                fact(DeliveryPathText.timestampLabel(path.timestampKind), DeliveryPathText.time(path.timestamp, now: now))
                ContactRowDivider()
                fact("Expires", DeliveryPathText.expiry(path.expires, now: now))
                    .accessibilityValue(DeliveryPathText.exactExpiry(path.expires))
                ContactRowDivider()
                fact("Direct link", DeliveryPathText.directLink(isOpen: isLinkOpen, roundTrip: report.linkRoundTrip))
            }
        case .notConnected:
            DeliveryPathEmptyCard(
                systemImage: "wifi", name: name, title: "No connection", message: "Connect to a server to look for a path."
            )
        case .expired(let at, let server):
            if lookup?.isLooking == true {
                lookingCard(name: name)
            } else if isLinkOpen {
                linkOpenCard(name: name)
            } else {
                DeliveryPathEmptyCard(
                    systemImage: "clock",
                    name: name,
                    title: "Path expired",
                    message: "This path is out of date. You can ask the network for a new one."
                )
            }
            RowGroup {
                if let server {
                    serverRow(server)
                    ContactRowDivider()
                }
                fact("Expired", DeliveryPathText.time(at, now: now))
                ContactRowDivider()
                fact("Direct link", DeliveryPathText.directLink(isOpen: isLinkOpen, roundTrip: report.linkRoundTrip))
            }
        case .noPath, .unavailable:
            if lookup?.isLooking == true {
                lookingCard(name: name)
            } else if isLinkOpen {
                // A link can outlive its path entry: never "No known path" next to Connected.
                linkOpenCard(name: name)
            } else if lookup?.outcome == .noAnswer, now < lookup?.eligibleAt ?? .distantPast {
                DeliveryPathEmptyCard(
                    systemImage: "clock",
                    name: name,
                    title: "No answer",
                    message: "The network didn’t return a path. You can try again later."
                )
            } else if report.path == .unavailable {
                DeliveryPathEmptyCard(
                    systemImage: "info.circle",
                    name: name,
                    title: "Path unavailable",
                    message: "There’s no current path information on this device."
                )
            } else if let relay = model.relay {
                DeliveryPathEmptyCard(
                    systemImage: "tray",
                    name: name,
                    title: "No known path",
                    message: "A relay can store messages until the recipient collects them."
                )
                // A possible storage destination, never part of the direct path.
                ContactSection(title: "Offline delivery") {
                    RowGroup {
                        NavigationLink(value: MainRoute.recordedRelay(relay.destination)) {
                            ContactRow(systemImage: "tray", title: model.relayLabel(relay.destination), subtitle: "Available for storage")
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the relay details")
                    }
                }
            } else {
                DeliveryPathEmptyCard(
                    systemImage: "point.3.connected.trianglepath.dotted",
                    name: name,
                    title: "No known path",
                    message: "Look for a path now or let MagHop try when you send a message."
                )
            }
            RowGroup {
                fact("Direct link", DeliveryPathText.directLink(isOpen: isLinkOpen, roundTrip: report.linkRoundTrip))
                if isLinkOpen, let hops = report.linkHops {
                    ContactRowDivider()
                    fact("Link distance", DeliveryPathText.linkHops(hops))
                }
            }
        }
    }

    /// Direct link open, when no current path is cached but messages go over the open link.
    private func linkOpenCard(name: String) -> some View {
        DeliveryPathEmptyCard(
            systemImage: "link", name: name, title: DeliveryPathText.linkOpenTitle, message: DeliveryPathText.linkOpenMessage
        )
    }

    /// Looking for a path… without a route to keep visible.
    private func lookingCard(name: String) -> some View {
        DeliveryPathEmptyCard(
            systemImage: "magnifyingglass", name: name, title: "Looking for a path…", message: "Waiting for the network to answer."
        )
    }

    /// The server the path was heard through: a button to Connection.
    private func serverRow(_ server: ServerEndpoint) -> some View {
        let label = model.serverLabel(server)
        return NavigationLink(value: MainRoute.connection) {
            ContactRow(systemImage: "server.rack", title: label.name, subtitle: label.address)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Your server, \(label.name), \(label.address)")
        .accessibilityHint("Opens Connection")
    }

    /// One fact row.
    private func fact(_ label: String, _ value: String) -> some View {
        RelayFactRow(label: label, value: value)
    }

    /// Recent deliveries: the recorded method of each of our latest messages, without content.
    private func recentDeliveries(now: Date) -> some View {
        let rows = model.recentDeliveries(to: destination)
        return ContactSection(title: "Recent deliveries") {
            if rows.isEmpty {
                Text("No deliveries recorded yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            } else {
                RowGroup {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            ContactRowDivider()
                        }
                        deliveryRow(row, now: now)
                    }
                }
            }
        }
    }

    /// One delivery; a relay delivery opens the relay that accepted it, read only.
    @ViewBuilder
    private func deliveryRow(_ row: RecentDelivery, now: Date) -> some View {
        let time = DeliveryPathText.deliveryTime(row.date, now: now)
        switch row.method {
        case .storedOnRelay(let relay):
            let name = model.relayLabel(relay)
            NavigationLink(value: MainRoute.recordedRelay(relay)) {
                DeliveryRow(systemImage: "tray", title: row.title, subtitle: name, time: time, opens: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.title), \(name), \(time)")
            .accessibilityHint("Opens the relay that accepted the message")
        case .direct:
            DeliveryRow(systemImage: "arrow.up", title: row.title, subtitle: nil, time: time, opens: false)
        case .directLink:
            DeliveryRow(systemImage: "link", title: row.title, subtitle: nil, time: time, opens: false)
        case .notRecorded:
            DeliveryRow(systemImage: "questionmark.circle", title: row.title, subtitle: nil, time: time, opens: false)
        }
    }

    /// Find a new path, or Open Connection without a connected server.
    @ViewBuilder
    private func footer(report: DeliveryPathReport, lookup: DeliveryPathFinder.Lookup?) -> some View {
        if report.path == .notConnected {
            NavigationLink(value: MainRoute.connection) {
                Text("Open Connection")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
            }
            .buttonStyle(DeliveryPathPrimaryLinkStyle())
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let looking = lookup?.isLooking == true
                let waiting = lookup.map { !$0.isLooking && context.date < $0.eligibleAt } ?? false
                VStack(spacing: 6) {
                    MagHopPrimaryButton(title: looking ? "Looking for a path…" : "Find a new path") {
                        Task { await finder.findPath(to: destination) }
                    }
                    .disabled(looking || waiting || report.path == .unavailable)
                    if waiting, let lookup {
                        let seconds = max(1, Int(lookup.eligibleAt.timeIntervalSince(context.date).rounded(.up)))
                        Text("Try again in \(seconds) s")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }
}

/// The route of a known path as a still diagram (`dp-map`): the count, a solid rail for the
/// known steps, a dashed rail and an ellipsis for the counted gap, and the note. VoiceOver reads
/// the route once as a sentence. At accessibility text sizes the roles go under the names.
struct DeliveryPathMap: View {
    let route: DeliveryPathRoute
    let peer: StoredPeer

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme

    /// The card.
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                header
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(route.steps.enumerated()), id: \.offset) { index, step in
                        stepRow(step, index: index)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(route.sentence)
            .accessibilityAddTraits(.isImage)
            Divider()
                .padding(.top, 4)
            Text(route.note)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [MagHopStyle.accent.opacity(0.1), Color.clear],
                startPoint: .topLeading, endPoint: .center
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(theme == .pop ? AnyShapeStyle(Color.primary.opacity(0.85)) : AnyShapeStyle(MagHopThemedStyle.groupStroke), lineWidth: 1)
        }
    }

    /// "Direct path" and the count.
    private var header: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text("Direct path")
                .font(.title3.weight(.bold))
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Text(route.countText)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
        }
    }

    /// The marker size.
    private var markerSize: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 36 : 30
    }

    /// One step with its piece of rail.
    private func stepRow(_ step: DeliveryPathRoute.Step, index: Int) -> some View {
        let steps = route.steps
        let isFirst = index == 0
        let isLast = index == steps.count - 1
        let topDashed = step.kind == .gap || (index > 0 && steps[index - 1].kind == .gap)
        let bottomDashed = step.kind == .gap || (!isLast && steps[index + 1].kind == .gap)
        let stacked = dynamicTypeSize.isAccessibilitySize
        return HStack(alignment: .center, spacing: 11) {
            marker(step, isFirst: isFirst)
                .frame(width: markerSize, height: markerSize)
            if stacked {
                VStack(alignment: .leading, spacing: 2) {
                    title(step)
                    if let role = step.role {
                        Text(role)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            } else {
                title(step)
                Spacer(minLength: 8)
                if let role = step.role {
                    Text(role)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .padding(.vertical, stacked ? 9 : 3)
        .frame(minHeight: 37)
        .background(alignment: .leading) {
            DeliveryPathRail(top: !isFirst, bottom: !isLast, topDashed: topDashed, bottomDashed: bottomDashed)
                .frame(width: markerSize)
        }
    }

    /// The name, with the short hash under a named node.
    private func title(_ step: DeliveryPathRoute.Step) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: step.title)
                .font(step.titleIsHash ? .system(.callout, design: .monospaced).weight(.semibold) : .callout.weight(.semibold))
                .foregroundStyle(step.kind == .gap ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = step.detail {
                Text(verbatim: detail)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    /// The marker of a step.
    @ViewBuilder
    private func marker(_ step: DeliveryPathRoute.Step, isFirst: Bool) -> some View {
        switch step.kind {
        case .contact:
            PeerAvatar(peer: peer, size: markerSize)
                .overlay { Circle().stroke(MagHopSurface.group, lineWidth: 2) }
        case .gap:
            Image(systemName: "ellipsis")
                .font(.system(size: markerSize * 0.4, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: markerSize, height: markerSize)
                .background(MagHopSurface.group, in: Circle())
                .overlay { Circle().strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2])) }
                .scaleEffect(0.8)
        default:
            let symbol = step.kind == .device ? "iphone" : step.kind == .server ? "server.rack" : "hexagon"
            if isFirst {
                Image(systemName: symbol)
                    .font(.system(size: markerSize * 0.5, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: markerSize, height: markerSize)
                    .background(MagHopThemedStyle.accent, in: Circle())
            } else {
                Image(systemName: symbol)
                    .font(.system(size: markerSize * 0.45, weight: .medium))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(width: markerSize, height: markerSize)
                    .background(MagHopSurface.group, in: Circle())
                    .overlay { Circle().strokeBorder(MagHopThemedStyle.accent, lineWidth: 1.5) }
            }
        }
    }
}

/// The rail through the markers: a top and a bottom half, solid or dashed.
struct DeliveryPathRail: View {
    let top: Bool
    let bottom: Bool
    let topDashed: Bool
    let bottomDashed: Bool

    /// The two halves.
    var body: some View {
        GeometryReader { geometry in
            let x = geometry.size.width / 2
            let middle = geometry.size.height / 2
            ZStack {
                if top {
                    segment(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: middle), dashed: topDashed)
                }
                if bottom {
                    segment(from: CGPoint(x: x, y: middle), to: CGPoint(x: x, y: geometry.size.height), dashed: bottomDashed)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// One half.
    private func segment(from start: CGPoint, to end: CGPoint, dashed: Bool) -> some View {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        .stroke(
            dashed ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(MagHopThemedStyle.accent),
            style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : [])
        )
    }
}

/// A state without a route (`dp-empty`): the symbol, the contact's name, the title and a line.
struct DeliveryPathEmptyCard: View {
    let systemImage: String
    let name: String
    let title: String
    let message: String

    /// The centered card.
    var body: some View {
        VStack(spacing: 6) {
            ContactHero(systemImage: systemImage)
                .scaleEffect(0.84)
                .frame(width: 62, height: 62)
                .padding(.bottom, 8)
            Text(verbatim: name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
            Text(title)
                .font(.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 19)
        .padding(.vertical, 24)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The tinted line above the route: Looking for a path…, Path found, No answer.
struct DeliveryPathBanner: View {
    let systemImage: String
    let text: String

    /// The symbol and the text.
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.body)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(MagHopThemedStyle.accent)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// One row of Recent deliveries: the method, the relay name under it, the time, and a chevron
/// when it opens the relay. At accessibility text sizes the time goes under the text.
struct DeliveryRow: View {
    let systemImage: String
    let title: String
    let subtitle: String?
    let time: String
    let opens: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The row.
    var body: some View {
        HStack(spacing: 10) {
            ContactRowSymbol(systemImage: systemImage)
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.body.weight(.semibold))
                    if let subtitle {
                        Text(verbatim: subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 8)
                }
                Text(time)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .opacity(opens ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: opens ? MagHopStyle.minimumTarget + 4 : 40, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The primary capsule for a navigation link (Open Connection), drawn like `MagHopPrimaryButton`
/// in Pop.
struct DeliveryPathPrimaryLinkStyle: ButtonStyle {
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The solid capsule.
    func makeBody(configuration: Configuration) -> some View {
        let colors = theme.palette(for: scheme)
        configuration.label
            .foregroundStyle(colors.actionText)
            .background(colors.action, in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule())
    }
}

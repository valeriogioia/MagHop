// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The rows of the saved servers in Connection and in Servers, in this device's display order
/// (`mvp-svOrder`, design/shared/server-order.js). A tap opens a server; with two or more,
/// holding a row for 350 ms lifts it to drag it elsewhere. Moving rows changes only what the
/// lists show, never the connections.
struct ServerReorderList<Row: View>: View {
    let servers: ServersModel
    /// The content of a row.
    @ViewBuilder let row: (ServerEntry) -> Row

    @ViewState private var host = ServerListHost()
    @ViewState private var heights: [UUID: CGFloat] = [:]
    @ViewState private var drag: ServerRowDrag?
    /// The extra scale of the pick-up, back to 1 once the row is lifted.
    @ViewState private var pickup: CGFloat = 1
    /// The row that was just dropped or moved, for a moment.
    @ViewState private var landing: UUID?
    @ViewState private var hint = ServerRowLift.none
    /// Counts what the user does in the list, which stops the hint.
    @ViewState private var interactions = 0
    /// Whether the end of a drag must not also open the server.
    @ViewState private var ignoresTaps = false
    /// Tells the latest drag's late clean-up from an earlier one's.
    @ViewState private var dragCount = 0
    /// Whether a server's details or another screen covers the list, which then neither lifts a
    /// row nor plays the hint.
    @ViewState private var isCovered = false
    @FocusState private var focused: UUID?
    #if os(macOS)
    @GestureState private var isPressing = false
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.pushRoute) private var pushRoute

    /// How long a row is held before it lifts.
    static var holdDuration: TimeInterval { 0.35 }
    /// How far the pointer may move before the hold is a scroll instead.
    static var holdMovement: CGFloat { 8 }

    /// The rows with the insertion line over them.
    var body: some View {
        let entries = servers.displayedServers
        let layout = dragLayout
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, server in
                rowView(server, index: index, layout: layout)
            }
        }
        .overlay(alignment: .top) {
            if let drag, let layout {
                Capsule()
                    .fill(MagHopThemedStyle.accent)
                    .frame(height: 3)
                    .padding(.horizontal, 12)
                    .offset(y: layout.slotTop(target: drag.target))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
            }
        }
        .modifier(holdGesture)
        .onChange(of: entries.map(\.id)) { _, ids in
            // Another window changed the list: the positions of this drag no longer hold.
            if let drag, drag.ids != ids { endDrag(saves: false) }
        }
        .onAppear { isCovered = false }
        .onDisappear {
            isCovered = true
            endDrag(saves: false)
        }
        .task(id: hintCondition) { await playHint() }
        #if DEBUG
        .onChange(of: heights, initial: true) { holdForScreenshot() }
        #endif
    }

    // MARK: - Rows

    /// One server: its button with the cues of the drag and of the hint.
    private func rowView(_ server: ServerEntry, index: Int, layout: ServerDragLayout?) -> some View {
        let isDragged = drag?.id == server.id
        let lift: ServerRowLift = isDragged ? .dragged : (index == 0 ? hint : .none)
        let isLanding = landing == server.id
        return Button {
            open(server.id)
        } label: {
            row(server)
                .environment(\.serverRowShowsGrip, lift.showsGrip)
        }
        .buttonStyle(ServerRowButtonStyle(
            compresses: servers.canReorder && !reduceMotion, isLifted: isDragged, pressed: { interactions += 1 }
        ))
        .accessibilityHint("Shows the server's details")
        .accessibilityActions {
            if servers.canMove(server.id, by: -1) {
                Button("Move up") { move(server.id, by: -1) }
            }
            if servers.canMove(server.id, by: 1) {
                Button("Move down") { move(server.id, by: 1) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[server.id] = $0 }
        .modifier(ServerRowLiftStyle(lift: lift, isLanding: isLanding, animatesLift: !reduceMotion))
        .scaleEffect(isDragged && !reduceMotion ? pickup : 1)
        .overlay(alignment: .top) {
            Divider()
                .magHopGroupDividerInsets(leading: 56)
                .opacity(showsDivider(index: index, isDragged: isDragged, layout: layout) ? 1 : 0)
        }
        .modifier(ServerRowKeys(id: server.id, focused: $focused, open: { open(server.id) }, move: { move(server.id, by: $0) }))
        .modifier(ServerRowMenu(
            isEnabled: servers.canReorder,
            canMoveUp: servers.canMove(server.id, by: -1),
            canMoveDown: servers.canMove(server.id, by: 1),
            opened: { interactions += 1 },
            move: { move(server.id, by: $0) }
        ))
        // The dragged row follows the pointer at once; everything else about it may animate.
        .transaction { if isDragged { $0.animation = nil } } body: {
            $0.offset(y: offset(index: index, isDragged: isDragged, layout: layout) + lift.drop)
        }
        .zIndex(isDragged ? 2 : (isLanding || lift != .none ? 1 : 0))
    }

    /// Whether the line above a row shows: not above the first one, nor above the lifted one.
    private func showsDivider(index: Int, isDragged: Bool, layout: ServerDragLayout?) -> Bool {
        guard let drag, let layout else { return index > 0 }
        let shift = layout.shift(of: index, target: drag.target)
        return !isDragged && index + (shift > 0 ? 1 : shift < 0 ? -1 : 0) > 0
    }

    /// How far a row is from its place: the dragged row follows the pointer, or waits in the
    /// free slot under Reduce Motion, and the others make room.
    private func offset(index: Int, isDragged: Bool, layout: ServerDragLayout?) -> CGFloat {
        guard let drag, let layout else { return 0 }
        if isDragged, !reduceMotion {
            return layout.clamped(drag.translation)
        }
        return layout.shift(of: index, target: drag.target)
    }

    /// Opens a server's details, unless the touch was a drag.
    private func open(_ id: UUID) {
        interactions += 1
        guard drag == nil, !ignoresTaps else { return }
        pushRoute?(.serverDetail(id))
    }

    // MARK: - Dragging

    /// The hold and drag of this platform.
    private var holdGesture: some ViewModifier {
        #if os(macOS)
        ServerHoldModifier(host: host, gesture: mouseHold, isPressing: isPressing, isEnabled: servers.canReorder) {
            // The system took the press away: nothing is saved.
            host.press?.isOver = true
            host.press = nil
            endDrag(saves: false)
        }
        #else
        ServerHoldModifier(host: host, isEnabled: servers.canReorder) { phase, y in
            switch phase {
            case .began: beginDrag(at: y)
            case .moved: moveDrag(to: y)
            case .ended: endDrag(saves: true)
            case .cancelled: endDrag(saves: false)
            }
        }
        #endif
    }

    #if os(macOS)
    /// The mouse: a press that stays within a few points for 350 ms becomes the drag.
    private var mouseHold: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(ServerListHost.space))
            .updating($isPressing) { _, isPressing, _ in isPressing = true }
            .onChanged { value in
                guard let press = host.press else {
                    startPress(at: value.startLocation.y)
                    return
                }
                press.y = value.location.y
                if drag != nil {
                    moveDrag(to: press.y)
                } else if hypot(value.translation.width, value.translation.height) > Self.holdMovement {
                    press.isOver = true
                }
            }
            .onEnded { value in
                if drag != nil {
                    moveDrag(to: value.location.y)
                    endDrag(saves: true)
                }
                host.press?.isOver = true
                host.press = nil
            }
    }

    /// Lifts the row under a new press once it was held long enough.
    private func startPress(at y: CGFloat) {
        let press = ServerRowPress(y: y)
        host.press = press
        Task {
            try? await Task.sleep(for: .seconds(Self.holdDuration))
            guard !press.isOver else { return }
            press.isOver = true
            beginDrag(at: press.y)
        }
    }
    #endif

    /// The row geometry of the current drag, from the heights the rows have now.
    private var dragLayout: ServerDragLayout? {
        guard let drag, let source = drag.ids.firstIndex(of: drag.id) else { return nil }
        return ServerDragLayout(heights: drag.ids.map { heights[$0] ?? 0 }, source: source)
    }

    /// Lifts the row at `y`, in the coordinates of the list.
    private func beginDrag(at y: CGFloat) {
        let ids = servers.displayedServers.map(\.id)
        guard drag == nil, !isCovered, ids.count > 1,
              let index = ServerDragLayout.row(at: y, heights: ids.map { heights[$0] ?? 0 }) else { return }
        interactions += 1
        ignoresTaps = true
        dragCount += 1
        withAnimation(motion(.easeOut(duration: 0.16))) {
            hint = .none
            drag = ServerRowDrag(id: ids[index], ids: ids, startY: y, y: y, target: index)
        }
        withAnimation(motion(.easeOut(duration: 0.1))) { pickup = 1.027 }
        let current = dragCount
        Task {
            try? await Task.sleep(for: .seconds(0.1))
            withAnimation(motion(.easeOut(duration: 0.12))) { pickup = 1 }
            // Near the edges of the screen the list scrolls under the held row.
            while drag != nil, dragCount == current {
                if let drag, case let scrolled = host.scrollNearEdge(pointer: drag.y), scrolled != 0 {
                    moveDrag(to: drag.y + scrolled)
                }
                try? await Task.sleep(for: .seconds(1.0 / 60))
            }
        }
        host.beginDrag { endDrag(saves: false) }
    }

    /// Moves the lifted row with the pointer, and its neighbors when it reaches a new position.
    private func moveDrag(to y: CGFloat) {
        guard drag != nil else { return }
        drag?.y = y
        guard let layout = dragLayout, let translation = drag?.translation else { return }
        let target = layout.target(for: translation)
        guard target != drag?.target else { return }
        withAnimation(motion(.timingCurve(0.2, 0.8, 0.25, 1, duration: 0.19))) {
            drag?.target = target
        }
    }

    /// Drops the lifted row at its new position and saves the order, or puts it back.
    private func endDrag(saves: Bool) {
        guard let ended = drag else { return }
        host.endDrag()
        var announcement: String?
        land(ended.id) {
            if saves {
                announcement = servers.move(ended.id, to: ended.target)
            }
            drag = nil
        }
        if let announcement {
            finishMove(ended.id, announcement: announcement)
        }
        // A click or a tap that ends with the drag must not open the server as well, however long
        // the finger stays down after Escape.
        let current = dragCount
        Task {
            while host.isHolding, dragCount == current {
                try? await Task.sleep(for: .seconds(0.05))
            }
            try? await Task.sleep(for: .seconds(0.55))
            if dragCount == current { ignoresTaps = false }
        }
    }

    /// Moves a row by one place: Move up, Move down, and Option with an arrow key.
    private func move(_ id: UUID, by offset: Int) {
        guard drag == nil else { return }
        interactions += 1
        var announcement: String?
        land(id) { announcement = servers.move(id, by: offset) }
        if let announcement {
            finishMove(id, announcement: announcement)
        }
    }

    /// Keeps the focus and the moved row in view, and says once where the row is now.
    private func finishMove(_ id: UUID, announcement: String) {
        focused = id
        let order = servers.displayedServers.map(\.id)
        if let index = order.firstIndex(of: id) {
            let top = order.prefix(index).reduce(0) { $0 + (heights[$1] ?? 0) }
            host.reveal(top: top, height: heights[id] ?? 0, animated: !reduceMotion)
        }
        AccessibilityNotification.Announcement(announcement).post()
    }

    /// Runs a change that settles a row into place, with a short tint on it.
    private func land(_ id: UUID, change: () -> Void) {
        let settle = motion(.easeOut(duration: 0.35))
        withAnimation(settle, change)
        guard !reduceMotion else { return }
        landing = id
        Task {
            withAnimation(settle) {
                if landing == id { landing = nil }
            }
        }
    }

    /// An animation, or none under Reduce Motion.
    private func motion(_ animation: Animation) -> Animation? {
        reduceMotion ? nil : animation
    }

    // MARK: - Hint

    /// What the hint depends on: a change starts its wait again.
    private var hintCondition: [Bool] {
        [servers.canReorder, reduceMotion, scenePhase == .active, !isCovered]
    }

    /// Shows once per device that rows can be dragged: the first one lifts, reveals its grip,
    /// and settles. Anything the user does stops it, and then it can play another time.
    private func playHint() async {
        let state = ServerOrderHint()
        guard scenePhase == .active, !isCovered, drag == nil,
              state.shouldPlay(serverCount: servers.servers.count, reduceMotion: reduceMotion) else { return }
        let start = interactions
        guard await waitUndisturbed(ServerOrderHint.delay, since: start) else { return }
        // 1.15 s in all: press, lift, hold, settle.
        for (lift, duration, pause) in [
            (ServerRowLift.pressed, 0.207, 0.207), (.hinted, 0.276, 0.552), (.none, 0.391, 0.391),
        ] {
            withAnimation(.easeInOut(duration: duration)) { hint = lift }
            guard await waitUndisturbed(pause, since: start) else {
                withAnimation(.easeOut(duration: 0.15)) { hint = .none }
                return
            }
        }
        state.markShown()
    }

    /// Waits, checking often, until the time is over.
    ///
    /// - Returns: false as soon as the user touches the list or scrolls, or the task ends.
    private func waitUndisturbed(_ duration: TimeInterval, since start: Int) async -> Bool {
        let end = ContinuousClock.now + .seconds(duration)
        while ContinuousClock.now < end {
            try? await Task.sleep(until: min(end, .now + .milliseconds(50)))
            guard !Task.isCancelled, interactions == start, !host.isScrolling else { return false }
        }
        return true
    }

    #if DEBUG
    /// Shows the second row lifted over the first, as on the boards (`--screen server-order`),
    /// until Escape.
    private func holdForScreenshot() {
        let ids = servers.displayedServers.map(\.id)
        guard ServerOrderScreenshot.isRequested, dragCount == 0, drag == nil, ids.count > 1, ids.allSatisfy({ heights[$0] != nil }) else { return }
        drag = ServerRowDrag(id: ids[1], ids: ids, startY: 0, y: -0.87 * (heights[ids[0]] ?? 0), target: 0)
        dragCount += 1
        Task {
            // Once the screen is in place, so that the keyboard can go to the list.
            try? await Task.sleep(for: .seconds(1.5))
            host.beginDrag { endDrag(saves: false) }
        }
    }
    #endif
}

/// A server row being dragged.
private struct ServerRowDrag {
    let id: UUID
    /// The display order when the drag began.
    let ids: [UUID]
    let startY: CGFloat
    /// The pointer, in the coordinates of the list.
    var y: CGFloat
    /// The position the row takes when released now.
    var target: Int

    /// How far the pointer moved.
    var translation: CGFloat { y - startY }
}

/// How far a row is lifted from the list.
private enum ServerRowLift {
    case none
    /// The start of the hint: slightly smaller.
    case pressed
    /// The hint: a little lower, outlined, with the grip.
    case hinted
    /// The dragged row.
    case dragged

    /// Whether the grip replaces the chevron.
    var showsGrip: Bool { self == .hinted || self == .dragged }
    /// The size of the row.
    var scale: CGFloat {
        switch self {
        case .none: 1
        case .pressed: 0.97
        case .hinted: 0.98
        case .dragged: 0.983
        }
    }
    /// How far the hint moves the row down.
    var drop: CGFloat { self == .hinted ? 7 : 0 }
}

/// The surface, outline, shadow and grip of a lifted row, and the tint of one that landed.
private struct ServerRowLiftStyle: ViewModifier {
    let lift: ServerRowLift
    let isLanding: Bool
    /// Whether the row changes size and casts a shadow; not under Reduce Motion.
    let animatesLift: Bool

    /// The row in its current state.
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: lift == .hinted ? 14 : 15, style: .continuous)
        let isRaised = lift.showsGrip
        content
            .background {
                shape.fill(MagHopThemedStyle.accent).opacity(isLanding ? 0.19 : 0)
                shape.fill(MagHopSurface.group)
                    .shadow(
                        color: Color(red: 0.063, green: 0.086, blue: 0.184).opacity(animatesLift ? (lift == .hinted ? 0.14 : 0.22) : 0),
                        radius: lift == .hinted ? 6 : 7.5, y: lift == .hinted ? 5 : 6
                    )
                    .overlay { shape.fill(MagHopThemedStyle.accent).opacity(lift == .dragged ? 0.07 : 0) }
                    .opacity(isRaised ? 1 : 0)
            }
            .overlay {
                shape.strokeBorder(MagHopThemedStyle.accent, lineWidth: 2)
                    .opacity(isRaised ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .trailing) {
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        Capsule().frame(width: 18, height: 2)
                    }
                }
                .foregroundStyle(MagHopThemedStyle.accent)
                .padding(.trailing, 13)
                .opacity(isRaised ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .scaleEffect(isLanding ? 0.965 : (animatesLift ? lift.scale : 1))
    }
}

/// A server row's button: it gives way slightly while a hold may begin, or fades when rows
/// can't be moved or motion is reduced.
private struct ServerRowButtonStyle: ButtonStyle {
    let compresses: Bool
    let isLifted: Bool
    /// Runs when a press begins.
    let pressed: () -> Void

    /// The label in its pressed state.
    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed && !isLifted
        configuration.label
            .opacity(isPressed && !compresses ? 0.6 : 1)
            .scaleEffect(isPressed && compresses ? 0.958 : 1)
            // A quick tap ends before the row gives way.
            .animation(compresses ? .easeOut(duration: 0.15).delay(isPressed ? 0.1 : 0) : nil, value: isPressed)
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { pressed() }
            }
    }
}

/// The keys of a focused server row: Option with an arrow moves it.
private struct ServerRowKeys: ViewModifier {
    let id: UUID
    let focused: FocusState<UUID?>.Binding
    /// Opens the server, for Return and Space on iPad (the Mac's button has them).
    let open: () -> Void
    /// Moves the row by an offset.
    let move: (Int) -> Void

    /// The row with its keys.
    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .focusable()
            .focused(focused, equals: id)
            .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                open()
                return .handled
            }
            #else
            .focused(focused, equals: id)
            #endif
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                guard press.modifiers.contains(.option) else { return .ignored }
                move(press.key == .upArrow ? -1 : 1)
                return .handled
            }
    }
}

extension EnvironmentValues {
    /// Whether the grip of a lifted server row takes the place of its chevron.
    @Entry var serverRowShowsGrip = false
}

#if DEBUG
/// Whether the server lists show a row held in the middle of a drag (`--screen server-order`
/// and `server-order-connection`, mock engine, debug screenshots).
@MainActor
enum ServerOrderScreenshot {
    /// Set at launch.
    static var isRequested = false
}
#endif

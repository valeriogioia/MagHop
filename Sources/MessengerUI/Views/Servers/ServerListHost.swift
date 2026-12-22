// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The platform side of `ServerReorderList`: the hold that lifts a row, Escape during a drag,
// scrolling at the edges, and the secondary click.

/// Reaches the scroll view and the keyboard around the server rows.
@MainActor
final class ServerListHost {
    /// The coordinate space of the rows, which the host view fills.
    nonisolated static let space = "server-rows"
    /// How close to an edge of the scroll view the pointer scrolls it, and by how much a frame.
    private static let edge: CGFloat = 28
    private static let step: CGFloat = 6

    /// The view behind the rows.
    fileprivate weak var view: ServerListHostView.PlatformView?

    #if canImport(UIKit)
    /// The scroll view around the rows.
    private var scrollView: UIScrollView? {
        var ancestor = view?.superview
        while let current = ancestor {
            if let scrollView = current as? UIScrollView { return scrollView }
            ancestor = current.superview
        }
        return nil
    }

    /// Whether the user scrolls the screen now.
    var isScrolling: Bool {
        scrollView.map { $0.isDragging || $0.isDecelerating } ?? false
    }

    /// Whether the finger that lifted a row is still down, also after Escape put the row back.
    var isHolding: Bool {
        guard let hold = view?.hold else { return false }
        return hold.state == .began || hold.state == .changed
    }

    /// Keeps the screen still under the lifted row, and gives Escape to `cancel`.
    func beginDrag(cancel: @escaping () -> Void) {
        scrollView?.panGestureRecognizer.isEnabled = false
        view?.cancel = cancel
        view?.becomeFirstResponder()
    }

    /// Gives scrolling and the keyboard back.
    func endDrag() {
        scrollView?.panGestureRecognizer.isEnabled = true
        view?.cancel = nil
        view?.resignFirstResponder()
    }

    /// Scrolls one step while the pointer is near the top or the bottom of the screen.
    ///
    /// - Returns: How far the rows moved under the pointer.
    func scrollNearEdge(pointer: CGFloat) -> CGFloat {
        guard let view, let scrollView else { return 0 }
        let y = view.convert(CGPoint(x: 0, y: pointer), to: scrollView).y
        let inset = scrollView.adjustedContentInset
        let top = scrollView.contentOffset.y + inset.top
        let bottom = scrollView.contentOffset.y + scrollView.bounds.height - inset.bottom
        let lowest = max(-inset.top, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
        let step = y < top + Self.edge ? -Self.step : y > bottom - Self.edge ? Self.step : 0
        let offset = min(max(scrollView.contentOffset.y + step, -inset.top), lowest)
        let moved = offset - scrollView.contentOffset.y
        guard step != 0, moved * step > 0 else { return 0 }
        scrollView.contentOffset.y = offset
        return moved
    }

    /// Scrolls just enough to show a row.
    func reveal(top: CGFloat, height: CGFloat, animated: Bool) {
        guard let view, let scrollView else { return }
        let row = CGRect(x: 0, y: top, width: view.bounds.width, height: height)
        scrollView.scrollRectToVisible(view.convert(row, to: scrollView), animated: animated)
    }
    #else
    private var escapeMonitor: Any?

    /// Whether the user scrolls the screen now; the Mac does not tell.
    var isScrolling: Bool { false }

    /// The press of the mouse on the rows, from its start until SwiftUI ends or cancels it.
    var press: ServerRowPress?

    /// Whether the press that lifted a row is still down, also after Escape put the row back.
    var isHolding: Bool { press != nil }

    /// Gives Escape to `cancel`, before it can close a sheet or a window.
    func beginDrag(cancel: @escaping () -> Void) {
        endDrag()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated(cancel)
            return nil
        }
    }

    /// Gives the keyboard back.
    func endDrag() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
        }
        escapeMonitor = nil
    }

    /// Scrolls one step while the pointer is near the top or the bottom of the screen.
    ///
    /// - Returns: How far the rows moved under the pointer.
    func scrollNearEdge(pointer: CGFloat) -> CGFloat {
        guard let view, let scrollView = view.enclosingScrollView, let document = scrollView.documentView else { return 0 }
        let clip = scrollView.contentView
        let point = view.convert(CGPoint(x: 0, y: pointer), to: clip)
        // Distances from the top edge on screen, whichever way the views are flipped.
        let fromTop = clip.isFlipped ? point.y - clip.bounds.minY : clip.bounds.maxY - point.y
        let insets = scrollView.contentInsets
        let step = fromTop < insets.top + Self.edge ? -Self.step
            : fromTop > clip.bounds.height - insets.bottom - Self.edge ? Self.step : 0
        guard step != 0 else { return 0 }
        var bounds = clip.bounds
        bounds.origin.y += document.isFlipped ? step : -step
        let allowed = clip.constrainBoundsRect(bounds)
        let moved = (allowed.minY - clip.bounds.minY) * (document.isFlipped ? 1 : -1)
        guard moved * step > 0 else { return 0 }
        clip.scroll(to: allowed.origin)
        scrollView.reflectScrolledClipView(clip)
        return moved
    }

    /// Scrolls just enough to show a row.
    func reveal(top: CGFloat, height: CGFloat, animated: Bool) {
        guard let view else { return }
        view.scrollToVisible(CGRect(x: 0, y: top, width: view.bounds.width, height: height))
    }
    #endif
}

#if canImport(UIKit)
/// The view behind the server rows: the coordinates of the hold, and Escape during a drag.
struct ServerListHostView: UIViewRepresentable {
    let host: ServerListHost
    /// Whether rows can be held: not with a single server.
    let isEnabled: Bool
    let onHold: (ServerHoldModifier.Phase, CGFloat) -> Void

    /// Makes the view.
    func makeUIView(context: Context) -> PlatformView {
        let view = PlatformView()
        view.backgroundColor = .clear
        host.view = view
        return view
    }

    /// Keeps the host's reference and the current actions.
    func updateUIView(_ view: PlatformView, context: Context) {
        host.view = view
        view.onHold = onHold
        if view.hold.isEnabled != isEnabled {
            view.hold.isEnabled = isEnabled
        }
    }

    /// Holds the long press of the rows, and takes the keyboard while a row is lifted, so Escape
    /// cancels the drag and not the sheet.
    ///
    /// The long press sits on the scroll view: attached to the rows through SwiftUI, their
    /// buttons kept it from ever starting.
    final class PlatformView: UIView, UIGestureRecognizerDelegate {
        /// Cancels the drag; nil without one.
        var cancel: (() -> Void)?
        /// Runs for every step of the hold, with the finger's height in the list.
        var onHold: ((ServerHoldModifier.Phase, CGFloat) -> Void)?
        /// The hold of 350 ms; a finger that moves earlier scrolls instead.
        private(set) lazy var hold: UILongPressGestureRecognizer = {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdChanged))
            hold.minimumPressDuration = 0.35
            hold.allowableMovement = 8
            hold.delegate = self
            return hold
        }()

        /// Moves the long press to the scroll view around the rows.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            hold.view?.removeGestureRecognizer(hold)
            guard window != nil else { return }
            var ancestor = superview
            while let current = ancestor, !(current is UIScrollView) { ancestor = current.superview }
            ancestor?.addGestureRecognizer(hold)
        }

        /// Takes only touches on the rows.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            bounds.contains(touch.location(in: self))
        }

        /// Runs beside the press of a row's button, but never beside a scroll or a swipe back.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            !(other is UIPanGestureRecognizer)
        }

        /// Reports the steps of the drag.
        @objc private func holdChanged() {
            let y = hold.location(in: self).y
            switch hold.state {
            case .began: onHold?(.began, y)
            case .changed: onHold?(.moved, y)
            case .ended:
                onHold?(.moved, y)
                onHold?(.ended, y)
            case .cancelled, .failed: onHold?(.cancelled, y)
            default: break
            }
        }

        override var canBecomeFirstResponder: Bool { cancel != nil }

        /// Escape, ahead of any other command.
        override var keyCommands: [UIKeyCommand]? {
            let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancelDrag))
            escape.wantsPriorityOverSystemBehavior = true
            return [escape]
        }

        /// Puts the row back.
        @objc private func cancelDrag() {
            cancel?()
        }
    }
}

/// A hold of 350 ms on the server rows, then the drag. An earlier scroll wins: the hold fails as
/// soon as the finger moves.
struct ServerHoldModifier: ViewModifier {
    /// What the finger does.
    enum Phase {
        case began, moved, ended, cancelled
    }

    let host: ServerListHost
    let isEnabled: Bool
    /// Runs for every step, with the finger's height in the list.
    let onChange: (Phase, CGFloat) -> Void

    /// The rows with the hold.
    func body(content: Content) -> some View {
        content.background { ServerListHostView(host: host, isEnabled: isEnabled, onHold: onChange) }
    }
}

/// Move up and Move down on a secondary click with a pointer. A touch never opens this menu:
/// holding a row drags it.
struct ServerRowMenu: ViewModifier {
    let isEnabled: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    /// Runs when the menu opens.
    let opened: () -> Void
    /// Moves the row by an offset.
    let move: (Int) -> Void

    /// The row with its menu.
    func body(content: Content) -> some View {
        content.overlay {
            if isEnabled {
                SecondaryClickMenu(menu: self)
                    .accessibilityHidden(true)
            }
        }
    }

    /// A clear view that only a secondary click can hit.
    private struct SecondaryClickMenu: UIViewRepresentable {
        let menu: ServerRowMenu

        /// Makes the view with its menu.
        func makeUIView(context: Context) -> MenuView {
            let view = MenuView()
            view.addInteraction(UIContextMenuInteraction(delegate: view))
            view.menu = menu
            return view
        }

        /// Keeps the current moves.
        func updateUIView(_ view: MenuView, context: Context) {
            view.menu = menu
        }
    }

    /// The view and the source of its menu.
    private final class MenuView: UIView, UIContextMenuInteractionDelegate {
        var menu: ServerRowMenu?

        /// Lets everything but a secondary click through to the row.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard event?.buttonMask.contains(.secondary) == true else { return nil }
            return super.hitTest(point, with: event)
        }

        /// The two moves, disabled at the ends of the list.
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let menu else { return nil }
            menu.opened()
            return UIContextMenuConfiguration(actionProvider: { _ in
                UIMenu(children: [
                    UIAction(title: "Move up", image: UIImage(systemName: "arrow.up"), attributes: menu.canMoveUp ? [] : .disabled) { _ in
                        menu.move(-1)
                    },
                    UIAction(title: "Move down", image: UIImage(systemName: "arrow.down"), attributes: menu.canMoveDown ? [] : .disabled) { _ in
                        menu.move(1)
                    },
                ])
            })
        }
    }
}
#else
/// The view behind the server rows, which finds their scroll view.
struct ServerListHostView: NSViewRepresentable {
    let host: ServerListHost

    /// Makes the view.
    func makeNSView(context: Context) -> PlatformView {
        let view = PlatformView()
        host.view = view
        return view
    }

    /// Keeps the host's reference.
    func updateNSView(_ view: PlatformView, context: Context) {
        host.view = view
    }

    /// A view with its origin at the top, like the rows.
    final class PlatformView: NSView {
        override var isFlipped: Bool { true }
    }
}

/// A press of the mouse on the server rows, until it lifts a row or ends.
@MainActor
final class ServerRowPress {
    /// The pointer, in the coordinates of the list.
    var y: CGFloat
    /// Whether this press can no longer lift a row.
    var isOver = false

    /// Creates a press.
    init(y: CGFloat) {
        self.y = y
    }
}

/// The hold and drag with the mouse, beside the click of the rows.
struct ServerHoldModifier<Hold: Gesture>: ViewModifier {
    let host: ServerListHost
    let gesture: Hold
    let isPressing: Bool
    let isEnabled: Bool
    /// Runs when the press is over, also when the system cancelled it.
    let released: () -> Void

    /// The rows with the gesture.
    func body(content: Content) -> some View {
        content
            .background { ServerListHostView(host: host) }
            .coordinateSpace(.named(ServerListHost.space))
            .simultaneousGesture(gesture, isEnabled: isEnabled)
            .onChange(of: isPressing) { _, isPressing in
                // After the gesture's own end, which saves.
                if !isPressing { Task { released() } }
            }
    }
}

/// Move up and Move down on a secondary click.
struct ServerRowMenu: ViewModifier {
    let isEnabled: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    /// Runs when the menu opens; the Mac does not tell.
    let opened: () -> Void
    /// Moves the row by an offset.
    let move: (Int) -> Void

    /// The row with its menu.
    func body(content: Content) -> some View {
        content.contextMenu {
            if isEnabled {
                Button("Move up", systemImage: "arrow.up") { move(-1) }
                    .disabled(!canMoveUp)
                Button("Move down", systemImage: "arrow.down") { move(1) }
                    .disabled(!canMoveDown)
            }
        }
    }
}
#endif

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// Pushes a screen on the navigation stack that shows a view, called like a function: for the
/// screens that a `NavigationLink(value:)` cannot open, such as those that follow a save.
///
/// Every screen that can lead to another `MainRoute` must itself be a route in the path of its
/// stack. SwiftUI keeps a screen pushed with `navigationDestination(item:)` or with the view of a
/// `NavigationLink` out of the path, and then the routes pushed over it never show. Only screens
/// that lead no further may use those (`RoutePushTests` lists them).
struct PushRoute {
    /// Adds the route to the path of the stack.
    let push: (MainRoute) -> Void

    /// Runs `push` for every route.
    init(push: @escaping (MainRoute) -> Void) {
        self.push = push
    }

    /// Adds the routes to `path`. A second tap during the push does not open the same screen twice.
    init(on path: Binding<[MainRoute]>) {
        push = { route in
            if path.wrappedValue.last != route { path.wrappedValue.append(route) }
        }
    }

    /// Pushes `route` over the present screen.
    func callAsFunction(_ route: MainRoute) {
        push(route)
    }
}

extension EnvironmentValues {
    /// Pushes a route on the stack that shows the view; nil outside the app's stacks.
    @Entry var pushRoute: PushRoute?
}

extension View {
    /// Lets the screens of a stack push routes on its `path`.
    func pushesRoutes(on path: Binding<[MainRoute]>) -> some View {
        environment(\.pushRoute, PushRoute(on: path))
    }
}

// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
@testable import MessengerUI
import Testing

/// Where the search of active peers goes when it ends, and which person a live list follows.
@MainActor
@Suite struct ActivePeerSearchPlaceTests {
    /// A field that showed where the search began brings the screen back there.
    @Test func endsWhereItBegan() {
        let place = ActivePeerSearchPlace()
        place.fieldTop = 400
        place.start = 120
        #expect(place.destination(viewport: 600, gap: 8) == 120)
    }

    /// A field below the edge, or one scrolled under the bar, ends below the bar.
    @Test(arguments: [0, 500] as [CGFloat])
    func endsAtTheFieldWhenItWasOutOfView(start: CGFloat) {
        let place = ActivePeerSearchPlace()
        place.fieldTop = start == 0 ? 660 : 400
        place.start = start
        #expect(place.destination(viewport: 650, gap: 8) == place.fieldTop - 8)
    }

    /// People being read stay in view after Done.
    @Test func endsAtThePeopleBeingRead() {
        let place = ActivePeerSearchPlace()
        place.fieldTop = 400
        place.start = 120
        place.resultsOffset = 250
        #expect(place.destination(viewport: 600, gap: 8) == 642)
    }

    /// The rows of a list, 50 points each under a heading of 30.
    private func places(_ rows: [UInt8], offset: CGFloat) -> ActivePeerRowPlaces {
        let places = ActivePeerRowPlaces()
        places.offset = offset
        report(rows, to: places)
        return places
    }

    /// Lays the rows out.
    private func report(_ rows: [UInt8], to places: ActivePeerRowPlaces) {
        for (index, row) in rows.enumerated() {
            places.report(CGRect(x: 0, y: 30 + CGFloat(index) * 50, width: 300, height: 50), of: Data([row]))
        }
    }

    /// A person heard above the first one in view scrolls the list by one row.
    @Test func followsTheFirstPersonInView() {
        let places = places([1, 2, 3, 4], offset: 90)
        var moved: [CGFloat] = []
        places.move = { moved.append($0) }
        places.keep(among: [Data([9]), Data([1]), Data([2]), Data([3]), Data([4])])
        report([9, 1, 2, 3, 4], to: places)
        #expect(moved == [140])
    }

    /// When the person at the top leaves, the next one keeps their place.
    @Test func followsTheNextPersonWhenTheFirstLeaves() {
        let places = places([1, 2, 3, 4], offset: 90)
        var moved: [CGFloat] = []
        places.move = { moved.append($0) }
        places.keep(among: [Data([1]), Data([3]), Data([4])])
        report([1, 3, 4], to: places)
        #expect(moved == [40])
    }

    /// At the top of the list a new person shows, and nothing scrolls.
    @Test func staysAtTheTop() {
        let places = places([1, 2, 3], offset: 0)
        var moved: [CGFloat] = []
        places.move = { moved.append($0) }
        places.keep(among: [Data([9]), Data([1]), Data([2]), Data([3])])
        report([9, 1, 2, 3], to: places)
        #expect(moved.isEmpty)
    }

    /// A finger on the list decides where it goes.
    @Test func leavesAMovingListAlone() {
        let places = places([1, 2, 3, 4], offset: 90)
        var moved: [CGFloat] = []
        places.move = { moved.append($0) }
        places.isMoving = true
        places.keep(among: [Data([9]), Data([1]), Data([2]), Data([3]), Data([4])])
        report([9, 1, 2, 3, 4], to: places)
        #expect(moved.isEmpty)
    }

    /// A personal status that comes above the first person in view makes its row higher, and the
    /// list scrolls by as much.
    @Test func followsWhenARowAboveGrows() {
        let places = places([1, 2, 3, 4], offset: 90)
        var moved: [CGFloat] = []
        places.move = { moved.append($0) }
        places.keepForNewHeight()
        places.report(CGRect(x: 0, y: 30, width: 300, height: 68), of: Data([1]))
        for row in 2...4 as ClosedRange<UInt8> {
            places.report(CGRect(x: 0, y: 48 + CGFloat(row - 1) * 50, width: 300, height: 50), of: Data([row]))
        }
        #expect(moved == [108])
    }
}

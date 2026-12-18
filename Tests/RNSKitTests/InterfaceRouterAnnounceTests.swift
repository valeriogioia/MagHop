// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("InterfaceRouter announces and path requests")
struct InterfaceRouterAnnounceTests {
    typealias F = RouterFixture

    let own = F.hash(0x5A)

    /// `start` plus `seconds`.
    func at(_ seconds: TimeInterval) -> Date {
        F.start.addingTimeInterval(seconds)
    }

    @Test("The record follows check_and_update: six announces within the hour, the seventh is blocked")
    func referenceRateTable() {
        let limit = AnnounceRateLimit.reference
        var record = AnnounceRateRecord(lastAccepted: at(0))
        for index in 1 ... 5 {
            let result = record.checked(at: at(TimeInterval(index * 60)), limit: limit)
            #expect(!result.blocked, "announce \(index + 1)")
            #expect(result.record.violations == index)
            record = result.record
        }
        let seventh = record.checked(at: at(360), limit: limit)
        #expect(seventh.blocked)
        #expect(seventh.record.violations == 6)
        #expect(seventh.record.blockedUntil == at(300 + 3600))
        #expect(seventh.record.lastAccepted == at(300), "a blocked announce does not move the last accepted time")
        // While blocked, everything is blocked and nothing changes.
        let during = seventh.record.checked(at: at(3000), limit: limit)
        #expect(during.blocked)
        #expect(during.record == seventh.record)
    }

    @Test("An announce at least one target apart pays back a violation")
    func payback() {
        let limit = AnnounceRateLimit.reference
        let record = AnnounceRateRecord(lastAccepted: at(0), violations: 3)
        let result = record.checked(at: at(3600), limit: limit)
        #expect(!result.blocked)
        #expect(result.record.violations == 2)
        #expect(result.record.lastAccepted == at(3600))
    }

    @Test("A penalty extends the block")
    func penalty() {
        let limit = AnnounceRateLimit(target: 600, grace: 0, penalty: 120)
        let record = AnnounceRateRecord(lastAccepted: at(0))
        let result = record.checked(at: at(10), limit: limit)
        #expect(result.blocked)
        #expect(result.record.blockedUntil == at(720))
    }

    @Test("Our announces stay under each node's limit: six now, then one per hour")
    func takeAnnounceRespectsLimit() {
        var router = F.router()
        router.interfaceDisconnected(F.beta)
        router.interfaceDisconnected(F.gamma)
        for index in 0 ..< 6 {
            let plan = router.takeAnnounce(for: own, at: at(TimeInterval(index * 60)))
            #expect(plan.send == [F.alpha], "announce \(index + 1)")
        }
        let seventh = router.takeAnnounce(for: own, at: at(400))
        #expect(seventh.send.isEmpty)
        #expect(seventh.deferred[F.alpha] == at(300 + 3600))
        #expect(!router.announceRates.allows(own, on: F.alpha, at: at(3899)))
        #expect(router.takeAnnounce(for: own, at: at(3900)).send == [F.alpha])
        // The deferred announce was not recorded, so the node never blocked us.
        #expect(router.announceRates.record(for: own, on: F.alpha)?.blockedUntil == .distantPast)
        #expect(router.announceRates.record(for: own, on: F.alpha)?.violations == 4)
    }

    @Test("Announcing once an hour or less never reaches the limit")
    func hourlyNeverBlocked() {
        var router = F.router()
        for index in 0 ..< 50 {
            let plan = router.takeAnnounce(for: own, at: at(TimeInterval(index) * 3600))
            #expect(plan.send == [F.alpha, F.beta, F.gamma])
            #expect(plan.deferred.isEmpty)
        }
    }

    @Test("All servers share one node's budget: the nodes of a backbone each hear every announce")
    func sharedBudget() {
        var router = F.router()
        router.interfaceDisconnected(F.gamma)
        for index in 0 ..< 6 {
            #expect(router.takeAnnounce(for: own, on: [F.alpha], at: at(TimeInterval(index))).send == [F.alpha])
        }
        // Beta never carried the announce, but the shared record is spent.
        let both = router.takeAnnounce(for: own, at: at(10))
        #expect(both.send.isEmpty)
        #expect(both.deferred[F.beta] == at(5 + 3600))
        #expect(both.deferred[F.alpha] == at(5 + 3600))
        // An offline server is not announced on, even when asked for.
        #expect(router.takeAnnounce(for: own, on: [F.gamma], at: at(20)).send.isEmpty)
        router.interfaceConnected(F.gamma)
        #expect(router.takeAnnounce(for: own, on: [F.gamma], at: at(30)).deferred[F.gamma] == at(5 + 3600))
        // Once the shared record allows it, every server gets it in one go, counted once.
        #expect(router.takeAnnounce(for: own, at: at(5 + 3600)).send == [F.alpha, F.beta, F.gamma])
        #expect(router.announceRates.record(for: own, on: InterfaceRouter.sharedAnnounceInterface)?.violations == 4)
    }

    @Test("Saved announce records merge into the router: newer ones win, damaged ones are bounded")
    func mergeRecords() {
        var saved = AnnounceRateTable()
        for index in 0 ..< 6 {
            saved.recordAnnounce(own, on: InterfaceRouter.sharedAnnounceInterface, at: at(TimeInterval(index)))
        }
        saved.recordAnnounce(own, on: F.alpha, at: at(5))
        var router = F.router()
        router.announceRates.merge(saved, at: at(60))
        let plan = router.takeAnnounce(for: own, at: at(60))
        #expect(plan.send.isEmpty, "the restored shared record holds the announce")
        #expect(plan.deferred[F.beta] == at(5 + 3600))
        // An older saved record does not replace a newer one.
        var older = AnnounceRateTable()
        older.recordAnnounce(own, on: F.alpha, at: at(-100))
        router.announceRates.merge(older, at: at(60))
        #expect(router.announceRates.record(for: own, on: F.alpha)?.lastAccepted == at(5))
        // A time in the future counts as now; an endless block is cut back to one target.
        var damaged = AnnounceRateTable()
        damaged.recordAnnounce(own, on: F.beta, at: at(0))
        for _ in 0 ..< 20 {
            damaged.recordAnnounce(own, on: F.beta, at: at(1))
        }
        var future = AnnounceRateTable(limit: AnnounceRateLimit(target: 1e9, grace: 0))
        future.recordAnnounce(own, on: F.gamma, at: at(1e6))
        future.recordAnnounce(own, on: F.gamma, at: at(1e6 + 1))
        var table = AnnounceRateTable()
        table.merge(damaged, at: at(2))
        table.merge(future, at: at(2))
        #expect(table.record(for: own, on: F.gamma)?.lastAccepted == at(2))
        #expect((table.record(for: own, on: F.gamma)?.blockedUntil ?? .distantFuture) <= at(2 + 3600))
        #expect((table.record(for: own, on: F.beta)?.violations ?? 99) <= AnnounceRateLimit.reference.grace + 1)
    }

    @Test("Removing a server forgets its announce records")
    func removeForgetsRates() {
        var router = F.router()
        router.takeAnnounce(for: own, at: at(0))
        #expect(router.announceRates.record(for: own, on: F.beta) != nil)
        router.removeInterface(F.beta)
        #expect(router.announceRates.record(for: own, on: F.beta) == nil)
        #expect(router.announceRates.record(for: own, on: F.alpha) != nil)
    }

    @Test("The announce records can be saved and restored")
    func codable() throws {
        var table = AnnounceRateTable()
        table.recordAnnounce(own, on: F.alpha, at: at(0))
        table.recordAnnounce(own, on: F.alpha, at: at(60))
        table.recordAnnounce(own, on: F.beta, at: at(60))
        let data = try JSONEncoder().encode(table)
        let restored = try JSONDecoder().decode(AnnounceRateTable.self, from: data)
        #expect(restored == table)
        #expect(restored.record(for: own, on: F.alpha)?.violations == 1)
    }

    @Test("Old records are culled; blocked ones are kept")
    func cull() {
        var table = AnnounceRateTable(limit: AnnounceRateLimit(target: 600, grace: 0))
        table.recordAnnounce(own, on: F.alpha, at: at(0))
        table.recordAnnounce(F.hash(0x01), on: F.beta, at: at(0))
        // Blocked: the second announce comes too soon with no grace.
        let blocked = table.recordAnnounce(F.hash(0x01), on: F.beta, at: at(10))
        #expect(blocked)
        table.cull(at: at(1300), retain: 1000)
        #expect(table.record(for: own, on: F.alpha) == nil)
        #expect(table.record(for: F.hash(0x01), on: F.beta) == nil, "the block ended at 600")
        table.recordAnnounce(own, on: F.alpha, at: at(2000))
        let blockedAgain = table.recordAnnounce(own, on: F.alpha, at: at(2001))
        #expect(blockedAgain)
        table.cull(at: at(2550), retain: 100)
        #expect(table.record(for: own, on: F.alpha) != nil, "still blocked until 2600")
    }

    @Test("The table keeps a bounded number of destinations per server")
    func boundedRecords() {
        var table = AnnounceRateTable(capacityPerInterface: 2)
        table.recordAnnounce(F.hash(0x01), on: F.alpha, at: at(0))
        table.recordAnnounce(F.hash(0x02), on: F.alpha, at: at(1))
        table.recordAnnounce(F.hash(0x03), on: F.alpha, at: at(2))
        #expect(table.record(for: F.hash(0x01), on: F.alpha) == nil)
        #expect(table.records[F.alpha]?.count == 2)
    }

    @Test("Path requests go to every online server, at most once per interval each")
    func pathRequests() {
        var router = F.router()
        let peer = F.hash(0xAB)
        router.interfaceDisconnected(F.gamma)
        #expect(router.takePathRequest(for: peer, at: at(0)) == [F.alpha, F.beta])
        #expect(router.takePathRequest(for: peer, at: at(19)).isEmpty)
        router.interfaceConnected(F.gamma)
        #expect(router.takePathRequest(for: peer, at: at(19)) == [F.gamma])
        #expect(router.takePathRequest(for: peer, at: at(20)) == [F.alpha, F.beta])
        // A reconnection makes the interface due again: the node may have lost the request.
        router.interfaceConnected(F.alpha)
        #expect(router.takePathRequest(for: peer, at: at(21)) == [F.alpha])
        #expect(router.takePathRequest(for: F.hash(0xCD), at: at(21)) == [F.alpha, F.beta, F.gamma])
    }
}

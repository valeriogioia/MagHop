// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("LXMF propagation /get sync")
struct PropagationSyncTests {
    /// Decodes a MessagePack value from the fixtures.
    private func value(_ hex: String) throws -> MsgPackValue {
        try MsgPack.decode(try bytes(hex))
    }

    @Test("Path and path hash match the reference")
    func path() throws {
        let fixture = try PropagationFixture.load()
        #expect(fixture.sync.path == LXMFPropagationSync.path)
        #expect(LXMFPropagationSync.pathHash == (try bytes(fixture.sync.pathHash)))
    }

    @Test("Requests built here are byte for byte the reference requests")
    func requestsMatchReference() throws {
        let fixture = try PropagationFixture.load()
        for vector in fixture.sync.requests {
            let expected = try bytes(vector.data)
            let request = try LXMFPropagationSync.Request(value: try MsgPack.decode(expected))
            #expect(try request.packed() == expected, "\(vector.name)")
            // As RNS.Link.request wraps it.
            let wrapped = try MsgPack.encode(.array([.double(vector.requestTimestamp), .binary(LXMFPropagationSync.pathHash), request.value]))
            #expect(wrapped == (try bytes(vector.packedRequest)), "\(vector.name)")
            switch vector.name {
            case "list": #expect(request == .list)
            case "download":
                guard case .download(_, _, let limit) = request else { Issue.record("download"); continue }
                #expect(limit == LXMFPropagationSync.defaultTransferLimit)
            case "purge":
                guard case .purge = request else { Issue.record("purge"); continue }
            default: Issue.record("unexpected request \(vector.name)")
            }
        }
        #expect(try LXMFPropagationSync.Request.list.packed() == Data([0x92, 0xC0, 0xC0]))
    }

    @Test("Download plans match message_list_response")
    func plansMatchReference() throws {
        let fixture = try PropagationFixture.load()
        for plan in fixture.sync.plans {
            let listed = try plan.listed.map(bytes)
            let have = Set(try plan.have.map(bytes))
            let request = try #require(LXMFPropagationSync.planDownload(
                listed: listed, have: { have.contains($0) }, maxMessages: plan.maxMessages, retainOnNode: plan.retain
            ))
            #expect(try request.packed() == (try bytes(plan.request)), "\(plan.name)")
        }
        #expect(LXMFPropagationSync.planDownload(listed: [], have: { _ in false }) == nil)
    }

    @Test("Node responses parse as the reference client reads them")
    func responses() throws {
        let fixture = try PropagationFixture.load()
        let messages = try fixture.messages.map { try bytes($0.transientId) }

        let list = try fixture.response(named: "list")
        let listed = try LXMFPropagationSync.parseList(try value(list.response)).get()
        #expect(Set(listed) == Set(messages))
        #expect(listed.count == messages.count)

        let download = try fixture.response(named: "download")
        let downloaded = try LXMFPropagationSync.parseMessages(try value(download.response)).get()
        #expect(!downloaded.isEmpty)
        let lxmfData = Set(try fixture.messages.map { try bytes($0.lxmfData) })
        for item in downloaded {
            #expect(lxmfData.contains(item))
        }
        // The purge that follows names exactly what was downloaded, as message_get_response does.
        let purgeVector = try #require(fixture.sync.requests.first { $0.name == "purge" })
        #expect(try LXMFPropagationSync.purge(after: downloaded).packed() == (try bytes(purgeVector.data)))

        let limited = try LXMFPropagationSync.parseMessages(try value(try fixture.response(named: "download_limited").response)).get()
        #expect(limited.count < downloaded.count + 1)
        let limitedRequest = try LXMFPropagationSync.Request(value: try value(try fixture.response(named: "download_limited").request))
        guard case .download(_, let haves, let limit) = limitedRequest else {
            Issue.record("limited request")
            return
        }
        #expect(haves.isEmpty)
        #expect(limit == 0.5)
        #expect(try limitedRequest.packed() == (try bytes(try fixture.response(named: "download_limited").request)))

        // A batched download with the held first message as a have and an integer limit in KB:
        // the same bytes as the reference, and the node skips what no longer fits.
        let batch = try fixture.response(named: "download_batch_int_limit")
        let batchRequest = LXMFPropagationSync.Request.download(wants: Array(listed.dropFirst()), haves: [listed[0]], transferLimit: 1)
        #expect(try batchRequest.packed() == (try bytes(batch.request)))
        let batched = try LXMFPropagationSync.parseMessages(try value(batch.response)).get()
        #expect(!batched.isEmpty && batched.count < listed.count - 1)

        #expect(try LXMFPropagationSync.parseMessages(try value(try fixture.response(named: "purge").response)).get().isEmpty)
        #expect(LXMFPropagationSync.parseList(try value(try fixture.response(named: "no_identity").response)) == .failure(.node(.noIdentity)))
        #expect(LXMFPropagationSync.parseMessages(try value(try fixture.response(named: "no_access").response)) == .failure(.node(.noAccess)))
    }

    @Test("Odd responses are reported, not trusted")
    func oddResponses() throws {
        #expect(LXMFPropagationSync.parseList(.null) == .failure(.noResponse))
        #expect(LXMFPropagationSync.parseMessages(.null) == .success([]))
        #expect(LXMFPropagationSync.parseList(.int(7)) == .failure(.unknownCode(7)))
        #expect(LXMFPropagationSync.parseList(.int(-1)) == .failure(.unknownCode(-1)))
        #expect(LXMFPropagationSync.parseList(.string("x")) == .failure(.malformed))
        #expect(LXMFPropagationSync.parseMessages(.bool(false)) == .failure(.malformed))
        let good = Data(repeating: 0xAB, count: 32)
        let list: MsgPackValue = .array([.binary(good), .binary(Data(repeating: 1, count: 31)), .string("x"), .null, .int(3)])
        #expect(LXMFPropagationSync.parseList(list) == .success([good]))
        #expect(LXMFPropagationSync.parseMessages(list) == .success([good, Data(repeating: 1, count: 31)]))
    }

    @Test("Request data from the wire is read defensively")
    func requestParsing() throws {
        let id = Data(repeating: 9, count: 32)
        #expect(throws: LXMFPropagationSync.Request.ParseError.malformed) { try LXMFPropagationSync.Request(value: .null) }
        #expect(throws: LXMFPropagationSync.Request.ParseError.malformed) { try LXMFPropagationSync.Request(value: .array([.null])) }
        #expect(throws: LXMFPropagationSync.Request.ParseError.malformed) {
            try LXMFPropagationSync.Request(value: .array([.int(1), .null]))
        }
        #expect(try LXMFPropagationSync.Request(value: .array([.null, .array([.binary(id), .int(4)])])) == .purge(haves: [id]))
        #expect(try LXMFPropagationSync.Request(value: .array([.array([.binary(id)]), .null]))
            == .download(wants: [id], haves: [], transferLimit: nil))
        #expect(try LXMFPropagationSync.Request.download(wants: [id], haves: [], transferLimit: nil).packed()
            == (try MsgPack.encode(.array([.array([.binary(id)]), .array([])]))))
        #expect(try LXMFPropagationSync.Request.download(wants: [], haves: [], transferLimit: 2.5).packed()
            == (try MsgPack.encode(.array([.array([]), .array([]), .double(2.5)]))))
    }

    @Test("The deposit rejection signal of a node is recognized")
    func depositRejection() throws {
        let fixture = try PropagationFixture.load()
        #expect(LXMFPropagationSync.depositRejection(try bytes(fixture.sync.depositRejection)) == .invalidStamp)
        #expect(LXMFPropagationSync.depositRejection(Data()) == nil)
        #expect(LXMFPropagationSync.depositRejection(try MsgPack.encode(.array([.int(300)]))) == nil)
        #expect(LXMFPropagationSync.depositRejection(try MsgPack.encode(.array([.int(5)]))) == nil)
        #expect(LXMFPropagationSync.depositRejection(Data([0x91])) == nil)
    }
}

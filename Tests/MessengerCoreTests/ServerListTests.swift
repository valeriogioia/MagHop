// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@Suite("Server list")
struct ServerListTests {
    /// A server at `host`, turned on unless `enabled` is false.
    func server(_ host: String, port: UInt16 = 4242, name: String = "", enabled: Bool = true) -> ServerEntry {
        ServerEntry(name: name, host: host, port: port, isEnabled: enabled)
    }

    @Test("Settings of an earlier version become a list with their single server")
    func migration() throws {
        let json = """
        {"endpoint":{"host":"10.1.2.3","port":4965},"nodeName":"Home","displayName":"Valerio","connectionEnabled":true}
        """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.servers.count == 1)
        let first = settings.servers.servers[0]
        #expect(first.host == "10.1.2.3")
        #expect(first.port == 4965)
        #expect(first.name == "Home")
        #expect(first.isEnabled)
        #expect(settings.endpoint == NodeEndpoint(host: "10.1.2.3", port: 4965))
        #expect(settings.nodeName == "Home")
    }

    @Test("Settings without any server get an empty host, which asks for a server")
    func emptyLegacySettings() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.servers.count == 1)
        #expect(settings.endpoint == NodeEndpoint(host: "", port: AppSettings.defaultPort))
        #expect(settings.nodeName.isEmpty)
        #expect(!settings.isComplete)
        let named = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"displayName":"Tester"}"#.utf8))
        #expect(named.displayName == "Tester")
        #expect(named.endpoint.host.isEmpty)
        #expect(!named.isComplete)
    }

    @Test("Saved settings keep their server, whatever it is")
    func savedServerKept() throws {
        let json = #"{"endpoint":{"host":"192.168.1.20","port":4242},"nodeName":"Home","displayName":"Tester"}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.endpoint == NodeEndpoint(host: "192.168.1.20", port: 4242))
        #expect(settings.nodeName == "Home")
        #expect(settings.isComplete)
    }

    @Test("New settings have no built-in server")
    func noBuiltInServer() {
        let settings = AppSettings()
        #expect(settings.endpoint == NodeEndpoint(host: "", port: AppSettings.defaultPort))
        #expect(settings.nodeName.isEmpty)
        #expect(SettingsForm(settings: settings).host.isEmpty)
    }

    @Test("A saved list round-trips and also writes the primary server for earlier versions")
    func roundTrip() throws {
        var list = ServerList(server("10.0.0.1", name: "Home"))
        try list.add(server("rns.example.org", port: 4965))
        let settings = AppSettings(servers: list, displayName: "Tester")
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded == settings)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let endpoint = try #require(object["endpoint"] as? [String: Any])
        #expect(endpoint["host"] as? String == "10.0.0.1")
        #expect(object["nodeName"] as? String == "Home")
        #expect((object["servers"] as? [Any])?.count == 2)
    }

    @Test("A saved list with no usable server falls back to the single endpoint")
    func unusableSavedList() throws {
        let json = """
        {"servers":[{"host":"  ","port":4242},{"host":"a.example","port":0}],
         "endpoint":{"host":"10.9.9.9","port":4242},"nodeName":"Old","displayName":"V"}
        """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.servers.count == 1)
        #expect(settings.endpoint.host == "10.9.9.9")
    }

    @Test("Saved duplicates and repeated ids are cleaned up")
    func sanitizing() throws {
        let id = UUID()
        let list = try #require(ServerList(servers: [
            ServerEntry(id: id, host: "Node.Example.", port: 4242),
            ServerEntry(id: id, host: "node.example", port: 4242),
            ServerEntry(id: id, host: "node.example", port: 4243),
        ]))
        #expect(list.count == 2)
        #expect(Set(list.servers.map(\.id)).count == 2)
        #expect(ServerList(servers: []) == nil)
    }

    @Test("The primary server is the first one turned on, or the first when all are off")
    func primary() throws {
        var list = ServerList(server("a.example", enabled: false))
        try list.add(server("b.example"))
        try list.add(server("c.example"))
        #expect(list.primary.host == "b.example")
        try list.setEnabled(false, for: list.servers[1].id)
        #expect(list.primary.host == "c.example")
        try list.setEnabled(false, for: list.servers[2].id)
        #expect(!list.hasEnabledServer)
        #expect(list.primary.host == "a.example")
        #expect(list.enabledServers.isEmpty)
    }

    @Test("The single-server settings edit the primary server")
    func singleServerAPI() throws {
        var list = ServerList(server("a.example", enabled: false))
        try list.add(server("b.example", name: "B"))
        var settings = AppSettings(servers: list, displayName: "Tester")
        #expect(settings.endpoint.host == "b.example")
        #expect(settings.nodeName == "B")
        settings.nodeName = "  Renamed "
        settings.endpoint = NodeEndpoint(host: " b2.example ", port: 5000)
        #expect(settings.servers.servers[1].name == "Renamed")
        #expect(settings.servers.servers[1].address == "b2.example:5000")
        #expect(settings.servers.servers[0].host == "a.example")

        // Moving the primary server onto another server's address merges the two.
        settings.endpoint = NodeEndpoint(host: "A.example", port: 4242)
        #expect(settings.servers.count == 1)
        #expect(settings.servers.servers[0].name == "Renamed")
        #expect(settings.servers.servers[0].isEnabled)
    }

    @Test("The onboarding form still edits the one server")
    func onboardingForm() throws {
        var form = SettingsForm(settings: AppSettings())
        form.displayName = "Tester"
        #expect(form.settings(basedOn: AppSettings()) == nil, "no server yet")
        form.host = "192.0.2.10"
        form.updateNodeNameFromEndpoint()
        let settings = try #require(form.settings(basedOn: AppSettings()))
        #expect(settings.servers.count == 1)
        #expect(settings.servers.servers[0].name.isEmpty)
        #expect(settings.nodeLabel == "192.0.2.10")
        #expect(settings.endpoint == NodeEndpoint(host: "192.0.2.10", port: 4242))
    }

    @Test("The onboarding form saves an optional server name, trimmed, and checks its length")
    func onboardingServerName() throws {
        var form = SettingsForm(settings: AppSettings())
        form.displayName = "Tester"
        form.host = "node.local"
        form.nodeName = "  Home  "
        #expect(form.isServerStepValid)
        let settings = try #require(form.settings(basedOn: AppSettings()))
        #expect(settings.servers.servers[0].name == "Home")
        #expect(settings.nodeLabel == "Home")
        #expect(settings.endpoint == NodeEndpoint(host: "node.local", port: 4242))

        form.nodeName = String(repeating: "n", count: ServerDraft.maximumNameLength + 1)
        #expect(form.nodeNameError != nil)
        #expect(!form.isServerStepValid)
        #expect(form.settings(basedOn: AppSettings()) == nil)
    }

    @Test("A form with a new list saves the list")
    func formWithList() throws {
        var list = ServerList(server("a.example"))
        try list.add(server("b.example"))
        var base = AppSettings()
        base.displayName = "Tester"
        var updated = base
        updated.servers = list
        var form = SettingsForm(settings: updated)
        form.servers = list
        let saved = try #require(form.settings(basedOn: base))
        #expect(saved.servers == list)
        #expect(saved.displayName == "Tester")
    }

    @Test("Adding, editing, and removing keep the list valid")
    func changes() throws {
        var list = ServerList(server("a.example"))
        try list.add(server("b.example"))
        #expect(throws: ServerListError.duplicate) { try list.add(server("B.EXAMPLE.", port: 4242)) }
        try list.add(server("b.example", port: 4243))
        #expect(throws: ServerListError.invalid) { try list.add(server("bad host")) }
        #expect(throws: ServerListError.invalid) { try list.add(server("c.example", port: 0)) }

        var edited = list.servers[1]
        edited.host = "a.example"
        #expect(throws: ServerListError.duplicate) { try list.update(edited) }
        edited.host = "  d.example  "
        try list.update(edited)
        #expect(list.servers[1].host == "d.example")
        #expect(throws: ServerListError.notFound) { try list.update(server("e.example")) }

        try list.remove(list.servers[2].id)
        try list.remove(list.servers[1].id)
        #expect(!list.canRemove)
        #expect(throws: ServerListError.lastServer) { try list.remove(list.servers[0].id) }
        #expect(throws: ServerListError.notFound) { try list.remove(UUID()) }
        #expect(list.count == 1)
    }

    @Test("Host names and IP addresses are checked with plain messages", arguments: [
        ("node.example.org", true),
        ("node.example.org.", true),
        ("my_node.local", true),
        ("localhost", true),
        ("192.168.1.20", true),
        ("fd00::1", true),
        ("[fd00::1]", true),
        ("::1", true),
        ("2001:db8:0:0:0:0:2:1", true),
        ("::ffff:192.168.1.1", true),
        ("", false),
        ("http://node.example", false),
        ("node.example/path", false),
        ("node example", false),
        ("node.example:4242", false),
        ("192.168.1", false),
        ("192.168.1.256", false),
        ("-node.example", false),
        ("node..example", false),
        ("nødé.example", false),
        ("fd00:::1", false),
        ("1:2:3:4:5:6:7:8:9", false),
        ("fd00::1::2", false),
        ("[fd00::zz]", false),
    ])
    func hostSyntax(host: String, valid: Bool) {
        #expect((ServerList.hostSyntaxError(host) == nil) == valid, "\(host)")
    }

    @Test("Some mistakes get a specific explanation")
    func hostMessages() {
        #expect(ServerList.hostSyntaxError("node.example:4242") == "Put the port in the Port field.")
        #expect(ServerList.hostSyntaxError("https://node.example") == "Enter only the address, without http:// or similar.")
        #expect(ServerList.hostSyntaxError(String(repeating: "a", count: 64) + ".example") == "Each part of the host name can have at most 63 characters.")
        #expect(ServerList.hostSyntaxError(String(repeating: "a.", count: 127) + "ab") == "The host name is too long.")
    }

    @Test("The draft validates the port, the name, and duplicates")
    func draft() throws {
        let list = ServerList(server("a.example"))
        var draft = ServerDraft()
        #expect(draft.port == "4242")
        #expect(!draft.isValid(in: list))
        draft.host = " b.example "
        #expect(draft.isValid(in: list))
        #expect(draft.server()?.host == "b.example")
        draft.port = "70000"
        #expect(draft.portError != nil)
        draft.port = "042a"
        #expect(draft.portError != nil)
        draft.port = "4242"
        draft.host = "A.example"
        #expect(draft.duplicateError(in: list) == "This server is already in your list.")
        #expect(draft.duplicateError(in: list, editing: list.servers[0].id) == nil)
        draft.name = String(repeating: "n", count: 65)
        #expect(draft.nameError != nil)
        #expect(draft.server() == nil)
    }

    @Test("Editing keeps the server's id and switch")
    func draftEditing() throws {
        let saved = server("a.example", name: "A", enabled: false)
        var draft = ServerDraft(server: saved)
        #expect(draft.name == "A")
        #expect(draft.host == "a.example")
        draft.port = "5000"
        let edited = try #require(draft.server(basedOn: saved))
        #expect(edited.id == saved.id)
        #expect(!edited.isEnabled)
        #expect(edited.port == 5000)
    }

    @Test("Addresses and labels are shown as people expect")
    func presentation() throws {
        #expect(server("fd00::1").address == "[fd00::1]:4242")
        #expect(server("[fd00::1]").address == "[fd00::1]:4242")
        #expect(server("node.example", port: 4965).address == "node.example:4965")
        #expect(server("node.example").label == "node.example")
        #expect(server("node.example", name: " Home ").label == "Home")
        #expect(server("10.1.2.3").isLocalNetwork)
        #expect(!server("rns.example.org").isLocalNetwork)

        var list = ServerList(server("a.example", name: "A"))
        #expect(list.summary == "A")
        try list.add(server("b.example", enabled: false))
        try list.add(server("c.example"))
        #expect(list.summary == "2 of 3 servers on")
    }
}

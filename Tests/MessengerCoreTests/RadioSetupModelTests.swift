// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("The setup of a radio")
@MainActor
struct RadioSetupModelTests {
    /// A radio without connections of its own: each one gets the next of `answers`, and waits after them.
    @MainActor
    private final class Bench {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("radio-setup-\(UUID().uuidString)")
        var answers: [RadioStatus] = []
        private(set) var asked: [RadioConfiguration] = []
        private var open: [AsyncStream<RadioStatus>.Continuation] = []
        private(set) lazy var radio = RadioModel(directory: directory, delays: [3600]) { [unowned self] configuration in
            asked.append(configuration)
            let (stream, continuation) = AsyncStream<RadioStatus>.makeStream()
            open.append(continuation)
            if !answers.isEmpty {
                let answer = answers.removeFirst()
                continuation.yield(answer)
                if case .off = answer { continuation.finish() }
            }
            return stream
        } stop: {}

        /// Removes the files.
        func finish() { try? FileManager.default.removeItem(at: directory) }
    }

    private static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)
    private static let alba = NearbyRadio(id: UUID(), name: "RNode Alba", rssi: -60)

    /// Pasted endpoints are split, and the port of the firmware stands for an empty one.
    @Test(arguments: [
        ("alba.local", "7633", "alba.local", "7633"),
        ("  alba.local \n", "", "alba.local", "7633"),
        ("tcp://alba.local:4000", "7633", "alba.local", "4000"),
        ("TCP://192.168.1.50", " 80 ", "192.168.1.50", "80"),
        ("192.168.1.50:99999", "7633", "192.168.1.50", "99999"),
        ("[fe80::1]:4000", "7633", "[fe80::1]", "4000"),
        ("fe80::1", "7633", "fe80::1", "7633"),
        ("fe80::4000", "7633", "fe80::4000", "7633"),
        ("[fe80::1]", "", "[fe80::1]", "7633"),
        ("alba.local:", "7633", "alba.local:", "7633"),
        (":4000", "7633", ":4000", "7633"),
    ])
    func splitsAnEndpoint(_ host: String, _ port: String, _ splitHost: String, _ splitPort: String) {
        let split = RadioSetupModel.split(host, port: port)
        #expect(split.host == splitHost && split.port == splitPort)
    }

    /// Wrong text stays, with its reason under the form until it is edited.
    @Test func checksTheAddress() {
        let bench = Bench()
        let setup = RadioSetupModel(radio: bench.radio)
        #expect(setup.host.isEmpty && setup.port == "7633")
        #expect(!setup.submitAddress())
        #expect(setup.hostError == "Enter a local name or IP address." && setup.portError == nil)
        (setup.host, setup.port) = ("alba local", "0")
        #expect(setup.hostError == nil)
        #expect(!setup.submitAddress())
        #expect(setup.hostError != nil && setup.portError == "Enter a port from 1 to 65535.")
        #expect(setup.host == "alba local" && setup.port == "0" && setup.way == nil)
        for port in ["65536", "-1", "12a", "7 633"] {
            (setup.host, setup.port) = ("alba.local", port)
            #expect(!setup.submitAddress(), "\(port)")
        }
        (setup.host, setup.port) = ("[fe80::1]:4000", "")
        #expect(setup.submitAddress())
        #expect(setup.way == .wifi(host: "fe80::1", port: 4000))
        bench.finish()
    }

    /// The search keeps the order in which radios were found, and says why Bluetooth can’t be used.
    @Test func findsRadios() async {
        let bench = Bench()
        #expect(!RadioSetupModel(radio: bench.radio).hasBluetooth)
        let (stream, continuation) = AsyncStream<RadioScanEvent>.makeStream()
        bench.radio.search = { stream }
        let setup = RadioSetupModel(radio: bench.radio)
        #expect(setup.hasBluetooth)
        let search = Task { await setup.findRadios() }
        let other = NearbyRadio(id: UUID(), name: "RNode 3A9F", rssi: -80)
        for event in [.availability(.on), .found(Self.alba), .found(other)] as [RadioScanEvent] { continuation.yield(event) }
        #expect(await until { setup.nearby == [Self.alba, other] })
        let nearer = NearbyRadio(id: Self.alba.id, name: "RNode Alba 2", rssi: -40)
        continuation.yield(.found(nearer))
        #expect(await until { setup.nearby == [nearer, other] })
        continuation.yield(.availability(.off))
        #expect(await until { setup.searchProblem?.text == "Bluetooth is off. Turn it on to find nearby radios." && setup.nearby.isEmpty })
        continuation.yield(.availability(.notAllowed))
        #expect(await until { setup.searchProblem?.action == .openSettings })
        continuation.yield(.availability(.on))
        #expect(await until { setup.searchProblem == nil })
        search.cancel()
        await search.value
        bench.finish()
    }

    /// A first radio needs a frequency; then it is reviewed, connected and saved.
    @Test func addsTheFirstRadio() async {
        let bench = Bench()
        bench.answers = [.on(Self.settings)]
        let setup = RadioSetupModel(radio: bench.radio)
        setup.begin()
        setup.choose(Self.alba)
        #expect(!setup.hasSettings && setup.configuration == nil)
        #expect(setup.form.bandwidth == 250_000 && setup.form.spreadingFactor == 9 && setup.form.codingRate == 5)
        setup.connect()
        #expect(bench.asked.isEmpty)
        setup.form.frequency = "867.2"
        (setup.form.bandwidth, setup.form.spreadingFactor) = (125_000, 8)
        #expect(setup.configuration == RadioConfiguration(way: .bluetooth(id: Self.alba.id, name: "RNode Alba"), settings: Self.settings))
        setup.connect()
        #expect(setup.isConnecting)
        #expect(await until { setup.follow(); return setup.finished == 1 })
        #expect(bench.radio.configuration == bench.asked.first && !setup.isConnecting && setup.problem == nil)
        // The row takes the focus once.
        #expect(setup.takeReturn() && !setup.takeReturn())
        setup.disconnect()
        #expect(setup.returnsToRow && bench.radio.presentation?.ending == .reconnect)
        setup.begin()
        #expect(!setup.returnsToRow)
        bench.finish()
    }

    /// An address that does not answer keeps the text and offers the same again, until it is edited.
    @Test func goesBackToTheAddress() async {
        let bench = Bench()
        bench.answers = [.off(.transport(.unreachable(nil))), .on(Self.settings)]
        let setup = RadioSetupModel(radio: bench.radio)
        setup.form.frequency = "867.2"
        setup.host = "alba.local"
        #expect(setup.submitAddress())
        setup.connect()
        #expect(await until { setup.addressProblem == "Can’t reach the radio. Check its address and port." })
        #expect(setup.finished == 0 && bench.radio.configuration == nil && setup.host == "alba.local")
        setup.host = "alba2.local"
        #expect(setup.addressProblem == nil)
        #expect(setup.submitAddress())
        #expect(setup.problem == nil)
        setup.connect()
        #expect(await until { setup.follow(); return setup.finished == 1 })
        #expect(bench.asked.last?.way == .wifi(host: "alba2.local", port: 7633))
        bench.finish()
    }

    /// Settings that the radio refused stay in the form; other settings can be connected.
    @Test func editsRefusedSettings() async {
        let bench = Bench()
        bench.answers = [.off(.session(.settingsRejected([.txPower])))]
        let setup = RadioSetupModel(radio: bench.radio)
        setup.form.frequency = "867.2"
        setup.choose(Self.alba)
        setup.connect()
        #expect(await until { setup.problem?.action == .reviewSettings })
        #expect(setup.addressProblem == nil)
        setup.form.txPower = 10
        #expect(setup.problem == nil && setup.configuration?.settings.txPower == 10)
        bench.finish()
    }

    /// A frequency that the radio refused stays in the review with the reason, and is marked in the
    /// settings. The next review starts afresh.
    @Test func reviewsARefusedFrequency() async {
        let bench = Bench()
        bench.answers = [.off(.session(.settingsRejected([.frequency]))), .on(Self.settings)]
        let setup = RadioSetupModel(radio: bench.radio)
        setup.form.frequency = "915"
        setup.choose(Self.alba)
        setup.connect()
        #expect(await until { setup.problem?.action == .reviewSettings })
        #expect(setup.configuration?.settings.frequency == 915_000_000)
        #expect(setup.form.frequencyIssue == .unsupported && setup.form.settings == nil && !setup.hasSettings)
        setup.connect()
        #expect(bench.asked.count == 1)
        setup.form.frequency = "867.2"
        #expect(setup.form.frequencyIssue == nil && setup.hasSettings)
        setup.reviewAgain()
        #expect(bench.radio.candidate == nil && setup.problem == nil)
        setup.connect()
        #expect(await until { setup.follow(); return setup.finished == 1 })
        bench.finish()
    }

    /// A channel on which nothing is sent can be saved.
    @Test func savesAReceiver() async {
        let bench = Bench()
        let setup = RadioSetupModel(radio: bench.radio)
        setup.form.frequency = "868.650"
        setup.choose(Self.alba)
        guard let settings = setup.configuration?.settings else { return #expect(Bool(false)) }
        bench.answers = [.on(settings)]
        #expect(setup.form.frequencyNote == .listenOnly)
        setup.connect()
        #expect(await until { setup.follow(); return setup.finished == 1 })
        #expect(bench.radio.configuration?.settings.frequency == 868_650_000 && !bench.radio.canSend)
        bench.finish()
    }

    /// Bluetooth that is off is needed to find a new radio, and to reconnect the one in use.
    @Test func asksForBluetooth() async {
        let bench = Bench()
        let setup = RadioSetupModel(radio: bench.radio)
        setup.form.frequency = "867.2"
        setup.choose(Self.alba)
        bench.answers = [.off(.transport(.bluetoothOff)), .on(Self.settings)]
        setup.connect()
        #expect(await until { setup.problem?.text == "Bluetooth is off. Turn it on to find nearby radios." })
        bench.radio.bluetoothReturned()
        #expect(await until { setup.follow(); return setup.finished == 1 })
        bench.answers = [.off(.transport(.bluetoothOff))]
        setup.connect()
        #expect(await until { setup.problem?.text == "Bluetooth is off. Turn it on to reconnect." })
        setup.cancel()
        // A radio that was found and is out of reach has no address to check, and was never connected.
        setup.choose(NearbyRadio(id: UUID(), name: "RNode 3A9F", rssi: -80))
        bench.answers = [.off(.transport(.unreachable(nil)))]
        setup.connect()
        #expect(await until { setup.problem?.action == .tryAgain })
        #expect(setup.problem?.text == "Couldn’t connect to the radio. Check that it’s on and within range.")
        bench.finish()
    }

    /// The return from the settings of the system starts one attempt, and only after the app was left
    /// with the local network refused.
    @Test func checksTheLocalNetworkOnce() async throws {
        let bench = Bench()
        let refusal = RadioStatus.off(.transport(.unreachable("-65570: PolicyDenied")))
        bench.answers = [refusal, refusal, refusal]
        let setup = RadioSetupModel(radio: bench.radio)
        setup.form.frequency = "867.2"
        setup.host = "alba.local"
        #expect(setup.submitAddress())
        setup.appLeft()
        setup.connect()
        #expect(await until { setup.problem?.action == .openLocalNetwork })
        setup.appReturned()
        #expect(!setup.isConnecting)
        setup.appLeft()
        setup.appReturned()
        #expect(setup.isConnecting)
        #expect(await until { setup.problem?.action == .openLocalNetwork })
        setup.appReturned()
        #expect(!setup.isConnecting)
        #expect(await until { bench.asked.count == 2 })
        bench.finish()
    }

    /// A removal leads back to Add radio, and forgets only the radio.
    @Test func removesTheRadio() async {
        let bench = Bench()
        bench.answers = [.on(Self.settings)]
        bench.radio.use(RadioConfiguration(way: .bluetooth(id: Self.alba.id, name: "RNode Alba"), settings: Self.settings))
        #expect(await until { bench.radio.isReady })
        let setup = RadioSetupModel(radio: bench.radio)
        setup.remove()
        #expect(bench.radio.configuration == nil && bench.radio.presentation == nil && bench.radio.state == .off)
        #expect(setup.takeReturn() && !setup.takeReturn())
        bench.finish()
    }

    /// A change of the radio starts with the present settings, and its address in the form.
    @Test func startsFromThePresentRadio() async {
        let bench = Bench()
        bench.answers = [.on(Self.settings)]
        bench.radio.use(RadioConfiguration(way: .wifi(host: "alba.local", port: 4000), settings: Self.settings))
        #expect(await until { bench.radio.isReady })
        let setup = RadioSetupModel(radio: bench.radio)
        setup.beginWithAddress()
        #expect(setup.host == "alba.local" && setup.port == "4000" && setup.hasSettings && setup.skipsSettings)
        setup.begin()
        #expect(setup.host.isEmpty && setup.port == "7633" && setup.way == nil)
        bench.finish()
    }

    /// Leaving the review ends an attempt, and leaving the setup forgets a failed one, so that Bluetooth
    /// coming back does not replace the radio later. A screen that is only built again changes nothing.
    @Test func givesUpWhenLeft() async throws {
        let bench = Bench()
        let setup = RadioSetupModel(radio: bench.radio)
        setup.pauseBetweenScreens = 0.05
        setup.form.frequency = "867.2"
        setup.choose(Self.alba)
        setup.enter(.settings)
        setup.enter(.review)
        setup.connect()
        setup.leave(.review)
        setup.enter(.review)
        try await Task.sleep(for: .milliseconds(300))
        #expect(setup.isConnecting)
        setup.leave(.review)
        #expect(await until { !setup.isConnecting })
        #expect(bench.radio.candidate == nil && bench.radio.state == .off)

        #expect(await until { bench.asked.count == 1 })
        bench.answers = [.off(.transport(.bluetoothOff))]
        setup.enter(.review)
        setup.connect()
        #expect(await until { setup.problem != nil })
        setup.leave(.review)
        setup.leave(.settings)
        #expect(await until { bench.radio.candidate == nil })
        bench.radio.bluetoothReturned()
        #expect(bench.radio.candidate == nil)
        bench.finish()
    }

    /// Local network access that was refused is no wrong address.
    @Test func explainsTheLocalNetwork() {
        let problem = RadioProblem(.transport(.unreachable("-65570: PolicyDenied")), isNewAddress: true)
        #expect(problem.action == .openLocalNetwork && problem.text.contains("local network"))
        #expect(RadioProblem(.transport(.unreachable("-65570: PolicyDenied"))).action == .openLocalNetwork)
    }
}

/// Polls a condition for at least two minutes and 200 turns: in a full run the main actor can be so busy
/// that two minutes are only a few turns.
@MainActor
private func until(_ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(120)
    var turns = 0
    while Date() < deadline || turns < 200 {
        if condition() { return true }
        turns += 1
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

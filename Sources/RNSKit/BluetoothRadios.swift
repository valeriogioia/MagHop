// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// An RNode radio that Bluetooth found nearby, or that is connected to this device already.
public struct NearbyRadio: Sendable, Equatable, Identifiable {
    /// The identifier that this device gave the radio. Another device has another one.
    public let id: UUID
    /// The name the radio shows on its display, for example `RNode 3A9F`.
    public let name: String
    /// Signal strength in dBm, or nil for a radio that is connected already.
    public let rssi: Int?

    /// Creates the description of a radio.
    public init(id: UUID, name: String, rssi: Int?) {
        self.id = id
        self.name = name
        self.rssi = rssi
    }
}

/// What a search for radios tells.
public enum RadioScanEvent: Sendable, Equatable {
    /// Whether Bluetooth can be used, at the start and at each change.
    case availability(BLERadioLink.Availability)
    /// A radio, again when its name or signal changes.
    case found(NearbyRadio)
}

// Debug builds only, until the feature ships. A build that contains CoreBluetooth needs a usage text,
// and App Review would see a permission that nothing uses.
#if DEBUG
import CoreBluetooth

/// Bluetooth LE as this device offers it: searches for RNode radios and connects to them.
///
/// Create it only when the user wants a Bluetooth radio: the system asks for the permission then.
/// The app only connects to radios. It never advertises, so no other device sees it.
///
/// All mutable state is confined to a private serial queue, which CoreBluetooth calls back on. The
/// rules of a connection are in `BLERadioLink`; this class only carries them out.
public final class BluetoothRadios: NSObject, @unchecked Sendable {
    /// Start of the names that the RNode firmware uses.
    static let namePrefix = "RNode"
    /// Most radios kept of one search: names and identifiers come from anybody nearby.
    static let maximumRadios = 64
    /// Seconds between two looks at the timers of the links.
    static let tickInterval: TimeInterval = 0.5

    private let queue = DispatchQueue(label: "RNSKit.BluetoothRadios")
    private let service = CBUUID(string: BLERadioLink.serviceUUID)
    private let writeCharacteristic = CBUUID(string: BLERadioLink.writeUUID)
    private let notifyCharacteristic = CBUUID(string: BLERadioLink.notifyUUID)
    // Queue-confined state.
    private var central: CBCentralManager?
    private var scan: (number: Int, continuation: AsyncStream<RadioScanEvent>.Continuation)?
    private var scanCount = 0
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var transports: [UUID: BLERadioTransport] = [:]
    private var timer: DispatchSourceTimer?

    /// Called on the queue when Bluetooth was turned on or off, or was allowed or refused, so that a
    /// radio that waits for it can go on. Set it before the first use.
    public var onAvailability: (@Sendable (BLERadioLink.Availability) -> Void)?

    /// Creates the access to Bluetooth. Nothing happens until a search or a connection.
    public override init() {
        super.init()
    }

    /// Searches for radios until the stream is no longer read. A new search ends the one before.
    public func search() -> AsyncStream<RadioScanEvent> {
        let (stream, continuation) = AsyncStream<RadioScanEvent>.makeStream(bufferingPolicy: .bufferingNewest(256))
        queue.async { self.beginSearch(continuation) }
        return stream
    }

    /// The transport to the radio with this identifier, from a search now or at any time before.
    /// Opening it ends an earlier one to the same radio.
    public func transport(to id: UUID) -> any RadioTransport {
        BLERadioTransport(id: id, radios: self)
    }

    // MARK: - Search

    /// The CoreBluetooth manager, created at the first use. Runs on the queue.
    private func manager() -> CBCentralManager {
        if let central { return central }
        let central = CBCentralManager(delegate: self, queue: queue, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        self.central = central
        return central
    }

    /// Whether Bluetooth can be used.
    private static func availability(of central: CBCentralManager) -> BLERadioLink.Availability {
        switch central.state {
        case .poweredOn: .on
        case .poweredOff, .unsupported: .off
        case .unauthorized: .notAllowed
        case .unknown, .resetting: .unknown
        @unknown default: .unknown
        }
    }

    /// Takes over the search from an earlier one. Runs on the queue.
    private func beginSearch(_ continuation: AsyncStream<RadioScanEvent>.Continuation) {
        scan?.continuation.finish()
        scanCount += 1
        let number = scanCount
        scan = (number, continuation)
        // Those of earlier searches would fill the memory.
        peripherals = peripherals.filter { transports[$0.key] != nil }
        continuation.onTermination = { [weak self] _ in self?.endSearch(number) }
        continuation.yield(.availability(Self.availability(of: manager())))
        scanIfPossible()
    }

    /// Starts the search once Bluetooth is on. Runs on the queue.
    private func scanIfPossible() {
        guard scan != nil, let central, central.state == .poweredOn else { return }
        // A radio that is connected already does not advertise.
        for peripheral in central.retrieveConnectedPeripherals(withServices: [service]) {
            found(peripheral, name: peripheral.name, rssi: nil)
        }
        central.scanForPeripherals(withServices: [service])
    }

    /// Ends the search `number`, unless a newer one runs.
    private func endSearch(_ number: Int) {
        queue.async {
            guard self.scan?.number == number else { return }
            self.scan = nil
            if let central = self.central, central.state == .poweredOn { central.stopScan() }
        }
    }

    /// Tells about a radio. Other devices use the same service, so the name decides. Runs on the queue.
    private func found(_ peripheral: CBPeripheral, name: String?, rssi: Int?) {
        guard let scan, let name, name.hasPrefix(Self.namePrefix) else { return }
        guard peripherals[peripheral.identifier] != nil || peripherals.count < Self.maximumRadios else { return }
        peripherals[peripheral.identifier] = peripheral
        scan.continuation.yield(.found(NearbyRadio(id: peripheral.identifier, name: String(name.prefix(32)), rssi: rssi)))
    }

    // MARK: - Connections

    /// Starts a transport.
    fileprivate func open(_ transport: BLERadioTransport, _ continuation: AsyncStream<RadioTransportEvent>.Continuation) {
        queue.async {
            guard transport.continuation == nil, transport.link.state == .waitingForBluetooth else {
                continuation.yield(.closed(nil))
                continuation.finish()
                return
            }
            if let earlier = self.transports[transport.id] {
                self.perform(earlier.link.close(at: Date()), for: earlier)
                self.perform(earlier.link.tick(at: .distantFuture), for: earlier)
            }
            transport.continuation = continuation
            self.transports[transport.id] = transport
            self.startTimer()
            self.perform(transport.link.availability(Self.availability(of: self.manager()), at: Date()), for: transport)
        }
    }

    /// Writes to a transport.
    fileprivate func write(_ bytes: Data, to transport: BLERadioTransport) {
        queue.async { self.perform(transport.link.write(bytes), for: transport) }
    }

    /// Closes a transport.
    fileprivate func close(_ transport: BLERadioTransport) {
        queue.async { self.perform(transport.link.close(at: Date()), for: transport) }
    }

    /// Carries out what a link asks for. Runs on the queue.
    private func perform(_ actions: [BLERadioLink.Action], for transport: BLERadioTransport) {
        for action in actions {
            switch action {
            case .connect:
                guard let peripheral = peripheral(transport.id) else {
                    // The system forgot the radio, or the identifier is from another device.
                    perform(transport.link.missing(), for: transport)
                    return
                }
                peripheral.delegate = self
                central?.connect(peripheral)
            case .discover:
                peripherals[transport.id]?.discoverServices([service])
            case .subscribe:
                guard let peripheral = peripherals[transport.id], let notify = transport.notify else { continue }
                peripheral.setNotifyValue(true, for: notify)
            case .write(let piece):
                guard let peripheral = peripherals[transport.id], let write = transport.write else { continue }
                peripheral.writeValue(piece, for: write, type: .withResponse)
            case .disconnect:
                transport.write = nil
                transport.notify = nil
                if let peripheral = peripherals[transport.id] { central?.cancelPeripheralConnection(peripheral) }
            case .report(let event):
                report(event, of: transport)
            }
        }
    }

    /// Passes an event to the owner of a transport, and forgets the transport after the last one.
    private func report(_ event: RadioTransportEvent, of transport: BLERadioTransport) {
        let continuation = transport.continuation
        if case .dropped = continuation?.yield(event) {
            perform(transport.link.overflowed(), for: transport)
        }
        guard case .closed = event else { return }
        transport.continuation = nil
        continuation?.finish()
        if transports[transport.id] === transport { transports[transport.id] = nil }
        if transports.isEmpty {
            timer?.cancel()
            timer = nil
        }
    }

    /// The system's object for a radio, also for one seen in an earlier run. Runs on the queue.
    private func peripheral(_ id: UUID) -> CBPeripheral? {
        if let known = peripherals[id] { return known }
        let known = central?.retrievePeripherals(withIdentifiers: [id]).first
        peripherals[id] = known
        return known
    }

    /// Runs the timers of the links while there is one. Runs on the queue.
    private func startTimer() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.tickInterval, repeating: Self.tickInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for transport in Array(self.transports.values) {
                self.perform(transport.link.tick(at: Date()), for: transport)
            }
        }
        timer.resume()
        self.timer = timer
    }

    /// Calls `step` for the transport of a peripheral and does what its link asks for.
    private func update(_ peripheral: CBPeripheral, _ step: (BLERadioTransport) -> [BLERadioLink.Action]) {
        guard let transport = transports[peripheral.identifier] else { return }
        perform(step(transport), for: transport)
    }

    /// What an error of CoreBluetooth means for a link.
    static func linkError(_ error: (any Error)?) -> BLERadioLink.LinkError? {
        guard let error else { return nil }
        if let error = error as? CBATTError {
            switch error.code {
            case .insufficientAuthentication, .insufficientEncryption, .insufficientAuthorization, .insufficientEncryptionKeySize:
                return .authentication
            default: break
            }
        }
        if let error = error as? CBError {
            switch error.code {
            case .peerRemovedPairingInformation: return .pairingRemoved
            case .encryptionTimedOut: return .authentication
            default: break
            }
        }
        return .other(error.localizedDescription)
    }
}

extension BluetoothRadios: CBCentralManagerDelegate {
    /// Bluetooth was turned on or off, or the user decided about the permission.
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let availability = Self.availability(of: central)
        scan?.continuation.yield(.availability(availability))
        scanIfPossible()
        onAvailability?(availability)
        for transport in Array(transports.values) {
            perform(transport.link.availability(availability, at: Date()), for: transport)
        }
    }

    /// A device with the serial service is nearby.
    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        // 127 means that there is no value.
        found(peripheral, name: name, rssi: RSSI.intValue == 127 ? nil : RSSI.intValue)
    }

    /// The system connected.
    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        update(peripheral) { $0.link.connected(at: Date()) }
    }

    /// The system could not connect.
    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        update(peripheral) { $0.link.disconnected(error: Self.linkError(error), at: Date()) }
    }

    /// The connection ended.
    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        update(peripheral) {
            $0.write = nil
            $0.notify = nil
            return $0.link.disconnected(error: Self.linkError(error), at: Date())
        }
    }
}

extension BluetoothRadios: CBPeripheralDelegate {
    /// The services are known: asks for the two characteristics.
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard error == nil, let found = peripheral.services?.first(where: { $0.uuid == service }) else {
            update(peripheral) { $0.link.discovered(maximumWriteLength: nil, at: Date()) }
            return
        }
        peripheral.discoverCharacteristics([writeCharacteristic, notifyCharacteristic], for: found)
    }

    /// The characteristics are known.
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        guard service.uuid == self.service else { return }
        update(peripheral) { transport in
            let characteristics = service.characteristics ?? []
            transport.write = characteristics.first { $0.uuid == writeCharacteristic && $0.properties.contains(.write) }
            transport.notify = characteristics.first {
                $0.uuid == notifyCharacteristic && !$0.properties.isDisjoint(with: [.notify, .indicate])
            }
            let isComplete = transport.write != nil && transport.notify != nil
            // The length for writes without a response is what fits into one packet of this
            // connection. The other one, always 512, counts writes in several packets.
            let length = peripheral.maximumWriteValueLength(for: .withoutResponse)
            return transport.link.discovered(maximumWriteLength: isComplete ? length : nil, at: Date())
        }
    }

    /// The radio notifies us, or refused to.
    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard characteristic.uuid == notifyCharacteristic else { return }
        update(peripheral) { $0.link.subscribed(error: Self.linkError(error), at: Date()) }
    }

    /// The radio confirmed a write, or refused it.
    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard characteristic.uuid == writeCharacteristic else { return }
        update(peripheral) { $0.link.written(error: Self.linkError(error), at: Date()) }
    }

    /// Bytes arrived.
    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard error == nil, characteristic.uuid == notifyCharacteristic, let bytes = characteristic.value else { return }
        update(peripheral) { $0.link.received(bytes) }
    }
}

/// The byte stream to one radio over Bluetooth LE. Its state belongs to the queue of `BluetoothRadios`.
private final class BLERadioTransport: RadioTransport, @unchecked Sendable {
    /// None: the system tells when a Bluetooth connection ends.
    let keepaliveInterval: TimeInterval? = nil
    let id: UUID
    var link = BLERadioLink()
    var write: CBCharacteristic?
    var notify: CBCharacteristic?
    var continuation: AsyncStream<RadioTransportEvent>.Continuation?
    private let radios: BluetoothRadios

    /// Creates a transport that has not connected.
    init(id: UUID, radios: BluetoothRadios) {
        self.id = id
        self.radios = radios
    }

    func open() -> AsyncStream<RadioTransportEvent> {
        let (stream, continuation) = AsyncStream<RadioTransportEvent>.makeStream(
            bufferingPolicy: .bufferingOldest(TCPRadioTransport.eventLimit)
        )
        continuation.onTermination = { [weak self] _ in self?.close() }
        radios.open(self, continuation)
        return stream
    }

    func write(_ bytes: Data) {
        guard !bytes.isEmpty else { return }
        radios.write(bytes, to: self)
    }

    func close() {
        radios.close(self)
    }
}
#endif

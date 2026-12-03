import Foundation
@preconcurrency import CoreBluetooth
import OSLog

/// PSK-authenticated BLE transport for Lite, with bounded queues and encrypted application frames.
@MainActor
final class BluetoothMusicDeckHostService: NSObject {
    static let serviceUUIDString = MusicDeckBLEWire.serviceUUID
    static let txCharacteristicUUIDString = MusicDeckBLEWire.txUUID
    static let rxCharacteristicUUIDString = MusicDeckBLEWire.rxUUID
    static let maxPayloadLength = MusicDeckBLEWire.maxPayloadLength

    enum State: Equatable {
        case stopped
        case waitingForPower
        case advertising
        case poweredOff
        case unauthorized
        case unsupported
        case failed(String)
    }

    enum PermissionState: Equatable {
        case granted
        case notDetermined
        case denied
        case restricted
    }

    var onStateChange: ((State) -> Void)?
    var onClientSubscribed: ((String, String) -> Void)?
    var onClientUnsubscribed: ((String) -> Void)?
    var onFrame: ((String, MusicDeckMessageFrame) -> Void)?
    var onError: ((String) -> Void)?

    /// Bluetooth 接続に必要な macOS 権限が許可済みかを返します。
    var isAuthorizationGranted: Bool {
        CBManager.authorization == .allowedAlways
    }

    var permissionState: PermissionState {
        switch CBManager.authorization {
        case .allowedAlways:
            return .granted
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }

    private struct Client {
        var central: CBCentral
        var decoder = MusicDeckBLEWire.Decoder()
        var channel: MusicDeckNearbySecurity.Channel?
        var outgoing = BLEOutboundQueue()
        var isSubscribed = false
    }

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "MusicDeckHost",
        category: "Bluetooth"
    )
    private let transportSecret: Data?
    private var identityData = Data()
    private var identityCharacteristic: CBMutableCharacteristic?
    private var peripheralManager: CBPeripheralManager?
    private var service: CBMutableService?
    private var txCharacteristic: CBMutableCharacteristic?
    private var rxCharacteristic: CBMutableCharacteristic?
    private var clients: [String: Client] = [:]
    private var wantsAdvertising = false
    private var serviceAdded = false
    private var advertisedName = "MusicDeckHost"
    private var state: State = .stopped {
        didSet {
            guard state != oldValue else { return }
            onStateChange?(state)
        }
    }

    init(transportSecret: Data? = nil) {
        self.transportSecret = transportSecret
        super.init()
    }

    func updateIdentity(localName: String, host: String, port: UInt16) {
        guard let transportSecret else { return }
        identityData = (try? JSONEncoder().encode(MusicDeckBLEWire.Identity(
            session: MusicDeckTransportSecurity.discoveryID(for: transportSecret),
            host: host, port: port, displayName: localName
        ))) ?? Data()
    }

    func startAdvertising(localName: String) {
        guard transportSecret?.count == 32, !identityData.isEmpty else { return }
        wantsAdvertising = true
        advertisedName = Self.advertisingName(from: localName)
        guard peripheralManager != nil else {
            peripheralManager = CBPeripheralManager(delegate: self, queue: nil)
            state = .waitingForPower
            return
        }
        configureAndStartAdvertisingIfPossible()
    }

    func stop() {
        wantsAdvertising = false
        peripheralManager?.stopAdvertising()
        peripheralManager?.removeAllServices()
        service = nil
        txCharacteristic = nil
        rxCharacteristic = nil
        serviceAdded = false
        dropAllClients()
        identityCharacteristic = nil
        state = .stopped
    }

    func invalidateClient(_ clientID: String) {
        clients.removeValue(forKey: clientID)
    }

    @discardableResult
    func sendEncodedServerMessage(_ payload: Data, to clientID: String, kind: String? = nil) -> Bool {
        sendFrame(type: .legacyServerMessage, payload: payload, to: clientID, kind: kind)
    }

    @discardableResult
    func sendFrame(type: MusicDeckMessageType, payload: Data, to clientID: String, kind: String? = nil) -> Bool {
        guard payload.count <= Self.maxPayloadLength else {
            appendLog("send skipped: payload too large for BLE type=\(type) bytes=\(payload.count)")
            return false
        }
        guard var client = clients[clientID], client.isSubscribed, client.channel != nil else { return false }
        do {
            try client.outgoing.enqueue(MusicDeckMessageFrame(type: type, payload: payload), kind: kind)
            clients[clientID] = client
            flushSendQueue(for: clientID)
            return clients[clientID] != nil
        } catch {
            // No ciphertext was produced, so refusing a full queue leaves counters intact.
            appendLog("BLE message deferred/rejected: \(error.localizedDescription)")
            return false
        }
    }

    private func enqueue(_ data: Data, to clientID: String) -> Bool {
        guard var client = clients[clientID], client.isSubscribed else { return false }
        do {
            try client.outgoing.enqueueHandshake(data)
            clients[clientID] = client
            flushSendQueue(for: clientID)
            return clients[clientID] != nil
        } catch {
            dropClient(clientID)
            return false
        }
    }

    private func configureAndStartAdvertisingIfPossible() {
        guard wantsAdvertising, let peripheralManager else { return }
        switch peripheralManager.state {
        case .poweredOn:
            if service == nil {
                installService(on: peripheralManager)
            } else {
                startAdvertisingIfServiceIsReady()
            }
        case .poweredOff:
            dropAllClients()
            service = nil; serviceAdded = false
            state = .poweredOff
        case .unauthorized:
            state = .unauthorized
        case .unsupported:
            state = .unsupported
        case .resetting, .unknown:
            dropAllClients()
            service = nil; serviceAdded = false
            state = .waitingForPower
        @unknown default:
            state = .waitingForPower
        }
    }

    private func installService(on peripheralManager: CBPeripheralManager) {
        peripheralManager.removeAllServices()
        let tx = CBMutableCharacteristic(
            type: CBUUID(string: Self.txCharacteristicUUIDString),
            properties: [.indicate],
            value: nil,
            permissions: []
        )
        let rx = CBMutableCharacteristic(
            type: CBUUID(string: Self.rxCharacteristicUUIDString),
            properties: [.write],
            value: nil,
            permissions: [.writeable]
        )
        let service = CBMutableService(type: CBUUID(string: Self.serviceUUIDString), primary: true)
        let identity = CBMutableCharacteristic(
            type: CBUUID(string: MusicDeckBLEWire.identityUUID), properties: [.read], value: nil, permissions: [.readable]
        )
        identityCharacteristic = identity
        service.characteristics = [tx, rx, identity]
        self.service = service
        txCharacteristic = tx
        rxCharacteristic = rx
        serviceAdded = false
        peripheralManager.add(service)
        state = .waitingForPower
    }

    private func startAdvertisingIfServiceIsReady() {
        guard wantsAdvertising,
              serviceAdded,
              let peripheralManager,
              !peripheralManager.isAdvertising else { return }
        peripheralManager.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: Self.serviceUUIDString)]
        ])
        state = .waitingForPower
    }

    private func handleSubscribe(from central: CBCentral) {
        let clientID = Self.clientID(for: central)
        guard wantsAdvertising, clients[clientID] == nil, clients.count < 8 else { return }
        var client = Client(central: central)
        client.central = central
        client.isSubscribed = true
        clients[clientID] = client
        appendLog("BLE client subscribed id=\(clientID)")
        onClientSubscribed?(clientID, Self.fallbackName(for: central))
        flushSendQueue(for: clientID)
    }

    private func handleUnsubscribe(from central: CBCentral) {
        let clientID = Self.clientID(for: central)
        clients.removeValue(forKey: clientID)
        appendLog("BLE client unsubscribed id=\(clientID)")
        onClientUnsubscribed?(clientID)
    }

    private func handleWriteRequests(_ requests: [CBATTRequest]) {
        guard let first = requests.first, let peripheralManager else { return }
        guard let rxCharacteristic,
              requests.allSatisfy({ $0.characteristic.uuid == rxCharacteristic.uuid && $0.offset == 0 && !($0.value?.isEmpty ?? true) }) else {
            peripheralManager.respond(to: first, withResult: .invalidAttributeValueLength)
            return
        }
        // ATT batches are atomic and receive one response for the first request.
        var stagedClients = clients
        var deliveries: [(String, MusicDeckMessageFrame)] = []
        var welcomes: [(String, Data)] = []
        do {
            for request in requests {
                let id = Self.clientID(for: request.central)
                guard var client = stagedClients[id], client.isSubscribed, let value = request.value else {
                    throw MusicDeckBLEWire.Failure.invalidFrame
                }
                for frame in try client.decoder.append(value) {
                    if let channel = client.channel {
                        deliveries.append((id, try MusicDeckBLEWire.openProtectedFrame(frame, channel: channel, isHost: true)))
                    } else {
                        guard frame.type == .hello, let secret = transportSecret else { throw MusicDeckBLEWire.Failure.invalidFrame }
                        let invitation = try MusicDeckNearbySecurity.openInvitation(frame.payload, secret: secret, transport: "ble")
                        let welcome = MusicDeckNearbySecurity.Welcome(clientNonce: invitation.clientNonce, hostNonce: UUID())
                        client.channel = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: true, transport: "ble")
                        let payload = try MusicDeckNearbySecurity.sealWelcome(welcome, secret: secret, transport: "ble")
                        welcomes.append((id, try MusicDeckMessageFrame(type: .hello, payload: payload).encoded()))
                    }
                }
                stagedClients[id] = client
            }
            clients = stagedClients
            peripheralManager.respond(to: first, withResult: .success)
            for (id, packet) in welcomes { _ = enqueue(packet, to: id) }
            for (id, frame) in deliveries where clients[id] != nil { onFrame?(id, frame) }
        } catch {
            peripheralManager.respond(to: first, withResult: .unlikelyError)
            for id in Set(requests.map({ Self.clientID(for: $0.central) })) { dropClient(id) }
            appendLog("BLE protected message rejected")
        }
    }

    private func flushSendQueue(for clientID: String) {
        guard let peripheralManager, let txCharacteristic else { return }

        do {
            while var client = clients[clientID], client.isSubscribed, let channel = client.channel {
                guard let chunk = try client.outgoing.nextChunk(channel: channel, mtu: client.central.maximumUpdateValueLength) else { break }
                // Save the active encrypted frame even when CoreBluetooth applies backpressure.
                clients[clientID] = client
                guard peripheralManager.updateValue(chunk, for: txCharacteristic, onSubscribedCentrals: [client.central]) else { break }
                client.outgoing.acceptChunk()
                clients[clientID] = client
            }
        } catch {
            appendLog("BLE frame encoding failed: \(error.localizedDescription)")
            dropClient(clientID)
        }
    }

    private func flushAllSendQueues() {
        for clientID in clients.keys {
            flushSendQueue(for: clientID)
        }
    }

    private func dropClient(_ clientID: String) {
        guard clients.removeValue(forKey: clientID) != nil else { return }
        onClientUnsubscribed?(clientID)
    }

    private func dropAllClients() {
        let ids = Array(clients.keys)
        ids.forEach { dropClient($0) }
    }

    private nonisolated func onMain(_ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
    }

    private func appendLog(_ message: String) {
        logger.info("\(message, privacy: .public)")
        onError?(message)
    }

    private static func clientID(for central: CBCentral) -> String {
        central.identifier.uuidString
    }

    private static func fallbackName(for central: CBCentral) -> String {
        "Bluetooth iPhone \(central.identifier.uuidString.prefix(4).uppercased())"
    }

    private static func advertisingName(from localName: String) -> String {
        let trimmed = localName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "MusicDeckHost" : trimmed
        return String(name.prefix(24))
    }
}

extension BluetoothMusicDeckHostService: CBPeripheralManagerDelegate {
    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        onMain {
            self.configureAndStartAdvertisingIfPossible()
        }
    }

    nonisolated func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: (any Error)?) {
        onMain {
            guard peripheral === self.peripheralManager, self.wantsAdvertising else { return }
            if let error {
                self.state = .failed(error.localizedDescription)
                self.appendLog("BLE advertising failed: \(error.localizedDescription)")
            } else {
                self.state = .advertising
                self.appendLog("Secure BLE advertising started")
            }
        }
    }

    nonisolated func peripheralManager(
        _ peripheral: CBPeripheralManager,
        didAdd service: CBService,
        error: (any Error)?
    ) {
        onMain {
            guard peripheral === self.peripheralManager, self.wantsAdvertising, service === self.service else { return }
            if let error {
                self.state = .failed(error.localizedDescription)
                self.appendLog("BLE service add failed: \(error.localizedDescription)")
                return
            }
            self.serviceAdded = true
            self.startAdvertisingIfServiceIsReady()
        }
    }

    nonisolated func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didSubscribeTo characteristic: CBCharacteristic
    ) {
        onMain {
            guard peripheral === self.peripheralManager, characteristic === self.txCharacteristic else { return }
            self.handleSubscribe(from: central)
        }
    }

    nonisolated func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didUnsubscribeFrom characteristic: CBCharacteristic
    ) {
        onMain {
            guard peripheral === self.peripheralManager, characteristic === self.txCharacteristic else { return }
            self.handleUnsubscribe(from: central)
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        onMain {
            guard peripheral === self.peripheralManager,
                  request.characteristic.uuid == CBUUID(string: MusicDeckBLEWire.identityUUID) else {
                peripheral.respond(to: request, withResult: .attributeNotFound)
                return
            }
            guard request.offset <= self.identityData.count else {
                peripheral.respond(to: request, withResult: .invalidOffset)
                return
            }
            request.value = Data(self.identityData.dropFirst(request.offset))
            peripheral.respond(to: request, withResult: .success)
        }
    }

    nonisolated func peripheralManager(
        _ peripheral: CBPeripheralManager,
        didReceiveWrite requests: [CBATTRequest]
    ) {
        onMain {
            guard peripheral === self.peripheralManager else { return }
            self.handleWriteRequests(requests)
        }
    }

    nonisolated func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        onMain {
            self.flushAllSendQueues()
        }
    }
}

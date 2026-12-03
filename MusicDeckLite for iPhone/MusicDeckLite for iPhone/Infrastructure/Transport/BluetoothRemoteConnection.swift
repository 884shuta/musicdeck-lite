import Foundation
@preconcurrency import CoreBluetooth
import UIKit

@MainActor
protocol BluetoothRemoteConnecting: AnyObject {
    var onReady: (() -> Void)? { get set }
    var onIdentity: ((MusicDeckEndpoint) -> Void)? { get set }
    var onFrame: ((MusicDeckMessageFrame) -> Void)? { get set }
    var onDiagnostic: ((String) -> Void)? { get set }
    var onDisconnect: ((String) -> Void)? { get set }
    func start()
    func stop()
    func send(_ payload: Data, type: MusicDeckMessageType)
}

/// BLE central for Lite. Discovery is public; credentials travel only inside the PSK-protected channel.
@MainActor
final class BluetoothRemoteConnection: NSObject, BluetoothRemoteConnecting {
    var onReady: (() -> Void)?
    var onIdentity: ((MusicDeckEndpoint) -> Void)?
    var onFrame: ((MusicDeckMessageFrame) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onDisconnect: ((String) -> Void)?

    private let secret: Data
    private let expectedSession: String
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var tx: CBCharacteristic?
    private var rx: CBCharacteristic?
    private var identity: CBCharacteristic?
    private var skippedPeripherals: Set<UUID> = []
    private var decoder = MusicDeckBLEWire.Decoder()
    private var invitation: MusicDeckNearbySecurity.Invitation?
    private var channel: MusicDeckNearbySecurity.Channel?
    private var writeQueue = MusicDeckBLEWire.AcknowledgedWriteQueue()
    private var isRunning = false
    private var rejectedIdentity = false
    private var scanTimeout: Task<Void, Never>?
    private var candidateTimeout: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var lastReceivedAt = Date()

    init(secret: Data) {
        self.secret = secret
        expectedSession = MusicDeckTransportSecurity.discoveryID(for: secret)
        super.init()
    }

    func start() {
        guard !isRunning, secret.count == 32 else { return }
        isRunning = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil
        )
        skippedPeripherals.removeAll()
        onDiagnostic?("Bluetooth LEの接続先を検索")
        central = CBCentralManager(delegate: self, queue: .main)
        scanTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self, self.isRunning, self.channel == nil else { return }
            self.fail("Bluetooth LEの接続がタイムアウトしました。Mac版を更新し、Bluetoothを許可してMacを近づけてください。")
        }
    }

    func stop() {
        isRunning = false
        NotificationCenter.default.removeObserver(self, name: UIApplication.willEnterForegroundNotification, object: nil)
        scanTimeout?.cancel(); scanTimeout = nil
        candidateTimeout?.cancel(); candidateTimeout = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        central?.stopScan()
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        central?.delegate = nil
        peripheral = nil
        tx = nil; rx = nil; identity = nil
        channel = nil; invitation = nil
        decoder = MusicDeckBLEWire.Decoder()
        writeQueue = MusicDeckBLEWire.AcknowledgedWriteQueue()
    }

    func send(_ payload: Data, type: MusicDeckMessageType) {
        guard isRunning, let channel else { return }
        do {
            try enqueue(MusicDeckBLEWire.protectedFrame(
                MusicDeckMessageFrame(type: type, payload: payload), channel: channel, isHost: false
            ))
        } catch {
            fail("Bluetooth LEの送信に失敗しました。再接続してください。")
        }
    }

    private func scan() {
        guard isRunning, central?.state == .poweredOn, peripheral == nil else { return }
        central?.scanForPeripherals(withServices: [CBUUID(string: MusicDeckBLEWire.serviceUUID)], options: nil)
    }

    private func resetCandidate() {
        candidateTimeout?.cancel(); candidateTimeout = nil
        peripheral?.delegate = nil
        peripheral = nil
        tx = nil; rx = nil; identity = nil
        rejectedIdentity = false
        channel = nil; invitation = nil
        writeQueue = MusicDeckBLEWire.AcknowledgedWriteQueue()
        decoder = MusicDeckBLEWire.Decoder()
        scan()
    }

    private func fail(_ message: String) {
        guard isRunning else { return }
        onDiagnostic?(message)
        stop()
        onDisconnect?(message)
    }

    private func enqueue(_ data: Data) throws {
        guard let peripheral, let rx else { throw MusicDeckBLEWire.Failure.invalidFrame }
        let mtu = min(peripheral.maximumWriteValueLength(for: .withResponse), peripheral.maximumWriteValueLength(for: .withoutResponse))
        try writeQueue.enqueue(data, mtu: mtu)
        flushWrites(peripheral: peripheral, characteristic: rx)
    }

    private func flushWrites(peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        guard isRunning, let chunk = writeQueue.next() else { return }
        peripheral.writeValue(chunk, for: characteristic, type: .withResponse)
    }

    private func receive(_ data: Data) {
        lastReceivedAt = Date()
        do {
            for frame in try decoder.append(data) {
                if let channel {
                    onFrame?(try MusicDeckBLEWire.openProtectedFrame(frame, channel: channel, isHost: false))
                } else {
                    guard frame.type == .hello, let invitation else { throw MusicDeckBLEWire.Failure.invalidFrame }
                    let welcome = try MusicDeckNearbySecurity.openWelcome(frame.payload, secret: secret, clientNonce: invitation.clientNonce, transport: "ble")
                    channel = MusicDeckNearbySecurity.Channel(secret: secret, welcome: welcome, isHost: false, transport: "ble")
                    scanTimeout?.cancel(); scanTimeout = nil
                    candidateTimeout?.cancel(); candidateTimeout = nil
                    onDiagnostic?("Bluetooth LEでMacの通信鍵を検証・暗号化接続を開始")
                    onReady?()
                    startHeartbeat()
                }
            }
        } catch {
            fail("Bluetooth LEの通信を検証できませんでした。MacのQRを読み直してください。")
        }
    }

    @objc private func appWillEnterForeground() {
        if channel != nil { startHeartbeat() }
    }

    private func startHeartbeat() {
        guard isRunning else { return }
        lastReceivedAt = Date()
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, self.isRunning else { return }
                // iOS may suspend this timer while keeping the BLE link alive.
                guard UIApplication.shared.applicationState != .background else { continue }
                if Date().timeIntervalSince(self.lastReceivedAt) > 15 {
                    self.fail("Bluetooth LEの応答が途絶えました。Macを近づけて再接続してください。")
                    return
                }
                self.send(Data(), type: .ping)
            }
        }
    }

    private nonisolated func onMain(_ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
    }
}

extension BluetoothRemoteConnection: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        onMain {
            guard self.isRunning, central === self.central else { return }
            switch central.state {
            case .poweredOn: self.scan()
            case .poweredOff: self.fail("Bluetoothがオフです。設定でBluetoothをオンにしてください。")
            case .unauthorized: self.fail("Bluetoothの使用が許可されていません。設定でMusicDeck LiteのBluetoothを許可してください。")
            case .unsupported: self.fail("この端末ではBluetooth LE接続を利用できません。")
            case .resetting: self.fail("Bluetoothが再起動中です。少し待って再接続してください。")
            case .unknown: break
            @unknown default: self.fail("Bluetoothの状態を確認できませんでした。")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        onMain { [self] in
            guard self.isRunning, central === self.central, self.peripheral == nil,
                  !self.skippedPeripherals.contains(peripheral.identifier) else { return }
            central.stopScan()
            self.peripheral = peripheral
            peripheral.delegate = self
            self.onDiagnostic?("Bluetooth LE端末を発見・QRの接続先を確認")
            central.connect(peripheral, options: nil)
            self.candidateTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, self.peripheral === peripheral, self.channel == nil else { return }
                self.skippedPeripherals.insert(peripheral.identifier)
                self.rejectedIdentity = true
                central.cancelPeripheralConnection(peripheral)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        onMain {
            guard self.isRunning, central === self.central, peripheral === self.peripheral else { return }
            peripheral.discoverServices([CBUUID(string: MusicDeckBLEWire.serviceUUID)])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        onMain {
            guard self.isRunning, central === self.central, peripheral === self.peripheral else { return }
            self.skippedPeripherals.insert(peripheral.identifier)
            self.resetCandidate()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        onMain {
            guard self.isRunning, central === self.central, peripheral === self.peripheral else { return }
            if self.rejectedIdentity || self.channel == nil {
                self.skippedPeripherals.insert(peripheral.identifier)
                self.resetCandidate()
            } else {
                self.fail("Bluetooth LE接続が切断されました。Macを近づけて再接続してください。")
            }
        }
    }
}

extension BluetoothRemoteConnection: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        onMain {
            guard self.isRunning, peripheral === self.peripheral else { return }
            guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: MusicDeckBLEWire.serviceUUID) }) else {
                self.fail("Bluetooth LEのサービスを読み取れませんでした。")
                return
            }
            peripheral.discoverCharacteristics([
                CBUUID(string: MusicDeckBLEWire.txUUID), CBUUID(string: MusicDeckBLEWire.rxUUID), CBUUID(string: MusicDeckBLEWire.identityUUID)
            ], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        onMain {
            guard self.isRunning, peripheral === self.peripheral else { return }
            let characteristics = service.characteristics ?? []
            self.tx = characteristics.first { $0.uuid == CBUUID(string: MusicDeckBLEWire.txUUID) }
            self.rx = characteristics.first { $0.uuid == CBUUID(string: MusicDeckBLEWire.rxUUID) }
            self.identity = characteristics.first { $0.uuid == CBUUID(string: MusicDeckBLEWire.identityUUID) }
            guard error == nil, let tx = self.tx, (tx.properties.contains(.notify) || tx.properties.contains(.indicate)),
                  let rx = self.rx, rx.properties.contains(.write), let identity = self.identity else {
                self.fail("MacのBluetooth LE接続機能が不足しています。Mac版を更新してください。")
                return
            }
            peripheral.readValue(for: identity)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        onMain {
            guard self.isRunning, peripheral === self.peripheral else { return }
            guard error == nil, let data = characteristic.value else {
                self.fail("Bluetooth LEの受信に失敗しました。")
                return
            }
            if characteristic === self.identity {
                guard let value = try? JSONDecoder().decode(MusicDeckBLEWire.Identity.self, from: data),
                      value.session == self.expectedSession else {
                    self.rejectedIdentity = true
                    self.skippedPeripherals.insert(peripheral.identifier)
                    self.central?.cancelPeripheralConnection(peripheral)
                    return
                }
                self.candidateTimeout?.cancel(); self.candidateTimeout = nil
                self.onIdentity?(MusicDeckEndpoint(host: value.host, port: value.port, displayName: value.displayName))
                self.onDiagnostic?("QRに一致するMacをBluetooth LEで発見")
                if let tx = self.tx { peripheral.setNotifyValue(true, for: tx) }
            } else if characteristic === self.tx {
                self.receive(data)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        onMain {
            guard self.isRunning, peripheral === self.peripheral, characteristic === self.tx else { return }
            guard error == nil, characteristic.isNotifying else {
                self.fail("Bluetooth LEの通知を開始できませんでした。")
                return
            }
            do {
                let invitation = MusicDeckNearbySecurity.Invitation()
                self.invitation = invitation
                let payload = try MusicDeckNearbySecurity.sealInvitation(invitation, secret: self.secret, transport: "ble")
                try self.enqueue(MusicDeckMessageFrame(type: .hello, payload: payload).encoded())
            } catch { self.fail("Bluetooth LEの接続要求を作成できませんでした。") }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        onMain {
            guard self.isRunning, peripheral === self.peripheral, characteristic === self.rx else { return }
            guard error == nil else {
                self.fail("Bluetooth LEで操作を送信できませんでした。")
                return
            }
            do { try self.writeQueue.acknowledge() }
            catch { self.fail("Bluetooth LEの送信確認に失敗しました。"); return }
            self.flushWrites(peripheral: peripheral, characteristic: characteristic)
        }
    }
}

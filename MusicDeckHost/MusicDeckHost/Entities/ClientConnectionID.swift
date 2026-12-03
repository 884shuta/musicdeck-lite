import Foundation

enum TransportKind: String, Hashable {
    case directTCP
    case multipeer
    case bluetoothLE
}

extension TransportKind {
    var displayName: String {
        switch self {
        case .directTCP: "ローカルネットワーク（TCP）"
        case .multipeer: "近距離ネットワーク（Multipeer）"
        case .bluetoothLE: "Bluetooth LE"
        }
    }

    var systemImageName: String {
        switch self {
        case .directTCP: "network"
        case .multipeer: "antenna.radiowaves.left.and.right"
        case .bluetoothLE: "dot.radiowaves.left.and.right"
        }
    }
}

/// UI に表示する、認証済み端末と実際に採用された primary transport です。
struct ConnectedDeviceSummary: Identifiable, Equatable {
    let deviceIdentity: String
    let displayName: String
    let transport: TransportKind

    var id: String { deviceIdentity }
}

struct ClientConnectionID: Hashable {
    let deviceIdentity: String
    let transport: TransportKind
    let generation: UInt64
}

struct PrimaryTransportChange: Equatable {
    let deviceIdentity: String
    let previous: TransportKind?
    let current: TransportKind?
}

/// 端末ごとに各 transport の最新世代と primary transport を保持します。
struct ClientConnectionOwnership {
    private var currentConnections: [String: [TransportKind: ClientConnectionID]] = [:]
    private var primaryTransports: [String: TransportKind] = [:]

    mutating func activate(_ connectionID: ClientConnectionID) -> PrimaryTransportChange? {
        let previous = primaryTransports[connectionID.deviceIdentity]
        currentConnections[connectionID.deviceIdentity, default: [:]][connectionID.transport] = connectionID

        let current = Self.preferredTransport(
            from: currentConnections[connectionID.deviceIdentity] ?? [:],
            fallback: previous
        )
        primaryTransports[connectionID.deviceIdentity] = current

        guard previous != current else { return nil }
        return PrimaryTransportChange(
            deviceIdentity: connectionID.deviceIdentity,
            previous: previous,
            current: current
        )
    }

    mutating func remove(_ connectionID: ClientConnectionID) -> (
        removed: Bool,
        primaryChange: PrimaryTransportChange?
    ) {
        guard currentConnections[connectionID.deviceIdentity]?[connectionID.transport] == connectionID else {
            return (false, nil)
        }

        let previous = primaryTransports[connectionID.deviceIdentity]
        currentConnections[connectionID.deviceIdentity]?.removeValue(forKey: connectionID.transport)

        let remainingConnections = currentConnections[connectionID.deviceIdentity] ?? [:]
        let current: TransportKind?
        if remainingConnections.isEmpty {
            current = nil
            currentConnections.removeValue(forKey: connectionID.deviceIdentity)
        } else {
            current = Self.preferredTransport(from: remainingConnections, fallback: nil)
        }

        if let current {
            primaryTransports[connectionID.deviceIdentity] = current
        } else {
            primaryTransports.removeValue(forKey: connectionID.deviceIdentity)
        }

        let change = previous == current
            ? nil
            : PrimaryTransportChange(
                deviceIdentity: connectionID.deviceIdentity,
                previous: previous,
                current: current
            )
        return (true, change)
    }

    func isCurrent(_ connectionID: ClientConnectionID) -> Bool {
        currentConnections[connectionID.deviceIdentity]?[connectionID.transport] == connectionID
    }

    func isPrimary(_ connectionID: ClientConnectionID) -> Bool {
        isCurrent(connectionID)
            && primaryTransports[connectionID.deviceIdentity] == connectionID.transport
    }

    func primaryTransport(for deviceIdentity: String) -> TransportKind? {
        primaryTransports[deviceIdentity]
    }

    mutating func removeAll() {
        currentConnections.removeAll()
        primaryTransports.removeAll()
    }

    private static func preferredTransport(
        from connections: [TransportKind: ClientConnectionID],
        fallback: TransportKind?
    ) -> TransportKind {
        if connections[.directTCP] != nil {
            return .directTCP
        }
        if connections[.multipeer] != nil {
            return .multipeer
        }
        if connections[.bluetoothLE] != nil {
            return .bluetoothLE
        }
        return fallback ?? .bluetoothLE
    }
}

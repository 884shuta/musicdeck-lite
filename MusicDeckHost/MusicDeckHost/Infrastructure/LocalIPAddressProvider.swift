import Foundation
import SystemConfiguration

/// iPhone が Mac へ直接 TCP 接続するために使うローカル IPv4 アドレス候補を選びます。
enum LocalIPAddressProvider {
    enum ConnectionKind: String, Codable {
        /// Mac 自身の Bonjour `.local` 名。DHCP アドレスより再接続に強い。
        case hostname
        case wired
        case wifi
        case localNetwork
        case other

        nonisolated var priority: Int {
            switch self {
            case .hostname: return -1
            case .wired: return 0
            case .wifi: return 1
            case .localNetwork: return 2
            case .other: return 3
            }
        }

        nonisolated var transportName: String {
            self == .wired ? "wiredTCP" : "directTCP"
        }
    }

    struct Candidate: Equatable {
        let host: String
        let interfaceName: String
        let interfaceDisplayName: String
        let kind: ConnectionKind
    }

    private struct InterfaceMetadata {
        let type: String
        let displayName: String
    }

    nonisolated static func fetch() -> String {
        candidates().first?.host ?? "127.0.0.1"
    }

    /// Remote が複数経路を試せるよう、安定した Bonjour `.local` 名、有線、Wi-Fi、その他LANの順に返します。
    nonisolated static func candidates() -> [Candidate] {
        let metadataByName = interfaceMetadataByName()
        var results: [Candidate] = []

        // Mac の hostname が有効な `.local` 名なら、DHCP で変わる IPv4 より先に載せる。
        // mDNS を使えないネットワークでは Remote が次の IPv4 候補へ自然にフォールバックする。
        if let localHostName = stableLocalHostName() {
            results.append(
                Candidate(
                    host: localHostName,
                    interfaceName: "hostname",
                    interfaceDisplayName: "Mac (.local)",
                    kind: .hostname
                )
            )
        }
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?

        guard getifaddrs(&ifaddrPointer) == 0, let firstAddress = ifaddrPointer else {
            return results
        }

        defer {
            freeifaddrs(ifaddrPointer)
        }

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddress
        while let current = cursor {
            defer {
                cursor = current.pointee.ifa_next
            }

            guard let addressPointer = current.pointee.ifa_addr,
                  addressPointer.pointee.sa_family == UInt8(AF_INET),
                  isUsableInterface(flags: current.pointee.ifa_flags) else {
                continue
            }

            let interfaceName = String(cString: current.pointee.ifa_name)
            guard let host = ipv4Address(from: addressPointer) else {
                continue
            }

            let metadata = metadataByName[interfaceName]
            let kind = classifyInterface(
                name: interfaceName,
                type: metadata?.type,
                displayName: metadata?.displayName
            )
            guard isUsableIPv4Address(host, for: kind) else {
                continue
            }
            results.append(
                Candidate(
                    host: host,
                    interfaceName: interfaceName,
                    interfaceDisplayName: metadata?.displayName ?? interfaceName,
                    kind: kind
                )
            )
        }

        return sortedCandidates(results)
    }

    nonisolated static func sortedCandidates(_ candidates: [Candidate]) -> [Candidate] {
        var seenHosts: Set<String> = []
        return candidates
            .sorted { lhs, rhs in
                if lhs.kind.priority != rhs.kind.priority {
                    return lhs.kind.priority < rhs.kind.priority
                }
                let lhsPrivateRank = privateIPv4Rank(lhs.host)
                let rhsPrivateRank = privateIPv4Rank(rhs.host)
                if lhsPrivateRank != rhsPrivateRank {
                    return lhsPrivateRank < rhsPrivateRank
                }
                if lhs.interfaceName != rhs.interfaceName {
                    return lhs.interfaceName.localizedStandardCompare(rhs.interfaceName) == .orderedAscending
                }
                return lhs.host.localizedStandardCompare(rhs.host) == .orderedAscending
            }
            .filter { candidate in
                seenHosts.insert(candidate.host).inserted
            }
    }

    /// システムに設定された Bonjour 名を DNS 検索せずに取得します。
    /// 空白を含む Computer Name は DNS として確実でないため候補にしません。
    nonisolated static func stableLocalHostName(hostName: String? = SCDynamicStoreCopyLocalHostName(nil) as String?) -> String? {
        let trimmed = (hostName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let localName = trimmed.lowercased().hasSuffix(".local")
            ? trimmed
            : "\(trimmed).local"
        let labels = localName.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.last?.lowercased() == "local",
              labels.dropLast().allSatisfy({ isDNSLabel(String($0)) }) else {
            return nil
        }
        return localName
    }

    nonisolated static func classifyInterface(
        name: String,
        type: String?,
        displayName: String?
    ) -> ConnectionKind {
        let normalizedType = (type ?? "").lowercased()
        let normalizedDisplayName = (displayName ?? "").lowercased()
        let normalizedName = name.lowercased()

        if normalizedType == (kSCNetworkInterfaceTypeIEEE80211 as String).lowercased()
            || normalizedDisplayName.contains("wi-fi")
            || normalizedDisplayName.contains("wifi")
            || normalizedDisplayName.contains("airport") {
            return .wifi
        }

        let isVirtualInterface = normalizedName.hasPrefix("utun")
            || normalizedName.hasPrefix("ipsec")
            || normalizedName.hasPrefix("ppp")
            || normalizedName.hasPrefix("awdl")
            || normalizedName.hasPrefix("llw")
            || normalizedName.hasPrefix("vmnet")
            || normalizedName.hasPrefix("vnic")
            || normalizedName.hasPrefix("docker")

        if isVirtualInterface
            && !normalizedDisplayName.contains("iphone")
            && !normalizedDisplayName.contains("thunderbolt") {
            return .other
        }

        if normalizedType == (kSCNetworkInterfaceTypeEthernet as String).lowercased()
            || normalizedDisplayName.contains("ethernet")
            || normalizedDisplayName.contains("usb")
            || normalizedDisplayName.contains("iphone")
            || normalizedDisplayName.contains("thunderbolt")
            || normalizedDisplayName.contains("wired") {
            return .wired
        }

        return .localNetwork
    }

    private nonisolated static func isDNSLabel(_ label: String) -> Bool {
        guard !label.isEmpty, label.utf8.count <= 63,
              !label.hasPrefix("-"), !label.hasSuffix("-") else {
            return false
        }
        return label.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || scalar.value == 45
        }
    }

    private nonisolated static func interfaceMetadataByName() -> [String: InterfaceMetadata] {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        var metadata: [String: InterfaceMetadata] = [:]

        for interface in interfaces {
            guard let bsdName = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
            metadata[bsdName] = InterfaceMetadata(
                type: (SCNetworkInterfaceGetInterfaceType(interface) as String?) ?? "",
                displayName: (SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?) ?? bsdName
            )
        }

        return metadata
    }

    private nonisolated static func isUsableInterface(flags: UInt32) -> Bool {
        let flags = Int32(flags)
        return flags & IFF_UP != 0
            && flags & IFF_RUNNING != 0
            && flags & IFF_LOOPBACK == 0
    }

    private nonisolated static func ipv4Address(from sockaddrPointer: UnsafePointer<sockaddr>) -> String? {
        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = getnameinfo(
            sockaddrPointer,
            socklen_t(sockaddrPointer.pointee.sa_len),
            &hostname,
            socklen_t(hostname.count),
            nil,
            0,
            NI_NUMERICHOST
        )
        guard result == 0 else { return nil }
        return String(cString: hostname)
    }

    nonisolated static func isUsableIPv4Address(
        _ address: String,
        for kind: ConnectionKind = .localNetwork
    ) -> Bool {
        let octets = address.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
            return false
        }
        guard let first = octets.first, first > 0, first < 224 else {
            return false
        }
        guard first != 127 else {
            return false
        }
        // DHCP がない Ethernet / USB 直結では 169.254/16 が正常な接続先になる。
        // Wi-Fi 等の link-local は到達不能候補になりやすいため、有線だけに限定する。
        if first == 169, octets.dropFirst().first == 254, kind != .wired {
            return false
        }
        return true
    }

    private nonisolated static func privateIPv4Rank(_ address: String) -> Int {
        let octets = address.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return 2 }
        if octets[0] == 10 || (octets[0] == 192 && octets[1] == 168) {
            return 0
        }
        if octets[0] == 172 && (16...31).contains(octets[1]) {
            return 0
        }
        if octets[0] == 100 && (64...127).contains(octets[1]) {
            return 1
        }
        return 2
    }
}

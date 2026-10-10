//
//  NetworkDetector.swift
//  MultiNicDownloader
//
//  Darwin BSD getifaddrs, SystemConfiguration, and NWPathMonitor interface detection.
//

import Foundation
import Network
import SystemConfiguration
import Darwin
import Combine

@MainActor
public final class NetworkDetector: ObservableObject {
    @Published public private(set) var detectedInterfaces: [NetworkInterfaceInfo] = []
    @Published public private(set) var nwInterfaceMap: [String: NWInterface] = [:]
    @Published public private(set) var isMonitoring: Bool = false

    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.multinic.networkdetector", qos: .utility)

    public init() {
        startMonitoring()
        refreshInterfaces()
    }

    deinit {
        pathMonitor.cancel()
    }

    /// Starts NWPathMonitor to dynamically listen for physical adapter plug/unplug events.
    public func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                // Update map of BSD name to live NWInterface
                var map: [String: NWInterface] = [:]
                for nwInterface in path.availableInterfaces {
                    map[nwInterface.name] = nwInterface
                }
                self.nwInterfaceMap = map
                self.refreshInterfaces()
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    /// Stops interface monitor.
    public func stopMonitoring() {
        pathMonitor.cancel()
        isMonitoring = false
    }

    /// Refreshes all active hardware network interfaces.
    public func refreshInterfaces() {
        let scMetadata = fetchSystemConfigurationMetadata()
        let activeBsdInterfaces = fetchActiveIPv4BsdInterfaces()

        var results: [NetworkInterfaceInfo] = []

        for bsd in activeBsdInterfaces {
            let scInfo = scMetadata[bsd.name]
            let displayName = scInfo?.displayName ?? bsd.name
            let hwType = determineHardwareType(
                bsdName: bsd.name,
                scType: scInfo?.scType,
                displayName: displayName
            )
            
            // Preserve user selection if this interface was already known
            let existing = detectedInterfaces.first { $0.interfaceName == bsd.name }
            let isSelected = existing?.isSelected ?? true
            let workerCount = existing?.workerCount ?? 2

            let info = NetworkInterfaceInfo(
                id: bsd.name,
                interfaceName: bsd.name,
                displayName: displayName,
                ipAddress: bsd.ipAddress,
                interfaceIndex: bsd.index,
                hardwareType: hwType,
                isSelected: isSelected,
                workerCount: workerCount,
                isOnline: true
            )
            results.append(info)
        }

        // Sort: Wi-Fi first, then Ethernet, Cellular, Thunderbolt, then alphabetically
        results.sort { (a, b) -> Bool in
            let scoreA = typePriority(a.hardwareType)
            let scoreB = typePriority(b.hardwareType)
            if scoreA != scoreB {
                return scoreA < scoreB
            }
            return a.interfaceName < b.interfaceName
        }

        self.detectedInterfaces = results
    }

    private func typePriority(_ type: HardwareType) -> Int {
        switch type {
        case .wifi: return 1
        case .ethernet: return 2
        case .cellular: return 3
        case .thunderbolt: return 4
        case .bridge: return 5
        case .other: return 6
        }
    }

    // MARK: - Darwin BSD getifaddrs Enumeration

    private struct RawBsdInterface {
        let name: String
        let ipAddress: String
        let index: UInt32
    }

    private func fetchActiveIPv4BsdInterfaces() -> [RawBsdInterface] {
        var results: [RawBsdInterface] = []
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?

        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return []
        }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        var seenNames = Set<String>()

        while let ifa = ptr {
            let flags = Int32(ifa.pointee.ifa_flags)
            let name = String(cString: ifa.pointee.ifa_name)

            // 1. Exclude loopback interfaces (lo0, IFF_LOOPBACK)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            // 2. Exclude inactive / down interfaces (IFF_UP | IFF_RUNNING must be set)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0

            if !isLoopback && isUp && isRunning {
                // Check for IPv4 socket address (AF_INET)
                if let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                    var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                    var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    inet_ntop(AF_INET, &addr.sin_addr, &hostBuffer, socklen_t(hostBuffer.count))
                    let ip = String(cString: hostBuffer)

                    // 3. Exclude APIPA / link-local addresses (169.254.0.0/16) and 0.0.0.0
                    if !ip.hasPrefix("169.254.") && ip != "0.0.0.0" && !seenNames.contains(name) {
                        let ifIndex = if_nametoindex(name)
                        results.append(RawBsdInterface(name: name, ipAddress: ip, index: ifIndex))
                        seenNames.insert(name)
                    }
                }
            }

            ptr = ifa.pointee.ifa_next
        }

        return results
    }

    // MARK: - SystemConfiguration Metadata Resolution

    private struct ScInterfaceMetadata {
        let displayName: String
        let scType: String
    }

    private func fetchSystemConfigurationMetadata() -> [String: ScInterfaceMetadata] {
        var map: [String: ScInterfaceMetadata] = [:]

        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else {
            return map
        }

        for iface in interfaces {
            if let bsdName = SCNetworkInterfaceGetBSDName(iface) as String? {
                let displayName = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String? ?? bsdName
                let scType = SCNetworkInterfaceGetInterfaceType(iface) as String? ?? ""
                map[bsdName] = ScInterfaceMetadata(displayName: displayName, scType: scType)
            }
        }

        return map
    }

    // MARK: - Hardware Type Classification

    private func determineHardwareType(bsdName: String, scType: String?, displayName: String) -> HardwareType {
        let lowerDisplay = displayName.lowercased()
        let lowerType = (scType ?? "").lowercased()

        // Cellular / iPhone USB tethering checks
        if lowerDisplay.contains("iphone") ||
           lowerDisplay.contains("cellular") ||
           lowerDisplay.contains("hotspot") ||
           lowerDisplay.contains("ipad") ||
           lowerType.contains("wwan") {
            return .cellular
        }

        // Wi-Fi checks
        if lowerDisplay.contains("wi-fi") ||
           lowerDisplay.contains("wifi") ||
           lowerDisplay.contains("airport") ||
           lowerType.contains("ieee80211") ||
           lowerType.contains("wifi") {
            return .wifi
        }

        // Thunderbolt Bridge check
        if lowerDisplay.contains("thunderbolt bridge") || lowerDisplay.contains("bridge") || lowerType.contains("bridge") {
            return .bridge
        }

        // Thunderbolt check
        if lowerDisplay.contains("thunderbolt") {
            return .thunderbolt
        }

        // Ethernet check
        if lowerDisplay.contains("ethernet") || lowerDisplay.contains("lan") || lowerType.contains("ethernet") {
            return .ethernet
        }

        return .other
    }

    // MARK: - User Interface Selection Management

    public func toggleInterfaceSelection(id: String) {
        if let idx = detectedInterfaces.firstIndex(where: { $0.id == id }) {
            detectedInterfaces[idx].isSelected.toggle()
        }
    }

    public func setWorkerCount(id: String, count: Int) {
        if let idx = detectedInterfaces.firstIndex(where: { $0.id == id }) {
            detectedInterfaces[idx].workerCount = max(1, min(8, count))
        }
    }
}

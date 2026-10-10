//
//  Models.swift
//  MultiNicDownloader
//
//  Data models for network interfaces, chunk scheduling, file metadata, and telemetry.
//

import Foundation
import Network
import SwiftUI

// MARK: - Hardware Network Types

public enum HardwareType: String, CaseIterable, Sendable {
    case wifi = "Wi-Fi"
    case ethernet = "Ethernet"
    case cellular = "Cellular"
    case thunderbolt = "Thunderbolt"
    case bridge = "Bridge"
    case other = "Other"

    public var iconName: String {
        switch self {
        case .wifi:
            return "wifi"
        case .ethernet:
            return "cable.connector"
        case .cellular:
            return "iphone"
        case .thunderbolt:
            return "bolt.horizontal"
        case .bridge:
            return "point.3.filled.connected.trianglepath.dotted"
        case .other:
            return "network"
        }
    }

    public var title: String {
        switch self {
        case .wifi:
            return "Wi-Fi"
        case .ethernet:
            return "Ethernet Adapter"
        case .cellular:
            return "iPhone USB Tethering"
        case .thunderbolt:
            return "Thunderbolt"
        case .bridge:
            return "Thunderbolt Bridge"
        case .other:
            return "Network Adapter"
        }
    }

    public var themeColor: Color {
        switch self {
        case .wifi:
            return .blue
        case .ethernet:
            return .green
        case .cellular:
            return .orange
        case .thunderbolt:
            return .purple
        case .bridge:
            return .teal
        case .other:
            return .gray
        }
    }
}

// MARK: - Network Interface Model

public struct NetworkInterfaceInfo: Identifiable, Sendable, Hashable {
    public let id: String                    // Usually the BSD name e.g. "en0"
    public let interfaceName: String        // "en0", "en5", etc.
    public let displayName: String          // "Wi-Fi", "iPhone USB", etc.
    public let ipAddress: String            // "192.168.1.50"
    public let interfaceIndex: UInt32       // if_nametoindex("en0")
    public let hardwareType: HardwareType   // Wi-Fi, Ethernet, Cellular, etc.
    public var isSelected: Bool             // User-selected for multi-NIC pooling
    public var workerCount: Int             // Concurrent workers on this NIC (default: 2..4)
    public var isOnline: Bool               // Actively up and running
    
    // NWInterface reference for Network.framework binding
    public var nwInterfaceName: String { interfaceName }
    
    public init(
        id: String? = nil,
        interfaceName: String,
        displayName: String,
        ipAddress: String,
        interfaceIndex: UInt32,
        hardwareType: HardwareType,
        isSelected: Bool = true,
        workerCount: Int = 2,
        isOnline: Bool = true
    ) {
        self.id = id ?? interfaceName
        self.interfaceName = interfaceName
        self.displayName = displayName
        self.ipAddress = ipAddress
        self.interfaceIndex = interfaceIndex
        self.hardwareType = hardwareType
        self.isSelected = isSelected
        self.workerCount = workerCount
        self.isOnline = isOnline
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(interfaceName)
        hasher.combine(ipAddress)
        hasher.combine(interfaceIndex)
    }

    public static func == (lhs: NetworkInterfaceInfo, rhs: NetworkInterfaceInfo) -> Bool {
        lhs.interfaceName == rhs.interfaceName &&
        lhs.ipAddress == rhs.ipAddress &&
        lhs.interfaceIndex == rhs.interfaceIndex &&
        lhs.isSelected == rhs.isSelected &&
        lhs.workerCount == rhs.workerCount &&
        lhs.isOnline == rhs.isOnline
    }
}

// MARK: - Chunk Scheduling Models

public enum ChunkStatus: Sendable, Equatable {
    case pending
    case downloading(workerId: String, interfaceName: String, progress: Double)
    case completed
    case failed(error: String, retryCount: Int)
}

public struct DownloadChunk: Identifiable, Sendable, Equatable {
    public let id: Int                     // Sequential block index (0, 1, 2, ...)
    public let startByte: Int64            // Offset in file
    public let endByte: Int64              // Inclusive end offset
    public var completedBytes: Int64       // Bytes downloaded so far
    public var status: ChunkStatus         // Current state
    public var assignedInterface: String?  // Interface name performing this chunk
    public var retryCount: Int             // Failures before success
    
    public var totalBytes: Int64 {
        return max(0, endByte - startByte + 1)
    }

    public var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(completedBytes) / Double(totalBytes)
    }

    public init(
        id: Int,
        startByte: Int64,
        endByte: Int64,
        completedBytes: Int64 = 0,
        status: ChunkStatus = .pending,
        assignedInterface: String? = nil,
        retryCount: Int = 0
    ) {
        self.id = id
        self.startByte = startByte
        self.endByte = endByte
        self.completedBytes = completedBytes
        self.status = status
        self.assignedInterface = assignedInterface
        self.retryCount = retryCount
    }
}

// MARK: - Remote File Metadata

public struct FileMetadata: Sendable, Equatable {
    public let url: URL
    public let filename: String
    public let totalSize: Int64
    public let supportsByteRanges: Bool
    public let eTag: String?
    public let contentType: String?

    public init(
        url: URL,
        filename: String,
        totalSize: Int64,
        supportsByteRanges: Bool,
        eTag: String? = nil,
        contentType: String? = nil
    ) {
        self.url = url
        self.filename = filename
        self.totalSize = totalSize
        self.supportsByteRanges = supportsByteRanges
        self.eTag = eTag
        self.contentType = contentType
    }
}

// MARK: - Download State

public enum DownloadState: Sendable, Equatable {
    case idle
    case probing
    case downloading
    case paused
    case completed
    case cancelled
    case failed(String)

    public var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }

    public var canStart: Bool {
        switch self {
        case .idle, .cancelled, .failed, .completed:
            return true
        default:
            return false
        }
    }

    public var canPause: Bool {
        return self == .downloading
    }

    public var canResume: Bool {
        return self == .paused
    }
}

// MARK: - Telemetry & Metrics Models

public struct InterfaceMetrics: Sendable, Equatable {
    public let interfaceId: String
    public let interfaceName: String
    public var speedBytesPerSec: Double
    public var totalBytesDownloaded: Int64
    public var activeWorkers: Int

    public init(
        interfaceId: String,
        interfaceName: String,
        speedBytesPerSec: Double = 0,
        totalBytesDownloaded: Int64 = 0,
        activeWorkers: Int = 0
    ) {
        self.interfaceId = interfaceId
        self.interfaceName = interfaceName
        self.speedBytesPerSec = speedBytesPerSec
        self.totalBytesDownloaded = totalBytesDownloaded
        self.activeWorkers = activeWorkers
    }

    public var formattedSpeed: String {
        return MetricFormatter.formatBytesPerSecond(speedBytesPerSec)
    }

    public var formattedMbps: String {
        return MetricFormatter.formatMbps(speedBytesPerSec)
    }

    public var formattedTotalBytes: String {
        return MetricFormatter.formatByteCount(totalBytesDownloaded)
    }
}

public struct OverallMetrics: Sendable, Equatable {
    public var totalBytesDownloaded: Int64
    public var totalBytesExpected: Int64
    public var aggregateSpeedBytesPerSec: Double
    public var etaSeconds: TimeInterval?
    public var elapsedSeconds: TimeInterval

    public init(
        totalBytesDownloaded: Int64 = 0,
        totalBytesExpected: Int64 = 0,
        aggregateSpeedBytesPerSec: Double = 0,
        etaSeconds: TimeInterval? = nil,
        elapsedSeconds: TimeInterval = 0
    ) {
        self.totalBytesDownloaded = totalBytesDownloaded
        self.totalBytesExpected = totalBytesExpected
        self.aggregateSpeedBytesPerSec = aggregateSpeedBytesPerSec
        self.etaSeconds = etaSeconds
        self.elapsedSeconds = elapsedSeconds
    }

    public var progressPercentage: Double {
        guard totalBytesExpected > 0 else { return 0 }
        return min(1.0, max(0.0, Double(totalBytesDownloaded) / Double(totalBytesExpected)))
    }

    public var formattedAggregateSpeed: String {
        return MetricFormatter.formatBytesPerSecond(aggregateSpeedBytesPerSec)
    }

    public var formattedAggregateMbps: String {
        return MetricFormatter.formatMbps(aggregateSpeedBytesPerSec)
    }

    public var formattedProgress: String {
        return String(format: "%.1f%%", progressPercentage * 100.0)
    }

    public var formattedSizeFraction: String {
        let current = MetricFormatter.formatByteCount(totalBytesDownloaded)
        let total = MetricFormatter.formatByteCount(totalBytesExpected)
        return "\(current) / \(total)"
    }

    public var formattedETA: String {
        guard let eta = etaSeconds, eta.isFinite, eta > 0 else {
            return aggregateSpeedBytesPerSec > 0 ? "Calculating..." : "--"
        }
        let minutes = Int(eta) / 60
        let seconds = Int(eta) % 60
        if minutes > 60 {
            let hours = minutes / 60
            let remMinutes = minutes % 60
            return "\(hours)h \(remMinutes)m left"
        } else if minutes > 0 {
            return "\(minutes)m \(seconds)s left"
        } else {
            return "\(seconds)s left"
        }
    }

    public var formattedElapsed: String {
        let mins = Int(elapsedSeconds) / 60
        let secs = Int(elapsedSeconds) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

// MARK: - Format Utilities

public enum MetricFormatter {
    public static func formatByteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    public static func formatBytesPerSecond(_ bytesPerSec: Double) -> String {
        guard bytesPerSec.isFinite && bytesPerSec >= 0 else { return "0.0 MB/s" }
        if bytesPerSec >= 1_073_741_824 {
            return String(format: "%.2f GB/s", bytesPerSec / 1_073_741_824.0)
        } else if bytesPerSec >= 1_048_576 {
            return String(format: "%.2f MB/s", bytesPerSec / 1_048_576.0)
        } else if bytesPerSec >= 1024 {
            return String(format: "%.1f KB/s", bytesPerSec / 1024.0)
        } else {
            return String(format: "%.0f B/s", bytesPerSec)
        }
    }

    public static func formatMbps(_ bytesPerSec: Double) -> String {
        guard bytesPerSec.isFinite && bytesPerSec >= 0 else { return "0.0 Mbps" }
        let bitsPerSec = bytesPerSec * 8.0
        if bitsPerSec >= 1_000_000_000 {
            return String(format: "%.2f Gbps", bitsPerSec / 1_000_000_000.0)
        } else if bitsPerSec >= 1_000_000 {
            return String(format: "%.1f Mbps", bitsPerSec / 1_000_000.0)
        } else if bitsPerSec >= 1000 {
            return String(format: "%.0f Kbps", bitsPerSec / 1000.0)
        } else {
            return String(format: "%.0f bps", bitsPerSec)
        }
    }
}

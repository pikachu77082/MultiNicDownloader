//
//  DownloadMetrics.swift
//  MultiNicDownloader
//
//  Real-time telemetry and speed tracking engine with 500ms rolling byte-counter window.
//

import Foundation

public struct MetricsSnapshot: Sendable {
    public let overall: OverallMetrics
    public let interfaceMetrics: [String: InterfaceMetrics]
}

/// Actor that coordinates real-time throughput tracking for multi-NIC transfers.
public actor DownloadMetricsCollector {
    private var totalBytesExpected: Int64 = 0
    private var totalBytesDownloaded: Int64 = 0
    private var startTime: Date?
    
    // Per-interface state
    private struct InterfaceState {
        let name: String
        var totalBytes: Int64 = 0
        var windowBytes: Int64 = 0
        var smoothedSpeed: Double = 0
        var activeWorkers: Int = 0
    }
    
    private var interfaces: [String: InterfaceState] = [:]
    private var lastSampleTime: Date = Date()
    private var timerTask: Task<Void, Never>?
    private var isRunning: Bool = false

    // Exponential moving average smoothing factor (0.3 = 30% current, 70% previous)
    private let emaAlpha: Double = 0.35

    public init() {}

    deinit {
        timerTask?.cancel()
    }

    /// Resets all metrics for a new download session.
    public func reset(totalBytesExpected: Int64, activeInterfaces: [NetworkInterfaceInfo]) {
        self.totalBytesExpected = totalBytesExpected
        self.totalBytesDownloaded = 0
        self.startTime = Date()
        self.lastSampleTime = Date()
        self.interfaces.removeAll()

        for nic in activeInterfaces {
            self.interfaces[nic.id] = InterfaceState(
                name: nic.displayName,
                totalBytes: 0,
                windowBytes: 0,
                smoothedSpeed: 0,
                activeWorkers: 0
            )
        }
    }

    /// Updates active worker count for a given interface.
    public func setActiveWorkers(count: Int, for interfaceId: String) {
        if var state = interfaces[interfaceId] {
            state.activeWorkers = count
            interfaces[interfaceId] = state
        }
    }

    /// Records newly downloaded bytes for a specific physical network adapter.
    public func recordBytes(_ count: Int, for interfaceId: String) {
        let count64 = Int64(count)
        totalBytesDownloaded += count64

        if var state = interfaces[interfaceId] {
            state.totalBytes += count64
            state.windowBytes += count64
            interfaces[interfaceId] = state
        } else {
            var state = InterfaceState(name: interfaceId)
            state.totalBytes = count64
            state.windowBytes = count64
            interfaces[interfaceId] = state
        }
    }

    /// Starts the 500ms periodic sampling loop.
    public func start(onUpdate: @escaping @Sendable (MetricsSnapshot) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        startTime = Date()
        lastSampleTime = Date()

        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000) // 500 ms
                guard let self = self else { break }
                let snapshot = await self.sampleTick()
                onUpdate(snapshot)
            }
        }
    }

    /// Stops the sampling loop.
    public func stop() {
        isRunning = false
        timerTask?.cancel()
        timerTask = nil
    }

    /// Executes a sample calculation tick every 500ms.
    private func sampleTick() -> MetricsSnapshot {
        let now = Date()
        let elapsedInterval = max(0.001, now.timeIntervalSince(lastSampleTime))
        lastSampleTime = now

        let totalElapsed = startTime.map { now.timeIntervalSince($0) } ?? 0

        var outInterfaceMetrics: [String: InterfaceMetrics] = [:]
        var aggregateInstantSpeed: Double = 0

        for (id, state) in interfaces {
            let instantSpeed = Double(state.windowBytes) / elapsedInterval
            
            // Apply Exponential Moving Average for smooth UI readout
            let smoothed: Double
            if state.smoothedSpeed == 0 {
                smoothed = instantSpeed
            } else {
                smoothed = (emaAlpha * instantSpeed) + ((1.0 - emaAlpha) * state.smoothedSpeed)
            }

            var updated = state
            updated.smoothedSpeed = smoothed
            updated.windowBytes = 0 // Reset rolling byte window
            interfaces[id] = updated

            aggregateInstantSpeed += smoothed

            outInterfaceMetrics[id] = InterfaceMetrics(
                interfaceId: id,
                interfaceName: state.name,
                speedBytesPerSec: smoothed,
                totalBytesDownloaded: state.totalBytes,
                activeWorkers: state.activeWorkers
            )
        }

        // Calculate ETA
        let remainingBytes = max(0, totalBytesExpected - totalBytesDownloaded)
        let eta: TimeInterval?
        if aggregateInstantSpeed > 1024 && remainingBytes > 0 {
            eta = Double(remainingBytes) / aggregateInstantSpeed
        } else if remainingBytes == 0 && totalBytesExpected > 0 {
            eta = 0
        } else {
            eta = nil
        }

        let overall = OverallMetrics(
            totalBytesDownloaded: totalBytesDownloaded,
            totalBytesExpected: totalBytesExpected,
            aggregateSpeedBytesPerSec: aggregateInstantSpeed,
            etaSeconds: eta,
            elapsedSeconds: totalElapsed
        )

        return MetricsSnapshot(
            overall: overall,
            interfaceMetrics: outInterfaceMetrics
        )
    }

    /// Produces a final snapshot upon completion.
    public func finalize() -> MetricsSnapshot {
        return sampleTick()
    }
}

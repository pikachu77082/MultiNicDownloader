//
//  InterfaceCard.swift
//  MultiNicDownloader
//
//  Component representing a physical network adapter card with toggle,
//  hardware metadata, worker stepper, and real-time throughput badge.
//

import SwiftUI

public struct InterfaceCard: View {
    public let interface: NetworkInterfaceInfo
    public let metrics: InterfaceMetrics?
    public let isDownloading: Bool
    public let onToggle: () -> Void
    public let onWorkerCountChange: (Int) -> Void

    public init(
        interface: NetworkInterfaceInfo,
        metrics: InterfaceMetrics?,
        isDownloading: Bool,
        onToggle: @escaping () -> Void,
        onWorkerCountChange: @escaping (Int) -> Void
    ) {
        self.interface = interface
        self.metrics = metrics
        self.isDownloading = isDownloading
        self.onToggle = onToggle
        self.onWorkerCountChange = onWorkerCountChange
    }

    public var body: some View {
        HStack(spacing: 14) {
            // Checkbox Toggle
            Toggle("Enable \(interface.displayName)", isOn: Binding(
                get: { interface.isSelected },
                set: { _ in onToggle() }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(isDownloading)

            // Hardware Icon Badge
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(interface.hardwareType.themeColor.opacity(0.18))
                    .frame(width: 42, height: 42)

                Image(systemName: interface.hardwareType.iconName)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(interface.hardwareType.themeColor)
            }

            // Interface Metadata (Human name, BSD ID, IP)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(interface.displayName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.primary)

                    // BSD Interface Tag (e.g. en0)
                    Text(interface.interfaceName)
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14))
                        .clipShape(Capsule())
                }

                HStack(spacing: 8) {
                    Text(interface.ipAddress)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.secondary)

                    Text("•")
                        .foregroundColor(.secondary.opacity(0.5))

                    Text(interface.hardwareType.title)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            // Worker Concurrency Stepper (e.g. 2 workers)
            HStack(spacing: 6) {
                Text("\(interface.workerCount) workers")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                Stepper("Adjust worker count for \(interface.displayName)", value: Binding(
                    get: { interface.workerCount },
                    set: { onWorkerCountChange($0) }
                ), in: 1...8)
                .labelsHidden()
                .disabled(isDownloading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(8)

            // Live Speed Pill Badge
            if let m = metrics, m.speedBytesPerSec > 0 {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                    
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(m.formattedSpeed)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundColor(.green)

                        Text(m.formattedMbps)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.green.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.green.opacity(0.3), lineWidth: 1)
                )
                .cornerRadius(8)
            } else {
                HStack(spacing: 5) {
                    Circle()
                        .fill(interface.isSelected ? Color.blue.opacity(0.6) : Color.gray.opacity(0.4))
                        .frame(width: 7, height: 7)

                    Text(interface.isSelected ? "Ready" : "Disabled")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.secondary.opacity(0.08))
                .cornerRadius(8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(interface.isSelected ? Color(nsColor: .controlBackgroundColor).opacity(0.85) : Color.secondary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(interface.isSelected ? interface.hardwareType.themeColor.opacity(0.3) : Color.secondary.opacity(0.1), lineWidth: 1)
        )
    }
}

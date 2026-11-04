//
//  ProgressCard.swift
//  MultiNicDownloader
//
//  Aggregate progress card displaying combined throughput, progress bar,
//  size breakdown, ETA, and elapsed duration.
//

import SwiftUI

public struct ProgressCard: View {
    public let metrics: OverallMetrics
    public let downloadState: DownloadState
    public let filename: String?

    public init(metrics: OverallMetrics, downloadState: DownloadState, filename: String?) {
        self.metrics = metrics
        self.downloadState = downloadState
        self.filename = filename
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header Row: Filename and Combined Speed Hero Readout
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    if let name = filename {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.fill")
                                .foregroundColor(.blue)
                            Text(name)
                                .font(.system(size: 15, weight: .bold))
                                .lineLimit(1)
                        }
                    } else {
                        Text("Download Progress")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.secondary)
                    }

                    Text(stateDescription)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                Spacer()

                // Aggregate Speed Readout
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.fill")
                            .foregroundColor(.yellow)
                            .font(.system(size: 14))

                        Text(metrics.formattedAggregateSpeed)
                            .font(.system(size: 22, weight: .heavy, design: .rounded))
                            .foregroundColor(.primary)
                    }

                    Text(metrics.formattedAggregateMbps)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            // High Precision Progress Bar
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        // Background track
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.secondary.opacity(0.15))
                            .frame(height: 10)

                        // Filled progress
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.blue, Color.cyan, Color.green],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(0, min(geo.size.width, geo.size.width * CGFloat(metrics.progressPercentage))), height: 10)
                            .animation(.linear(duration: 0.3), value: metrics.progressPercentage)
                    }
                }
                .frame(height: 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Download Progress")
                .accessibilityValue("\(Int(metrics.progressPercentage * 100)) percent")

                // Stats Row: Downloaded / Total & ETA
                HStack {
                    Text(metrics.formattedSizeFraction)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(.primary)

                    Text("(\(metrics.formattedProgress))")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.blue)

                    Spacer()

                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "hourglass")
                                .font(.system(size: 10))
                            Text(metrics.formattedETA)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(.secondary)

                        Text("•")
                            .foregroundColor(.secondary.opacity(0.4))

                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.system(size: 10))
                            Text(metrics.formattedElapsed)
                                .font(.system(size: 11, design: .monospaced))
                        }
                        .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.9))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.secondary.opacity(0.12), lineWidth: 1)
        )
    }

    private var stateDescription: String {
        switch downloadState {
        case .idle:
            return "Waiting to begin transfer"
        case .probing:
            return "Connecting and checking server range capabilities..."
        case .downloading:
            return "Aggregating bandwidth across active physical adapters"
        case .paused:
            return "Transfer paused"
        case .completed:
            return "Transfer successfully completed"
        case .cancelled:
            return "Transfer cancelled"
        case .failed(let err):
            return "Error: \(err)"
        }
    }
}

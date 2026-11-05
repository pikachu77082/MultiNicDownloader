//
//  ChunkMapView.swift
//  MultiNicDownloader
//
//  Visual grid showing chunk distribution and concurrent work-stealing across physical adapters.
//

import SwiftUI

public struct ChunkMapView: View {
    public let chunks: [DownloadChunk]

    private let columns = [
        GridItem(.adaptive(minimum: 14, maximum: 20), spacing: 4)
    ]

    public init(chunks: [DownloadChunk]) {
        self.chunks = chunks
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Chunk Distribution Map")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.primary)

                Spacer()

                HStack(spacing: 12) {
                    legendItem(color: .green, title: "Completed")
                    legendItem(color: .blue, title: "Streaming")
                    legendItem(color: Color.secondary.opacity(0.25), title: "Pending")
                    legendItem(color: .red, title: "Retrying")
                }
            }

            if chunks.isEmpty {
                HStack {
                    Spacer()
                    Text("Chunk allocation will appear once download begins")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .padding(.vertical, 12)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(chunks) { chunk in
                            chunkBlock(chunk)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 120)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.8))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.secondary.opacity(0.1), lineWidth: 1)
        )
    }

    private func chunkBlock(_ chunk: DownloadChunk) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(chunkColor(chunk))
            .frame(height: 14)
            .help(chunkTooltip(chunk))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Chunk \(chunk.id + 1)")
            .accessibilityValue(chunkAccessibleStatus(chunk))
    }

    private func chunkColor(_ chunk: DownloadChunk) -> Color {
        switch chunk.status {
        case .completed:
            return .green
        case .downloading:
            return .blue
        case .failed:
            return .red
        case .pending:
            return Color.secondary.opacity(0.2)
        }
    }

    private func chunkTooltip(_ chunk: DownloadChunk) -> String {
        let size = MetricFormatter.formatByteCount(chunk.totalBytes)
        let range = "Bytes \(chunk.startByte) - \(chunk.endByte)"
        switch chunk.status {
        case .completed:
            return "Chunk #\(chunk.id + 1) (\(size)): Completed\n\(range)"
        case .downloading(let worker, let iface, let progress):
            let pct = String(format: "%.0f%%", progress * 100)
            return "Chunk #\(chunk.id + 1) (\(size)): \(pct) via \(iface) [\(worker)]\n\(range)"
        case .failed(let err, let retries):
            return "Chunk #\(chunk.id + 1): Error (\(err)), Retry #\(retries)"
        case .pending:
            return "Chunk #\(chunk.id + 1) (\(size)): Pending\n\(range)"
        }
    }

    private func chunkAccessibleStatus(_ chunk: DownloadChunk) -> String {
        switch chunk.status {
        case .completed:
            return "Completed"
        case .downloading(_, let iface, let progress):
            let pct = String(format: "%.0f%%", progress * 100)
            return "Downloading \(pct) via \(iface)"
        case .failed(_, let retries):
            return "Failed, retry \(retries)"
        case .pending:
            return "Pending"
        }
    }

    private func legendItem(color: Color, title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
    }
}

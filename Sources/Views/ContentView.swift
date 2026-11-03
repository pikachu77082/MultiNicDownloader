//
//  ContentView.swift
//  MultiNicDownloader
//
//  Primary macOS SwiftUI interface following macOS Sonoma/Sequoia HIG.
//

import SwiftUI

public struct ContentView: View {
    @StateObject private var viewModel = AppViewModel()

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // MARK: - Header & Hero Area
                headerSection

                // MARK: - URL & Destination Input Card
                inputSection

                // MARK: - Adapter Selection Section
                adapterSection

                // MARK: - Aggregate Progress Section
                if viewModel.downloadState.isDownloading ||
                   viewModel.downloadState == .probing ||
                   viewModel.downloadState == .paused ||
                   viewModel.overallMetrics.totalBytesDownloaded > 0 {
                    ProgressCard(
                        metrics: viewModel.overallMetrics,
                        downloadState: viewModel.downloadState,
                        filename: viewModel.currentMetadata?.filename
                    )

                    ChunkMapView(chunks: viewModel.chunks)
                }

                // MARK: - Completion Banner
                if viewModel.downloadState == .completed {
                    completionBanner
                }

                // MARK: - Error Banner
                if let err = viewModel.errorMessage {
                    errorBanner(err)
                }

                // MARK: - Status Bar
                statusBar
            }
            .padding(24)
        }
        .frame(minWidth: 780, minHeight: 640)
        .background(
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
        )
        .onAppear {
            viewModel.checkClipboardForURL()
        }
    }

    // MARK: - Header Section

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.blue, Color.cyan],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 48, height: 48)
                    .shadow(color: Color.blue.opacity(0.3), radius: 8, x: 0, y: 4)

                Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Multi-NIC Bandwidth Aggregator")
                        .font(.system(size: 20, weight: .bold))

                    Text("macOS 14+")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .clipShape(Capsule())
                }

                Text("Bond multiple active hardware interfaces (Wi-Fi, Ethernet, iPhone USB, Thunderbolt) to accelerate high-speed downloads.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
    }

    // MARK: - Input Section (URL & Destination Folder)

    private var inputSection: some View {
        VStack(spacing: 12) {
            // URL Input Row
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .foregroundColor(.secondary)
                    .font(.system(size: 14))

                TextField("Enter or paste HTTP/HTTPS download URL...", text: $viewModel.urlInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .disabled(viewModel.downloadState.isDownloading)

                if !viewModel.urlInput.isEmpty && !viewModel.downloadState.isDownloading {
                    Button {
                        viewModel.urlInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                            .accessibilityLabel("Clear URL")
                            .help("Clear URL")
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    viewModel.pasteClipboardURL()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard")
                        Text("Paste")
                    }
                    .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.downloadState.isDownloading)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
            )

            // Destination Folder Selector & Action Controls
            HStack(spacing: 12) {
                // Destination Folder Selector
                Button {
                    viewModel.selectDestinationFolder()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .foregroundColor(.blue)
                        Text("Save to:")
                            .foregroundColor(.secondary)
                        Text(viewModel.destinationFolderName)
                            .fontWeight(.medium)
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.downloadState.isDownloading)

                Spacer()

                // Action Buttons (Start / Pause / Resume / Cancel)
                if viewModel.downloadState.canStart {
                    Button {
                        viewModel.startDownload()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                            Text("Start Multi-NIC Download")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(viewModel.urlInput.isEmpty || viewModel.selectedInterfaces.isEmpty)
                    .help((viewModel.urlInput.isEmpty || viewModel.selectedInterfaces.isEmpty) ? "Please enter a URL and select at least one interface to start" : "Start Multi-NIC Download")
                }

                if viewModel.downloadState.canPause {
                    Button {
                        viewModel.pauseDownload()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "pause.fill")
                            Text("Pause")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.bordered)
                }

                if viewModel.downloadState.canResume {
                    Button {
                        viewModel.resumeDownload()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                            Text("Resume")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                }

                if viewModel.downloadState.isDownloading || viewModel.downloadState == .paused {
                    Button {
                        viewModel.cancelDownload()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "xmark.circle")
                            Text("Cancel")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.secondary.opacity(0.12), lineWidth: 1)
        )
    }

    // MARK: - Network Adapters Section

    private var adapterSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active Physical Network Interfaces")
                        .font(.system(size: 14, weight: .bold))

                    Text("Sockets are explicitly bound to physical Darwin adapter indices via IP_BOUND_IF.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                Spacer()

                Button {
                    viewModel.refreshAdapters()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("Refresh Adapters")
                    }
                    .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundColor(.blue)
            }

            if viewModel.availableInterfaces.isEmpty {
                HStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Image(systemName: "network.slash")
                            .font(.system(size: 24))
                            .foregroundColor(.secondary)
                        Text("No active physical IPv4 network adapters found")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 24)
                    Spacer()
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(viewModel.availableInterfaces) { nic in
                        InterfaceCard(
                            interface: nic,
                            metrics: viewModel.interfaceMetrics[nic.id],
                            isDownloading: viewModel.downloadState.isDownloading,
                            onToggle: {
                                viewModel.toggleInterface(id: nic.id)
                            },
                            onWorkerCountChange: { count in
                                viewModel.setWorkerCount(id: nic.id, count: count)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Completion Banner

    private var completionBanner: some View {
        HStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 32))
                .foregroundColor(.green)

            VStack(alignment: .leading, spacing: 3) {
                Text("Transfer Completed Successfully!")
                    .font(.system(size: 15, weight: .bold))

                if let meta = viewModel.currentMetadata {
                    Text("\(meta.filename) (\(MetricFormatter.formatByteCount(meta.totalSize))) saved to \(viewModel.destinationFolderName)")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Button {
                viewModel.revealInFinder()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.gearshape")
                    Text("Reveal in Finder")
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.red)
                .font(.system(size: 18))

            Text(message)
                .font(.system(size: 12))
                .foregroundColor(.primary)

            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.red.opacity(0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.red.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack {
            Text(viewModel.statusMessage)
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            Spacer()

            HStack(spacing: 12) {
                Text("\(viewModel.selectedInterfaces.count) of \(viewModel.availableInterfaces.count) adapters selected")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                Circle()
                    .fill(viewModel.selectedInterfaces.isEmpty ? Color.orange : Color.green)
                    .frame(width: 7, height: 7)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}

//
//  AppViewModel.swift
//  MultiNicDownloader
//
//  Main application view model coordinating UI state, network detection,
//  multi-NIC engine, file picker, and system notifications.
//

import Foundation
import SwiftUI
import AppKit
import UserNotifications
import Combine

@MainActor
public final class AppViewModel: ObservableObject {
    // MARK: - Input & Configuration Properties
    @Published public var urlInput: String = ""
    @Published public var destinationFolder: URL
    @Published public var destinationFolderName: String = "Downloads"
    
    // MARK: - Network Detection & Adapters
    @Published public private(set) var availableInterfaces: [NetworkInterfaceInfo] = []
    public let detector = NetworkDetector()

    // MARK: - Download State & Metadata
    @Published public private(set) var downloadState: DownloadState = .idle
    @Published public private(set) var currentMetadata: FileMetadata?
    @Published public private(set) var downloadedFileURL: URL?
    @Published public private(set) var statusMessage: String = "Ready to aggregate network bandwidth"
    @Published public private(set) var errorMessage: String?

    // MARK: - Telemetry & Telemetry Snapshots
    @Published public private(set) var overallMetrics = OverallMetrics()
    @Published public private(set) var interfaceMetrics: [String: InterfaceMetrics] = [:]
    @Published public private(set) var chunks: [DownloadChunk] = []

    // MARK: - Internal Dependencies
    private let engine = MultiNicEngine()
    private var cancellables = Set<AnyCancellable>()
    private var completionPollTask: Task<Void, Never>?

    public init() {
        // Default download directory to user's ~/Downloads folder
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        self.destinationFolder = downloads
        self.destinationFolderName = downloads.lastPathComponent

        setupBindings()
        requestNotificationPermission()
        checkClipboardForURL()
    }

    private func setupBindings() {
        detector.$detectedInterfaces
            .receive(on: DispatchQueue.main)
            .sink { [weak self] interfaces in
                self?.availableInterfaces = interfaces
            }
            .store(in: &cancellables)
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    // MARK: - Clipboard Integration

    public func checkClipboardForURL() {
        guard let pbString = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return
        }
        if (pbString.hasPrefix("http://") || pbString.hasPrefix("https://")) && urlInput.isEmpty {
            self.urlInput = pbString
        }
    }

    public func pasteClipboardURL() {
        if let pbString = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) {
            self.urlInput = pbString
        }
    }

    // MARK: - Destination Folder Selection

    public func selectDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.title = "Select Download Destination"
        panel.prompt = "Select Folder"
        panel.directoryURL = destinationFolder

        if panel.runModal() == .OK, let selectedURL = panel.url {
            self.destinationFolder = selectedURL
            self.destinationFolderName = selectedURL.lastPathComponent
        }
    }

    // MARK: - Network Adapter Management

    public func toggleInterface(id: String) {
        detector.toggleInterfaceSelection(id: id)
    }

    public func setWorkerCount(id: String, count: Int) {
        detector.setWorkerCount(id: id, count: count)
    }

    public func refreshAdapters() {
        detector.refreshInterfaces()
    }

    public var selectedInterfaces: [NetworkInterfaceInfo] {
        return availableInterfaces.filter { $0.isSelected }
    }

    // MARK: - Download Lifecycle Actions

    public func startDownload() {
        guard let url = URL(string: urlInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.hasPrefix("http") == true else {
            self.errorMessage = "Please enter a valid HTTP or HTTPS download URL."
            return
        }

        let selected = selectedInterfaces
        guard !selected.isEmpty else {
            self.errorMessage = "Please select at least one active network interface."
            return
        }

        self.errorMessage = nil
        self.downloadState = .probing
        self.statusMessage = "Probing remote file and HTTP Range support..."

        Task {
            do {
                // 1. Probe remote server for Content-Length and Range support
                let metadata = try await FileProbe.probeRemoteFile(url: url)
                self.currentMetadata = metadata

                if !metadata.supportsByteRanges {
                    self.statusMessage = "Warning: Remote server does not report byte-range support. Aggregation requires HTTP Range headers."
                }

                // 2. Prepare destination file path
                let destFileURL = destinationFolder.appendingPathComponent(metadata.filename)
                self.downloadedFileURL = destFileURL
                self.downloadState = .downloading
                self.statusMessage = "Aggregating across \(selected.count) network interface(s)..."

                // 3. Launch Multi-NIC download engine
                try await engine.startDownload(
                    targetURL: metadata.url,
                    destinationURL: destFileURL,
                    metadata: metadata,
                    selectedInterfaces: selected,
                    nwInterfaceMap: detector.nwInterfaceMap
                ) { [weak self] snapshot in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        self.overallMetrics = snapshot.overall
                        self.interfaceMetrics = snapshot.interfaceMetrics
                    }
                }

                // 4. Start completion poller and chunk map updater
                startCompletionPoll()

            } catch {
                self.downloadState = .failed(error.localizedDescription)
                self.errorMessage = error.localizedDescription
                self.statusMessage = "Download failed."
            }
        }
    }

    private func startCompletionPoll() {
        completionPollTask?.cancel()
        completionPollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000) // 300 ms
                let isFinished = await engine.checkFinished()
                let snapshotChunks = await engine.getChunkSnapshot()

                await MainActor.run {
                    self.chunks = snapshotChunks
                    if isFinished {
                        self.downloadState = .completed
                        self.statusMessage = "Download completed successfully!"
                        self.sendCompletionNotification()
                    }
                }

                if isFinished {
                    break
                }
            }
        }
    }

    public func pauseDownload() {
        guard downloadState == .downloading else { return }
        downloadState = .paused
        statusMessage = "Download paused."
        completionPollTask?.cancel()

        Task {
            await engine.pauseDownload()
        }
    }

    public func resumeDownload() {
        guard downloadState == .paused, let metadata = currentMetadata else { return }
        downloadState = .downloading
        statusMessage = "Resuming download..."

        let selected = selectedInterfaces
        Task {
            await engine.resumeDownload(
                targetURL: metadata.url,
                selectedInterfaces: selected,
                nwInterfaceMap: detector.nwInterfaceMap
            ) { [weak self] snapshot in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.overallMetrics = snapshot.overall
                    self.interfaceMetrics = snapshot.interfaceMetrics
                }
            }
            startCompletionPoll()
        }
    }

    public func cancelDownload() {
        completionPollTask?.cancel()
        downloadState = .cancelled
        statusMessage = "Download cancelled."

        Task {
            await engine.cancelDownload()
            await MainActor.run {
                self.overallMetrics = OverallMetrics()
                self.interfaceMetrics = [:]
                self.chunks = []
                self.downloadedFileURL = nil
            }
        }
    }

    // MARK: - Post-Download Actions

    public func revealInFinder() {
        guard let url = downloadedFileURL, FileManager.default.fileExists(atPath: url.path) else {
            // If file doesn't exist yet, open the destination directory
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: destinationFolder.path)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func sendCompletionNotification() {
        guard let meta = currentMetadata else { return }
        let content = UNMutableNotificationContent()
        content.title = "Download Complete"
        content.subtitle = meta.filename
        content.body = "Successfully downloaded \(MetricFormatter.formatByteCount(meta.totalSize)) at aggregate speed of \(overallMetrics.formattedAggregateSpeed)."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

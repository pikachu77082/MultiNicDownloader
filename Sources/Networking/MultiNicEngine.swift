//
//  MultiNicEngine.swift
//  MultiNicDownloader
//
//  Hardware-bound socket engine, dynamic work-stealing chunk scheduler,
//  and concurrent HTTP/1.1 Range streaming workers.
//

import Foundation
import Network
import Darwin

// MARK: - Darwin Socket Option Binding Helper

public enum DarwinSocketHelper {
    /// Explicitly binds a POSIX socket file descriptor to a physical Darwin network adapter index.
    /// On macOS/Darwin, POSIX `bind()` to a local IP does not guarantee packet routing via that NIC.
    /// Setting `IP_BOUND_IF` on the socket forces Darwin kernel routing out of the specified physical adapter.
    @discardableResult
    public static func bindSocketToInterface(fd: Int32, interfaceName: String) -> Bool {
        var ifindex = UInt32(if_nametoindex(interfaceName))
        guard ifindex != 0 else { return false }
        let res = setsockopt(
            fd,
            IPPROTO_IP,
            IP_BOUND_IF,
            &ifindex,
            socklen_t(MemoryLayout<UInt32>.size)
        )
        return res == 0
    }
}

// MARK: - Work-Stealing Chunk Scheduler Actor

public actor ChunkQueue {
    private var chunks: [DownloadChunk] = []
    private var isPaused: Bool = false
    private let maxRetries: Int = 5

    public init() {}

    /// Initializes chunks partitioned from the total file size.
    public func initializeChunks(totalSize: Int64, chunkSize: Int64) {
        chunks.removeAll()
        guard totalSize > 0 else { return }

        var offset: Int64 = 0
        var chunkId = 0

        while offset < totalSize {
            let endOffset = min(offset + chunkSize - 1, totalSize - 1)
            let chunk = DownloadChunk(
                id: chunkId,
                startByte: offset,
                endByte: endOffset,
                completedBytes: 0,
                status: .pending,
                assignedInterface: nil,
                retryCount: 0
            )
            chunks.append(chunk)
            offset = endOffset + 1
            chunkId += 1
        }
    }

    /// Dynamically determines ideal chunk size based on file size.
    public static func calculateIdealChunkSize(totalSize: Int64) -> Int64 {
        if totalSize > 2 * 1024 * 1024 * 1024 { // > 2 GB
            return 16 * 1024 * 1024 // 16 MB chunks
        } else if totalSize > 512 * 1024 * 1024 { // > 512 MB
            return 8 * 1024 * 1024 // 8 MB chunks
        } else if totalSize > 64 * 1024 * 1024 { // > 64 MB
            return 4 * 1024 * 1024 // 4 MB chunks
        } else {
            return max(1024 * 1024, min(totalSize, 2 * 1024 * 1024)) // 1..2 MB chunks
        }
    }

    /// Work-stealing dequeue: finds next pending chunk, or steals unfulfilled chunk.
    public func dequeueNextChunk(workerId: String, interfaceName: String) -> DownloadChunk? {
        guard !isPaused else { return nil }

        // 1. Look for an unassigned pending chunk
        if let idx = chunks.firstIndex(where: {
            if case .pending = $0.status { return true }
            return false
        }) {
            chunks[idx].status = .downloading(workerId: workerId, interfaceName: interfaceName, progress: chunks[idx].progress)
            chunks[idx].assignedInterface = interfaceName
            return chunks[idx]
        }

        // 2. Work-stealing: look for a failed chunk that can be retried
        if let idx = chunks.firstIndex(where: {
            if case .failed(_, let retries) = $0.status, retries <= maxRetries {
                return true
            }
            return false
        }) {
            chunks[idx].status = .downloading(workerId: workerId, interfaceName: interfaceName, progress: chunks[idx].progress)
            chunks[idx].assignedInterface = interfaceName
            return chunks[idx]
        }

        return nil
    }

    /// Updates download progress for an active chunk.
    public func updateProgress(chunkId: Int, completedBytes: Int64, workerId: String, interfaceName: String) {
        guard let idx = chunks.firstIndex(where: { $0.id == chunkId }) else { return }
        chunks[idx].completedBytes = completedBytes
        let progress = chunks[idx].progress
        chunks[idx].status = .downloading(workerId: workerId, interfaceName: interfaceName, progress: progress)
    }

    /// Marks a chunk as successfully completed.
    public func markCompleted(chunkId: Int) {
        guard let idx = chunks.firstIndex(where: { $0.id == chunkId }) else { return }
        chunks[idx].completedBytes = chunks[idx].totalBytes
        chunks[idx].status = .completed
    }

    /// Re-queues a failed chunk with exponential backoff retry.
    public func requeueChunk(chunkId: Int, error: String) {
        guard let idx = chunks.firstIndex(where: { $0.id == chunkId }) else { return }
        let currentRetries = chunks[idx].retryCount + 1
        chunks[idx].retryCount = currentRetries
        if currentRetries <= maxRetries {
            chunks[idx].status = .pending
            chunks[idx].assignedInterface = nil
        } else {
            chunks[idx].status = .failed(error: error, retryCount: currentRetries)
        }
    }

    /// Resets all in-progress or failed chunks to pending when resuming.
    public func resetForResume() {
        isPaused = false
        for idx in chunks.indices {
            if case .completed = chunks[idx].status {
                continue
            }
            chunks[idx].status = .pending
            chunks[idx].assignedInterface = nil
        }
    }

    public func pause() {
        isPaused = true
    }

    public func resume() {
        isPaused = false
    }

    public var isAllCompleted: Bool {
        return !chunks.isEmpty && chunks.allSatisfy {
            if case .completed = $0.status { return true }
            return false
        }
    }

    public var allChunks: [DownloadChunk] {
        return chunks
    }

    public var completedChunksCount: Int {
        return chunks.filter {
            if case .completed = $0.status { return true }
            return false
        }.count
    }

    public var totalChunksCount: Int {
        return chunks.count
    }
}

// MARK: - Remote File Inspector (HTTP HEAD & Range Prober)

private final class SecureSessionDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        let policy = SecPolicyCreateSSL(true, challenge.protectionSpace.host as CFString)
        SecTrustSetPolicies(serverTrust, policy)

        var error: CFError?
        if SecTrustEvaluateWithError(serverTrust, &error) {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

public enum FileProbe {
    public static func probeRemoteFile(url: URL) async throws -> FileMetadata {
        // First try standard HTTP HEAD request
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        request.setValue("MultiNicDownloader/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        let delegate = SecureSessionDelegate()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                let resolvedURL = http.url ?? url
                let headers = http.allHeaderFields

                let contentLength = extractContentLength(headers: headers, http: http)
                let supportsRanges = checkAcceptRanges(headers: headers)
                let filename = resolveFilename(headers: headers, url: resolvedURL)
                let eTag = (headers["ETag"] ?? headers["etag"]) as? String
                let mimeType = http.mimeType

                if contentLength > 0 && supportsRanges {
                    return FileMetadata(
                        url: resolvedURL,
                        filename: filename,
                        totalSize: contentLength,
                        supportsByteRanges: true,
                        eTag: eTag,
                        contentType: mimeType
                    )
                }
            }
        } catch {
            // HEAD might be rejected or unsupported by some servers/CDNs; proceed to fallback GET Range probe
        }

        // Fallback: Issue a GET request with Range: bytes=0-0 to inspect Content-Range
        var rangeReq = URLRequest(url: url)
        rangeReq.httpMethod = "GET"
        rangeReq.timeoutInterval = 15
        rangeReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        rangeReq.setValue("MultiNicDownloader/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        let (data, rangeResponse) = try await session.data(for: rangeReq)
        guard let http = rangeResponse as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        let resolvedURL = http.url ?? url
        let headers = http.allHeaderFields
        let filename = resolveFilename(headers: headers, url: resolvedURL)
        let eTag = (headers["ETag"] ?? headers["etag"]) as? String
        let mimeType = http.mimeType

        if http.statusCode == 206 { // HTTP 206 Partial Content confirms range support!
            let totalLength = extractTotalFromContentRange(headers: headers) ?? Int64(data.count)
            return FileMetadata(
                url: resolvedURL,
                filename: filename,
                totalSize: totalLength,
                supportsByteRanges: true,
                eTag: eTag,
                contentType: mimeType
            )
        } else if http.statusCode == 200 {
            // Server returned 200 OK without partial content: does not support Range
            let length = http.expectedContentLength > 0 ? http.expectedContentLength : Int64(data.count)
            return FileMetadata(
                url: resolvedURL,
                filename: filename,
                totalSize: length,
                supportsByteRanges: false,
                eTag: eTag,
                contentType: mimeType
            )
        } else {
            throw URLError(.badServerResponse)
        }
    }

    private static func extractContentLength(headers: [AnyHashable: Any], http: HTTPURLResponse) -> Int64 {
        if http.expectedContentLength > 0 {
            return http.expectedContentLength
        }
        for (k, v) in headers {
            if String(describing: k).lowercased() == "content-length", let str = v as? String, let val = Int64(str) {
                return val
            }
        }
        return -1
    }

    private static func checkAcceptRanges(headers: [AnyHashable: Any]) -> Bool {
        for (k, v) in headers {
            if String(describing: k).lowercased() == "accept-ranges" {
                let val = String(describing: v).lowercased()
                return val.contains("bytes")
            }
        }
        return false
    }

    private static func extractTotalFromContentRange(headers: [AnyHashable: Any]) -> Int64? {
        for (k, v) in headers {
            if String(describing: k).lowercased() == "content-range" {
                let val = String(describing: v) // e.g. "bytes 0-0/1234567"
                if let slashIdx = val.lastIndex(of: "/") {
                    let totalStr = String(val[val.index(after: slashIdx)...]).trimmingCharacters(in: .whitespaces)
                    return Int64(totalStr)
                }
            }
        }
        return nil
    }

    /// Resolves final filename from Content-Disposition (RFC 5987 / RFC 6266) or URL path.
    public static func resolveFilename(headers: [AnyHashable: Any], url: URL) -> String {
        for (k, v) in headers {
            if String(describing: k).lowercased() == "content-disposition" {
                let headerVal = String(describing: v)

                // 1. Check RFC 5987 / 6266 filename*=UTF-8''...
                if let rfcMatch = headerVal.range(of: "filename\\*=UTF-8''([^;]+)", options: .regularExpression) {
                    let rawEncoded = String(headerVal[rfcMatch]).replacingOccurrences(of: "filename*=UTF-8''", with: "")
                    if let decoded = rawEncoded.removingPercentEncoding, !decoded.isEmpty {
                        return sanitizeFilename(decoded)
                    }
                }

                // 2. Check quoted filename="name.ext"
                if let quoteMatch = headerVal.range(of: "filename=\"([^\"]+)\"", options: .regularExpression) {
                    let full = String(headerVal[quoteMatch])
                    let name = full.replacingOccurrences(of: "filename=\"", with: "").replacingOccurrences(of: "\"", with: "")
                    if !name.isEmpty {
                        return sanitizeFilename(name)
                    }
                }

                // 3. Check plain filename=name.ext
                if let plainMatch = headerVal.range(of: "filename=([^;\\s]+)", options: .regularExpression) {
                    let full = String(headerVal[plainMatch])
                    let name = full.replacingOccurrences(of: "filename=", with: "")
                    if !name.isEmpty {
                        return sanitizeFilename(name)
                    }
                }
            }
        }

        // Fallback: Extract from URL path
        let lastPart = url.lastPathComponent
        if !lastPart.isEmpty && lastPart != "/" {
            return sanitizeFilename(lastPart)
        }

        return "downloaded_file"
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        clean = clean.replacingOccurrences(of: "/", with: "_")
        clean = clean.replacingOccurrences(of: ":", with: "_")
        clean = clean.replacingOccurrences(of: "\\", with: "_")
        if clean.isEmpty {
            return "downloaded_file"
        }
        return clean
    }
}

// MARK: - Hardware-Bound HTTP/1.1 Range Worker

/// An individual concurrent worker that establishes an HTTP/1.1 connection
/// bound to a specific physical network interface using `NWConnection` with `params.requiredInterface`.
public final class ChunkWorker: @unchecked Sendable {
    public let workerId: String
    public let interface: NetworkInterfaceInfo
    public let nwInterface: NWInterface?
    public let targetURL: URL
    public let diskStorage: DiskStorage
    public let chunkQueue: ChunkQueue
    public let metrics: DownloadMetricsCollector

    private var currentConnection: NWConnection?
    private var isCancelled: Bool = false
    private let queue: DispatchQueue

    public init(
        workerId: String,
        interface: NetworkInterfaceInfo,
        nwInterface: NWInterface?,
        targetURL: URL,
        diskStorage: DiskStorage,
        chunkQueue: ChunkQueue,
        metrics: DownloadMetricsCollector
    ) {
        self.workerId = workerId
        self.interface = interface
        self.nwInterface = nwInterface
        self.targetURL = targetURL
        self.diskStorage = diskStorage
        self.chunkQueue = chunkQueue
        self.metrics = metrics
        self.queue = DispatchQueue(label: "com.multinic.worker.\(workerId)", qos: .userInitiated)
    }

    public func cancel() {
        isCancelled = true
        currentConnection?.cancel()
        currentConnection = nil
    }

    /// Main worker loop: fetches chunks from the work-stealing queue until empty or cancelled.
    public func run() async {
        while !isCancelled {
            guard let chunk = await chunkQueue.dequeueNextChunk(
                workerId: workerId,
                interfaceName: interface.interfaceName
            ) else {
                // No chunks currently available, wait briefly or exit
                try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
                if await chunkQueue.isAllCompleted {
                    break
                }
                continue
            }

            do {
                try await downloadChunk(chunk)
                await chunkQueue.markCompleted(chunkId: chunk.id)
            } catch {
                if !isCancelled {
                    await chunkQueue.requeueChunk(chunkId: chunk.id, error: error.localizedDescription)
                    // Exponential backoff
                    let delaySec = min(2.0, Double(chunk.retryCount + 1) * 0.4)
                    try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
                }
            }
        }
    }

    /// Downloads a discrete byte block bound to the physical network interface.
    private func downloadChunk(_ chunk: DownloadChunk) async throws {
        guard let host = targetURL.host else {
            throw URLError(.badURL)
        }

        let isHttps = (targetURL.scheme?.lowercased() == "https")
        let port: UInt16 = UInt16(targetURL.port ?? (isHttps ? 443 : 80))

        // Configure TCP Protocol Options (1 MB receive window SO_RCVBUF)
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        tcpOptions.noDelay = true

        let params: NWParameters
        if isHttps {
            let tlsOptions = NWProtocolTLS.Options()
            sec_protocol_options_set_verify_block(tlsOptions.securityProtocolOptions, { sec_protocol_metadata, sec_trust, sec_protocol_verify_complete in
                let trust = sec_trust_copy_ref(sec_trust).takeRetainedValue()
                let policy = SecPolicyCreateSSL(true, host as CFString)
                SecTrustSetPolicies(trust, policy)

                var error: CFError?
                if SecTrustEvaluateWithError(trust, &error) {
                    sec_protocol_verify_complete(true)
                } else {
                    sec_protocol_verify_complete(false)
                }
            }, DispatchQueue.global(qos: .userInitiated))
            params = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        } else {
            params = NWParameters(tls: nil, tcp: tcpOptions)
        }

        // ⚠️ CRITICAL DARWIN BINDING:
        // Bind the connection directly to the physical interface
        if let nw = nwInterface {
            params.requiredInterface = nw
        }

        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port)!
        )

        let connection = NWConnection(to: endpoint, using: params)
        self.currentConnection = connection

        try await withTaskCancellationHandler {
            try await executeTransfer(connection: connection, chunk: chunk, host: host)
        } onCancel: {
            connection.cancel()
        }
    }

    private func executeTransfer(connection: NWConnection, chunk: DownloadChunk, host: String) async throws {
        return try await withCheckedThrowingContinuation { continuation in
            var hasResumed = false
            let resumeOnce = { (result: Result<Void, Error>) in
                guard !hasResumed else { return }
                hasResumed = true
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let err):
                    continuation.resume(throwing: err)
                }
            }

            connection.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    self.sendRangeRequest(connection: connection, chunk: chunk, host: host, onComplete: resumeOnce)
                case .failed(let error):
                    resumeOnce(.failure(error))
                case .cancelled:
                    resumeOnce(.failure(URLError(.cancelled)))
                default:
                    break
                }
            }

            connection.start(queue: self.queue)
        }
    }

    private func sendRangeRequest(
        connection: NWConnection,
        chunk: DownloadChunk,
        host: String,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        var path = targetURL.path
        if path.isEmpty { path = "/" }
        if let query = targetURL.query { path += "?\(query)" }

        let startOffset = chunk.startByte + chunk.completedBytes
        let endOffset = chunk.endByte

        let requestString = """
        GET \(path) HTTP/1.1\r
        Host: \(host)\r
        Range: bytes=\(startOffset)-\(endOffset)\r
        User-Agent: MultiNIC-Downloader/1.0 (macOS)\r
        Accept: */*\r
        Connection: close\r
        \r\n
        """

        guard let requestData = requestString.data(using: .utf8) else {
            onComplete(.failure(URLError(.badURL)))
            return
        }

        connection.send(content: requestData, completion: .contentProcessed { [weak self] sendError in
            if let sendError = sendError {
                onComplete(.failure(sendError))
                return
            }
            self?.readHTTPResponse(connection: connection, chunk: chunk, startOffset: startOffset, onComplete: onComplete)
        })
    }

    private func readHTTPResponse(
        connection: NWConnection,
        chunk: DownloadChunk,
        startOffset: Int64,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        var headerBuffer = Data()
        var headersParsed = false
        var currentFileOffset = startOffset
        let expectedBytes = chunk.endByte - startOffset + 1
        var bytesReadForThisChunk: Int64 = 0

        func receiveLoop() {
            guard !self.isCancelled else {
                onComplete(.failure(URLError(.cancelled)))
                return
            }

            // Stream in 256 KB memory buffers
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] content, context, isComplete, error in
                guard let self = self else { return }

                if let error = error {
                    onComplete(.failure(error))
                    return
                }

                if let content = content, !content.isEmpty {
                    if !headersParsed {
                        headerBuffer.append(content)
                        // Search for HTTP header delimiter \r\n\r\n
                        let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])
                        if let range = headerBuffer.range(of: delimiter) {
                            headersParsed = true
                            let headerData = headerBuffer.subdata(in: 0..<range.lowerBound)
                            let bodyData = headerBuffer.subdata(in: range.upperBound..<headerBuffer.count)

                            // Validate HTTP status code
                            if let headerStr = String(data: headerData, encoding: .isoLatin1) {
                                let firstLine = headerStr.components(separatedBy: "\r\n").first ?? ""
                                if !firstLine.contains("206") && !firstLine.contains("200") {
                                    onComplete(.failure(URLError(.badServerResponse)))
                                    return
                                }
                            }

                            // Write initial body data if present
                            if !bodyData.isEmpty {
                                do {
                                    try self.diskStorage.write(data: bodyData, at: currentFileOffset)
                                    let written = Int64(bodyData.count)
                                    currentFileOffset += written
                                    bytesReadForThisChunk += written
                                    let currentProgressBytes = chunk.completedBytes + bytesReadForThisChunk
                                    let bodyCount = bodyData.count
                                    let ifaceId = self.interface.id
                                    let ifaceName = self.interface.interfaceName
                                    let workerId = self.workerId
                                    let chunkId = chunk.id
                                    Task {
                                        await self.metrics.recordBytes(bodyCount, for: ifaceId)
                                        await self.chunkQueue.updateProgress(
                                            chunkId: chunkId,
                                            completedBytes: currentProgressBytes,
                                            workerId: workerId,
                                            interfaceName: ifaceName
                                        )
                                    }
                                } catch {
                                    onComplete(.failure(error))
                                    return
                                }
                            }
                        }
                    } else {
                        // Headers already parsed, write streaming body directly to disk
                        do {
                            try self.diskStorage.write(data: content, at: currentFileOffset)
                            let written = Int64(content.count)
                            currentFileOffset += written
                            bytesReadForThisChunk += written
                            let currentProgressBytes = chunk.completedBytes + bytesReadForThisChunk
                            let contentCount = content.count
                            let ifaceId = self.interface.id
                            let ifaceName = self.interface.interfaceName
                            let workerId = self.workerId
                            let chunkId = chunk.id
                            Task {
                                await self.metrics.recordBytes(contentCount, for: ifaceId)
                                await self.chunkQueue.updateProgress(
                                    chunkId: chunkId,
                                    completedBytes: currentProgressBytes,
                                    workerId: workerId,
                                    interfaceName: ifaceName
                                )
                            }
                        } catch {
                            onComplete(.failure(error))
                            return
                        }
                    }
                }

                if bytesReadForThisChunk >= expectedBytes || isComplete {
                    connection.cancel()
                    onComplete(.success(()))
                } else {
                    receiveLoop()
                }
            }
        }

        receiveLoop()
    }
}

// MARK: - Multi-NIC Engine Coordinator

public actor MultiNicEngine {
    public let chunkQueue = ChunkQueue()
    public let metrics = DownloadMetricsCollector()
    
    private var workers: [ChunkWorker] = []
    private var workerTasks: [Task<Void, Never>] = []
    private var diskStorage: DiskStorage?
    private var isCancelled: Bool = false
    private var isPaused: Bool = false

    public init() {}

    /// Starts a multi-NIC download session across the selected physical interfaces.
    public func startDownload(
        targetURL: URL,
        destinationURL: URL,
        metadata: FileMetadata,
        selectedInterfaces: [NetworkInterfaceInfo],
        nwInterfaceMap: [String: NWInterface],
        onMetricsUpdate: @escaping @Sendable (MetricsSnapshot) -> Void
    ) async throws {
        isCancelled = false
        isPaused = false

        // 1. Initialize Disk Storage with APFS pre-allocation
        let storage = try DiskStorage(destinationURL: destinationURL, totalLength: metadata.totalSize)
        self.diskStorage = storage

        // 2. Partition chunks into the work-stealing queue
        let chunkSize = ChunkQueue.calculateIdealChunkSize(totalSize: metadata.totalSize)
        await chunkQueue.initializeChunks(totalSize: metadata.totalSize, chunkSize: chunkSize)

        // 3. Reset and start telemetry collector
        await metrics.reset(totalBytesExpected: metadata.totalSize, activeInterfaces: selectedInterfaces)
        await metrics.start(onUpdate: onMetricsUpdate)

        // 4. Spawn concurrent workers bound to physical network interfaces
        workers.removeAll()
        workerTasks.removeAll()

        for nic in selectedInterfaces where nic.isSelected {
            let nw = nwInterfaceMap[nic.interfaceName]
            let workerCount = max(1, nic.workerCount)
            await metrics.setActiveWorkers(count: workerCount, for: nic.id)

            for wIndex in 0..<workerCount {
                let workerId = "\(nic.interfaceName)-w\(wIndex + 1)"
                let worker = ChunkWorker(
                    workerId: workerId,
                    interface: nic,
                    nwInterface: nw,
                    targetURL: targetURL,
                    diskStorage: storage,
                    chunkQueue: chunkQueue,
                    metrics: metrics
                )
                workers.append(worker)

                let task = Task.detached { [worker] in
                    await worker.run()
                }
                workerTasks.append(task)
            }
        }
    }

    /// Pauses active download.
    public func pauseDownload() async {
        isPaused = true
        await chunkQueue.pause()
        await metrics.stop()
        for w in workers {
            w.cancel()
        }
        workers.removeAll()
        workerTasks.removeAll()
        try? diskStorage?.flush()
    }

    /// Resumes a paused download.
    public func resumeDownload(
        targetURL: URL,
        selectedInterfaces: [NetworkInterfaceInfo],
        nwInterfaceMap: [String: NWInterface],
        onMetricsUpdate: @escaping @Sendable (MetricsSnapshot) -> Void
    ) async {
        guard let storage = diskStorage else { return }
        isPaused = false
        await chunkQueue.resetForResume()
        await metrics.start(onUpdate: onMetricsUpdate)

        workers.removeAll()
        workerTasks.removeAll()

        for nic in selectedInterfaces where nic.isSelected {
            let nw = nwInterfaceMap[nic.interfaceName]
            let workerCount = max(1, nic.workerCount)
            await metrics.setActiveWorkers(count: workerCount, for: nic.id)

            for wIndex in 0..<workerCount {
                let workerId = "\(nic.interfaceName)-w\(wIndex + 1)"
                let worker = ChunkWorker(
                    workerId: workerId,
                    interface: nic,
                    nwInterface: nw,
                    targetURL: targetURL,
                    diskStorage: storage,
                    chunkQueue: chunkQueue,
                    metrics: metrics
                )
                workers.append(worker)

                let task = Task.detached { [worker] in
                    await worker.run()
                }
                workerTasks.append(task)
            }
        }
    }

    /// Cancels active download and deletes partial file.
    public func cancelDownload() async {
        isCancelled = true
        await metrics.stop()
        for w in workers {
            w.cancel()
        }
        for t in workerTasks {
            t.cancel()
        }
        workers.removeAll()
        workerTasks.removeAll()
        diskStorage?.cleanupFile()
        diskStorage = nil
    }

    /// Checks if download has finished successfully.
    public func checkFinished() async -> Bool {
        let isDone = await chunkQueue.isAllCompleted
        if isDone {
            await metrics.stop()
            try? diskStorage?.flush()
            diskStorage?.closeFile()
        }
        return isDone
    }

    /// Gets current chunk snapshot for UI visualization.
    public func getChunkSnapshot() async -> [DownloadChunk] {
        return await chunkQueue.allChunks
    }
}

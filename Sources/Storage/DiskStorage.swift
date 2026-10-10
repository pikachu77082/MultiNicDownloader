//
//  DiskStorage.swift
//  MultiNicDownloader
//
//  Lock-free concurrent file I/O on APFS with pre-allocation and POSIX pwrite.
//

import Foundation
import Darwin

public enum DiskStorageError: LocalizedError {
    case invalidFileSize(Int64)
    case openFailed(errno: Int32, path: String)
    case preallocationFailed(errno: Int32)
    case writeFailed(errno: Int32, offset: Int64)
    case fileAlreadyClosed
    case fileNotOpen

    public var errorDescription: String? {
        switch self {
        case .invalidFileSize(let size):
            return "Invalid file size for preallocation: \(size) bytes"
        case .openFailed(let err, let path):
            return "Failed to open file at '\(path)': \(String(cString: strerror(err))) (errno \(err))"
        case .preallocationFailed(let err):
            return "APFS preallocation failed: \(String(cString: strerror(err))) (errno \(err))"
        case .writeFailed(let err, let offset):
            return "pwrite failed at offset \(offset): \(String(cString: strerror(err))) (errno \(err))"
        case .fileAlreadyClosed:
            return "Attempted write on a closed file descriptor"
        case .fileNotOpen:
            return "File descriptor is not open"
        }
    }
}

/// A high-performance disk storage manager that performs APFS pre-allocation
/// and lock-free concurrent writes across multiple worker threads using POSIX `pwrite`.
public final class DiskStorage: @unchecked Sendable {
    public let destinationURL: URL
    public let totalLength: Int64
    
    private var fileDescriptor: Int32 = -1
    private let lock = NSLock()
    private var isClosed: Bool = false

    public init(destinationURL: URL, totalLength: Int64) throws {
        guard totalLength >= 0 else {
            throw DiskStorageError.invalidFileSize(totalLength)
        }
        self.destinationURL = destinationURL
        self.totalLength = totalLength

        try openAndPreallocate()
    }

    deinit {
        closeFile()
    }

    // MARK: - APFS Pre-allocation & Initialization

    private func openAndPreallocate() throws {
        let path = destinationURL.path

        // Ensure parent directory exists
        let parentDir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        // Open or create file with Read/Write permissions
        let fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else {
            throw DiskStorageError.openFailed(errno: errno, path: path)
        }
        self.fileDescriptor = fd

        // Only preallocate if size > 0
        if totalLength > 0 {
            // 1. APFS fcntl F_PREALLOCATE
            // Try contiguous allocation first for optimal APFS disk block layout
            var fst = fstore_t(
                fst_flags: UInt32(F_ALLOCATECONTIG | F_ALLOCATEALL),
                fst_posmode: F_PEOFPOSMODE,
                fst_offset: 0,
                fst_length: off_t(totalLength),
                fst_bytesalloc: 0
            )

            var res = fcntl(fd, F_PREALLOCATE, &fst)
            if res < 0 {
                // If contiguous allocation fails due to fragmentation, fallback to non-contiguous
                fst.fst_flags = UInt32(F_ALLOCATEALL)
                res = fcntl(fd, F_PREALLOCATE, &fst)
                // Note: Even if F_PREALLOCATE returns -1 on non-APFS drives, ftruncate guarantees size
            }

            // 2. Set the actual logical file size on the filesystem
            let truncRes = ftruncate(fd, off_t(totalLength))
            if truncRes < 0 {
                let err = errno
                close(fd)
                self.fileDescriptor = -1
                throw DiskStorageError.preallocationFailed(errno: err)
            }
        }
    }

    // MARK: - Concurrent Lock-Free Writes

    /// Writes raw byte buffer directly at the specified byte offset using POSIX `pwrite`.
    /// Multiple threads can invoke this concurrently without locking, because `pwrite`
    /// is an atomic system call that writes to an explicit offset without altering seek position.
    public func write(data: Data, at offset: Int64) throws {
        guard !data.isEmpty else { return }

        guard fileDescriptor >= 0 && !isClosed else {
            throw DiskStorageError.fileAlreadyClosed
        }

        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var bytesWritten = 0
            let totalToWrite = rawBuffer.count

            while bytesWritten < totalToWrite {
                let bytesRemaining = totalToWrite - bytesWritten
                let currentOffset = off_t(offset + Int64(bytesWritten))

                let written = pwrite(
                    fileDescriptor,
                    baseAddress.advanced(by: bytesWritten),
                    bytesRemaining,
                    currentOffset
                )

                if written < 0 {
                    let err = errno
                    if err == EINTR {
                        // Interrupted by signal, retry
                        continue
                    }
                    throw DiskStorageError.writeFailed(errno: err, offset: Int64(currentOffset))
                }

                if written == 0 {
                    throw DiskStorageError.writeFailed(errno: ENOSPC, offset: Int64(currentOffset))
                }

                bytesWritten += written
            }
        }
    }

    // MARK: - Flush & Cleanup

    /// Flushes all pending writes to physical media via `fsync`.
    public func flush() throws {
        lock.lock()
        defer { lock.unlock() }

        guard fileDescriptor >= 0 && !isClosed else { return }
        if fsync(fileDescriptor) < 0 {
            throw DiskStorageError.writeFailed(errno: errno, offset: -1)
        }
    }

    /// Closes file descriptor safely after flushing.
    public func closeFile() {
        lock.lock()
        defer { lock.unlock() }

        guard fileDescriptor >= 0 && !isClosed else { return }
        _ = fsync(fileDescriptor)
        close(fileDescriptor)
        fileDescriptor = -1
        isClosed = true
    }

    /// Deletes the partially downloaded file (e.g. on user cancellation).
    public func cleanupFile() {
        closeFile()
        try? FileManager.default.removeItem(at: destinationURL)
    }
}

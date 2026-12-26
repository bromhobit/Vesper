// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper DownloadManager — Batch Queue, Filters, Deduplication, Backoff & Protected-Content Guard
// Bound to RustCore ABI v1 (`vesper_ffi.h`: vesper_downloads_*, vesper_storage_*, vesper_perf_*).

import Foundation

public enum VesperDownloadMediaType: String, Codable, CaseIterable {
    case photo
    case video
    case audio
    case voice
    case document
    case gif
    case sticker
    case other
}

public enum VesperDownloadQuality: String, Codable, CaseIterable {
    case original
    case high1080p
    case balanced720p
    case dataSaver480p
}

public enum VesperDownloadPriority: UInt8, Codable, Comparable {
    case low = 0
    case normal = 1
    case high = 2
    case userInitiated = 3

    public static func < (lhs: VesperDownloadPriority, rhs: VesperDownloadPriority) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

public enum VesperDownloadState: String, Codable, Equatable {
    case queued
    case downloading
    case paused
    case retrying
    case completed
    case skippedDuplicate
    case failed
    case cancelled
    case blockedProtectedContent
}

public enum VesperDownloadSortOrder: String, Codable, CaseIterable {
    case dateNewestFirst
    case dateOldestFirst
    case channelThenDate
    case sizeLargestFirst
    case priorityHighestFirst
}

public enum VesperDownloadDestination: String, Codable {
    case appSandboxCache
    case filesExport
    case photosLibraryExport
}

public struct VesperDownloadFilter: Codable, Equatable {
    public var allowedTypes: Set<VesperDownloadMediaType>
    public var quality: VesperDownloadQuality
    public var fromDate: Date?
    public var toDate: Date?
    public var maxFileSizeBytes: UInt64?
    public var skipDuplicatesByHash: Bool

    public init(allowedTypes: Set<VesperDownloadMediaType> = Set(VesperDownloadMediaType.allCases),
                quality: VesperDownloadQuality = .high1080p,
                fromDate: Date? = nil,
                toDate: Date? = nil,
                maxFileSizeBytes: UInt64? = nil,
                skipDuplicatesByHash: Bool = true) {
        self.allowedTypes = allowedTypes
        self.quality = quality
        self.fromDate = fromDate
        self.toDate = toDate
        self.maxFileSizeBytes = maxFileSizeBytes
        self.skipDuplicatesByHash = skipDuplicatesByHash
    }

    public func matches(_ item: VesperDownloadRequest) -> Bool {
        if !allowedTypes.contains(item.mediaType) { return false }
        if let fromDate = fromDate, item.messageDate < fromDate { return false }
        if let toDate = toDate, item.messageDate > toDate { return false }
        if let cap = maxFileSizeBytes, item.expectedBytes > cap { return false }
        return true
    }
}

public struct VesperDownloadRequest: Equatable {
    public let itemID: UInt64
    public let chatID: Int64
    public let channelTitle: String
    public let messageID: UInt64
    public let messageDate: Date
    public let originalFilename: String
    public let mediaType: VesperDownloadMediaType
    public let quality: VesperDownloadQuality
    public let expectedBytes: UInt64
    public let priority: VesperDownloadPriority
    public let destination: VesperDownloadDestination
    /// Strictly mirrors Telegram `Message.isProtected` / chat `noforwards`.
    /// When `true`, download/export is unconditionally refused.
    public let isProtectedContent: Bool

    public init(itemID: UInt64,
                chatID: Int64,
                channelTitle: String,
                messageID: UInt64,
                messageDate: Date,
                originalFilename: String,
                mediaType: VesperDownloadMediaType,
                quality: VesperDownloadQuality = .original,
                expectedBytes: UInt64,
                priority: VesperDownloadPriority = .normal,
                destination: VesperDownloadDestination = .appSandboxCache,
                isProtectedContent: Bool = false) {
        self.itemID = itemID
        self.chatID = chatID
        self.channelTitle = channelTitle
        self.messageID = messageID
        self.messageDate = messageDate
        self.originalFilename = originalFilename
        self.mediaType = mediaType
        self.quality = quality
        self.expectedBytes = expectedBytes
        self.priority = priority
        self.destination = destination
        self.isProtectedContent = isProtectedContent
    }
}

public struct VesperDownloadRecord: Equatable {
    public let request: VesperDownloadRequest
    public let sanitizedFilename: String
    public var state: VesperDownloadState
    public var bytesReceived: UInt64
    public var retryAttempt: UInt32
    public var nextRetryDate: Date?
    public var sha256Hex: String?
    public var fastHash64: UInt64?
    public var lastError: String?
    public var averageBytesPerSecond: Double

    public var progress: Double {
        guard request.expectedBytes > 0 else { return 0.0 }
        return min(1.0, Double(bytesReceived) / Double(request.expectedBytes))
    }

    public var estimatedSecondsRemaining: TimeInterval? {
        guard averageBytesPerSecond > 1.0, request.expectedBytes > bytesReceived else {
            return nil
        }
        return Double(request.expectedBytes - bytesReceived) / averageBytesPerSecond
    }
}

public enum VesperDownloadError: Error, Equatable {
    case protectedContentForbidden
    case quotaExceeded(currentBytes: UInt64, maxBytes: UInt64)
    case filteredOut
    case invalidFilename
    case checksumMismatch
    case rustQueueRejected(code: Int32)
}

/// Optional FFI adapter bound to `vesper_ffi.h` (`VesperFFIBridge.swift`).
public protocol VesperDownloadFFIAdapter: AnyObject {
    func enqueue(itemID: UInt64, filename: String, expectedBytes: UInt64, priority: UInt8) -> Int32
    func cancel(itemID: UInt64) -> Int32
    func pendingCount() -> Int
    func hashBytes(_ data: Data) -> UInt64
    func isQuotaExceeded(currentBytes: UInt64, maxBytes: UInt64) -> Bool
    func recommendedMaxConcurrency() -> Int
    func evalBackoff(floodWaitSeconds: UInt32, attempt: UInt32, maxAttempts: UInt32) -> (shouldRetry: Bool, waitMs: UInt64)
}

public final class VesperDownloadManager {
    public let maxStorageBytes: UInt64
    public var maxRateBytesPerSecond: UInt64?
    public var maxRetryAttempts: UInt32 = 4

    private let ffi: VesperDownloadFFIAdapter?
    private let lock = NSLock()
    private var records: [UInt64: VesperDownloadRecord] = [:]
    private var seenSHA256: Set<String> = []
    private var usedStorageBytes: UInt64 = 0

    public init(maxStorageBytes: UInt64 = 1024 * 1024 * 1024,
                maxRateBytesPerSecond: UInt64? = nil,
                ffi: VesperDownloadFFIAdapter? = nil) {
        self.maxStorageBytes = maxStorageBytes
        self.maxRateBytesPerSecond = maxRateBytesPerSecond
        self.ffi = ffi
    }

    /// Strips directory traversal, control chars, and Unicode bidi overrides.
    public static func sanitizeFilename(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: "\\", with: "/")
        let base = (stripped as NSString).lastPathComponent
        let filteredScalars = base.unicodeScalars.filter { scalar in
            let v = scalar.value
            if v < 0x20 || v == 0x7F { return false }
            if (v >= 0x202A && v <= 0x202E) || (v >= 0x2066 && v <= 0x2069) { return false }
            if scalar == "/" || scalar == ":" { return false }
            return true
        }
        var clean = String(String.UnicodeScalarView(filteredScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasPrefix(".") {
            clean.removeFirst()
        }
        return clean.isEmpty ? "download.bin" : String(clean.prefix(180))
    }

    /// Enqueues a single item strictly enforcing `isProtectedContent == false` and quota.
    @discardableResult
    public func enqueue(_ request: VesperDownloadRequest,
                        filter: VesperDownloadFilter = VesperDownloadFilter()) throws -> VesperDownloadRecord {
        if request.isProtectedContent {
            // Hard compliance invariant: never bypass Telegram protected content / noforwards.
            let rec = VesperDownloadRecord(
                request: request,
                sanitizedFilename: Self.sanitizeFilename(request.originalFilename),
                state: .blockedProtectedContent,
                bytesReceived: 0,
                retryAttempt: 0,
                nextRetryDate: nil,
                sha256Hex: nil,
                fastHash64: nil,
                lastError: "Protected content cannot be downloaded or exported.",
                averageBytesPerSecond: 0
            )
            lock.lock(); records[request.itemID] = rec; lock.unlock()
            throw VesperDownloadError.protectedContentForbidden
        }

        guard filter.matches(request) else {
            throw VesperDownloadError.filteredOut
        }

        lock.lock()
        defer { lock.unlock() }

        let projected = usedStorageBytes + request.expectedBytes
        let exceeded = ffi?.isQuotaExceeded(currentBytes: projected, maxBytes: maxStorageBytes)
            ?? (projected > maxStorageBytes)
        if exceeded {
            throw VesperDownloadError.quotaExceeded(currentBytes: projected, maxBytes: maxStorageBytes)
        }

        let safeName = Self.sanitizeFilename(request.originalFilename)
        if let ffi = ffi {
            let rc = ffi.enqueue(itemID: request.itemID,
                                 filename: safeName,
                                 expectedBytes: request.expectedBytes,
                                 priority: request.priority.rawValue)
            if rc != 0 {
                throw VesperDownloadError.rustQueueRejected(code: rc)
            }
        }

        let record = VesperDownloadRecord(
            request: request,
            sanitizedFilename: safeName,
            state: .queued,
            bytesReceived: 0,
            retryAttempt: 0,
            nextRetryDate: nil,
            sha256Hex: nil,
            fastHash64: nil,
            lastError: nil,
            averageBytesPerSecond: 0
        )
        records[request.itemID] = record
        return record
    }

    /// Batch-enqueues chat media respecting filter, skipping protected items honestly.
    public func enqueueBatch(_ requests: [VesperDownloadRequest],
                             filter: VesperDownloadFilter) -> (queued: [UInt64], skippedProtected: [UInt64], filteredOut: [UInt64], failed: [UInt64]) {
        var queued: [UInt64] = []
        var protected: [UInt64] = []
        var filtered: [UInt64] = []
        var failed: [UInt64] = []
        for req in requests {
            do {
                try enqueue(req, filter: filter)
                queued.append(req.itemID)
            } catch VesperDownloadError.protectedContentForbidden {
                protected.append(req.itemID)
            } catch VesperDownloadError.filteredOut {
                filtered.append(req.itemID)
            } catch {
                failed.append(req.itemID)
            }
        }
        return (queued, protected, filtered, failed)
    }

    public func pause(itemID: UInt64) {
        lock.lock(); defer { lock.unlock() }
        guard var rec = records[itemID], rec.state == .queued || rec.state == .downloading else { return }
        rec.state = .paused
        records[itemID] = rec
    }

    public func resume(itemID: UInt64) {
        lock.lock(); defer { lock.unlock() }
        guard var rec = records[itemID], rec.state == .paused else { return }
        rec.state = .queued
        records[itemID] = rec
    }

    public func cancel(itemID: UInt64) {
        lock.lock(); defer { lock.unlock() }
        guard var rec = records[itemID] else { return }
        _ = ffi?.cancel(itemID: itemID)
        rec.state = .cancelled
        records[itemID] = rec
    }

    /// Schedules retry using RustCore `vesper_network_eval_flood_wait` backoff policy.
    public func recordFailure(itemID: UInt64,
                              floodWaitSeconds: UInt32 = 0,
                              errorDescription: String,
                              now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard var rec = records[itemID] else { return }
        let nextAttempt = rec.retryAttempt + 1
        let backoff: (shouldRetry: Bool, waitMs: UInt64) = ffi?.evalBackoff(
            floodWaitSeconds: floodWaitSeconds,
            attempt: nextAttempt,
            maxAttempts: maxRetryAttempts
        ) ?? (shouldRetry: nextAttempt <= maxRetryAttempts, waitMs: UInt64(max(1, floodWaitSeconds)) * 1000)

        rec.retryAttempt = nextAttempt
        rec.lastError = errorDescription
        if backoff.shouldRetry {
            rec.state = .retrying
            rec.nextRetryDate = now.addingTimeInterval(Double(backoff.waitMs) / 1000.0)
        } else {
            rec.state = .failed
            rec.nextRetryDate = nil
        }
        records[itemID] = rec
    }

    /// Completes a download with SHA-256 verification and deduplication.
    public func markCompleted(itemID: UInt64,
                              data: Data,
                              expectedSHA256Hex: String?,
                              actualSHA256Hex: String,
                              skipDuplicate: Bool = true) throws {
        if let expected = expectedSHA256Hex,
           expected.lowercased() != actualSHA256Hex.lowercased() {
            throw VesperDownloadError.checksumMismatch
        }
        lock.lock(); defer { lock.unlock() }
        guard var rec = records[itemID] else { return }
        let hash64 = ffi?.hashBytes(data)
        rec.fastHash64 = hash64
        rec.sha256Hex = actualSHA256Hex.lowercased()
        rec.bytesReceived = UInt64(data.count)
        if skipDuplicate && seenSHA256.contains(rec.sha256Hex!) {
            rec.state = .skippedDuplicate
        } else {
            seenSHA256.insert(rec.sha256Hex!)
            usedStorageBytes += UInt64(data.count)
            rec.state = .completed
        }
        records[itemID] = rec
    }

    public func effectiveConcurrencyLimit() -> Int {
        return max(1, ffi?.recommendedMaxConcurrency() ?? 2)
    }

    public func sortedRecords(by order: VesperDownloadSortOrder) -> [VesperDownloadRecord] {
        lock.lock(); let snapshot = Array(records.values); lock.unlock()
        switch order {
        case .dateNewestFirst:
            return snapshot.sorted { $0.request.messageDate > $1.request.messageDate }
        case .dateOldestFirst:
            return snapshot.sorted { $0.request.messageDate < $1.request.messageDate }
        case .channelThenDate:
            return snapshot.sorted {
                if $0.request.channelTitle != $1.request.channelTitle {
                    return $0.request.channelTitle.localizedCaseInsensitiveCompare($1.request.channelTitle) == .orderedAscending
                }
                return $0.request.messageDate > $1.request.messageDate
            }
        case .sizeLargestFirst:
            return snapshot.sorted { $0.request.expectedBytes > $1.request.expectedBytes }
        case .priorityHighestFirst:
            return snapshot.sorted { $0.request.priority > $1.request.priority }
        }
    }

    public func activeQueueCount() -> Int {
        return ffi?.pendingCount() ?? records.values.filter { $0.state == .queued || $0.state == .downloading }.count
    }
}

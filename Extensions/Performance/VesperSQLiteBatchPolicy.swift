// SPDX-License-Identifier: MPL-2.0
// VESPER — SQLite Batching & WAL Policy (Postbox / RustCore local caches & index)
// Preserves ACID durability (`synchronous=NORMAL` in WAL mode) — never disables fsync safety.

import Foundation

public struct VesperSQLiteBatchPolicy: Equatable, Sendable {
    public let maxRowsPerTransaction: Int
    public let maxFlushDelayMs: Int
    public let walAutoCheckpointPages: Int
    public let enableMemoryMap: Bool
    public let mmapSizeMB: Int

    public init(
        maxRowsPerTransaction: Int,
        maxFlushDelayMs: Int,
        walAutoCheckpointPages: Int,
        enableMemoryMap: Bool,
        mmapSizeMB: Int
    ) {
        self.maxRowsPerTransaction = max(1, maxRowsPerTransaction)
        self.maxFlushDelayMs = max(16, maxFlushDelayMs)
        self.walAutoCheckpointPages = max(100, walAutoCheckpointPages)
        self.enableMemoryMap = enableMemoryMap
        self.mmapSizeMB = enableMemoryMap ? max(0, min(64, mmapSizeMB)) : 0
    }

    /// Generates safe SQLite PRAGMA statements (never uses `synchronous=OFF`).
    public func pragmaStatements() -> [String] {
        var stmts = [
            "PRAGMA journal_mode = WAL;",
            "PRAGMA synchronous = NORMAL;",
            "PRAGMA wal_autocheckpoint = \(walAutoCheckpointPages);",
            "PRAGMA busy_timeout = 3000;",
            "PRAGMA temp_store = FILE;",
            "PRAGMA mmap_size = \(mmapSizeMB * 1024 * 1024);"
        ]
        if mmapSizeMB == 0 {
            stmts.append("PRAGMA cache_size = -8192;") // 8 MB ceiling under light/thermal mode
        }
        return stmts
    }

    public static func policy(for mode: VesperPerformanceMode) -> VesperSQLiteBatchPolicy {
        switch mode {
        case .performance:
            return VesperSQLiteBatchPolicy(
                maxRowsPerTransaction: 256,
                maxFlushDelayMs: 50,
                walAutoCheckpointPages: 2000,
                enableMemoryMap: true,
                mmapSizeMB: 64
            )
        case .balanced:
            return VesperSQLiteBatchPolicy(
                maxRowsPerTransaction: 128,
                maxFlushDelayMs: 120,
                walAutoCheckpointPages: 1000,
                enableMemoryMap: true,
                mmapSizeMB: 32
            )
        case .batterySaver:
            return VesperSQLiteBatchPolicy(
                maxRowsPerTransaction: 64,
                maxFlushDelayMs: 250,
                walAutoCheckpointPages: 500,
                enableMemoryMap: true,
                mmapSizeMB: 16
            )
        case .ultraLight:
            return VesperSQLiteBatchPolicy(
                maxRowsPerTransaction: 32,
                maxFlushDelayMs: 500,
                walAutoCheckpointPages: 250,
                enableMemoryMap: false,
                mmapSizeMB: 0
            )
        case .thermalProtection:
            return VesperSQLiteBatchPolicy(
                maxRowsPerTransaction: 24,
                maxFlushDelayMs: 750,
                walAutoCheckpointPages: 200,
                enableMemoryMap: false,
                mmapSizeMB: 0
            )
        }
    }
}

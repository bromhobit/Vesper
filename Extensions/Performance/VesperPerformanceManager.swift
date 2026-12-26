// SPDX-License-Identifier: MPL-2.0
// VESPER — Performance Manager Coordinator
// Integrates 5 modes, adaptive thermal/memory throttling, bounded GCD queues,
// lazy initialization, SQLite batching policy, and RustCore `vesper_ffi.h` ceilings.

import Foundation

public protocol VesperCacheTrimmable: AnyObject {
    /// Evicts up to `targetRatio` (0.0...1.0) of in-memory cached entries.
    func trimInMemoryCache(evictionRatio: Double, pressure: VesperMemoryPressureLevel)
}

public protocol VesperPerformanceManagerDelegate: AnyObject {
    func performanceManager(_ manager: VesperPerformanceManager, didApply config: VesperEffectivePerfConfig)
}

public final class VesperPerformanceManager: VesperAdaptiveThrottlerDelegate {
    public static let shared = VesperPerformanceManager()

    public weak var delegate: VesperPerformanceManagerDelegate?
    public let throttler = VesperAdaptiveThrottler()
    public let queuePool = VesperBoundedQueuePool()
    public let lazyRegistry = VesperLazyInitRegistry()

    private static let modeDefaultsKey = "org.vesper.perf.requestedMode"

    private let lock = NSLock()
    private var requestedMode: VesperPerformanceMode
    private var effectiveConfig: VesperEffectivePerfConfig
    private var trimListeners: [WeakTrimBox] = []
    private var rustCeilingProvider: ((VesperPerformanceMode, VesperRuntimeSignals) -> VesperRustPerfCeiling?)?

    private final class WeakTrimBox {
        weak var value: VesperCacheTrimmable?
        init(_ value: VesperCacheTrimmable) { self.value = value }
    }

    /// Swift value-type mirror of `vesper_perf_profile_t` from `vesper_ffi.h` so callers
    /// can inject RustCore ceilings without coupling this module directly to C headers.
    public struct VesperRustPerfCeiling: Sendable {
        public let maxConcurrentDownloads: Int
        public let maxPrefetchItems: Int
        public let cacheBudgetMB: Int
        public let maxFPS: Int
        public let enableAnimations: Bool
        public let enableBlurEffects: Bool
        public let enableAutoplayVideo: Bool
        public let enableBackgroundIndexing: Bool
        public let sqliteBatchSize: Int

        public init(
            maxConcurrentDownloads: Int,
            maxPrefetchItems: Int,
            cacheBudgetMB: Int,
            maxFPS: Int,
            enableAnimations: Bool,
            enableBlurEffects: Bool,
            enableAutoplayVideo: Bool,
            enableBackgroundIndexing: Bool,
            sqliteBatchSize: Int
        ) {
            self.maxConcurrentDownloads = maxConcurrentDownloads
            self.maxPrefetchItems = maxPrefetchItems
            self.cacheBudgetMB = cacheBudgetMB
            self.maxFPS = maxFPS
            self.enableAnimations = enableAnimations
            self.enableBlurEffects = enableBlurEffects
            self.enableAutoplayVideo = enableAutoplayVideo
            self.enableBackgroundIndexing = enableBackgroundIndexing
            self.sqliteBatchSize = sqliteBatchSize
        }
    }

    public init(defaults: UserDefaults = .standard) {
        let savedRaw = defaults.object(forKey: Self.modeDefaultsKey) as? Int32
        let initial = savedRaw.flatMap(VesperPerformanceMode.init(rawValue:)) ?? .balanced
        self.requestedMode = initial
        let initialSignals = throttler.snapshot()
        self.effectiveConfig = Self.resolveConfig(
            requested: initial,
            signals: initialSignals,
            rustCeiling: nil
        )
        throttler.delegate = self
        queuePool.applyConfig(effectiveConfig)
    }

    public func start() {
        throttler.startMonitoring()
        recomputeAndApply()
    }

    public func stop() {
        throttler.stopMonitoring()
    }

    public func setRequestedMode(_ mode: VesperPerformanceMode, persist: Bool = true) {
        lock.lock()
        requestedMode = mode
        lock.unlock()
        if persist {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeDefaultsKey)
        }
        recomputeAndApply()
    }

    public func currentRequestedMode() -> VesperPerformanceMode {
        lock.lock()
        defer { lock.unlock() }
        return requestedMode
    }

    public func currentConfig() -> VesperEffectivePerfConfig {
        lock.lock()
        defer { lock.unlock() }
        return effectiveConfig
    }

    public func registerCacheTrimmable(_ target: VesperCacheTrimmable) {
        lock.lock()
        trimListeners.removeAll { $0.value == nil }
        trimListeners.append(WeakTrimBox(target))
        lock.unlock()
    }

    public func setRustCeilingProvider(
        _ provider: ((VesperPerformanceMode, VesperRuntimeSignals) -> VesperRustPerfCeiling?)?
    ) {
        lock.lock()
        rustCeilingProvider = provider
        lock.unlock()
        recomputeAndApply()
    }

    // MARK: - VesperAdaptiveThrottlerDelegate

    public func throttler(_ throttler: VesperAdaptiveThrottler, didUpdateSignals signals: VesperRuntimeSignals) {
        recomputeAndApply(signalsOverride: signals)
    }

    public func throttler(_ throttler: VesperAdaptiveThrottler, didReceiveMemoryPressure level: VesperMemoryPressureLevel) {
        lazyRegistry.handleMemoryPressure(level)
        _ = queuePool.cancelQueued(on: .indexing)
        if level == .critical {
            _ = queuePool.cancelQueued(on: .imageDecode)
        }

        let ratio = (level == .critical) ? 0.85 : max(currentConfig().cacheTrimTargetRatio, 0.50)
        lock.lock()
        trimListeners.removeAll { $0.value == nil }
        let targets = trimListeners.compactMap { $0.value }
        lock.unlock()

        for listener in targets {
            listener.trimInMemoryCache(evictionRatio: ratio, pressure: level)
        }
    }

    // MARK: - Internal Resolution

    private func recomputeAndApply(signalsOverride: VesperRuntimeSignals? = nil) {
        let sig = signalsOverride ?? throttler.snapshot()
        lock.lock()
        let req = requestedMode
        let provider = rustCeilingProvider
        lock.unlock()

        let ceiling = provider?(req, sig)
        let resolved = Self.resolveConfig(requested: req, signals: sig, rustCeiling: ceiling)

        lock.lock()
        let changed = (resolved != effectiveConfig)
        effectiveConfig = resolved
        lock.unlock()

        if changed {
            queuePool.applyConfig(resolved)
            delegate?.performanceManager(self, didApply: resolved)
        }
    }

    public static func resolveConfig(
        requested: VesperPerformanceMode,
        signals: VesperRuntimeSignals,
        rustCeiling: VesperRustPerfCeiling?
    ) -> VesperEffectivePerfConfig {
        var eff = requested
        var maxFPS = (requested == .performance || requested == .balanced) ? 60 : (requested == .thermalProtection ? 24 : 30)
        var animScale: Double
        var allowBlur: Bool
        var allowParallax: Bool
        var allowStickerAuto: Bool
        var allowGIFAuto: Bool
        var allowVideoAuto: Bool
        var maxDL: Int
        var maxDecode: Int
        var maxSearch: Int
        var queueCap: Int
        var bgQoS: DispatchQoS.QoSClass
        var mediaQoS: DispatchQoS.QoSClass
        var memMB: Int
        var thumbMB: Int
        var prefetchMB: Int
        var trimRatio: Double
        var prefetchWin: Int
        var allowIndexing: Bool
        var allowCellPrefetch: Bool

        // Thermal escalation (highest priority)
        if signals.thermal >= .serious {
            eff = .thermalProtection
            if signals.thermal == .critical {
                maxFPS = 15
            }
        } else if signals.thermal == .fair && eff == .performance {
            eff = .balanced
        }

        // Low Power Mode forces at least Battery Saver envelope
        if signals.isLowPowerMode && eff.rawValue < VesperPerformanceMode.batterySaver.rawValue {
            eff = .batterySaver
        }

        switch eff {
        case .performance:
            animScale = 1.0; allowBlur = true; allowParallax = true
            allowStickerAuto = true; allowGIFAuto = true; allowVideoAuto = true
            maxDL = 4; maxDecode = 4; maxSearch = 2; queueCap = 64
            bgQoS = .utility; mediaQoS = .userInitiated
            memMB = 192; thumbMB = 96; prefetchMB = 256; trimRatio = 0.25
            prefetchWin = 80; allowIndexing = true; allowCellPrefetch = true
        case .balanced:
            animScale = 0.9; allowBlur = true; allowParallax = false
            allowStickerAuto = true; allowGIFAuto = true; allowVideoAuto = false
            maxDL = 3; maxDecode = 3; maxSearch = 2; queueCap = 48
            bgQoS = .utility; mediaQoS = .default
            memMB = 128; thumbMB = 64; prefetchMB = 128; trimRatio = 0.35
            prefetchWin = 48; allowIndexing = true; allowCellPrefetch = false
        case .batterySaver:
            animScale = 0.5; allowBlur = false; allowParallax = false
            allowStickerAuto = false; allowGIFAuto = false; allowVideoAuto = false
            maxDL = 2; maxDecode = 2; maxSearch = 1; queueCap = 24
            bgQoS = .background; mediaQoS = .utility
            memMB = 80; thumbMB = 40; prefetchMB = 48; trimRatio = 0.50
            prefetchWin = 24; allowIndexing = false; allowCellPrefetch = false
        case .ultraLight:
            animScale = 0.0; allowBlur = false; allowParallax = false
            allowStickerAuto = false; allowGIFAuto = false; allowVideoAuto = false
            maxDL = 1; maxDecode = 1; maxSearch = 1; queueCap = 16
            bgQoS = .background; mediaQoS = .background
            memMB = 48; thumbMB = 24; prefetchMB = 16; trimRatio = 0.65
            prefetchWin = 12; allowIndexing = false; allowCellPrefetch = false
        case .thermalProtection:
            animScale = 0.0; allowBlur = false; allowParallax = false
            allowStickerAuto = false; allowGIFAuto = false; allowVideoAuto = false
            maxDL = 1; maxDecode = 1; maxSearch = 1; queueCap = 12
            bgQoS = .background; mediaQoS = .background
            memMB = (signals.thermal == .critical) ? 32 : 48
            thumbMB = 20; prefetchMB = 0; trimRatio = (signals.thermal == .critical) ? 0.85 : 0.75
            prefetchWin = 8; allowIndexing = false; allowCellPrefetch = false
            if signals.thermal == .critical { maxFPS = 15 }
        }

        if signals.thermal == .fair {
            allowVideoAuto = false
            allowParallax = false
            maxDL = min(maxDL, 2)
            maxDecode = min(maxDecode, 2)
        }

        if signals.memoryPressure == .critical {
            memMB = min(memMB, 24)
            thumbMB = min(thumbMB, 12)
            prefetchMB = 0
            prefetchWin = min(prefetchWin, 8)
            trimRatio = 0.85
            allowIndexing = false
            maxDecode = 1
        } else if signals.memoryPressure == .warning {
            memMB = min(memMB, 48)
            thumbMB = min(thumbMB, 24)
            prefetchMB = min(prefetchMB, 16)
            trimRatio = max(trimRatio, 0.60)
            allowIndexing = false
        }

        if signals.isOnCellular && !allowCellPrefetch {
            prefetchMB = 0
            allowVideoAuto = false
        }

        if signals.isAppInBackground {
            maxFPS = 15
            allowBlur = false
            allowStickerAuto = false
            allowGIFAuto = false
            allowVideoAuto = false
            maxDecode = 1
            bgQoS = .background
        }

        var sqlitePolicy = VesperSQLiteBatchPolicy.policy(for: eff)
        let mediaConfig = VesperMediaGPUTuningConfig.config(for: eff)

        // Enforce RustCore policy ceilings when wired.
        if let rc = rustCeiling {
            if rc.maxConcurrentDownloads > 0 { maxDL = min(maxDL, rc.maxConcurrentDownloads) }
            if rc.maxPrefetchItems > 0 { prefetchWin = min(prefetchWin, rc.maxPrefetchItems) }
            if rc.cacheBudgetMB > 0 { memMB = min(memMB, rc.cacheBudgetMB) }
            if rc.maxFPS > 0 { maxFPS = min(maxFPS, rc.maxFPS) }
            if !rc.enableAnimations { animScale = 0.0 }
            if !rc.enableBlurEffects { allowBlur = false }
            if !rc.enableAutoplayVideo { allowVideoAuto = false }
            if !rc.enableBackgroundIndexing { allowIndexing = false }
            if rc.sqliteBatchSize > 0 {
                sqlitePolicy = VesperSQLiteBatchPolicy(
                    maxRowsPerTransaction: min(sqlitePolicy.maxRowsPerTransaction, rc.sqliteBatchSize),
                    maxFlushDelayMs: sqlitePolicy.maxFlushDelayMs,
                    walAutoCheckpointPages: sqlitePolicy.walAutoCheckpointPages,
                    enableMemoryMap: sqlitePolicy.enableMemoryMap,
                    mmapSizeMB: sqlitePolicy.mmapSizeMB
                )
            }
        }

        return VesperEffectivePerfConfig(
            requestedMode: requested,
            effectiveMode: eff,
            maxFPS: maxFPS,
            animationDurationScale: animScale,
            allowBlurEffects: allowBlur,
            allowParallaxEffects: allowParallax,
            allowStickerAutoplay: allowStickerAuto,
            allowGIFAutoplay: allowGIFAuto,
            allowVideoAutoplay: allowVideoAuto,
            preferAMOLEDTrueBlack: true,
            maxConcurrentDownloads: maxDL,
            maxConcurrentImageDecodes: maxDecode,
            maxConcurrentSearchTasks: maxSearch,
            queueCapacityPerLane: queueCap,
            backgroundQoS: bgQoS,
            mediaQoS: mediaQoS,
            memoryCacheBudgetMB: memMB,
            thumbnailCacheBudgetMB: thumbMB,
            diskPrefetchBudgetMB: prefetchMB,
            cacheTrimTargetRatio: trimRatio,
            sqliteBatchPolicy: sqlitePolicy,
            mediaGPUTuning: mediaConfig,
            prefetchMessageWindow: prefetchWin,
            allowBackgroundIndexing: allowIndexing,
            allowPrefetchOnCellular: allowCellPrefetch
        )
    }
}

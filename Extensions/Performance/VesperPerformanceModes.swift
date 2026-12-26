// SPDX-License-Identifier: MPL-2.0
// VESPER — Performance Modes & Subsystem Tuning Models
// Aligned 1:1 with RustCore/vesper-ffi/include/vesper_ffi.h (VESPER_PERF_*).

import Foundation

/// Shared performance mode matching `vesper_perf_mode_t` in `vesper_ffi.h`.
@objc public enum VesperPerformanceMode: Int32, CaseIterable, Codable {
    case performance       = 0 // VESPER_PERF_PERFORMANCE
    case balanced          = 1 // VESPER_PERF_BALANCED
    case batterySaver      = 2 // VESPER_PERF_BATTERY_SAVER
    case ultraLight        = 3 // VESPER_PERF_ULTRA_LIGHT
    case thermalProtection = 4 // VESPER_PERF_THERMAL_PROTECTION

    public var identifier: String {
        switch self {
        case .performance:       return "PERFORMANCE"
        case .balanced:          return "BALANCED"
        case .batterySaver:      return "BATTERY_SAVER"
        case .ultraLight:        return "ULTRA_LIGHT"
        case .thermalProtection: return "THERMAL_PROTECTION"
        }
    }

    public func localizedTitle(isRussian: Bool = Locale.preferredLanguages.first?.hasPrefix("ru") == true) -> String {
        switch self {
        case .performance:       return isRussian ? "Производительность" : "Performance"
        case .balanced:          return isRussian ? "Баланс" : "Balanced"
        case .batterySaver:      return isRussian ? "Энергосбережение" : "Battery Saver"
        case .ultraLight:        return isRussian ? "Ультралёгкий" : "Ultra-Light"
        case .thermalProtection: return isRussian ? "Термозащита" : "Thermal Protection"
        }
    }
}

public enum VesperThermalLevel: Int32, Comparable, Sendable {
    case nominal  = 0
    case fair     = 1
    case serious  = 2
    case critical = 3

    public static func < (lhs: VesperThermalLevel, rhs: VesperThermalLevel) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }

    public init(processInfoState: ProcessInfo.ThermalState) {
        switch processInfoState {
        case .nominal:  self = .nominal
        case .fair:     self = .fair
        case .serious:  self = .serious
        case .critical: self = .critical
        @unknown default: self = .fair
        }
    }
}

public enum VesperMemoryPressureLevel: Int32, Comparable, Sendable {
    case normal   = 0
    case warning  = 1
    case critical = 2

    public static func < (lhs: VesperMemoryPressureLevel, rhs: VesperMemoryPressureLevel) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

public struct VesperRuntimeSignals: Equatable, Sendable {
    public var thermal: VesperThermalLevel
    public var memoryPressure: VesperMemoryPressureLevel
    public var isLowPowerMode: Bool
    public var isOnBattery: Bool
    public var isOnCellular: Bool
    public var isAppInBackground: Bool

    public init(
        thermal: VesperThermalLevel = .nominal,
        memoryPressure: VesperMemoryPressureLevel = .normal,
        isLowPowerMode: Bool = false,
        isOnBattery: Bool = true,
        isOnCellular: Bool = false,
        isAppInBackground: Bool = false
    ) {
        self.thermal = thermal
        self.memoryPressure = memoryPressure
        self.isLowPowerMode = isLowPowerMode
        self.isOnBattery = isOnBattery
        self.isOnCellular = isOnCellular
        self.isAppInBackground = isAppInBackground
    }
}

/// Complete A13 Bionic (4 GB RAM, OLED 60 Hz) effective runtime configuration.
public struct VesperEffectivePerfConfig: Equatable, Sendable {
    public let requestedMode: VesperPerformanceMode
    public let effectiveMode: VesperPerformanceMode

    public let maxFPS: Int
    public let animationDurationScale: Double
    public let allowBlurEffects: Bool
    public let allowParallaxEffects: Bool
    public let allowStickerAutoplay: Bool
    public let allowGIFAutoplay: Bool
    public let allowVideoAutoplay: Bool
    public let preferAMOLEDTrueBlack: Bool

    public let maxConcurrentDownloads: Int
    public let maxConcurrentImageDecodes: Int
    public let maxConcurrentSearchTasks: Int
    public let queueCapacityPerLane: Int
    public let backgroundQoS: DispatchQoS.QoSClass
    public let mediaQoS: DispatchQoS.QoSClass

    public let memoryCacheBudgetMB: Int
    public let thumbnailCacheBudgetMB: Int
    public let diskPrefetchBudgetMB: Int
    public let cacheTrimTargetRatio: Double

    public let sqliteBatchPolicy: VesperSQLiteBatchPolicy
    public let mediaGPUTuning: VesperMediaGPUTuningConfig
    public let prefetchMessageWindow: Int
    public let allowBackgroundIndexing: Bool
    public let allowPrefetchOnCellular: Bool
}

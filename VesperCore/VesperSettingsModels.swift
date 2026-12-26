/*
 * VESPER — Independent Telegram iOS Client
 * VesperCore: Versioned Settings Schema (v1) & Secret-Stripping Sanitizer
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Mirrors RustCore `vesper_ffi.h` ABI v1 integer enums verbatim:
 *   - vesper_perf_mode_t: 0..4
 *   - vesper_decision_t:  0..4
 *
 * Security invariant: JSON export and import strictly strip any secret,
 * token, API hash, session, auth key, phone number, password, or PIN field.
 */

import Foundation
import VesperCustomization

/// All 19 sections displayed in `Настройки → Vesper`.
public enum VesperSettingsSection: String, Codable, CaseIterable, Identifiable, Sendable {
    case general = "general"
    case appearance = "appearance"
    case chats = "chats"
    case messages = "messages"
    case channels = "channels"
    case folders = "folders"
    case downloads = "downloads"
    case media = "media"
    case performance = "performance"
    case energy = "energy"
    case security = "security"
    case authorizations = "authorizations"
    case linkFiltering = "link_filtering"
    case firefoxd = "firefoxd"
    case storage = "storage"
    case cache = "cache"
    case rustCore = "rust_core"
    case diagnostics = "diagnostics"
    case about = "about"

    public var id: String { rawValue }

    public var titleKey: String { "vesper.section.\(rawValue).title" }
    public var footerKey: String { "vesper.section.\(rawValue).footer" }

    public var sfSymbolName: String {
        switch self {
        case .general:        return "slider.horizontal.3"
        case .appearance:     return "paintbrush"
        case .chats:          return "bubble.left.and.bubble.right"
        case .messages:       return "text.bubble"
        case .channels:       return "megaphone"
        case .folders:        return "folder"
        case .downloads:      return "arrow.down.circle"
        case .media:          return "play.rectangle"
        case .performance:    return "speedometer"
        case .energy:         return "battery.75"
        case .security:       return "lock.shield"
        case .authorizations: return "person.badge.key"
        case .linkFiltering:  return "link"
        case .firefoxd:       return "arrow.up.right.square"
        case .storage:        return "internaldrive"
        case .cache:          return "tray.full"
        case .rustCore:       return "cpu"
        case .diagnostics:    return "stethoscope"
        case .about:          return "info.circle"
        }
    }
}

/// Mirrors `vesper_perf_mode_t` in `RustCore/vesper-ffi/include/vesper_ffi.h`.
public enum VesperPerformanceModeCode: Int, Codable, CaseIterable, Equatable, Sendable {
    case performance = 0       // VESPER_PERF_PERFORMANCE
    case balanced = 1          // VESPER_PERF_BALANCED
    case batterySaver = 2      // VESPER_PERF_BATTERY_SAVER
    case ultraLight = 3        // VESPER_PERF_ULTRA_LIGHT
    case thermalProtection = 4 // VESPER_PERF_THERMAL_PROTECTION

    public var localizationKey: String {
        switch self {
        case .performance:       return "vesper.performance.mode.performance"
        case .balanced:          return "vesper.performance.mode.balanced"
        case .batterySaver:      return "vesper.performance.mode.battery_saver"
        case .ultraLight:        return "vesper.performance.mode.ultra_light"
        case .thermalProtection: return "vesper.performance.mode.thermal"
        }
    }
}

/// Mirrors `vesper_decision_t` in `RustCore/vesper-ffi/include/vesper_ffi.h`.
public enum VesperLinkPolicyDecisionCode: Int, Codable, CaseIterable, Equatable, Sendable {
    case allow = 0               // VESPER_DECISION_ALLOW
    case deny = 1                // VESPER_DECISION_DENY
    case requireConfirmation = 2 // VESPER_DECISION_REQUIRE_CONFIRMATION
    case openExternal = 3        // VESPER_DECISION_OPEN_EXTERNAL
    case copyOnly = 4            // VESPER_DECISION_COPY_ONLY

    public var localizationKey: String {
        switch self {
        case .allow:               return "vesper.links.policy.allow"
        case .deny:                return "vesper.links.policy.deny"
        case .requireConfirmation: return "vesper.links.policy.confirm"
        case .openExternal:        return "vesper.links.policy.external"
        case .copyOnly:            return "vesper.links.policy.copy_only"
        }
    }
}

public enum VesperFirefoxDScheme: String, Codable, CaseIterable, Equatable, Sendable {
    case firefoxd = "firefoxd"
    case legacyFirefox = "firefox"
}

// MARK: - Section Configuration Structs

public struct VesperGeneralConfig: Codable, Equatable, Sendable {
    public var extensionsEnabled: Bool
    public var language: VesperLanguagePreference

    public static let `default` = VesperGeneralConfig(
        extensionsEnabled: true,
        language: .system
    )
}

public struct VesperChannelsConfig: Codable, Equatable, Sendable {
    public var hideSimilarChannels: Bool
    public var hideReactionBar: Bool
    public var compactDiscussionButton: Bool
    /// Always enforced true for protected-content compliance.
    public var enforceProtectedContent: Bool

    public static let `default` = VesperChannelsConfig(
        hideSimilarChannels: false,
        hideReactionBar: false,
        compactDiscussionButton: false,
        enforceProtectedContent: true
    )
}

public struct VesperDownloadsConfig: Codable, Equatable, Sendable {
    public var maxConcurrentDownloads: Int // 1...8
    public var verifySHA256: Bool
    public var deduplicateFiles: Bool
    public var preserveOriginalFilenames: Bool
    public var wifiOnlyForLargeFiles: Bool
    public var retryLimit: Int // 0...10

    public static let `default` = VesperDownloadsConfig(
        maxConcurrentDownloads: 3,
        verifySHA256: true,
        deduplicateFiles: true,
        preserveOriginalFilenames: true,
        wifiOnlyForLargeFiles: false,
        retryLimit: 4
    )
}

public struct VesperMediaConfig: Codable, Equatable, Sendable {
    public var autoplayVideos: Bool
    public var autoplayGIFs: Bool
    public var enablePiP: Bool
    public var enhancedVoicePlayback: Bool
    public var resumeVideoPosition: Bool
    public var preferHardwareVideoToolbox: Bool

    public static let `default` = VesperMediaConfig(
        autoplayVideos: true,
        autoplayGIFs: true,
        enablePiP: true,
        enhancedVoicePlayback: true,
        resumeVideoPosition: true,
        preferHardwareVideoToolbox: true
    )
}

public struct VesperPerformanceConfig: Codable, Equatable, Sendable {
    public var mode: VesperPerformanceModeCode
    public var adaptiveThermalThrottling: Bool
    public var lazyModuleInit: Bool
    public var sqliteBatching: Bool
    public var targetMaxFPS: Int // 24, 30, 60

    public static let `default` = VesperPerformanceConfig(
        mode: .balanced,
        adaptiveThermalThrottling: true,
        lazyModuleInit: true,
        sqliteBatching: true,
        targetMaxFPS: 60
    )
}

public struct VesperEnergyConfig: Codable, Equatable, Sendable {
    public var respectLowPowerMode: Bool
    public var pauseBackgroundIndexing: Bool
    public var disableNonEssentialAnimations: Bool
    public var limitMediaPrefetch: Bool

    public static let `default` = VesperEnergyConfig(
        respectLowPowerMode: true,
        pauseBackgroundIndexing: true,
        disableNonEssentialAnimations: false,
        limitMediaPrefetch: true
    )
}

public struct VesperSecurityConfig: Codable, Equatable, Sendable {
    public var appLockEnabled: Bool
    public var autoLockSeconds: Int // 0, 15, 60, 300, 900
    public var perAccountLockEnabled: Bool
    public var perChatLockEnabled: Bool
    public var blurInAppSwitcher: Bool
    public var hideNotificationContent: Bool
    public var extraQRLoginConfirmation: Bool

    public static let `default` = VesperSecurityConfig(
        appLockEnabled: false,
        autoLockSeconds: 60,
        perAccountLockEnabled: false,
        perChatLockEnabled: false,
        blurInAppSwitcher: true,
        hideNotificationContent: false,
        extraQRLoginConfirmation: true
    )
}

public struct VesperAuthorizationsConfig: Codable, Equatable, Sendable {
    public var monitorActiveSessions: Bool
    public var alertOnNewDevice: Bool
    public var remindTwoStepVerification: Bool
    public var redactSecretsInLogs: Bool

    public static let `default` = VesperAuthorizationsConfig(
        monitorActiveSessions: true,
        alertOnNewDevice: true,
        remindTwoStepVerification: true,
        redactSecretsInLogs: true
    )
}

public struct VesperLinkFilteringConfig: Codable, Equatable, Sendable {
    public var defaultPolicy: VesperLinkPolicyDecisionCode
    public var blockRiskIndicatorDomains: Bool
    public var guardIDNHomographs: Bool
    public var blockBidiAndControlChars: Bool
    public var blockUserinfoSmuggling: Bool
    public var blockAutoOpenedDeepLinks: Bool
    public var maxRedirectDepth: Int // 0...10

    public static let `default` = VesperLinkFilteringConfig(
        defaultPolicy: .requireConfirmation,
        blockRiskIndicatorDomains: true,
        guardIDNHomographs: true,
        blockBidiAndControlChars: true,
        blockUserinfoSmuggling: true,
        blockAutoOpenedDeepLinks: true,
        maxRedirectDepth: 3
    )
}

public struct VesperFirefoxDConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var preferredScheme: VesperFirefoxDScheme
    public var confirmBeforeOpen: Bool
    public var fallbackCopyIfMissing: Bool
    /// Hard safety default: never auto-launch Safari.
    public var neverAutoOpenSafari: Bool

    public static let `default` = VesperFirefoxDConfig(
        enabled: true,
        preferredScheme: .firefoxd,
        confirmBeforeOpen: true,
        fallbackCopyIfMissing: true,
        neverAutoOpenSafari: true
    )
}

public struct VesperStorageConfig: Codable, Equatable, Sendable {
    public var quotaMB: Int // 128...16384
    public var autoCleanTemporaryExports: Bool
    public var includeThumbnailsInQuota: Bool

    public static let `default` = VesperStorageConfig(
        quotaMB: 2048,
        autoCleanTemporaryExports: true,
        includeThumbnailsInQuota: true
    )
}

public struct VesperCacheConfig: Codable, Equatable, Sendable {
    public var rustCoreCacheBudgetMB: Int // 16...512
    public var trimOnMemoryWarning: Bool
    public var defaultEntryTTLHours: Int // 1...168

    public static let `default` = VesperCacheConfig(
        rustCoreCacheBudgetMB: 96,
        trimOnMemoryWarning: true,
        defaultEntryTTLHours: 24
    )
}

public struct VesperRustCoreConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var shadowDifferentialVerification: Bool

    public static let `default` = VesperRustCoreConfig(
        enabled: true,
        shadowDifferentialVerification: false
    )
}

// MARK: - Root Versioned Configuration (v1)

public struct VesperConfigurationV1: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var general: VesperGeneralConfig
    public var customization: VesperCustomizationConfig
    public var channels: VesperChannelsConfig
    public var downloads: VesperDownloadsConfig
    public var media: VesperMediaConfig
    public var performance: VesperPerformanceConfig
    public var energy: VesperEnergyConfig
    public var security: VesperSecurityConfig
    public var authorizations: VesperAuthorizationsConfig
    public var linkFiltering: VesperLinkFilteringConfig
    public var firefoxd: VesperFirefoxDConfig
    public var storage: VesperStorageConfig
    public var cache: VesperCacheConfig
    public var rustCore: VesperRustCoreConfig

    public static let `default` = VesperConfigurationV1(
        schemaVersion: currentSchemaVersion,
        general: .default,
        customization: .default,
        channels: .default,
        downloads: .default,
        media: .default,
        performance: .default,
        energy: .default,
        security: .default,
        authorizations: .default,
        linkFiltering: .default,
        firefoxd: .default,
        storage: .default,
        cache: .default,
        rustCore: .default
    )

    /// Reset a single settings section back to its safe v1 default.
    public mutating func resetSection(_ section: VesperSettingsSection) {
        switch section {
        case .general:
            general = .default
        case .appearance:
            customization.theme.globalTheme = VesperThemeCustomization.default.globalTheme
            customization.theme.customAccentHex = nil
            customization.theme.perAccountThemesEnabled = false
            customization.theme.perAccountThemes = [:]
            customization.theme.fontScale = 1.0
            customization.theme.animationSpeed = 1.0
            customization.theme.reduceBlurEffects = false
            customization.selectedIcon = .primary
        case .chats:
            customization.theme.chatDensity = .normal
            customization.theme.avatarSizePoints = 56.0
            customization.theme.messageSpacingPoints = 4.0
            customization.theme.customChatColors = [:]
            customization.bottomBar = .default
            customization.formatting.localChatRenames = [:]
        case .messages:
            customization.theme.bubbleCornerRadius = 16.0
            customization.interactions = .default
            customization.formatting.showSecondsInTimestamps = false
            customization.formatting.use24HourClockOverride = nil
            customization.formatting.forwardedStyle = .standard
            customization.formatting.showMessageAndPeerIds = false
            customization.formatting.enablePartialTextCopy = true
        case .channels:
            channels = .default
        case .folders:
            customization.folders = .default
        case .downloads:
            downloads = .default
        case .media:
            media = .default
            customization.theme.stickerSizePoints = 180.0
        case .performance:
            performance = .default
        case .energy:
            energy = .default
        case .security:
            security = .default
        case .authorizations:
            authorizations = .default
        case .linkFiltering:
            linkFiltering = .default
        case .firefoxd:
            firefoxd = .default
        case .storage:
            storage = .default
        case .cache:
            cache = .default
        case .rustCore:
            rustCore = .default
        case .diagnostics, .about:
            break
        }
    }

    /// Enforce hard safety invariants after load/import.
    public mutating func enforceSafetyClamps() {
        schemaVersion = Self.currentSchemaVersion
        downloads.maxConcurrentDownloads = min(max(downloads.maxConcurrentDownloads, 1), 8)
        downloads.retryLimit = min(max(downloads.retryLimit, 0), 10)
        channels.enforceProtectedContent = true
        firefoxd.neverAutoOpenSafari = true
        linkFiltering.maxRedirectDepth = min(max(linkFiltering.maxRedirectDepth, 0), 10)
        storage.quotaMB = min(max(storage.quotaMB, 128), 16384)
        cache.rustCoreCacheBudgetMB = min(max(cache.rustCoreCacheBudgetMB, 16), 512)
        cache.defaultEntryTTLHours = min(max(cache.defaultEntryTTLHours, 1), 168)
        if ![24, 30, 60].contains(performance.targetMaxFPS) {
            performance.targetMaxFPS = 60
        }
    }
}

// MARK: - Secret-Stripping JSON Sanitizer

public enum VesperSettingsSanitizer {
    /// Forbidden key substrings (case-insensitive) stripped recursively from any imported/exported JSON.
    private static let forbiddenKeyFragments: [String] = [
        "secret", "api_hash", "apihash", "api_id", "apiid",
        "token", "session", "auth_key", "authkey", "password",
        "passcode", "pin", "cookie", "private_key", "privatekey",
        "phone", "credential", "bearer", "authorization", "salt",
        "two_factor", "2fa_secret", "backup_key", "recovery_code"
    ]

    public static func isForbiddenKey(_ key: String) -> Bool {
        let lower = key.lowercased()
        return forbiddenKeyFragments.contains { lower.contains($0) }
    }

    /// Recursively strips any secret/auth/session field from a JSON object tree.
    public static func stripForbiddenFields(from object: Any) -> Any {
        if let dict = object as? [String: Any] {
            var clean: [String: Any] = [:]
            for (key, value) in dict {
                if isForbiddenKey(key) {
                    continue
                }
                clean[key] = stripForbiddenFields(from: value)
            }
            return clean
        }
        if let array = object as? [Any] {
            return array.map { stripForbiddenFields(from: $0) }
        }
        return object
    }
}

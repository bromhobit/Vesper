/*
 * VESPER — Independent Telegram iOS Client
 * VesperCore: Thread-Safe Versioned Settings Store (v1)
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Persists locally in Application Support with standard iOS Data Protection.
 * JSON export/import strictly strips secret, auth, token, API hash, and session fields.
 */

import Foundation
import VesperCustomization

public enum VesperSettingsStoreError: Error, LocalizedError {
    case invalidJSON
    case unsupportedSchemaVersion(Int)
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "Invalid Vesper settings JSON payload."
        case .unsupportedSchemaVersion(let version):
            return "Unsupported settings schema version: \(version)."
        case .ioFailure(let reason):
            return reason
        }
    }
}

public extension Notification.Name {
    static let vesperSettingsDidChange = Notification.Name("org.vesper.settingsDidChange")
}

/// Optional host hooks connecting VesperCore UI to RustCore, FirefoxD, and Diagnostics.
public protocol VesperRuntimeBridgeDelegate: AnyObject {
    var isNoWebKitBuild: Bool { get }
    var rustCoreABIVersion: UInt32? { get }
    var rustCoreSelfTestPassed: Bool? { get }
    var rustCoreRiskDomainCount: Int? { get }
    var isFirefoxDAvailable: Bool? { get }
    var diagnosticsCounters: VesperDiagnosticsCounters? { get }

    func clearLocalVesperCache()
    func exportRedactedDiagnosticsJSON() -> Data?
    func applyPerformanceMode(_ mode: VesperPerformanceModeCode)
}

public struct VesperDiagnosticsCounters: Equatable, Sendable {
    public let totalLinkChecks: UInt64
    public let totalLinksDenied: UInt64
    public let totalLinksConfirmed: UInt64
    public let totalRedactions: UInt64
    public let cacheEntries: UInt64
    public let cacheBytes: UInt64

    public init(
        totalLinkChecks: UInt64,
        totalLinksDenied: UInt64,
        totalLinksConfirmed: UInt64,
        totalRedactions: UInt64,
        cacheEntries: UInt64,
        cacheBytes: UInt64
    ) {
        self.totalLinkChecks = totalLinkChecks
        self.totalLinksDenied = totalLinksDenied
        self.totalLinksConfirmed = totalLinksConfirmed
        self.totalRedactions = totalRedactions
        self.cacheEntries = cacheEntries
        self.cacheBytes = cacheBytes
    }
}

public final class VesperSettingsStore {
    public static let shared = VesperSettingsStore()
    public static let defaultFilename = "vesper_settings_v1.json"

    private let lock = NSLock()
    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var _configuration: VesperConfigurationV1

    public weak var bridgeDelegate: VesperRuntimeBridgeDelegate?

    public var configuration: VesperConfigurationV1 {
        lock.lock()
        defer { lock.unlock() }
        return _configuration
    }

    public init(storageURL: URL? = nil) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc
        self.decoder = JSONDecoder()

        if let storageURL = storageURL {
            self.fileURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            let dir = appSupport.appendingPathComponent("Vesper", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
            self.fileURL = dir.appendingPathComponent(Self.defaultFilename)
        }

        self._configuration = Self.loadFromDisk(url: self.fileURL, decoder: self.decoder) ?? .default
        self._configuration.enforceSafetyClamps()
        VesperLocalization.shared.setLanguage(self._configuration.general.language)
        VesperCustomizationManager.shared.apply(self._configuration.customization)
    }

    private static func loadFromDisk(url: URL, decoder: JSONDecoder) -> VesperConfigurationV1? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let rawObj = try? JSONSerialization.jsonObject(with: data, options: []) else { return nil }
        let sanitizedObj = VesperSettingsSanitizer.stripForbiddenFields(from: rawObj)
        guard let sanitizedData = try? JSONSerialization.data(withJSONObject: sanitizedObj, options: []) else {
            return nil
        }
        guard var decoded = try? decoder.decode(VesperConfigurationV1.self, from: sanitizedData) else {
            return nil
        }
        decoded.enforceSafetyClamps()
        return decoded
    }

    private func persistLocked() {
        guard let raw = try? encoder.encode(_configuration),
              let jsonObj = try? JSONSerialization.jsonObject(with: raw, options: []),
              let cleanData = try? JSONSerialization.data(
                  withJSONObject: VesperSettingsSanitizer.stripForbiddenFields(from: jsonObj),
                  options: [.prettyPrinted, .sortedKeys]
              ) else {
            return
        }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        #if os(iOS)
        try? cleanData.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? cleanData.write(to: fileURL, options: [.atomic])
        #endif
    }

    /// Atomically mutate configuration, enforce clamps, persist, and notify observers.
    public func update(_ mutate: (inout VesperConfigurationV1) -> Void) {
        lock.lock()
        var next = _configuration
        mutate(&next)
        next.enforceSafetyClamps()
        let changed = (next != _configuration)
        let prevLang = _configuration.general.language
        let prevPerf = _configuration.performance.mode
        let prevCustom = _configuration.customization
        _configuration = next
        if changed {
            persistLocked()
        }
        lock.unlock()

        if !changed { return }
        if next.general.language != prevLang {
            VesperLocalization.shared.setLanguage(next.general.language)
        }
        if next.customization != prevCustom {
            VesperCustomizationManager.shared.apply(next.customization)
        }
        if next.performance.mode != prevPerf {
            bridgeDelegate?.applyPerformanceMode(next.performance.mode)
        }
        NotificationCenter.default.post(name: .vesperSettingsDidChange, object: self)
    }

    /// Reset a single settings section back to defaults.
    public func resetSection(_ section: VesperSettingsSection) {
        update { config in
            config.resetSection(section)
        }
    }

    /// Reset all visual customizations back to stock Telegram UI.
    /// Account, sessions, messages, and security invariants remain untouched.
    public func restoreOriginalTelegramUI(
        iconCompletion: ((Result<VesperAppIcon, VesperIconError>) -> Void)? = nil
    ) {
        update { config in
            config.customization = .stockTelegramUI
        }
        VesperCustomizationManager.shared.restoreOriginalTelegramUI(iconCompletion: iconCompletion)
    }

    /// Export current configuration as pretty-printed JSON with ALL secret/auth fields stripped.
    public func exportSanitizedJSON() throws -> Data {
        lock.lock()
        let snapshot = _configuration
        lock.unlock()

        let raw = try encoder.encode(snapshot)
        let obj = try JSONSerialization.jsonObject(with: raw, options: [])
        let sanitized = VesperSettingsSanitizer.stripForbiddenFields(from: obj)
        return try JSONSerialization.data(withJSONObject: sanitized, options: [.prettyPrinted, .sortedKeys])
    }

    /// Import configuration from JSON data after stripping any secret/auth/session fields
    /// and validating schema version.
    @discardableResult
    public func importSanitizedJSON(_ data: Data) throws -> VesperConfigurationV1 {
        guard let rawObj = try? JSONSerialization.jsonObject(with: data, options: []),
              let dict = rawObj as? [String: Any] else {
            throw VesperSettingsStoreError.invalidJSON
        }
        if let version = dict["schemaVersion"] as? Int,
           version != VesperConfigurationV1.currentSchemaVersion {
            throw VesperSettingsStoreError.unsupportedSchemaVersion(version)
        }
        let sanitizedObj = VesperSettingsSanitizer.stripForbiddenFields(from: dict)
        let sanitizedData = try JSONSerialization.data(withJSONObject: sanitizedObj, options: [])
        guard var decoded = try? decoder.decode(VesperConfigurationV1.self, from: sanitizedData) else {
            throw VesperSettingsStoreError.invalidJSON
        }
        decoded.enforceSafetyClamps()

        lock.lock()
        _configuration = decoded
        persistLocked()
        lock.unlock()

        VesperLocalization.shared.setLanguage(decoded.general.language)
        VesperCustomizationManager.shared.apply(decoded.customization)
        bridgeDelegate?.applyPerformanceMode(decoded.performance.mode)
        NotificationCenter.default.post(name: .vesperSettingsDidChange, object: self)
        return decoded
    }
}

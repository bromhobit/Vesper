// SPDX-License-Identifier: GPL-2.0-or-later
// VesperRustCore — Safe, leak-free Swift bridge over RustCore C ABI v1 (`VesperFFI`).
//
// Zero WebKit imports. All Rust-allocated C strings are released via `vesper_string_free`
// (or `vesper_ffi_string_free`) inside `defer` blocks. Swift 6.3 strict-concurrency safe.

import Foundation
import UIKit
import VesperFFI

public enum VesperPolicyDecision: Int32, Sendable {
    case allow = 0
    case deny = 1
    case requireConfirmation = 2
    case openExternal = 3
    case copyOnly = 4

    public var localizedLabel: String {
        let isRu = VesperRustBridge.prefersRussian
        switch self {
        case .allow: return isRu ? "Разрешено" : "Allow"
        case .deny: return isRu ? "Заблокировано" : "Deny"
        case .requireConfirmation: return isRu ? "Подтверждение" : "Confirm"
        case .openExternal: return isRu ? "В FirefoxD" : "Open in FirefoxD"
        case .copyOnly: return isRu ? "Только копировать" : "Copy Only"
        }
    }
}

public enum VesperStrictnessLevel: Int32, CaseIterable, Sendable {
    case standard = 0
    case hardened = 1
    case lockdown = 2

    public static let defaultsKey = "vesper.pref.linkStrictness"

    public var localizedTitle: String {
        let isRu = VesperRustBridge.prefersRussian
        switch self {
        case .standard: return isRu ? "Обычный" : "Standard"
        case .hardened: return isRu ? "Усиленный" : "Hardened"
        case .lockdown: return isRu ? "Блокировка" : "Lockdown"
        }
    }
}

public enum VesperPerfModeOption: UInt32, CaseIterable, Sendable {
    case performance = 0
    case balanced = 1
    case batterySaver = 2
    case ultraLight = 3
    case thermalProtection = 4

    public static let defaultsKey = "vesper.pref.perfMode"

    public var localizedTitle: String {
        let isRu = VesperRustBridge.prefersRussian
        switch self {
        case .performance: return isRu ? "Максимум" : "Performance"
        case .balanced: return isRu ? "Баланс" : "Balanced"
        case .batterySaver: return isRu ? "Эко-режим" : "Battery Saver"
        case .ultraLight: return isRu ? "Ультра-лёгкий" : "Ultra Light"
        case .thermalProtection: return isRu ? "Анти-перегрев" : "Thermal Guard"
        }
    }
}

public struct VesperURLEvaluation: Sendable {
    public let decision: VesperPolicyDecision
    public let flags: UInt32
    public let normalizedDomain: String
    public let normalizedScheme: String
    public let reason: String

    public var isRiskIndicator: Bool {
        return (self.flags & UInt32(VESPER_SEC_FLAG_RISK_INDICATOR)) != 0
    }
}

public enum VesperRustBridge {
    private static let sharedLock = NSLock()
    private static nonisolated(unsafe) var sharedRuntime: OpaquePointer?

    public static var prefersRussian: Bool {
        guard let first = Locale.preferredLanguages.first?.lowercased() else {
            return true
        }
        return first.hasPrefix("ru")
    }

    private static func withRuntime<T>(_ body: (OpaquePointer) -> T) -> T? {
        sharedLock.lock()
        let ptr: OpaquePointer?
        if let existing = sharedRuntime {
            ptr = existing
        } else {
            let created = vesper_runtime_create(128 * 1024 * 1024)
            sharedRuntime = created
            ptr = created
        }
        sharedLock.unlock()
        guard let runtime = ptr else {
            return nil
        }
        return body(runtime)
    }

    private static func takeOwnedString(_ cString: UnsafeMutablePointer<CChar>?) -> String? {
        guard let ptr = cString else {
            return nil
        }
        defer { vesper_string_free(ptr) }
        return String(cString: ptr)
    }

    public static var abiVersion: UInt32 {
        return vesper_abi_version()
    }

    public static let prefOpenLinksInFirefoxDKey = "vesper.pref.openLinksInFirefoxD"

    public static var openLinksInFirefoxD: Bool {
        return UserDefaults.standard.object(forKey: self.prefOpenLinksInFirefoxDKey) as? Bool ?? true
    }

    public static var versionString: String {
        guard let ptr = vesper_ffi_version_string() else {
            return "unknown"
        }
        return String(cString: ptr)
    }

    public static var riskDomainCount: Int {
        return Int(vesper_security_risk_domain_count())
    }

    public static func runSelfTest() -> Bool {
        return vesper_ffi_self_test() == 0
    }

    public static func coreInfoJSON() -> String? {
        return self.takeOwnedString(vesper_core_info_json())
    }

    public static func coreInfoDictionary() -> [String: Any]? {
        guard let json = self.coreInfoJSON(), let data = json.data(using: .utf8) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public static func perfBudgetJSON(mode: VesperPerfModeOption, thermalState: UInt8) -> String? {
        return self.takeOwnedString(vesper_perf_budget_json(mode.rawValue, thermalState))
    }

    public static func perfBudgetDictionary(mode: VesperPerfModeOption, thermalState: UInt8) -> [String: Any]? {
        guard let json = self.perfBudgetJSON(mode: mode, thermalState: thermalState),
              let data = json.data(using: .utf8) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public static func runLiveBenchmarkJSON() -> String? {
        return self.takeOwnedString(vesper_trigram_bench_json())
    }

    public static func inspectMediaJSON(data: Data) -> String? {
        return data.withUnsafeBytes { rawBuf -> String? in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                return nil
            }
            return self.takeOwnedString(vesper_media_inspect_json(base, rawBuf.count))
        }
    }

    public static func evaluateURL(
        _ urlString: String,
        userGesture: Bool = true,
        noWebKitMode: Bool = true,
        firefoxDAvailable: Bool = false,
        redirectDepth: UInt32 = 0
    ) -> VesperURLEvaluation {
        let result = self.withRuntime { runtime -> VesperURLEvaluation in
            var rawResult = vesper_link_result_t()
            let rc = urlString.withCString { cURL -> Int32 in
                var req = vesper_link_request_t(
                    url: cURL,
                    user_gesture: userGesture ? 1 : 0,
                    no_webkit_mode: noWebKitMode ? 1 : 0,
                    firefox_d_available: firefoxDAvailable ? 1 : 0,
                    redirect_depth: redirectDepth
                )
                return vesper_security_evaluate_link(runtime, &req, &rawResult)
            }
            guard rc == 0 else {
                return VesperURLEvaluation(
                    decision: .deny,
                    flags: 0,
                    normalizedDomain: "",
                    normalizedScheme: "",
                    reason: self.prefersRussian ? "Ошибка проверки (fail-closed)" : "FFI check failed closed"
                )
            }
            let domain = withUnsafePointer(to: &rawResult.normalized_domain) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(VESPER_MAX_DOMAIN_LEN)) {
                    String(cString: $0)
                }
            }
            let scheme = withUnsafePointer(to: &rawResult.normalized_scheme) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(VESPER_MAX_SCHEME_LEN)) {
                    String(cString: $0)
                }
            }
            let reason = withUnsafePointer(to: &rawResult.reason) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(VESPER_MAX_REASON_LEN)) {
                    String(cString: $0)
                }
            }
            let mapped = VesperPolicyDecision(rawValue: Int32(rawResult.decision.rawValue)) ?? .deny
            return VesperURLEvaluation(
                decision: mapped,
                flags: rawResult.flags,
                normalizedDomain: domain,
                normalizedScheme: scheme,
                reason: reason
            )
        }
        return result ?? VesperURLEvaluation(
            decision: .deny,
            flags: 0,
            normalizedDomain: "",
            normalizedScheme: "",
            reason: self.prefersRussian ? "Среда RustCore недоступна" : "RustCore runtime unavailable"
        )
    }

    public static func activePerfMode() -> VesperPerfModeOption {
        guard let raw = UserDefaults.standard.object(forKey: VesperPerfModeOption.defaultsKey) as? Int,
              raw >= 0,
              let mode = VesperPerfModeOption(rawValue: UInt32(raw)) else {
            return .balanced
        }
        return mode
    }

    public static func setActivePerfMode(_ mode: VesperPerfModeOption) {
        UserDefaults.standard.set(Int(mode.rawValue), forKey: VesperPerfModeOption.defaultsKey)
        _ = self.withRuntime { runtime in
            vesper_perf_set_mode(runtime, vesper_perf_mode_t(rawValue: mode.rawValue))
        }
    }

    public static func activeStrictness() -> VesperStrictnessLevel {
        guard let raw = UserDefaults.standard.object(forKey: VesperStrictnessLevel.defaultsKey) as? Int,
              let level = VesperStrictnessLevel(rawValue: Int32(raw)) else {
            return .hardened
        }
        return level
    }

    public static func setActiveStrictness(_ level: VesperStrictnessLevel) {
        UserDefaults.standard.set(Int(level.rawValue), forKey: VesperStrictnessLevel.defaultsKey)
    }

    public static func isFirefoxDInstalled() -> Bool {
        guard Thread.isMainThread else {
            return false
        }
        return MainActor.assumeIsolated {
            if let primary = URL(string: "firefoxd://"), UIApplication.shared.canOpenURL(primary) {
                return true
            }
            if let alias = URL(string: "firefox://"), UIApplication.shared.canOpenURL(alias) {
                return true
            }
            return false
        }
    }

    public static func preferredFirefoxDHandoffURL(for targetURL: URL) -> URL? {
        guard Thread.isMainThread,
              let scheme = targetURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = targetURL.host,
              !host.isEmpty else {
            return nil
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = targetURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return MainActor.assumeIsolated {
            if let probe = URL(string: "firefoxd://"), UIApplication.shared.canOpenURL(probe) {
                return URL(string: "firefoxd://open-url?url=\(encoded)")
            }
            if let probe = URL(string: "firefox://"), UIApplication.shared.canOpenURL(probe) {
                return URL(string: "firefox://open-url?url=\(encoded)")
            }
            return nil
        }
    }
}

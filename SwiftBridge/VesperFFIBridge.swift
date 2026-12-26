// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper SwiftBridge — Idiomatic Swift wrapper over `RustCore/vesper-ffi/include/vesper_ffi.h`.
// NOTE: `swiftc` is absent on Linux x86_64; compile-verified via Bazel/Xcode on macOS CI.

import Foundation
import VesperFFIC

public enum VesperDecision: UInt32, Sendable {
    case allow = 0
    case deny = 1
    case requireConfirmation = 2
    case openExternal = 3
    case copyOnly = 4
}

public enum VesperPerformanceMode: UInt32, CaseIterable, Sendable {
    case performance = 0
    case balanced = 1
    case batterySaver = 2
    case ultraLight = 3
    case thermalProtection = 4
}

public enum VesperExportFormat: UInt32, Sendable {
    case html = 0
    case json = 1
    case txt = 2
    case pdf = 3
}

public struct VesperLinkEvaluationResult: Sendable {
    public let decision: VesperDecision
    public let flags: UInt32
    public let normalizedDomain: String
    public let normalizedScheme: String
    public let reason: String
}

public final class VesperFFIRuntime {
    private let handle: OpaquePointer

    public init?(cacheMaxBytes: UInt64 = 128 * 1024 * 1024) {
        guard let ptr = vesper_runtime_create(cacheMaxBytes) else {
            return nil
        }
        self.handle = ptr
    }

    deinit {
        vesper_runtime_destroy(handle)
    }

    public static var abiVersion: UInt32 {
        vesper_ffi_abi_version()
    }

    public static func runSelfTest() -> Bool {
        vesper_ffi_self_test() == 0
    }

    public static var preliminaryRiskDomainCount: Int {
        Int(vesper_security_risk_domain_count())
    }

    public static func isRiskDomain(_ domain: String) -> Bool {
        domain.withCString { vesper_security_is_risk_domain($0) != 0 }
    }

    public func evaluateLink(
        url: String,
        userGesture: Bool,
        noWebKitMode: Bool,
        firefoxDAvailable: Bool,
        redirectDepth: UInt32 = 0
    ) -> VesperLinkEvaluationResult {
        var result = vesper_link_result_t()
        let rc = url.withCString { cURL -> Int32 in
            var req = vesper_link_request_t(
                url: cURL,
                user_gesture: userGesture ? 1 : 0,
                no_webkit_mode: noWebKitMode ? 1 : 0,
                firefox_d_available: firefoxDAvailable ? 1 : 0,
                redirect_depth: redirectDepth
            )
            return vesper_security_evaluate_link(handle, &req, &result)
        }
        guard rc == 0 else {
            return VesperLinkEvaluationResult(
                decision: .deny,
                flags: 0,
                normalizedDomain: "",
                normalizedScheme: "",
                reason: "FFI evaluation failed closed"
            )
        }
        let domain = withUnsafePointer(to: &result.normalized_domain) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(VESPER_MAX_DOMAIN_LEN)) {
                String(cString: $0)
            }
        }
        let scheme = withUnsafePointer(to: &result.normalized_scheme) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(VESPER_MAX_SCHEME_LEN)) {
                String(cString: $0)
            }
        }
        let reason = withUnsafePointer(to: &result.reason) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(VESPER_MAX_REASON_LEN)) {
                String(cString: $0)
            }
        }
        return VesperLinkEvaluationResult(
            decision: VesperDecision(rawValue: result.decision.rawValue) ?? .deny,
            flags: result.flags,
            normalizedDomain: domain,
            normalizedScheme: scheme,
            reason: reason
        )
    }

    public func redactSecrets(_ input: String) -> String {
        guard let ptr = input.withCString({ vesper_security_redact_secrets(handle, $0) }) else {
            return "[REDACTED]"
        }
        defer { vesper_ffi_string_free(ptr) }
        return String(cString: ptr)
    }

    public func setPerformanceMode(_ mode: VesperPerformanceMode) {
        _ = vesper_perf_set_mode(handle, vesper_perf_mode_t(rawValue: mode.rawValue))
    }

    public func activePerformanceMode() -> VesperPerformanceMode {
        let raw = vesper_perf_get_mode(handle).rawValue
        return VesperPerformanceMode(rawValue: raw) ?? .balanced
    }

    public func diagnosticsSnapshot() -> vesper_diagnostics_snapshot_t? {
        var snap = vesper_diagnostics_snapshot_t()
        return vesper_diagnostics_get_snapshot(handle, &snap) == 0 ? snap : nil
    }
}

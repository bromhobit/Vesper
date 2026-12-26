// SPDX-License-Identifier: MIT
// VESPER — Swift Wrapper for SecurityCenter, FirefoxD Launcher & WebKitShield Bridge.
// Prepared for macOS/Xcode/Bazel compilation (swiftc is absent on this Linux host).

import Foundation

public struct VesperSecurityCenterSwiftBridge {
    public static let riskIndicatorCount = 17
    public static let firefoxDBundleID = "org.firefoxd.ios.gecko"
    public static let legacyFirefoxDBundleID = "org.neonbrowser.ios.gecko"
    public static let firefoxDPrimaryScheme = "firefoxd"
    public static let firefoxDAliasScheme = "firefox"

    public static func buildFirefoxDHandoffURL(target: String, useAlias: Bool = false) -> URL? {
        guard !target.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = target.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        let scheme = useAlias ? firefoxDAliasScheme : firefoxDPrimaryScheme
        return URL(string: "\(scheme)://open-url?url=\(encoded)")
    }
}

/*
 * VESPER — Independent Telegram iOS Client
 * Customization: Alternate App Icon Switcher
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 * Maps directly to Resources/AlternateIcons.plist & Assets.xcassets/*.appiconset.
 */

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Original Vesper app icon variants (ZERO Telegram logos).
public enum VesperAppIcon: String, Codable, CaseIterable, Equatable, Sendable {
    case primary = "AppIcon"
    case dark = "VesperDark"
    case amoled = "VesperAMOLED"
    case minimal = "VesperMinimal"

    /// Value passed to `UIApplication.setAlternateIconName(_:)`.
    public var alternateIconName: String? {
        switch self {
        case .primary: return nil
        case .dark, .amoled, .minimal: return rawValue
        }
    }

    public var localizationKey: String {
        switch self {
        case .primary: return "vesper.appearance.icon.primary"
        case .dark:    return "vesper.appearance.icon.dark"
        case .amoled:  return "vesper.appearance.icon.amoled"
        case .minimal: return "vesper.appearance.icon.minimal"
        }
    }
}

public enum VesperIconError: Error, LocalizedError {
    case notSupported
    case platformUnavailable
    case systemError(String)

    public var errorDescription: String? {
        switch self {
        case .notSupported:
            return "Alternate app icons are not supported on this device."
        case .platformUnavailable:
            return "UIKit is unavailable in this environment."
        case .systemError(let msg):
            return msg
        }
    }
}

/// Safe wrapper over `UIApplication.shared.setAlternateIconName`.
public final class VesperIconManager {
    public static let shared = VesperIconManager()
    private init() {}

    public var currentIcon: VesperAppIcon {
#if canImport(UIKit)
        let activeName = UIApplication.shared.alternateIconName
        if let activeName = activeName, let match = VesperAppIcon(rawValue: activeName) {
            return match
        }
        return .primary
#else
        return .primary
#endif
    }

    public var supportsAlternateIcons: Bool {
#if canImport(UIKit)
        return UIApplication.shared.supportsAlternateIcons
#else
        return false
#endif
    }

    public func setIcon(_ icon: VesperAppIcon, completion: @escaping (Result<VesperAppIcon, VesperIconError>) -> Void) {
#if canImport(UIKit)
        DispatchQueue.main.async {
            guard UIApplication.shared.supportsAlternateIcons else {
                completion(.failure(.notSupported))
                return
            }
            if UIApplication.shared.alternateIconName == icon.alternateIconName {
                completion(.success(icon))
                return
            }
            UIApplication.shared.setAlternateIconName(icon.alternateIconName) { error in
                if let error = error {
                    completion(.failure(.systemError(error.localizedDescription)))
                } else {
                    completion(.success(icon))
                }
            }
        }
#else
        completion(.failure(.platformUnavailable))
#endif
    }
}

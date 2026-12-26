/*
 * VESPER — Independent Telegram iOS Client
 * VesperCore: Localization Lookup (ru / en parity)
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 * Loads strings from Resources/{ru,en}.lproj/Vesper.strings.
 */

import Foundation

public enum VesperLanguagePreference: String, Codable, CaseIterable, Equatable, Sendable {
    case system = "system"
    case russian = "ru"
    case english = "en"

    public var localizationKey: String {
        return "vesper.general.language.\(rawValue)"
    }
}

public final class VesperLocalization {
    public static let shared = VesperLocalization()
    private static let tableName = "Vesper"

    private let lock = NSLock()
    private var preferredLanguage: VesperLanguagePreference = .system
    private var hostBundle: Bundle = .main

    private init() {}

    public func configure(bundle: Bundle = .main, language: VesperLanguagePreference) {
        lock.lock()
        hostBundle = bundle
        preferredLanguage = language
        lock.unlock()
    }

    public func setLanguage(_ language: VesperLanguagePreference) {
        lock.lock()
        preferredLanguage = language
        lock.unlock()
    }

    public var currentLanguageCode: String {
        lock.lock()
        let pref = preferredLanguage
        lock.unlock()
        switch pref {
        case .russian: return "ru"
        case .english: return "en"
        case .system:
            let first = Locale.preferredLanguages.first ?? "en"
            return first.lowercased().hasPrefix("ru") ? "ru" : "en"
        }
    }

    public func string(_ key: String) -> String {
        lock.lock()
        let bundle = hostBundle
        lock.unlock()
        let code = currentLanguageCode
        if let path = bundle.path(forResource: code, ofType: "lproj"),
           let locBundle = Bundle(path: path) {
            let value = locBundle.localizedString(forKey: key, value: nil, table: Self.tableName)
            if value != key {
                return value
            }
        }
        if code != "en",
           let enPath = bundle.path(forResource: "en", ofType: "lproj"),
           let enBundle = Bundle(path: enPath) {
            let fallback = enBundle.localizedString(forKey: key, value: nil, table: Self.tableName)
            if fallback != key {
                return fallback
            }
        }
        return bundle.localizedString(forKey: key, value: key, table: Self.tableName)
    }

    public func format(_ key: String, _ arguments: CVarArg...) -> String {
        let template = string(key)
        return String(format: template, arguments: arguments)
    }
}

/// Convenience shorthand matching Vesper.strings keys.
public func vesperL(_ key: String) -> String {
    return VesperLocalization.shared.string(key)
}

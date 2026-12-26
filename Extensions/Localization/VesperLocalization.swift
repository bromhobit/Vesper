// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Localization — Safe Lookup Helper (RU primary, EN fallback)

import Foundation

public enum VesperL10n {
    private static let bundle: Bundle = {
        return Bundle.main
    }()

    public static func string(_ key: String, fallback: String? = nil) -> String {
        let localized = NSLocalizedString(key, tableName: "Localizable", bundle: bundle, value: fallback ?? key, comment: "")
        return localized
    }

    public static func format(_ key: String, _ args: CVarArg...) -> String {
        let fmt = string(key)
        return String(format: fmt, arguments: args)
    }

    public static var isRussianPreferred: Bool {
        guard let preferred = Locale.preferredLanguages.first?.lowercased() else {
            return true
        }
        return preferred.hasPrefix("ru")
    }
}

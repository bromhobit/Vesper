// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Themes — Built-in Palettes, Import/Export JSON, Zero-Secret Validation

import UIKit

public enum VesperThemeKind: String, Codable, CaseIterable {
    case light = "light"
    case dark = "dark"
    case amoledBlack = "amoled_black"
    case nocturneBlue = "nocturne_blue"
    case graphiteMinimal = "graphite_minimal"
    case custom = "custom"

    public var isDark: Bool {
        switch self {
        case .light: return false
        case .dark, .amoledBlack, .nocturneBlue, .graphiteMinimal: return true
        case .custom: return true
        }
    }

    public var localizationKey: String {
        switch self {
        case .light: return "vesper.theme.light"
        case .dark: return "vesper.theme.dark"
        case .amoledBlack: return "vesper.theme.amoled_black"
        case .nocturneBlue: return "vesper.theme.nocturne_blue"
        case .graphiteMinimal: return "vesper.theme.graphite_minimal"
        case .custom: return "vesper.theme.custom"
        }
    }
}

public enum VesperThemeFontFamily: String, Codable, CaseIterable {
    case system = "system"
    case rounded = "rounded"
    case monospaced = "monospaced"
}

public struct VesperThemeDefinition: Codable, Equatable {
    public var schemaVersion: Int
    public var id: String
    public var kind: VesperThemeKind
    public var displayName: String
    public var isDark: Bool

    // Hex sRGB strings (#RRGGBB) — strictly color tokens only, never secrets or URLs.
    public var backgroundHex: String
    public var backgroundElevatedHex: String
    public var surfaceHex: String
    public var surfaceSecondaryHex: String
    public var hairlineHex: String
    public var textPrimaryHex: String
    public var textSecondaryHex: String
    public var textTertiaryHex: String
    public var accentHex: String
    public var outgoingBubbleHex: String
    public var incomingBubbleHex: String
    public var outgoingTextHex: String
    public var incomingTextHex: String
    public var statusPositiveHex: String
    public var statusWarningHex: String
    public var statusDangerHex: String

    // Typography & surface preferences
    public var fontFamily: VesperThemeFontFamily
    public var fontScale: Double
    public var compactMode: Bool
    public var allowBlurEffects: Bool
    public var cornerRadiusScale: Double

    public static let currentSchemaVersion = 1

    public init(schemaVersion: Int = VesperThemeDefinition.currentSchemaVersion,
                id: String,
                kind: VesperThemeKind,
                displayName: String,
                isDark: Bool,
                backgroundHex: String,
                backgroundElevatedHex: String,
                surfaceHex: String,
                surfaceSecondaryHex: String,
                hairlineHex: String,
                textPrimaryHex: String,
                textSecondaryHex: String,
                textTertiaryHex: String,
                accentHex: String,
                outgoingBubbleHex: String,
                incomingBubbleHex: String,
                outgoingTextHex: String,
                incomingTextHex: String,
                statusPositiveHex: String,
                statusWarningHex: String,
                statusDangerHex: String,
                fontFamily: VesperThemeFontFamily = .system,
                fontScale: Double = 1.0,
                compactMode: Bool = false,
                allowBlurEffects: Bool = true,
                cornerRadiusScale: Double = 1.0) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.isDark = isDark
        self.backgroundHex = backgroundHex
        self.backgroundElevatedHex = backgroundElevatedHex
        self.surfaceHex = surfaceHex
        self.surfaceSecondaryHex = surfaceSecondaryHex
        self.hairlineHex = hairlineHex
        self.textPrimaryHex = textPrimaryHex
        self.textSecondaryHex = textSecondaryHex
        self.textTertiaryHex = textTertiaryHex
        self.accentHex = accentHex
        self.outgoingBubbleHex = outgoingBubbleHex
        self.incomingBubbleHex = incomingBubbleHex
        self.outgoingTextHex = outgoingTextHex
        self.incomingTextHex = incomingTextHex
        self.statusPositiveHex = statusPositiveHex
        self.statusWarningHex = statusWarningHex
        self.statusDangerHex = statusDangerHex
        self.fontFamily = fontFamily
        self.fontScale = fontScale
        self.compactMode = compactMode
        self.allowBlurEffects = allowBlurEffects
        self.cornerRadiusScale = cornerRadiusScale
    }

    public func colorTokens() -> VesperColorTokens {
        func c(_ hex: String, fallback: UIColor) -> UIColor {
            return VesperHexColor.color(from: hex) ?? fallback
        }
        return VesperColorTokens(
            background: c(backgroundHex, fallback: isDark ? .black : .white),
            backgroundElevated: c(backgroundElevatedHex, fallback: isDark ? .black : .white),
            surface: c(surfaceHex, fallback: isDark ? .darkGray : .white),
            surfaceSecondary: c(surfaceSecondaryHex, fallback: isDark ? .darkGray : .lightGray),
            hairline: c(hairlineHex, fallback: .separator),
            textPrimary: c(textPrimaryHex, fallback: isDark ? .white : .black),
            textSecondary: c(textSecondaryHex, fallback: .secondaryLabel),
            textTertiary: c(textTertiaryHex, fallback: .tertiaryLabel),
            accent: c(accentHex, fallback: .systemBlue),
            accentMuted: c(accentHex, fallback: .systemBlue).withAlphaComponent(0.16),
            outgoingBubble: c(outgoingBubbleHex, fallback: .systemBlue),
            incomingBubble: c(incomingBubbleHex, fallback: isDark ? .darkGray : .white),
            outgoingText: c(outgoingTextHex, fallback: .white),
            incomingText: c(incomingTextHex, fallback: isDark ? .white : .black),
            statusPositive: c(statusPositiveHex, fallback: .systemGreen),
            statusWarning: c(statusWarningHex, fallback: .systemOrange),
            statusDanger: c(statusDangerHex, fallback: .systemRed),
            overlayScrim: UIColor.black.withAlphaComponent(isDark ? 0.62 : 0.36)
        )
    }

    public func buildDesignSystem(screenScale: CGFloat = 3.0,
                                  reduceMotion: Bool = false,
                                  thermalThrottled: Bool = false) -> VesperDesignSystem {
        let colors = colorTokens()
        let typography = VesperTypographyTokens.dynamic(
            scaleFactor: CGFloat(max(0.8, min(1.8, fontScale))),
            compactMode: compactMode
        )
        let spacing = compactMode
            ? VesperSpacingTokens.compact(screenScale: screenScale)
            : VesperSpacingTokens.standard(screenScale: screenScale)
        let motion = VesperMotionTokens.forSettings(
            reduceMotion: reduceMotion,
            allowBlur: allowBlurEffects,
            thermalThrottled: thermalThrottled
        )
        return VesperDesignSystem(
            colors: colors,
            typography: typography,
            spacing: spacing,
            motion: motion
        )
    }
}

public enum VesperHexColor {
    public static func isValidHex(_ hex: String) -> Bool {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count == 7, cleaned.hasPrefix("#") else { return false }
        return cleaned.dropFirst().allSatisfy { ch in
            ("0"..."9").contains(ch) || ("a"..."f").contains(ch) || ("A"..."F").contains(ch)
        }
    }

    public static func color(from hex: String) -> UIColor? {
        guard isValidHex(hex) else { return nil }
        let scanner = Scanner(string: String(hex.dropFirst()))
        var rgb: UInt64 = 0
        guard scanner.scanHexInt64(&rgb) else { return nil }
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}

public enum VesperThemeError: Error, Equatable {
    case invalidJSON
    case unsupportedSchemaVersion(Int)
    case invalidColorHex(field: String, value: String)
    case invalidFontScale(Double)
    case emptyIdentifier
    case unknownPreset
    case oversizedPayload(Int)
}

public final class VesperThemeCatalog {
    public static let maxImportBytes = 64 * 1024

    public static let light = VesperThemeDefinition(
        id: "vesper.light",
        kind: .light,
        displayName: "Light",
        isDark: false,
        backgroundHex: "#F7F8FA",
        backgroundElevatedHex: "#FFFFFF",
        surfaceHex: "#FFFFFF",
        surfaceSecondaryHex: "#EFF2F6",
        hairlineHex: "#D8DEE6",
        textPrimaryHex: "#12161D",
        textSecondaryHex: "#4A5362",
        textTertiaryHex: "#687282",
        accentHex: "#2B59D6",
        outgoingBubbleHex: "#2B59D6",
        incomingBubbleHex: "#FFFFFF",
        outgoingTextHex: "#FFFFFF",
        incomingTextHex: "#12161D",
        statusPositiveHex: "#16794F",
        statusWarningHex: "#9A6000",
        statusDangerHex: "#B91C1C"
    )

    public static let dark = VesperThemeDefinition(
        id: "vesper.dark",
        kind: .dark,
        displayName: "Dark",
        isDark: true,
        backgroundHex: "#0F1217",
        backgroundElevatedHex: "#161A21",
        surfaceHex: "#181D25",
        surfaceSecondaryHex: "#202731",
        hairlineHex: "#2E3643",
        textPrimaryHex: "#EEF1F6",
        textSecondaryHex: "#A7B0BE",
        textTertiaryHex: "#8690A0",
        accentHex: "#7098FF",
        outgoingBubbleHex: "#2648A8",
        incomingBubbleHex: "#1C222C",
        outgoingTextHex: "#F5F7FC",
        incomingTextHex: "#EEF1F6",
        statusPositiveHex: "#4AD295",
        statusWarningHex: "#F5B841",
        statusDangerHex: "#FF726E"
    )

    public static let amoledBlack = VesperThemeDefinition(
        id: "vesper.amoled_black",
        kind: .amoledBlack,
        displayName: "AMOLED Black",
        isDark: true,
        backgroundHex: "#000000",
        backgroundElevatedHex: "#0A0C10",
        surfaceHex: "#0E1014",
        surfaceSecondaryHex: "#181C22",
        hairlineHex: "#262B34",
        textPrimaryHex: "#F2F4F8",
        textSecondaryHex: "#AAB2BE",
        textTertiaryHex: "#8A92A0",
        accentHex: "#78A0FF",
        outgoingBubbleHex: "#224096",
        incomingBubbleHex: "#16191F",
        outgoingTextHex: "#F8FAFF",
        incomingTextHex: "#F2F4F8",
        statusPositiveHex: "#4AD898",
        statusWarningHex: "#F7BE4A",
        statusDangerHex: "#FF7672"
    )

    public static let nocturneBlue = VesperThemeDefinition(
        id: "vesper.nocturne_blue",
        kind: .nocturneBlue,
        displayName: "Nocturne Blue",
        isDark: true,
        backgroundHex: "#0B1220",
        backgroundElevatedHex: "#101A2E",
        surfaceHex: "#142036",
        surfaceSecondaryHex: "#1C2B46",
        hairlineHex: "#2C3E5C",
        textPrimaryHex: "#EBF2FC",
        textSecondaryHex: "#A5B6D0",
        textTertiaryHex: "#889AB6",
        accentHex: "#68AEFF",
        outgoingBubbleHex: "#2456A4",
        incomingBubbleHex: "#182640",
        outgoingTextHex: "#F6FAFF",
        incomingTextHex: "#EBF2FC",
        statusPositiveHex: "#4ED6A2",
        statusWarningHex: "#F5C052",
        statusDangerHex: "#FF7878"
    )

    public static let graphiteMinimal = VesperThemeDefinition(
        id: "vesper.graphite_minimal",
        kind: .graphiteMinimal,
        displayName: "Graphite Minimal",
        isDark: true,
        backgroundHex: "#161618",
        backgroundElevatedHex: "#1E1E21",
        surfaceHex: "#222225",
        surfaceSecondaryHex: "#2E2E32",
        hairlineHex: "#3E3E44",
        textPrimaryHex: "#F0F0F2",
        textSecondaryHex: "#B4B4BA",
        textTertiaryHex: "#98989E",
        accentHex: "#82A4F2",
        outgoingBubbleHex: "#3A4E80",
        incomingBubbleHex: "#2A2A2E",
        outgoingTextHex: "#F8F8FA",
        incomingTextHex: "#F0F0F2",
        statusPositiveHex: "#5AD49A",
        statusWarningHex: "#F2C05C",
        statusDangerHex: "#FF7E7A"
    )

    public static var builtInThemes: [VesperThemeDefinition] {
        return [light, dark, amoledBlack, nocturneBlue, graphiteMinimal]
    }

    public static func preset(for kind: VesperThemeKind) throws -> VesperThemeDefinition {
        switch kind {
        case .light: return light
        case .dark: return dark
        case .amoledBlack: return amoledBlack
        case .nocturneBlue: return nocturneBlue
        case .graphiteMinimal: return graphiteMinimal
        case .custom: throw VesperThemeError.unknownPreset
        }
    }

    public static func validate(_ theme: VesperThemeDefinition) throws {
        guard theme.schemaVersion == VesperThemeDefinition.currentSchemaVersion else {
            throw VesperThemeError.unsupportedSchemaVersion(theme.schemaVersion)
        }
        guard !theme.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VesperThemeError.emptyIdentifier
        }
        let hexFields: [(String, String)] = [
            ("backgroundHex", theme.backgroundHex),
            ("backgroundElevatedHex", theme.backgroundElevatedHex),
            ("surfaceHex", theme.surfaceHex),
            ("surfaceSecondaryHex", theme.surfaceSecondaryHex),
            ("hairlineHex", theme.hairlineHex),
            ("textPrimaryHex", theme.textPrimaryHex),
            ("textSecondaryHex", theme.textSecondaryHex),
            ("textTertiaryHex", theme.textTertiaryHex),
            ("accentHex", theme.accentHex),
            ("outgoingBubbleHex", theme.outgoingBubbleHex),
            ("incomingBubbleHex", theme.incomingBubbleHex),
            ("outgoingTextHex", theme.outgoingTextHex),
            ("incomingTextHex", theme.incomingTextHex),
            ("statusPositiveHex", theme.statusPositiveHex),
            ("statusWarningHex", theme.statusWarningHex),
            ("statusDangerHex", theme.statusDangerHex),
        ]
        for (name, value) in hexFields {
            guard VesperHexColor.isValidHex(value) else {
                throw VesperThemeError.invalidColorHex(field: name, value: value)
            }
        }
        guard theme.fontScale.isFinite && theme.fontScale >= 0.8 && theme.fontScale <= 1.8 else {
            throw VesperThemeError.invalidFontScale(theme.fontScale)
        }
    }

    public static func exportJSON(_ theme: VesperThemeDefinition) throws -> Data {
        try validate(theme)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(theme)
    }

    public static func importJSON(_ data: Data) throws -> VesperThemeDefinition {
        guard data.count <= maxImportBytes else {
            throw VesperThemeError.oversizedPayload(data.count)
        }
        let decoder = JSONDecoder()
        guard var decoded = try? decoder.decode(VesperThemeDefinition.self, from: data) else {
            throw VesperThemeError.invalidJSON
        }
        // Normalize imported custom IDs safely (strip whitespace/newlines).
        decoded.id = decoded.id.trimmingCharacters(in: .whitespacesAndNewlines)
        decoded.displayName = decoded.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        try validate(decoded)
        return decoded
    }
}

public final class VesperThemeManager {
    public static let shared = VesperThemeManager()

    private let defaults: UserDefaults
    private let activeThemeKey = "vesper.theme.activeKind"
    private let customThemeDataKey = "vesper.theme.customJSON"

    public private(set) var activeTheme: VesperThemeDefinition
    private var listeners: [(VesperThemeDefinition) -> Void] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: activeThemeKey),
           let kind = VesperThemeKind(rawValue: raw) {
            if kind == .custom,
               let data = defaults.data(forKey: customThemeDataKey),
               let custom = try? VesperThemeCatalog.importJSON(data) {
                self.activeTheme = custom
            } else if let preset = try? VesperThemeCatalog.preset(for: kind) {
                self.activeTheme = preset
            } else {
                self.activeTheme = VesperThemeCatalog.amoledBlack
            }
        } else {
            self.activeTheme = VesperThemeCatalog.amoledBlack
        }
    }

    public func observe(_ handler: @escaping (VesperThemeDefinition) -> Void) {
        listeners.append(handler)
    }

    public func applyPreset(_ kind: VesperThemeKind) throws {
        let preset = try VesperThemeCatalog.preset(for: kind)
        activeTheme = preset
        defaults.set(kind.rawValue, forKey: activeThemeKey)
        notifyListeners()
    }

    public func applyCustomThemeJSON(_ data: Data) throws {
        let parsed = try VesperThemeCatalog.importJSON(data)
        let normalized = try VesperThemeCatalog.exportJSON(parsed)
        activeTheme = parsed
        defaults.set(VesperThemeKind.custom.rawValue, forKey: activeThemeKey)
        defaults.set(normalized, forKey: customThemeDataKey)
        notifyListeners()
    }

    public func resetToDefault() {
        activeTheme = VesperThemeCatalog.amoledBlack
        defaults.removeObject(forKey: activeThemeKey)
        defaults.removeObject(forKey: customThemeDataKey)
        notifyListeners()
    }

    private func notifyListeners() {
        let current = activeTheme
        for handler in listeners {
            handler(current)
        }
    }
}

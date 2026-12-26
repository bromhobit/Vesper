/*
 * VESPER — Independent Telegram iOS Client
 * Customization: Themes, True AMOLED, Colors & Visual Tokens
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 * Zero WebKit dependencies. Never modifies Telegram MTProto or auth state.
 */

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Named theme presets supported by Vesper.
public enum VesperThemePreset: String, Codable, CaseIterable, Equatable, Sendable {
    case stockTelegram = "stock"
    case twilightDark = "twilight_dark"
    case amoled = "amoled"
    case graphite = "graphite"
    case daylight = "daylight"

    public var localizationKey: String {
        switch self {
        case .stockTelegram: return "vesper.appearance.theme.stock"
        case .twilightDark:  return "vesper.appearance.theme.twilight_dark"
        case .amoled:        return "vesper.appearance.theme.amoled"
        case .graphite:      return "vesper.appearance.theme.graphite"
        case .daylight:      return "vesper.appearance.theme.daylight"
        }
    }

    public var isDark: Bool {
        switch self {
        case .daylight, .stockTelegram: return false
        case .twilightDark, .amoled, .graphite: return true
        }
    }

    public var isTrueAMOLED: Bool {
        return self == .amoled
    }
}

/// Platform-independent ARGB/RGB color token (0xRRGGBB).
public struct VesperHexColor: Codable, Equatable, Hashable, Sendable {
    public let hex: String

    public init(_ rawHex: String) {
        let trimmed = rawHex.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        if stripped.count == 6, UInt32(stripped, radix: 16) != nil {
            self.hex = "#" + stripped.uppercased()
        } else {
            self.hex = "#F4B86E"
        }
    }

    public var rgbValue: UInt32 {
        let stripped = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        return UInt32(stripped, radix: 16) ?? 0xF4B86E
    }

    public var redComponent: Double { Double((rgbValue >> 16) & 0xFF) / 255.0 }
    public var greenComponent: Double { Double((rgbValue >> 8) & 0xFF) / 255.0 }
    public var blueComponent: Double { Double(rgbValue & 0xFF) / 255.0 }

#if canImport(UIKit)
    public var uiColor: UIColor {
        return UIColor(
            red: CGFloat(redComponent),
            green: CGFloat(greenComponent),
            blue: CGFloat(blueComponent),
            alpha: 1.0
        )
    }
#endif
}

/// Resolved palette applied by TelegramUI / Display presentation adapters.
public struct VesperThemePalette: Equatable, Sendable {
    public let preset: VesperThemePreset
    public let background: VesperHexColor
    public let surface: VesperHexColor
    public let elevatedSurface: VesperHexColor
    public let separator: VesperHexColor
    public let primaryText: VesperHexColor
    public let secondaryText: VesperHexColor
    public let accent: VesperHexColor
    public let incomingBubble: VesperHexColor
    public let outgoingBubble: VesperHexColor
    public let outgoingText: VesperHexColor
    public let destructive: VesperHexColor

    public static func palette(for preset: VesperThemePreset, accentOverride: VesperHexColor? = nil) -> VesperThemePalette {
        let defaultAccent: VesperHexColor
        switch preset {
        case .stockTelegram:
            defaultAccent = VesperHexColor("#007AFF")
            return VesperThemePalette(
                preset: preset,
                background: VesperHexColor("#FFFFFF"),
                surface: VesperHexColor("#F2F2F7"),
                elevatedSurface: VesperHexColor("#FFFFFF"),
                separator: VesperHexColor("#C6C6C8"),
                primaryText: VesperHexColor("#000000"),
                secondaryText: VesperHexColor("#6E6E73"),
                accent: accentOverride ?? defaultAccent,
                incomingBubble: VesperHexColor("#E9E9EB"),
                outgoingBubble: VesperHexColor("#E1FEC6"),
                outgoingText: VesperHexColor("#000000"),
                destructive: VesperHexColor("#FF3B30")
            )
        case .twilightDark:
            defaultAccent = VesperHexColor("#F4B86E")
            return VesperThemePalette(
                preset: preset,
                background: VesperHexColor("#0D1120"),
                surface: VesperHexColor("#151B30"),
                elevatedSurface: VesperHexColor("#1E2642"),
                separator: VesperHexColor("#273152"),
                primaryText: VesperHexColor("#F3F4FA"),
                secondaryText: VesperHexColor("#9AA3BF"),
                accent: accentOverride ?? defaultAccent,
                incomingBubble: VesperHexColor("#192038"),
                outgoingBubble: VesperHexColor("#2B3560"),
                outgoingText: VesperHexColor("#F8F6F2"),
                destructive: VesperHexColor("#FF6961")
            )
        case .amoled:
            // True #000000 OLED canvas for iPhone 11 Pro Super Retina XDR display.
            defaultAccent = VesperHexColor("#F2BC79")
            return VesperThemePalette(
                preset: preset,
                background: VesperHexColor("#000000"),
                surface: VesperHexColor("#0A0A0C"),
                elevatedSurface: VesperHexColor("#141418"),
                separator: VesperHexColor("#1F1F24"),
                primaryText: VesperHexColor("#F5F5F7"),
                secondaryText: VesperHexColor("#8E8E98"),
                accent: accentOverride ?? defaultAccent,
                incomingBubble: VesperHexColor("#121216"),
                outgoingBubble: VesperHexColor("#262119"),
                outgoingText: VesperHexColor("#FFFFFF"),
                destructive: VesperHexColor("#FF5E57")
            )
        case .graphite:
            defaultAccent = VesperHexColor("#9DB4E6")
            return VesperThemePalette(
                preset: preset,
                background: VesperHexColor("#14161B"),
                surface: VesperHexColor("#1C1F26"),
                elevatedSurface: VesperHexColor("#252932"),
                separator: VesperHexColor("#2F3440"),
                primaryText: VesperHexColor("#ECEEF2"),
                secondaryText: VesperHexColor("#949BA8"),
                accent: accentOverride ?? defaultAccent,
                incomingBubble: VesperHexColor("#20242C"),
                outgoingBubble: VesperHexColor("#2D3648"),
                outgoingText: VesperHexColor("#F2F4F8"),
                destructive: VesperHexColor("#F87171")
            )
        case .daylight:
            defaultAccent = VesperHexColor("#B86E2E")
            return VesperThemePalette(
                preset: preset,
                background: VesperHexColor("#FAF8F5"),
                surface: VesperHexColor("#F0ECE6"),
                elevatedSurface: VesperHexColor("#FFFFFF"),
                separator: VesperHexColor("#DCD6CD"),
                primaryText: VesperHexColor("#1A1816"),
                secondaryText: VesperHexColor("#6D665E"),
                accent: accentOverride ?? defaultAccent,
                incomingBubble: VesperHexColor("#FFFFFF"),
                outgoingBubble: VesperHexColor("#F5E7D6"),
                outgoingText: VesperHexColor("#1A1816"),
                destructive: VesperHexColor("#C9342B")
            )
        }
    }
}

/// Visual density preset for chat lists.
public enum VesperChatDensity: String, Codable, CaseIterable, Equatable, Sendable {
    case compact = "compact"
    case normal = "normal"
    case comfortable = "comfortable"

    public var rowHeightPoints: Double {
        switch self {
        case .compact: return 62.0
        case .normal: return 74.0
        case .comfortable: return 86.0
        }
    }

    public var localizationKey: String {
        return "vesper.chats.density.\(rawValue)"
    }
}

/// Stores visual geometry, theme, per-account themes, and custom per-chat colors.
public struct VesperThemeCustomization: Codable, Equatable, Sendable {
    public var globalTheme: VesperThemePreset
    public var customAccentHex: String?
    public var perAccountThemesEnabled: Bool
    /// Keyed by opaque local account slot string (e.g. "0", "1"); never stores phone/auth key.
    public var perAccountThemes: [String: VesperThemePreset]
    /// Keyed by decimal Telegram peer ID string (e.g. "-1001234567890").
    public var customChatColors: [String: String]

    public var bubbleCornerRadius: Double   // 4...24 pt (stock ~16)
    public var avatarSizePoints: Double     // 32...64 pt (stock ~56 in list)
    public var fontScale: Double            // 0.80...1.40
    public var chatDensity: VesperChatDensity
    public var messageSpacingPoints: Double // 0...16 pt
    public var animationSpeed: Double       // 0.0 (instant) ... 2.0 (slow), 1.0 = normal
    public var stickerSizePoints: Double    // 100...260 pt (stock ~180)
    public var reduceBlurEffects: Bool

    public static let `default` = VesperThemeCustomization(
        globalTheme: .amoled,
        customAccentHex: nil,
        perAccountThemesEnabled: false,
        perAccountThemes: [:],
        customChatColors: [:],
        bubbleCornerRadius: 16.0,
        avatarSizePoints: 56.0,
        fontScale: 1.0,
        chatDensity: .normal,
        messageSpacingPoints: 4.0,
        animationSpeed: 1.0,
        stickerSizePoints: 180.0,
        reduceBlurEffects: false
    )

    /// Stock Telegram visual baseline used by "Restore Original Telegram UI".
    public static let stockTelegram = VesperThemeCustomization(
        globalTheme: .stockTelegram,
        customAccentHex: nil,
        perAccountThemesEnabled: false,
        perAccountThemes: [:],
        customChatColors: [:],
        bubbleCornerRadius: 16.0,
        avatarSizePoints: 56.0,
        fontScale: 1.0,
        chatDensity: .normal,
        messageSpacingPoints: 2.0,
        animationSpeed: 1.0,
        stickerSizePoints: 180.0,
        reduceBlurEffects: false
    )

    public init(
        globalTheme: VesperThemePreset = .amoled,
        customAccentHex: String? = nil,
        perAccountThemesEnabled: Bool = false,
        perAccountThemes: [String: VesperThemePreset] = [:],
        customChatColors: [String: String] = [:],
        bubbleCornerRadius: Double = 16.0,
        avatarSizePoints: Double = 56.0,
        fontScale: Double = 1.0,
        chatDensity: VesperChatDensity = .normal,
        messageSpacingPoints: Double = 4.0,
        animationSpeed: Double = 1.0,
        stickerSizePoints: Double = 180.0,
        reduceBlurEffects: Bool = false
    ) {
        self.globalTheme = globalTheme
        self.customAccentHex = customAccentHex
        self.perAccountThemesEnabled = perAccountThemesEnabled
        self.perAccountThemes = perAccountThemes
        self.customChatColors = customChatColors
        self.bubbleCornerRadius = min(max(bubbleCornerRadius, 4.0), 24.0)
        self.avatarSizePoints = min(max(avatarSizePoints, 32.0), 64.0)
        self.fontScale = min(max(fontScale, 0.80), 1.40)
        self.chatDensity = chatDensity
        self.messageSpacingPoints = min(max(messageSpacingPoints, 0.0), 16.0)
        self.animationSpeed = min(max(animationSpeed, 0.0), 2.0)
        self.stickerSizePoints = min(max(stickerSizePoints, 100.0), 260.0)
        self.reduceBlurEffects = reduceBlurEffects
    }

    public func resolvedPalette(accountSlot: String? = nil, peerId: Int64? = nil) -> VesperThemePalette {
        let preset: VesperThemePreset
        if perAccountThemesEnabled, let slot = accountSlot, let override = perAccountThemes[slot] {
            preset = override
        } else {
            preset = globalTheme
        }
        var accent: VesperHexColor? = customAccentHex.map(VesperHexColor.init)
        if let peerId = peerId, let chatHex = customChatColors[String(peerId)] {
            accent = VesperHexColor(chatHex)
        }
        return VesperThemePalette.palette(for: preset, accentOverride: accent)
    }

    /// Scales a standard UIKit animation duration according to `animationSpeed`.
    public func scaledAnimationDuration(_ base: TimeInterval) -> TimeInterval {
        if animationSpeed <= 0.01 { return 0.0 }
        return base / animationSpeed
    }
}

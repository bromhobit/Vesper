// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Design System — Tokens, OLED Palette, Typography, Spacing, Accessibility

import UIKit

public enum VesperColorRole: String, CaseIterable {
    case background
    case backgroundElevated
    case surface
    case surfaceSecondary
    case hairline
    case textPrimary
    case textSecondary
    case textTertiary
    case accent
    case accentMuted
    case outgoingBubble
    case incomingBubble
    case outgoingText
    case incomingText
    case statusPositive
    case statusWarning
    case statusDanger
    case overlayScrim
}

public struct VesperColorTokens: Equatable {
    public let background: UIColor
    public let backgroundElevated: UIColor
    public let surface: UIColor
    public let surfaceSecondary: UIColor
    public let hairline: UIColor
    public let textPrimary: UIColor
    public let textSecondary: UIColor
    public let textTertiary: UIColor
    public let accent: UIColor
    public let accentMuted: UIColor
    public let outgoingBubble: UIColor
    public let incomingBubble: UIColor
    public let outgoingText: UIColor
    public let incomingText: UIColor
    public let statusPositive: UIColor
    public let statusWarning: UIColor
    public let statusDanger: UIColor
    public let overlayScrim: UIColor
}

public struct VesperTypographyTokens: Equatable {
    public let largeTitle: UIFont
    public let title: UIFont
    public let headline: UIFont
    public let body: UIFont
    public let bodyEmphasized: UIFont
    public let callout: UIFont
    public let subheadline: UIFont
    public let footnote: UIFont
    public let caption: UIFont
    public let monospaced: UIFont
    public let timestamp: UIFont

    public static func dynamic(scaleFactor: CGFloat = 1.0,
                               compactMode: Bool = false) -> VesperTypographyTokens {
        let clamped = max(0.8, min(1.8, scaleFactor))
        let densityOffset: CGFloat = compactMode ? -1.0 : 0.0
        func scaled(_ style: UIFont.TextStyle,
                    baseSize: CGFloat,
                    weight: UIFont.Weight,
                    monospaced: Bool = false) -> UIFont {
            let pointSize = max(10.0, (baseSize + densityOffset) * clamped)
            let base = monospaced
                ? UIFont.monospacedSystemFont(ofSize: pointSize, weight: weight)
                : UIFont.systemFont(ofSize: pointSize, weight: weight)
            return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
        }
        return VesperTypographyTokens(
            largeTitle: scaled(.largeTitle, baseSize: 32, weight: .bold),
            title: scaled(.title2, baseSize: 22, weight: .semibold),
            headline: scaled(.headline, baseSize: 17, weight: .semibold),
            body: scaled(.body, baseSize: 16, weight: .regular),
            bodyEmphasized: scaled(.body, baseSize: 16, weight: .medium),
            callout: scaled(.callout, baseSize: 15, weight: .regular),
            subheadline: scaled(.subheadline, baseSize: 14, weight: .regular),
            footnote: scaled(.footnote, baseSize: 13, weight: .regular),
            caption: scaled(.caption1, baseSize: 12, weight: .regular),
            monospaced: scaled(.footnote, baseSize: 13, weight: .regular, monospaced: true),
            timestamp: scaled(.caption2, baseSize: 11, weight: .regular)
        )
    }
}

public struct VesperSpacingTokens: Equatable {
    public let xxs: CGFloat
    public let xs: CGFloat
    public let sm: CGFloat
    public let md: CGFloat
    public let lg: CGFloat
    public let xl: CGFloat
    public let xxl: CGFloat
    public let bubbleHorizontalInset: CGFloat
    public let bubbleVerticalInset: CGFloat
    public let chatRowVerticalPadding: CGFloat
    public let minTouchTarget: CGFloat
    public let hairlineWidth: CGFloat

    public static func standard(screenScale: CGFloat = 3.0) -> VesperSpacingTokens {
        let px = 1.0 / max(1.0, screenScale)
        return VesperSpacingTokens(
            xxs: 2, xs: 4, sm: 8, md: 12, lg: 16, xl: 24, xxl: 32,
            bubbleHorizontalInset: 12,
            bubbleVerticalInset: 8,
            chatRowVerticalPadding: 10,
            minTouchTarget: 44, // Apple HIG minimum tap target
            hairlineWidth: px
        )
    }

    public static func compact(screenScale: CGFloat = 3.0) -> VesperSpacingTokens {
        let px = 1.0 / max(1.0, screenScale)
        return VesperSpacingTokens(
            xxs: 2, xs: 3, sm: 6, md: 10, lg: 12, xl: 18, xxl: 24,
            bubbleHorizontalInset: 10,
            bubbleVerticalInset: 6,
            chatRowVerticalPadding: 6,
            minTouchTarget: 44,
            hairlineWidth: px
        )
    }
}

public struct VesperRadiusTokens: Equatable {
    public let xs: CGFloat = 6
    public let sm: CGFloat = 10
    public let md: CGFloat = 14
    public let lg: CGFloat = 18
    public let xl: CGFloat = 24
    public let bubble: CGFloat = 16
    public let pill: CGFloat = 999

    public init() {}
}

public struct VesperMotionTokens: Equatable {
    public let microDuration: TimeInterval
    public let transitionDuration: TimeInterval
    public let sheetDuration: TimeInterval
    public let springDamping: CGFloat
    public let springVelocity: CGFloat
    public let reducedMotionActive: Bool
    public let blurEffectsAllowed: Bool

    public static func forSettings(reduceMotion: Bool,
                                   allowBlur: Bool,
                                   thermalThrottled: Bool) -> VesperMotionTokens {
        let effectivelyReduced = reduceMotion || thermalThrottled
        return VesperMotionTokens(
            microDuration: effectivelyReduced ? 0.0 : 0.14,
            transitionDuration: effectivelyReduced ? 0.0 : 0.24,
            sheetDuration: effectivelyReduced ? 0.0 : 0.28,
            springDamping: effectivelyReduced ? 1.0 : 0.86,
            springVelocity: effectivelyReduced ? 0.0 : 0.4,
            reducedMotionActive: effectivelyReduced,
            blurEffectsAllowed: allowBlur && !thermalThrottled
        )
    }
}

public enum VesperContrastUtility {
    /// Computes WCAG 2.1 relative luminance for an sRGB color.
    public static func relativeLuminance(r: CGFloat, g: CGFloat, b: CGFloat) -> CGFloat {
        func linearize(_ c: CGFloat) -> CGFloat {
            let v = max(0, min(1, c))
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    public static func contrastRatio(fg: (CGFloat, CGFloat, CGFloat),
                                     bg: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        let l1 = relativeLuminance(r: fg.0, g: fg.1, b: fg.2)
        let l2 = relativeLuminance(r: bg.0, g: bg.1, b: bg.2)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    public static func meetsWCAGAA(ratio: CGFloat, largeText: Bool = false) -> Bool {
        return ratio >= (largeText ? 3.0 : 4.5)
    }
}

public struct VesperDesignSystem {
    public let colors: VesperColorTokens
    public let typography: VesperTypographyTokens
    public let spacing: VesperSpacingTokens
    public let radii: VesperRadiusTokens
    public let motion: VesperMotionTokens

    public init(colors: VesperColorTokens,
                typography: VesperTypographyTokens,
                spacing: VesperSpacingTokens,
                radii: VesperRadiusTokens = VesperRadiusTokens(),
                motion: VesperMotionTokens) {
        self.colors = colors
        self.typography = typography
        self.spacing = spacing
        self.radii = radii
        self.motion = motion
    }
}

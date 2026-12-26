/*
 * VESPER — Independent Telegram iOS Client
 * Customization: Unified Configuration & Coordinator
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 * Zero WebKit dependencies.
 */

import Foundation

/// Aggregated customization state embedded inside `VesperConfigurationV1`.
public struct VesperCustomizationConfig: Codable, Equatable, Sendable {
    public var theme: VesperThemeCustomization
    public var bottomBar: VesperBottomBarConfig
    public var folders: VesperFolderConfig
    public var interactions: VesperInteractionConfig
    public var formatting: VesperMessageFormattingConfig
    public var selectedIcon: VesperAppIcon

    public static let `default` = VesperCustomizationConfig(
        theme: .default,
        bottomBar: .default,
        folders: .default,
        interactions: .default,
        formatting: .default,
        selectedIcon: .primary
    )

    /// Exact baseline restored by "Restore Original Telegram UI".
    /// Preserves account sessions, messages, and security guards untouched.
    public static let stockTelegramUI = VesperCustomizationConfig(
        theme: .stockTelegram,
        bottomBar: .stockTelegram,
        folders: .stockTelegram,
        interactions: .stockTelegram,
        formatting: .stockTelegram,
        selectedIcon: .primary
    )
}

/// Notification posted whenever active customization tokens change.
public extension Notification.Name {
    static let vesperCustomizationDidChange = Notification.Name("org.vesper.customizationDidChange")
}

/// Lightweight coordinator bridging `VesperCustomizationConfig` to UI layers.
public final class VesperCustomizationManager {
    public static let shared = VesperCustomizationManager()

    private let lock = NSLock()
    private var _config: VesperCustomizationConfig = .default

    public var config: VesperCustomizationConfig {
        lock.lock()
        defer { lock.unlock() }
        return _config
    }

    private init() {}

    public func apply(_ newConfig: VesperCustomizationConfig) {
        lock.lock()
        let changed = (_config != newConfig)
        _config = newConfig
        lock.unlock()

        if changed {
            NotificationCenter.default.post(
                name: .vesperCustomizationDidChange,
                object: self,
                userInfo: nil
            )
        }
    }

    /// Resets visual customization to stock Telegram UI and attempts to restore primary icon.
    public func restoreOriginalTelegramUI(
        iconCompletion: ((Result<VesperAppIcon, VesperIconError>) -> Void)? = nil
    ) {
        apply(.stockTelegramUI)
        if let iconCompletion = iconCompletion {
            VesperIconManager.shared.setIcon(.primary, completion: iconCompletion)
        }
    }
}

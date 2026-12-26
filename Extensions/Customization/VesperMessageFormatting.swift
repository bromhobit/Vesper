/*
 * VESPER — Independent Telegram iOS Client
 * Customization: Timestamps (with seconds), Forwarded Formatting & Local Chat Renames
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 * Strictly local overrides — never modifies Telegram server state.
 */

import Foundation

/// Display style for forwarded message attribution headers.
public enum VesperForwardedStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case standard = "standard"
    case compact = "compact"
    case hiddenHeader = "hidden"
    case detailedTimestamp = "detailed"

    public var localizationKey: String {
        return "vesper.messages.forwarded_style.\(rawValue)"
    }
}

/// Formatting options for message timestamps, IDs, forwarded headers, and local renames.
public struct VesperMessageFormattingConfig: Codable, Equatable, Sendable {
    public var showSecondsInTimestamps: Bool
    public var use24HourClockOverride: Bool?
    public var forwardedStyle: VesperForwardedStyle
    public var showMessageAndPeerIds: Bool
    public var enablePartialTextCopy: Bool
    /// Strictly local display names keyed by decimal Telegram peer ID (never sent to server).
    public var localChatRenames: [String: String]

    public static let `default` = VesperMessageFormattingConfig(
        showSecondsInTimestamps: false,
        use24HourClockOverride: nil,
        forwardedStyle: .standard,
        showMessageAndPeerIds: false,
        enablePartialTextCopy: true,
        localChatRenames: [:]
    )

    public static let stockTelegram = VesperMessageFormattingConfig(
        showSecondsInTimestamps: false,
        use24HourClockOverride: nil,
        forwardedStyle: .standard,
        showMessageAndPeerIds: false,
        enablePartialTextCopy: false,
        localChatRenames: [:]
    )

    /// Returns the local custom display name for a peer, if present and non-empty.
    public func displayTitle(forPeerId peerId: Int64, fallback: String) -> String {
        guard let custom = localChatRenames[String(peerId)]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !custom.isEmpty else {
            return fallback
        }
        return custom
    }

    public mutating func setLocalRename(_ name: String?, forPeerId peerId: Int64) {
        let key = String(peerId)
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            localChatRenames.removeValue(forKey: key)
            return
        }
        // Bound title length to prevent layout abuse.
        localChatRenames[key] = String(trimmed.prefix(128))
    }

    /// Formats a message timestamp respecting `showSecondsInTimestamps`.
    public func formatTimestamp(_ date: Date, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        if let use24 = use24HourClockOverride {
            formatter.dateFormat = use24
                ? (showSecondsInTimestamps ? "HH:mm:ss" : "HH:mm")
                : (showSecondsInTimestamps ? "h:mm:ss a" : "h:mm a")
        } else {
            formatter.timeStyle = showSecondsInTimestamps ? .medium : .short
            formatter.dateStyle = .none
        }
        return formatter.string(from: date)
    }

    /// Formats a forwarded message header string locally without stripping server origin metadata.
    public func formatForwardedHeader(
        originName: String,
        originalDate: Date?,
        locale: Locale = .current
    ) -> String? {
        switch forwardedStyle {
        case .hiddenHeader:
            return nil
        case .compact:
            return "↪ \(originName)"
        case .standard:
            return "Forwarded from \(originName)"
        case .detailedTimestamp:
            if let date = originalDate {
                let df = DateFormatter()
                df.locale = locale
                df.dateStyle = .medium
                df.timeStyle = showSecondsInTimestamps ? .medium : .short
                return "Forwarded from \(originName) · \(df.string(from: date))"
            }
            return "Forwarded from \(originName)"
        }
    }
}

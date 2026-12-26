/*
 * VESPER — Independent Telegram iOS Client
 * Customization: Bottom Bar, Folders, Tabs, Gestures & Context Menus
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 * Zero WebKit dependencies.
 */

import Foundation

/// Identifiers for items in the main bottom tab bar.
public enum VesperTabItem: String, Codable, CaseIterable, Equatable, Sendable {
    case contacts = "contacts"
    case calls = "calls"
    case chats = "chats"
    case settings = "settings"
}

/// Configurable swipe gesture action on message rows.
public enum VesperSwipeAction: String, Codable, CaseIterable, Equatable, Sendable {
    case none = "none"
    case reply = "reply"
    case forward = "forward"
    case bookmark = "bookmark"
    case pin = "pin"

    public var localizationKey: String {
        return "vesper.messages.swipe.\(rawValue)"
    }
}

/// Configurable double-tap action on message bubbles.
public enum VesperDoubleTapAction: String, Codable, CaseIterable, Equatable, Sendable {
    case none = "none"
    case react = "react"
    case reply = "reply"
    case bookmark = "bookmark"
    case copy = "copy"

    public var localizationKey: String {
        return "vesper.messages.double_tap.\(rawValue)"
    }
}

/// Context menu items that users may show, hide, or reorder.
public enum VesperContextMenuItem: String, Codable, CaseIterable, Equatable, Sendable {
    case reply = "reply"
    case copy = "copy"
    case partialCopy = "partial_copy"
    case bookmark = "bookmark"
    case forward = "forward"
    case pin = "pin"
    case edit = "edit"
    case select = "select"
    case inspectId = "inspect_id"
    case reminder = "reminder"
    case delete = "delete"
}

/// Bottom navigation bar & visibility configuration.
public struct VesperBottomBarConfig: Codable, Equatable, Sendable {
    public var orderedTabs: [VesperTabItem]
    public var hideCallsTab: Bool
    public var hideContactsTab: Bool
    public var hideStoriesRow: Bool
    public var compactHeight: Bool
    public var showLabels: Bool

    public static let `default` = VesperBottomBarConfig(
        orderedTabs: [.contacts, .calls, .chats, .settings],
        hideCallsTab: false,
        hideContactsTab: false,
        hideStoriesRow: false,
        compactHeight: false,
        showLabels: true
    )

    public static let stockTelegram = `default`

    public func visibleTabs() -> [VesperTabItem] {
        return orderedTabs.filter { tab in
            if tab == .calls && hideCallsTab { return false }
            if tab == .contacts && hideContactsTab { return false }
            return true
        }
    }
}

/// Folder bar customization options.
public struct VesperFolderConfig: Codable, Equatable, Sendable {
    public var showUnreadCounts: Bool
    public var hideAllChatsTab: Bool
    public var hideArchiveRow: Bool
    public var pillStyleTabs: Bool
    /// Empty string means default startup folder.
    public var defaultStartupFolderId: String

    public static let `default` = VesperFolderConfig(
        showUnreadCounts: true,
        hideAllChatsTab: false,
        hideArchiveRow: false,
        pillStyleTabs: false,
        defaultStartupFolderId: ""
    )

    public static let stockTelegram = `default`
}

/// Gesture and context menu configuration for chats and messages.
public struct VesperInteractionConfig: Codable, Equatable, Sendable {
    public var doubleTapAction: VesperDoubleTapAction
    public var leftSwipeAction: VesperSwipeAction
    public var rightSwipeAction: VesperSwipeAction
    public var compactContextMenu: Bool
    public var enabledContextMenuItems: [VesperContextMenuItem]
    public var contextMenuOrder: [VesperContextMenuItem]

    public static let `default` = VesperInteractionConfig(
        doubleTapAction: .react,
        leftSwipeAction: .reply,
        rightSwipeAction: .none,
        compactContextMenu: false,
        enabledContextMenuItems: VesperContextMenuItem.allCases,
        contextMenuOrder: VesperContextMenuItem.allCases
    )

    public static let stockTelegram = VesperInteractionConfig(
        doubleTapAction: .react,
        leftSwipeAction: .reply,
        rightSwipeAction: .none,
        compactContextMenu: false,
        enabledContextMenuItems: [.reply, .copy, .forward, .pin, .edit, .select, .delete],
        contextMenuOrder: [.reply, .copy, .forward, .pin, .edit, .select, .delete]
    )

    public func resolvedContextMenuItems() -> [VesperContextMenuItem] {
        let enabled = Set(enabledContextMenuItems)
        var ordered = contextMenuOrder.filter { enabled.contains($0) }
        for item in VesperContextMenuItem.allCases where enabled.contains(item) && !ordered.contains(item) {
            ordered.append(item)
        }
        return ordered
    }
}

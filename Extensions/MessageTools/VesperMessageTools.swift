// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper MessageTools — Bookmarks, Tags, Notes, Collections, Own-Edit Archive, Admin Log, Export, Reminders
// Strictly excludes bypassing protected content, paid access, or capturing others' deleted/TTL messages.

import Foundation

public struct VesperMessageRef: Codable, Hashable {
    public let chatID: Int64
    public let messageID: UInt64
    public let timestampUnix: Int64

    public init(chatID: Int64, messageID: UInt64, timestampUnix: Int64) {
        self.chatID = chatID
        self.messageID = messageID
        self.timestampUnix = timestampUnix
    }
}

public struct VesperBookmark: Codable, Equatable {
    public let ref: VesperMessageRef
    public var collectionName: String
    public var tags: [String]
    public var note: String
    public let createdAtUnix: Int64
}

public struct VesperSavedFolder: Codable, Equatable {
    public let id: String
    public var name: String
    public var tags: [String]
    public var messageRefs: [VesperMessageRef]
}

public struct VesperOwnEditRevision: Codable, Equatable {
    public let ref: VesperMessageRef
    public let versionNumber: Int
    public let editedAtUnix: Int64
    public let textSnapshot: String
}

public struct VesperAttachmentMetadata: Codable, Equatable {
    public let filename: String
    public let mimeType: String
    public let sizeBytes: UInt64
    public let widthPx: Int?
    public let heightPx: Int?
    public let durationSeconds: Double?
    public let sha256Hex: String?
}

public struct VesperLocalReminder: Codable, Equatable {
    public let id: String
    public let ref: VesperMessageRef
    public let fireAtUnix: Int64
    public var title: String
    public var completed: Bool
}

public struct VesperAdminLogEntry: Codable, Equatable {
    public let eventID: UInt64
    public let chatID: Int64
    public let actorUserID: Int64
    public let timestampUnix: Int64
    public let actionSummary: String
}

public struct VesperChatStatistics: Equatable {
    public let totalMessages: Int
    public let mediaMessages: Int
    public let documentMessages: Int
    public let totalAttachmentBytes: UInt64
    public let earliestTimestampUnix: Int64?
    public let latestTimestampUnix: Int64?
}

public struct VesperExportMessage: Equatable {
    public let messageID: UInt64
    public let timestampUnix: Int64
    public let senderName: String
    public let bodyText: String
    public let isProtectedContent: Bool
}

public enum VesperExportFormat: UInt32 {
    case html = 0
    case json = 1
    case txt = 2
    case pdf = 3
}

public protocol VesperExportFFIAdapter: AnyObject {
    func exportMessagesJSON(chatTitle: String,
                            ids: [UInt64],
                            timestamps: [Int64],
                            senders: [String],
                            bodies: [String]) -> String?
}

/// Opt-in on-device translation interface (never sends data to cloud providers without consent).
public protocol VesperMessageTranslator {
    var providerName: String { get }
    var isOnDeviceOnly: Bool { get }
    func translate(text: String, targetLanguageCode: String, completion: @escaping (Result<String, Error>) -> Void)
}

/// Opt-in on-device voice transcription interface (e.g. Apple SpeechAnalyzer / local Whisper).
public protocol VesperVoiceTranscriber {
    var isOnDeviceOnly: Bool { get }
    func transcribeAudioFile(at fileURL: URL, localeIdentifier: String, completion: @escaping (Result<String, Error>) -> Void)
}

public final class VesperMessageToolsStore {
    private let lock = NSLock()
    private var bookmarks: [VesperMessageRef: VesperBookmark] = [:]
    private var savedFolders: [String: VesperSavedFolder] = [:]
    private var ownEditArchive: [VesperMessageRef: [VesperOwnEditRevision]] = [:]
    private var reminders: [String: VesperLocalReminder] = [:]

    public init() {}

    // MARK: - Bookmarks, Tags, Notes, Collections & Saved Messages Folders

    public func addBookmark(ref: VesperMessageRef,
                            collection: String = "Default",
                            tags: [String] = [],
                            note: String = "",
                            nowUnix: Int64 = Int64(Date().timeIntervalSince1970)) {
        let normalizedTags = Array(Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty })).sorted()
        let item = VesperBookmark(ref: ref,
                                  collectionName: collection.isEmpty ? "Default" : collection,
                                  tags: normalizedTags,
                                  note: note,
                                  createdAtUnix: nowUnix)
        lock.lock(); bookmarks[ref] = item; lock.unlock()
    }

    public func removeBookmark(ref: VesperMessageRef) {
        lock.lock(); bookmarks.removeValue(forKey: ref); lock.unlock()
    }

    public func bookmarks(inCollection collection: String? = nil, tag: String? = nil) -> [VesperBookmark] {
        lock.lock(); let all = Array(bookmarks.values); lock.unlock()
        return all.filter { b in
            if let col = collection, b.collectionName != col { return false }
            if let t = tag?.lowercased(), !b.tags.contains(t) { return false }
            return true
        }.sorted { $0.createdAtUnix > $1.createdAtUnix }
    }

    public func upsertSavedFolder(_ folder: VesperSavedFolder) {
        lock.lock(); savedFolders[folder.id] = folder; lock.unlock()
    }

    public func allSavedFolders() -> [VesperSavedFolder] {
        lock.lock(); let list = Array(savedFolders.values); lock.unlock()
        return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Partial Text Copy & Exact Timestamp / ID Formatting

    public static func copySubstring(from text: String, range: NSRange) -> String? {
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        let ns = text as NSString
        guard range.location + range.length <= ns.length else { return nil }
        return ns.substring(with: range)
    }

    public static func exactTimestampString(unixSeconds: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(unixSeconds))
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt.string(from: date)
    }

    public static func messageDeepJumpTarget(chatID: Int64, messageID: UInt64) -> VesperMessageRef {
        return VesperMessageRef(chatID: chatID, messageID: messageID, timestampUnix: 0)
    }

    // MARK: - Own-Message Edit Archive ONLY (never captures others' deleted/TTL messages)

    public func recordOwnMessageEdit(ref: VesperMessageRef,
                                     isOwnOutgoingMessage: Bool,
                                     isDisappearingOrProtected: Bool,
                                     previousText: String,
                                     editedAtUnix: Int64 = Int64(Date().timeIntervalSince1970)) -> Bool {
        guard isOwnOutgoingMessage && !isDisappearingOrProtected else {
            return false
        }
        lock.lock(); defer { lock.unlock() }
        var history = ownEditArchive[ref] ?? []
        let rev = VesperOwnEditRevision(ref: ref,
                                        versionNumber: history.count + 1,
                                        editedAtUnix: editedAtUnix,
                                        textSnapshot: previousText)
        history.append(rev)
        ownEditArchive[ref] = history
        return true
    }

    public func ownEditHistory(for ref: VesperMessageRef) -> [VesperOwnEditRevision] {
        lock.lock(); defer { lock.unlock() }
        return ownEditArchive[ref] ?? []
    }

    // MARK: - Local Reminders

    public func addReminder(_ reminder: VesperLocalReminder) {
        lock.lock(); reminders[reminder.id] = reminder; lock.unlock()
    }

    public func pendingReminders(beforeUnix: Int64? = nil) -> [VesperLocalReminder] {
        lock.lock(); let list = Array(reminders.values); lock.unlock()
        return list.filter { r in
            if r.completed { return false }
            if let limit = beforeUnix, r.fireAtUnix > limit { return false }
            return true
        }.sorted { $0.fireAtUnix < $1.fireAtUnix }
    }

    // MARK: - Safe Export (HTML script-free, JSON via RustCore, TXT)

    public static func escapeHTML(_ raw: String) -> String {
        return raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Exports non-protected messages safely. Protected messages are always excluded.
    public static func export(messages: [VesperExportMessage],
                              chatTitle: String,
                              format: VesperExportFormat,
                              ffi: VesperExportFFIAdapter? = nil) -> String {
        let exportable = messages.filter { !$0.isProtectedContent }
        switch format {
        case .json:
            if let ffi = ffi,
               let rustJSON = ffi.exportMessagesJSON(
                   chatTitle: chatTitle,
                   ids: exportable.map { $0.messageID },
                   timestamps: exportable.map { $0.timestampUnix },
                   senders: exportable.map { $0.senderName },
                   bodies: exportable.map { $0.bodyText }
               ) {
                return rustJSON
            }
            var lines: [String] = []
            for m in exportable {
                let s = m.senderName.replacingOccurrences(of: "\"", with: "\\\"")
                let b = m.bodyText.replacingOccurrences(of: "\"", with: "\\\"")
                lines.append("{\"id\":\(m.messageID),\"ts\":\(m.timestampUnix),\"sender\":\"\(s)\",\"text\":\"\(b)\"}")
            }
            return "[\(lines.joined(separator: ","))]"
        case .txt:
            var out = "# \(chatTitle)\n"
            for m in exportable {
                out += "[\(exactTimestampString(unixSeconds: m.timestampUnix))] (#\(m.messageID)) \(m.senderName): \(m.bodyText)\n"
            }
            return out
        case .html, .pdf:
            /* Script-free escaped HTML (also serves as print-to-PDF input on iOS). */
            var html = "<!doctype html><html><head><meta charset=\"utf-8\"><title>\(escapeHTML(chatTitle))</title></head><body>"
            html += "<h1>\(escapeHTML(chatTitle))</h1>"
            for m in exportable {
                html += "<article data-id=\"\(m.messageID)\"><header><strong>\(escapeHTML(m.senderName))</strong> "
                html += "<time>\(escapeHTML(exactTimestampString(unixSeconds: m.timestampUnix)))</time></header>"
                html += "<p>\(escapeHTML(m.bodyText))</p></article>"
            }
            html += "</body></html>"
            return html
        }
    }
}

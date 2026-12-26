// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper SearchEngine — Regex, Date Range, Sender, Attachment Type & Multi-Chat Search
// Wired directly to RustCore ABI v1 (`vesper_search_*` in `vesper_ffi.h`).

import Foundation

public enum VesperSearchAttachmentFilter: String, Codable, CaseIterable {
    case any
    case none
    case photo
    case video
    case audio
    case voice
    case document
    case link
}

public struct VesperSearchQuery: Equatable {
    public var text: String
    public var useRegex: Bool
    public var caseSensitive: Bool
    public var chatIDs: Set<Int64>         // Empty = all chats
    public var senderUserID: Int64?
    public var fromDate: Date?
    public var toDate: Date?
    public var attachmentType: VesperSearchAttachmentFilter
    public var maxResults: Int

    public init(text: String = "",
                useRegex: Bool = false,
                caseSensitive: Bool = false,
                chatIDs: Set<Int64> = [],
                senderUserID: Int64? = nil,
                fromDate: Date? = nil,
                toDate: Date? = nil,
                attachmentType: VesperSearchAttachmentFilter = .any,
                maxResults: Int = 64) {
        self.text = text
        self.useRegex = useRegex
        self.caseSensitive = caseSensitive
        self.chatIDs = chatIDs
        self.senderUserID = senderUserID
        self.fromDate = fromDate
        self.toDate = toDate
        self.attachmentType = attachmentType
        self.maxResults = max(1, min(64, maxResults))
    }
}

public struct VesperSearchDocument: Equatable {
    public let messageID: UInt64
    public let chatID: Int64
    public let senderUserID: Int64
    public let timestampUnix: Int64
    public let text: String
    public let attachmentType: VesperSearchAttachmentFilter

    public init(messageID: UInt64,
                chatID: Int64,
                senderUserID: Int64,
                timestampUnix: Int64,
                text: String,
                attachmentType: VesperSearchAttachmentFilter = .none) {
        self.messageID = messageID
        self.chatID = chatID
        self.senderUserID = senderUserID
        self.timestampUnix = timestampUnix
        self.text = text
        self.attachmentType = attachmentType
    }
}

public struct VesperSearchResult: Equatable {
    public let messageID: UInt64
    public let chatID: Int64
    public let timestampUnix: Int64
    public let score: Float
}

public enum VesperSearchError: Error, Equatable {
    case patternTooLong(Int)
    case invalidRegex(String)
}

public protocol VesperSearchFFIAdapter: AnyObject {
    func indexMessage(messageID: UInt64, chatID: Int64, timestampUnix: Int64, text: String) -> Int32
    func removeMessage(messageID: UInt64) -> Int32
    func query(text: String, chatFilterOrZero: Int64, maxHits: Int) -> [VesperSearchResult]
}

public final class VesperSearchEngine {
    public static let maxRegexLength = 256

    private let ffi: VesperSearchFFIAdapter?
    private let lock = NSLock()
    private var localDocs: [UInt64: VesperSearchDocument] = [:]

    public init(ffi: VesperSearchFFIAdapter? = nil) {
        self.ffi = ffi
    }

    public func index(_ doc: VesperSearchDocument) {
        lock.lock()
        localDocs[doc.messageID] = doc
        lock.unlock()
        _ = ffi?.indexMessage(messageID: doc.messageID,
                              chatID: doc.chatID,
                              timestampUnix: doc.timestampUnix,
                              text: doc.text)
    }

    public func remove(messageID: UInt64) {
        lock.lock()
        localDocs.removeValue(forKey: messageID)
        lock.unlock()
        _ = ffi?.removeMessage(messageID: messageID)
    }

    public func search(_ query: VesperSearchQuery) throws -> [VesperSearchResult] {
        if query.useRegex {
            if query.text.count > Self.maxRegexLength {
                throw VesperSearchError.patternTooLong(query.text.count)
            }
            let opts: NSRegularExpression.Options = query.caseSensitive ? [] : [.caseInsensitive]
            let regex: NSRegularExpression
            do {
                regex = try NSRegularExpression(pattern: query.text, options: opts)
            } catch {
                throw VesperSearchError.invalidRegex(error.localizedDescription)
            }
            return filterLocalDocuments(query: query) { doc in
                let range = NSRange(location: 0, length: (doc.text as NSString).length)
                return regex.firstMatch(in: doc.text, options: [], range: range) != nil
            }
        }

        // Fast path: delegate single-chat or global plain-text queries to RustCore.
        if let ffi = ffi,
           query.senderUserID == nil,
           query.fromDate == nil,
           query.toDate == nil,
           query.attachmentType == .any,
           query.chatIDs.count <= 1,
           !query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let chatFilter = query.chatIDs.first ?? 0
            return ffi.query(text: query.text,
                             chatFilterOrZero: chatFilter,
                             maxHits: query.maxResults)
        }

        let needle = query.caseSensitive ? query.text : query.text.lowercased()
        return filterLocalDocuments(query: query) { doc in
            if needle.isEmpty { return true }
            let hay = query.caseSensitive ? doc.text : doc.text.lowercased()
            return hay.contains(needle)
        }
    }

    private func filterLocalDocuments(query: VesperSearchQuery,
                                      textMatcher: (VesperSearchDocument) -> Bool) -> [VesperSearchResult] {
        lock.lock(); let docs = Array(localDocs.values); lock.unlock()
        let fromTs = query.fromDate.map { Int64($0.timeIntervalSince1970) }
        let toTs = query.toDate.map { Int64($0.timeIntervalSince1970) }

        var hits: [VesperSearchResult] = []
        hits.reserveCapacity(min(query.maxResults, docs.count))
        for doc in docs {
            if !query.chatIDs.isEmpty && !query.chatIDs.contains(doc.chatID) { continue }
            if let sender = query.senderUserID, doc.senderUserID != sender { continue }
            if let fromTs = fromTs, doc.timestampUnix < fromTs { continue }
            if let toTs = toTs, doc.timestampUnix > toTs { continue }
            if query.attachmentType != .any && doc.attachmentType != query.attachmentType { continue }
            if !textMatcher(doc) { continue }
            hits.append(VesperSearchResult(messageID: doc.messageID,
                                           chatID: doc.chatID,
                                           timestampUnix: doc.timestampUnix,
                                           score: 1.0))
        }
        hits.sort { $0.timestampUnix > $1.timestampUnix }
        return Array(hits.prefix(query.maxResults))
    }
}

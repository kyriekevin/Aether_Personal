import Foundation

public enum SharedLinkReshareMode: String, Codable, Sendable, Equatable {
    case new
    case appendExisting = "append_existing"
    case saveIndependent = "save_independent"
}

public struct ShareSaveInput: Equatable, Sendable {
    public let url: String
    public let excerpt: String
    public let source: String

    public init(url: String, excerpt: String = "", source: String = "") {
        self.url = url
        self.excerpt = excerpt
        self.source = source
    }
}

public struct SharedLinkHandoff: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public let version: Int
    public let requestId: String
    public let url: String
    public let excerpt: String
    public let source: String
    public let mode: SharedLinkReshareMode
    public let existingLinkId: String?
    public let createdAtMs: Int64

    public init(
        version: Int = SharedLinkHandoff.currentVersion,
        requestId: String,
        url: String,
        excerpt: String,
        source: String,
        mode: SharedLinkReshareMode,
        existingLinkId: String? = nil,
        createdAt: Date
    ) {
        self.version = version
        self.requestId = requestId
        self.url = url
        self.excerpt = excerpt
        self.source = source
        self.mode = mode
        self.existingLinkId = existingLinkId
        self.createdAtMs = Int64((createdAt.timeIntervalSince1970 * 1000.0).rounded())
    }

    public var createdAt: Date {
        Date(timeIntervalSince1970: Double(createdAtMs) / 1000.0)
    }
}

public enum ShareHandoffError: Error, Equatable, Sendable {
    case storageUnavailable
    case unsupportedScheme(String)
    case emptyURL
    case invalidRequestId
    case unsupportedVersion
    case indexUnavailable
    case writeFailed(String)

    public var displayMessage: String {
        switch self {
        case .storageUnavailable:
            return "无法打开本机共享存储，未保存"
        case .unsupportedScheme:
            return "只支持 http 和 https 链接，未保存"
        case .emptyURL:
            return "没有找到可保存的链接，未保存"
        case .invalidRequestId:
            return "请求标识无效，未保存"
        case .unsupportedVersion:
            return "分享内容版本不受支持，未保存"
        case .indexUnavailable:
            return "无法确认已有收藏，未保存，请重试"
        case .writeFailed:
            return "未能存到本机，未保存任何内容，请重试"
        }
    }
}

public struct ShareHandoffReceipt: Equatable, Sendable {
    public let handoff: SharedLinkHandoff
    public let savedAt: Date
    public let fileURL: URL

    public init(handoff: SharedLinkHandoff, savedAt: Date, fileURL: URL) {
        self.handoff = handoff
        self.savedAt = savedAt
        self.fileURL = fileURL
    }

    public var displayTitle: String { "已存本机" }

    public var detailText: String { "链接与摘录已写入本机交接队列，打开 Personal 后自动导入收藏。" }
}

public struct ShareKnownLink: Codable, Equatable, Sendable {
    public let id: String
    public let url: String

    public init(id: String, url: String) {
        self.id = id
        self.url = url
    }
}

public struct SharePendingFile: Equatable, Sendable {
    public let fileURL: URL
    public let fileName: String
    public let handoff: SharedLinkHandoff?

    public init(fileURL: URL, fileName: String, handoff: SharedLinkHandoff?) {
        self.fileURL = fileURL
        self.fileName = fileName
        self.handoff = handoff
    }
}

private struct ShareKnownIndex: Codable {
    let version: Int
    let links: [ShareKnownLink]
}

public enum SharedLinkValidator {
    /// Accepts only http and https URLs. Returns the trimmed original URL text without normalizing
    /// or dropping query parameters.
    public static func validate(urlText: String) throws -> String {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShareHandoffError.emptyURL }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            throw ShareHandoffError.unsupportedScheme(trimmed)
        }
        return trimmed
    }

    public static func hostText(for urlText: String) -> String {
        guard let components = URLComponents(string: urlText),
              let host = components.host, !host.isEmpty else {
            return urlText
        }
        if let port = components.port {
            return "\(host):\(port)"
        }
        return host
    }
}

/// Protected, atomic handoff queue shared by the share extension and the main app.
public struct ShareHandoffQueue: Sendable {
    public static let appGroupIdentifier = "group.local.personal.shared"

    public let baseDirectory: URL

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    public static func defaultBaseDirectory() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent("ShareHandoff", isDirectory: true)
    }

    public static func defaultQueue() -> ShareHandoffQueue? {
        defaultBaseDirectory().map(ShareHandoffQueue.init(baseDirectory:))
    }

    public var inboxDirectory: URL {
        baseDirectory.appendingPathComponent("inbox", isDirectory: true)
    }

    public var rejectedDirectory: URL {
        baseDirectory.appendingPathComponent("rejected", isDirectory: true)
    }

    public var indexURL: URL {
        baseDirectory.appendingPathComponent("saved-links-index.json")
    }

    public func fileURL(forRequestId requestId: String) -> URL {
        inboxDirectory.appendingPathComponent("\(requestId.lowercased()).json")
    }

    public func enqueue(_ handoff: SharedLinkHandoff, savedAt: Date) throws -> ShareHandoffReceipt {
        guard UUID(uuidString: handoff.requestId) != nil else {
            throw ShareHandoffError.invalidRequestId
        }
        guard handoff.version == SharedLinkHandoff.currentVersion else {
            throw ShareHandoffError.unsupportedVersion
        }
        let validatedURL = try SharedLinkValidator.validate(urlText: handoff.url)
        let fm = FileManager.default
        do {
            try fm.createDirectory(
                at: inboxDirectory,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete]
            )
        } catch {
            throw ShareHandoffError.writeFailed("无法创建交接队列目录: \(error.localizedDescription)")
        }

        let stored: SharedLinkHandoff
        if validatedURL == handoff.url {
            stored = handoff
        } else {
            stored = SharedLinkHandoff(
                version: handoff.version,
                requestId: handoff.requestId,
                url: validatedURL,
                excerpt: handoff.excerpt,
                source: handoff.source,
                mode: handoff.mode,
                existingLinkId: handoff.existingLinkId,
                createdAt: handoff.createdAt
            )
        }

        let destination = fileURL(forRequestId: stored.requestId)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(stored)
        } catch {
            throw ShareHandoffError.writeFailed("无法编码分享交接内容: \(error.localizedDescription)")
        }

        do {
            try data.write(to: destination, options: [.atomic, .completeFileProtection])
            try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
            try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: baseDirectory.path)
        } catch {
            throw ShareHandoffError.writeFailed("写入交接队列失败: \(error.localizedDescription)")
        }

        // Only report success after the handoff is durably readable on disk.
        guard let written = try? Data(contentsOf: destination), !written.isEmpty else {
            try? fm.removeItem(at: destination)
            throw ShareHandoffError.writeFailed("交接队列写入校验失败")
        }

        return ShareHandoffReceipt(handoff: stored, savedAt: savedAt, fileURL: destination)
    }

    public func pendingFiles() throws -> [SharePendingFile] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: baseDirectory.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            throw ShareHandoffError.writeFailed("交接队列路径不可用")
        }
        guard fm.fileExists(atPath: inboxDirectory.path) else { return [] }
        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(at: inboxDirectory, includingPropertiesForKeys: nil)
        } catch {
            throw ShareHandoffError.writeFailed("无法读取交接队列: \(error.localizedDescription)")
        }
        let decoder = JSONDecoder()
        return urls
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let handoff: SharedLinkHandoff? = (try? Data(contentsOf: url)).flatMap { data in
                    guard let decoded = try? decoder.decode(SharedLinkHandoff.self, from: data),
                          decoded.version == SharedLinkHandoff.currentVersion else {
                        return nil
                    }
                    return decoded
                }
                return SharePendingFile(fileURL: url, fileName: url.lastPathComponent, handoff: handoff)
            }
    }

    public func removeProcessed(_ pending: SharePendingFile) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pending.fileURL.path) else { return }
        try fm.removeItem(at: pending.fileURL)
    }

    public func reject(_ pending: SharePendingFile) throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: rejectedDirectory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        let destination = rejectedDirectory.appendingPathComponent(pending.fileName)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: pending.fileURL, to: destination)
        try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
    }

    /// URLs known to exist either already imported (shared index) or waiting in the inbox. Pending
    /// handoffs use their existing target id or their own request id until the app creates a row.
    /// A missing index file means no links have been imported yet; an unreadable, malformed or
    /// unsupported index throws so callers never mistake a broken index for "no duplicates".
    public func knownLinks(excludingRequestId: String?) throws -> [ShareKnownLink] {
        var links: [ShareKnownLink] = []
        let fm = FileManager.default
        if fm.fileExists(atPath: indexURL.path) {
            let data: Data
            do {
                data = try Data(contentsOf: indexURL)
            } catch {
                throw ShareHandoffError.indexUnavailable
            }
            let index: ShareKnownIndex
            do {
                index = try JSONDecoder().decode(ShareKnownIndex.self, from: data)
            } catch {
                throw ShareHandoffError.indexUnavailable
            }
            guard index.version == SharedLinkHandoff.currentVersion else {
                throw ShareHandoffError.indexUnavailable
            }
            links.append(contentsOf: index.links)
        }
        let pending = try pendingFiles()
        for file in pending {
            guard let handoff = file.handoff, handoff.requestId != excludingRequestId else { continue }
            links.append(ShareKnownLink(id: handoff.existingLinkId ?? handoff.requestId, url: handoff.url))
        }
        var seen = Set<String>()
        var unique: [ShareKnownLink] = []
        for link in links {
            let key = link.id + "\u{1F}" + link.url
            if seen.insert(key).inserted {
                unique.append(link)
            }
        }
        return unique
    }

    public func writeIndex(_ links: [ShareKnownLink]) throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: baseDirectory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(ShareKnownIndex(version: SharedLinkHandoff.currentVersion, links: links))
        try data.write(to: indexURL, options: [.atomic, .completeFileProtection])
        try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: indexURL.path)
    }
}

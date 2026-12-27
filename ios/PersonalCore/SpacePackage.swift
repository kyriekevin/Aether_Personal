import CryptoKit
import Foundation

// MARK: - Package value

public enum PackageValue: Equatable, Sendable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([PackageValue])
    case object([String: PackageValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
            return
        }
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
            return
        }
        if let value = try? container.decode(Int64.self) {
            self = .int(value)
            return
        }
        if let value = try? container.decode(Double.self) {
            self = .double(value)
            return
        }
        if let value = try? container.decode(String.self) {
            self = .string(value)
            return
        }
        if let value = try? container.decode([PackageValue].self) {
            self = .array(value)
            return
        }
        if let value = try? container.decode([String: PackageValue].self) {
            self = .object(value)
            return
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "不支持的 JSON 值")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .int(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    public var displayString: String {
        switch self {
        case .null:
            return "（空）"
        case .bool(let value):
            return value ? "是" : "否"
        case .int(let value):
            return String(value)
        case .double(let value):
            return String(value)
        case .string(let value):
            return value
        case .array(let value):
            return value.map(\.displayString).joined(separator: ", ")
        case .object:
            return canonicalJSONString()
        }
    }

    public func canonicalJSONString() -> String {
        switch self {
        case .null:
            return "null"
        case .bool(let value):
            return value ? "true" : "false"
        case .int(let value):
            return String(value)
        case .double(let value):
            if value.isFinite {
                return String(value)
            }
            return "null"
        case .string(let value):
            return Self.escapeJSONString(value)
        case .array(let values):
            return "[" + values.map { $0.canonicalJSONString() }.joined(separator: ",") + "]"
        case .object(let object):
            let keys = object.keys.sorted()
            let parts = keys.map { key in
                Self.escapeJSONString(key) + ":" + (object[key]?.canonicalJSONString() ?? "null")
            }
            return "{" + parts.joined(separator: ",") + "}"
        }
    }

    private static func escapeJSONString(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
        return out
    }
}

public func spaceSHA256Hex(_ string: String) -> String {
    let digest = SHA256.hash(data: Data(string.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
}

// MARK: - Package model

public struct PartialSourceIdentity: Equatable, Sendable {
    public let sourceInstance: String
    public let spaceId: String

    public init(sourceInstance: String, spaceId: String) {
        self.sourceInstance = sourceInstance
        self.spaceId = spaceId
    }
}

public struct SpacePackageCategory: Equatable, Sendable, Codable, Hashable {
    public let spaceId: String
    public let categoryKey: String
    public let categoryName: String
    public let kind: String
    public let fields: [String]

    enum CodingKeys: String, CodingKey {
        case spaceId = "space_id"
        case categoryKey = "category_key"
        case categoryName = "category_name"
        case kind
        case fields
    }
}

public struct SpacePackageEntry: Equatable, Sendable {
    public let id: String
    public let spaceId: String
    public let categoryKey: String
    public let title: String
    public let status: String
    public let phase: String
    public let values: [String: PackageValue]
    public let created: String?
    public let updated: String?
    public let fingerprint: String
    public let observedAt: String
}

public struct SpacePackage: Equatable, Sendable, Identifiable {
    public static let currentVersion = 1
    public static let expectedKind = "personal.readonly-space-package"
    public static let businessCategoryKind = "business"

    public let packageVersion: Int
    public let kind: String
    public let sourceInstance: String
    public let spaceId: String
    public let spaceName: String
    public let observedAt: String
    public let observedAtDate: Date
    public let isComplete: Bool
    public let categories: [SpacePackageCategory]
    public let entryCount: Int
    public let contentFingerprint: String
    public let entries: [SpacePackageEntry]

    public var id: String {
        "\(sourceInstance)|\(spaceId)|\(observedAt)|\(contentFingerprint)"
    }

    public var sourceId: String {
        SpaceSourceIdentity.make(sourceInstance: sourceInstance, spaceId: spaceId)
    }

    public var scopeId: String {
        let sortedCategories = categories.sorted {
            ($0.spaceId, $0.categoryKey) < ($1.spaceId, $1.categoryKey)
        }
        let payload = PackageValue.object([
            "categories": .array(sortedCategories.map { category in
                .object([
                    "category_key": .string(category.categoryKey),
                    "fields": .array(category.fields.map { .string($0) }),
                    "kind": .string(category.kind),
                    "space_id": .string(category.spaceId)
                ])
            })
        ])
        return spaceSHA256Hex(payload.canonicalJSONString())
    }

    public func allowedFields(for categoryKey: String) -> [String]? {
        categories.first(where: { $0.categoryKey == categoryKey })?.fields
    }
}

public enum SpaceSourceIdentity {
    public static func make(sourceInstance: String, spaceId: String) -> String {
        "\(sourceInstance)|\(spaceId)"
    }
}

public enum SpacePackageError: Error, Equatable, Sendable {
    case malformed(String)
    case unsupportedVersion(Int)
    case invalidKind(String)
    case conversationDataRejected(String)
    case outOfScope(String)
    case truncated(String, partialSource: PartialSourceIdentity?)
    case duplicateEntryId(String)
    case invalidTimestamp(String)

    public var partialSource: PartialSourceIdentity? {
        switch self {
        case .truncated(_, let partialSource):
            return partialSource
        default:
            return nil
        }
    }

    public var userMessage: String {
        switch self {
        case .malformed:
            return "文件不是有效的只读空间包，已整包拒收"
        case .unsupportedVersion(let version):
            return "不支持的包版本（\(version)），已整包拒收"
        case .invalidKind:
            return "不是 Personal 只读空间包，已整包拒收"
        case .conversationDataRejected:
            return "包内包含会话或非业务数据，已整包拒收"
        case .outOfScope(let detail):
            return "包内含越界分类或字段（\(detail)），已整包拒收"
        case .truncated:
            return "包不完整或校验失败，保留原有内容并标记为已过期"
        case .duplicateEntryId(let id):
            return "包内条目 ID 重复（\(id)），已整包拒收"
        case .invalidTimestamp:
            return "包时间格式无效，已整包拒收"
        }
    }
}


// MARK: - Validator

private struct SpacePackageDTO: Decodable {
    struct SpaceDTO: Decodable {
        let id: String?
        let name: String?
    }

    struct ScopeDTO: Decodable {
        let complete: Bool?
        let categories: [CategoryDTO]?
    }

    struct CategoryDTO: Decodable {
        let space_id: String?
        let category_key: String?
        let category_name: String?
        let kind: String?
        let fields: [String]?
    }

    struct EntryDTO: Decodable {
        let id: String?
        let space_id: String?
        let category_key: String?
        let title: String?
        let status: String?
        let phase: String?
        let values: [String: PackageValue]?
        let created: String?
        let updated: String?
        let fingerprint: String?
        let observed_at: String?
    }

    let package_version: Int?
    let kind: String?
    let source_instance: String?
    let space: SpaceDTO?
    let observed_at: String?
    let scope: ScopeDTO?
    let entry_count: Int?
    let content_fingerprint: String?
    let entries: [EntryDTO]?
}

public enum SpacePackageValidator {
    public static func parse(_ data: Data) throws -> SpacePackage {
        let dto: SpacePackageDTO
        do {
            dto = try JSONDecoder().decode(SpacePackageDTO.self, from: data)
        } catch {
            throw SpacePackageError.malformed("文件不是有效的 JSON 只读空间包")
        }

        guard let version = dto.package_version else {
            throw SpacePackageError.malformed("缺少 package_version")
        }
        guard version == SpacePackage.currentVersion else {
            throw SpacePackageError.unsupportedVersion(version)
        }
        guard let kind = dto.kind, !kind.isEmpty else {
            throw SpacePackageError.malformed("缺少 kind")
        }
        guard kind == SpacePackage.expectedKind else {
            throw SpacePackageError.invalidKind(kind)
        }
        guard let sourceInstance = dto.source_instance, !sourceInstance.isEmpty else {
            throw SpacePackageError.malformed("缺少 source_instance")
        }
        guard let space = dto.space, let spaceId = space.id, !spaceId.isEmpty,
              let spaceName = space.name, !spaceName.isEmpty else {
            throw SpacePackageError.malformed("缺少 space 信息")
        }
        guard let observedAt = dto.observed_at,
              let observedDate = SpaceDateFormatter.parseISO8601(observedAt) else {
            throw SpacePackageError.malformed("缺少或无效的 observed_at")
        }
        guard let scope = dto.scope, let categoryDTOs = scope.categories, !categoryDTOs.isEmpty else {
            throw SpacePackageError.malformed("缺少 scope.categories")
        }
        guard let entryCount = dto.entry_count,
              let contentFingerprint = dto.content_fingerprint, !contentFingerprint.isEmpty,
              let entryDTOs = dto.entries else {
            throw SpacePackageError.malformed("缺少条目或指纹信息")
        }

        var categories: [SpacePackageCategory] = []
        var seenCategories: Set<String> = []
        for categoryDTO in categoryDTOs {
            guard let spaceIdValue = categoryDTO.space_id, !spaceIdValue.isEmpty,
                  let categoryKey = categoryDTO.category_key, !categoryKey.isEmpty,
                  let categoryName = categoryDTO.category_name, !categoryName.isEmpty,
                  let kind = categoryDTO.kind, !kind.isEmpty,
                  let fields = categoryDTO.fields else {
                throw SpacePackageError.malformed("分类信息不完整")
            }
            guard spaceIdValue == spaceId else {
                throw SpacePackageError.outOfScope("分类空间 \(spaceIdValue) 与包空间 \(spaceId) 不一致")
            }
            guard kind == SpacePackage.businessCategoryKind else {
                throw SpacePackageError.conversationDataRejected("分类 \(categoryKey) 的类型为 \(kind)")
            }
            guard seenCategories.insert(categoryKey).inserted else {
                throw SpacePackageError.malformed("分类 \(categoryKey) 重复声明")
            }
            categories.append(SpacePackageCategory(
                spaceId: spaceIdValue,
                categoryKey: categoryKey,
                categoryName: categoryName,
                kind: kind,
                fields: fields
            ))
        }
        let categoryByKey = Dictionary(uniqueKeysWithValues: categories.map { ($0.categoryKey, $0) })

        var entries: [SpacePackageEntry] = []
        entries.reserveCapacity(entryDTOs.count)
        var seenEntryIds: Set<String> = []
        for entryDTO in entryDTOs {
            guard let id = entryDTO.id, !id.isEmpty,
                  let entrySpaceId = entryDTO.space_id,
                  let categoryKey = entryDTO.category_key,
                  let title = entryDTO.title,
                  let status = entryDTO.status,
                  let phase = entryDTO.phase,
                  let values = entryDTO.values,
                  let fingerprint = entryDTO.fingerprint, !fingerprint.isEmpty,
                  let entryObservedAt = entryDTO.observed_at else {
                throw SpacePackageError.malformed("条目信息不完整")
            }
            guard seenEntryIds.insert(id).inserted else {
                throw SpacePackageError.duplicateEntryId(id)
            }
            guard entrySpaceId == spaceId,
                  let category = categoryByKey[categoryKey] else {
                throw SpacePackageError.outOfScope("条目 \(id) 属于未授权分类 \(entrySpaceId)/\(categoryKey)")
            }
            let allowedFields = Set(category.fields)
            for key in values.keys where !allowedFields.contains(key) {
                throw SpacePackageError.outOfScope("条目 \(id) 含越界字段 \(key)")
            }
            guard Self.isSHA256Hex(fingerprint) else {
                throw SpacePackageError.malformed("条目 \(id) 指纹格式无效")
            }
            guard entryObservedAt == observedAt else {
                throw SpacePackageError.malformed("条目 \(id) 观测时间与包不一致")
            }
            entries.append(SpacePackageEntry(
                id: id,
                spaceId: entrySpaceId,
                categoryKey: categoryKey,
                title: title,
                status: status,
                phase: phase,
                values: values,
                created: entryDTO.created,
                updated: entryDTO.updated,
                fingerprint: fingerprint,
                observedAt: entryObservedAt
            ))
        }
        guard Self.isSHA256Hex(contentFingerprint) else {
            throw SpacePackageError.malformed("内容指纹格式无效")
        }

        let partialSource = PartialSourceIdentity(sourceInstance: sourceInstance, spaceId: spaceId)
        if scope.complete != true {
            throw SpacePackageError.truncated("包不完整：scope.complete 不为 true", partialSource: partialSource)
        }
        if entries.count != entryCount {
            throw SpacePackageError.truncated(
                "包不完整：声明 \(entryCount) 条，实际 \(entries.count) 条",
                partialSource: partialSource
            )
        }
        let computedFingerprint = computeContentFingerprint(
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            observedAt: observedAt,
            entries: entries
        )
        if computedFingerprint != contentFingerprint {
            throw SpacePackageError.truncated("内容指纹不一致，包可能缺页", partialSource: partialSource)
        }

        return SpacePackage(
            packageVersion: version,
            kind: kind,
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            spaceName: spaceName,
            observedAt: observedAt,
            observedAtDate: observedDate,
            isComplete: scope.complete ?? false,
            categories: categories,
            entryCount: entryCount,
            contentFingerprint: contentFingerprint,
            entries: entries
        )
    }

    public static func computeContentFingerprint(
        sourceInstance: String,
        spaceId: String,
        observedAt: String,
        entries: [SpacePackageEntry]
    ) -> String {
        let sortedEntries = entries.sorted { $0.id < $1.id }
        let entryValues: [PackageValue] = sortedEntries.map { entry in
            var fields: [String: PackageValue] = [
                "category_key": .string(entry.categoryKey),
                "fingerprint": .string(entry.fingerprint),
                "id": .string(entry.id),
                "phase": .string(entry.phase),
                "space_id": .string(entry.spaceId),
                "status": .string(entry.status),
                "title": .string(entry.title),
                "values": .object(entry.values)
            ]
            if let created = entry.created {
                fields["created"] = .string(created)
            }
            if let updated = entry.updated {
                fields["updated"] = .string(updated)
            }
            return .object(fields)
        }
        let payload = PackageValue.object([
            "entry_count": .int(Int64(sortedEntries.count)),
            "entries": .array(entryValues),
            "observed_at": .string(observedAt),
            "source_instance": .string(sourceInstance),
            "space_id": .string(spaceId)
        ])
        return spaceSHA256Hex(payload.canonicalJSONString())
    }

    private static func isSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 97 && scalar.value <= 102)
                || (scalar.value >= 65 && scalar.value <= 70)
        }
    }
}

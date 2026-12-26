import CryptoKit
import Foundation

public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public static func from(any value: Any) -> JSONValue {
        if value is NSNull {
            return .null
        }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let d = num.doubleValue
            if d.isFinite && floor(d) == d && d >= Double(Int64.min) && d <= Double(Int64.max) {
                // Distinguish integer vs floating-point representation
                let objCType = String(cString: num.objCType)
                if objCType != "d" && objCType != "f" {
                    return .int(num.int64Value)
                }
                // Even if JSONSerialization gave a double-typed NSNumber that's whole, preserve int if exact
                if let i = Int64(exactly: d) {
                    return .int(i)
                }
            }
            return .double(d)
        }
        if let s = value as? String {
            return .string(s)
        }
        if let arr = value as? [Any] {
            return .array(arr.map { JSONValue.from(any: $0) })
        }
        if let dict = value as? [String: Any] {
            var out: [String: JSONValue] = [:]
            for (k, v) in dict {
                out[k] = JSONValue.from(any: v)
            }
            return .object(out)
        }
        return .null
    }

    public func toAny() -> Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .int(let i): return NSNumber(value: i)
        case .double(let d): return NSNumber(value: d)
        case .string(let s): return s
        case .array(let a): return a.map { $0.toAny() }
        case .object(let o):
            var dict: [String: Any] = [:]
            for (k, v) in o {
                dict[k] = v.toAny()
            }
            return dict
        }
    }

    public func canonicalJSONString() -> String {
        switch self {
        case .null:
            return "null"
        case .bool(let b):
            return b ? "true" : "false"
        case .int(let i):
            return String(i)
        case .double(let d):
            if d.isFinite {
                return String(d)
            }
            return "null"
        case .string(let s):
            return Self.escapeJSONString(s)
        case .array(let arr):
            return "[" + arr.map { $0.canonicalJSONString() }.joined(separator: ",") + "]"
        case .object(let dict):
            let keys = dict.keys.sorted()
            let parts = keys.map { k in
                Self.escapeJSONString(k) + ":" + (dict[k]?.canonicalJSONString() ?? "null")
            }
            return "{" + parts.joined(separator: ",") + "}"
        }
    }

    private static func escapeJSONString(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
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

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return Int(i)
        case .double(let d): return Int(exactly: d)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    public var displayString: String {
        switch self {
        case .null: return "（空）"
        case .bool(let b): return b ? "是" : "否"
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .string(let s): return s
        case .array(let a): return a.map(\.displayString).joined(separator: ", ")
        case .object: return canonicalJSONString()
        }
    }
}

public func sha256Hex(_ string: String) -> String {
    let digest = SHA256.hash(data: Data(string.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
}

public struct SpaceCategoryPair: Hashable, Sendable {
    public let spaceId: String
    public let categoryKey: String

    public init(spaceId: String, categoryKey: String) {
        self.spaceId = spaceId
        self.categoryKey = categoryKey
    }

    public static func parse(_ raw: String) throws -> SpaceCategoryPair {
        let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            throw BridgeError(
                code: .invalidArguments,
                message: "授权项格式无效，须为 <space_id>:<category_key>，例如 s1:expense",
                detail: raw
            )
        }
        return SpaceCategoryPair(spaceId: String(parts[0]), categoryKey: String(parts[1]))
    }
}

public struct SourceProvenance: Sendable, Equatable {
    public let sourceInstance: String
    public let spaceId: String
    public let categoryKey: String
    public let entityId: String
    public let fingerprint: String
    public let observedAt: String

    public func toJSONObject() -> [String: Any] {
        [
            "source_instance": sourceInstance,
            "space_id": spaceId,
            "category_key": categoryKey,
            "entity_id": entityId,
            "fingerprint": fingerprint,
            "observed_at": observedAt
        ]
    }
}

public struct PropertyDefinition: Sendable, Equatable {
    public let key: String
    public let name: String
    public let kind: String

    public func toJSONObject() -> [String: Any] {
        [
            "key": key,
            "name": name,
            "kind": kind
        ]
    }
}

public struct CategoryInfo: Sendable, Equatable {
    public let spaceId: String
    public let spaceName: String
    public let categoryKey: String
    public let categoryName: String
    public let count: Int
    public let props: [PropertyDefinition]
    public let statuses: [String]

    public func toJSONObject() -> [String: Any] {
        [
            "space_id": spaceId,
            "space_name": spaceName,
            "category_key": categoryKey,
            "category_name": categoryName,
            "count": count,
            "props": props.map { $0.toJSONObject() },
            "statuses": statuses
        ]
    }
}

public struct EntityRecord: Sendable, Equatable {
    public let id: String
    public let type: String
    public let title: String
    public let status: String
    public let phase: String
    public let values: [String: JSONValue]
    public let created: String?
    public let updated: String?
    public let provenance: SourceProvenance

    public func toJSONObject() -> [String: Any] {
        var valuesObj: [String: Any] = [:]
        for (k, v) in values {
            valuesObj[k] = v.toAny()
        }
        var out: [String: Any] = [
            "id": id,
            "type": type,
            "title": title,
            "status": status,
            "phase": phase,
            "values": valuesObj,
            "provenance": provenance.toJSONObject()
        ]
        if let created { out["created"] = created }
        if let updated { out["updated"] = updated }
        return out
    }
}

public struct AuditEntry: Sendable, Equatable {
    public let sequence: Int
    public let method: String
    public let toolName: String?
    public let arguments: [String: JSONValue]?
    public let isError: Bool

    public func toJSONObject() -> [String: Any] {
        var out: [String: Any] = [
            "seq": sequence,
            "method": method,
            "is_error": isError
        ]
        if let toolName { out["tool"] = toolName }
        if let arguments {
            var argsObj: [String: Any] = [:]
            for (k, v) in arguments {
                argsObj[k] = v.toAny()
            }
            out["arguments"] = argsObj
        }
        return out
    }
}

public struct CategoriesResult: Sendable {
    public let snapshotMode: String
    public let sourceInstance: String
    public let observedAt: String
    public let categories: [CategoryInfo]
    public let auditLog: [AuditEntry]

    public func toJSONObject() -> [String: Any] {
        [
            "snapshot_mode": snapshotMode,
            "source_instance": sourceInstance,
            "observed_at": observedAt,
            "categories": categories.map { $0.toJSONObject() },
            "mcp_audit": auditLog.map { $0.toJSONObject() }
        ]
    }
}

public struct PreviewResult: Sendable {
    public let snapshotMode: String
    public let sourceInstance: String
    public let spaceId: String
    public let spaceName: String
    public let categoryKey: String
    public let categoryName: String
    public let permittedFields: [String]
    public let total: Int
    public let pageSize: Int
    public let pagesFetched: Int
    public let page: Int?
    public let totalPages: Int
    public let verificationRounds: Int
    public let contentFingerprint: String
    public let observedAt: String
    public let entities: [EntityRecord]
    public let auditLog: [AuditEntry]

    public func toJSONObject() -> [String: Any] {
        var out: [String: Any] = [
            "snapshot_mode": snapshotMode,
            "source_instance": sourceInstance,
            "space_id": spaceId,
            "space_name": spaceName,
            "category_key": categoryKey,
            "category_name": categoryName,
            "permitted_fields": permittedFields,
            "total": total,
            "page_size": pageSize,
            "pages_fetched": pagesFetched,
            "total_pages": totalPages,
            "verification_rounds": verificationRounds,
            "content_fingerprint": contentFingerprint,
            "observed_at": observedAt,
            "entities": entities.map { $0.toJSONObject() },
            "mcp_audit": auditLog.map { $0.toJSONObject() }
        ]
        if let page { out["page"] = page }
        return out
    }
}

public struct LookupResult: Sendable {
    public let snapshotMode: String
    public let sourceInstance: String
    public let spaceId: String
    public let spaceName: String
    public let categoryKey: String
    public let categoryName: String
    public let permittedFields: [String]
    public let verificationRounds: Int
    public let observedAt: String
    public let entity: EntityRecord
    public let auditLog: [AuditEntry]

    public func toJSONObject() -> [String: Any] {
        [
            "snapshot_mode": snapshotMode,
            "source_instance": sourceInstance,
            "space_id": spaceId,
            "space_name": spaceName,
            "category_key": categoryKey,
            "category_name": categoryName,
            "permitted_fields": permittedFields,
            "verification_rounds": verificationRounds,
            "observed_at": observedAt,
            "entity": entity.toJSONObject(),
            "mcp_audit": auditLog.map { $0.toJSONObject() }
        ]
    }
}

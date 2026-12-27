import Foundation

public enum NewValueInput: Sendable {
    case text(String)
    case json(String)
}

public struct FieldValue: Sendable, Equatable {
    public let value: JSONValue
    public let present: Bool

    public init(value: JSONValue, present: Bool) {
        self.value = value
        self.present = present
    }

    public static let absent = FieldValue(value: .null, present: false)

    public static func from(values: [String: JSONValue], field: String) -> FieldValue {
        if let found = values[field], found != .null {
            return FieldValue(value: found, present: true)
        }
        return .absent
    }
}

public enum WriteStatus: String, Sendable {
    case verified
    case alreadyApplied = "already_applied"
    case unknown
}

public enum WriteTransport: String, Sendable {
    case none
    case response
    case serverError = "server_error"
    case timedOut = "timed_out"
    case connectionClosed = "connection_closed"
    case sendError = "send_error"
}

enum FieldKind: Equatable, Sendable {
    case text
    case number
    case boolean
    case date
    case enumeration
    case url
    case rollup
    case relation
    case other(String)

    init(raw: String) {
        switch raw {
        case "text": self = .text
        case "number": self = .number
        case "boolean": self = .boolean
        case "date": self = .date
        case "enum": self = .enumeration
        case "url": self = .url
        case "rollup": self = .rollup
        case "relation": self = .relation
        default: self = .other(raw)
        }
    }

    var rawValue: String {
        switch self {
        case .text: return "text"
        case .number: return "number"
        case .boolean: return "boolean"
        case .date: return "date"
        case .enumeration: return "enum"
        case .url: return "url"
        case .rollup: return "rollup"
        case .relation: return "relation"
        case .other(let raw): return raw
        }
    }

    var isOrdinaryScalar: Bool {
        switch self {
        case .text, .number, .boolean, .date, .enumeration, .url:
            return true
        case .rollup, .relation, .other:
            return false
        }
    }
}

struct FieldInfo {
    let key: String
    let kind: FieldKind
    let options: [String]
    let maxLength: Int?
}

public struct WriteDiffProposal: Sendable {
    public static let modeName = "single_field_diff_preview"

    public let sourceInstance: String
    public let spaceId: String
    public let spaceName: String
    public let categoryKey: String
    public let categoryName: String
    public let entityId: String
    public let entityTitle: String
    public let field: String
    public let fieldKind: String
    public let oldValue: FieldValue
    public let newValue: JSONValue
    public let baseEntity: JSONValue
    public let baseEntityFingerprint: String
    public let schemaFingerprint: String
    public let observedAt: String
    public let capability: WriteCapability
    public let previewDigest: String
    public let compensationOf: String?

    public func toJSONObject() -> [String: Any] {
        let capabilityObj: [String: Any] = [
            "tool": "entity_write",
            "tool_available": capability.toolAvailable,
            "conditional_write_supported": capability.conditionalWriteSupported,
            "idempotency_supported": capability.idempotencySupported,
            "requires_exclusive_test_copy": true,
            "shared_write_supported": false,
            "parameters": capability.parameters
        ]
        var out: [String: Any] = [
            "mode": Self.modeName,
            "status": "preview_only",
            "write_performed": false,
            "source_instance": sourceInstance,
            "space_id": spaceId,
            "space_name": spaceName,
            "category_key": categoryKey,
            "category_name": categoryName,
            "entity_id": entityId,
            "entity_title": entityTitle,
            "field": field,
            "field_kind": fieldKind,
            "old_value": oldValue.value.toAny(),
            "old_value_present": oldValue.present,
            "new_value": newValue.toAny(),
            "diff": [
                "field": field,
                "before": oldValue.value.toAny(),
                "after": newValue.toAny()
            ],
            "base_entity": baseEntity.toAny(),
            "base_entity_fingerprint": baseEntityFingerprint,
            "schema_fingerprint": schemaFingerprint,
            "write_capability": capabilityObj,
            "preview_digest": previewDigest,
            "observed_at": observedAt
        ]
        if let compensationOf {
            out["compensation_of"] = compensationOf
        }
        return out
    }

    public static func load(path: String) throws -> WriteDiffProposal {
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw BridgeError(
                code: .invalidArguments,
                message: "无法读取预览提案文件",
                detail: SpacesMCPClient.redactPaths(error.localizedDescription)
            )
        }
        let any: Any
        do {
            any = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw BridgeError(code: .invalidArguments, message: "预览提案文件不是有效 JSON", detail: "invalid_proposal")
        }
        guard let obj = any as? [String: Any] else {
            throw BridgeError(code: .invalidArguments, message: "预览提案文件结构无效", detail: "invalid_proposal")
        }
        return try fromJSONObject(obj)
    }

    public static func fromJSONObject(_ obj: [String: Any]) throws -> WriteDiffProposal {
        let root = JSONValue.from(any: obj).objectValue ?? [:]
        guard root["mode"]?.stringValue == modeName else {
            throw BridgeError(code: .invalidArguments, message: "预览提案模式无效", detail: "invalid_proposal")
        }
        guard let sourceInstance = root["source_instance"]?.stringValue,
              let spaceId = root["space_id"]?.stringValue,
              let spaceName = root["space_name"]?.stringValue,
              let categoryKey = root["category_key"]?.stringValue,
              let categoryName = root["category_name"]?.stringValue,
              let entityId = root["entity_id"]?.stringValue,
              let entityTitle = root["entity_title"]?.stringValue,
              let field = root["field"]?.stringValue,
              let fieldKind = root["field_kind"]?.stringValue,
              let oldValue = root["old_value"],
              let oldValuePresent = root["old_value_present"]?.boolValue,
              let newValue = root["new_value"],
              let baseEntity = root["base_entity"],
              let baseEntityFingerprint = root["base_entity_fingerprint"]?.stringValue,
              let schemaFingerprint = root["schema_fingerprint"]?.stringValue,
              let observedAt = root["observed_at"]?.stringValue,
              let previewDigest = root["preview_digest"]?.stringValue,
              let cap = root["write_capability"]?.objectValue else {
            throw BridgeError(code: .invalidArguments, message: "预览提案缺少必需字段", detail: "invalid_proposal")
        }
        let capability = WriteCapability(
            toolAvailable: cap["tool_available"]?.boolValue ?? false,
            conditionalWriteSupported: cap["conditional_write_supported"]?.boolValue ?? false,
            idempotencySupported: cap["idempotency_supported"]?.boolValue ?? false,
            parameters: (cap["parameters"]?.arrayValue ?? []).compactMap(\.stringValue)
        )
        return WriteDiffProposal(
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            spaceName: spaceName,
            categoryKey: categoryKey,
            categoryName: categoryName,
            entityId: entityId,
            entityTitle: entityTitle,
            field: field,
            fieldKind: fieldKind,
            oldValue: FieldValue(value: oldValue, present: oldValuePresent),
            newValue: newValue,
            baseEntity: baseEntity,
            baseEntityFingerprint: baseEntityFingerprint,
            schemaFingerprint: schemaFingerprint,
            observedAt: observedAt,
            capability: capability,
            previewDigest: previewDigest,
            compensationOf: root["compensation_of"]?.stringValue
        )
    }
}

public struct WriteReadbackSummary: Sendable {
    public let entity: JSONValue
    public let matchesExpected: Bool
    public let changedFields: [String]
    public let onlyTargetFieldChanged: Bool

    public func toJSONObject() -> [String: Any] {
        let entityObj = entity.objectValue ?? [:]
        var entityAny: [String: Any] = [:]
        for (k, v) in entityObj {
            entityAny[k] = v.toAny()
        }
        return [
            "entity": entityAny,
            "matches_expected": matchesExpected,
            "changed_fields": changedFields,
            "only_target_field_changed": onlyTargetFieldChanged
        ]
    }
}

public struct WriteConfirmResult: Sendable {
    public let status: WriteStatus
    public let verified: Bool
    public let previewDigest: String
    public let spaceId: String
    public let spaceName: String
    public let categoryKey: String
    public let categoryName: String
    public let entityId: String
    public let field: String
    public let oldValue: FieldValue
    public let newValue: JSONValue
    public let writeAttempted: Bool
    public let writeCallsSent: Int
    public let writeTransport: WriteTransport
    public let writeToolArguments: JSONValue?
    public let writeError: String?
    public let readback: WriteReadbackSummary?
    public let readbackError: String?
    public let observedAt: String
    public let message: String?

    public func toJSONObject() -> [String: Any] {
        var out: [String: Any] = [
            "mode": "single_field_write_receipt",
            "status": status.rawValue,
            "verified": verified,
            "preview_digest": previewDigest,
            "space_id": spaceId,
            "space_name": spaceName,
            "category_key": categoryKey,
            "category_name": categoryName,
            "entity_id": entityId,
            "field": field,
            "old_value": oldValue.value.toAny(),
            "old_value_present": oldValue.present,
            "new_value": newValue.toAny(),
            "write_attempted": writeAttempted,
            "write_calls_sent": writeCallsSent,
            "retried": false,
            "write_transport": writeTransport.rawValue,
            "observed_at": observedAt
        ]
        if writeAttempted {
            out["write_tool"] = "entity_write"
        } else {
            out["write_tool"] = NSNull()
        }
        if let writeToolArguments {
            out["write_arguments"] = writeToolArguments.toAny()
        }
        if let writeError { out["write_error"] = writeError }
        if let readback { out["readback"] = readback.toJSONObject() }
        if let readbackError { out["readback_error"] = readbackError }
        if status == .unknown {
            out["error_code"] = BridgeErrorCode.writeOutcomeUnknown.rawValue
        }
        if let message { out["message"] = message }
        return out
    }
}

public struct WriteConfirmOutcome: Sendable {
    public let result: WriteConfirmResult
    public let exitCode: Int32
}

public struct WriteCancelReceipt: Sendable {
    public let previewDigest: String
    public let spaceId: String
    public let categoryKey: String
    public let entityId: String
    public let field: String

    public func toJSONObject() -> [String: Any] {
        [
            "mode": "write_cancel_receipt",
            "status": "canceled",
            "preview_digest": previewDigest,
            "space_id": spaceId,
            "category_key": categoryKey,
            "entity_id": entityId,
            "field": field,
            "write_attempted": false,
            "write_calls_sent": 0,
            "state_changed": false,
            "message": "已取消预览提案，未发送任何写入，状态未改变"
        ]
    }
}
